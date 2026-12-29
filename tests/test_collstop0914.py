"""Offline test: a replayed street refused for streets of this game that are no part of the build ends at that first refusal
(0.9.14, #694; G.collForeign and G.collStop in mpfever_bridge.script.lua, switch MPFEVER_COLLSTOP).

#694 (Anwender's game, 2026-12-28 22:34:56): Lang's new street, 3 new nodes and 2 segments, no existing node joined (Lang:3), was
refused with "Kollision": two nodes and two segments of a town street were in its place, which Lang's game did not have (a town
made with the sandbox's town tool, never relayed). The seven script forms were tried all the same: six refused alike, the
renumbered one made the game's factory assert ("form minimal/terrain: factory Unknown exception": street_util::CreateShapes), then
"every form refused". The games differed already: no form could build it.

G.collForeign, G.collStop and replayFailed are taken from the real bridge file, the references from the real mpfever_refs.lua and
C.copy from the real mpfever_common.lua, run through lupa (Lua 5.2) with a small street network as the game's.
  - #694: the four entities named once each, the replay ends there, replay_failed is sent, a player's game holds the next builds;
  - told by what the entities are, not by the message (any language, or none);
  - left as before: town buildings in the way, no colliding entity at all, entities that are not here;
  - part of the build, never counted: the nodes it joins, the segments and nodes it removes, the nodes whose configuration it
    changes, their neighbours (the segments at such a node and their other ends); a street further on is counted;
  - the build is read as it was shipped (its references found again here); one that cannot be found: left as before;
  - a build that adds or removes a construction: left as before, but for the town buildings the engine moves itself;
  - a game script's form is read the same way;
  - a copy shipped at the click: no other form, and its builder's verdict is waited for, as before;
  - MPFEVER_COLLSTOP=0: as before.
Needs lupa (pip install lupa). Run: python tests/test_collstop0914.py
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
bridge = open(os.path.join(CONTENT, "mpfever_bridge.script.lua"), encoding="utf-8").read().replace("\r\n", "\n")
common = open(os.path.join(CONTENT, "mpfever_common.lua"), encoding="utf-8").read().replace("\r\n", "\n")
refs = open(os.path.join(CONTENT, "mpfever_refs.lua"), encoding="utf-8").read().replace("\r\n", "\n")
fails = []


def check(cond, name, got=""):
    print(("ok   " if cond else "FAIL ") + name + (f" ({got})" if got != "" and not cond else ""))
    if not cond:
        fails.append(name)


# ---- the source
m1 = re.search(r"^local function replayFailed\(a, why\)\n.*?^end\n", bridge, re.S | re.M)
m2 = re.search(r"^G\.collForeign = function\(res, m, townAuto\)\n.*?^end\n.*?^G\.collStop = function\(a, res, where\)\n.*?^end\n", bridge, re.S | re.M)
check(m1 is not None and m2 is not None, "replayFailed, G.collForeign and G.collStop found in the bridge")
if not (m1 and m2):
    sys.exit(1)
check(bridge.find("G.replayFailedFn = replayFailed") < m2.start(), "  after replayFailed, which ends the replay")
ns = bridge[bridge.find("local function replayNativeStreet(a)"):]
ns = ns[:ns.find("\n-- ================================================================== edge objects in the tool's own proposal")]
i = ns.find('if G.collStop(a, res, "native street") then return end')
check(0 < ns.find("logRefusal(a, res)") < i < ns.find('if eoUsed then return G.eoAsBefore(a, "native street with its edge objects refused "') < ns.find('failed("native street refused " .. why)'),
      "the tool's street refused: asked before the way of before and before the script forms")
rn = bridge[bridge.find("local function replayNative(a, formIndex)"):]
rn = rn[:rn.find("\n-- (0.7.3) « Several players building without stopping »")]
j = rn.find('if G.collStop(a, res, "form " .. label) then return end')
check(0 < rn.find('" form " .. label .. ": refused " .. why)') < j < rn.find("fn = function() replayNative(a, formIndex + 1) end"),
      "a script form refused: asked before the next form is tried")
check('replayFailed(a, "every form refused")' in rn, "  every form refused: as before")

MOCK = r'''
ENV = {}
os.getenv = function(k) return ENV[k] end
CLOCK = 100
os.clock = function() return CLOCK end
LOGS, SENT = {}, {}
NODES, EDGES, OTHER, MAPREADS = {}, {}, {}, 0
api = {
  type = { ComponentType = setmetatable({}, { __index = function(_, k) return k end }) },
  engine = {
    entityExists = function(e) return NODES[e] ~= nil or EDGES[e] ~= nil or OTHER[e] ~= nil end,
    getComponent = function(e, ct)
      if ct == "BASE_NODE" and NODES[e] then return { position = NODES[e] } end
      if ct == "BASE_EDGE" and EDGES[e] then return EDGES[e] end
      if OTHER[e] == ct then return {} end
      return nil
    end,
    system = { streetSystem = {
      getNode2SegmentMap = function()
        MAPREADS = MAPREADS + 1
        local m = {}
        for n in pairs(NODES) do m[n] = {} end
        for s, c in pairs(EDGES) do table.insert(m[c.node0], s); table.insert(m[c.node1], s) end
        return m
      end,
      getEdgeForEdgeObject = function() return nil end,
    } },
    util = { getPlayer = function() return 1 end },
  },
}
-- this game's streets: the town street in Lang's way (130145 - 130147 - 130150) and, joined to it, 130160 further on; a town
-- building (200001) and a vehicle (200002)
NODES = { [130145] = { x = 3510, y = -2373, z = 104 }, [130147] = { x = 3474, y = -2419, z = 106 }, [130150] = { x = 3440, y = -2460, z = 108 },
  [130160] = { x = 3400, y = -2500, z = 108 } }
EDGES = { [130156] = { node0 = 130145, node1 = 130147, roadTemplate = "town_new_small.street_template" },
  [130157] = { node0 = 130147, node1 = 130150, roadTemplate = "town_new_small.street_template" },
  [130158] = { node0 = 130150, node1 = 130160, roadTemplate = "town_new_small.street_template" } }
OTHER = { [200001] = "TOWN_BUILDING", [200002] = "TRANSPORT_VEHICLE" }
function refusal(list, msg)
  local ce = {}
  for i, e in ipairs(list) do ce[i] = { entity = e } end
  return { resultProposalData = { errorState = { messages = { msg }, critical = false }, collisionInfo = { collisionEntities = ce, buildingEntities = {} } } }
end
'''


def runtime(role="client", env=None):
    L = lupa.LuaRuntime(unpack_returned_tuples=True)
    L.execute(MOCK)
    L.execute("COMMON = (function() " + common + " end)()")
    L.globals().REFS = L.execute(refs)
    for k, v in (env or {}).items():
        L.execute('ENV["%s"] = "%s"' % (k, v))
    # the bridge's own code: C, R, G, log and send are locals of its file, and of this chunk
    L.execute('local C, R, G = COMMON, REFS, { bind = {} }\nC.ROLE = "%s"\n' % role
              + "local function log(s) LOGS[#LOGS + 1] = s end\nlocal function send(kind, p) SENT[#SENT + 1] = { kind = kind, p = p } end\n"
              + m1.group(0) + "G.replayFailedFn = replayFailed\n" + m2.group(0) + '''
GG = G
-- a build as its builder's game ships it: this game's ids as references
function ship(args) REFS.translateOut("makeWorldBuildProposalCmd", args, {}) return args end
function stop(a, res, where) return G.collStop(a, res, where or "native street") end
function foreign(res, args, townAuto)
  local l = G.collForeign(res, args[1], townAuto)
  return l and table.concat(l, " | ") or nil
end
''')
    return L


def new_node(ent, x, y):
    return "{ entity = %d, comp = { position = { __vec = true, x = %s, y = %s, z = 105 } } }" % (ent, x, y)


def new_seg(ent, n0, n1):
    return "{ entity = %d, comp = { node0 = %d, node1 = %d, type = 0, typeIndex = -1, roadTemplate = 'country_new_small.street_template', objects = {} } }" % (ent, n0, n1)


def native(nodes, segs, rm_segs="{}", rm_nodes="{}", extra=""):
    return ("{ n = 4, [1] = { toAdd = {}, toRemove = {}, proposal = { addedNodes = { " + ", ".join(nodes) + " }, addedSegments = { " + ", ".join(segs)
            + " }, removedSegments = " + rm_segs + ", removedNodes = " + rm_nodes + ", edgeObjectsToAdd = {}, edgeObjectsToRemove = {}, nodeConfigsToAdd = {}, "
            "nodeConfigsToRemove = {}" + extra + " } }, [3] = false, [4] = true }")


# Lang:3: 3 new nodes, 2 segments, nothing of the map joined
LANG3 = native([new_node(-1, 3530, -2350), new_node(-2, 3490, -2400), new_node(-3, 3450, -2450)], [new_seg(-1, -1, -2), new_seg(-2, -2, -3)])
# what the engine named (#694's log: 130145 three times, 130147 twice)
HIT = "{ 130145, 130147, 130145, 130156, 130157, 130145, 130147 }"

print("#694: Lang's street on Anwender's game")
L = runtime("client")
L.execute('A = { uid = "Lang:3", at = 12257600, args = ship(%s), plainStreet = true }' % LANG3)
L.execute('RES = refusal(%s, "Kollision")' % HIT)
got = L.eval("foreign(RES, A.args)")
check(got == "node 130145 | node 130147 | segment 130156 | segment 130157", "the two nodes and two segments in its place, once each", got)
check(L.eval("MAPREADS") == 0, "  a build that touches nothing here: the street system's map is not read")
check(L.eval("stop(A, RES)") is True, "G.collStop: the replay ends at this refusal (no script form, no 'minimal/terrain')")
check(L.eval("#SENT") == 1 and L.eval("SENT[1].kind") == "replay_failed" and L.eval("SENT[1].p.uid") == "Lang:3" and L.eval("SENT[1].p.at") == 12257600,
      "  replay_failed sent with the build's uid and time: the resynchronisation, as 'every form refused'")
check("no part of the build" in (L.eval("SENT[1].p.why") or ""), "  with its reason", L.eval("SENT[1].p.why"))
log = L.eval("LOGS[#LOGS]") or ""
check("NATIVE REPLAY Lang:3 native street: the collision names 4 node(s) or segment(s)" in log and "node 130145, node 130147, segment 130156, segment 130157" in log
      and "no other form is tried (desync)" in log, "  said in mod.log", log)
check(L.eval("GG.replayBroken ~= nil and GG.replayBroken.uid") == "Lang:3", "  a player's game leaves the next builds out until the reload, as for any build not reproduced")
for msg in ("Collision", "Kolize", ""):
    L.execute('SENT = {}; RES2 = refusal(%s, "%s")' % (HIT, msg))
    check(L.eval("stop(A, RES2)") is True, "the same with the message %r: told by the entities, not by the text" % msg)
L.execute('SENT = {}')
check(L.eval('stop(A, RES, "form minimal/raw/terrainNoCleanup")') is True and "NATIVE REPLAY Lang:3 form minimal/raw/terrainNoCleanup: the collision names" in (L.eval("LOGS[#LOGS]") or ""),
      "a refused script form: the same")
H = runtime("host")
H.execute('A = { uid = "Lang:3", at = 12257600, args = ship(%s) }; RES = refusal(%s, "Kollision")' % (LANG3, HIT))
check(H.eval("stop(A, RES)") is True and H.eval("SENT[1].kind") == "replay_failed" and H.eval("GG.replayBroken") is None, "the host's game: replay_failed sent, nothing held")

print("left as before")
L = runtime("client")
L.execute('A = { uid = "Lang:3", at = 1, args = ship(%s) }' % LANG3)
for name, lst in (("town buildings and a vehicle in the way", "{ 200001, 200002 }"), ("no colliding entity at all (\"Bau nicht moeglich\")", "{}"),
                  ("entities that are not here, or of the build itself (below 0)", "{ 999999, -1, -2 }")):
    L.execute('RES = refusal(%s, "Kollision")' % lst)
    check(L.eval("foreign(RES, A.args)") == "" and L.eval("stop(A, RES)") is False and L.eval("#SENT") == 0, name + ": the next form is tried")
L.execute('RES = refusal({ 200001, 130156 }, "Kollision")')
check(L.eval("foreign(RES, A.args)") == "segment 130156" and L.eval("stop(A, RES)") is True, "a town building AND a street of this game in the way: it ends there")
L.execute("SENT = {}; BAD = { resultProposalData = { errorState = { messages = {} } } }")
check(L.eval("stop(A, BAD)") is False and L.eval("stop(A, nil)") is False and L.eval("stop(nil, RES)") is False and L.eval("#SENT") == 0,
      "a result without collision data, no result, no action: the next form is tried")

print("what is part of the build")
L = runtime("client")
# a street from the town street's end node 130145 (joined), over one new node
JOIN = native([new_node(-1, 3540, -2340)], [new_seg(-1, 130145, -1)])
L.execute('A = { uid = "Lang:4", at = 1, args = ship(%s) }' % JOIN)
check(L.eval("type(A.args[1].proposal.addedSegments[1].comp.node0)") == "table", "(shipped: the joined node travels as a reference)")
L.execute('RES = refusal({ 130145, 130156, 130147 }, "Kollision")')
check(L.eval("stop(A, RES)") is False and L.eval("#SENT") == 0,
      "the node it joins, the segment at that node and that segment's other end: part of the build or its neighbours, the next form is tried")
L.execute('RES = refusal({ 130145, 130156, 130147, 130157, 130150 }, "Kollision")')
L.execute("ARGS = COMMON.copy(A.args); REFS.translateIn(ARGS, {}); MAPREADS = 0")
got = L.eval("foreign(RES, ARGS)")
check(got == "segment 130157 | node 130150", "a street further on (not at a node of the build) is counted", got)
check(L.eval("MAPREADS") == 1, "  (the street system's map read once for the two nodes)")
check(L.eval("stop(A, RES)") is True, "  and ends the replay")
# a segment replaced: removed with its comp, its end nodes kept
REPL = native([], [new_seg(-1, 130145, 130147)], rm_segs="{ { entity = 130156, comp = { node0 = 130145, node1 = 130147 } } }")
L.execute('SENT = {}; A = { uid = "Lang:5", at = 1, args = ship(%s) }' % REPL)
check(L.eval("type(A.args[1].proposal.removedSegments[1].entity)") == "table", "(shipped: the removed segment travels as a reference)")
L.execute('RES = refusal({ 130156, 130145, 130147, 130157 }, "Kollision")')
check(L.eval("stop(A, RES)") is False, "the segment it removes, its end nodes and the segment next to it: the next form is tried")
# nodes removed, and a node whose configuration changes
RMN = native([], [], rm_nodes="{ { entity = 130160 } }", extra=", nodeConfigsToAdd = { { entity = 130145, comp = {} } }")
L.execute('A = { uid = "Lang:6", at = 1, args = ship(%s) }; RES = refusal({ 130160, 130145, 130158, 130156 }, "Kollision")' % RMN)
check(L.eval("stop(A, RES)") is False, "a node it removes, a node whose configuration it changes, and the segments at them: the next form is tried")
# a reference that is not found here
L.execute('A = { uid = "Lang:7", at = 1, args = ship(%s) }' % JOIN)
L.execute('A.args[1].proposal.addedSegments[1].comp.node0.p = { x = 1, y = 2, z = 3 }; A.args[1].proposal.addedSegments[1].comp.node0.id = 424242')
L.execute('RES = refusal(%s, "Kollision")' % HIT)
check(L.eval("stop(A, RES)") is False and L.eval("#SENT") == 0, "a build whose references are not found here: not judged, the next form is tried")
# the street system's map not readable: a colliding node is taken for a neighbour
L.execute('A = { uid = "Lang:8", at = 1, args = ship(%s) }' % JOIN)
L.execute('api.engine.system.streetSystem.getNode2SegmentMap = function() error("no map") end; RES = refusal({ 130150 }, "Kollision")')
check(L.eval("foreign(RES, { A.args[1] })") is not None and L.eval("stop(A, RES)") is False, "the street system's map not readable: a node is not counted, the next form is tried")

print("constructions")
L = runtime("client")
CON = LANG3.replace("toAdd = {}", "toAdd = { { fileName = 'stations/street/small_stops/small_old.con', playerEntity = 1 } }")
L.execute('A = { uid = "Lang:9", at = 1, args = %s }; RES = refusal(%s, "Kollision")' % (CON, HIT))
check(L.eval("foreign(RES, A.args)") is None and L.eval("stop(A, RES)") is False and L.eval("#SENT") == 0, "a build that adds a construction: left as before (the two steps)")
DEM = LANG3.replace("toRemove = {}", "toRemove = { 200001 }")
L.execute('A = { uid = "Lang:10", at = 1, args = %s }' % DEM)
check(L.eval("stop(A, RES)") is False, "a build that removes a construction: left as before")
L.execute('A = { uid = "Lang:11", at = 1, townAuto = true, args = %s }' % CON)
check(L.eval("stop(A, RES)") is True, "town buildings the engine moves itself (townAuto): judged as a street")

print("a game script's form")
L = runtime("client")
GS = ("{ n = 4, [1] = { constructionsToAdd = {}, constructionsToRemove = {}, streetProposal = { nodesToAdd = { " + new_node(-1001, 3530, -2350) + " }, edgesToAdd = { "
      + new_seg(-1, 130160, -1001) + " }, edgesToRemove = { 130158 }, nodesToRemove = {}, nodeConfigsToAdd = {}, nodeConfigsToRemove = {} } }, [3] = false, [4] = true }")
L.execute('A = { uid = "Lang:12", at = 1, args = ship(%s) }; RES = refusal({ 130158, 130160, 130150, 130157 }, "Kollision")' % GS)
check(L.eval("stop(A, RES)") is False, "the segment it removes (by its id), the node it joins and their neighbours: the next form is tried")
L.execute('RES = refusal({ 130156 }, "Kollision")')
check(L.eval("stop(A, RES)") is True, "a street that is no part of it: it ends there")

print("a copy shipped at the click")
L = runtime("client")
L.execute('A = { uid = "marco#16:50", at = 1, pre = true, args = ship(%s) }; RES = refusal(%s, "Kollision")' % (LANG3, HIT))
L.execute('GG.preUsed = { ["marco#16:50"] = {} }; GG.preVerdict = {}')
check(L.eval("stop(A, RES)") is True and L.eval("#SENT") == 0 and L.eval('GG.preUsed["marco#16:50"].refused') is True and L.eval("GG.replayBroken") is None,
      "no other form, and its builder's verdict is waited for (no replay_failed yet), as before")

print("MPFEVER_COLLSTOP=0")
L = runtime("client", {"MPFEVER_COLLSTOP": "0"})
L.execute('A = { uid = "Lang:3", at = 12257600, args = ship(%s) }; RES = refusal(%s, "Kollision")' % (LANG3, HIT))
check(L.eval("stop(A, RES)") is False and L.eval("#SENT") == 0 and L.eval("#LOGS") == 0, "the next form is tried, nothing sent, nothing said: as before")

print(f"\n{len(fails)} failure(s)" if fails else "\nall passed")
sys.exit(1 if fails else 0)
