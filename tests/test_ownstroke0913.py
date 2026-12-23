"""Offline test: this game's own terrain stroke is not taken for the replay of another player's build (0.9.13, #638,
SIM.ownStroke).

#638 (nikla's host and BigManni, 0.9.11, 2026-12-19 18:09:35, a pause at t=10400): BigManni edited a station with the module
editor, each edit replayed on the host by the engine's conversion (a dry run, then the build, both announced to the simulation
with "replaying"). nikla was using a terrain tool in the same pause; a stroke cannot be held, it is made at once. One stroke
("build stats t=10400: costs 265712, terrain alignment 78.774/46678.887/79") arrived while the dry run of BigManni#1:46 was
still counted: "build at t=10400 taken as a replay". It was never shipped to the other game, and its numbers went into the
edit's town statistics: "TOWN STATS DIFFER for build BigManni#1:46 (2 proposal(s) here)", 47111.524 = 46678.887 + 432.637,
and every game was reloaded.
  - SIM.terrainOnly(proposal): a height grid and nothing else (the test the terrain capture already made, now shared);
  - SIM.ownStroke(replay, proposal, playerInitiated): true for a player's terrain-only proposal while every replay expected at
    this time carries town statistics (tok, nt == 0); never while a terrain edit's replay (announced with nots) is expected, never for a build
    with a segment, a node, a construction or a removal, never for a proposal no player made;
  - the capture then leaves the replay's count alone, adds nothing to the town record and ships the stroke as this game's;
  - MPFEVER_OWNSTROKE=0: as before.
Needs lupa (pip install lupa). Run: python tests/test_ownstroke0913.py
"""
import os, re, sys

try:
    import lupa.lua52 as lupa
except ImportError:
    print("lupa is not installed (pip install lupa): test skipped")
    sys.exit(0)

HERE = os.path.dirname(os.path.abspath(__file__))
bridge = open(os.path.join(HERE, "..", "mod", "mpfever_1", "content", "mpfever_bridge.script.lua"), encoding="utf-8").read().replace("\r\n", "\n")
fails = []


def check(cond, name):
    print(("ok   " if cond else "FAIL ") + name)
    if not cond:
        fails.append(name)


m1 = re.search(r"^SIM\.terrainOnly = function\(.*?^end\n", bridge, re.S | re.M)
m2 = re.search(r"^SIM\.ownStrokeOn = .*?\n", bridge, re.M)
m3 = re.search(r"^SIM\.ownStroke = function\(.*?^end\n", bridge, re.S | re.M)
check(bool(m1 and m2 and m3), "SIM.terrainOnly, SIM.ownStrokeOn and SIM.ownStroke found")
if not (m1 and m2 and m3):
    sys.exit(1)

# the capture's own lines: the decision before the replay branch, the branch guarded by it, the shared terrain test after it
cap = bridge[bridge.index("local function captureNativeBuild(state, param)"):]
cap = cap[:cap.index("\nend\n")]
i_own = cap.find("pcall(SIM.ownStroke, st.replay, param[1], param[4])")
i_take = cap.find("if not ownStroke and st.replay and st.replay.at == now and st.replay.n > 0 then")
i_dec = cap.find("st.replay.n = st.replay.n - 1")
i_add = cap.find("pcall(SIM.townAdd, st, now, tstats, st.replay.tok)")
i_ter = cap.find("pcall(SIM.terrainOnly, proposal)")
check(0 < i_own < i_take < i_dec < i_add < i_ter, "the capture decides before the replay branch, which alone counts down and adds to the town record")
check(cap.count("st.replay.n = st.replay.n - 1") == 1, "the replay's count goes down at one place only")
check("not taken as the replay, shipped as this game's" in cap, "the capture logs the stroke it leaves to this game")


def runtime(env=None):
    L = lupa.LuaRuntime(unpack_returned_tuples=True)
    L.execute('SIM = {}; LOG = {}; ENV = {}; os.getenv = function(k) return ENV[k] end; function log(s) LOG[#LOG + 1] = s end')
    for k, v in (env or {}).items():
        L.execute('ENV["%s"] = "%s"' % (k, v))
    L.execute(m1.group(0) + m2.group(0) + m3.group(0))
    L.execute('''
    function prop(o)
      o = o or {}
      return { terrain = o.noGrid and {} or { baseHeightMod = { width = o.w or 51, height = o.h or 74 } },
               toAdd = o.toAdd or {}, toRemove = o.toRemove or {},
               proposal = { nodesToAdd = o.nodes or {}, nodesToRemove = {}, edgesToAdd = o.edges or {}, edgesToRemove = o.edgesRem or {},
                            edgeObjectsToAdd = o.objs or {}, edgeObjectsToRemove = {} } }
    end
    -- the capture's part under test, as captureNativeBuild does it: returns what became of the proposal
    function capture(st, now, p, playerInitiated, tstats)
      local ownStroke = false
      if st.replay and st.replay.at == now and st.replay.n > 0 then
        local okO, o = pcall(SIM.ownStroke, st.replay, p, playerInitiated)
        ownStroke = okO and o == true
      end
      if not ownStroke and st.replay and st.replay.at == now and st.replay.n > 0 then
        st.replay.n = st.replay.n - 1
        st.rec = st.rec or { n = 0, ar = 0 }
        st.rec.n = st.rec.n + 1; st.rec.ar = st.rec.ar + tstats
        return "replay"
      end
      if p == nil or playerInitiated == false then return "nothing" end
      local okt, t = pcall(SIM.terrainOnly, p)
      if okt and t then return "terrainEdit" end
      return "build"
    end
    ''')
    return L


