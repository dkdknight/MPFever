"""The interface emptied before a load made in the game (0.9.14, #663, #462; C.clearUiForLoad and C.loadWithPlan in
mod/mpfever_1/content/mpfever_common.lua; switch MPFEVER_LOADCLEANUI=0), offline.

A resynchronisation loads the host's game from a script frame, with whatever the player has open. #663 (daninida, 2026-12-23
21:46:40): the management mode pushed 11 s before the load; #462 (teund): an action of the selector in progress. The game
unloaded, an interface object's destructor asked for a node that was gone ("m_data->activeNodeIds[id]", NodeStorage.cpp:52) and
the game stopped. The game's own load is only reachable from its pause menu, the tools shelved. Now, as the game's missions do
before a cut scene: the tools are popped the game's own way (the react event "clearToolStack"), the windows closed
(api.gui.closeAllWindows, the "close all" key), and the load is given two frames later.

Checked here, on the real functions run with a stand-in for the game's api.gui and app (lupa):
  - the order: tools, windows, the line in the log, then the load at the second frame after, not before;
  - a call the game refuses changes nothing else: the other one is made, the load is given; both refused: loaded at once;
  - MPFEVER_LOADCLEANUI=0: loaded at once, nothing touched, as before;
  - with a plan of personal mods (the savegame's details read first): cleared when the details have come, the load gets the same
    details as with the switch off; the details missing: loaded with its own mods, cleared as well;
  - both callers give a "later" that runs a function queued from a queued function at a later frame.
What it cannot show: that the game no longer stops (1 load in 5 made with a mode open did). In a game: any scenario with a
resynchronisation writes "resynchronisation: interface cleared before the load (tools, windows)" before each load.
Needs lupa (pip install lupa).
Run: python tests/test_loadcleanui0914.py
"""
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
CONTENT = ROOT / "mod" / "mpfever_1" / "content"
common = (CONTENT / "mpfever_common.lua").read_text(encoding="utf-8").replace("\r\n", "\n")
bridge = (CONTENT / "mpfever_bridge.script.lua").read_text(encoding="utf-8").replace("\r\n", "\n")
ui = (CONTENT / "mpfever_ui.script.lua").read_text(encoding="utf-8").replace("\r\n", "\n")
fails = []


def check(cond, name, got=""):
    print(("ok   " if cond else "FAIL ") + name + (f" ({got})" if got != "" and not cond else ""), flush=True)
    if not cond:
        fails.append(name)
    return cond


def grab(name):
    m = re.search(r"^function C\." + name + r"\(.*?^end\n", common, re.S | re.M)
    check(m is not None, "C." + name + " found")
    return m.group(0) if m else ""


CLEAR, LOAD = grab("clearUiForLoad"), grab("loadWithPlan")

# ---------------------------------------------------------------- 1. the source
check('if os.getenv("MPFEVER_LOADCLEANUI") == "0" then return false end' in CLEAR, "the switch: MPFEVER_LOADCLEANUI=0")
check('api.gui.fireReactEvent("clearToolStack", nil)' in CLEAR and "api.gui.closeAllWindows()" in CLEAR, "the game's own two calls")
check("disableToolActions" not in CLEAR and "disableToolActions" not in LOAD, "the tools' actions are not switched off (nothing would switch them on again if the load did not start)")
check(LOAD.count("app.loadGame(") == 2 and "app.loadGame(id, false, details)" in LOAD and "app.loadGame(id, false)" in LOAD,
      "one place gives the game its load (with the details, or without as before)", LOAD.count("app.loadGame("))
check(LOAD.count("load()") == 3 and LOAD.count("load(details)") == 1 + 1, "the four loads of the function go through it", (LOAD.count("load()"), LOAD.count("load(details)")))
check("later(function() later(go) end)" in LOAD, "the load two frames after the interface was emptied")
check("C.loadWithPlan(id, log, function(fn) G.waits[#G.waits + 1] = { at = G.frames + 1, fn = fn } end)" in bridge
      and "local current = G.waits\n\t\tG.waits = setmetatable({}, WAITS_MT)" in bridge,
      "the bridge's 'later': the next frame; a wait added while the waits run is kept for the frame after")
check("C.loadWithPlan(id, log, function(fn) U.later = U.later or {}; U.later[#U.later + 1] = fn end)" in ui
      and "local fns = U.later\n\t\tU.later = {}" in ui,
      "the interface hook's 'later': the same")

try:
    import lupa.lua52 as lupa
except ImportError:
    lupa = None
    print("note lupa is not installed (pip install lupa): the functions are not run")

