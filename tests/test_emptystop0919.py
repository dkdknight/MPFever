"""Offline test (0.9.19, #719): a line's stop sent while its station group was empty, applied once the group has a station.

Damian's session, 2027-01-01 21:04:39: a stop was demolished (its group stays empty for 80 s, the lines that hold it get station -1,
terminal -1), a terminal was built there and took the group over, and a line sent in between was applied after: the engine stopped
every game ("LineSystem.cpp:844, Some stop has not empty stations and no terminal index"), and again after the load, the order being
in the savegame. Seen in game with the autotest "emptystop" (PC2, 2027-01-01): with MPFEVER_EMPTYSTOP=0 both games stop; the game
itself writes station 0, terminal 0 in the lines that hold the group when the new stop takes it over.
  - R.fillEmptyStops (mpfever_refs.lua, MPFEVER_EMPTYSTOP): such a stop takes station 0, terminal 0; a stop whose group is still
    empty, a stop with its station and terminal, and another command are left alone.
Needs lupa (pip install lupa). Run: python tests/test_emptystop0919.py
"""
import os, sys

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
SG = { [100] = { stations = { 200 } }, [101] = { stations = {} }, [102] = { stations = { 201, 202 } } }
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
-- sent while group 101 is empty; `later`: its stations when the order is applied
function GO(fn, later)
  SG[101] = { stations = {} }
  local line = { stops = {
    { stationGroup = 100, station = 0, terminal = 3 },
    { stationGroup = 101, station = -1, terminal = -1 },
    { stationGroup = 102, station = 1, terminal = 2 } } }
  local m = fn == "makeLineCreateCmd" and { n = 4, [1] = "x", [2] = {}, [3] = 1, [4] = line } or { n = 2, [1] = 600, [2] = line }
  R.translateOut(fn, m, {})
  SG[101] = { stations = later }
  local early = R.fillEmptyStops(fn, m)
  local missing = #R.translateIn(m, {})
  local n = R.fillEmptyStops(fn, m)
  local t = {}
  for _, s in ipairs(line.stops) do t[#t + 1] = s.station .. "/" .. s.terminal end
  return n, table.concat(t, " "), missing, early
end''')
for fn in ("makeLineCreateCmd", "makeLineUpdateCmd"):
    n, got, miss, early = L.eval(f"GO('{fn}', {{ 300 }})")
    check(n == 1 and got == "0/3 0/0 1/2" and miss == 0, fn + ": the group has a station now: the stop takes its first station and terminal, the others stay", (n, got, miss))
    check(early == 0, "  nothing before the references are found (the group is not known yet)", early)
    n, got, miss, _ = L.eval(f"GO('{fn}', {{}})")
    check(n == 0 and got == "0/3 -1/-1 1/2", "  the group is still empty: -1 stays, what the engine takes", (n, got))
L.execute("ENV.MPFEVER_EMPTYSTOP = '0'")
n, got, _, _ = L.eval("GO('makeLineCreateCmd', { 300 })")
check(n == 0 and got == "0/3 -1/-1 1/2", "MPFEVER_EMPTYSTOP=0: sent as it is (the bug)", (n, got))
L.execute("ENV = {}")
check(L.eval('(function() local s = { stationGroup = 102, station = 1, terminal = -1 }; R.fillEmptyStops("makeLineUpdateCmd", { n = 2, [1] = 600, [2] = { stops = { s } } }); return s.station .. "/" .. s.terminal end)()') == "1/0",
      "a station without its terminal: the station is kept")
check(L.eval('R.fillEmptyStops("makeLineUpdateCmd", { n = 2, [1] = 600, [2] = { stops = { { stationGroup = -999999999, station = -1, terminal = -1 }, { stationGroup = 600, station = -1, terminal = -1 } } } })') == 0,
      "a group that is missing here, or something else: left alone")
check(L.eval('R.fillEmptyStops("makeVehicleSellCmd", { n = 1, [1] = 5 })') == 0 and L.eval('R.fillEmptyStops("makeLineUpdateCmd", nil)') == 0, "another command, or no content: not concerned")

bridge = rd("mpfever_bridge.script.lua")
i = bridge.index("local function executeActionOnce(")
a, b, c = (bridge.index(x, i) for x in ("pcall(R.translateIn, a.args or {}, bind or {})", "pcall(R.fillEmptyStops, a.fn, a.args)", "buildCommand(a.fn, C.ser(a.args or {})"))
check(a < b < c, "done once the references are found, before the command is made (every action goes this way, one read from a savegame too)")

print(f"\n{len(fails)} failure(s)" if fails else "\nall passed")
sys.exit(1 if fails else 0)
