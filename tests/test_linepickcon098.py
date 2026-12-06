"""Offline test (0.9.8, Discord Sebbe 2026-12-03): one company per player, the line tool may pick the tracks and quays of another
company's railway station or harbour (sharedGroupOf in mpfever_ui.script.lua, MPFEVER_LINEPICKCON).

The line tool lets a company pick only its own entities (entity_util.isOwnedByPlayerOrNotOwned); MPFever's wrapper lets it pick
another company's station too when that station is not private. The wrapper found the station group of a station, of its
construction, of its group and of a street with a stop on it, but not of the edges and nodes of a station's construction (a railway
station's tracks, a harbour's quays: no station object on them) nor of a module (a subconstruction): only the street stops of the
other companies could be picked.
  - an edge, a node or a subconstruction of a station's construction gives that construction's station group;
  - an edge of no construction (-1) or of a construction with no station (a depot) gives none;
  - a street with a stop on it is still found by its stop, a station group by itself (unchanged);
  - MPFEVER_LINEPICKCON=0: as before (the construction is not looked at).
Needs lupa. Run: python tests/test_linepickcon098.py
"""
import os, re, sys

try:
    import lupa.lua52 as lupa
except ImportError:
    print("lupa is not installed (pip install lupa): test skipped")
    sys.exit(0)

HERE = os.path.dirname(os.path.abspath(__file__))
src = open(os.path.join(HERE, "..", "mod", "mpfever_1", "content", "mpfever_ui.script.lua"), encoding="utf-8").read().replace("\r\n", "\n")
fails = []


def check(cond, name):
    print(("ok   " if cond else "FAIL ") + name)
    if not cond:
        fails.append(name)


m = re.search(r"^local function sharedGroupOf\(e\)\n.*?^end\n", src, re.S | re.M)
check(m is not None, "sharedGroupOf found")
check(m is not None and "sharedGroupOf(entity)" in src, "used by the line tool's pick (installShareSelect)")
if not m:
    sys.exit(1)

L = lupa.LuaRuntime(unpack_returned_tuples=True)
L.execute("""
ENV = {}
os = { getenv = function(k) return ENV[k] end }
CT = { BASE_EDGE = 1, STATION = 2, STATION_GROUP = 3, CONSTRUCTION = 4 }
-- 500: another company's station group, station 501, construction 510 (tracks 511 512, node 513, module 514)
-- 600: a street with a stop (station 601 of group 650); 700: a depot's construction (edge 701); 800: a lone street
COMP = {
  [500] = { [3] = {} }, [501] = { [2] = {} }, [601] = { [2] = {} }, [650] = { [3] = {} },
  [510] = { [4] = { stations = { 501 } } }, [700] = { [4] = { stations = {} } },
  [511] = { [1] = { objects = {} } }, [512] = { [1] = { objects = {} } }, [701] = { [1] = { objects = {} } },
  [800] = { [1] = { objects = {} } }, [600] = { [1] = { objects = { { 601 } } } },
}
GROUP = { [501] = 500, [601] = 650 }
CON = { edge = { [511] = 510, [512] = 510, [701] = 700 }, node = { [513] = 510 }, sub = { [514] = 510 } }
CALLS = 0
api = { type = { ComponentType = CT }, engine = {
  getComponent = function(e, ct) return COMP[e] and COMP[e][ct] or nil end,
  system = {
    stationGroupSystem = { getStationGroup = function(st) return GROUP[st] or -1 end },
    streetConnectorSystem = {
      getConstructionEntityForEdge = function(e) CALLS = CALLS + 1; return CON.edge[e] or -1 end,
      getConstructionEntityForNode = function(e) CALLS = CALLS + 1; return CON.node[e] or -1 end,
      getConstructionEntityForSubconstruction = function(e) CALLS = CALLS + 1; return CON.sub[e] or -1 end,
    } } } }
R = {}
local function comp(e, n) return api.engine.getComponent(e, CT[n]) end
function R.stationGroupOf(e)
  if type(e) ~= "number" or e < 0 then return nil end
  if comp(e, "STATION_GROUP") then return e end
  local st = comp(e, "STATION") and e or nil
  if not st then local c = comp(e, "CONSTRUCTION"); st = c and c.stations[1] or nil end
  if not st then return nil end
  local sg = api.engine.system.stationGroupSystem.getStationGroup(st)
  return (type(sg) == "number" and sg >= 0) and sg or nil
end
""")
L.execute(m.group(0).replace("local function sharedGroupOf", "function sharedGroupOf"))
g = L.globals()
sgo = g.sharedGroupOf

check(sgo(511) == 500 and sgo(512) == 500, "a track of another company's station: its construction's station group")
check(sgo(513) == 500, "a node of the station's construction: its station group")
check(sgo(514) == 500, "a module (subconstruction) of the station: its station group")
check(sgo(701) is None, "an edge of a depot's construction (no station): none")
check(sgo(800) is None, "a street of no construction: none")
g.CALLS = 0
check(sgo(600) == 650 and g.CALLS == 0, "a street with a stop: found by its stop, the construction not looked at")
check(sgo(500) == 500 and sgo(501) == 500 and sgo(510) == 500, "a station group, its station, its construction: unchanged")
g.ENV["MPFEVER_LINEPICKCON"] = "0"
check(sgo(511) is None and sgo(514) is None, "MPFEVER_LINEPICKCON=0: as before (tracks and modules give none)")

if fails:
    print("%d check(s) failed" % len(fails))
    sys.exit(1)
print("all checks passed")
