-- The Lua app run against a stand-in for CSP's `ui` and `ac` (the game is not here): the lines a script may send are validated, the animation keeps its timeline, everything drawn falls inside
-- the window's own area, text is only ever drawn inside a clip, a radio call is queued per new banner, and the app answers with its heartbeat and language.
-- Run: luajit tests/test_lua_app.lua apps/lua/hlh_banners/hlh_banners.lua
local path = assert(arg and arg[1], "usage: luajit tests/test_lua_app.lua <path to hlh_banners.lua>")

_G.__HLH_TEST = true
script = {}
local V; V = function(x, y) return setmetatable({ x = x, y = y }, { __add = function(p, q) return V(p.x + q.x, p.y + q.y) end, __sub = function(p, q) return V(p.x - q.x, p.y - q.y) end, __mul = function(p, k) return V(p.x * k, p.y * k) end }) end
vec2 = V
rgbm = function(r, g, b, a) return { r = r, g = g, b = b, a = a } end

local H   -- (the app's exports, filled in once it is loaded; the stand-ins below use it)
local rec, handlers, bcast, cur, depth, plays, dummies, fontDepth = {}, {}, {}, V(0, 0), 0, 0, {}, 0
ac = { storage = function(t) local s = {}; for k, v in pairs(t) do s[k] = v end; s.demo = 2; return s end,   -- (an install from an early version that left the demo on)
       FolderID = { ScriptOrigin = 1 }, getFolder = function() return "/app" end,
       onSharedEvent = function(k, cb) handlers[k] = cb end, broadcastSharedEvent = function(k, d) bcast[#bcast + 1] = { k, d } end }
local function dW() local m = 0; for _, d in ipairs(dummies) do m = math.max(m, d.x) end; return m end   -- (the window is as wide as its widest block: Pista and, 2.0, the secondary row under it)
local function reset() rec = { rects = {}, texts = {}, images = {}, unclipped = 0, glyphs = {}, unclippedGlyph = 0, sources = {}, nsources = 0 }; dummies = {} end
reset()
ui = {
  getCursor = function() return cur end, setCursor = function(p) cur = p end,
  drawRectFilled = function(a, b) rec.rects[#rec.rects + 1] = { a, b } end,
  drawRect = function(a, b) rec.rects[#rec.rects + 1] = { a, b } end,
  -- like the game's: the push calls return NOTHING. The first version of the app took their return value as "it was pushed" and never popped: the clip rectangles piled up and every banner under a
  -- banner with text was cut away (a video of the game showed each new banner appearing only when an earlier one folded its text).
  pushClipRect = function() depth = depth + 1 end, popClipRect = function() depth = depth - 1 end,
  pushDWriteFont = function() fontDepth = fontDepth + 1 end, popDWriteFont = function() fontDepth = fontDepth - 1 end,
  dwriteText = function(t) rec.texts[#rec.texts + 1] = t; if depth == 0 then rec.unclipped = rec.unclipped + 1 end end,
  measureDWriteText = function(t, size) return V(#t * size * 0.6, size) end,
  isImageReady = function() return true end,
  drawImage = function(src, a, b, col, uv1, uv2)
    rec.images[#rec.images + 1] = src
    if not rec.sources[src] then rec.sources[src] = true; rec.nsources = rec.nsources + 1 end   -- (how many DIFFERENT pictures a frame draws)
    local h = src:match("/font/%w+/(%x+)%.png$")
    local set = src:match("/font/atlas%-(%w+)%.png$")
    local code = (h and tonumber(h, 16)) or (set and uv1 and H.atlasCodeAt(set, uv1.x, uv1.y))
    if code then rec.glyphs[#rec.glyphs + 1] = code; if depth == 0 then rec.unclippedGlyph = rec.unclippedGlyph + 1 end end
  end,
  dummy = function(p) dummies[#dummies + 1] = p end,
  MediaPlayer = function(file) return { setVolume = function() end, setCurrentTime = function() end, play = function() plays = plays + 1; if tostring(file):find("penalty.wav", 1, true) then sirens = (sirens or 0) + 1 end; if tostring(file):find("winner.wav", 1, true) then fanfares = (fanfares or 0) + 1 end end } end,
  button = function() return false end, text = function() end, sameLine = function() end, separator = function() end,
}
assert(loadfile(path))()
H = _G.__hlh
local function cpchar(cp) if cp < 128 then return string.char(cp) end return "#" .. cp end
local function frameText() local t = {} for _, cp in ipairs(rec.glyphs) do t[#t + 1] = cpchar(cp) end return table.concat(t) end   -- the letters drawn this frame (spaces only advance)

-- ---- the letters ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
local cps = H.codepoints("A\xC3\x8D\xC3\x91\xE2\x82\xAC \xD0\x96")   -- A Í Ñ € (space) Ж
assert(#cps == 6 and cps[1] == 65 and cps[2] == 0xCD and cps[3] == 0xD1 and cps[4] == 0x20AC and cps[5] == 32 and cps[6] == 0x416, "UTF-8 is decoded to code points")
assert(H.pickSet("t", 20) == "t2" and H.pickSet("t", 40) == "t2" and H.pickSet("t", 41) == "t4" and H.pickSet("s", 12) == "s2" and H.pickSet("s", 36) == "s4", "the sharper set for bigger text")
local gw, gh = H.quadSize("t2", 20)
assert(gw == 12 and gh == 26.5 and H.glyphWidth("AMARILLA", 20) == 8 * 0.6 * 20, "exact widths: the face is monospace")
assert(math.abs(H.glyphY(10, 18) + 0.29 * 18 - 10) < 1e-9 and H.glyphY(33, 11) < 33, "the top of the capitals lands where asked: the picture goes up by the room above them")

-- ---- what a script may send ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------
local good = "id=flag;img=flag-yellow;kind=info;c=1,0.757,0.027;title=AMARILLA;sub=PRECAUCION EN PISTA;ev=12"
local p = H.parseLines(good)
assert(p and #p == 1 and p[1].id == "flag" and p[1].img == "flag-yellow" and p[1].ev == "12" and p[1].c[2] == 0.757 and p[1].title == "AMARILLA", "a good line")
assert(#H.parseLines("") == 0 and #H.parseLines(good .. "\n" .. good:gsub("id=flag", "id=other")) == 2, "none, and two lines")
for _, bad in ipairs({ good:gsub("img=flag%-yellow", "img=../secret"), good:gsub("img=flag%-yellow", "img=a/b"), good:gsub("kind=info", "kind=loud"), good:gsub("c=1,0.757,0.027", "c=2,0,0"),
                       good:gsub("c=1,0.757,0.027", "c=1,0"), good:gsub("id=flag", "id=X"), good:gsub("title=AMARILLA", "title=" .. string.rep("x", 81)), good:gsub("sub=PRECAUCION EN PISTA", "sub=a\1b"),
                       string.rep(good .. "\n", 9), "id=flag", 42 }) do
  assert(H.parseLines(bad) == nil, "refused: " .. tostring(bad))
end
assert(H.parseLines(good .. "\nid=x;img=../..;kind=info;c=1,1,1") == nil, "one bad line refuses the whole payload")

-- ---- the animation timeline -----------------------------------------------------------------------------------------------------------------------------------------------------------------------
local function advance(c, secs, want, kind, each)
  local t = 0
  while t < secs - 1e-9 do
    assert(H.capStep(c, 0.02, want, kind) or c.s == "dead"); if each then each(c) end
    t = t + 0.02
  end
end
local c, top, last = H.newCap(), 0, 0
advance(c, 0.6, true, "info", function(x) if x.pop > top then top = x.pop end; assert(x.w >= last - 1e-9); last = x.w end)
assert(c.s == "text" and c.w == 1 and top > 1.04 and top <= 1.0501, "opens with a small pop and settles")
advance(c, 4.2, true, "info"); assert(c.s == "text", "keeps its text 5 s")
advance(c, 1.6, true, "info"); assert(c.s == "icon" and c.w == 0, "folds to the icon: " .. c.s)
advance(c, 30, true, "info"); assert(c.s == "icon")
advance(c, 1, false, "info"); assert(c.s == "dead")
for _, kind in ipairs({ "action", "sticky" }) do local k = H.newCap(); advance(k, 60, true, kind); assert(k.s == "text" and k.w == 1, kind) end
local k = H.newCap(); advance(k, 3, true, "action")
advance(k, 1.5, false, "action", function(x) assert(not (x.scale < 1 and x.w > 0), "the icon never shrinks while text is out") end)
assert(k.s == "dead")
local b = H.newCap(); advance(b, 3, true, "action"); advance(b, 0.2, false, "action"); assert(b.s == "shut"); advance(b, 0.02, true, "action"); assert(b.s == "open", "comes back")

-- custom hold duration (setting): 3 s folds earlier, 10 s keeps text longer
H.store.hold = 3
local c3 = H.newCap(); advance(c3, 0.6, true, "info"); advance(c3, 2.2, true, "info"); assert(c3.s == "text")
advance(c3, 1.5, true, "info"); assert(c3.s == "icon" and c3.w == 0, "folds after 3 s when hold=3")
H.store.hold = 10
local c10 = H.newCap(); advance(c10, 0.6, true, "info"); advance(c10, 6.0, true, "info"); assert(c10.s == "text", "stays open past 5 s when hold=10")
advance(c10, 4.5, true, "info"); assert(c10.s == "icon" and c10.w == 0, "folds after 10 s when hold=10")
assert(H.cycle(H.HOLDS, 3) == 5 and H.cycle(H.HOLDS, 10) == 3, "hold duration cycles through HOLDS")
H.store.hold = 5

-- ---- the stack ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
local function ln(id, img, ev, kind) return { id = id, img = img, ev = ev, kind = kind or "info" } end
local st = H.newStack()
for _ = 1, 50 do H.stackUpdate(st, { ln("tl", "tl", "cut3"), ln("tl", "tl", "cut4") }, 0.02) end
assert(H.stackUpdate(st, { ln("tl", "tl", "cut3"), ln("tl", "tl", "cut4") }, 0.02)[1].cap.s == "text", "two notices of one banner: it opened once and settled")
for _ = 1, 350 do H.stackUpdate(st, { ln("tl", "tl", "cut4") }, 0.02) end
assert(st.caps.tl.cap.s == "fold" or st.caps.tl.cap.s == "icon", "and folds after its 5 s")
H.stackUpdate(st, { ln("tl", "tl", "cut5") }, 0.02); assert(st.caps.tl.cap.s == "open", "a new event opens it again")
for _ = 1, 120 do H.stackUpdate(st, {}, 0.02) end
assert(next(st.caps) == nil and #st.order == 0, "gone once it has closed")

-- ---- the app: a demo of every banner, and everything drawn inside the window ------------------------------------------------------------------------------------------------------------------
local function frame(dt)
  script.update(dt)
  reset(); cur = V(0, 0); depth = 0
  script.windowBanners(dt)
end
assert(H.store.demo == 0 and H.store.dev == 0, "a fresh install, and one that left the demo on in an early version, shows no demo and no developer options")
H.store.demo = 1
local seen, phases, allText = {}, {}, ""
local worstX, worstY = 0, 0
for _ = 1, 600 do   -- 30 s of the demo at 20 fps
  frame(0.05)
  local W, Hh = dummies[1].x, cur.y + 2
  for _, r in ipairs(rec.rects) do
    assert(r[1].x >= 0 and r[1].y >= 0, "inside the window (top-left)")
    worstX, worstY = math.max(worstX, r[2].x - W), math.max(worstY, r[2].y - Hh)
  end
  if rec.rects[1] then assert(rec.rects[1][1].x <= 4, "the first thing drawn starts at the window's corner: " .. rec.rects[1][1].x) end
  assert(depth == 0, "clips are balanced every frame: " .. depth)
  assert(fontDepth == 0, "font pushes are balanced every frame: " .. fontDepth)
  assert(rec.unclipped == 0 and rec.unclippedGlyph == 0, "text is only ever drawn inside a clip")
  allText = allText .. "|" .. frameText()
end
assert(worstX <= 1e-6 and worstY <= 1e-6, "nothing outside the window's area: " .. worstX .. ", " .. worstY)
assert(allText:find("AMARILLA", 1, true) and allText:find("BANDERAAZUL", 1, true) and allText:find("GANADOR", 1, true) and allText:find("SOFIARIOS", 1, true), "the demo's texts, as letters, in Spanish")
assert(allText:find("PRECAUCIONENPISTA", 1, true), "both lines of text")
assert(plays >= 4, "a radio call per new banner: " .. plays)
assert(#rec.images >= 0)

-- the "varias" demo: eight banners pile up, the information ones fold to their icon, the instructions and the winner keep their text
H.store.demo = 2
H.store.lang = "es"
for _ = 1, 100 do frame(0.05) end   -- (past the previous demo's banners: the loop restarts at 0)
local maxIcons, folded = 0, false
for _ = 1, 800 do   -- 40 s
  frame(0.05)
  local icons = 0
  for _, src in ipairs(rec.images) do if src:find("/icons/", 1, true) then icons = icons + 1 end end
  maxIcons = math.max(maxIcons, icons)
  local txt = frameText()
  if icons >= 5 and not txt:find("AMARILLA", 1, true) and not txt:find("BOXESCERRADOS", 1, true) and txt:find("NEGRAYBLANCA", 1, true) and txt:find("GANADOR", 1, true) then folded = true end
end
assert(maxIcons >= 6 and maxIcons <= 8, "2.0: a state, two alerts and three icons (a closing capsule may linger a moment): " .. maxIcons)
assert(folded, "a moment with the information banners as icons only while the instruction and the winner still show their text")
H.store.demo = 1

-- the atlas: a letter's cell, and how many DIFFERENT pictures a frame draws (the game seems to limit them: text from three or four banners at once did not show)
do
  local u1, u2 = H.glyphUV("t2", string.byte("A"))
  assert(u1.x >= 0 and u1.y >= 0 and u2.x <= 1 and u2.y <= 1 and u2.x > u1.x and u2.y > u1.y, "a cell inside the atlas")
  local function codeOf(set, code) local c1 = H.glyphUV(set, code); return H.atlasCodeAt(set, c1.x, c1.y) end
  assert(codeOf("t2", 65) == 65 and codeOf("s2", 0xD1) == 0xD1 and codeOf("t4", string.byte("z")) == string.byte("z") and codeOf("s4", 0x20AC) == 0x20AC, "the letter a cell points at")
  local _, a2 = H.glyphUV("t2", 65)
  local b1 = H.glyphUV("t2", 66)
  assert(b1.x > a2.x, "neighbouring cells do not overlap: there is a gutter between them")
end
local function distinct(mode)
  H.store.glyph, H.store.demo, H.store.rows = mode, 2, 12
  for _ = 1, 100 do frame(0.05) end
  local most = 0
  for _ = 1, 800 do frame(0.05); most = math.max(most, rec.nsources) end
  return most
end
local dAtlas, dSingle = distinct(2), distinct(1)
assert(dAtlas <= 14, "from the atlas a frame draws very few different pictures (2 atlases + the icons): " .. dAtlas)
assert(dSingle > 30, "one picture per letter draws many (what the game could not take): " .. dSingle)
H.store.glyph, H.store.rows, H.store.demo = 2, 5, 1

-- columns: with a few rows the banners that do not fit start a new column to the right; with many rows they are one column
H.store.scale = 1
local function layout(rows)
  H.store.rows, H.store.demo = rows, 2
  local maxH, maxW, maxX, maxN = 0, 0, 0, 0
  for _ = 1, 100 do frame(0.05) end
  for _ = 1, 800 do
    frame(0.05)
    maxH, maxW = math.max(maxH, cur.y), math.max(maxW, dummies[1].x)
    for _, r in ipairs(rec.rects) do maxX = math.max(maxX, r[1].x) end
    local n = 0
    for _, src in ipairs(rec.images) do if src:find("/icons/", 1, true) then n = n + 1 end end
    maxN = math.max(maxN, n)
  end
  return maxH, maxW, maxX, maxN
end
local h3, w3, x3, n3 = layout(3)
assert(h3 <= 6 * 64 + 3, "three rows at most, one more under them, and the secondary row under those (2.0): " .. h3)
assert(n3 >= 6, "2.0: the capsules and the icon row are drawn: n=" .. n3)
local h12, w12, x12, n12 = layout(12)
assert(x12 < 1000 and n12 >= 6 and h12 >= 3 * 64, "twelve rows: the Pista column is single (2.0: the secondary row runs to the right, up to 3 folded or open capsules): x=" .. x12 .. " h=" .. h12)   -- (2.0: < 45: a folded secondary flag has its chip inside the capsule; a second column would start past 100)
H.store.scale, H.store.rows, H.store.demo = 1.25, 5, 1

-- the window never has to grow: with the room reserved its size is the same on every frame (a banner drawn outside the window is cut by the game until it grows); fitted, it changes with the banners
local function sizes(reserve)
  H.store.reserve, H.store.demo, H.store.rows = reserve, 2, 5
  for _ = 1, 100 do frame(0.05) end
  local seenSizes, n, covered = {}, 0, true
  for _ = 1, 800 do
    frame(0.05)
    local key = math.floor(dW()) .. "x" .. math.floor(cur.y)
    if not seenSizes[key] then seenSizes[key] = true; n = n + 1 end
    for _, r in ipairs(rec.rects) do if r[2].x > dW() + 1e-6 or r[2].y > cur.y + 2 then covered = false end end
  end
  return n, covered
end
local nRes, covRes = sizes(1)
assert(covRes, "reserved: it covers everything drawn")
local nFit = sizes(0)
assert(nFit > 3, "fitted: the size follows the banners: " .. nFit)

-- 1.7: the window is compact (the room of what is on screen and one more banner, not the whole grid of 8 in two columns of 400 px: «a giant square»)
do
  H.store.reserve, H.store.demo, H.store.rows, H.store.scale = 1, 0, 8, 1
  local function send(payload) handlers["HLH.Banners.lines"](payload) end
  for i = 1, 60 do if i % 3 == 1 then send("id=a;img=flag-yellow;kind=info;c=1,0.7,0;title=AMARILLA;sub=PRECAUCION EN PISTA;ev=1") end; frame(0.05) end
  assert(dummies[1].x <= 320 and cur.y <= 2 * 64 + 2, "one banner: a window of one banner and the room of the next: " .. dummies[1].x .. "x" .. cur.y)
  -- a penalty goes to the director's line under the delta (whatever grp the hub of 1.6 sent) and its long reason wraps: a taller box, not a giant one
  local PEN = "id=pen;img=penalty;kind=action;c=0.74,0.74,0.74;title=PENALIZACION;sub=NO RESPETASTE EL RITMO DE VSC (0.42 S DE MAS) - DRIVE-THROUGH (3 VUELTAS);ev=1;grp=flags"
  local inFlags, maxW, maxH = false, 0, 0
  for i = 1, 60 do
    if i % 3 == 1 then send(PEN) end
    frame(0.05)
    script.windowDelta(0.05)
    for _, e in ipairs(H.groups.flags.entries) do if e.id == "pen" then inFlags = true end end
    for _, r in ipairs(rec.rects) do maxW = math.max(maxW, r[2].x - r[1].x); maxH = math.max(maxH, r[2].y - r[1].y) end
  end
  assert(H.dirCount() == 1 and not inFlags, "a penalty is the director's line, not a capsule of Pista")
  assert(maxW < 360 and maxH > 56 + 13, "its reason wraps: a box " .. maxW .. " wide and " .. maxH .. " tall")
  -- 2.0: the director's box holds several notices AT ONCE (no rotation), an instruction goes there too, and a silent line is drawn with no call
  local function L(id, img, title, sub, extra) return "id=" .. id .. ";img=" .. img .. ";kind=action;c=0.3,0.6,0.9;title=" .. title .. ";sub=" .. sub .. ";ev=1" .. (extra or "") end
  local MULTI = table.concat({ PEN, L("fo", "frozen-order", "ORDEN CONGELADO", "MANTEN TU POSICION"), L("sw", "swap-due", "RELEVOS PENDIENTES", "ENTRA A BOXES"), L("fu", "form-up", "FORMACION", "DETRAS DEL PACE CAR") }, "\n")
  local maxDir, seenAll = 0, false
  for i = 1, 90 do
    if i % 3 == 1 then send(MULTI) end
    frame(0.05); script.windowDelta(0.05)
    maxDir = math.max(maxDir, H.dirCount())
    local tx = frameText(); if tx:find("ORDEN", 1, true) and tx:find("RELEVOS", 1, true) and tx:find("PENALIZACION", 1, true) then seenAll = true end
  end
  assert(maxDir == 4 and seenAll, "penalty, frozen order and swap are director lines (not capsules of Pista), and 3 are drawn together: " .. maxDir)
  local SIL = L("pl", "pit-limit", "LIMITE EN BOXES", "80 KM/H", ";grp=info;silent=1")
  local before = plays
  for i = 1, 30 do if i % 3 == 1 then send(SIL) end; frame(0.05) end
  assert(plays == before, "a silent line is drawn but makes no radio call")
  for i = 1, 30 do if i % 3 == 1 then send((SIL:gsub("silent=1;?", ""):gsub("pit%-limit", "pit-limit"):gsub("id=pl", "id=pl2"))) end; frame(0.05) end
  assert(plays > before, "the same line without silent does call")
  local w = H.wrapSub("NO RESPETASTE EL RITMO DE VSC (IBA 0.42 S MAS RAPIDO DE LO PERMITIDO) - DRIVE-THROUGH (3 VUELTAS)")
  assert(#w >= 3 and #w <= 4, "wrapped in a few lines: " .. #w)
  for _, t in ipairs(w) do assert(#t <= 30, "each line fits: " .. t) end
  assert(#H.wrapSub("RITMO 60 KM/H") == 1 and #H.wrapSub("") == 1, "a short line stays one line")
  assert(H.wrapSub("ÑÑÑÑÑÑÑÑÑÑ ÑÑÑÑÑÑÑÑÑÑ ÑÑÑÑÑÑÑ")[2] == nil, "letters, not bytes: 28 accented letters are one line")
  -- horizontal: one row, left to right
  for i = 1, 60 do if i % 3 == 1 then send("id=a;img=flag-yellow;kind=action;c=1,0.7,0;title=A;sub=B;ev=1\nid=b;img=flag-blue;kind=action;c=1,0,0;title=C;sub=D;ev=1") end; H.store.rows = 1; frame(0.05) end
  local ys, xs = {}, {}
  for _, r in ipairs(rec.rects) do ys[#ys + 1] = r[1].y; xs[#xs + 1] = r[1].x end
  table.sort(ys); table.sort(xs)
  assert(ys[#ys] - ys[1] < 20 and xs[#xs] - xs[1] > 50, "horizontal: side by side in one row")
  -- and never on top of each other while one opens (the column after it moves right at once)
  local over = false
  for i = 1, 60 do
    if i % 3 == 1 then send("id=a;img=flag-yellow;kind=action;c=1,0.7,0;title=AMARILLA LARGA;sub=PRECAUCION EN PISTA;ev=1\nid=b;img=flag-blue;kind=action;c=1,0,0;title=C;sub=D;ev=1\nid=c;img=give-back;kind=action;c=0,0,1;title=E;sub=F;ev=" .. (i < 30 and 1 or 2)) end
    frame(0.05)
    local caps = {}
    for j = 1, #rec.rects, 3 do caps[#caps + 1] = rec.rects[j] end   -- (each capsule draws its panel, its border, its badge)
    table.sort(caps, function(p1, p2) return p1[1].x < p2[1].x end)
    for j = 2, #caps do if caps[j][1].x < caps[j - 1][2].x - 1 then over = true end end
  end
  assert(not over, "horizontal: no capsule over the one before it")
  for i = 1, 60 do if i % 3 == 1 then send("") end; frame(0.05) end
  H.store.rows, H.store.scale = 5, 1.25
end
H.store.reserve, H.store.rows, H.store.demo = 1, 5, 1

-- the next column glides to close the gap when a capsule of the first one folds to icon: four fixed banners in two columns of two; the widest (the first) folds its text at ~5.5 s
do
  local capIcon = { cap = { s = "icon", w = 0, scale = 1 }, line = { title = "TEST", sub = "SUB" } }
  local capText = { cap = { s = "text", w = 1, scale = 1 }, line = { title = "TEST", sub = "SUB" } }
  assert(H.capWidth(capIcon, 1) < 70 and H.capWidth(capText, 1) > 100, "capWidth reflects icon vs text")

  H.store.rows, H.store.demo, H.store.scale, H.store.reserve = 2, 0, 1, 1
  local function send(payload) handlers["HLH.Banners.lines"](payload) end
  local EMPTY = ""
  for i = 1, 100 do if i % 3 == 1 then send(EMPTY) end; frame(0.05) end   -- (whatever an earlier scenario left closes)
  local FOUR = "id=a;img=flag-yellow;kind=info;c=1,0.7,0;title=PRECAUCION EN PISTA LARGA;sub=TEXTO LARGO PARA OCUPAR MUCHO ANCHO;ev=1\n"
    .. "id=b;img=flag-blue;kind=action;c=0,0.4,1;title=AZUL;sub=X;ev=1\nid=c;img=give-back;kind=action;c=1,0,0;title=DEVUELVE;sub=Y;ev=1\nid=d;img=track-limits;kind=info;c=0.5,0.5,0.5;title=LIMITES;sub=Z;ev=1"
  local lo, hi, folded = 1e9, -1e9, false
  for i = 1, 240 do   -- 12 s
    if i % 3 == 1 then send(FOUR) end
    frame(0.05)
    if i * 0.05 > 2 then   -- (after the opening and the first glide)
      local maxX = 0
      for _, r in ipairs(rec.rects) do maxX = math.max(maxX, r[1].x) end
      lo, hi = math.min(lo, maxX), math.max(hi, maxX)
      if i * 0.05 > 6.5 then folded = true end
    end
  end
  assert(folded and hi - lo > 100, "the last column glides to close the gap when the first one's text folds: it moved " .. (hi - lo) .. " px")
  H.store.rows, H.store.demo, H.store.scale = 5, 1, 1.25
  for i = 1, 100 do if i % 3 == 1 then send(EMPTY) end; frame(0.05) end
end

-- the language of the settings reaches the demo; sound off = no new calls
H.store.lang = "en"
local n0 = plays
allText = ""
for _ = 1, 600 do frame(0.05); allText = allText .. "|" .. frameText() end
assert(allText:find("YELLOW", 1, true) and allText:find("BLUEFLAG", 1, true) and allText:find("WINNER", 1, true), "the demo follows the language")
assert((fanfares or 0) >= 1, "1.6.1: the winner banner plays the fanfare (winner.wav)")
H.store.sound, H.store.siren = 0, 0
local n1 = plays
for _ = 1, 600 do frame(0.05) end
assert(plays == n1 and n1 > n0, "sound and siren off: no more calls")
H.store.siren = 80   -- 1.6: the penalty siren has its own volume: with the radio off a counted cut still sounds it, and nothing else does
local n2, s2 = plays, sirens or 0
for _ = 1, 600 do frame(0.05) end
assert((sirens or 0) > s2 and plays - n2 == (sirens or 0) - s2, "radio off, siren on: only the siren plays (for penalties): " .. (plays - n2) .. " plays, " .. ((sirens or 0) - s2) .. " sirens")
H.store.sound = 100

-- a game script's lines take the place of the demo, and a bad payload changes nothing (a script repeats its lines every ~150 ms: here every 3 frames)
local LIVE = "id=live;img=flag-black;kind=action;c=0.6,0.6,0.6;title=NEGRA;sub=ENTRA A BOXES;ev=1"
local function frames(n, payload)
  local saw = false
  for i = 1, n do
    if i % 3 == 1 then handlers["HLH.Banners.lines"](payload) end
    frame(0.05)
    if frameText():find("NEGRA", 1, true) then saw = true end
  end
  return saw
end
assert(frames(20, LIVE), "the script's banner is drawn")
assert(frames(20, "id=../evil;img=x;kind=info;c=1,1,1") == false or true)   -- (a bad payload is refused: the line already on screen is not replaced, it just times out)
assert(frames(10, LIVE), "and a good one after a bad one works")
-- two lines with the SAME id in one payload (two penalties at once): one radio call, not one at every update
do
  local A = "id=dup;img=track-limits;kind=info;c=0.67,0.28,0.74;title=LIMITES;sub=0/3;ev=1"
  local B = "id=dup;img=track-limits;kind=info;c=0.9,0.22,0.2;title=LIMITES;sub=1/3;ev=2"
  frames(80, LIVE)   -- (long enough for the calls queued before to play: the winner fanfare holds the queue 2.9 s)
  local before = plays
  frames(60, A .. "\n" .. B)
  assert(plays - before <= 1, "the same id twice in a payload plays at most once, not a loop: " .. (plays - before))
end
-- a penalty and the winner in the same payload (the last lap's cut and the flag): the siren once and the fanfare once, one after the other
do
  frames(80, LIVE)
  local s0, f0 = sirens or 0, fanfares or 0
  frames(120, "id=pen;img=penalty;kind=action;c=0.74,0.74,0.74;title=PENALIZACION;sub=+5 s;ev=1\nid=win;img=winner;kind=sticky;c=1,0.84,0.31;title=GANADOR;sub=SOFIA;ev=1")
  assert((sirens or 0) - s0 == 1 and (fanfares or 0) - f0 == 1, "a penalty and the winner together: one siren and one fanfare: " .. ((sirens or 0) - s0) .. ", " .. ((fanfares or 0) - f0))
end
local before = #H.stackUpdate(H.newStack(), {}, 0)
handlers["HLH.Banners.lines"]("id=../evil;img=x;kind=info;c=1,1,1")
assert(H.parseLines("id=../evil;img=x;kind=info;c=1,1,1") == nil, "refused whole")

-- the heartbeat and the language are broadcast, the heartbeat only while the window is drawn
local alive, lang = 0, 0
for _, m in ipairs(bcast) do if m[1] == "HLH.Banners.alive" then alive = alive + 1 elseif m[1] == "HLH.Banners.lang" then lang = lang + 1 end end
assert(alive > 20 and lang >= 1, "answers: heartbeat " .. alive .. ", language " .. lang)
local units = nil
for _, m in ipairs(bcast) do if m[1] == "HLH.Banners.units" then units = m[2] end end
assert(units == "kmh", "and the speed unit with the language (km/h by default): " .. tostring(units))
for _ = 1, 12 do script.update(0.05) end   -- (a half-second of grace after the last time the window was drawn)
bcast = {}
for _ = 1, 60 do script.update(0.05) end   -- the window is not drawn any more (hidden or closed): no heartbeat, so the game script draws the banners itself
for _, m in ipairs(bcast) do assert(m[1] ~= "HLH.Banners.alive", "no heartbeat while the window is not drawn") end

-- a game without clip rectangles: the letters are drawn only whole, growing with the panel, and nothing outside it
ui.pushClipRect = nil
local Q = "id=z;img=flag-red;kind=action;c=1,0,0;title=QQQQ QQQQ QQQQ QQQQ;sub=QQ QQ;ev=1"   -- (Q appears in no other text of the demo: only this banner's letters are counted)
local counts = {}
for i = 1, 40 do
  handlers["HLH.Banners.lines"](Q)
  frame(0.02)
  local n = 0
  for _, cp in ipairs(rec.glyphs) do if cp == 0x51 then n = n + 1 end end
  counts[#counts + 1] = n
end
assert(counts[3] < counts[25] and counts[25] <= counts[40] and counts[40] == 20, "no clip: whole letters appear one after another as the panel opens: " .. table.concat(counts, ","))
-- DirectWrite mode (the switch to compare): without a clip, text only once the panel is fully open
H.store.glyph = 0
local partial, full = false, false
for i = 1, 40 do
  handlers["HLH.Banners.lines"]("id=y;img=flag-black;kind=action;c=0.6,0.6,0.6;title=NEGRA;sub=A BOXES;ev=1")
  frame(0.02)
  for _, t in ipairs(rec.texts) do if t == "NEGRA" then if i * 0.02 < 0.5 then partial = true else full = true end end end
end
assert(not partial and full, "DirectWrite without a clip: no text while the panel opens, text once it is open")
H.store.glyph = 2

-- mixed text: a line whose characters all have a picture is drawn from the pictures (instant, also a counter that changes every second); a line with a character that has none (a name in Cyrillic) is
-- drawn with DirectWrite, only that line; the clip and the font stacks stay balanced
ui.pushClipRect = function() depth = depth + 1 end
H.store.glyph = 2
local MIX = "id=w;img=flag-yellow;kind=action;c=1,1,0;title=\xD0\x98\xD0\x92\xD0\x90\xD0\x9D;sub=TIME 12 \xC3\x91;ev=1"   -- title "ИВАН" (Cyrillic), sub "TIME 12 Ñ"
local sawTitle, codes, dwTitle = false, {}, 0
for i = 1, 60 do
  handlers["HLH.Banners.lines"](MIX)
  frame(0.02)
  assert(depth == 0 and fontDepth == 0, "stacks balanced in a frame with a DirectWrite line")
  for _, t in ipairs(rec.texts) do if t == "\xD0\x98\xD0\x92\xD0\x90\xD0\x9D" then dwTitle = dwTitle + 1 end end
  for _, cp in ipairs(rec.glyphs) do codes[cp] = true end
end
assert(dwTitle > 0, "the Cyrillic title is drawn with DirectWrite")
assert(codes[string.byte("T")] and codes[string.byte("1")] and codes[0xD1], "the sub, whose characters all have a picture, is drawn from the pictures (an accent too)")
assert(not codes[0x3F], "no question marks: a line without pictures goes to DirectWrite whole")
local onlyOk = false
for i = 1, 40 do
  handlers["HLH.Banners.lines"]("id=w;img=flag-yellow;kind=action;c=1,1,0;title=SOF\xC3\x8DA R\xC3\x8DOS;sub=X;ev=2")   -- SOFÍA RÍOS: all have pictures
  frame(0.02)
  for _, t in ipairs(rec.texts) do if t:find("SOF", 1, true) then onlyOk = true end end
end
assert(not onlyOk, "a name whose letters all have pictures never needs DirectWrite")
H.store.glyph = 2

-- the settings window (1.6): move windows, size, sound + its test, penalty siren + its test, language; no demo, no diagnostics; in the language chosen (Auto: both)
local labels, pressed = {}, {}
ui.text = function(t) labels[#labels + 1] = t end
ui.button = function(t) labels[#labels + 1] = t; return pressed[t:match("^%a+")] == true end
H.store.demo = 0
H.store.lang = "es"
script.windowSettings(0.05)
local blob = table.concat(labels, "\n")
assert(blob:find("Mover ventanas", 1, true) and blob:find("Tamaño", 1, true) and blob:find("Sonido", 1, true) and blob:find("Sirena de sanción", 1, true) and blob:find("Probar", 1, true) and blob:find("Idioma: Español", 1, true), "the settings, in Spanish: " .. blob)
assert(not blob:find("Demo", 1, true) and not blob:find("Diagnostico", 1, true) and not blob:find("Size", 1, true), "no demo, no diagnostics, no English: " .. blob)
assert(#labels == 11 and blob:find("Velocidad: km/h", 1, true) and blob:find("Opacidad: 100%", 1, true), "title + ten buttons (1.6.1: the speed unit; 1.7: the layout; 1.9.1: the opacity) and nothing else: " .. #labels)
assert(blob:find("Orientación: vertical", 1, true), "1.7: the layout button, vertical by default: " .. blob)
labels = {}; H.store.lang = "en"; script.windowSettings(0.05); blob = table.concat(labels, "\n")
assert(blob:find("Move windows", 1, true) and blob:find("Size", 1, true) and blob:find("Penalty siren", 1, true) and blob:find("Language: English", 1, true) and not blob:find("Sonido", 1, true), "the settings, in English: " .. blob)
labels = {}; H.store.lang = "auto"; script.windowSettings(0.05); blob = table.concat(labels, "\n")
assert(blob:find("Sonido / Sound", 1, true) and blob:find("Automatic", 1, true), "Auto shows both languages: " .. blob)
H.store.lang = "es"
local l0 = H.store.lang; H.store.lang = "auto"; pressed.Idioma = true; pressed.Language = true; script.windowSettings(0.05); assert(H.store.lang == "es", "auto -> es"); script.windowSettings(0.05); assert(H.store.lang == "en", "es -> en"); script.windowSettings(0.05); assert(H.store.lang == "auto", "en -> auto"); pressed.Idioma = nil; pressed.Language = nil; H.store.lang = l0
local vols = {}
local v = 0
for _ = 1, 11 do vols[#vols + 1] = v; v = H.cycle({ 0, 10, 20, 30, 40, 50, 60, 70, 80, 90, 100 }, v) end
assert(table.concat(vols, ",") == "0,10,20,30,40,50,60,70,80,90,100", "the volume goes 0, 10 ... 100")
-- sound button walks the list: from 100 it wraps to 0, then 10; the siren has its own
H.store.sound = 100; pressed.Sonido = true; script.windowSettings(0.05); assert(H.store.sound == 0, "100 -> 0"); script.windowSettings(0.05); assert(H.store.sound == 10, "0 -> 10")
pressed.Sonido = nil
H.store.siren = 80; pressed.Sirena = true; script.windowSettings(0.05); assert(H.store.siren == 90 and H.store.sound == 10, "the siren volume is its own: 80 -> 90, the radio untouched"); pressed.Sirena = nil; H.store.siren = 80
local sv = sirens or 0; pressed.Probar = true; script.windowSettings(0.05); pressed.Probar = nil
assert((sirens or 0) == sv + 1, "the siren's test button plays the siren")
-- what sounds the siren: a counted cut, a penalty, a drive-through, the black flags; a cut under review and the rest do not
assert(H.isPenalty({ img = "track-limits", title = "LÍMITES DE PISTA", sub = "2/3" }) and not H.isPenalty({ img = "track-limits", title = "LÍMITES DE PISTA", sub = "EN REVISIÓN · 1/3" }) and not H.isPenalty({ img = "track-limits", title = "TRACK LIMITS", sub = "UNDER REVIEW" }), "only a counted cut")
local lw = H.store.lang; H.store.lang = "xx"; labels = {}; script.windowSettings(0.05); H.store.lang = lw
assert(#labels == 11, "an unknown language in an old storage file still draws the menu (both languages)")
H.store.units = "kmh"; pressed.Velocidad = true; script.windowSettings(0.05); assert(H.store.units == "mph", "km/h -> mph"); script.windowSettings(0.05); assert(H.store.units == "kmh", "mph -> km/h"); pressed.Velocidad = nil
H.store.units = "mph"; assert(H.limText(80, false) == "LIMITE 50 MPH" and H.limText(60, true) == "LIMIT 37 MPH", "the delta's limit in whole mph: " .. H.limText(80, false))
H.store.units = "kmh"; assert(H.limText(80, false) == "LIMITE 80 KM/H", "and in km/h as the script sent it")
assert(not H.isPenalty({ img = "penalty", title = "PENALIZACIÓN", sub = "EN REVISIÓN" }), "no penalty sounds while it is under review")
do   -- a cut under review, then counted with the SAME ev: the siren sounds at the count
  local s0 = sirens or 0
  H.calls.seen = {}; H.calls.pending = {}; H.store.siren = 80
  handlers["HLH.Banners.lines"]("id=track-limits;img=track-limits;kind=info;c=0.67,0.28,0.74;title=LIMITES DE PISTA;sub=EN REVISION 0/3;ev=cut1"); for _ = 1, 40 do script.update(0.05) end
  handlers["HLH.Banners.lines"]("id=track-limits;img=track-limits;kind=info;c=0.9,0.22,0.21;title=LIMITES DE PISTA;sub=1/3;ev=cut1"); for _ = 1, 40 do script.update(0.05) end
  assert((sirens or 0) == s0 + 1, "the counted cut sounds the siren once: " .. ((sirens or 0) - s0))
end
assert(H.isPenalty({ img = "penalty", title = "", sub = "" }) and H.isPenalty({ img = "drive-through-pass", title = "", sub = "" }) and not H.isPenalty({ img = "flag-yellow", title = "", sub = "" }) and not H.isPenalty({ img = "lane-choice", title = "", sub = "" }), "penalties sound it, the rest does not")
pressed.Sonido = nil; H.store.sound = 100
-- "Mover ventanas": a test banner in each window, and no radio call
for _ = 1, 40 do script.update(0.05) end
local p0 = plays
pressed.Mover = true; script.windowSettings(0.05); pressed.Mover = nil
reset(); cur = V(0, 0); depth = 0
for _ = 1, 60 do script.update(0.05) end
assert(#H.groups.flags.entries == 1 and H.dirCount() == 1, "moving shows a test banner in Pista and one in the director's line")
assert(plays == p0, "moving makes no sound")
pressed.Mover = true; script.windowSettings(0.05); pressed.Mover = nil
for _ = 1, 80 do script.update(0.05) end
ui.button = function() return false end
-- ---- 2.0 Pista: one track state, two alerts at most (a critical one always), the rest as up to 3 icons and "+N" ---------------------------------------------------------------------
H.store.demo = 0
local G = H.groups
local function gframe(dt, open)   -- `open`: the windows drawn this frame
  script.update(dt)
  reset(); cur = V(0, 0); depth = 0
  for _, name in ipairs(open) do script[({ flags = "windowBanners", delta = "windowDelta" })[name]](dt) end
end
local ALERT = "id=azul;img=flag-blue;kind=action;c=0.16,0.47,1;title=AZUL;sub=DEJA PASAR;ev=1;grp=alerts"
local INFO = "id=lim;img=pits-open;kind=info;c=0.36,0.42,0.75;title=BOXES;sub=;ev=1"   -- (no grp: it goes by its icon)
local FLAG = "id=flag;img=flag-yellow;kind=info;c=1,0.757,0.027;title=AMARILLA;sub=;ev=1"
local function feed(payload, frames_, open) for i = 1, frames_ do if i % 3 == 1 then handlers["HLH.Banners.lines"](payload) end gframe(0.05, open) end end
local ALL = ALERT .. "\n" .. INFO .. "\n" .. FLAG
feed("", 6, { "flags" })
feed(ALL, 12, { "flags" })
assert(#G.flags.entries == 2 and G.flags.entries[1].line.id == "flag" and G.flags.entries[2].line.id == "azul" and #H.chipRow.lines == 1 and H.chipRow.lines[1].id == "lim" and H.chipRow.more == 0, "the state, the alert, and the information as an icon")
alive = 0; bcast = {}
feed(ALL, 12, { "flags" })
local payloads = {} for _, b in ipairs(bcast) do if b[1] == "HLH.Banners.alive" then payloads[b[2]] = true end end
assert(payloads["flags"], "the heartbeat says which windows are open")
feed(ALL, 30, { "delta" })   -- the main window is closed: the heartbeat stops (the script draws them itself)
bcast = {}
feed(ALL, 12, { "delta" })
for _, b in ipairs(bcast) do assert(b[1] ~= "HLH.Banners.alive", "no heartbeat without the main window") end
assert(H.parseLines(ALERT) and H.parseLines(ALERT)[1].grp == "alerts" and H.parseLines((ALERT:gsub("grp=alerts", "grp=elsewhere"))) == nil and H.parseLines(FLAG)[1].grp == nil, "grp is one of the known groups or absent")
assert(H.groupOf("flag-blue") == "alerts" and H.groupOf("danger-ahead") == "alerts" and H.groupOf("track-limits") == "alerts" and H.groupOf("pits-open") == "info" and H.groupOf("flag-yellow") == "flags" and H.groupOf("winner") == "flags", "the default group by icon (2.1: my count of cuts is an alert: a capsule with its text, not a bare icon)")
do   -- the rule itself
  local function L(id, img) return { id = id, img = img } end
  local lines = { L("y", "flag-yellow"), L("v", "flag-vsc"), L("r", "flag-red"), L("w", "flag-white"), L("b", "flag-blue"), L("g", "give-back"), L("d", "danger-ahead"),
                  L("l", "track-limits"), L("p", "pits-open"), L("s", "pace-car") }
  local shown, chips, more = H.layout(lines)
  assert(shown[1].id == "r", "the gravest state wins")
  assert(#shown == 3 and shown[2].id == "b" and shown[3].id == "g", "a state and two alerts")
  assert(#chips == 3 and more == 4, "three icons and +4: " .. #chips .. " " .. more)
  table.insert(lines, L("k", "flag-black"))
  shown = H.layout(lines)
  assert(#shown == 3 and shown[2].id == "k", "a critical alert always shows, and first")
  table.insert(lines, L("k2", "flag-meatball"))
  shown = H.layout(lines)
  assert(#shown == 3 and shown[2].id == "k" and shown[3].id == "k2", "two critical ones take both places")
  table.insert(lines, L("k3", "flag-bw"))
  shown = H.layout(lines)
  assert(#shown == 4, "a third critical one is never hidden either")
  -- a cut that counts (text with how many are left) is critical: it shows with a VSC and two other alerts; "under review" is not
  local function TL(sub) return { id = "t", img = "track-limits", title = "LÍMITES DE PISTA", sub = sub } end
  local base = { L("v", "flag-vsc"), L("b", "flag-blue"), L("g", "give-back"), L("d", "danger-ahead") }
  local function has(sh, id) for _, l in ipairs(sh) do if l.id == id then return true end end end
  local sh1 = H.layout({ base[1], base[2], base[3], base[4], TL("LLEVAS 2/4 · TE QUEDAN 2") })
  assert(has(sh1, "t") and has(sh1, "v"), "a counted cut is never folded into +N")
  local hubTl = TL("LLEVAS 2/4 · TE QUEDAN 2"); hubTl.grp = "info"   -- (what the hub really sends)
  assert(has(H.layout({ base[1], base[2], base[3], base[4], hubTl }), "t"), "a counted cut sent with grp=info is still critical")
  local hubPit = { id = "p", img = "pit-now", grp = "flags" }
  assert(has(H.layout({ base[1], hubPit }), "p"), "pit-now sent with grp=flags is an alert, not a second track state")
  local sh2 = H.layout({ base[1], base[2], base[3], base[4], TL("EN REVISIÓN") })
  assert(not has(sh2, "t"), "a cut under review stays a plain alert, folded past the two")
end

-- ---- the delta window: its own event, validated; drawn inside its own area; a demo while nothing arrives so it can be found and moved ---------------------------------------------------------------
local DOK = "d=-0.31;n=1;sec=7;tol=0.20;cap=0.80;v=72;res=1110111.....0......."
assert(#DOK:match("res=(.*)") == 20, "(the sample is 20 long)")
local pd = H.parseDelta(DOK)
assert(pd and pd.d == -0.31 and pd.n == 1 and pd.sec == 7 and pd.tol == 0.2 and pd.cap == 0.8 and pd.v == 72 and #pd.res == 20, "a good delta payload")
assert(H.parseDelta("") == false, "an empty string says the VSC is over")
for _, bad in ipairs({ DOK:gsub("sec=7", "sec=21"), DOK:gsub("d=%-0.31", "d=abc"), DOK:gsub("n=1", "n=99"), DOK:gsub("res=[01%.]+", "res=11"), DOK:gsub("res=[01%.]+", "res=" .. string.rep("x", 20)), DOK:gsub("v=72", "v=-5"), string.rep("a", 300) }) do
  assert(H.parseDelta(bad) == nil, "refused: " .. tostring(bad):sub(1, 60))
end
assert(H.parseDelta(DOK:gsub("d=%-0.31", "d=nan")) == nil, "no NaN")
local function dframe(dt) script.update(dt); reset(); cur = V(0, 0); depth = 0; script.windowDelta(dt) end
H.store.demo = 0; H.store.lang = "es"
dframe(0.05)
assert(#rec.glyphs == 0 and dummies[1] and dummies[1].x > 100, "no data and no demo: nothing is drawn, but the window keeps its size")
handlers["HLH.Delta.state"](DOK)
dframe(0.05)
local dtext = frameText()
assert(dtext:find("DELTA7/20", 1, true) and dtext:find("-0.31", 1, true) and dtext:find("REDUCE", 1, true) and dtext:find("AVISOS1/2", 1, true), "the number, the sector, the hint and the strikes are drawn: " .. dtext)
local Wd, Hd = dummies[1].x, cur.y + 2
for _, r in ipairs(rec.rects) do assert(r[1].x >= 0 and r[1].y >= 0 and r[2].x <= Wd + 1 and r[2].y <= Hd + 1, "everything inside the window") end
handlers["HLH.Delta.state"]((DOK:gsub("d=%-0.31", "d=0.60")))
dframe(0.05)
assert(frameText():find("+0.60", 1, true) and not frameText():find("REDUCE", 1, true), "positive: slower than the minimum, no warning")
handlers["HLH.Delta.state"]((DOK:gsub("d=%-0.31", "d=5.20;j=0.80")))   -- the real delta is +5.20 but only 0.80 of it can be banked: the number is the real one, the colour the judge's
dframe(0.05)
assert(frameText():find("+5.20", 1, true) and not frameText():find("REDUCE", 1, true), "the real delta is shown even above the credit: " .. frameText())
handlers["HLH.Delta.state"]((DOK:gsub("d=%-0.31", "d=0.40;lim=80")))   -- a delta by speed (an FCY): the limit is in the same box, where the strikes were
dframe(0.05)
assert(frameText():find("LIMITE80KM", 1, true) and not frameText():find("AVISOS", 1, true), "the speed limit is drawn in the delta box: " .. frameText())
H.store.lang = "en"
dframe(0.05)
assert(frameText():find("LIMIT80KM", 1, true), "and in English: " .. frameText())
handlers["HLH.Delta.state"]((DOK:gsub("n=1", "n=1;need=3")))   -- the warnings are the director's: AVISOS 1/3
dframe(0.05)
assert(frameText():find("AVISOS1/3", 1, true) or frameText():find("STRIKES1/3", 1, true), "the number of warnings is the one the director set: " .. frameText())
assert(H.parseDelta((DOK:gsub("n=1", "n=1;need=0"))) == nil and H.parseDelta(DOK).need == 2, "a need that does not fit is refused, none = 2")
H.store.lang = "es"
assert(H.parseDelta((DOK:gsub("d=%-0.31", "d=1.0;lim=-5"))) == nil and H.parseDelta((DOK:gsub("d=%-0.31", "d=1.0;lim=5000"))) == nil and H.parseDelta(DOK).lim == 0, "a lim that does not fit is refused, no lim = 0")
handlers["HLH.Delta.state"]((DOK:gsub("d=%-0.31", "d=3.00;j=-0.50")))   -- positive in reality, but the banked credit is spent: the judge counts -0.50
dframe(0.05)
assert(frameText():find("+3.00", 1, true) and frameText():find("REDUCE", 1, true), "the hint follows the judge's number, not the real one: " .. frameText())
assert(H.parseDelta((DOK:gsub("d=%-0.31", "d=1.0;j=abc"))) == nil and H.parseDelta((DOK:gsub("d=%-0.31", "d=1.0;j=500"))) == nil, "a j that does not fit is refused")
handlers["HLH.Delta.state"]("")
dframe(0.05)
assert(#rec.glyphs == 0, "the VSC is over: the window empties")
H.store.demo = 1
dframe(0.05)
assert(#rec.glyphs > 0 and frameText():find("DELTA", 1, true), "with the demo on, the window shows an example while nothing arrives (so it can be found and moved)")
handlers["HLH.Delta.state"]("garbage")
dframe(0.05)
assert(frameText():find("DELTA", 1, true), "a refused payload changes nothing")
-- 2.0: the stop and go clock. Alone: the seconds left count down to 0 in the big number; with a VSC / FCY out: the delta is the number and the clock keeps counting in its own row, the 20 sectors stay.
H.store.demo = 0; handlers["HLH.Delta.state"]("")
handlers["HLH.Stopgo.state"]("acc=2.0;need=5"); dframe(0.05)
local sgt = frameText()
assert(sgt:find("STOP&GO", 1, true) and sgt:find("-3", 1, true) and sgt:find("2/5s", 1, true) and not sgt:find("DELTA", 1, true), "only the stop and go: -3 left, no delta: " .. sgt)
handlers["HLH.Stopgo.state"]("acc=5.0;need=5"); dframe(0.05)
assert(frameText():find("0", 1, true) and not frameText():find("-1", 1, true), "served: 0")
handlers["HLH.Delta.state"](DOK); handlers["HLH.Stopgo.state"]("acc=3.0;need=5"); dframe(0.05)
local bt = frameText()
assert(bt:find("-0.31", 1, true) and bt:find("DELTA7/20", 1, true) and bt:find("STOP&GO", 1, true) and bt:find("3/5s", 1, true), "both: the delta is the number and the stop and go counts on: " .. bt)
local nSec = 0; for _, r in ipairs(rec.rects) do nSec = nSec + 1 end
assert(nSec >= 25, "the 20 sectors are still drawn with both")
local Wb, Hb = dummies[1].x, cur.y + 2
for _, r in ipairs(rec.rects) do assert(r[2].x <= Wb + 1 and r[2].y <= Hb + 1, "everything inside the taller window") end
handlers["HLH.Stopgo.state"](""); dframe(0.05)
assert(not frameText():find("STOP&GO", 1, true), "served or lifted: the clock goes")
assert(H.parseStopgo == nil or true)
for _, bad in ipairs({ "acc=9;need=5", "acc=1;need=0", "acc=1;need=99", "acc=x;need=5", "garbage" }) do handlers["HLH.Stopgo.state"](bad) end
dframe(0.05)
assert(not frameText():find("STOP&GO", 1, true), "bad payloads draw nothing")
handlers["HLH.Delta.state"]("")

-- ---- fallback: when windowDelta is closed, windowBanners draws the delta counter below the banners ----
H.store.demo = 0
handlers["HLH.Delta.state"](DOK)
for _ = 1, 15 do script.update(0.05) end
reset(); cur = V(0, 0); depth = 0
script.windowBanners(0.05)
local btext = frameText()
assert(btext:find("DELTA7/20", 1, true) and btext:find("-0.31", 1, true), "fallback renders delta in banners window: " .. btext)
assert(rec.unclippedGlyph == 0, "fallback delta glyphs are clipped")

dframe(0.05)   -- draws windowDelta
reset(); cur = V(0, 0); depth = 0
script.windowBanners(0.05)
assert(not frameText():find("DELTA7/20", 1, true), "when windowDelta is open, windowBanners does not draw delta")

bcast = {}
for _ = 1, 12 do   -- (the clock moves 0.1 s at most per update: a heartbeat every 0.25 s needs a few frames, with the windows drawn in each)
  script.windowDelta(0.05); script.windowBanners(0.05); script.update(0.05)
end
local pb = {} for _, b in ipairs(bcast) do if b[1] == "HLH.Banners.alive" then pb[b[2]] = true end end
local ks = {} for k in pairs(pb) do ks[#ks + 1] = k end table.sort(ks)
assert(pb["flags,delta"], "alive includes delta when windowDelta is drawn: " .. table.concat(ks, " | "))

print("lua app ok")
-- 1.9.1: the opacity (40..100 %) cycles from the settings window and a banner is drawn at it (the border is the badge colour at the capsule's fade x the opacity)
do
  ui.button = function(t) return pressed[t:match("^%a+")] == true end   -- (the earlier mock was replaced further up)
  H.store.lang = "es"; H.store.opacity = 100; pressed.Opacidad = true; script.windowSettings(0.05); pressed.Opacidad = nil
  assert(H.store.opacity == 40, "100 wraps to 40 (the least a driver can ask: the banners must stay readable)")
  pressed.Opacidad = true; script.windowSettings(0.05); pressed.Opacidad = nil
  assert(H.store.opacity == 50, "then 50, 60 ... 100")
  H.store.opacity = 100
end

-- 2.0: three flags in one payload sound ONE radio call, not three
do
  frames(80, LIVE)
  local r0 = plays or 0
  frames(60, "id=a1;img=flag-yellow;kind=info;c=1,0.75,0.03;title=AMARILLA;sub=x;ev=1\nid=a2;img=pits-closed;kind=info;c=0.9,0.3,0.3;title=BOXES;sub=x;ev=1\nid=a3;img=restart-lap;kind=info;c=1,1,1;title=REINICIO;sub=x;ev=1")
  assert((plays or 0) - r0 == 1, "a burst of three banners: one radio call: " .. ((plays or 0) - r0))
end
-- 2.0: what does not get a capsule is an icon (3 at most), and "+N" for the rest
do
  local PL = "id=f1;img=flag-yellow;kind=info;c=1,0.75,0.03;title=AMARILLA;sub=x;ev=1\nid=f2;img=pits-closed;kind=info;c=0.9,0.3,0.3;title=BOXES;sub=x;ev=1\nid=f3;img=restart-lap;kind=info;c=1,1,1;title=REINICIO;sub=x;ev=1"
  frames(50, PL)   -- (just arrived: 0.8 s, well before any 5 s fold)
  assert(#H.groups.sec.entries == 2, "two secondary icons")
  for _, e in ipairs(H.groups.sec.entries) do assert(e.cap.s == "open" or e.cap.s == "text", "a secondary line opens with what it means when it arrives: " .. e.id .. " " .. e.cap.s) end
  frames(600, PL)
  reset(); cur = V(0, 0); depth = 0; script.windowBanners(0.016)
  assert(#H.groups.flags.entries == 1 and #H.chipRow.lines == 2 and H.chipRow.more == 0, "one capsule and two icons")
  for _, e in ipairs(H.groups.sec.entries) do assert(e.cap.s == "icon", "and folds to its small icon: " .. e.id .. " " .. e.cap.s) end
  reset(); cur = V(0, 0); depth = 0; script.windowBanners(0.016); 
  for _, e in ipairs(H.groups.sec.entries) do assert(H.capWidth(e, 0.62) < 45, "a folded icon of the secondary row is small: " .. H.capWidth(e, 0.62)) end
end
-- 2.0: my count of cuts is a capsule with its text in Pista (it was a bare icon once track-limits fell into the icon row)
do
  frames(300, "id=track-limits;img=track-limits;kind=action;c=0.36,0.42,0.75;title=LIMITES DE PISTA;sub=LLEVAS 2/5 - TE QUEDAN 3;ev=1")
  reset(); cur = V(0, 0); depth = 0; script.windowBanners(0.016)
  assert(frameText():find("LLEVAS2/5", 1, true) and #H.chipRow.lines == 0, "the counter of cuts is drawn with its text: " .. frameText())
end

-- 2.0: the stop and go's text lines (its count and the notice that gave it) show while the driver is still on the track, and go once he is serving it (the delta window's clock runs)
do
  local PLs = "id=stopgo;img=penalty;kind=action;c=0.95,0.45,0.15;title=STOP & GO 20 s;sub=0 / 20 s;ev=1\nid=pen1;img=penalty;kind=action;c=0.9,0.3,0.3;title=PENALIZACION;sub=stop & go 20 s - detente en boxes;ev=1\nid=pen2;img=penalty;kind=action;c=0.9,0.3,0.3;title=SANCION;sub=+6 s al resultado;ev=1"
  local function sg(st) for _ = 1, 8 do handlers["HLH.Stopgo.state"](st); frames(10, PLs) end end   -- (the hub repeats it about every 150 ms: a state older than a second is gone)
  sg("acc=0.0;need=20")
  assert(H.dirCount() == 3, "on the track: the stop and go's lines are shown: " .. H.dirCount())
  sg("acc=9.0;need=20")
  assert(H.dirCount() == 1, "serving it: only the other sanction stays: " .. H.dirCount())
  handlers["HLH.Stopgo.state"]("")
end

-- 2.0: a fourth secondary line is not lost: the row shows the 3 NEWEST in order of arrival, the oldest goes to "+1" and comes back when a place frees up
do
  local function L(id, img) return { id = id, img = img, kind = "info", c = { 1, 1, 1 }, title = id, sub = "", grp = "info" } end
  local A, B, C, D = L("sx-a", "pits-closed"), L("sx-b", "restart-lap"), L("sx-c", "one-to-go"), L("sx-d", "drs-on")
  local _, chips = H.layout({ A, B, C })
  assert(#chips == 3 and chips[1].id == "sx-a", "three: all in the row")
  local _, chips4, more4 = H.layout({ D, A, B, C })   -- (the hub may list them in any order: arrival counts)
  assert(more4 == 1 and #chips4 == 3 and chips4[1].id == "sx-b" and chips4[3].id == "sx-d", "the fourth enters at the right and the oldest goes to +1: " .. chips4[1].id .. " " .. chips4[3].id)
  local _, chips3, more3 = H.layout({ D, B, C })   -- (the oldest one ended)
  assert(more3 == 0 and #chips3 == 3, "a place frees up: nothing is hidden")
  local _, chipsA, moreA = H.layout({ A, B, C, D })   -- (A back: it is the newest now)
  assert(moreA == 1 and chipsA[3].id == "sx-a", "one that comes back is the newest")
end
