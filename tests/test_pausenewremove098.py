"""Offline test of #542 (0.9.8, mod/mpfever_1/content/mpfever_bridge.script.lua G.pauseNewNote, G.pauseNewHit and the removal
branches of the native replay; switch MPFEVER_PAUSENEWREMOVE).

#542 (2026-12-01 21:25, Samu host, Holzi, 0.9.7): in a pause Holzi built a street (Holzi#1:155 at t=70370600: two new nodes, one
segment 124967) and took it away 19 s later, the game still paused (Holzi#1:156). Samu's game replayed the removal with the
engine's own segment removal (engineReplay + makeSegmentsRemoveProposal) and closed at once: the game's street workers asked for a
component of the two removed nodes ("Engine.h:323 GetComponentDataIndex", entities 75729 and 76642, the nodes of 155). #373
(steamuser#1:115 then :116 at t=53318800, node 42880 of segment 47594) the same, and #382 (Kai, paused removal). Thousands of paused
removals of older streets were replayed the engine's way without harm, and the builder's own game, which took the pieces away
with its tool's proposal, did not close. Such a removal is now replayed with the tool's own proposal (replayNativeStreet).

The engine is modelled as the reports show it: its own segment removal of nodes added in the same pause closes the game; the
tool's proposal does not. Repro with the switch off, fix with it on, from #542's two builds; then what stays as before.
Needs lupa (pip install lupa). Run: python tests/test_pausenewremove098.py
"""
import os
import re
import sys

try:
    import lupa.lua52 as lupa
except ImportError:
    print("lupa is not installed (pip install lupa): test skipped")
    sys.exit(0)

HERE = os.path.dirname(os.path.abspath(__file__))
CONTENT = os.path.join(HERE, "..", "mod", "mpfever_1", "content")
fails = []


def check(cond, name, got=""):
    print(("ok   " if cond else "FAIL ") + name + (f" ({got})" if got != "" and not cond else ""))
    if not cond:
        fails.append(name)


bridge = open(os.path.join(CONTENT, "mpfever_bridge.script.lua"), encoding="utf-8").read().replace("\r\n", "\n")
a = bridge.index("-- (0.9.8, #542, also #373 and #382's crash)")
b = bridge.index("-- (0.8.4, issue #221) A removal of tracks the tool joined again")
block = bridge[a:b]

L = lupa.LuaRuntime(unpack_returned_tuples=True)
L.execute(r'''
ENV = {}
os.getenv = function(k) return ENV[k] end
G = {}
''' + block + r'''
-- a native build as shipped (its proposal: the nodes it adds and removes, with their places)
function NODE(e, x, y, z) return { entity = e, comp = { position = { x = x, y = y, z = z } } } end
function BUILD155() return { uid = "Holzi#1:155", paused = true, at = 70370600, args = { { toAdd = {}, toRemove = {},
  proposal = { addedNodes = { NODE(-1, 100.25, 200.5, 15.71), NODE(-2, 160.0, 210.0, 16.49) }, removedNodes = {},
  addedSegments = { {} }, removedSegments = {} } } } } end
function REMOVAL156(at, x) return { uid = "Holzi#1:156", paused = true, at = at or 70370600, args = { { toAdd = {}, toRemove = {},
  proposal = { addedNodes = {}, removedNodes = { NODE(75729, x or 100.25, 200.5, 15.71), NODE(76642, x and (x + 60) or 160.0, 210.0, 16.49) },
  addedSegments = {}, removedSegments = { { entity = 124967 } } } } } } end
-- the replay's choice for a pure removal, as in the bridge's removal branches; the engine's removal of nodes a paused build of
-- this time added closes the game (#542), the tool's proposal does not
NEWNODES = {}
function APPLY(a)
  pcall(G.pauseNewNote, a)                       -- as the queue hands a paused build over (after nativeArrived)
  local m = a.args[1]
  if #m.proposal.removedNodes == 0 then
    for _, nd in ipairs(m.proposal.addedNodes) do NEWNODES[string.format("%.2f,%.2f", nd.comp.position.x, nd.comp.position.y)] = a.at end
    return "built"
  end
  if G.pauseNewHit(a, a.args) then return "native street proposal" end
  for _, nd in ipairs(m.proposal.removedNodes) do
    local k = string.format("%.2f,%.2f", nd.comp.position.x, nd.comp.position.y)
    if a.paused and NEWNODES[k] == a.at then error("Engine.h:323 GetComponentDataIndex: entity " .. nd.entity) end
  end
  return "engine removal"
end
''')

run = L.eval("function(off, at, x, paused) ENV.MPFEVER_PAUSENEWREMOVE = off and '0' or nil; G.pauseNew = nil; NEWNODES = {}"
             " local b = BUILD155(); APPLY(b); local r = REMOVAL156(at, x); if paused == false then r.paused = false end"
             " return pcall(APPLY, r) end")

ok, res = run(True, None, None, None)
check(not ok and "GetComponentDataIndex" in str(res), "repro (MPFEVER_PAUSENEWREMOVE=0): the engine's removal of 155's nodes closes the game", f"{ok} {res}")
ok, res = run(False, None, None, None)
check(ok and res == "native street proposal", "fix: the paused removal of the street built in this pause goes as the tool's proposal", f"{ok} {res}")
ok, res = run(False, 70370800, None, None)
check(ok and res == "engine removal", "a removal at another game time (the street of an earlier time): the engine's removal, as before", f"{ok} {res}")
ok, res = run(False, None, 500.0, None)
check(ok and res == "engine removal", "a paused removal of other (older) nodes: the engine's removal, as before", f"{ok} {res}")
ok, res = run(False, None, None, False)
check(ok and res == "engine removal", "a removal that is not paused: the engine's removal, as before", f"{ok} {res}")
# within 5 cm, as the place of a node read back on another game
ok, res = run(False, None, 100.27, None)
check(ok and res == "native street proposal", "a node 2 cm from the built one: recognised", f"{ok} {res}")

# the bridge: both removal branches ask G.pauseNewHit before the engine's removal; the queue notes paused builds
i1 = bridge.index('if removal0 and G.pauseNewHit(a, probe) then')
i2 = bridge.index('return engineReplay(a, "removal (stops included) of "')
check(i1 < i2, "the removal with stops asks G.pauseNewHit before the engine's removal")
i3 = bridge.index('if removal and G.pauseNewHit(a, probe) then')
i4 = bridge.index('return engineReplay(a, "removal of "')
check(i3 < i4, "the plain removal asks G.pauseNewHit before the engine's removal")
check(re.search(r"nativeArrived\(a\)\n\t+-- \(0\.9\.8, #542[^\n]*\n\t+if a\.paused then pcall\(G\.pauseNewNote, a\) end", bridge) is not None,
      "the queue notes each paused build as it hands it over")

print("\n" + ("ALL PASSED" if not fails else f"{len(fails)} FAILED: {fails}"))
sys.exit(1 if fails else 0)
