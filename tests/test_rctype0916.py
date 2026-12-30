"""Offline test (0.9.16, #705): the type of a level crossing goes to the other games with the build that makes it (C.rcSpots,
C.rcBest, C.rcStart and node2rcType in mpfever_common.lua; SIM.rcRead, G.rcMark, G.rcDry and G.preship in
mpfever_bridge.script.lua; switches MPFEVER_RCTYPE and MPFEVER_PRESHIPRC).

CF's host and Domenik, 0.9.15, 2026-12-30: CF built level crossings of the mod "SNCF PN" (chosen in the track tool). The type is
in a map of the tool's native proposal a script cannot see, so it was not sent: on the other game the engine took its own choice,
the mod did not see its crossing there and made its 4 objects on CF's game only. Every later entity was numbered differently:
two resynchronisations in 47 minutes.

The real functions are run through lupa (Lua 5.2) with a small world as the game's:
  - builder: the nodes where a street and a track meet are found (new and existing ones, before and after the references take the
    place of the ids), their types read at the engine's post-build event and put on the shipped build; no crossing: nothing;
  - the other game: only a type this game would not choose by itself is said to the engine; one it lacks is said in the log;
  - the script form fills node2rcType with the renumbered nodes; the native form starts from the dry run's street part, emptied of
    everything else, and does without it if it cannot be emptied;
  - the dry run without stops: the first new segment twice, with the map; built instead of refused: a resynchronisation;
  - a build that may make a crossing is not shipped at the click; MPFEVER_PRESHIPRC=1, MPFEVER_RCTYPE=0: as before.
Needs lupa (pip install lupa). Run: python tests/test_rctype0916.py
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
bridge = open(os.path.join(CONTENT, "mpfever_bridge.script.lua"), encoding="utf-8-sig").read().replace("\r\n", "\n")
common = open(os.path.join(CONTENT, "mpfever_common.lua"), encoding="utf-8-sig").read().replace("\r\n", "\n")
fails = []


def check(cond, name, got=""):
    print(("ok   " if cond else "FAIL ") + name + (f" ({got})" if got != "" and not cond else ""))
    if not cond:
        fails.append(name)


def cut(src, head, end="\nend\n"):
    i = src.index(head)
    return src[i:src.index(end, i) + len(end)]


sim = bridge[bridge.index('SIM.rcOn = os.getenv("MPFEVER_RCTYPE")'):bridge.index("local function captureNativeBuild(state, param)")]
rep = bridge[bridge.index("G.rcMark = function(a, m)"):bridge.index("-- (0.7.13, #161) Whether the stop tool's copy")]
dry = cut(bridge, "G.eoDryRun = function(m, opts)")

MOCK = r'''
ENV = ENV or {}
os.getenv = function(k) return ENV[k] end
LOGS, SIMS, FAILED, SENT, AGAIN = {}, {}, {}, {}, 0
YEAR, NOW = 1980, 5000
-- this game's types: 0 the game's of 1925, 1 the game's of 1975, 2 the mod's (from 1950), 3 hidden and later
TYPES = { [0] = { "::/era_b.rcr", 1925, 1975 }, [1] = { "::/era_c.rcr", 1975, 0 }, [2] = { "sncf::/pn.rcr", 1950, 0 }, [3] = { "::/hidden.rcr", 1979, 0, true } }
-- nodes with their place; the crossing (its type's index) at some; the streets and tracks that end there
NODES = { [10] = { x = 0, y = 0, z = 0 }, [11] = { x = 100, y = 0, z = 0 }, [12] = { x = 50, y = 0, z = 0 } }
CROSS = { [12] = 2 }
STREETS, TRACKS = { [10] = 1, [11] = 1, [12] = 2 }, { [12] = 2 }
local function list(n) local t = {} for i = 1, n or 0 do t[i] = 900 + i end return t end
local function maker(f) return { new = function(...) return f(...) end } end
-- a native street part: reading gives a copy, as assigning does; a name it does not have raises
FIELDS = { "addedNodes", "addedSegments", "removedNodes", "removedSegments", "edgeObjectsToAdd", "edgeObjectsToRemove", "nodeConfigsToAdd",
  "nodeConfigsToRemove", "new2oldSegments", "old2newSegments", "new2oldNodes", "old2newNodes", "new2oldEdgeObjects", "old2newEdgeObjects" }
STUCK = nil
function streetPart(t, hidden)
  local d = {}
  for _, k in ipairs(FIELDS) do d[k] = t and t[k] or {} end
  return setmetatable({ hidden_ = hidden }, {
    __index = function(_, k) if d[k] == nil then error("no readable member '" .. k .. "'") end return d[k] end,
    __newindex = function(_, k, v) if d[k] == nil then error("no writable member '" .. k .. "'") end if k ~= STUCK then d[k] = v end end })
end
api = {
  res = { railroadCrossingTypeRep = {
    getName = function(i) return TYPES[i] and TYPES[i][1] end,
    getAll = function(all) local t = {} for i, x in pairs(TYPES) do if all or not x[4] then t[i] = x[1] end end return t end,
    get = function(i) return { availability = { yearFrom = TYPES[i][2], yearTo = TYPES[i][3] } } end } },
  type = { ComponentType = setmetatable({}, { __index = function(_, k) return k end }),
    Proposal = maker(function() return { proposal = streetPart() } end),
    SimpleProposal = maker(function() return { streetProposal = {} } end),
    NodeAndEntity = maker(function() return { comp = {} } end),
    Vec3f = maker(function(x, y, z) return { x = x, y = y, z = z } end),
    Context = maker(function() return {} end) },
  engine = {
    getComponent = function(e, ct) if ct == "RAILROAD_CROSSING" then return { typeIndex = CROSS[e - 5000] } end return nil end,
    system = {
      railRoadCrossingSystem = { getRailroadCrossingForNode = function(n) return CROSS[n] and 5000 + n or -1 end },
      streetSystem = { getNodeStreetSegments = function(n) return list(STREETS[n]) end, getNodeTrackSegments = function(n) return list(TRACKS[n]) end } },
    util = { getCalendarDate = function() return { year = YEAR } end, getPlayer = function() return 1 end } },
  cmd = { makeWorldBuildProposalCmd = function(sp, ctx, ie, pi) return { sp = sp, ie = ie, pi = pi } end },
}
function node(id, x) return { entity = id, comp = { position = { x = x, y = 0, z = 0 } } } end
function seg(id, ty, a, b) return { entity = id, type = ty, comp = { node0 = a, node1 = b, roadTemplate = "r",
  position0 = { x = 0, y = 0, z = 0 }, position1 = { x = 1, y = 0, z = 0 }, tangent0 = { x = 1, y = 0, z = 0 }, tangent1 = { x = 1, y = 0, z = 0 } } } end
-- CF's build: a track over a road, the road cut in two at the new node -1; -2 the track's free end
function build() return { proposal = { addedNodes = { node(-1, 50), node(-2, 70) }, removedSegments = {}, removedNodes = {},
  addedSegments = { seg(-3, 0, 10, -1), seg(-4, 0, -1, 11), seg(-5, 1, -1, -2) } } } end
'''


def runtime(env=None):
    L = lupa.LuaRuntime(unpack_returned_tuples=True)
    L.execute("ENV = {}")
    for k, v in (env or {}).items():
        L.execute('ENV["%s"] = "%s"' % (k, v))
    L.execute(MOCK)
    L.execute("C = (function() " + common + " end)()")
    L.execute(r'''
    C.minimalSegment = function(s) return { entity = s.entity, comp = s.comp, type = s.type } end
    C.templateLanes = function() return nil end
    G, R, SIM, st0 = {}, {}, {}, {}
    G.refundInto = function() end
    state = { get = function() return st0 end, set = function(_, v) st0 = v end }
    R.idsAt = function(_, places) IDSAT = (IDSAT or 0) + 1 local out = {}
      for i, p in ipairs(places) do out[i] = -1 for n, q in pairs(NODES) do if q.x == p.x then out[i] = n end end end return {}, out end
    function log(t) LOGS[#LOGS + 1] = t end
    function gameTime() return NOW end
    function shortErr(e) return tostring(e) end
    function toSim(k, v) SIMS[#SIMS + 1] = k end
    function replayFailed(a, why) FAILED[#FAILED + 1] = why end
    function replaySend(cmd, cb) SENT[#SENT + 1] = { cmd = cmd, cb = cb, dry = G.gateDryNext } G.gateDryNext = nil end
    function replayNativeStreet(a) AGAIN = AGAIN + 1 end
    ''')
    L.execute(sim + "\n" + dry + "\n" + rep)
    return L


L = runtime()
ev = L.eval
# ---- the builder
r = ev("(function() local t = {} for _, x in ipairs(C.rcSpots(build().proposal)) do t[#t+1] = x.s .. '/' .. x.e .. '/' .. x.id end return table.concat(t, ' ') end)()")
check(r == "1/1/-1", "the new node where the road and the track meet, once, by its first segment", r)
r = ev("#C.rcSpots({ addedNodes = { node(-1, 50) }, addedSegments = { seg(-3, 0, 10, -1) } })")
check(r == 0, "a road alone: no node to look at", r)
r = ev("(function() local t = {} for _, x in ipairs(C.rcSpots({ addedNodes = { node(-1, 70) }, addedSegments = { seg(-3, 1, 10, -1), seg(-4, 0, 12, -1) } })) do t[#t+1] = x.id end return table.concat(t, ' ') end)()")
check(r == "10 -1 12", "a track ending on an existing road's node, and an existing crossing: looked at too", r)
r = ev("#C.rcSpots({ addedNodes = { node(-1, 50) }, addedSegments = { seg(-3, 1, { __ref = true, id = 10 }, -1) } })")
check(r == 1, "a copy ready to be sent (references): the same nodes", r)
r = ev('''(function() st0 = { out = { { n = 7 } }, rcCap = { n = 7, at = NOW, spots = C.rcSpots(build().proposal) } } SIM.rcRead(state)
  local rc = st0.out[1].rc return rc and (#rc .. " " .. rc[1].s .. "/" .. rc[1].e .. " " .. rc[1].t) .. " " .. tostring(st0.rcCap) end)()''')
check(r == "1 1/1 sncf::/pn.rcr nil", "the type read once built, by name, on that build", r)
r = ev("(function() st0 = { out = { { n = 7 } }, rcCap = { n = 7, at = NOW - 200, spots = C.rcSpots(build().proposal) } } SIM.rcRead(state) return tostring(st0.out[1].rc) end)()")
check(r == "nil", "a capture of another time (its build was refused): nothing taken from this one", r)
L.execute("IDSAT = 0; st0 = { out = {} }; SIM.rcRead(state)")
check(ev("IDSAT") == 0, "a build without such a node: the map is not searched")

# ---- the other game
check(ev("C.rcBest(1980)") == 1 and ev("C.rcBest(1960)") == 2 and ev("C.rcBest(1930)") == 0, "the engine's own choice: visible, available, the latest first year")
check(ev("tostring(C.rcBest(1900))") == "nil", "  none available then: none")
L.execute("TYPES[4] = { 'twin::/pn.rcr', 1975, 0 }")
check(ev("C.rcBest(1980)") == 1, "  two of the same year: the first")
L.execute("TYPES[4] = nil; CROSS[12] = nil; A = { uid = 'CF:1', args = {}, rc = { { s = 1, e = 1, t = 'sncf::/pn.rcr' } } }; M = build(); OF = G.rcMark(A, M)")
check(ev("OF ~= nil and OF[-1] == 2 and M.proposal.rcOf == OF"), "the mod's crossing: said to the engine, by this game's index")
L.execute("G.rcMark(A, build())")
check(ev("#LOGS >= 1 and LOGS[#LOGS]:find('sncf::/pn.rcr instead of ::/era_c.rcr', 1, true) ~= nil") and
      ev("(function() local n = 0 for _, l in ipairs(LOGS) do if l:find('level crossings: 1 of the build', 1, true) then n = n + 1 end end return n end)()") == 1, "  said once in the log")
check(ev("G.rcMark({ uid = 'x', rc = { { s = 1, e = 1, t = '::/era_c.rcr' } } }, build())") is None, "the engine's own choice: replayed exactly as before")
check(ev("G.rcMark({ uid = 'x', rc = { { s = 1, e = 1, t = 'other::/x.rcr' } } }, build())") is None and "NOT IN THIS GAME" in ev("LOGS[#LOGS]"), "a type this game does not have: said, not applied")
check(ev("G.rcMark({ uid = 'x' }, build())") is None, "a build sent without any (an older version, no crossing): nothing")
L.execute("CROSS[10] = 2")
check(ev("G.rcMark({ uid = 'x', rc = { { s = 1, e = 0, t = 'sncf::/pn.rcr' } } }, build())") is None, "the same crossing already at that node here: nothing to say")
check(ev("G.rcMark({ uid = 'x', rc = { { s = 1, e = 0, t = '::/era_c.rcr' } } }, build())[10]") == 1, "  another type there: said")
check(ev("G.rcMark({ uid = 'x', rc = { { s = 9, e = 0, t = 'sncf::/pn.rcr' }, 5, { s = 1, e = 1, t = 7 } } }, build())") is None, "  a damaged list: nothing, no error")

# ---- the native form: its own dry run, then the build
L.execute("SENT, AGAIN = {}, 0; DONE = G.rcDry(A, M)")
check(ev("DONE == true and #SENT == 1 and SENT[1].dry == true and AGAIN == 0 and A.rcTried == true"), "the dry run goes to the engine first")
s = "SENT[1].cmd.sp.streetProposal"
check(ev(f"{s}.node2rcType[-1]") == 2 and ev(f"#{s}.edgesToAdd") == 2 and ev(f"{s}.edgeObjectsToAdd == nil"), "  with the map and one segment twice")
L.execute("RES = { proposal = { proposal = streetPart({ addedNodes = { 1 }, addedSegments = { 1, 2 }, old2newSegments = { [4] = { 5 } } }, 'MAP') } }; SENT[1].cb(RES, false)")
check(ev("AGAIN == 1 and A.rcBase == RES.proposal.proposal and A.rcRes == RES and #FAILED == 0"), "  refused: the build goes on, from the dry run's street part")
r = ev("(function() local P = {} local sp = C.rcStart(P, A.rcBase) return tostring(P.proposal.hidden_) .. #sp.addedNodes .. #sp.addedSegments .. tostring(next(sp.old2newSegments)) end)()")
check(r == "MAP00nil", "  it keeps the hidden map and nothing else, a name the game lacks does not matter", r)
L.execute("STUCK = 'addedSegments'")
r = ev("(function() local ok, e = pcall(C.rcStart, {}, streetPart({ addedSegments = { 1 } }, 'MAP')) return tostring(ok) .. ' ' .. tostring(e) end)()")
check(r.startswith("false") and "not emptied" in r, "  one that cannot be emptied is not used", r)
L.execute("STUCK = nil; SENT, AGAIN = {}, 0; G.rcDry(A, M); SENT[1].cb({}, true)")
check(ev("AGAIN == 0 and #FAILED == 1"), "  built instead of refused: a resynchronisation, no second build")
L.execute("SENT = {}; M2 = build(); M2.proposal.rcOf = { [-1] = 2 }; M2.proposal.addedSegments = {}; D2 = G.rcDry({ uid = 'y' }, M2)")
check(ev("D2 == false and #SENT == 0"), "  not possible: the build goes without it, as before")
check(ev("pcall(G.eoDryRun, build())")[0] is False, "a dry run without stops and without types: still refused to be made")

# ---- the source: where each piece is called
reb = cut(common, "function C.rebuildProposal(")
check("map[nodeMap[id] or id] = i" in reb and "ssp.node2rcType = map" in reb and reb.index("ssp.node2rcType = map") < reb.index("sp.streetProposal = ssp"),
      "the script form: the renumbered nodes, before the street part is put back")
nat = cut(common, "function C.rebuildNativeWithConstruction(")
check(nat.index("pcall(C.rcStart, P, opts.rcBase)") < nat.index("sp.addedNodes = nodes") and nat.count("api.type.Proposal.new().proposal") == 1, "the native form: from it, else from an empty one")
ns = bridge[bridge.index("local function replayNativeStreet(a)"):]
ns = ns[:ns.index("G.eoDryRun = function")]
check(ns.index("if G.rcMark(a, m) and not a.rcTried and not a.eoNative and G.rcDry(a, m) then return end") < ns.index("variant.rcBase = a.rcBase") < ns.index("a.rcBase, a.rcRes = nil, nil"),
      "the native street: asked before it is made, let go once made")
cap = cut(bridge, "local function captureNativeBuild(state, param)")
check(cap.index("pcall(C.rcSpots, compact.proposal)") < cap.index('pcall(R.translateOut, "makeWorldBuildProposalCmd", args'), "the capture: before the references take the place of the ids")
he = bridge[bridge.index("local function handleEvent("):]
check(0 < he.index("pcall(enrichAfterBuild, state, param)") < he.index("pcall(SIM.rcRead, state)"), "  read at the post-build event")
check("lt = G.loadId, rc = o.rc }" in bridge, "  sent with the build")
con = cut(bridge, "local function replayNativeConstruction(a)")
check(con.index("G.rcMark(a, m)") < con.index("ssp.node2rcType = rcOf") < con.index("rcBase = rcOf and conv.proposal or nil") and con.count("rcBase = rcOf and conv.proposal or nil") == 2,
      "a construction's build: its conversion carries them")
pre = cut(bridge, "G.preship = function(r)")
check('if SIM.rcOn and os.getenv("MPFEVER_PRESHIPRC") ~= "1" then' in pre and "pcall(C.rcSpots, r.copy.proposal)" in pre, "a build that may make a crossing is not shipped at the click")

# ---- the switch
O = runtime({"MPFEVER_RCTYPE": "0"})
check(O.eval("SIM.rcOn == false and G.rcMark({ uid = 'x', rc = { { s = 1, e = 1, t = 'sncf::/pn.rcr' } } }, build()) == nil"), "MPFEVER_RCTYPE=0: nothing applied")
check("if SIM.rcOn then" in cap and "if SIM.rcOn then" in he[:he.index("pcall(SIM.rcRead, state)")], "  nor looked for, nor read")
print(f"\n{len(fails)} failure(s)" if fails else "\nall passed")
sys.exit(1 if fails else 0)
