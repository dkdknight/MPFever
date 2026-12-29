"""Offline test: a script's build that adds nodes is no longer rebuilt in a renumbered or bare form (0.9.14, #665 #674 #675 #689;
C.gsNodeBuild and C.gsNodeTries in mpfever_bridge.script.lua, switches MPFEVER_GSNORENUM and MPFEVER_GSRAWFIRST).

#674 (Scholl and Pepponius, 2026-12-26 10:28): Parallel Tracks sent a track with three new nodes, numbered -1003, -1001 and -1002,
and two segments, -1 and -2 (Scholl:3). Every game rebuilt it with the nodes numbered again from -1 and the segments from -1: the
game's factory asserted (street_util::CreateShapes, "pr.second") and Pepponius' game ended there, exit code 0xCFFFFFFF, as #651,
#665 and #675 did. In the games that went on, the forms 'full', 'minimal' and 'minimalNoOwner' were refused that way, the 'bare'
form passed the factory, the engine refused it and the mod was told its build was made: more than a thousand builds in the stored
reports, none built.

The real code is run through lupa: C.rebuildArgs and all it calls from mpfever_common.lua, and from the bridge C.gsNodeBuild,
C.gsNodeTries, the forms' list, buildCommand and the lines of executeActionOnce that choose the forms. The game's factory is a
stand-in that does what the reports show: it raises "Unknown exception" when a new segment with a street template has the number
of a new node (one key twice in CreateShapes' map), and counts it.
  - as it is: the mod's own form alone, with the mod's numbers: one call, accepted ('full/raw'); a factory that refuses it:
    one call, not replayable, no other form;
  - MPFEVER_GSRAWFIRST=0: the build is refused before the factory is called (0 calls, 0 assertions), with its reason;
  - MPFEVER_GSNORENUM=0: as before, three assertions then 'bare' (the bug);
  - Organic Towns' numbering (segments first, nodes after) the same;
  - a tool's compact form with new nodes sent by a script: refused the same way;
  - a signal added with the segments: it keeps the mod's number of its segment (its rank in the list named another one);
  - a build without new nodes, a computer company's build, another command: the forms of before;
  - the autotest scenario modstreet exists and loads the autotest module.
Needs lupa (pip install lupa). Run: python tests/test_gsnorenum0914.py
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
common = open(os.path.join(CONTENT, "mpfever_common.lua"), encoding="utf-8").read().replace("\r\n", "\n")
bridge = open(os.path.join(CONTENT, "mpfever_bridge.script.lua"), encoding="utf-8").read().replace("\r\n", "\n")
auto = open(os.path.join(CONTENT, "mpfever_autotest.lua"), encoding="utf-8").read().replace("\r\n", "\n")
fails = []


def check(cond, name, got=""):
    print(("ok   " if cond else "FAIL ") + name + (f" ({got})" if got != "" and not cond else ""))
    if not cond:
        fails.append(name)


# ---- the source
a0 = bridge.find("C.gsNodeBuild = function(a)")
a1 = bridge.find("local function buildCommand(fn, srcArgs, tries)")
a2 = bridge.find("\nend\n", a1) + len("\nend\n")
check(0 < a0 < bridge.find("local BUILD_TRIES = {") < a1 < a2, "C.gsNodeBuild, the forms' list and buildCommand found in the bridge, in that order")
ex = bridge[bridge.find("local function executeActionOnce(a, sendCommand, useCallback, bind, done)"):]
ex = ex[:ex.find("\nexecuteAction = function(")]
b0 = ex.find('local isBuild = a.fn == "makeWorldBuildProposalCmd"')
b1 = ex.find("local rcfgs = C.rebuiltCfgs")
check(0 < b0 < b1, "the lines of executeActionOnce that choose the forms found")
site = ex[b0:b1]
check("local gsNodes = (isBuild and not winBuild) and C.gsNodeBuild(a) or nil" in site and "local gsTries = gsNodes and C.gsNodeTries() or nil" in site,
      "executeActionOnce asks C.gsNodeBuild for a build that is no window's")
check(0 < site.find("if gsTries and #gsTries == 0 then") < site.find('" refused on every game: " .. result.err)') < site.find("return result")
      < site.find("buildCommand(a.fn, C.ser(a.args or {})"), "  refused with its reason before buildCommand is called")
check('gsTries or (winBuild and { { win = a } } or (isBuild and BUILD_TRIES or { { v = "full" } }))' in site,
      "  else its own tries, a window's build, the ten forms, or 'full' for another command, as before")
if fails:
    print(f"\n{len(fails)} failure(s)")
    sys.exit(1)

# ---- the real code, with a stand-in for the game's types and factory
MOCK = r'''
ENV = {}
os.getenv = function(k) return ENV[k] end
LOGS = {}
CALLS, ASSERTS, SEEN, REFUSE_ALL = 0, 0, {}, false
local function vec(x, y, z) return { x = x, y = y, z = z } end
api = {
  type = {
    SimpleProposal = { new = function() return { streetProposal = {}, constructionsToAdd = {}, constructionsToRemove = {}, old2new = {} } end,
      ConstructionEntity = { new = function() return {} end } },
    SegmentAndEntity = { new = function() return { entity = 0, type = 0, comp = { objects = {}, laneConfigs = {} }, streetEdge = {}, playerOwned = {} } end },
    NodeAndEntity = { new = function() return { entity = 0, comp = {} } end },
    BaseEdge = { new = function() return { objects = {}, laneConfigs = {} } end },
    BaseEdgeStreet = { new = function() return {} end },
    BaseEdgeTrack = { new = function() return {} end },
    BaseNode = { new = function() return {} end },
    PlayerOwned = { new = function() return {} end },
    SimpleStreetProposal = { EdgeObject = { new = function() return {} end } },
    Context = { new = function() return {} end },
    LaneConfig = { new = function() return { transportModes = {} } end },
    Vec3f = { new = vec }, Vec2f = { new = function(x, y) return { x = x, y = y } end },
    Vec4f = { new = function(x, y, z, w) return { x = x, y = y, z = z, w = w } end },
    BaseNodeLaneConnectionAndEntity = { new = function() return { comp = {} } end },
    LaneConnection = { new = function() return {} end },
    ComponentType = { BASE_EDGE = 1, BASE_NODE_CONFIG = 2, BASE_NODE = 3 },
  },
  engine = { getComponent = function() return nil end, entityExists = function() return true end, util = { getPlayer = function() return 48405 end } },
  res = { streetTemplateRep = { find = function() return 1 end,
    get = function() return { laneConfigs = { { speed = 27.7, width = 4, height = 0.53, forward = true, offset = 0, transportModes = {} } } } end } },
  cmd = {},
}
-- the game's factory, as the reports show it: CreateShapes puts the new nodes' shapes, then the new segments' shapes (a segment
-- with a street template has one) in ONE map keyed by their numbers, and asserts on a key met twice ("pr.second"); Lua gets
-- "Unknown exception"
api.cmd.makeWorldBuildProposalCmd = function(p, ctx, ie, pi)
  CALLS = CALLS + 1
  local ssp = p.streetProposal or {}
  local nodes, segs, map = {}, {}, {}
  for _, n in ipairs(ssp.nodesToAdd or {}) do nodes[#nodes + 1] = n.entity; map[n.entity] = true end
  for _, e in ipairs(ssp.edgesToAdd or {}) do segs[#segs + 1] = e.entity end
  SEEN[#SEEN + 1] = "nodes " .. table.concat(nodes, ",") .. " segments " .. table.concat(segs, ",")
  SEENOBJ = nil
  for _, o in ipairs(ssp.edgeObjectsToAdd or {}) do SEENOBJ = tostring(o.edgeEntity) .. "@" .. tostring(o.param) end
  if REFUSE_ALL then error("Unknown exception", 0) end
  for _, e in ipairs(ssp.edgesToAdd or {}) do
    if e.comp and e.comp.roadTemplate ~= nil and e.comp.roadTemplate ~= "" then
      if map[e.entity] then ASSERTS = ASSERTS + 1; error("Unknown exception", 0) end
      map[e.entity] = true
    end
  end
  return { proposal = p, ie = ie, pi = pi }
end
'''


def seg(ent, n0, n1, tmpl="::/infrastructure/track/simple/simple.street_template"):
    return ('{ entity = %d, type = 1, streetEdge = { precedenceNode0 = 2, precedenceNode1 = 2 }, playerOwned = { player = 48405 }, comp = { type = 0, typeIndex = -1, '
            'node0 = %d, node1 = %d, roadType = 0, roadStyle = "::/infrastructure/track/simple/simple.street", roadTemplate = "%s", distance = 5, objects = {}, '
            'edgeDecorations = {}, tangent0 = { __vec = true, x = 63.5, y = -47.2, z = 0.4 }, tangent1 = { __vec = true, x = 63.5, y = -47.2, z = 0.4 }, '
            'laneConfigs = { { width = 4, forward = true, offset = 0, speed = 27.777, height = 0.53, transportModes = { [0] = false, [7] = true, [14] = true } } } } }'
            % (ent, n0, n1, tmpl))


def node(ent, x, y):
    return "{ entity = %d, comp = { position = { __vec = true, x = %s, y = %s, z = 1.3 } } }" % (ent, x, y)


def script_build(nodes, segs, remove="{}"):
    return ("{ n = 4, [1] = { old2new = {}, constructionsToAdd = {}, constructionsToRemove = {}, streetProposal = { nodesToAdd = { " + ", ".join(nodes)
            + " }, edgesToAdd = { " + ", ".join(segs) + " }, edgesToRemove = " + remove + ", nodesToRemove = {}, edgeObjectsToAdd = {}, edgeObjectsToRemove = {}, "
            "nodeConfigsToAdd = {}, nodeConfigsToRemove = {}, node2rcType = {} } }, "
            "[2] = { checkTerrainAlignment = true, cleanupStreetGraph = false, gatherBuildings = false, gatherFields = true, player = 48405 }, [3] = false, [4] = true }")


# Scholl:3 (#674): Parallel Tracks' numbers
PT = script_build([node(-1003, -838.97, -139.19), node(-1001, -966.05, -44.87), node(-1002, -902.51, -92.03)], [seg(-1, -1001, -1002), seg(-2, -1002, -1003)])
# Organic Towns' numbers (#665): the segments first, the nodes after, joined to nodes that are there
OT = script_build([node(-3, 10, 10), node(-4, 50, 10)], [seg(-1, 50726, -3, "::/infrastructure/street/town/town_old_small.street_template"),
                                                        seg(-2, -3, -4, "::/infrastructure/street/town/town_old_small.street_template")])
# the same with its segments out of order (three builds out of four in the reports) and a signal on the one numbered -1
SIG = script_build([node(-3, 10, 10), node(-4, 50, 10)], [seg(-2, -3, -4), seg(-1, 50726, -3)]).replace("edgeObjectsToAdd = {}",
                   'edgeObjectsToAdd = { { model = "::/infrastructure/signal/a.mdl", segmentEntity = -1, param = 0.25, oneWay = false, left = false, playerEntity = 48405, name = "s" } }')
# a script's build that adds no node: a segment replaced between two nodes that are there
NONODE = script_build([], [seg(-1, 35440, 50121)], "{ 89792 }")
# a tool's compact form with a new node, sent by a script
TOOL = ("{ n = 4, [1] = { toAdd = {}, toRemove = {}, proposal = { addedNodes = { " + node(-1, 10, 10) + " }, addedSegments = { " + seg(-1, 50726, -1)
        + " }, removedSegments = {}, removedNodes = {}, edgeObjectsToAdd = {}, edgeObjectsToRemove = {}, nodeConfigsToAdd = {}, nodeConfigsToRemove = {} } }, [3] = false, [4] = true }")


def runtime(env=None):
    L = lupa.LuaRuntime(unpack_returned_tuples=True)
    L.execute(MOCK)
    L.execute("COMMON = (function() " + common + " end)()")
    for k, v in (env or {}).items():
        L.execute('ENV["%s"] = "%s"' % (k, v))
    # the bridge's own code: C, NL and log are locals of its file, and of this chunk
    L.execute("local C = COMMON\nlocal NL = C.NL\nlocal function log(s) LOGS[#LOGS + 1] = s end\n" + bridge[a0:a2] + '''
function RUN(a)
  local result = { tok = a.tok, id = a.id, uid = a.uid, fn = a.fn, success = false }
''' + site + '''
  return result, cmd, label, #errs, errs[1]
end
''')
    return L


def run(L, args, tok="gsmod-1798277089-Scholl", fn="makeWorldBuildProposalCmd", extra=""):
    L.execute("CALLS, ASSERTS, SEEN, LOGS = 0, 0, {}, {}")
    L.execute('RES, CMD, LABEL, NERR, ERR1 = RUN({ uid = "Scholl:3", tok = "%s", fn = "%s", args = %s%s })' % (tok, fn, args, extra))
    return {"err": L.eval("RES.err"), "cmd": L.eval("CMD ~= nil"), "label": L.eval("LABEL"), "nerr": L.eval("NERR"), "err1": L.eval("ERR1"), "calls": L.eval("CALLS"),
            "asserts": L.eval("ASSERTS"), "seen": list(L.eval("SEEN").values()), "logs": list(L.eval("LOGS").values())}


print("MPFEVER_GSRAWFIRST=0: refused before the factory")
L = runtime({"MPFEVER_GSRAWFIRST": "0"})
check(L.eval("COMMON.gsNodeBuild({ fn = 'makeWorldBuildProposalCmd', tok = 'gsmod-1-x', args = %s })" % PT) == 3, "C.gsNodeBuild: Scholl:3 adds 3 nodes")
r = run(L, PT)
check(r["calls"] == 0 and r["asserts"] == 0, "Scholl:3: the factory is not called at all: no assertion can be raised", r)
check(r["cmd"] is False and r["err"] is not None and "adds nodes (3)" in r["err"], "  refused, with its reason", r["err"])
check(any("action Scholl:3 makeWorldBuildProposalCmd refused on every game: " in s for s in r["logs"]), "  said in mod.log as every build refused on every game", r["logs"])
r = run(L, OT, tok="gsmod-1798110090-Flubi")
check(r["calls"] == 0 and r["cmd"] is False and "adds nodes (2)" in (r["err"] or ""), "Organic Towns' numbering (segments first): refused the same way", r)
r = run(L, PT, tok="Knight-1")
check(r["calls"] == 0 and r["cmd"] is False, "a mod's interface code (the player's token): the same", r)
r = run(L, TOOL)
check(r["calls"] == 0 and r["cmd"] is False and "adds nodes (1)" in (r["err"] or ""), "a tool's compact form with a new node, sent by a script: the same", r)
r = run(L, NONODE)
check(r["cmd"] is True and r["label"] == "full" and r["calls"] == 1 and r["nerr"] == 0, "a script's build that adds no node: 'full' at once, as before", r)
r = run(L, PT, tok="ai")
check(r["calls"] == 4 and r["label"] == "bare", "a computer company's build: the forms of before", r)
r = run(L, "{ n = 2, 62553, 'a name' }", fn="makeEntitySetNameCmd")
check(L.eval("COMMON.gsNodeBuild({ fn = 'makeEntitySetNameCmd', args = { n = 2, 1, 'x' } })") is None and "adds nodes" not in (r["err"] or ""), "another command: not concerned")
check(L.eval("COMMON.gsNodeBuild(nil)") is None and L.eval("COMMON.gsNodeBuild({ fn = 'makeWorldBuildProposalCmd', args = { n = 4, 'not a proposal' } })") is None
      and L.eval("COMMON.gsNodeBuild({ fn = 'makeWorldBuildProposalCmd' })") is None, "C.gsNodeBuild: no proposal, nothing: not concerned")
win = ', win = { kind = "signal", ent = 77, v = 1 }'
L.execute("COMMON.winCommand = function(a) return { window = a.win.kind } end")
r = run(L, PT, extra=win)
check(r["cmd"] is True and r["label"] == "window signal" and r["calls"] == 0, "a window's build goes the window's way, as before", r)

print("as it is: the mod's own form")
L = runtime()
r = run(L, PT)
check(r["calls"] == 1 and r["asserts"] == 0 and r["cmd"] is True and r["label"] == "full/raw" and r["nerr"] == 0, "Scholl:3: one call, accepted as 'full/raw'", r)
check(r["seen"] == ["nodes -1003,-1001,-1002 segments -1,-2"], "  with the mod's own numbers", r["seen"])
r = run(L, OT)
check(r["calls"] == 1 and r["cmd"] is True and r["seen"] == ["nodes -3,-4 segments -1,-2"], "Organic Towns' numbering: the same", r)
r = run(L, SIG)
check(r["label"] == "full/raw" and r["seen"] == ["nodes -3,-4 segments -2,-1"] and L.eval("SEENOBJ") == "-1@0.25",
      "segments out of order, a signal on the one numbered -1: it stays on that one (not on the first of the list)", (r["seen"], L.eval("SEENOBJ"), r["err1"]))
L.execute("REFUSE_ALL = true")
r = run(L, PT)
check(r["calls"] == 1 and r["cmd"] is False and r["nerr"] == 1 and (r["err1"] or "").startswith("full/raw: "),
      "a factory that refuses it: one call, no command (BUILD NOT REPLAYABLE), no other form", r)
check('log("BUILD NOT REPLAYABLE " .. tostring(a.uid)' in ex[b1:b1 + 400], "  executeActionOnce then says it is not replayable, as before")
L.execute("REFUSE_ALL = false")
r = run(L, NONODE)
check(r["cmd"] is True and r["label"] == "full", "a build that adds no node: 'full', as before", r)

print("MPFEVER_GSNORENUM=0: as before")
L = runtime({"MPFEVER_GSNORENUM": "0"})
check(L.eval("COMMON.gsNodeBuild({ fn = 'makeWorldBuildProposalCmd', tok = 'gsmod-1-x', args = %s })" % PT) is None, "C.gsNodeBuild: not concerned")
r = run(L, PT)
check(r["asserts"] == 3 and r["calls"] == 4 and r["cmd"] is True and r["label"] == "bare" and r["nerr"] == 3,
      "Scholl:3: three assertions of the factory, then 'bare' after 3 refused forms (the bug)", r)
check(r["seen"][:1] == ["nodes -1,-2,-3 segments -1,-2"], "  the forms numbered again: a node and a segment with one number", r["seen"])
L = runtime({"MPFEVER_GSNORENUM": "0", "MPFEVER_GSRAWFIRST": "0"})
r = run(L, PT)
check(r["asserts"] == 3 and r["label"] == "bare", "  MPFEVER_GSRAWFIRST alone does nothing then", r)

print("the autotest scenario")
check("H.modstreet = function(from, p)" in auto, "the autotest scenario modstreet exists")
kinds = re.search(r'for n in \((.*?)\):gmatch\("%S\+"\) do G\.AUTOTEST_KINDS\[n\] = true end', bridge, re.S)
check(kinds is not None and "modstreet" in re.findall(r"[a-z_0-9]+", kinds.group(1)), "'modstreet' loads the autotest module")
ms = auto[auto.find("H.modstreet = function(from, p)"):]
ms = ms[:ms.find("\n-- Build and demolish scenario")]
check('tok = tok, id = id, fn = "makeWorldBuildProposalCmd", args = margs' in ms and '"gsmod-auto-" .. C.ROLE' in ms and "ssp.nodesToAdd = { node(idA, a), node(idB, b) }" in ms,
      "modstreet writes a build with two new nodes in the game's form with a game script's token")

print(f"\n{len(fails)} failure(s)" if fails else "\nall passed")
sys.exit(1 if fails else 0)
