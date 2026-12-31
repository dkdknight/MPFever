"""Offline test (0.9.18, #712 #642, family #261): a creation key names a vehicle or a line only (R.keyNames in mpfever_refs.lua,
used by R.translateOut, switch MPFEVER_KEYKIND).

#712 (Chrissi and Alex, 2026-12-31 12:40): the engine had given the id of a vehicle sold before to a piece of track; Alex's
station edit named that piece by the vehicle's key, without its ends. The games had numbered the station's pieces in another
order: on Chrissi's game the key led to another piece, removed twice, the right one never: refused, a resynchronisation.
  - a removed piece of track with a sold vehicle's id goes by its ends and is found on the other game (another id there);
  - MPFEVER_KEYKIND=0: by the key, and the other game takes one piece twice (the bug);
  - a new piece's end (a node) and a renamed station with such an id: the same;
  - a vehicle, a line and a vehicle that is gone keep their key.
Needs lupa (pip install lupa). Run: python tests/test_keykind0918.py
"""
import os, sys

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


MOCK = r'''
ENV = {}
os.getenv = function(k) return ENV[k] end
NODES, EDGES, VEHS, LINES = {}, {}, {}, {}
api = {
  type = { ComponentType = setmetatable({}, { __index = function(_, k) return k end }) },
  engine = {
    entityExists = function(e) return (NODES[e] or EDGES[e] or VEHS[e] or LINES[e]) ~= nil end,
    getComponent = function(e, ct)
      if ct == "BASE_NODE" and NODES[e] then return { position = NODES[e] } end
      if ct == "BASE_EDGE" then return EDGES[e] end
      if ct == "TRANSPORT_VEHICLE" then return VEHS[e] end
      if ct == "LINE" then return LINES[e] end
      return nil
    end,
    system = { streetSystem = { getNode2SegmentMap = function()
      local m = {}
      for n in pairs(NODES) do m[n] = {} end
      for s, c in pairs(EDGES) do table.insert(m[c.node0], s); table.insert(m[c.node1], s) end
      return m
    end } },
    util = { getPlayer = function() return 1 end },
  },
}
function ser(v)
  if type(v) ~= "table" then return type(v) == "string" and string.format("%q", v) or tostring(v) end
  local t = {}
  for k, x in pairs(v) do t[#t + 1] = "[" .. ser(k) .. "]=" .. ser(x) end
  table.sort(t)
  return "{" .. table.concat(t, ",") .. "}"
end
'''
refs = open(os.path.join(CONTENT, "mpfever_refs.lua"), encoding="utf-8").read()
A = lupa.LuaRuntime(unpack_returned_tuples=True)
B = lupa.LuaRuntime(unpack_returned_tuples=True)
for g in (A, B):
    g.execute(MOCK)
    g.globals().R = g.execute(refs)
# two pieces of a station in a row; A (Alex) numbered them 279767 then 279768, B (Chrissi) the other way round. A's 279767 and
# A's node 11 had been vehicles; B still knows the key as 279767
A.execute('''NODES = { [10] = { x = 0, y = 0, z = 0 }, [11] = { x = 100, y = 0, z = 0 }, [12] = { x = 200, y = 0, z = 0 } }
EDGES = { [279767] = { node0 = 10, node1 = 11, objects = {} }, [279768] = { node0 = 11, node1 = 12, objects = {} } }
VEHS = { [500] = {} } LINES = { [600] = {} }
REV = { [279767] = "VChrissi#6:11@77782200", [11] = "VChrissi#6:12@77782200", [500] = "VAlex:3@100", [600] = "LAlex:4@100", [700] = "VAlex:5@100" }''')
B.execute('''NODES = { [20] = { x = 0, y = 0, z = 0 }, [21] = { x = 100, y = 0, z = 0 }, [22] = { x = 200, y = 0, z = 0 } }
EDGES = { [279768] = { node0 = 20, node1 = 21, objects = {} }, [279767] = { node0 = 21, node1 = 22, objects = {} } }
VEHS = { [510] = {} } LINES = { [610] = {} }
BIND = { ["VChrissi#6:11@77782200"] = 279767, ["VChrissi#6:12@77782200"] = 22, ["VAlex:3@100"] = 510, ["LAlex:4@100"] = 610 }''')


def go(fn, args, env=""):
    text = A.eval('(function() ENV = {' + env + '} local m = ' + args + ' R.translateOut("' + fn + '", m, REV) ENV = {} return ser(m) end)()')
    B.eval("(function(t) M = assert(load('return ' .. t))() MISS = R.translateIn(M, BIND) end)")(text)
    return text


BUILD = """{ n = 5, [1] = { constructionsToRemove = {}, streetProposal = { edgesToRemove = { 279767, 279768 }, nodesToRemove = {},
  edgesToAdd = { { entity = -1, comp = { node0 = 10, node1 = 11, objects = {} } } } } }, [2] = {} }"""
got = lambda: [B.eval("M[1].streetProposal.edgesToRemove[%d]" % i) for i in (1, 2)]
text = go("makeWorldBuildProposalCmd", BUILD)
check("VChrissi" not in text, "a piece of track does not travel under a vehicle's key", text[:300])
check(got() == [279768, 279767] and B.eval("#MISS") == 0, "both pieces found by their ends, each once", got())
check(B.eval("M[1].streetProposal.edgesToAdd[1].comp.node1") == 21, "a new piece's end too", B.eval("M[1].streetProposal.edgesToAdd[1].comp.node1"))
go("makeWorldBuildProposalCmd", BUILD, 'MPFEVER_KEYKIND = "0"')
check(got() == [279767, 279767], "MPFEVER_KEYKIND=0: one piece twice, the other never (the bug)", got())

check("VAlex:3@100" in go("makeVehicleSellCmd", "{ n = 1, [1] = 500 }") and B.eval("M[1]") == 510, "a vehicle keeps its key")
check("LAlex:4@100" in go("makeVehicleSetLineCmd", "{ n = 3, [1] = 500, [2] = 600, [3] = 0 }") and B.eval("M[2]") == 610, "a line keeps its key")
check("VAlex:5@100" in go("makeVehicleSellCmd", "{ n = 1, [1] = 700 }"), "a vehicle that is gone keeps its key (as before)")
check("VAlex:3@100" in go("makeEntitySetNameCmd", '{ n = 2, [1] = 500, [2] = "x" }'), "a renamed vehicle keeps its key")
check("VChrissi" not in go("makeEntitySetNameCmd", '{ n = 2, [1] = 279767, [2] = "x" }'), "another renamed thing does not take the key")

print(f"\n{len(fails)} failure(s)" if fails else "\nall passed")
sys.exit(1 if fails else 0)
