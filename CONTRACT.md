# Contract between a game script and the app

The app is a **renderer**. It is installed once and works with any server (any league, any hosting client) whose CSP script speaks this contract. It knows nothing about servers: no server address, no server
id, no token, no account, and it opens no connection. Everything about *which* server, *which* driver and *what to say* belongs to the script that the server hands to the game (the hub), which already knows its
server, the driver's slot and name, and the driver's token.

The app is a CSP Lua app (`apps/lua/hlh_banners`). Script and app talk through CSP's shared events (`ac.broadcastSharedEvent` / `ac.onSharedEvent`), inside the game: no port, no network. (An earlier draft in
Python used a local HTTP port; `apps/python/` is kept only as history. Its measurements: AC's GL is drawn in the window's own coordinates, `winsound` plays, two apps can share settings through a file.)

## script -> app: event `HLH.Banners.lines` (every ~150 ms; it is also the data's heartbeat)
The data is a string: one banner per line, fields `key=value` separated by `;`:

```
id=flag;img=flag-yellow;kind=info;c=1,0.757,0.027;title=AMARILLA;sub=PRECAUCION EN PISTA;ev=12
```
- `id`: the place of the banner (`flag`, `owed`, `winner`...): one capsule per id; two lines with the same id = the newest wins.
- `img`: an icon name, looked up in the app's own `icons/` folder (letters, digits, dashes; never a path or URL). Since 1.6 also `lane-choice` and `single-file` (restart places). A line whose icon is
  `penalty`, `drive-through-pass`, `drive-through-pits`, `flag-black`, `flag-bw`, or `track-limits` whose text does not say it is under review (`REVISI` / `REVIEW`), plays the app's penalty siren
  (its own volume) instead of the radio call; with the siren set to 0 it gets the radio call like any other banner. A text that says it is under review (`REVISI` / `REVIEW`) never sounds it.
- `kind`: `info` (the text folds to the icon after 5 s), `action` (the text stays while it applies), `sticky` (stays until the script stops sending it, i.e. until the session restarts).
- `c`: the badge/border colour, three numbers 0..1. `title`, `sub`: the text, **already in the driver's language** (at most 80 characters, no `;` and no control characters). `ev`: changes when the same banner happens
  again (a new cut): the capsule opens again.
