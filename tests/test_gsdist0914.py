"""Offline test: the form "full" of a replayed build keeps a track's distance without a script's edge objects too (0.9.14,
C.rebuildProposal in mpfever_common.lua, switch MPFEVER_GSDIST).

A segment's "distance" is a track's distance from its axis: 5 for the tracks the game's tools lay, 0 for a road (a noise barrier
is placed at that distance: a track rebuilt with 0 gets it in its middle). The forms "minimal" and the native form have copied
it since 0.2.5; the form "full", the first one tried for a game script's build, copied it since 0.7.7 only when the build held a
script's edge objects (signals, stops). Found while reading #661 (Nils, 2026-12-24, Advanced Station Builder): a track built by
a script without a signal, rebuilt in the form "full", had its 5 turned into 0 on every game that rebuilt it.
  - the real act of Auto Signals (tests/data/scripteo_autosignals.txt: five track segments, distance 5), with its signals: 5
    in the form "full", as before; the same act without its signals: 5 now, nothing with MPFEVER_GSDIST=0 (the fault);
  - the forms "minimal" (5) and "bare" (none) are as before, with or without the switch;
  - a road (a script tool's stops, distance 0) gets no distance in any form, as before;
  - a native tool's signal (no script edge object): its track keeps its 5 in the form "full" now.
The mod's real file runs through lupa with the neighbour test's mock of the game's types (test_scripteo077.py).
Needs lupa (pip install lupa). Run: python tests/test_gsdist0914.py
"""
import os, sys

try:
    import lupa.lua52 as lupa
except ImportError:
    print("lupa is not installed (pip install lupa): test skipped")
    sys.exit(0)

HERE = os.path.dirname(os.path.abspath(__file__))
common = open(os.path.join(HERE, "..", "mod", "mpfever_1", "content", "mpfever_common.lua"), encoding="utf-8").read().replace("\r\n", "\n")
fails = []


def check(cond, name, got=""):
    print(("ok   " if cond else "FAIL ") + name + (" (" + str(got) + ")" if got != "" and not cond else ""))
    if not cond:
        fails.append(name)


MOCK = r'''
ENV = {}
os.getenv = function(k) return ENV[k] end
CAST = "The lua object can't be cast to desired type"
local function strict(fields)
  local data = {}
  return setmetatable({}, {
    __index = function(_, k) return data[k] end,
    __newindex = function(_, k, v)
      local ft = fields[k]
      if ft ~= nil and type(v) ~= ft then error(CAST, 0) end
      data[k] = v
    end,
    __pairs = function() return pairs(data) end,
  }), data
end
EO_DATA = {}
local function vec(x, y, z) return { x = x, y = y, z = z } end
api = {
  type = {
    SimpleProposal = { new = function() return { streetProposal = {}, constructionsToAdd = {}, constructionsToRemove = {}, old2new = {} } end,
      ConstructionEntity = { new = function() return {} end } },
    SegmentAndEntity = { new = function() return { entity = 0, type = 0, comp = { objects = {}, laneConfigs = {} }, streetEdge = {}, playerOwned = {} } end },
    NodeAndEntity = { new = function() return { entity = 0, comp = {} } end },
    BaseEdge = { new = function() return { objects = {}, laneConfigs = {} } end },
    BaseEdgeStreet = { new = function() return {} end },
    BaseNode = { new = function() return {} end },
    PlayerOwned = { new = function() return {} end },
    Context = { new = function() return {} end },
    LaneConfig = { new = function() return { transportModes = {} } end },
    Vec3f = { new = vec }, Vec2f = { new = function(x, y) return { x = x, y = y } end },
    Vec4f = { new = function(x, y, z, w) return { x = x, y = y, z = z, w = w } end },
    SimpleStreetProposal = { EdgeObject = { new = function()
      local o, d = strict({ edgeEntity = "number", param = "number", oneWay = "boolean", left = "boolean", model = "string",
        playerEntity = "number", name = "string" })
      EO_DATA[#EO_DATA + 1] = d
      return o
    end } },
    BaseNodeLaneConnectionAndEntity = { new = function() return { comp = {} } end },
    LaneConnection = { new = function() return {} end },
    ComponentType = { BASE_EDGE = 1, BASE_NODE_CONFIG = 2, BASE_NODE = 3 },
  },
  engine = { getComponent = function() return nil end, util = { getPlayer = function() return 89247 end } },
  res = { streetTemplateRep = { find = function() return 1 end,
    get = function() return { laneConfigs = { { speed = 27.7, width = 4, height = 0.53, forward = true, offset = 0, transportModes = {} } } } end } },
}
TRIES = {
  { v = "full" }, { v = "minimal" }, { v = "minimalNoOwner" }, { v = "bare" },
  { v = "full", ie = true, pi = false }, { v = "minimal", ie = true, pi = false },
  { v = "minimalNoOwner", ie = true, pi = false }, { v = "bare", ie = true, pi = false },
  { v = "full", raw = true }, { v = "minimal", raw = true, ie = true, pi = false },
}
function label(t) return t.v .. (t.raw and "/raw" or "") .. (t.ie ~= nil and "/ie" or "") end
-- the distance of each new segment in every form of an act: "<form>: 5,5" or "<form>: rebuild <error>"
function dists(src)
  local out = {}
  for _, t in ipairs(TRIES) do
    local margs = C.deser(src)
    local ok, args = pcall(C.rebuildArgs, "makeWorldBuildProposalCmd", margs, { seed = 7919, variant = t.v, raw = t.raw })
    if not ok then
      out[#out + 1] = label(t) .. ": rebuild " .. tostring(args)
    else
      local p = {}
      for _, e in ipairs(args[1].streetProposal.edgesToAdd or {}) do p[#p + 1] = tostring(e.comp.distance) end
      out[#out + 1] = label(t) .. ": " .. table.concat(p, ",")
    end
  end
  return table.concat(out, "\n")
end
-- the same build without its signals or stops: the new segments alone
function strip(src)
  local a = C.deser(src)
  local st = a[1].streetProposal or a[1].proposal
  st.edgeObjectsToAdd = {}
  for _, s in ipairs(st.edgesToAdd or st.addedSegments or {}) do if s.comp then s.comp.objects = {} end end
  return C.ser(a)
end
function loadAct(payload) A = C.deser(payload); return C.ser(A.args) end
'''

