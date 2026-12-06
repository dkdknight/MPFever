"""Offline test: an industry founded by a mod from a file of its own is taken away on the replaying games too (0.9.8, #509 #510,
MPFEVER_INDBYCOMP).

2026-11-26, Marcel (host) and Anwender: the "Oil Rigs from 1950" mod (historical_oil_platforms) replaced the map's oil wells by
onshore oil fields at the start, built by its script on both games (street 58170 to its node 22034). Marcel bulldozed the one near
Amöneburg: the capture was the street, the node and the oil field (-nodes 1 -segments 1 -constructions 1); the replay
(removalPlan + engineReplay) removed the street with the engine's segment removal and added R.removedConstructions, which kept the
player-owned constructions and those whose file name holds "industr" (0.8.3, #230): not the mod's oil field. It stayed connected
to the removed node and Anwender's game crashed (assertion AreAllNodesEmpty, TransportNetworkSystem.cpp:635, "Entity: 22034", a
BaseNode). A construction is now an industry too when its component lists an industry (Construction.industries).
mpfever_refs.lua is run through lupa with a mocked game API (components as userdata, as in the game).
Run: python tests/test_oilfield509.py
"""
import os
import sys

try:
    import lupa.lua52 as lua52
except ImportError:
    print("lupa is not installed (pip install lupa): test skipped")
    sys.exit(0)

here = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "mod", "mpfever_1", "content")
L = lua52.LuaRuntime(unpack_returned_tuples=True)
L.execute(r'''
ENVV = {}
os = { getenv = function(k) return ENVV[k] end, clock = function() return 0 end }
W = {}
api = {
  type = { ComponentType = { CONSTRUCTION = "con", PLAYER_OWNED = "po", STATION_GROUP = "sg" } },
  engine = {
    entityExists = function(e) return W[e] ~= nil end,
    getComponent = function(e, ct) local c = W[e]; return c and c[ct] or nil end,
    system = { streetConnectorSystem = {
      getConstructionEntityForSubconstruction = function() return -1 end,
      getConstructionEntityForStation = function() return -1 end } },
  },
}
W[115000] = { con = {} }    -- the mod's onshore oil field: its own file, an industry in it
W[217835] = { con = {} }    -- a farm of the map, a file under industry/
W[500] = { con = {} }       -- a town building (nobody's, no industry)
W[600] = { con = {} }       -- nobody's asset, no industry
W[22034] = { node = {} }    -- the node at the end of the entrance street
''')


class Component:
    """A construction component as the game gives it: a userdata (here a Python object) with a file name and its industries."""
    def __init__(self, f, industries):
        self.fileName = f
        self.industries = industries


W = L.eval("W")
W[115000]["con"] = Component("historical_oil_platforms/onshore_oil_field.con", L.table_from([115001]))
W[217835]["con"] = Component("industry/farm/farm.con", L.table_from([217836]))
W[500]["con"] = Component("building/era_a/res_1_1x1_01.con", L.table_from([]))
W[600]["con"] = Component("asset/landmark/x.con", L.table_from([]))
R = L.execute(open(os.path.join(here, "mpfever_refs.lua"), encoding="utf-8").read())
L.globals().R = R
fails = []


def check(cond, what):
    print(("  ok    " if cond else "  FAIL  ") + what)
    if not cond:
        fails.append(what)


def removed(lst):
    t = L.execute("return function(l) local m = { { toRemove = {} } } for i = 1, #l do m[1].toRemove[i] = l[i] end"
                  " local o = R.removedConstructions(m) table.sort(o) return table.concat(o, ',') end")
    return t(L.table_from(lst))


check(removed([115000, 22034]) == "115000", "#509: the mod's oil field (its own file, an industry in it) removed with its street and node")
check(removed([217835]) == "217835", "#230: an industry under industry/: removed with it, as before")
check(removed([500]) == "", "a town building: left to every game's own removal, as before")
check(removed([600]) == "", "nobody's construction without an industry: as before")
L.execute("ENVV.MPFEVER_INDBYCOMP = '0'")
check(removed([115000]) == "", "MPFEVER_INDBYCOMP=0: by the file name only, the mod's oil field left out (as 0.9.7)")
check(removed([217835]) == "217835", "  the farm still found by its file name")
L.execute("ENVV.MPFEVER_INDBYCOMP = nil ENVV.MPFEVER_INDREMOVE = '0'")
check(removed([115000, 217835]) == "", "MPFEVER_INDREMOVE=0: no industry at all, as before 0.8.3")
L.execute("ENVV.MPFEVER_INDREMOVE = nil")
# a component whose industries cannot be read (another engine build): no error, no industry
W[600]["con"] = Component("asset/landmark/x.con", None)
check(removed([600]) == "", "an industries list that cannot be read: no error, not an industry")

print(f"\n{len(fails)} failure(s)" if fails else "\nall passed")
sys.exit(1 if fails else 0)
