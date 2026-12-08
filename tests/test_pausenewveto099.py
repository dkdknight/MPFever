"""Offline test of #583 (0.9.9, mod/mpfever_1/content/mpfever_bridge.script.lua G.pauseNewVeto and G.pauseNewOwn; switch
MPFEVER_PAUSENEWVETO).

#583 (2026-12-07 20:56, arian host, Lukas, 0.9.8): in a pause arian built 8 pieces of track (arian:29, nodes 96197, 96198, 101520,
101997, 101999 ...) and upgraded them (arian:31); Lukas then took away 13 pieces with the bulldozer, those among them, the game
still paused (Lukas#6:167, a pure removal: -13 nodes, -13 segments). arian's game replayed it with the tool's own proposal (the
0.9.8 fix of #542, "native street proposal (#542)" in mod.log) and closed all the same: the street workers asked for nodes 96197
and 101999 ("Engine.h:323 GetComponentDataIndex"). The game that replays such a removal closes, whatever the way; the game whose
tool made it does not. The tool now turns such a removal down before the click (the reason in red, as the game's permits do).

Repro with the switch off (no answer, the removal goes out), fix with it on, from #583's places; then what stays as before.
Needs lupa (pip install lupa). Run: python tests/test_pausenewveto099.py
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
C = { Tf = function(fr, en) return en end }
LOGS = {}
log = function(t) LOGS[#LOGS + 1] = t end
''' + block + r'''
function NODE(e, x, y, z) return { entity = e, comp = { position = { x = x, y = y, z = z } } } end
T = 2999200
-- arian:29 as it reached Lukas's game (a paused native build, replayed there): the nodes of #583's crash among its new ones
function ARIAN29() return { uid = "arian:29", paused = true, at = T, args = { { toAdd = {}, toRemove = {},
  proposal = { addedNodes = { NODE(-1, 4146.28, 1231.97, 137.1), NODE(-2, 4062.08, 1593.44, 135.2) }, removedNodes = {},
  addedSegments = { {} }, removedSegments = {} } } } } end
-- Lukas's bulldozer in the pause (builder.proposalCreate): a pure removal of 96197 and 101999 (and an older node)
function REMOVAL167(x, added) return { { proposal = { addedSegments = added or {}, addedNodes = {},
  removedNodes = { NODE(19850, 4002.38, 1878.45, 133.5), NODE(96197, x or 4146.28, 1231.97, 137.1), NODE(101999, 4062.08, 1593.44, 135.2) },
  removedSegments = { { entity = 114330 } } } } } end
''')

run = L.eval("function(env, now, pauseAt, x, added, own) ENV = env or {}; G.pauseNew = nil; LOGS = {}"
             " if own then G.pauseNewOwn({ { proposal = ARIAN29().args[1].proposal } }, T, T) else G.pauseNewNote(ARIAN29()) end"
             " local r = G.pauseNewVeto('bulldozer', 'builder.proposalCreate', REMOVAL167(x, added), now, pauseAt)"
             " if r == nil then return 'no answer' end"
             " local why = '' for k in pairs(r.errorMessages) do why = k end return why end")

R = lambda **k: run(L.table_from(k.get("env", {})), k.get("now", 2999200), k.get("pauseAt", 2999200), k.get("x"),
                    L.table_from([{}]) if k.get("added") else None, k.get("own", False))

res = R(env={"MPFEVER_PAUSENEWVETO": "0"})
check(res == "no answer", "repro (MPFEVER_PAUSENEWVETO=0): the removal of arian's paused nodes goes out (and closed arian's game)", res)
res = R()
check(res.startswith("Unpause the game"), "fix: the tool turns the paused removal of pieces built in this pause down", res)
check(any("#583" in str(t) for t in L.globals().LOGS.values()), "the veto is logged")
res = R(own=True)
check(res.startswith("Unpause the game"), "the player's own paused build (noted at its tool's apply) is recognised too (#542: Holzi's own street)", res)
res = R(env={"MPFEVER_PAUSENEWREMOVE": "0"})
check(res == "no answer", "MPFEVER_PAUSENEWREMOVE=0 (the 0.9.8 switch) turns it off too", res)
res = R(pauseAt=None)
check(res == "no answer", "the game running: no answer, as before", res)
res = R(now=2999800, pauseAt=2999800)
check(res == "no answer", "a later pause (the nodes of an earlier one): no answer, as before", res)
res = R(x=4300.0)
check(res.startswith("Unpause the game"), "another removed node of this pause still recognised (101999)", res)
res = R(added=True)
check(res == "no answer", "a build that adds segments (not a pure removal): no answer, as before", res)

# a pure removal of older nodes only
L.execute("function OLD() return { { proposal = { addedSegments = {}, removedNodes = { NODE(19850, 4002.38, 1878.45, 133.5) } } } } end")
res = L.eval("function() G.pauseNew = nil; G.pauseNewNote(ARIAN29()); local r = G.pauseNewVeto('bulldozer', 'builder.proposalCreate', OLD(), T, T); return r == nil end")()
check(res, "a paused removal of older pieces only: no answer, as before")
res = L.eval("function() G.pauseNew = nil; G.pauseNewNote(ARIAN29()); return G.pauseNewVeto('bulldozer', 'builder.proposalPrepareForApply', REMOVAL167(), T, T) == nil end")()
check(res, "only the tool's proposal (builder.proposalCreate) is answered")

# the bridge: guiHandleEvent asks it before the street veto; the tool's apply notes this player's own paused build
i1 = bridge.index("local okP, rp = pcall(G.pauseNewVeto, id, name, param, gameTime(), G.session.pauseAt)")
i2 = bridge.index("local okS, rs = pcall(G.streetVeto, id, name, param)")
check(i1 < i2, "guiHandleEvent answers with G.pauseNewVeto")
check(re.search(r"pcall\(G\.toolPrepared, param, id\)\n(\t+--[^\n]*\n)?\t+if G\.session and G\.session\.pauseAt ~= nil then pcall\(G\.pauseNewOwn, param, gameTime\(\), G\.session\.pauseAt\) end", bridge) is not None,
      "the tool's prepareForApply notes this player's own paused build")

print("\n" + ("ALL PASSED" if not fails else f"{len(fails)} FAILED: {fails}"))
sys.exit(1 if fails else 0)
