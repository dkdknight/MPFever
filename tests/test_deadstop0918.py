"""Offline test (0.9.18, #712): a demolished stop whose station group the game has taken away.

The game keeps the empty group of a demolished stop for 80 s, then takes it away and takes the stop out of every line (autotest
"deadstop", 2026-12-31: gone 80000 ms after the demolition). Chrissi edited such a line in that second: the order still named the
stop (skipped whole on every game), and the line window, which keeps the edited line until the order is applied, asked for the
carriers of the group: the game stopped (GetComponentDataIndex, StationGroup).
  - R.dropDeadStops (mpfever_refs.lua, MPFEVER_DEADSTOP): that stop is left out, the rest of the order is applied; a dead group
    that still exists, a living stop and a living stop missing here are left alone;
  - U.carriersGuard (mpfever_ui.script.lua, MPFEVER_LINEGUARD): no carrier for a group that is no more, the engine is not asked.
Needs lupa (pip install lupa). Run: python tests/test_deadstop0918.py
"""
import os, re, sys

try:
    import lupa.lua52 as lupa
except ImportError:
    print("lupa is not installed (pip install lupa): test skipped")
    sys.exit(0)

HERE = os.path.dirname(os.path.abspath(__file__))
CONTENT = os.path.join(HERE, "..", "mod", "mpfever_1", "content")
rd = lambda n: open(os.path.join(CONTENT, n), encoding="utf-8").read().replace("\r\n", "\n")
fails = []


def check(cond, name, got=""):
    print(("ok   " if cond else "FAIL ") + name + (f" ({got})" if got != "" and not cond else ""))
    if not cond:
        fails.append(name)


L = lupa.LuaRuntime(unpack_returned_tuples=True)
L.execute(r'''
ENV = {}
os.getenv = function(k) return ENV[k] end
SG = { [100] = { stations = { 200 } }, [101] = { stations = {} }, [102] = { stations = {} } }
LINES = { [600] = {} }
api = {
  type = { ComponentType = setmetatable({}, { __index = function(_, k) return k end }) },
  engine = {
    entityExists = function(e) return (SG[e] or LINES[e]) ~= nil end,
    getComponent = function(e, ct)
      if ct == "STATION_GROUP" then return SG[e] end
      if ct == "LINE" then return LINES[e] end
      return nil
    end,
    system = { stationGroupSystem = { getStationGroup = function() return -1 end } },
    util = { getPlayer = function() return 1 end },
  },
}''')
L.globals().R = L.execute(rd("mpfever_refs.lua"))
L.execute('''
-- the order as it is sent: a living stop, a demolished one whose group still stands (101), one whose group ends on the way (102)
function ORDER(fn)
  local line = { stops = { { stationGroup = 100, n = 1 }, { stationGroup = 101, n = 2 }, { stationGroup = 102, n = 3 } } }
  local m = fn == "makeLineCreateCmd" and { n = 4, [1] = "x", [2] = {}, [3] = 1, [4] = line } or { n = 2, [1] = 600, [2] = line }
  R.translateOut(fn, m, {})
  return m, line
end
function GO(fn)
  SG[102] = { stations = {} }
  local m, line = ORDER(fn)
  SG[102] = nil
  local n = R.dropDeadStops(fn, m, {})
  local left = {}
  for _, s in ipairs(line.stops) do left[#left + 1] = s.n end
  return n, table.concat(left, ","), #R.translateIn(m, {})
end''')
for fn in ("makeLineUpdateCmd", "makeLineCreateCmd"):
    n, left, miss = L.eval(f"GO('{fn}')")
    check(n == 1 and left == "1,2", fn + ": the stop whose group is gone is left out, the others stay", (n, left))
    check(miss == 0, "  nothing missing any more: the order is applied", miss)
L.execute("ENV.MPFEVER_DEADSTOP = '0'")
n, left, miss = L.eval("GO('makeLineUpdateCmd')")
check(n == 0 and miss == 1, "MPFEVER_DEADSTOP=0: the whole order is skipped (the bug)", (n, miss))
L.execute("ENV = {}")
n = L.eval('''(function() local m = { n = 2, [1] = 600, [2] = { stops = { { stationGroup = { __ref = true, k = "sg", id = 999, st = { k = "station", id = 5, edge = { k = "edge", id = 1 } } } } } } }
  return R.dropDeadStops("makeLineUpdateCmd", m, {}) end)()''')
check(n == 0, "a living stop this game does not find: still said missing (a real difference between the games)")
check(L.eval('R.dropDeadStops("makeVehicleSellCmd", { n = 1, [1] = 5 }, {})') == 0, "another command: not concerned")
bridge = rd("mpfever_bridge.script.lua")
check(bridge.index("pcall(R.dropDeadStops, a.fn, a.args, bind or {})") < bridge.index("pcall(R.translateIn, a.args or {}, bind or {})"), "done before the references are looked up")

ui = rd("mpfever_ui.script.lua")
m = re.search(r"^U\.carriersGuard = function\(orig, exists, say\)\n.*?^end\n", ui, re.S | re.M)
check(m is not None, "U.carriersGuard found")
L.execute("U = {}\n" + m.group(0) + '''
ASKED, SAID = 0, 0
G1 = U.carriersGuard(function(sg, a, b) ASKED = ASKED + 1; return { { sg, a, b }, {} } end, function(e) return SG[e] ~= nil end, function() SAID = SAID + 1 end)''')
check(L.eval("#G1(102, -1, -1)[1]") == 0 and L.eval("#G1(102, -1, -1)[2]") == 0 and L.eval("ASKED") == 0, "a group that is no more: no carrier, no mode, the engine is not asked")
check(L.eval("(function() for _ = 1, 9 do G1(102, 0, 0) end return SAID end)()") == 3, "  said three times at most")
check(L.eval("table.concat(G1(100, 2, 3)[1], ',')") == "100,2,3" and L.eval("ASKED") == 1, "a group that exists: the engine's answer, its arguments kept")
i = ui.index("local okCg, errCg = pcall(function()")
check('os.getenv("MPFEVER_LINEGUARD") == "0" then return end' in ui[i:i + 200], "MPFEVER_LINEGUARD=0: not put in place")

print(f"\n{len(fails)} failure(s)" if fails else "\nall passed")
sys.exit(1 if fails else 0)
