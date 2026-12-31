"""Offline test of the speed orders of a signalling mod shipped together (0.9.17, #710, G.modSpeedFlush, executeBatch).

CF's savegame, 2026-12-31: the French signals mod gives about five top speeds a step. Each was an action of its own, put in the
simulation's queue and applied by reading and writing the script's whole state (1.8 ms each time), and remembered for 600 steps:
18 ms of every step. The orders of one frame now go as one "mpfBatch" action: the same orders, in the same order, at one step.
The real code of the bridge runs through lupa. Run: python tests/test_modspeedbatch0917.py
"""
import os
import sys

try:
    import lupa.lua52 as lupa
except ImportError:
    print("lupa is not installed (pip install lupa): test skipped")
    sys.exit(0)

HERE = os.path.dirname(os.path.abspath(__file__))
src = open(os.path.join(HERE, "..", "mod", "mpfever_1", "content", "mpfever_bridge.script.lua"), encoding="utf-8").read().replace("\r\n", "\n")
fails = []


def check(cond, name, got=""):
    print(("ok   " if cond else "FAIL ") + name + (f" ({got})" if got != "" and not cond else ""))
    if not cond:
        fails.append(name)


j = src.index("G.modSpeedRef = function(p)")
ship = src[j:src.index("\nend\n", src.index("G.modSpeedShip = function(p, now)", j)) + 5]
x = src.index("local function executeBatch(a, sendCommand, bind)")
batch = src[x:src.index("\nend\n", x) + 5]


def game():
    L = lupa.LuaRuntime(unpack_returned_tuples=True)
    L.execute(r'''
ENV = {}
os.getenv = function(k) return ENV[k] end
SENT, QUEUED, LOGGED, DONE = {}, {}, {}, {}
function log(s) LOGGED[#LOGGED + 1] = s end
function gameTime() return 1000 end
G = { rev = {}, me = "CF", oseq = 0, epoch = 3, session = {}, GSBATCH_MAX = 4 }
R = { translateOut = function(fn, m, rev) m[1] = { __ref = true, k = "veh", id = m[1] } end }
SIM = {}
function gameSpeed() return 1 end
function stampFor(t) return t + 400 end
function pausedStamp(t) return t end
function send(k, a) SENT[#SENT + 1] = a end
function queueLocal(a) QUEUED[#QUEUED + 1] = a end
function executeActionOnce(a) DONE[#DONE + 1] = a; return { success = a.args[1].id ~= 99 } end
function cap(e, v) return { speed = true, mod = "sig", fn = "makeVehicleSetModifiersCmd", args = { n = 2, e, { topSpeedScale = v } } } end
function ev(e) return { speed = true, mod = "sig", fn = "makeScriptingSendEventCmd", args = { n = 4, "", "VehicleModifier", "ChangeModifier", { entity = e } } } end
''' + ship + batch + "RUN = function(a) return executeBatch(a, nil, {}) end")
    return L


L = game()
L.execute("G.modSpeedFlush({ cap(1, 0.9), cap(2, 0.5), ev(3) }, 5000)")
check(L.eval("#SENT") == 1 and L.eval("#QUEUED") == 1 and L.eval("QUEUED[1] == SENT[1]"), "three orders of one frame: one action, the host's too")
check(L.eval("SENT[1].fn") == "mpfBatch" and L.eval("SENT[1].tok") == "mod" and L.eval("SENT[1].at") == 5400 and L.eval("SENT[1].co") is None,
      "  a mod's batch, for one step, no company named")
check(L.eval("#SENT[1].args[1]") == 3 and L.eval("SENT[1].args[1][1].args[1].opt") is True and L.eval("SENT[1].args[1][3].args[4].entity.opt") is True,
      "  each train as a reference that may be gone, in the event too")
L.execute("RES = RUN(SENT[1])")
check(L.eval("#DONE") == 3 and [L.eval(f"DONE[{i}].fn") for i in (1, 2, 3)] == ["makeVehicleSetModifiersCmd"] * 2 + ["makeScriptingSendEventCmd"]
      and L.eval("DONE[1].args[2].topSpeedScale") == 0.9 and L.eval("DONE[2].args[2].topSpeedScale") == 0.5, "applied in their order")
check(L.eval("DONE[1].tok") == "mod" and L.eval("DONE[1].speed") is True and L.eval("DONE[1].mod") == "sig" and L.eval("DONE[1].at") == 5400,
      "  each with the checks of a speed order (a vehicle only, its skips counted for its mod)")
check(L.eval("RES.success") is True and L.eval("RES.itemIds") is None and L.eval("RES.itemOk") is None, "  no list of answers kept in the script's state")
L.execute("for i = 1, 60 do RUN(SENT[1]) end")
check(L.eval("#LOGGED") < 15, "  a line for the first ones only", L.eval("#LOGGED"))

L = game()
L.execute("G.modSpeedFlush({ cap(1, 0.9) }, 5000)")
check(L.eval("#SENT") == 1 and L.eval("SENT[1].fn") == "makeVehicleSetModifiersCmd", "one order alone: as before")
L = game()
L.execute("G.modSpeedFlush({}, 5000)")
check(L.eval("#SENT") == 0, "none: nothing sent")
L = game()
L.execute("local l = {}; for i = 1, 10 do l[i] = cap(i, 0.5) end; G.modSpeedFlush(l, 5000)")
check([L.eval(f"#SENT[{i}].args[1]") for i in (1, 2, 3)] == [4, 4, 2] and L.eval("SENT[3].args[1][2].args[1].id") == 10, "more than a batch holds: several, in order")
L = game()
L.execute('ENV.MPFEVER_MODSPEEDBATCH = "0"; G.modSpeedFlush({ cap(1, 0.9), cap(2, 0.5) }, 5000)')
check(L.eval("#SENT") == 2 and L.eval("SENT[2].fn") == "makeVehicleSetModifiersCmd", "MPFEVER_MODSPEEDBATCH=0: one action each")
L = game()
L.execute("G.session.resync = true; G.modSpeedFlush({ cap(1, 0.9), cap(2, 0.5) }, 5000)")
check(L.eval("#SENT") == 0, "nothing during a resynchronisation")

# a game script's own batch keeps its answers (#369)
L = game()
L.execute('RES = RUN({ tok = "gsmod-1", id = 1, uid = "u", fn = "mpfBatch", at = 1, args = { { { fn = "a", args = { { id = 1 } }, id = 7 }, { fn = "a", args = { { id = 99 } }, id = 8 } } } })')
check(L.eval("RES.itemIds[2]") == 8 and L.eval("RES.itemOk[1]") is True and L.eval("RES.itemOk[2]") is False, "a game script's batch keeps each command's answer")
w = src[src.index("for _, p in ipairs(waiting) do"):][:6000]
check("speeds[#speeds + 1] = p" in w and "G.modSpeedFlush(speeds, gameTime())" in w, "stampHeld ships a frame's orders together")
print("OK" if not fails else f"{len(fails)} FAILED")
sys.exit(1 if fails else 0)
