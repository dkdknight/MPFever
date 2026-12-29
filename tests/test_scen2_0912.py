"""The autotest scenarios `tutorial` (#633) and `modguard` (#635) of 0.9.12, without a game.

Two fixes of 0.9.12 could not be tried in a game by an autotest: the tutorial ended for the session (no test savegame has the
tutorial running) and the module editor's guard (nobody clicks in an autotest). The scenarios make the missing condition:
  - tutorial: the host starts the tutorial with the game's own new-game event, lets it run, arms the session's check again
    and looks whether it is ended; every game writes "TUTORIAL state <phase>" lines;
  - modguard: the native module is told a click of the module editor is held (control line "mg2test <n>", only with
    MPFEVER_MG2TEST=1), the other game builds, the "mbstale" event must come.
Checked here: the handlers exist, load the module, and RUN on a made-up game (frames counted by hand): the lines and the
results they give when the fix works, when its switch is set, and when the tutorial does not start; the native module's test
line (behind MPFEVER_MG2TEST, read in the control file, calls the real Mg2Held / Mg2LetGo).
Needs lupa. Run: python tests/test_scen2_0912.py
"""
import os
import re
import sys

import lupa

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(HERE, "..")
failures = []


def read(*parts):
    with open(os.path.join(ROOT, *parts), encoding="utf-8") as f:
        return f.read().replace("\r\n", "\n")


def check(what, cond):
    print(("  ok    " if cond else "  FAIL  ") + what)
    if not cond:
        failures.append(what)


auto = read("mod", "mpfever_1", "content", "mpfever_autotest.lua")
bridge = read("mod", "mpfever_1", "content", "mpfever_bridge.script.lua")
native = read("native", "mpfever_native.cpp")


def grab(name):
    m = re.search(r"^H\." + name + r" = function\(from, p\)\n.*?^end\n", auto, re.S | re.M)
    check("H." + name + " is there", m is not None)
    return m.group(0) if m else ""


TU, MG = grab("tutorial"), grab("modguard")
kinds = re.search(r"G\.AUTOTEST_KINDS = \{\}\nfor n in \((.*?)\):gmatch", bridge, re.S)
names = set(re.findall(r"[a-z_0-9]+", " ".join(re.findall(r'"([^"]*)"', kinds.group(1))))) if kinds else set()
for k in ("tutorial", "modguard"):
    check("'" + k + "' loads the module (G.AUTOTEST_KINDS)", k in names)
check("the bridge still has what the scenarios use", all(s in bridge for s in (
    "G.tutorialOff = function(found)", "G.tutorialChecked", "G.tutorialSentAt", "G.tutorialReq", "G.mbStaleSay = function(origin, why)",
    "G.mbStaled = (G.mbStaled or 0) + 1", 'local mbId = tonumber(line:match("^mbstale (%d+)"))')))

print("the native module's test line")
check("only with MPFEVER_MG2TEST=1", 'GetEnvironmentVariableA("MPFEVER_MG2TEST", v, 3) == 1 && v[0] == \'1\'' in native
      and "if (!Mg2TestOn() || !Mg2On()) return;" in native)
check("read in the control file", 'memcmp(l, "mg2test ", 8) == 0' in native and "if (mg2Want >= 0) Mg2TestPoll(mg2Want);" in native)
# (0.9.14: the test click that ends leaves as a released build does, for the scenario's second click)
check("the real decisions: held, gone, let go", "Mg2Held(&g_mg2, 900000 + want, GetTickCount64());" in native
      and "Mg2Released(&g_mg2, 900000 + was, GetTickCount64());" in native and "if (g_mg2Test > 0) Mg2LetGo();" in native)
check("the players' path is untouched (the tool's site test, the two guards)", "if (Mg2On() && IsModuleBuilderSite(caller)) {" in native
      and native.count("if (Mg2LetGo()) *(i32*)(self + ") == 2)

