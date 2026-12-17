-- HLH Banners: a Custom Shaders Patch Lua app. Draws the race-control banners as capsules (an icon badge + a text panel) in a window the driver moves. Its window has none of the game's frame (the
-- manifest uses the official NO_BACKGROUND / NO_TITLE_BAR / AUTO_RESIZE flags). The app knows no server: it draws the lines a game script sends it (HLH.Banners.lines, see CONTRACT.md) and answers with its
-- language and a heartbeat. Without lines it can run a demo of every kind of banner. Version 2.0.
--   banner kinds: "info" folds its text to the icon after 5 s, "action" keeps it while it applies, "sticky" stays until the script stops sending it.
-- The text is drawn as pictures of letters (font/, a monospace face rendered by tools/make_glyphs.py), not with DirectWrite: the game builds a DirectWrite text the first time it sees it, which made
-- the text arrive late and apart from the animation (measured in the game); a picture that is already loaded is drawn at once, and its width is exact, so the text unfolds with the panel.

local KEY_LINES, KEY_LANG, KEY_ALIVE, KEY_DELTA, KEY_UNITS = "HLH.Banners.lines", "HLH.Banners.lang", "HLH.Banners.alive", "HLH.Delta.state", "HLH.Banners.units"

local function safe(f, ...)
  local ok, r = pcall(f, ...)
  if ok then return r end
  return nil
end
local function clamp(x, lo, hi) if x < lo then return lo elseif x > hi then return hi end return x end