L = runtime()
g = L.globals()
check(g.SIM.terrainOnly(g.prop()) is True, "a height grid alone is a terrain stroke")
check(g.SIM.terrainOnly(g.prop(L.eval("{ noGrid = true }"))) is False, "no grid: not one")
check(g.SIM.terrainOnly(g.prop(L.eval("{ w = 0 }"))) is False, "an empty grid: not one")
for name, o in (("a construction added", "{ toAdd = { 1 } }"), ("a construction removed", "{ toRemove = { 1 } }"), ("a segment added", "{ edges = { 1 } }"),
                ("a segment removed", "{ edgesRem = { 1 } }"), ("a node added", "{ nodes = { 1 } }"), ("a signal added", "{ objs = { 1 } }")):
    check(g.SIM.terrainOnly(g.prop(L.eval(o))) is False, name + ": not a terrain stroke")

# the sequence of #638: the dry run of BigManni#1:46 announced (count 1, with its town token), nikla's stroke, the refusal of
# the dry run, the build announced, the build's proposal
r = L.eval('''(function()
  local st = { replay = { at = 10400, n = 1, tok = "BigManni#1:46" } }
  local a = capture(st, 10400, prop(), true, 46678.887)              -- nikla's stroke
  local n1 = st.replay.n
  st.replay.n = st.replay.n - 1                                       -- "replay refused here" (the dry run)
  st.replay = { at = 10400, n = st.replay.n + 1, tok = "BigManni#1:46" } -- the build announced
  local b = capture(st, 10400, prop({ toAdd = { 1 }, toRemove = { 1 } }), true, 432.637)
  return a .. "|" .. n1 .. "|" .. b .. "|" .. st.replay.n .. "|" .. st.rec.n .. "|" .. string.format("%.3f", st.rec.ar)
end)()''')
check(r == "terrainEdit|1|replay|0|1|432.637", "#638: the stroke is shipped as this game's, the edit's record holds its one proposal (432.637): " + str(r))

# the same with MPFEVER_OWNSTROKE=0: the stroke is eaten and counted into the edit (the defect, kept behind the switch)
L0 = runtime({"MPFEVER_OWNSTROKE": "0"})
r0 = L0.eval('''(function()
  local st = { replay = { at = 10400, n = 1, tok = "BigManni#1:46" } }
  local a = capture(st, 10400, prop(), true, 46678.887)
  st.replay = { at = 10400, n = st.replay.n + 1, tok = "BigManni#1:46" }
  local b = capture(st, 10400, prop({ toAdd = { 1 }, toRemove = { 1 } }), true, 432.637)
  return a .. "|" .. b .. "|" .. st.rec.n .. "|" .. string.format("%.3f", st.rec.ar)
end)()''')
check(r0 == "replay|replay|2|47111.524", "MPFEVER_OWNSTROKE=0: as before (2 proposals, 47111.524): " + str(r0))

# what must stay as it was
check(L.eval('capture({ replay = { at = 10400, n = 1 } }, 10400, prop(), true, 1)') == "replay", "a terrain edit's replay (announced without a token) is still taken as the replay")
check(L.eval('capture({ replay = { at = 10400, n = 1, tok = "x" } }, 10400, prop(), false, 1)') == "replay", "a proposal no player made is still taken as the replay")
check(L.eval('capture({ replay = { at = 10400, n = 1, tok = "x" } }, 10400, prop({ edges = { 1 } }), true, 1)') == "replay", "a street's replay is still taken as the replay")
check(L.eval('capture({ replay = { at = 10400, n = 1, tok = "x" } }, 10400, prop({ toRemove = { 1 } }), true, 1)') == "replay", "a demolition's replay is still taken as the replay")
check(L.eval('capture({ replay = { at = 10400, n = 0, tok = "x" } }, 10400, prop(), true, 1)') == "terrainEdit", "no replay expected: a stroke is a stroke")
check(L.eval('capture({ replay = { at = 10200, n = 1, tok = "x" } }, 10400, prop(), true, 1)') == "terrainEdit", "a replay of another game time: a stroke is a stroke")
check(L.eval('capture({ replay = { at = 10400, n = 2, tok = "x", nt = 1 } }, 10400, prop(), true, 1)') == "replay", "a terrain edit's replay expected beside a build's (nt 1): the ground-only proposal is still taken as the replay")
hs = bridge[bridge.index('elseif name == "replaying" then'):]
hs = hs[:hs.index('elseif name == "replay_sig"')]
check("nt = (same and st.replay.nt or 0) + (tok == nil and 1 or 0)" in hs, "the announcement counts the replays without statistics (nt)")
check("if (st.replay.nt or 0) > st.replay.n then st.replay.nt = st.replay.n end" in bridge[bridge.index('elseif name == "replay_unused" then'):bridge.index('elseif name == "replaying" then')], "a refusal keeps nt within the count")
check(cap.find("st.replay.nt = st.replay.nt - 1") > i_dec, "a ground-only proposal taken as the replay takes one off nt")
check(L.eval('SIM.ownStroke(nil, prop(), true)') is False and L.eval('SIM.ownStroke({ tok = "x" }, nil, true)') is False, "nothing to judge: false")

if fails:
    print("\n%d check(s) failed" % len(fails))
    sys.exit(1)
print("\nall checks passed")
