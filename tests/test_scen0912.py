"""The autotest scenarios of 0.9.12 for the plan 1.0 (H.townburst, H.latebuild), without a game.

They are scenarios, not fixes: they must reproduce in two games on one PC the two main causes of reloads in the players' reports of
0.9.11 (the towns' penalties apart after a burst of paused builds of two players, #658; a build that comes late after another build
at the same place, #638 #641), so that a fix can be shown to fail before and pass after. Checked here:
  - mpfever_autotest.lua still compiles;
  - the handlers exist and are message kinds that load the module (G.AUTOTEST_KINDS);
  - what the logs must show is written by them (the "TOWNBURST town" and "LATEBUILD junction" lines the two games' mod.log are
    compared by), with their switches;
  - the towns' dump (one sorted line per town) run on a made-up state gives the same lines whatever the order of the tables' keys.
Run: python tests/test_scen0912.py
"""
import os
import re
import sys

import lupa

HERE = os.path.dirname(os.path.abspath(__file__))
CONTENT = os.path.join(HERE, "..", "mod", "mpfever_1", "content")
failures = []


def read(name):
    with open(os.path.join(CONTENT, name), encoding="utf-8") as f:
        return f.read().replace("\r\n", "\n")


def check(what, cond):
    print(("  ok    " if cond else "  FAIL  ") + what)
    if not cond:
        failures.append(what)


auto = read("mpfever_autotest.lua")
bridge = read("mpfever_bridge.script.lua")
lua = lupa.LuaRuntime(unpack_returned_tuples=True)
ok, err = lua.eval("function(src) local f, e = (loadstring or load)(src, '=autotest'); return f ~= nil, e end")(auto)
check("mpfever_autotest.lua compiles" + ("" if ok else " (" + str(err) + ")"), bool(ok))


def grab(name):
    m = re.search(r"^H\." + name + r" = function\(from, p\)\n.*?^end\n", auto, re.S | re.M)
    check("H." + name + " is there", m is not None)
    return m.group(0) if m else ""


TB, TBD, LB, LBA = grab("townburst"), grab("townburst_done"), grab("latebuild"), grab("latebuild_at")
kinds = re.search(r"G\.AUTOTEST_KINDS = \{\}\nfor n in \((.*?)\):gmatch", bridge, re.S)
names = set(re.findall(r"[a-z_0-9]+", " ".join(re.findall(r'"([^"]*)"', kinds.group(1))))) if kinds else set()
for k in ("townburst", "townburst_done", "latebuild", "latebuild_at"):
    check("'" + k + "' loads the module (G.AUTOTEST_KINDS)", k in names)

print("townburst")
for s in ("MPFEVER_TOWNBURST_N", "MPFEVER_TOWNBURST_PAUSED", "MPFEVER_TOWNBURST_SOAK", "MPFEVER_TOWNBURST_RADIUS", "MPFEVER_TOWNBURST_KINDS"):
    check("switch " + s, s in TB)
check("asks for the pause and for speed 1 again as a player does (speed_req)", 'C.line("speed_req", { speed = s })' in TB and "speedReq(0)" in TB and "speedReq(1)" in TB)
check("the four kinds of builds", all(("makers." + k + " = function") in TB for k in "uhrs"))
check("builds sent as a tool's (deferredSend of G.wbp)", "deferredSend(G.wbp(P, ctx, false, true)" in TB)
check("the towns' lines before and after", 'dumpTowns("TOWNBURST0 town")' in TB and 'dumpTowns("TOWNBURST town")' in TB)
check("the towns script's state read as the checks read it", '"::/game_mechanics/towns/town.gs"' in TB and "townStates" in TB)
check("the other game's burst awaited before the session runs again", "G.townBurstOther" in TB and "G.townBurstOther" in TBD)
check("ends by autoFinish in every branch", TB.count("autoFinish()") >= 2)

print("latebuild")
for s in ("MPFEVER_LATEBUILD_N", "MPFEVER_LATEBUILD_K", "MPFEVER_LATEBUILD_SPEED"):
    check("switch " + s, s in LB)
check("each build held for its step (G.autoStampAt), given back at once", "G.autoStampAt = at" in LB and LB.count("G.autoStampAt = nil") >= 2)
check("the client's step is the host's plus k steps", "(q.k or 0) * STEP" in LB)
check("a step gone by is not built", "is gone by" in LB)
check("the host tells the client each try and the end", 'send("latebuild_at", { try = try, node = node, at = T, k = k })' in LB and 'send("latebuild_at", { done = true })' in LB)
check("the client's queue is filled by the message", "G.lateBuildQ" in LBA and "G.lateBuildRun" in LBA)
check("the junctions' lines", '"LATEBUILD junction "' in LB)

print("the towns' dump on a made-up state")
m = re.search(r"\tlocal function dumpTowns\(prefix\)\n.*?\n\tend\n", TB, re.S)
check("dumpTowns found", m is not None)
if m:
    lua.execute("""
LINES = {}
function log(s) LINES[#LINES + 1] = s end
function shortErr(e) return tostring(e) end
function gameTime() return 1234 end
STATE = nil
CT = { GAME_SCRIPT = 1 }
api = { engine = { system = { gameScriptSystem = { getEntityForGameScript = function(r) return 7 end } },
	getComponent = function(e, ct) return { state = STATE } end }, type = { ComponentType = CT } }
""")
    lua.execute(m.group(0).replace("\tlocal function dumpTowns(prefix)", "function dumpTowns(prefix)", 1))

    def run(state):
        lua.execute("LINES = {}; STATE = " + state + '; dumpTowns("TOWNBURST town")')
        return list(lua.globals().LINES.values())

    a = run("""{ townStates = { [7] = { eventFactors = { score = 0.9128942129, reasonToPenalty = { TerrainModification = 0.003519170215, Trees = 0.25 } },
        cachedRatings = { urban_care = { value = 0.9128942129 }, people_happiness = { value = 0.9989526654 } }, authorityScore = 3 },
        [18] = { eventFactors = { score = 0.2437696982, reasonToPenalty = {} }, cachedRatings = {} } } }""")
    b = run("""{ townStates = { [18] = { cachedRatings = {}, eventFactors = { reasonToPenalty = {}, score = 0.2437696982 } },
        [7] = { authorityScore = 3, cachedRatings = { people_happiness = { value = 0.9989526654 }, urban_care = { value = 0.9128942129 } },
        eventFactors = { reasonToPenalty = { Trees = 0.25, TerrainModification = 0.003519170215 }, score = 0.9128942129 } } } }""")
    check("3 lines for 2 towns", len(a) == 3)
    check("the same lines whatever the keys' order", a == b)
    check("town 7's line", len(a) > 1 and a[1] == "TOWNBURST town 7 score=0.9128942129 penalty.TerrainModification=0.003519170215 penalty.Trees=0.25 "
          "rating.people_happiness=0.9989526654 rating.urban_care=0.9128942129 authority=3")
    c = run("""{ townStates = { [7] = { eventFactors = { score = 0.8932425204, reasonToPenalty = { TerrainModification = 0.01808684937 } }, cachedRatings = {} } } }""")
    check("another penalty gives another line (#658: 0.0035 against 0.018)", len(c) > 0 and c[0] != a[1] and "0.01808684937" in c[0])
    d = run("{}")
    check("no townStates: said, no error", len(d) == 1 and "no townStates" in d[0])

print()
if failures:
    print("FAILED: " + str(len(failures)))
    sys.exit(1)
print("ALL PASS")