lua = lupa.LuaRuntime(unpack_returned_tuples=True)
lua.execute(r"""
function fresh(role, env)
	LINES, SENT, CTL, FINISHED, ENV = {}, {}, {}, 0, env or {}
	os.getenv = function(k) return ENV[k] end
	C = { ROLE = role }
	G = { waits = {}, frames = 0, wbp = function(sp) return sp end }
	AUTO = {}
	H = {}
	MISSION = { tasks = {} }
	T = 1000
	function log(s) LINES[#LINES + 1] = s end
	function shortErr(e) return tostring(e) end
	function gameTime() return T end
	function autoFinish() FINISHED = FINISHED + 1 end
	function uiRequest(fn, a) SENT[#SENT + 1] = fn .. ":" .. tostring(a[2]) .. "/" .. tostring(a[3]); if ONSENT then ONSENT(a) end end
	function nativeCtl(l) CTL[#CTL + 1] = l; if ONCTL then ONCTL(l) end end
	function edgeCount() return 10 end
	function matrixPlace(k) return 5, { c = {} }, {}, {} end
	function buildMatrixProposal() return {} end
	function deferredSend(cmd, cb) BUILDS = (BUILDS or 0) + 1; if ONBUILD then ONBUILD() end; cb({}, true) end
	api = { engine = { system = { gameScriptSystem = { getEntityForGameScript = function() return 3 end } },
		getComponent = function() return { state = MISSION } end, util = { getPlayer = function() return 1 end } },
		type = { ComponentType = { GAME_SCRIPT = 1 }, Context = { new = function() return {} end } } }
	ONSENT, ONCTL, ONBUILD, BUILDS, TICK = nil, nil, nil, 0, nil
end
-- the frames of a game: the waits whose frame came are run (as the bridge's loop does), each frame calls TICK
function run(frames)
	for _ = 1, frames do
		G.frames = G.frames + 1
		T = T + 3
		if TICK then TICK() end
		local due = {}
		for i = #G.waits, 1, -1 do if G.waits[i].at <= G.frames then due[#due + 1] = table.remove(G.waits, i) end end
		for i = #due, 1, -1 do due[i].fn() end
	end
end
function has(t, s) for _, l in ipairs(t) do if l:find(s, 1, true) then return true end end return false end
""")
lua.execute("H = {}")
lua.execute(TU)
lua.execute("TUTORIAL = H.tutorial")
lua.execute(MG)
lua.execute("MODGUARD = H.modguard")
g = lua.globals()
ev = lua.eval


def lines():
    return list(g.LINES.values())


print("tutorial, the host's game: started, run, ended by the session's check")
lua.execute("""
fresh("host")
ONSENT = function(a) if a[3] == "initNewGame" then MISSION = { isTutorialActive = true, guiTimeSeconds = 0, tasks = { {}, {} } } end end
TICK = function()
	if MISSION.isTutorialActive and MISSION.isComplete ~= true then MISSION.guiTimeSeconds = MISSION.guiTimeSeconds + 1 / 60 end
	-- the bridge's H.session, some frames after the scenario armed it again
	if G.tutorialChecked == false and G.frames > 3200 then G.tutorialChecked = true; G.tutorialReq = (G.tutorialReq or 0) + 1; MISSION = { isComplete = true, tasks = {} } end
end
G.tutorialChecked = true
G.tutorialReq = 1
G.tutorialSentAt = 77
G.tutorialOff = function() error("not to be called here") end
TUTORIAL("launcher", { role = "host" })
run(6000)
""")
L = lines()
check("the new-game event sent as an interface command (every game applies it)", ev('SENT[1] == "makeScriptingSendEventCmd:/initNewGame"'))
check("state lines before, started, running, ended", all(any(("TUTORIAL state " + ph + " host:") in l for l in L) for ph in ("before", "started", "running", "ended")))
check("started: the tutorial runs", any("TUTORIAL state started host: active=true complete=nil tasks=2" in l for l in L))
check("ended: complete, no task", any("TUTORIAL state ended host: active=nil complete=true tasks=0" in l for l in L))
check("the session's check did it (armed as after a load)", ev('has(AUTO.results, "the session\'s check ended the tutorial (request 1)")'))
check("verdict: ended", ev('has(AUTO.results, "-> ended on this game")') and ev("FINISHED == 1"))

print("tutorial, MPFEVER_TUTORIALKEEP=1: left running")
lua.execute("""
fresh("host", { MPFEVER_TUTORIALKEEP = "1", MPFEVER_TUTORIAL_RUN = "10" })
ONSENT = function(a) MISSION = { isTutorialActive = true, guiTimeSeconds = 0, tasks = { {} } } end
TICK = function() if G.tutorialChecked == false and G.frames > 1100 then G.tutorialChecked = true end end
G.tutorialOff = function() return false end
TUTORIAL("launcher", { role = "host" })
run(4000)
""")
check("verdict: kept, as asked", ev('has(AUTO.results, "kept running, as asked (MPFEVER_TUTORIALKEEP=1)")') and ev("FINISHED == 1"))
check("the run's length is MPFEVER_TUTORIAL_RUN", ev('has(LINES, "TUTORIAL state running host")') and ev("G.frames == 4000"))