-- ---- the capsule's animation: a state machine advanced by the time between frames (the same as the hub's and the tested Python one) ---------------------------------------------------
-- open (the icon pops 0.4 -> 1.05 -> 1 while the text unfolds to the right) -> text -> [fold: an "info" banner's text folds after 5 s] -> icon -> close (the badge shrinks to 0.2 and fades).
-- A banner removed while its text is out folds the text FIRST (shut), so no text is ever left on its own and the icon only shrinks when the text is gone.
local CAP_T, TEXT_SEC = { open = 0.55, shut = 0.4, close = 0.32 }, 5
local store
local function easeOut(t) t = clamp(t, 0, 1) return 1 - (1 - t) ^ 3 end
local function easeIn(t) t = clamp(t, 0, 1) return t * t end
local function popScale(t) if t < 0.6 then return 0.4 + 0.65 * easeOut(t / 0.6) end return 1.05 - 0.05 * easeOut((t - 0.6) / 0.4) end
local function newCap() return { s = "open", t = 0, age = 0, w = 0, pop = 0.4, scale = 1, fade = 1 } end
local function capStep(c, dt, want, kind)   -- false once the capsule is gone
  c.t = c.t + dt
  if want and (c.s == "shut" or c.s == "close") then c.s, c.t, c.scale, c.fade = "open", 0, 1, 1 end
  local s = c.s
  if s == "open" then
    local p = c.t / CAP_T.open
    c.w, c.pop, c.scale, c.fade = easeOut(p), popScale(p), 1, 1
    if p >= 1 then c.s, c.t, c.age, c.w, c.pop = "text", 0, 0, 1, 1 end
  elseif s == "text" then
    c.w, c.pop, c.age = 1, 1, c.age + dt
    local limit = (store and store.hold) or TEXT_SEC
    if not want then c.s, c.t = "shut", 0 elseif kind == "info" and c.age >= limit then c.s, c.t = "fold", 0 end
  elseif s == "fold" then
    c.w = 1 - easeIn(c.t / CAP_T.shut)
    if c.t >= CAP_T.shut then c.s, c.t, c.w = "icon", 0, 0 end
  elseif s == "icon" then
    c.w = 0
    if not want then c.s, c.t = "close", 0 end
  elseif s == "shut" then
    c.w = 1 - easeIn(c.t / CAP_T.shut)
    if c.t >= CAP_T.shut then c.s, c.t, c.w = "close", 0, 0 end
  elseif s == "close" then
    local q = easeIn(c.t / CAP_T.close)
    c.w, c.scale, c.fade = 0, 1 - 0.8 * q, 1 - q
    if c.t >= CAP_T.close then c.s = "dead" end
  end
  return c.s ~= "dead"
end

-- ---- the stack: the capsules on screen. A line that is gone keeps its entry while it closes; two lines with the same id (two cuts seconds apart): the newest wins ---------------------------
local function newStack() return { caps = {}, order = {} } end
local function stackUpdate(st, lines, dt)
  local want, ids = {}, {}
  for _, l in ipairs(lines) do
    if not want[l.id] then ids[#ids + 1] = l.id end
    want[l.id] = l
  end
  for _, id in ipairs(ids) do
    local l = want[id]
    local e = st.caps[id]
    if not e then e = { id = id, cap = newCap() }; st.caps[id] = e; st.order[#st.order + 1] = id end
    if e.img ~= l.img or (l.ev and l.ev ~= e.ev) then   -- another banner in the same place, or a new event of it: it opens again
      local fresh = e.img ~= nil
      e.img, e.ev = l.img, l.ev
      if fresh and (e.cap.s == "text" or e.cap.s == "icon" or e.cap.s == "fold") then e.cap = newCap(); e.isNew = true end
      if not fresh then e.isNew = true end
    end
    e.line = l
  end
  for i = #st.order, 1, -1 do
    local e = st.caps[st.order[i]]
    if not capStep(e.cap, dt, want[st.order[i]] ~= nil, e.line.kind) then st.caps[st.order[i]] = nil; table.remove(st.order, i) end
  end
  local out = {}
  for _, id in ipairs(st.order) do out[#out + 1] = st.caps[id] end
  return out
end

-- ---- what a game script may send: one banner per line "id=..;img=..;kind=..;c=r,g,b;title=..;sub=..;ev=.." ----------------------------------------------------------------------------
-- Validated like the Python app's ipc.py: an icon name is letters, digits and dashes only (it is looked up in the app's own folder, never a path or a URL), a short text, nothing else.
local KINDS = { info = true, action = true, sticky = true }
local GROUPS = { flags = true, alerts = true, info = true, msgs = true }   -- `grp`: which window a banner belongs to (optional: a line without it goes by its icon, see groupOf)
local MAX_LINES, MAX_TEXT = 8, 80
local function parseLines(payload)
  if type(payload) ~= "string" or #payload > 4096 then return nil end
  local out = {}
  for row in (payload .. "\n"):gmatch("([^\n]*)\n") do
    if row ~= "" then
      if #out >= MAX_LINES then return nil end
      local f = {}
      for k, v in row:gmatch("(%a+)=([^;]*)") do f[k] = v end
      local r, g, b = (f.c or ""):match("^([%d%.]+),([%d%.]+),([%d%.]+)$")
      r, g, b = tonumber(r), tonumber(g), tonumber(b)
      local ok = f.id and f.id:match("^[a-z0-9][a-z0-9%-]*$") and #f.id <= 40 and f.img and f.img:match("^[a-z0-9][a-z0-9%-]*$") and #f.img <= 40 and KINDS[f.kind]
        and r and g and b and r <= 1 and g <= 1 and b <= 1 and #(f.title or "") <= MAX_TEXT and #(f.sub or "") <= MAX_TEXT
        and not (f.title or ""):find("%c") and not (f.sub or ""):find("%c") and (f.ev == nil or #f.ev <= 32) and (f.grp == nil or GROUPS[f.grp])
      if not ok then return nil end   -- a payload with one bad line is refused whole
      out[#out + 1] = { id = f.id, img = f.img, kind = f.kind, c = { r, g, b }, title = f.title or "", sub = f.sub or "", ev = f.ev, grp = f.grp, silent = f.silent == "1" or nil }
    end
  end
  return out
end

-- ---- the delta of a VSC in F1 style (its own window): "d=-0.31;n=1;sec=7;tol=0.20;cap=0.80;v=72;res=1110.....0........" -- delta in seconds (positive: slower than the minimum, which is right), strikes, the sector
-- (1..20), the tolerance and the credit, the speed, and the result of each sector ('1' kept, '0' under the minimum, '.' not driven). An empty string = the VSC is over. Anything else is refused.
local function parseDelta(payload)
  if payload == "" then return false end
  if type(payload) ~= "string" or #payload > 200 then return nil end
  local f = {}
  for k, v in payload:gmatch("(%a+)=([^;]*)") do f[k] = v end
  local d, n, sec, tol, cap, v = tonumber(f.d), tonumber(f.n), tonumber(f.sec), tonumber(f.tol), tonumber(f.cap), tonumber(f.v)
  local need = f.need and tonumber(f.need) or 2   -- (optional `need`: the warnings the director set before a penalty; 2 by default)
  if not need or need ~= need or need < 1 or need > 9 then return nil end
  local lim = f.lim and tonumber(f.lim) or 0   -- (optional `lim`: the speed limit in km/h of a delta by speed (an FCY); 0 = none, a VSC by sectors has no speed)
  if not lim or lim ~= lim or lim < 0 or lim > 999 then return nil end
  local j = d   -- (optional `j`: the delta as the judge counts it, with the credit limited; the number shown is `d`, the real one)
  if f.j then j = tonumber(f.j) end
  if not j or j ~= j or math.abs(j) > 99 then return nil end
  if not (d and n and sec and tol and cap and v) or d ~= d or math.abs(d) > 99 or n < 0 or n > 9 or sec < 1 or sec > 20 or tol < 0 or tol > 5 or cap < 0 or cap > 5 or v < 0 or v > 999 then return nil end
  if type(f.res) ~= "string" or #f.res ~= 20 or f.res:find("[^01%.]") then return nil end
  return { d = d, j = j, lim = lim, need = need, n = n, sec = sec, tol = tol, cap = cap, v = v, res = f.res }
end

-- ---- settings (kept by the game between sessions) ----------------------------------------------------------------------------------------------------------------------------------------
local OPACITIES = { 40, 50, 60, 70, 80, 90, 100 }   -- 1.9.1: how opaque the banners are (percent): a driver who wants to see the track through them
local SCALES, VOLUMES, LANGS, ROWS, HOLDS = { 0.75, 1.0, 1.25, 1.5, 2.0, 2.5, 3.0 }, { 0, 10, 20, 30, 40, 50, 60, 70, 80, 90, 100 }, { "auto", "es", "en" }, { 3, 4, 5, 6, 8, 12 }, { 3, 5, 8, 10 }
local UNITS = { "kmh", "mph" }   -- 1.6.1: the speeds of the banners (the script converts its texts; the delta window, its limit)
local DEFAULTS = { lang = "auto", units = "kmh", scale = 1.0, sound = 100, siren = 80, demo = 0, dev = 0, glyph = 2, rows = 8, reserve = 1, info = 0, hold = 5, opacity = 100 }
-- glyph: 2 = the text from one atlas picture of letters, 1 = one picture per letter, 0 = DirectWrite (to compare); info: 1 = a line of numbers under the banners (what the app and the game do);
-- rows: banners per column before a new column starts (1.7: 8 = vertical, one column top to bottom; 1 = horizontal, one row left to right: the «Orientación» button); reserve: 1 = the window has the room of what is on screen with its text out and one more banner (1.7; before, the whole grid), 0 = it fits what is drawn; hold: seconds info cards keep their text before folding
store = safe(ac.storage, DEFAULTS) or DEFAULTS
store.demo = 0   -- (no button turns it on any more: an install that left it on in an early version looped banners, blue flag included, on every server)
local function limText(kmh, en)   -- the speed limit of a delta by speed (the contract sends km/h): in the driver's unit, a whole number
  return (en and "LIMIT " or "LIMITE ") .. (store.units == "mph" and (math.floor(kmh * 0.621371 + 0.5) .. " MPH") or (kmh .. " KM/H"))
end
local function cycle(list, cur) for i, v in ipairs(list) do if v == cur then return list[i % #list + 1] end end return list[1] end

local FOLDER = safe(function() return ac.getFolder(ac.FolderID.ScriptOrigin) end)   -- the app's own folder (icons, typeface, radio sound)
local FONT = FOLDER and ("JetBrains Mono:" .. FOLDER .. "/fonts/JetBrainsMono-ExtraBold.ttf") or nil

-- ---- state ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
local clock, demoT = 0, 0
local moving = false   -- "Mover ventanas": one test banner in each window so the driver can find and drag it (no radio call); never saved, so it cannot stay on by mistake
-- The banners are split in groups, each one its own window the driver moves, scales and switches on or off by itself: `flags` (the flag of the track, the winner: the main window), `alerts` (what is meant for
-- THIS driver and urgent: blue flag, danger ahead, give the place back, penalties) and `info` (track limits, pit lane, restarts). A group whose window is not open puts its banners in the main one.
local ALERT_IMG = { ["penalty"] = true, ["flag-blue"] = true, ["give-back"] = true, ["danger-ahead"] = true, ["flag-black"] = true, ["flag-meatball"] = true, ["flag-bw"] = true, ["drive-through-pass"] = true, ["drive-through-pits"] = true, ["free-pass"] = true, ["wave-around"] = true, ["pit-soon"] = true, ["pit-now"] = true, ["swap-due"] = true, ["track-limits"] = true }   -- 2.0: track-limits is personal and carries MY count of cuts and what is left before the penalty: a capsule with its text, never a bare icon
local INFO_IMG = { ["swap-count"] = true, ["lane-choice"] = true, ["single-file"] = true, ["pit-limit"] = true, ["drs-on"] = true, ["drs-off"] = true, ["pits-closed"] = true, ["pits-open"] = true, ["restart-lap"] = true, ["one-to-go"] = true, ["two-to-go"] = true, ["rolling-start"] = true }
-- 1.7: a fourth window, `msgs`, for the banners that carry a long reason (a penalty, a drive-through): their text wraps there instead of making one giant capsule. Chosen by the icon, whatever `grp`
-- the script sent (the hub of 1.6 sends grp=flags for a penalty).
local MSG_IMG = { ["penalty"] = true, ["drive-through-pass"] = true, ["drive-through-pits"] = true, ["frozen-order"] = true, ["form-up"] = true, ["lane-choice"] = true, ["single-file"] = true, ["swap-due"] = true }   -- (2.0: the instructions go to the director's box too, with their short sentence of what to do)
local function groupOf(img) return MSG_IMG[img] and "msgs" or ALERT_IMG[img] and "alerts" or INFO_IMG[img] and "info" or "flags" end
local function newGroup() return { stack = newStack(), entries = {}, colPos = {}, drawnAt = -1e9 } end   -- entries: what is drawn this frame; colPos: where each column glides to
local groups = { flags = newGroup(), sec = newGroup() }   -- sec: the secondary row (opens as a capsule, folds to its icon, stays while it applies)   -- 2.0: one window for the track (Pista); the director's notices (penalties, drive-throughs, grp=msgs) go to the line under the delta window
local dirLines, dirOpen, dirShown = {}, 0, nil   -- the director's notices of this frame, and how far the delta window's line has unfolded (0..1)
local chipRow = { lines = {}, more = 0 }   -- what Pista cannot show as a capsule: up to 3 icons and "+N"
local STATE_RANK = { ["flag-red"] = 5, ["flag-fcy"] = 4, ["flag-vsc"] = 3, ["flag-yellow"] = 2, ["flag-yellow2"] = 2, ["flag-white"] = 1, ["winner"] = 6 }   -- how grave a track state is: only the gravest gets a capsule
local CRIT = { ["flag-black"] = true, ["flag-bw"] = true, ["flag-meatball"] = true }   -- personal and critical: never hidden, even past the two alerts
-- a track-limits banner that COUNTS a cut (its text says how many are left) is as critical as a black flag: never folded, whatever else is out; "under review" is not (it is a notice, not a count)
local function isCrit(l)
  if CRIT[l.img] then return true end
  if l.img ~= "track-limits" then return false end
  local t = ((l.title or "") .. " " .. (l.sub or "")):upper()
  return t:find("%d") ~= nil and not t:find("REVISI", 1, true) and not t:find("REVIEW", 1, true)   -- (a count in the text)
end
-- 2.0 Pista: ONE track state (the gravest), at most TWO alerts (a critical one always shows), and the rest as a row of up to 3 icons plus "+N".
local overSeq, overN = {}, 0   -- the order in which the secondary lines arrived (by id)
local function layout(lines)
  local states, alerts, infos, crit = {}, {}, {}, {}
  for _, l in ipairs(lines) do
    local g = ALERT_IMG[l.img] and "alerts" or l.grp or groupOf(l.img)   -- (the icon wins over the script's grp: the hub sends track-limits as grp=info and pit-soon / pit-now / swap-due as grp=flags, which would fold them into chips)
    if g == "alerts" then if isCrit(l) then crit[#crit + 1] = l else alerts[#alerts + 1] = l end
    elseif g == "info" then infos[#infos + 1] = l else states[#states + 1] = l end
  end
  local top = 1
  for i = 2, #states do if (STATE_RANK[states[i].img] or 1) > (STATE_RANK[states[top].img] or 1) then top = i end end
  local shown, over = {}, {}
  if states[top] then shown[1] = states[top] end
  for i, l in ipairs(states) do if i ~= top then over[#over + 1] = l end end
  local nal = math.max(2, #crit)
  local ordered = {}
  for _, l in ipairs(crit) do ordered[#ordered + 1] = l end
  for _, l in ipairs(alerts) do ordered[#ordered + 1] = l end
  for i, l in ipairs(ordered) do if i <= nal then shown[#shown + 1] = l else over[#over + 1] = l end end
  for _, l in ipairs(infos) do over[#over + 1] = l end
  local live = {}   -- 2.0: the secondary row shows the 3 NEWEST (in order of arrival, the newest at the right); the older ones are the "+N" and come back as a place frees up
  for _, l in ipairs(over) do
    live[l.id] = true
    if not overSeq[l.id] then overN = overN + 1; overSeq[l.id] = overN end
  end
  for id in pairs(overSeq) do if not live[id] then overSeq[id] = nil end end
  table.sort(over, function(a, b) return overSeq[a.id] < overSeq[b.id] end)
  local chips = {}
  for i = math.max(1, #over - 2), #over do chips[#chips + 1] = over[i] end
  return shown, chips, math.max(0, #over - 3)
end
local incoming, incomingAt = nil, -1e9   -- the lines a game script sent, and when
local aliveAt, langAt, lastLang, lastUnits = 0, 0, nil, nil
local calls = { pending = {}, nextAt = 0, seen = {} }   -- the radio calls to play, one after another
local audio = { status = "not tried", player = nil, siren = nil }
-- 1.6: a penalty (a cut counted, a drive-through, a time penalty, the black or the black-and-white flag) plays its own siren instead of the radio call, at its own volume (store.siren)
local PENALTY_IMG = { ["penalty"] = true, ["drive-through-pass"] = true, ["drive-through-pits"] = true, ["flag-black"] = true, ["flag-bw"] = true, ["track-limits"] = true }
local function isPenalty(l)
  if not PENALTY_IMG[l.img] then return false end
  local t = (l.title .. " " .. l.sub):upper()
  return not (t:find("REVISI", 1, true) or t:find("REVIEW", 1, true))   -- (under review is not a penalty yet: a cut, or any penalty, sounds only once it is counted)
end
local stat = { dwLines = 0, dwLast = 0, frames = 0, time = 0, fps = 0, worst = 0, worstNow = 0, created = 0, imgs = 0, imgsLast = 0, winCalls = 0, winRate = 0, delay = nil, delayMax = 0 }   -- measured by the app itself, from the time the game gives it each frame
local seenWin = { need = nil, got = nil, drawn = 0, maxDrawn = 0 }   -- what the banners window asked for and what the game gave it (diagnostics)

local DEMO = {
  es = { flag = { "AMARILLA", "PRECAUCION EN PISTA" }, blue = { "BANDERA AZUL", "DEJA PASAR AL MAS RAPIDO" }, limits = { "LIMITES DE PISTA", "LLEVAS 2/5 - TE QUEDAN 3" }, winner = { "GANADOR", "SOFIA RIOS" } },
  en = { flag = { "YELLOW", "CAUTION ON TRACK" }, blue = { "BLUE FLAG", "LET THE FASTER CAR THROUGH" }, limits = { "TRACK LIMITS", "2/5 - 3 LEFT" }, winner = { "WINNER", "SOFIA RIOS" } },
}
-- "varias" (store.demo == 2): eight banners of every kind, one more each second or two. The information ones fold to their icon 5 s after opening and stay as icons, the instructions and the winner keep
-- their text, so the pile-up and the "only the icon" state are on screen for a long while. A 40 s loop.
local MANY = {   -- id, icon, kind, colour, text key, from s, until s
  { "flag", "flag-yellow", "info", { 1, 0.757, 0.027 }, "yellow", 0, 32 },
  { "track-limits", "track-limits", "info", { 0.361, 0.42, 0.753 }, "limits", 1.5, 33 },
  { "pits", "pits-closed", "info", { 0.937, 0.325, 0.314 }, "pits", 3, 34 },
  { "white", "flag-white", "info", { 0.96, 0.96, 0.96 }, "white", 4.5, 35 },
  { "bw", "flag-bw", "action", { 0.741, 0.741, 0.741 }, "bw", 6, 36 },
  { "n-blue", "flag-blue", "action", { 0.161, 0.475, 1 }, "blue", 8, 31 },
  { "owed", "give-back", "action", { 1, 0.439, 0.263 }, "owed", 10, 29 },   -- (a give-back has its countdown: it ends before the flag)
  { "winner", "winner", "sticky", { 1, 0.835, 0.31 }, "winner", 12, 37 },
}
local MANY_TEXT = {
  es = { yellow = { "AMARILLA", "PRECAUCION EN PISTA" }, limits = { "LIMITES DE PISTA", "LLEVAS 2/5 - TE QUEDAN 3" }, pits = { "BOXES CERRADOS", "SOLO CON PERMISO DEL DIRECTOR" }, white = { "BLANCA", "ULTIMA VUELTA" },
         bw = { "NEGRA Y BLANCA", "ADVERTENCIA DE CONDUCTA" }, blue = { "BANDERA AZUL", "DEJA PASAR AL MAS RAPIDO" }, owed = { "DEVUELVE EL PUESTO", "A ANA - 23 S" }, winner = { "GANADOR", "SOFIA RIOS" } },
  en = { yellow = { "YELLOW", "CAUTION ON TRACK" }, limits = { "TRACK LIMITS", "2/5 - 3 LEFT" }, pits = { "PITS CLOSED", "DIRECTOR'S PERMISSION ONLY" }, white = { "WHITE", "LAST LAP" },
         bw = { "BLACK AND WHITE", "CONDUCT WARNING" }, blue = { "BLUE FLAG", "LET THE FASTER CAR THROUGH" }, owed = { "GIVE THE PLACE BACK", "TO ANA - 23 S" }, winner = { "WINNER", "SOFIA RIOS" } },
}
local function manyLines(t)
  local tx = MANY_TEXT[store.lang == "en" and "en" or "es"]
  local out = {}
  for _, m in ipairs(MANY) do
    if t >= m[6] and t < m[7] then out[#out + 1] = { id = m[1], img = m[2], kind = m[3], c = m[4], title = tx[m[5]][1], sub = tx[m[5]][2], ev = m[1] } end
  end
  return out
end

local MOVE_TEXT = { es = { "VENTANA DE PRUEBA", "ARRASTRALA Y APAGA" }, en = { "TEST WINDOW", "DRAG IT, THEN TURN OFF" } }
local function moveLines()   -- one per window (Pista, and a notice for the director's line); they are not passed to queueCalls: moving makes no sound
  local tx = MOVE_TEXT[store.lang == "en" and "en" or "es"]
  local function ln(id, img, c, grp) return { id = id, img = img, kind = "sticky", c = c, title = tx[1], sub = tx[2], ev = "move", grp = grp } end
  return { ln("move-flags", "flag-yellow", { 1, 0.757, 0.027 }, "flags"), ln("move-msgs", "penalty", { 0.741, 0.741, 0.741 }, "msgs") }
end

local function demoLines(t)
  local tx = DEMO[store.lang == "en" and "en" or "es"]
  local function ln(id, img, kind, c, key, ev) return { id = id, img = img, kind = kind, c = c, title = tx[key][1], sub = tx[key][2], ev = ev } end
  local out = {}
  if t >= 0 and t < 14 then out[#out + 1] = ln("flag", "flag-yellow", "info", { 1, 0.757, 0.027 }, "flag", "a") end
  if t >= 2 and t < 18 then out[#out + 1] = ln("n-blue", "flag-blue", "action", { 0.161, 0.475, 1 }, "blue", "b") end
  if t >= 4 and t < 10 then out[#out + 1] = ln("track-limits", "track-limits", "info", { 0.361, 0.42, 0.753 }, "limits", "cut2") end
  if t >= 6 and t < 25 then out[#out + 1] = ln("winner", "winner", "sticky", { 1, 0.835, 0.31 }, "winner", "w") end
  return out
end

-- ---- audio: the radio call of every new banner, in a queue so two that arrive together do not overlap -----------------------------------------------------------------------------------
local function play(slot, file, volume)   -- one player per sound, made the first time it is needed
  if not FOLDER then audio.status = "no app folder" return end
  local ok, err = pcall(function()
    if not audio[slot] then audio[slot] = ui.MediaPlayer(FOLDER .. "/" .. file) end
    audio[slot]:setVolume(volume / 100)
    pcall(function() audio[slot]:setCurrentTime(0) end)
    audio[slot]:play()
  end)
  audio.status = ok and "played" or ("error: " .. tostring(err))
end
local function playRadio() play("player", "radio.wav", store.sound) end
local function playSiren() play("siren", "penalty.wav", store.siren) end
local function playFanfare() play("fanfare", "winner.wav", store.sound) end   -- (the winner banner: «classic fanfare lick» by fvcalderan, CC0; the radio volume)

local function queueCalls(lines)
  local seen = calls.seen
  local ids, last, order = {}, {}, {}
  local fresh = {}
  for _, l in ipairs(lines) do   -- (two lines with the same id in one payload, like the stack: the newest wins; deciding on both made `seen` flip at every update and queued a radio call each time)
    if not last[l.id] then order[#order + 1] = l.id end
    last[l.id] = l
  end
  for _, id in ipairs(order) do
    local l = last[id]
    ids[l.id] = true
    local key = l.img .. "|" .. tostring(l.ev) .. (isPenalty(l) and "|p" or "")   -- (a cut under review that becomes counted keeps its ev: the penalty mark makes it new, so the siren sounds)
    if seen[l.id] ~= key then
      seen[l.id] = key
      local siren = isPenalty(l) and store.siren > 0
      if not l.silent and (siren or store.sound > 0) then fresh[#fresh + 1] = { id = l.id, siren = siren, fanfare = l.img == "winner" and not siren } end
    end
  end
  -- 2.0: one sound per burst. Banners that arrive in the same payload (a flag and its penalty, the start of a caution) sound once each KIND: one siren if any is a penalty, one fanfare if the winner is there,
  -- and one radio call when it is neither (not one per banner).
  local siren, fanfare, radio
  for _, c in ipairs(fresh) do
    if c.siren then siren = siren or c elseif c.fanfare then fanfare = fanfare or c else radio = radio or c end
  end
  if siren then calls.pending[#calls.pending + 1] = siren end
  if fanfare then calls.pending[#calls.pending + 1] = fanfare end
  if radio and not siren and not fanfare then calls.pending[#calls.pending + 1] = radio end
  for id in pairs(seen) do if not ids[id] then seen[id] = nil end end
end

-- ---- text as pictures of letters --------------------------------------------------------------------------------------------------------------------------------------------------------------------
-- font/<set>/<code in hex, 4 digits>.png: white letters on transparent, one picture per character, made at twice (t2, s2) or four times (t4, s4) the size they are drawn at. A monospace face: every letter
-- advances 0.6 em, so the width of a text is exact and it can be revealed letter by letter. The same files and layout as the Python draft (glyphs.py).
local ADV, LINE = 0.6, 1.32
local SETS = { t2 = 40, s2 = 24, t4 = 80, s4 = 48 }   -- set -> the pointsize it was rendered at
local KNOWN = {}
for c = 33, 126 do if c ~= 92 then KNOWN[c] = true end end
local function codepoints(s)   -- UTF-8 -> code points (what the manager writes has accents: "LÍMITES", "POSICIÓN")
  local out, i, n = {}, 1, #s
  while i <= n do
    local b = s:byte(i)
    local cp, len = 0x3F, 1
    if b < 0x80 then cp = b
    elseif b >= 0xC2 and b < 0xE0 then cp, len = (b - 0xC0) * 64 + ((s:byte(i + 1) or 0x80) - 0x80), 2
    elseif b >= 0xE0 and b < 0xF0 then cp, len = (b - 0xE0) * 4096 + ((s:byte(i + 1) or 0x80) - 0x80) * 64 + ((s:byte(i + 2) or 0x80) - 0x80), 3
    elseif b >= 0xF0 then len = 4 end
    out[#out + 1] = cp
    i = i + len
  end
  return out
end
for _, cp in ipairs(codepoints("áéíóúüñÁÉÍÓÚÜÑ¿¡·°ºªçÇàèìòùâêîôûäëïöÿÀÈÌÒÙÂÊÎÔÛÄËÏÖ€")) do KNOWN[cp] = true end
local cpCache, cpCount = {}, 0
local function codepointsCached(s)   -- a text is decoded once, not on every frame
  local c = cpCache[s]
  if c then return c end
  c = codepoints(s)
  if cpCount > 400 then cpCache, cpCount = {}, 0 end
  cpCache[s], cpCount = c, cpCount + 1
  return c
end
local pathCache = {}
local function glyphCode(cp) if cp == 32 then return nil end return KNOWN[cp] and cp or 0x3F end   -- a space only advances; a letter we have no picture for is a "?"
local function pickSet(kind, size) return size <= SETS[kind .. "2"] and (kind .. "2") or (kind .. "4") end
local function quadSize(set, size) local pt = SETS[set] return math.ceil(ADV * pt) * size / pt, math.ceil(LINE * pt) * size / pt end
local function glyphPath(set, code)   -- the path of a letter's picture, built once
  local t = pathCache[set]
  if not t then t = {}; pathCache[set] = t end
  local p = t[code]
  if not p then p = FOLDER .. "/font/" .. set .. "/" .. string.format("%04x", code) .. ".png"; t[code] = p end
  return p
end
-- The atlas (font/atlas-<set>.png): ONE picture per set with every letter on a grid of 16 columns, each cell with 1 px of transparent gutter around it, letters in code order; a letter is picked with texture
-- coordinates. Measured in the game: with a picture per letter the text of three or four banners at once did not show (each new banner appeared only when an earlier one folded its text away): the game
-- seems to limit the different pictures a window draws per frame. From the atlas ALL the text is two pictures, and the letters of a line are drawn with the same texture one after another.
local ATLAS_COLS = 16
local codeList, codeIndex = {}, {}
for c in pairs(KNOWN) do codeList[#codeList + 1] = c end
table.sort(codeList)
for i, c in ipairs(codeList) do codeIndex[c] = i - 1 end
local ATLAS_ROWS = math.ceil(#codeList / ATLAS_COLS)
local atlasPaths, uvCache = {}, {}
local function atlasPath(set) local p = atlasPaths[set]; if not p then p = FOLDER .. "/font/atlas-" .. set .. ".png"; atlasPaths[set] = p end return p end
local function glyphUV(set, code)   -- the two corners (texture coordinates) of a letter's cell
  local t = uvCache[set]
  if not t then t = {}; uvCache[set] = t end
  local u = t[code]
  if not u then
    local pt = SETS[set]
    local cw, ch = math.ceil(ADV * pt), math.ceil(LINE * pt)
    local pw, ph = cw + 2, ch + 2
    local i = codeIndex[code]
    local col, row = i % ATLAS_COLS, math.floor(i / ATLAS_COLS)
    local aw, ah = ATLAS_COLS * pw, ATLAS_ROWS * ph
    u = { vec2((col * pw + 1) / aw, (row * ph + 1) / ah), vec2((col * pw + 1 + cw) / aw, (row * ph + 1 + ch) / ah) }
    t[code] = u
  end
  return u[1], u[2]
end
local function atlasCodeAt(set, ux, uy)   -- the inverse, for the tests: which letter does a texture coordinate point at
  local pt = SETS[set]
  local cw, ch = math.ceil(ADV * pt), math.ceil(LINE * pt)
  local pw, ph = cw + 2, ch + 2
  local col, row = math.floor(ux * ATLAS_COLS * pw / pw + 1e-6), math.floor(uy * ATLAS_ROWS * ph / ph + 1e-6)
  return codeList[row * ATLAS_COLS + col + 1]
end

local canCache, canCount = {}, 0
local function canGlyph(text)   -- every character of the text has a picture (a space only advances)
  local r = canCache[text]
  if r ~= nil then return r end
  r = true
  for _, cp in ipairs(codepointsCached(text)) do if cp ~= 32 and not KNOWN[cp] then r = false break end end
  if canCount > 400 then canCache, canCount = {}, 0 end
  canCache[text], canCount = r, canCount + 1
  return r
end

local function glyphWidth(text, size) return #codepointsCached(text) * ADV * size end
-- The letters sit on a common baseline 1.02 em below the top of their picture, capitals 0.73 em tall (measured on the pictures); to put the TOP of the capitals at `capTop` px the picture goes
-- up by the 0.29 em above them. The capitals of the title start 10 px under the capsule's top, the subtitle's 33 px (as DirectWrite drew them).
local ASC, CAP = 1.02, 0.73
local function glyphY(capTop, size) return capTop - (ASC - CAP) * size end

local allGlyphs = {}   -- the pictures the mode in use may draw (and the icons), asked for a few per frame so they are loaded before they are needed
local ICON_NAMES = { "drive-through-pass", "drive-through-pits", "drs-off", "drs-on", "flag-black", "flag-blue", "flag-bw", "flag-checkered", "flag-fcy", "flag-green", "flag-meatball", "flag-red", "flag-vsc", "flag-white", "flag-yellow",
                     "flag-yellow2", "free-pass", "give-back", "one-to-go", "pace-car", "pits-closed", "pits-open", "restart-lap", "track-limits", "two-to-go", "wave-around", "winner",
                     "danger-ahead", "neutral-grace", "frozen-order", "form-up", "penalty", "pit-limit", "lane-choice", "single-file", "rolling-start",
                     "pit-soon", "pit-now", "swap-count", "swap-due" }
local preload = { i = 0, ready = 0, mode = nil }
local function rebuildPreload()
  allGlyphs = {}
  preload.i, preload.ready, preload.mode = 0, 0, store.glyph
  if not FOLDER then return end
  for _, n in ipairs(ICON_NAMES) do allGlyphs[#allGlyphs + 1] = FOLDER .. "/icons/ico-" .. n .. ".png"; allGlyphs[#allGlyphs + 1] = FOLDER .. "/icons/2x/ico-" .. n .. ".png" end
  if store.glyph == 2 then
    for _, set in ipairs({ "t2", "s2", "t4", "s4" }) do allGlyphs[#allGlyphs + 1] = atlasPath(set) end
  elseif store.glyph == 1 then
    for _, set in ipairs({ "t2", "s2", "t4", "s4" }) do for _, c in ipairs(codeList) do allGlyphs[#allGlyphs + 1] = glyphPath(set, c) end end
  end
end
local function preloadStep()
  if preload.mode ~= store.glyph then rebuildPreload() end
  for _ = 1, 24 do
    if preload.i >= #allGlyphs then return end
    preload.i = preload.i + 1
    if safe(ui.isImageReady, allGlyphs[preload.i]) then preload.ready = preload.ready + 1 end   -- (asking starts the loading)
  end
end

-- the text at (x, y) as letters; only what falls inside `reveal` px is drawn (a clip rectangle cuts the last, partial letter; without one only whole letters are drawn)
local function drawGlyphText(x, y, text, kind, size, rgba, reveal, clipped)
  local set = pickSet(kind, size)
  local gw, gh = quadSize(set, size)
  local adv = ADV * size
  for i, cp in ipairs(codepointsCached(text)) do
    local gx = x + (i - 1) * adv
    if clipped and gx >= x + reveal or (not clipped) and gx + adv > x + reveal then break end
    local code = glyphCode(cp)
    if code then
      stat.imgs = stat.imgs + 1
      if store.glyph == 2 then
        local u1, u2 = glyphUV(set, code)
        safe(ui.drawImage, atlasPath(set), vec2(gx, y), vec2(gx + gw, y + gh), rgba, u1, u2)
      else
        safe(ui.drawImage, glyphPath(set, code), vec2(gx, y), vec2(gx + gw, y + gh), rgba)
      end
    end
  end
end
local function useGlyphs() return (store.glyph == 1 or store.glyph == 2) and FOLDER ~= nil end

-- ---- the game's calls: the hook for the script's lines, and the heartbeat/language we answer with -----------------------------------------------------------------------------------------
safe(function()
  ac.onSharedEvent(KEY_LINES, function(data)
    local lines = parseLines(data)
    if lines then incoming, incomingAt = lines, clock end
  end)
end)

local delta, deltaAt, deltaDrawnAt = nil, -1e9, -1e9   -- what the script last sent for the delta window, and when
safe(function()
  ac.onSharedEvent(KEY_DELTA, function(data)
    local d = parseDelta(data)
    if d == false then delta = nil elseif d then delta, deltaAt = d, clock end
  end)
end)

-- 2.0: the stop and go this car owes ("acc=2.0;need=5": seconds stood still of the seconds to stand; "" = none), for the delta window's clock
local stopgo, stopgoAt = nil, -1e9
local function parseStopgo(payload)
  if payload == "" then return false end
  if type(payload) ~= "string" or #payload > 60 then return nil end
  local f = {}
  for k, v in payload:gmatch("(%a+)=([^;]*)") do f[k] = v end
  local acc, need = tonumber(f.acc), tonumber(f.need)
  if not acc or not need or acc ~= acc or need ~= need or need < 1 or need > 60 or acc < 0 or acc > need + 1 then return nil end
  return { acc = math.min(acc, need), need = need }
end
safe(function()
  ac.onSharedEvent("HLH.Stopgo.state", function(data)
    local d = parseStopgo(data)
    if d == false then stopgo = nil elseif d then stopgo, stopgoAt = d, clock end
  end)
end)

local function broadcast(key, data) return safe(function() ac.broadcastSharedEvent(key, data) return true end) end

function script.update(dt)
  local raw = dt or 0
  stat.frames, stat.time, stat.worstNow = stat.frames + 1, stat.time + raw, math.max(stat.worstNow, raw)
  if stat.time >= 1 then stat.fps, stat.worst, stat.winRate, stat.frames, stat.time, stat.worstNow, stat.winCalls = stat.frames / stat.time, stat.worstNow, stat.winCalls / stat.time, 0, 0, 0, 0 end
  dt = clamp(dt or 0, 0, 0.1)
  clock = clock + dt
  local live = incoming and clock - incomingAt < 1.0
  if not live then incoming = nil end
  local lines
  if live then lines = incoming
  elseif store.demo == 1 then demoT = (demoT + dt) % 26; lines = demoLines(demoT)
  elseif store.demo == 2 then demoT = (demoT + dt) % 40; lines = manyLines(demoT)
  else lines = {} end
  queueCalls(lines)
  if moving then local all = {}; for _, l in ipairs(lines) do all[#all + 1] = l end; for _, l in ipairs(moveLines()) do all[#all + 1] = l end; lines = all end   -- (after queueCalls: no sound)
  if #calls.pending > 0 and clock >= calls.nextAt then
    local c = table.remove(calls.pending, 1)
    if c.siren then calls.nextAt = clock + 1.5; playSiren()   -- (the siren and the fanfare are longer: the next call waits for them; penalty.wav lasts 1.5 s, winner.wav 2.9 s)
    elseif c.fanfare then calls.nextAt = clock + 2.9; playFanfare()
    else calls.nextAt = clock + 0.4; playRadio() end
  end
  local per, track = { flags = {} }, {}
  dirLines = {}
  for _, l in ipairs(lines) do
    local sgTxt = (tostring(l.title) .. " " .. tostring(l.sub)):lower()
    local serving = stopgo and clock - stopgoAt < 1.0 and stopgo.acc > 0   -- (standing still in the pit lane with the clock running)
    if serving and (l.id == "stopgo" or (l.img == "penalty" and sgTxt:find("stop & go", 1, true) and not (sgTxt:find("cumpl", 1, true) or sgTxt:find("served", 1, true)))) then   -- (2.0: once it is being served the delta window's clock says it; the text line and the notice that gave it would only repeat it. On the track they stay: they tell the driver to come in)
    elseif MSG_IMG[l.img] or l.grp == "msgs" then dirLines[#dirLines + 1] = l else track[#track + 1] = l end
  end
  per.flags, chipRow.lines, chipRow.more = layout(track)
  per.sec = {}
  for i, l in ipairs(chipRow.lines) do local c = {}; for kk, vv in pairs(l) do c[kk] = vv end; c.kind = "info"; per.sec[i] = c end   -- (every secondary line opens with what it means and folds to its small icon after 5 s, whatever its kind)
  dirOpen = clamp(dirOpen + (#dirLines > 0 and 1 or -1) * dt / 0.35, 0, 1)
  for name, gr in pairs(groups) do
    gr.entries = stackUpdate(gr.stack, per[name], dt)
    for _, e in ipairs(gr.entries) do if not e.born then e.born = clock end end
  end
  preloadStep()
  if clock - aliveAt >= 0.25 then   -- the script keeps drawing the banners itself unless this beats: the window can be hidden or closed
    aliveAt = clock
    if clock - groups.flags.drawnAt < 0.5 then   -- the payload says which windows are open (the script draws itself the banners of a group that is not, when the main one is not either)
      local open = {}
      open[1] = "flags"
      if (clock - deltaDrawnAt < 0.5) or (delta and clock - deltaAt < 1.0) or (stopgo and clock - stopgoAt < 1.0) or #dirLines > 0 then open[#open + 1] = "delta" end
      broadcast(KEY_ALIVE, table.concat(open, ","))
    end
  end
  if store.lang ~= lastLang or store.units ~= lastUnits or clock - langAt >= 2 then langAt, lastLang, lastUnits = clock, store.lang, store.units; broadcast(KEY_LANG, store.lang); broadcast(KEY_UNITS, store.units == "mph" and "mph" or "kmh"); broadcast("HLH.Banners.version", "2.0") end   -- (the hub tells the server, which says when there is a newer release: keep it equal to the manifest)
end

-- ---- drawing: ImGui through CSP's ui.*, inside the window's own area -----------------------------------------------------------------------------------------------------------------------------
local PAD, BADGE, CAPH, GAP, RAD = 6, 44, 56, 10, 14
local TITLE, SUB = 18, 11   -- the sizes DirectWrite used: the face is monospace (0.6 em), so a text is exactly as wide in letters as it was in DirectWrite
local function haveClip() return type(ui.pushClipRect) == "function" and type(ui.popClipRect) == "function" end
local function textWidth(text, size)
  if useGlyphs() and canGlyph(text) then return glyphWidth(text, size) end   -- exact: the face is monospace
  local w = safe(function() return ui.measureDWriteText(text, size).x end)   -- (a text with a character that has no picture: DirectWrite, measured)
  return w or (#text * size * 0.62)
end
-- 1.7: icons at 64 px (icons/) and 128 px (icons/2x/): the picture closest above the size it is drawn at, so it is never enlarged (blurry) nor shrunk too much (jagged)
local function iconPath(img, px) return FOLDER and (FOLDER .. (px > 64 and "/icons/2x/ico-" or "/icons/ico-") .. img .. ".png") or nil end

-- 1.7: a long sub line (the reason of a penalty) wraps at SUB_CHARS letters, up to SUB_MAX lines, instead of one giant capsule; each extra line makes the capsule SUB_LH taller
local SUB_CHARS, SUB_MAX, SUB_LH = 30, 4, 13
local function ulen(t) return #(t:gsub("[\128-\191]", "")) end
local function wrapSub(text)
  local out, cur = {}, ""
  for word in text:gmatch("%S+") do
    if cur ~= "" and ulen(cur) + 1 + ulen(word) > SUB_CHARS and #out < SUB_MAX - 1 then out[#out + 1] = cur; cur = word
    else cur = cur == "" and word or (cur .. " " .. word) end
  end
  out[#out + 1] = cur
  return out
end
local function subLines(l) if not l.subs then l.subs = wrapSub(l.sub or "") end return l.subs end
local function capH(l) return CAPH + (#subLines(l) - 1) * SUB_LH end

local function subWidth(l, k) local w = 0; for _, t in ipairs(subLines(l)) do w = math.max(w, textWidth(t, SUB * k)) end return w end
local function fullWidth(l, k) return (PAD * 2 + BADGE + GAP) * k + math.max(textWidth(l.title, TITLE * k), subWidth(l, k)) + 10 * k + 4 end

local function capWidth(e, k)   -- the width of a capsule as it is drawn right now (an icon alone is narrow, one with its text out is wide)
  local c, l = e.cap, e.line
  local tw = (math.max(textWidth(l.title, TITLE * k), subWidth(l, k)) + 10 * k) * c.w
  return ((PAD * 2 + BADGE) * k + (tw > 1 and (GAP * k + tw) or 0)) * c.scale + 4
end

-- One line of text. Letters from the pictures (instant, also for a counter that changes every second) when every character has one; DirectWrite, which handles any alphabet but is built by the game the
-- first time it sees a text, only for the lines that need it (a name in Cyrillic) or when asked ("Texto: DirectWrite").
local function drawLine(x, yGlyph, yDw, text, kind, size, rgba, reveal, clipped, wholePanel)
  if text == "" then return end
  if useGlyphs() and canGlyph(text) then
    drawGlyphText(x, yGlyph, text, kind, size, rgba, reveal, clipped)
  elseif clipped or wholePanel then   -- (DirectWrite cannot be revealed letter by letter: without a clip it is drawn only once the panel is fully open)
    local pushed = FONT and (pcall(ui.pushDWriteFont, FONT))
    ui.setCursor(vec2(x, yDw))
    safe(ui.dwriteText, text, size, rgba)
    if pushed then pcall(ui.popDWriteFont) end
    stat.dwLines = stat.dwLines + 1
  end
end

local function rgbmO(r, g, b, a) return rgbm(r, g, b, a * math.max(40, math.min(100, store.opacity or 100)) / 100) end   -- (the delta window's colours, at the driver's opacity)
local function drawCapsule(e, k, x0)   -- at x0, the top-left of its place in the window (its column and row)
  if not e.firstDraw then e.firstDraw = clock; stat.delay = e.firstDraw - (e.born or clock); stat.delayMax = math.max(stat.delayMax, stat.delay) end   -- (how long a banner waited from its creation to its first drawing)
  local c, l = e.cap, e.line
  local col = l.c
  local textW = math.max(textWidth(l.title, TITLE * k), subWidth(l, k)) + 10 * k
  local tw = textW * c.w
  local sc, fade = c.scale, c.fade * math.max(40, math.min(100, store.opacity or 100)) / 100
  local W = (PAD * 2 + BADGE) * k + (tw > 1 and (GAP * k + tw) or 0)
  local H0 = capH(l) * k
  local w, h = W * sc, H0 * sc
  local p1 = x0 + vec2(2, 2 + (H0 - h) / 2)
  local p2 = p1 + vec2(w, h)
  ui.drawRectFilled(p1, p2, rgbm(0.047, 0.047, 0.055, 0.94 * fade), RAD * k * sc)
  safe(ui.drawRect, p1, p2, rgbm(col[1], col[2], col[3], fade), RAD * k * sc, nil, 2)
  local bs = BADGE * k * c.pop * sc
  local bc = p1 + vec2(PAD * k * sc + BADGE * k * sc / 2, h / 2)
  local b1, b2 = bc - vec2(bs / 2, bs / 2), bc + vec2(bs / 2, bs / 2)
  ui.drawRectFilled(b1, b2, rgbm(col[1], col[2], col[3], fade), 11 * k * sc)
  local ip = iconPath(l.img, bs * 0.72)
  if ip and safe(ui.isImageReady, ip) then
    local i1, i2 = b1 + vec2(bs * 0.14, bs * 0.14), b2 - vec2(bs * 0.14, bs * 0.14)
    if c.pop == 1 and sc == 1 then i1, i2 = vec2(math.floor(i1.x + 0.5), math.floor(i1.y + 0.5)), vec2(math.floor(i2.x + 0.5), math.floor(i2.y + 0.5)) end   -- (at rest on whole pixels: a picture between pixels is drawn soft)
    safe(ui.drawImage, ip, i1, i2, rgbm(1, 1, 1, fade))
  end
  if tw > 1 and sc == 1 then   -- the text, inside its own clip: nothing is ever drawn outside the panel (without a clip it is drawn only once the panel is fully open)
    local t1 = p1 + vec2((PAD + BADGE + GAP) * k, 0)
    local t2 = vec2(p2.x - 4, p2.y)
    -- (whether it worked is the first result of pcall: the game's push calls return nothing, so their own result says nothing; taking it as "pushed" left a clip rectangle open on every frame
    -- and every banner below a banner with text was cut away)
    local clipped = haveClip() and (pcall(ui.pushClipRect, t1, t2, true))
    local whole = c.w >= 0.999
    drawLine(t1.x, p1.y + glyphY(10, TITLE) * k, p1.y + 5 * k, l.title, "t", TITLE * k, rgbm(1, 1, 1, fade), tw - 4 * k, clipped, whole)
    for i, t in ipairs(subLines(l)) do
      local dy = (i - 1) * SUB_LH
      drawLine(t1.x, p1.y + (glyphY(33, SUB) + dy) * k, p1.y + (30 + dy) * k, t, "s", SUB * k, rgbm(0.68, 0.71, 0.76, fade), tw - 4 * k, clipped, whole)
    end
    if clipped then ui.popClipRect() end
  end
end

local SEC_K = 0.62
local flagsExtra = 0   -- the room the main group kept for one more banner, when the secondary row goes in between
local function drawGroup(name, dt, rowsOverride)
  local gr = groups[name]
  local entries, colPos = gr.entries, gr.colPos
  gr.drawnAt = clock
  stat.winCalls = stat.winCalls + 1
  local k0 = store.scale
  local k = name == "sec" and k0 * SEC_K or k0   -- (the secondary row is drawn smaller: small icons, and the text of what each means while it is open)
  local x0 = ui.getCursor()
  local rows = rowsOverride or math.max(1, store.rows or 8)
  local slot = (CAPH + 8) * k
  -- A column is as wide as its widest capsule as drawn this frame; when all capsules fold to icons it occupies only an icon's width (~56-70 px)
  -- and the next column glides smoothly to sit right beside it, leaving no awkward empty void. A capsule with a wrapped reason is taller: the ones under it move down.
  local ci, acc, colH = 0, 0, 0
  for first = 1, math.max(1, #entries), rows do
    ci = ci + 1
    local last = math.min(first + rows - 1, #entries)
    local colW = 0
    for i = first, last do colW = math.max(colW, capWidth(entries[i], k)) end
    local p = colPos[ci] or acc
    if acc > p then p = acc else p = p + (acc - p) * math.min(1, (dt or 0.016) * 12) end   -- (1.7: to the right at once, never over the one before as it opens; to the left it glides)
    colPos[ci] = p
    local y = 0
    for i = first, last do drawCapsule(entries[i], k, x0 + vec2(p, y)); y = y + (capH(entries[i].line) + 8) * k end
    colH = math.max(colH, y)
    acc = acc + colW + (colW > 0 and (name == "sec" and 2 or 10) * k or 0)   -- (the icons of the secondary row sit close)
  end
  for j = ci + 1, #colPos do colPos[j] = nil end
  local width = math.max(acc, 60 * k, 300 * k * (#entries == 0 and 1 or 0))
  local needH = math.max(colH, slot)
  local chipH = 0
  if name == "sec" and chipRow.more > 0 then   -- the secondary row holds 3 lines: what does not fit is "+N" at its end
    local k = k0
    local cs = 34 * k * SEC_K
    local cx, cy = x0.x + acc + 2, x0.y
    do
      local t = "+" .. chipRow.more
      local pw, ph = (#t * ADV * 12 + 14) * k, 22 * k
      ui.drawRectFilled(vec2(cx, cy + (cs - ph) / 2), vec2(cx + pw, cy + (cs + ph) / 2), rgbmO(1, 1, 1, 1), ph / 2)
      drawGlyphText(cx + 7 * k, cy + (cs - ph) / 2 + (ph - 12 * k) / 2, t, "s", 12 * k, rgbmO(0.06, 0.06, 0.07, 1), 1e9, false)
      cx = cx + pw + 6 * k
    end
    chipH = cs + 8 * k
    width = math.max(width, cx - x0.x)
  end
  if store.reserve == 1 then
    -- A banner drawn outside the window's rectangle is cut by the game until the window has grown, so a new banner could open (0.55 s) unseen and appear all at once: the window has the room of
    -- what is on screen with its text out, plus one more banner (where the next one opens); its size does not follow the unfolding text. 1.7: no longer the room of the whole grid (8 banners in two
    -- columns of 400 px: a giant square on the screen, said the drivers).
    local fullW = 300 * k
    for _, e in ipairs(entries) do fullW = math.max(fullW, fullWidth(e.line, k)) end
    if rows == 1 then   -- horizontal: every banner with its text out side by side, and one more to the right
      width = fullW
      for _, e in ipairs(entries) do width = width + fullWidth(e.line, k) + 10 * k end
      needH = math.max(colH, slot)
    else   -- vertical: the columns in use (one, almost always) as wide as the widest banner, and one more banner under them
      local cols = math.ceil((#entries + 1) / rows)
      width, needH = cols * fullW + (cols - 1) * 10 * k, colH + slot
    end
  end
  needH = math.max(needH, colH + chipH)
  if name == "flags" then   -- (2.0: the secondary row sits right under the last banner; the room kept for the next one goes under that row, not between the two)
    flagsExtra = (#groups.sec.entries > 0) and math.max(0, needH - colH - 6 * k0) or 0
    if flagsExtra > 0 then needH = colH + 6 * k0 end
  end
  ui.setCursor(x0 + vec2(0, needH))
  ui.dummy(vec2(width, 2))
  stat.imgsLast, stat.imgs = stat.imgs, 0
  stat.dwLast, stat.dwLines = stat.dwLines, 0
  if store.info == 1 then   -- numbers under the banners: what the app has, what it draws, how fast the game runs it, what window it asked for and got
    local ws0 = safe(ui.windowSize)
    ui.text(string.format("entradas=%d  fps=%.0f (peor %.0f ms)  llamadas a la ventana=%.0f/s  letras/fotograma=%d  lineas DirectWrite=%d  pido %dx%d  tengo %s", #entries, stat.fps, stat.worst * 1000, stat.winRate, stat.imgsLast, stat.dwLast, width, needH, ws0 and string.format("%dx%d", ws0.x, ws0.y) or "?"))
    ui.text(string.format("retraso creada->dibujada: ultimo %.2f s, maximo %.2f s", stat.delay or 0, stat.delayMax))
    for i, e in ipairs(entries) do   -- one line per banner: where the app puts it and in which state
      local c = e.cap
      ui.text(string.format("%d %-12s %-5s w=%.2f pop=%.2f esc=%.2f op=%.2f  col %d fila %d", i, e.id, c.s, c.w, c.pop, c.scale, c.fade, math.floor((i - 1) / rows), (i - 1) % rows))
    end
  end
  if name == "flags" then
    seenWin.need, seenWin.drawn = { width, needH }, #entries   -- (and what the game really gave the window: it can be less than it asked for)
    seenWin.maxDrawn = math.max(seenWin.maxDrawn, #entries)
    local ws = safe(ui.windowSize)
    if ws then seenWin.got = { ws.x, ws.y } end
  end
end

-- ---- the delta counter: the number, a bar from zero, the 20 sectors and strikes; drawn in windowDelta or fallback in windowBanners ----
local function deltaDemo(t)   -- (shown while the script sends nothing, so the window can be found and moved: a slow lap, then a fast stretch that earns the two strikes)
  local ph = t % 24
  local d = ph < 10 and (0.1 + ph * 0.07) or (0.8 - (ph - 10) * 0.16)
  d = math.max(-1.1, d)
  local res = {}
  for i = 1, 20 do res[i] = i < math.floor(ph / 24 * 20) + 1 and (i > 12 and d < -0.2 and "0" or "1") or "." end
  return { d = d, n = d < -0.2 and (ph > 18 and 2 or 1) or 0, sec = math.floor(ph / 24 * 20) % 20 + 1, tol = 0.2, cap = 0.8, v = 62, res = table.concat(res), j = d, lim = 0, need = 2 }
end
local SG_COL = { 0.95, 0.45, 0.15 }
local function renderClock(x0, allowDemo)
  local k = store.scale
  local vsc = delta and clock - deltaAt < 1.0 and delta or nil
  local sg = stopgo and clock - stopgoAt < 1.0 and stopgo or nil
  if not vsc and not sg and allowDemo and (store.demo ~= 0 or moving) then vsc = deltaDemo(clock) end   -- (the demo only in the delta window itself, never as the main window's fallback)
  if not vsc and not sg then return 300 * k, 0 end
  -- 2.0: two bars. The delta of a VSC / FCY (with its 20 sectors) and the clock of the stop and go. The big number is the stop and go's seconds left (-5 ... 0) while only it runs, the delta when a VSC / FCY
  -- is out (the stop and go keeps counting underneath, in its own bar).
  local W = 300 * k
  local Hh = ((vsc and 104 or 76) + (vsc and sg and 30 or 0)) * k
  local clip = haveClip()
  if clip then ui.pushClipRect(x0, x0 + vec2(W, Hh)) end
  local en = store.lang == "en"
  local grey = { 0.68, 0.71, 0.76 }
  ui.drawRectFilled(x0, x0 + vec2(W, Hh), rgbmO(0.047, 0.047, 0.055, 0.94), 12 * k)
  pcall(ui.drawRect, x0, x0 + vec2(W, Hh), rgbmO(0.165, 0.173, 0.192, 1), 12 * k, nil, 1)
  local by = x0.y + 50 * k
  local function bar(y, frac, col, fromMid, d)   -- a bar of the window's width: from the left (a clock) or from the middle (a delta)
    ui.drawRectFilled(vec2(x0.x + 12 * k, y), vec2(x0.x + W - 12 * k, y + 8 * k), rgbmO(0.106, 0.114, 0.133, 1), 4 * k)
    local mid, half = x0.x + W / 2, (W - 24 * k) / 2
    if fromMid then
      local len = clamp(math.abs(d) / math.max(frac, 1.2), 0, 1) * half
      ui.drawRectFilled(vec2(d >= 0 and mid or mid - len, y), vec2(d >= 0 and mid + len or mid, y + 8 * k), rgbmO(col[1], col[2], col[3], 1), 4 * k)
      ui.drawRectFilled(vec2(mid - 1, y - 2 * k), vec2(mid + 1, y + 10 * k), rgbmO(1, 1, 1, 0.6), 0)
    elseif frac > 0 then
      ui.drawRectFilled(vec2(x0.x + 12 * k, y), vec2(x0.x + 12 * k + clamp(frac, 0, 1) * 2 * half, y + 8 * k), rgbmO(col[1], col[2], col[3], 1), 4 * k)
    end
  end
  local function right(text, y, size, col, a) drawGlyphText(x0.x + W - 12 * k - #text * ADV * size, y, text, "s", size, rgbmO(col[1], col[2], col[3], a or 1), 1e9, false) end
  if vsc then
    local col = vsc.j > 0.15 and { 0.263, 0.627, 0.278 } or vsc.j >= -vsc.tol and { 1, 0.757, 0.027 } or { 0.898, 0.224, 0.208 }   -- (the colour and the hint follow what the judge counts; the number is the real delta)
    drawGlyphText(x0.x + 12 * k, x0.y + 9 * k, string.format("DELTA %d/20", vsc.sec), "s", 11 * k, rgbmO(grey[1], grey[2], grey[3], 1), 1e9, false)
    local num = string.format("%s%.2f", vsc.d >= 0 and "+" or "-", math.abs(vsc.d))
    local size = 36 * k
    drawGlyphText(x0.x + W - 12 * k - #num * ADV * size, x0.y + 4 * k, num, "t", size, rgbmO(col[1], col[2], col[3], 1), 1e9, false)
    bar(by, vsc.cap, col, true, vsc.d)
    local cw = (W - 24 * k - 19 * 2 * k) / 20   -- the 20 sectors
    for i = 1, 20 do
      local r = vsc.res:sub(i, i)
      local c = r == "1" and { 0.263, 0.627, 0.278 } or r == "0" and { 0.898, 0.224, 0.208 } or { 0.165, 0.173, 0.2 }
      local cx = x0.x + 12 * k + (i - 1) * (cw + 2 * k)
      ui.drawRectFilled(vec2(cx, by + 17 * k), vec2(cx + cw, by + 25 * k), rgbmO(c[1], c[2], c[3], 1), 2 * k)
      if i == vsc.sec then pcall(ui.drawRect, vec2(cx - 1, by + 16 * k), vec2(cx + cw + 1, by + 26 * k), rgbmO(1, 1, 1, 1), 2 * k, nil, 1) end
    end
    local hint = vsc.j < -vsc.tol and (en and "SLOW DOWN" or "REDUCE") or vsc.j < 0.15 and (en and "AT THE LIMIT" or "AL LIMITE") or ""
    drawGlyphText(x0.x + 12 * k, x0.y + 82 * k, hint, "s", 11 * k, rgbmO(col[1], col[2], col[3], 1), 1e9, false)
    local st = vsc.lim > 0 and limText(vsc.lim, en) or ((en and "STRIKES " or "AVISOS ") .. vsc.n .. "/" .. vsc.need)   -- (a delta by speed shows the limit; one by sectors, its strikes)
    right(st, x0.y + 82 * k, 11 * k, vsc.lim > 0 and { 1, 1, 1 } or grey)
    if sg then   -- the clock keeps counting under a VSC / FCY: its own row, small
      local y = x0.y + 104 * k
      drawGlyphText(x0.x + 12 * k, y + 2 * k, "STOP & GO", "s", 11 * k, rgbmO(SG_COL[1], SG_COL[2], SG_COL[3], 1), 1e9, false)
      right(string.format("%d / %d s", math.floor(sg.acc), sg.need), y + 2 * k, 11 * k, SG_COL)
      bar(y + 16 * k, sg.acc / sg.need, SG_COL, false)
    end
  else   -- only the stop and go: its seconds left, counting down to 0, and its bar filling
    local left = math.max(0, math.ceil(sg.need - sg.acc - 1e-6))
    drawGlyphText(x0.x + 12 * k, x0.y + 9 * k, "STOP & GO", "s", 11 * k, rgbmO(grey[1], grey[2], grey[3], 1), 1e9, false)
    local num = left == 0 and "0" or ("-" .. left)
    local size = 36 * k
    drawGlyphText(x0.x + W - 12 * k - #num * ADV * size, x0.y + 4 * k, num, "t", size, rgbmO(SG_COL[1], SG_COL[2], SG_COL[3], 1), 1e9, false)
    bar(by, sg.acc / sg.need, SG_COL, false)
    drawGlyphText(x0.x + 12 * k, x0.y + 62 * k, en and "STAND STILL IN YOUR BOX" or "QUIETO EN TU BOX", "s", 11 * k, rgbmO(SG_COL[1], SG_COL[2], SG_COL[3], 1), 1e9, false)
    right(string.format("%d / %d s", math.floor(sg.acc), sg.need), x0.y + 62 * k, 11 * k, grey)
  end
  if clip then ui.popClipRect() end
  return W, Hh
end

-- 2.0: the director's box under the delta (the clock): up to DIR_MAX notices AT ONCE, one under the other (each its own capsule, no rotation), unfolding downwards when there is one and gone when there is none
local DIR_MAX = 3
local function renderDelta(x0, allowDemo)
  local k = store.scale
  local W, Hh = renderClock(x0, allowDemo)
  local n = #dirLines
  if n == 0 and dirOpen <= 0 then return W, Hh end
  local list = {}
  if n > 0 then for i = 1, math.min(DIR_MAX, n) do list[i] = dirLines[i] end; dirShown = list else list = dirShown or {} end   -- (while it folds away it keeps drawing the last ones)
  if #list == 0 then return W, Hh end
  local hs, H = {}, 0
  for i, l in ipairs(list) do hs[i] = (30 + SUB_LH * #subLines(l) + 2) * k; H = H + hs[i] + (i > 1 and 4 * k or 0) end
  local y0 = x0 + vec2(0, Hh > 0 and Hh + 6 * k or 0)
  local e = easeOut(dirOpen)
  local clip = haveClip() and (pcall(ui.pushClipRect, y0, y0 + vec2(W, H * e), true))
  local yy = 0
  for i, l in ipairs(list) do
    local subs, c, top = subLines(l), l.c, y0 + vec2(0, yy)
    ui.drawRectFilled(top, top + vec2(W, hs[i]), rgbmO(0, 0, 0, 0.72 * e), 8 * k)
    ui.drawRectFilled(top, top + vec2(4 * k, hs[i]), rgbmO(c[1], c[2], c[3], e), 2 * k)
    drawLine(top.x + 14 * k, top.y + glyphY(8, 14) * k, top.y + 5 * k, l.title, "t", 14 * k, rgbmO(1, 1, 1, e), 1e9, clip, true)
    for j2, t in ipairs(subs) do
      local dy = (j2 - 1) * SUB_LH
      drawLine(top.x + 14 * k, top.y + (glyphY(26 + dy, SUB)) * k, top.y + (24 + dy) * k, t, "s", SUB * k, rgbmO(0.68, 0.71, 0.76, e), 1e9, clip, true)
    end
    yy = yy + hs[i] + 4 * k
  end
  if clip then ui.popClipRect() end
  return W, (Hh > 0 and Hh + 6 * k or 0) + H * e
end

function script.windowBanners(dt)
  drawGroup("flags", dt)
  if #groups.sec.entries > 0 then drawGroup("sec", dt, 1); if flagsExtra > 0 then ui.dummy(vec2(1, flagsExtra)) end end   -- (the secondary row, under Pista: horizontal)
  if clock - deltaDrawnAt >= 0.5 then
    local cur = ui.getCursor()
    local x0 = cur + vec2(0, 6 * store.scale)
    local W, Hh = renderDelta(x0, false)
    if Hh > 0 then
      ui.setCursor(x0 + vec2(0, Hh))
      ui.dummy(vec2(W, 2))
    end
  end
end

function script.windowDelta(dt)
  deltaDrawnAt = clock
  local x0 = ui.getCursor()
  local W, Hh = renderDelta(x0, true)
  ui.setCursor(x0 + vec2(0, Hh))
  ui.dummy(vec2(W, 2))
end

-- ---- the settings window ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
-- 1.6: the menu in the language chosen in it (Auto shows both, Spanish / English: the app does not know the driver's account language)
local MENU = {
  es = { move = "Mover ventanas", on = "on (arrastra y apaga)", size = "Tamaño", opacity = "Opacidad", orient = "Orientación", vert = "vertical", horiz = "horizontal", sound = "Sonido", siren = "Sirena de sanción", test = "Probar", lang = "Idioma", units = "Velocidad",
         langs = { auto = "Automático", es = "Español", en = "English" } },
  en = { move = "Move windows", on = "on (drag, then switch off)", size = "Size", opacity = "Opacity", orient = "Layout", vert = "vertical", horiz = "horizontal", sound = "Sound", siren = "Penalty siren", test = "Test", lang = "Language", units = "Speed",
         langs = { auto = "Automatic", es = "Español", en = "English" } },
}
local function menu(key)
  if store.lang == "es" or store.lang == "en" then return MENU[store.lang][key] end
  local es, en = MENU.es[key], MENU.en[key]
  return es == en and es or (es .. " / " .. en)
end
local function pct(v) return v == 0 and "off" or (v .. "%") end

function script.windowSettings(dt)
  ui.text("HLH Banners 2.0")
  if ui.button(menu("move") .. ": " .. (moving and menu("on") or "off")) then moving = not moving; demoT = 0 end
  if ui.button(menu("size") .. ": " .. math.floor(store.scale * 100 + 0.5) .. "%") then store.scale = cycle(SCALES, store.scale) end
  if ui.button(menu("opacity") .. ": " .. (store.opacity or 100) .. "%") then store.opacity = cycle(OPACITIES, store.opacity or 100) end
  if ui.button(menu("orient") .. ": " .. menu(store.rows == 1 and "horiz" or "vert")) then store.rows = store.rows == 1 and 8 or 1 end   -- (1.7: top to bottom, or one row left to right)
  if ui.button(menu("sound") .. ": " .. pct(store.sound)) then store.sound = cycle(VOLUMES, store.sound) end
  ui.sameLine()
  if ui.button(menu("test") .. "##radio") then playRadio() end
  if ui.button(menu("siren") .. ": " .. pct(store.siren)) then store.siren = cycle(VOLUMES, store.siren) end
  ui.sameLine()
  if ui.button(menu("test") .. "##siren") then playSiren() end
  local names = (store.lang == "es" or store.lang == "en") and MENU[store.lang].langs or MENU.en.langs
  if ui.button(menu("lang") .. ": " .. (names[store.lang] or store.lang)) then store.lang = cycle(LANGS, store.lang) end
  if ui.button(menu("units") .. ": " .. (store.units == "mph" and "mph" or "km/h")) then store.units = cycle(UNITS, store.units) end
end

if _G.__HLH_TEST then _G.__hlh = { limText = limText, parseDelta = parseDelta, groups = groups, groupOf = groupOf, atlasCodeAt = atlasCodeAt, glyphUV = glyphUV, stat = stat, glyphY = glyphY, codepoints = codepoints, pickSet = pickSet, quadSize = quadSize, glyphWidth = glyphWidth, capStep = capStep, newCap = newCap, newStack = newStack, stackUpdate = stackUpdate, parseLines = parseLines, store = store, calls = calls, audio = audio, isPenalty = isPenalty, menu = menu, playSiren = playSiren,
                                    KEYS = { KEY_LINES, KEY_LANG, KEY_ALIVE, KEY_UNITS }, cycle = cycle, wrapSub = wrapSub, fullWidth = fullWidth, capWidth = capWidth, demoLines = demoLines, HOLDS = HOLDS, layout = layout, chipRow = chipRow, dirCount = function() return #dirLines end } end