if lupa is not None:
    L = lupa.LuaRuntime(unpack_returned_tuples=True)
    # (C is a local of the real file: a local here too, never a global)
    L.execute('''
ENV = {}
os = { getenv = function(k) return ENV[k] end }
function fresh()
	CALLS, LOGS, LATER, LOADED, NLOAD = {}, {}, {}, nil, 0
	REFUSE = {}
	PLAN, OFF, DONE, INFO, NOINFO = nil, nil, true, { mods = { { name = "m1" }, { name = "personal" } }, metadata = {} }, false
	api = { gui = {
		fireReactEvent = function(name, param) CALLS[#CALLS + 1] = "event " .. tostring(name) .. " " .. tostring(param); if REFUSE.tools then error("no react here") end end,
		closeAllWindows = function() CALLS[#CALLS + 1] = "closeAllWindows"; if REFUSE.windows then error("refused") end end },
		type = { SaveGameDetails = { new = function(info) return { of = info } end } } }
	app = {
		loadGame = function(...) NLOAD = NLOAD + 1; CALLS[#CALLS + 1] = "loadGame"; LOADED = { n = select("#", ...), id = (select(1, ...)), flag = (select(2, ...)), details = (select(3, ...)) } end,
		getSavegameInfo = function(id) if NOINFO then error("no info") end
			return { isCompleted = function() return DONE end, get = function() return { info = INFO } end } end }
end
function logf(s) LOGS[#LOGS + 1] = s; CALLS[#CALLS + 1] = "log" end
function later(fn) LATER[#LATER + 1] = fn end
function frame() local l = LATER; LATER = {}; for _, fn in ipairs(l) do fn() end end
function names(t) local o = {} for _, m in ipairs(t or {}) do o[#o + 1] = m.name end return table.concat(o, ",") end
local C = {
	loadPlan = function() return PLAN end,
	dlcOffList = function() return OFF end,
	planMods = function(mods, plan) local out = {} for _, m in ipairs(mods) do if not plan.drop[m.name] then out[#out + 1] = m end end return out, { "personal" }, {} end,
	dropDlcs = function(mods, off, descs) return mods, {} end,
}
''' + CLEAR + LOAD + '''
LOADWITHPLAN, CLEARUI = C.loadWithPlan, C.clearUiForLoad
''')
    ev = L.eval
    LINE = "resynchronisation: interface cleared before the load (tools, windows)"

    # ---- no plan: the usual resynchronisation
    L.execute('fresh(); LOADWITHPLAN("SAVE", logf, later)')
    check(ev('table.concat(CALLS, "|")') == "event clearToolStack nil|closeAllWindows|log", "the tools popped, the windows closed, the line written, no load yet", ev('table.concat(CALLS, "|")'))
    check(ev("LOGS[1]") == LINE, "the line: " + LINE, ev("LOGS[1]"))
    L.execute("frame()")
    check(ev("NLOAD") == 0, "one frame later: not loaded yet")
    L.execute("frame()")
    check(ev("NLOAD") == 1 and ev("LOADED.n") == 2 and ev("LOADED.id") == "SAVE" and ev("LOADED.flag") is False, "two frames later: loaded, with the two arguments of before", ev("LOADED and LOADED.n"))
    L.execute("frame(); frame()")
    check(ev("NLOAD") == 1 and ev("#LATER") == 0, "once")

    # ---- the switch
    L.execute('fresh(); ENV.MPFEVER_LOADCLEANUI = "0"; LOADWITHPLAN("SAVE", logf, later)')
    check(ev('table.concat(CALLS, "|")') == "loadGame" and ev("LOADED.n") == 2 and ev("#LATER") == 0 and ev("#LOGS") == 0,
          "MPFEVER_LOADCLEANUI=0: loaded at once, nothing touched, nothing written", ev('table.concat(CALLS, "|")'))
    L.execute("ENV.MPFEVER_LOADCLEANUI = nil")

    # ---- a call the game refuses
    L.execute('fresh(); REFUSE.tools = true; LOADWITHPLAN("SAVE", logf, later)')
    check(ev('table.concat(CALLS, "|")') == "event clearToolStack nil|closeAllWindows|log" and "tools NOT: " in ev("LOGS[1]") and "no react here" in ev("LOGS[1]")
          and ev("LOGS[1]").endswith(", windows)"), "the tools' event refused: said with its error, the windows closed all the same", ev("LOGS[1]"))
    L.execute("frame(); frame()")
    check(ev("NLOAD") == 1, "  loaded two frames later")
    L.execute('fresh(); REFUSE.windows = true; LOADWITHPLAN("SAVE", logf, later); frame(); frame()')
    check(ev("NLOAD") == 1 and "(tools, windows NOT: " in ev("LOGS[1]"), "the windows refused: said, loaded two frames later", ev("LOGS[1]"))
    L.execute('fresh(); REFUSE.tools = true; REFUSE.windows = true; LOADWITHPLAN("SAVE", logf, later)')
    check(ev("NLOAD") == 1 and ev("#LATER") == 0 and "tools NOT: " in ev("LOGS[1]") and "windows NOT: " in ev("LOGS[1]") and "NOT cleared" in ev("LOGS[1]"),
          "both refused: said, nothing to wait for, loaded at once as before", ev("LOGS[1]"))
    L.execute('fresh(); api.gui = nil; LOADWITHPLAN("SAVE", logf, later)')
    check(ev("NLOAD") == 1 and ev("#LATER") == 0, "no interface in this Lua state: loaded at once as before")

    # ---- a plan of personal mods: the savegame's details first
    L.execute('fresh(); PLAN = { drop = { personal = true }, add = {}, n = 1 }; DONE = false; LOADWITHPLAN("SAVE", logf, later)')
    check(ev("#CALLS") == 0 and ev("#LATER") == 1, "with a plan: the details asked first, the interface not touched yet")
    L.execute("frame(); frame(); frame()")
    check(ev("#CALLS") == 0 and ev("NLOAD") == 0, "  while they have not come: nothing")
    L.execute("DONE = true; frame()")
    check(ev('table.concat(CALLS, "|")') == "log|event clearToolStack nil|closeAllWindows|log" and "personal mods: the host's game loaded without personal" in ev("LOGS[1]") and ev("LOGS[2]") == LINE,
          "  the details came: the plan's line, then the interface emptied", ev('table.concat(CALLS, "|")'))
    L.execute("frame()")
    check(ev("NLOAD") == 0, "  one frame later: not loaded yet")
    L.execute("frame()")
    check(ev("NLOAD") == 1 and ev("LOADED.n") == 3 and ev("names(LOADED.details.mods)") == "m1" and ev("LOADED.details.of == INFO"), "  two frames later: loaded with the plan's details", ev("LOADED and LOADED.n"))
    L.execute('fresh(); ENV.MPFEVER_LOADCLEANUI = "0"; PLAN = { drop = { personal = true }, add = {}, n = 1 }; LOADWITHPLAN("SAVE", logf, later); frame()')
    check(ev('table.concat(CALLS, "|")') == "log|loadGame" and ev("LOADED.n") == 3 and ev("names(LOADED.details.mods)") == "m1" and ev("LOADED.details.of == INFO"),
          "  MPFEVER_LOADCLEANUI=0: the same details, loaded in the frame they came, as before", ev('table.concat(CALLS, "|")'))
    L.execute("ENV.MPFEVER_LOADCLEANUI = nil")
    # the session's DLCs off, no plan: the same path
    L.execute('fresh(); OFF = { dlc = true }; LOADWITHPLAN("SAVE", logf, later); frame(); frame(); frame()')
    check(ev("NLOAD") == 1 and ev("LOADED.n") == 3 and ev("names(LOADED.details.mods)") == "m1,personal" and ev("LOGS[1]") == LINE, "a DLC off for the session, no plan: the details, cleared, loaded")
    # the details cannot be read, or never come
    L.execute('fresh(); PLAN = { drop = {}, add = { "x" }, n = 1 }; NOINFO = true; LOADWITHPLAN("SAVE", logf, later)')
    check(ev("NLOAD") == 0 and "the savegame's details cannot be read here" in ev("LOGS[1]") and ev("LOGS[2]") == LINE, "the details cannot be read: said, the interface emptied", ev("LOGS[1]"))
    L.execute("frame(); frame()")
    check(ev("NLOAD") == 1 and ev("LOADED.n") == 2, "  loaded with its own mods two frames later")
    L.execute('fresh(); PLAN = { drop = {}, add = { "x" }, n = 1 }; INFO = nil; LOADWITHPLAN("SAVE", logf, later); frame()')
    check(ev("NLOAD") == 0 and "the savegame's details did not come" in ev("LOGS[1]") and ev("LOGS[2]") == LINE, "the details did not come: said, the interface emptied")
    L.execute("frame(); frame()")
    check(ev("NLOAD") == 1 and ev("LOADED.n") == 2, "  loaded with its own mods two frames later")

print()
if fails:
    print("FAILED: " + str(len(fails)))
    for f in fails:
        print("  " + f)
    sys.exit(1)
print("test_loadcleanui0914: all passed")