print("tutorial: no session message, the scenario calls G.tutorialOff itself")
lua.execute("""
fresh("host", { MPFEVER_TUTORIAL_RUN = "5" })
ONSENT = function(a) MISSION = { isTutorialActive = true, guiTimeSeconds = 0, tasks = { {} } } end
CALLS = 0
G.tutorialOff = function(found) CALLS = CALLS + 1; MISSION = { isComplete = true, tasks = {} }; return found end
TICK = nil
TUTORIAL("launcher", { role = "host" })
run(5000)
""")
check("called once, after 20 s", ev("CALLS == 1") and ev('has(AUTO.results, "G.tutorialOff called by the scenario itself -> true")'))
check("verdict: ended", ev('has(AUTO.results, "-> ended on this game")'))

print("tutorial: the event starts nothing in this savegame")
lua.execute("""
fresh("host")
TUTORIAL("launcher", { role = "host" })
run(1000)
""")
check("said, and finished at once", ev('has(AUTO.results, "the tutorial did NOT start in this savegame")') and ev("FINISHED == 1"))

print("tutorial, the client's game")
lua.execute("""
fresh("client", { MPFEVER_TUTORIAL_RUN = "10" })
TUTORIAL("launcher", { role = "host" })
run(4000)
""")
L = lines()
check("it notes its states at the host's turn, drives nothing", all(any(("TUTORIAL state " + ph + " client:") in l for l in L) for ph in ("before", "started", "running", "ended"))
      and ev("#SENT == 0") and ev("FINISHED == 0") and ev("AUTO.running == nil"))
lua.execute("""
fresh("client")
TUTORIAL("launcher", { role = "client" })
""")
check("its own turn ends at once", ev("FINISHED == 1") and ev('has(AUTO.results, "driven by the host\'s game only")'))

print("modguard, the game with the held click")
lua.execute("""
fresh("host", { MPFEVER_MG2TEST = "1" })
G.mbStaled = 2
TICK = function() if G.frames == 1300 then G.mbStaled = G.mbStaled + 1 end end   -- the native event after the other game's build
MODGUARD("launcher", { role = "host" })
run(2500)
""")
check("the test line written after a quiet time, taken off at the end", ev('CTL[1] == "mg2test 1"') and ev('CTL[#CTL] == "mg2test 0"'))
check("no event while nobody builds", ev('has(AUTO.results, "5 s with no build: 0 event(s) (as it must)")'))
check("the event after the other game's build", ev('has(AUTO.results, "1 mbstale event(s)")') and ev('has(AUTO.results, "the tool would have let its station go")'))
check("finished once", ev("FINISHED == 1"))
# (0.9.14, #679 #682) a second click as the first one ends, a third one well after the second one's end
check("0.9.14: the second click replaces the first one (no 'mg2test 0' between), the third comes after one",
      ev('CTL[2] == "mg2test 2"') and ev('CTL[3] == "mg2test 0"') and ev('CTL[4] == "mg2test 3"') and ev("#CTL == 5"))
check("  without MPFEVER_MG2OWN: no event of its own is the expected result",
      ev('has(AUTO.results, "a second click right after the first one\'s build: 0 \'own\' event(s) of 0 -> none of its own, as it must (MPFEVER_MG2OWN is not set)")'))
check("  the third click: nothing", ev('has(AUTO.results, "a third click well after the second one\'s build: 0 event(s) (as it must)")'))

lua.execute("""
fresh("host", { MPFEVER_MG2TEST = "1", MPFEVER_MG2OWN = "1" })
G.mbStaled = 0
ONCTL = function(l) if l == "mg2test 2" then OWNAT = G.frames + 30 end end
TICK = function()
	if G.frames == 1300 then G.mbStaled = G.mbStaled + 1 end                                                         -- the other game's build
	if OWNAT and G.frames == OWNAT then G.mbStaled = G.mbStaled + 1; G.mbStaledOwn = (G.mbStaledOwn or 0) + 1 end    -- "mbstale <id> own"
end
MODGUARD("launcher", { role = "host" })
run(2500)
""")
check("  MPFEVER_MG2OWN=1: the second click's 'own' event is the expected result",
      ev('has(AUTO.results, "1 \'own\' event(s) of 1 -> the tool would have let its station go (#679)")') and ev("FINISHED == 1"))
