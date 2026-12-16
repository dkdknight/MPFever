"""Offline test of #608 (0.9.10, G.restaleMark / G.restaleSkipWhy / G.restaleBody in mpfever_bridge.script.lua; switch
MPFEVER_RESTALESKIP).

#608 (Swen, mixer, separate companies, 0.9.9, 2026-12-13 20:43): in a pause, mixer's station was replayed (mixer#1:23), Swen
bulldozed it with its signalled tracks (native build 228, held, turn 37), then mixer's next edit of the station (mixer#1:24, its
modules) replaced the 672 segments the bulldozer's copy removed. A held build with a stop or a signal cannot be replayed from its
copy (r.v2skip), and no check was made: build 228 was applied as the tool computed it, naming segments that no longer stood,
GetComponentDataIndex assertion, Swen's game crashed.
  - repro (MPFEVER_RESTALESKIP=0): such a build is applied as computed, whatever changed;
  - fix: at the click, what it names is fingerprinted all the same (r.skipRefs / r.skipSig); at its release, when another
    player's build applied since the click AND that fingerprint changed, it is left out on every game (nat_cancel, the tool's
    command refused by the engine, the chat asks its player to make it again), in either company mode;
  - another player's build elsewhere (what it names unchanged): applied as computed, as before.
Needs lupa (pip install lupa). Run: python tests/test_restaleskip0910.py
"""
import os
import sys

try:
    import lupa.lua52 as lupa  # noqa: F401
except ImportError:
    print("lupa is not installed (pip install lupa): test skipped")
    sys.exit(0)

HERE = os.path.dirname(os.path.abspath(__file__))
BRIDGE = os.path.join(HERE, "..", "mod", "mpfever_1", "content", "mpfever_bridge.script.lua")
fails = []


def check(cond, name, got=""):
    print(("ok   " if cond else "FAIL ") + name + (f" ({got})" if got != "" and not cond else ""))
    if not cond:
        fails.append(name)


# the world and the bridge's pieces, as test_restale077.py sets them up
t077 = open(os.path.join(HERE, "test_restale077.py"), encoding="utf-8").read()
setup = t077[t077.index("    src = open(BRIDGE"):t077.index("    fresh()\n    check(L.eval(\"G.failidOn()\")")]
ns = {"BRIDGE": BRIDGE, "lupa": lupa}
exec("if True:\n" + setup, ns)
L, fresh, src = ns["L"], ns["fresh"], ns["src"]

# the bulldozer's copy: a segment with a signal and a construction taken away
BULL = """{ toRemove = { 500 }, cons = { con = 500 }, proposal = { removedSegments = { { entity = 100, comp = { node0 = 10, node1 = 11 } } },
  edgeObjectsToRemove = { 77 } } }"""


def held(copy):
    L.execute("G.lastCopyFrame = 996; RB = { id = 228, at = 500600, frame0 = 1000, t0 = 500000, paused = true, copy = %s }; G.restaleMark(RB)" % copy)


fresh(); held(BULL)
check(L.eval("RB.v2skip") == "a stop or a signal" and L.eval("RB.v2args") is None, "a copy with a signal: still not replayable (no act kept)")
check(L.eval("RB.skipRefs ~= nil and #RB.skipRefs") == 4 and L.eval("RB.skipSig") is not None, "  but what it names fingerprinted at the click",
      L.eval("RB.skipRefs and #RB.skipRefs"))

# the scenario of #608: another player's build since the click replaced what it names
L.execute("G.worldFrame = 1010; W.edges[100] = nil; OKB = G.restaleBody(RB, 500600)")
logs = [L.eval("LOGS[%d]" % k) for k in range(1, int(L.eval("#LOGS")) + 1)]
check(L.globals().OKB is True, "#608: another player's build replaced what it names: not applied as computed")
check(L.eval("SENT[1] and SENT[1].kind") == "nat_cancel" and L.eval("SENT[1].p.samespot") is True and L.eval("SENT[1].p.id") == 228,
      "  left out on every game (nat_cancel, the chat asks to make it again)")
check(L.eval("CTL[1]") == "failid 228", "  the tool's command refused by the engine (the tool gets its answer)", L.eval("CTL[1]"))
check(any("left out on every game (it cannot be replayed: a stop or a signal)" in x and "edge:100" in x for x in logs), "  one line in the log, with what changed", logs)
L.execute("W.edges[100] = { n0 = 10, n1 = 11, objs = 0 }")

# separate companies too
fresh(); L.execute("G.cmode = 'separate'"); held(BULL); L.execute("G.worldFrame = 1010; W.cons[500] = nil; OKB = G.restaleBody(RB, 500600)")
check(L.globals().OKB is True and L.eval("SENT[1].kind") == "nat_cancel", "one company per player: left out the same way")
L.execute("W.cons[500] = { file = 'station.con', fe = 3, fn = 2 }")

# another player's build elsewhere: applied as computed
fresh(); held(BULL); L.execute("G.worldFrame = 1010; OKB = G.restaleBody(RB, 500600)")
check(L.globals().OKB is False and L.eval("#SENT") == 0, "another player's build elsewhere (what it names unchanged): applied as computed, as before")

# nothing built since the click, even if a change is seen: applied as computed
fresh(); held(BULL); L.execute("W.edges[100] = nil; OKB = G.restaleBody(RB, 500600)")
check(L.globals().OKB is False, "no other player's build since the click: applied as computed")
L.execute("W.edges[100] = { n0 = 10, n1 = 11, objs = 0 }")

# repro: MPFEVER_RESTALESKIP=0
fresh(env={"MPFEVER_RESTALESKIP": "0"}); held(BULL); L.execute("G.worldFrame = 1010; W.edges[100] = nil; OKB = G.restaleBody(RB, 500600)")
check(L.globals().OKB is False and L.eval("RB.skipRefs") is None, "repro (MPFEVER_RESTALESKIP=0): applied as the tool computed it (the crash)")
L.execute("W.edges[100] = { n0 = 10, n1 = 11, objs = 0 }")

check(src.index("G.restaleSkipWhy = function(r, at)") < src.index("G.restaleBody = function(r, at)"), "the check is in the bridge")

print()
print("FAILED: %d" % len(fails) if fails else "all passed")
sys.exit(1 if fails else 0)