- `grp` (optional): the window the banner belongs to, `flags` (the track's flag, the winner: the main window), `alerts` (urgent and personal: blue flag, danger ahead, give the place back, penalties) or `info`
  (track limits, pit lane, restarts). Without it the app decides by the icon. Each group is a window of the app that the driver moves, scales and switches on by itself; a group whose window is not
  open shows its banners in the main one. Any other value refuses the payload.
  1.7: `msgs` too, the messages window: a penalty or a drive-through (icons `penalty`, `drive-through-pass`, `drive-through-pits`) always goes there whatever `grp` says, its sub line wrapped in up to
  four lines of 30 letters. An app before 1.7 refuses a payload with `grp=msgs` whole: a script should not send it.
- `silent` (2.0, optional, `silent=1`): the banner is drawn like any other but makes no sound (no radio call, no siren). For what the script shows quietly (the pit-lane limit near the pit entry). An app before 2.0 ignores the field and would play its call: a script sends it only to an app that says 2.0 or more (`HLH.Banners.version`).
- 2.0 director's box: the notices with icons `penalty`, `drive-through-pass`, `drive-through-pits` and the instructions `frozen-order`, `form-up`, `lane-choice`, `single-file`, `swap-due` are drawn under the delta, up to THREE at once, one under the other (no rotation). An instruction should carry its short sentence of what to do in `sub`.
- 2.0 secondary row: what Pista does not draw as its one state or its two alerts (information, the other states) is up to 3 capsules in a row under it: each opens with its text, folds to its icon after 5 s and stays while the script sends it; the rest is a `+N`. A `track-limits` banner that counts a cut (a number in its text, not «REVISI» / «REVIEW») is critical: it is never folded, whatever `grp` says.
- An empty string = no banners. A payload with **one** bad line is refused whole and changes nothing on the screen. If no payload arrives for 1 s the app falls back to its demo or to nothing.
- The lines are **personal**: the script sends only what applies to this driver. The app does not filter or identify anyone.

## app -> script
- `HLH.Banners.alive` (every 0.25 s, **only while the main banners window is being drawn**; the payload lists the windows open, e.g. `flags,alerts`): the script keeps drawing the banners itself unless this beats (the window can be hidden, closed, or the app not installed).
- `HLH.Banners.lang` (every 2 s and when it changes): `auto` | `es` | `en`, the driver's choice in the app's settings window. `auto` = the script uses its own (the account's language, else Spanish);
  otherwise the script asks its server for that language.
- `HLH.Banners.units` (1.6.1, sent with the language): `kmh` | `mph`, the driver's choice. The script writes the speeds of its texts in that unit, whole numbers (`53 mph`, never `52.82`), the ones its server sends too; an older script ignores it and stays in km/h. `HLH.Delta.state` stays in km/h: the app converts its `lim`.

## script -> app: event `HLH.Stopgo.state` (2.0, about every 150 ms; `""` when none)
The stop and go this car owes: `acc=2.0;need=5` (seconds stood still, of the seconds to stand; need 1..60, acc 0..need). The delta window draws it as a clock: alone, the big number counts down (-3 ... 0) with its bar filling;
with a VSC / FCY out the delta is the number and the clock keeps counting in its own row under the 20 sectors. Anything that does not fit is refused. The banner `id=stopgo` (icon `penalty`) goes with it as before.

2.0 (two windows): the app has **Pista** (`banners`) and **Delta** (`delta`) plus settings. `grp` no longer opens windows: Pista shows ONE track state (the gravest: red, FCY, VSC, yellow, white; the winner above all), at most TWO alerts (a black / black-and-white / meatball flag is critical and never hidden, even past the two), and what is left as up to 3 icons plus `+N`. The director's notices (icons `penalty`, `drive-through-pass`, `drive-through-pits`, or `grp=msgs`) are drawn in Delta, in a line under the clock: one at a time, 6 s each, unfolding downwards and hidden when there is none. The delta, the stop and go clock and that line each appear only when they have data. The alive beat lists `flags` and, when Delta is drawn, `delta`.

2.0 also: banners that arrive in one payload sound once per kind (one siren, one fanfare, one radio call); in the main window the first banner is the flag and the next ones, once folded to their icon, carry a chip +1..+4;
the settings window has an Opacity button (40..100 %); a new version clears from the game's storage what it does not know.

## What the script may NOT make the app do
Open a file named by it, build a URL, run anything, write anything. The icon is chosen by name among the files the app ships.

## script -> app: event `HLH.Delta.state` (about every 100 ms while a delta VSC runs; `""` when it is over)
The delta of a VSC in F1 style, for the app's `delta` window: `d=-0.31;j=-0.31;n=1;sec=7;tol=0.20;cap=3.00;lim=0;v=72;res=1110111.....0.......`
- `d`: the delta in seconds against a virtual car that needs the minimum time in every sector, worked out at every frame and NOT capped (positive = slower, which is right; negative = faster than allowed); `need` (optional, default 2): the warnings the director set before a penalty, shown as `n/need`; `lim` (optional, default 0): the speed limit in km/h of a delta by speed (an FCY, or a car with no reference lap), drawn in the same box instead of the strikes; 0 = none (a VSC by sectors asks for no speed); `j` (optional, defaults to `d`): the same with the credit that can be banked limited to `cap`, i.e. what the judge counts: the number shown is `d`, the colour and the hint follow `j`; `n`: strikes (two in a row in negative = penalty); `sec`: the sector 1..20;
  `tol`, `cap`: the tolerance and the most credit; `v`: the car's speed in km/h; `res`: 20 characters, one per sector: `1` kept, `0` under the minimum, `.` not driven yet.
- Anything that does not fit (a number out of range, a `res` that is not 20 of `01.`) is refused and the window keeps what it had. Data older than 1 s is not drawn (the window shows its demo, or nothing). When the dedicated `delta` window is not open, the counter is drawn inside the main banners window below the active capsules.