check("  and the third click, 4 s after the second one's end: nothing", ev('has(AUTO.results, "a third click well after the second one\'s build: 0 event(s) (as it must)")'))
lua.execute("""
fresh("host", { MPFEVER_MG2TEST = "1", MPFEVER_MG2OWN = "2500" })
G.mbStaled = 0
TICK = function() if G.frames == 1300 then G.mbStaled = G.mbStaled + 1 end end
MODGUARD("launcher", { role = "host" })
run(2600)
""")
check("  MPFEVER_MG2OWN=2500 and no event: said as a failure; the third click waits past that window",
      ev('has(AUTO.results, "NO \'own\' event: its own previous build was not counted")') and ev("FINISHED == 1"))
lua.execute("""
fresh("host", { MPFEVER_MG2TEST = "1" })
G.mbStaled = 0
ONCTL = function(l) if l == "mg2test 2" then OWNAT = G.frames + 30 end end
TICK = function()
	if G.frames == 1300 then G.mbStaled = G.mbStaled + 1 end
	if OWNAT and G.frames == OWNAT then G.mbStaled = G.mbStaled + 1; G.mbStaledOwn = (G.mbStaledOwn or 0) + 1 end
end
MODGUARD("launcher", { role = "host" })
run(2500)
""")
check("  an 'own' event without MPFEVER_MG2OWN: said as a failure", ev('has(AUTO.results, "\'own\' EVENT although MPFEVER_MG2OWN is not set")'))

lua.execute("""
fresh("host", { MPFEVER_MG2TEST = "1", MPFEVER_NOMODGUARD2 = "1" })
MODGUARD("launcher", { role = "host" })
run(4000)
""")
check("MPFEVER_NOMODGUARD2=1: no event is the expected result", ev('has(AUTO.results, "none, as asked (MPFEVER_NOMODGUARD2=1)")') and ev("FINISHED == 1"))
lua.execute("""
fresh("host", { MPFEVER_MG2TEST = "1" })
MODGUARD("launcher", { role = "host" })
run(4000)
""")
check("no event with the guard on: said as a failure", ev('has(AUTO.results, "NO event: the guard did not see the build")'))
lua.execute("""
fresh("host", {})
MODGUARD("launcher", { role = "host" })
run(10)
""")
check("MPFEVER_MG2TEST missing: said", ev('has(AUTO.results, "MPFEVER_MG2TEST=1 is not set")'))
lua.execute("""
fresh("host", { MPFEVER_MG2TEST = "1" })
G.mbStaled = 0
TICK = function() if G.frames == 300 then G.mbStaled = 1 end end   -- an event before any build
MODGUARD("launcher", { role = "host" })
run(4000)
""")
check("an event in the quiet time is said", ev('has(AUTO.results, "5 s with no build: 1 event(s) (NONE expected)")'))

print("modguard, the other game")
lua.execute("""
fresh("client", { MPFEVER_MG2TEST = "1" })
SAID = 0
G.mbStaleSay = function(origin) SAID = SAID + 1 end
ORIG = G.mbStaleSay
ONBUILD = function() G.mbStaleSay("Host") end   -- H.mb_stale of the bridge, when the host's game tells
MODGUARD("launcher", { role = "host" })
run(700)
B1 = BUILDS
run(2000)
""")
check("it builds one road, after the click is held and the quiet time", ev("B1 == 0") and ev("BUILDS == 1"))
check("the road's line and the count of what it was told", ev('has(LINES, "MODGUARD client (other game) road from node 5: built")')
      and ev('has(LINES, "MODGUARD client (other game): told 1 time(s)")') and ev("SAID == 1"))
check("the chat's function given back, nothing finished from here", ev("G.mbStaleSay == ORIG") and ev("FINISHED == 0") and ev("G.modguardOther == nil"))

print()
if failures:
    print("FAILED: " + str(len(failures)))
    sys.exit(1)
print("ALL PASS")