L = lupa.LuaRuntime(unpack_returned_tuples=True)
L.execute(MOCK)
L.execute("C = (function() " + common + " end)()")
FORMS = ["full", "minimal", "minimalNoOwner", "bare", "full/ie", "minimal/ie", "minimalNoOwner/ie", "bare/ie", "full/raw", "minimal/raw/ie"]


def act(name):
    line = open(os.path.join(HERE, "data", name), encoding="utf-8", errors="replace").read().strip().split("\n")[0]
    return L.eval("loadAct")(line.split("\t", 2)[2])


def dists(src, env=None):
    """{form: the new segments' distances, as text}"""
    L.execute("ENV = {}")
    for k, v in (env or {}).items():
        L.execute('ENV["%s"] = "%s"' % (k, v))
    out = dict(l.split(": ", 1) for l in L.eval("dists")(src).split("\n"))
    L.execute("ENV = {}")
    return out


OLD = {"MPFEVER_GSDIST": "0"}
FULL = [f for f in FORMS if f.startswith("full")]
REST = [f for f in FORMS if not f.startswith("full")]

print("Auto Signals' track build (five segments, distance 5)")
auto = act("scripteo_autosignals.txt")
with_eo, with_eo_old = dists(auto), dists(auto, OLD)
check(sorted(with_eo) == sorted(FORMS), "every form rebuilds", with_eo)
check(all(with_eo[f] == "5,5,5,5,5" for f in FULL) and with_eo == with_eo_old, "with its signals: the form full keeps the 5, switch or not (0.7.7)", with_eo)
bare_tracks = L.eval("strip")(auto)
now, old = dists(bare_tracks), dists(bare_tracks, OLD)
check(all(old[f] == "nil,nil,nil,nil,nil" for f in FULL), "repro: the same tracks without a signal lose their distance in the form full (MPFEVER_GSDIST=0)", old)
check(all(now[f] == "5,5,5,5,5" for f in FULL), "fix: they keep it (full, full/ie, full/raw)", now)
check(all(now[f] == old[f] for f in REST) and now["minimal"] == "5,5,5,5,5" and now["bare"] == "nil,nil,nil,nil,nil",
      "  the forms minimal (5) and bare (none): as before", now)

print("a script tool's stops on a road (distance 0)")
road = act("scripteo_scriptstops.txt")
r_now, r_old = dists(road), dists(road, OLD)
check(r_now == r_old and all(v == "nil" for v in r_now.values()), "a road gets no distance in any form, as before", r_now)
r2 = dists(L.eval("strip")(road))
check(all(v == "nil" for v in r2.values()), "  without its stops either", r2)

print("a native tool's signal on a track (no script edge object)")
nat = act("scripteo_native_signal.txt")
n_now, n_old = dists(nat), dists(nat, OLD)
check(all(n_now[f] == "5" for f in FULL) and all(n_old[f] == "nil" for f in FULL), "its track keeps its 5 in the form full now (none with the switch off)", n_now)
check(all(n_now[f] == n_old[f] for f in REST), "  the other forms: as before", n_now)

i = common.find("function C.rebuildProposal(m, opts)")
body = common[i:common.find("\nlocal function segmentFrom", i)]
check('if (scriptEO > 0 or os.getenv("MPFEVER_GSDIST") ~= "0") and variant == "full" then' in body, "C.rebuildProposal: the distance copied in the form full, MPFEVER_GSDIST=0 as before")
check('if type(d) == "number" and d ~= 0 then pcall(function() local c = e.comp; c.distance = d; e.comp = c end) end' in body, "  a number other than 0 only, written back to the segment")

print(f"\n{len(fails)} failure(s)" if fails else "\nall passed")
sys.exit(1 if fails else 0)
