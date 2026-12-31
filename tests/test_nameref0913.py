"""Offline test: what a name or a colour is put on travels as what it is, not as its id (0.9.13, #646; R.describeAny in
mpfever_refs.lua, MPFEVER_NAMEREF).

#646 (Bryvi and zombified, 2026-12-20 20:06:36). The host placed a cargo stop by a road (Bryvi:120, t=371400) and the game script
of the Organic Towns mod named its new station group: makeEntitySetNameCmd(85893, "Naabplatz"), shipped as Bryvi:122 with
{ k = "any", id = 85893 }. The games had numbered their new things differently since the first build after the load (the
launcher's "buildIds" differed at every check), so the group had another id on zombified's game: "DESYNC unresolved: any#85893",
"build not reproduced", resynchronisation #4 for a name.
  - a station group goes as "sg" with its first station (the ends and side of its road segment, or its construction);
  - a station, a depot and a construction are described too; a line, a vehicle, a town keep { k = "any", id };
  - a group whose station cannot be described keeps its id (nothing worse than before);
  - R.translateOut uses it for the "any" arguments only (makeEntitySetNameCmd, makeEntitySetColorCmd), after the creation keys;
  - the other game finds the group by that description although the id is another one there (R.resolve, "sg");
  - MPFEVER_NAMEREF=0: by the id alone, as before.
Needs lupa. Run: python tests/test_nameref0913.py
"""
import os
import sys

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
refs = open(os.path.join(ROOT, "mod", "mpfever_1", "content", "mpfever_refs.lua"), encoding="utf-8").read().replace("\r\n", "\n")
fails = []


def check(cond, name, got=""):
    print(("ok   " if cond else "FAIL ") + name + (f" ({got})" if got != "" and not cond else ""))
    if not cond:
        fails.append(name)


a = refs.index("function R.describeAny(e)")
blk = refs[a:refs.index("\treturn nil\nend\n", refs.index('if comp(e, "CONSTRUCTION") then return describeCon(e) end', a)) + len("\treturn nil\nend\n")]
check('os.getenv("MPFEVER_NAMEREF") == "0"' in blk, "the switch MPFEVER_NAMEREF=0 (as before)")
check('or (kind == "any" and R.describeAny(e)) or describe(kind, e)' in refs, "R.translateOut describes the \"any\" arguments")
i = refs.index("function R.translateOut(fn, margs, rev)")
check(refs.index("if rev[e] and R.keyNames(rev[e], kind, e) then return", i) < refs.index("R.describeAny(e)", i), "a line's or a vehicle's creation key still comes first")
check('makeEntitySetNameCmd = { [1] = "any" }' in refs and 'makeEntitySetColorCmd = { [1] = "any" }' in refs, "names and colours are the \"any\" arguments")
# the resolver of a station group: its station first, then the id only if it is a group here
r0 = refs.index('if k == "sg" then', refs.index("resolve = function(r, bind)"))
rblk = refs[r0:refs.index('if k == "player" then', r0)]
check("getStationGroup(st)" in rblk and 'comp(r.id, "STATION_GROUP") and r.id or nil' in rblk, "R.resolve finds a group by its station, else by an id that is a group here")
try:
    import lupa.lua52 as lupa
except ImportError:
    lupa = None
    print("lupa is not installed: the Lua part skipped")
if lupa:
    def runtime(env=None):
        L = lupa.LuaRuntime(unpack_returned_tuples=True)
        L.execute('''
        ENV = {}
        os.getenv = function(k) return ENV[k] end
        R = {}
        -- the host's game: group 85893 of the stop 85890 on segment 82158; a rail station's group 500 (station 501 of
        -- construction 502); a depot 600 of construction 601; a group 700 whose station is unknown; a line 800; a town 900
        KIND = { [85893] = "STATION_GROUP", [85890] = "STATION", [500] = "STATION_GROUP", [501] = "STATION", [502] = "CONSTRUCTION",
          [600] = "VEHICLE_DEPOT", [601] = "CONSTRUCTION", [700] = "STATION_GROUP", [800] = "LINE", [900] = "TOWN" }
        function comp(e, name) return KIND[e] == name and {} or nil end
        function describeCon(e) return KIND[e] == "CONSTRUCTION" and { k = "con", id = e, f = "station/rail/x.con", p = { x = 10, y = 20, z = 0 } } or nil end
        function describe(kind, e)
          if kind == "sg" then
            local first = ({ [85893] = 85890, [500] = 501 })[e]
            return { k = "sg", id = e, st = first and describe("station", first) or { k = "station", id = -1 } }
          elseif kind == "station" then
            if e == 85890 then return { k = "station", id = e, edge = { k = "edge", id = 82158, p0 = { x = 1170, y = 530, z = 1 }, p1 = { x = 1190, y = 540, z = 1 } }, side = 0 } end
            if e == 501 then return { k = "station", id = e, con = describeCon(502), i = 1 } end
            return { k = "station", id = e }
          elseif kind == "depot" then
            if e == 600 then return { k = "depot", id = e, con = describeCon(601), i = 1 } end
            return { k = "depot", id = e }
          end
          return { k = kind, id = e }
        end
        ''' + blk)
        if env:
            L.execute('ENV.MPFEVER_NAMEREF = "0"')
        return L

    L = runtime()
    d = L.eval("R.describeAny(85893)")
    check(d is not None and d["k"] == "sg" and d["id"] == 85893 and d["st"]["edge"]["id"] == 82158 and d["st"]["side"] == 0,
          "Bryvi's stop group 85893 goes as \"sg\" with its road segment's ends and side")
    d = L.eval("R.describeAny(500)")
    check(d is not None and d["k"] == "sg" and d["st"]["con"]["f"] == "station/rail/x.con" and d["st"]["i"] == 1, "a rail station's group: its construction and rank")
    d = L.eval("R.describeAny(85890)")
    check(d is not None and d["k"] == "station" and d["edge"] is not None, "a station by itself")
    d = L.eval("R.describeAny(600)")
    check(d is not None and d["k"] == "depot" and d["con"]["id"] == 601, "a depot: its construction")
    d = L.eval("R.describeAny(502)")
    check(d is not None and d["k"] == "con" and d["p"]["x"] == 10, "a construction: file and place")
    check(L.eval("R.describeAny(700)") is None, "a group whose station is not known keeps its id")
    check(L.eval("R.describeAny(800)") is None and L.eval("R.describeAny(900)") is None, "a line, a town: the id (or the creation key), as before")
    check(L.eval("R.describeAny(-1)") is None and L.eval("R.describeAny('x')") is None, "no entity: nothing")
    L = runtime("0")
    check(L.eval("R.describeAny(85893)") is None and L.eval("R.describeAny(600)") is None, "MPFEVER_NAMEREF=0: by the id alone, as before")

    # the other game: the same stop is edge object 91002 of segment 90500, its group 91010; id 85893 is nothing there
    a2 = refs.index('\tif k == "station" then\n\t\tif r.con then', refs.index("resolve = function(r, bind)"))
    b2 = refs.index('\tif k == "player" then', a2)
    L = lupa.LuaRuntime(unpack_returned_tuples=True)
    L.execute('''
    api = { engine = { system = { stationGroupSystem = { getStationGroup = function(st) return st == 91002 and 91010 or -1 end } } } }
    function comp(e, name)
      if name == "BASE_EDGE" and e == 90500 then return { objects = { { 91002, 0 } } } end
      if name == "STATION_GROUP" and e == 91010 then return {} end
      return nil
    end
    function resolveEdge(r) return (r.p0 and r.p0.x == 1170) and 90500 or nil end
    function resolveCon() return nil end
    function resolve(r, bind)
      local k = r.k
    ''' + refs[a2:b2] + '''
      return nil
    end
    ''')
    got = L.eval('resolve({ k = "sg", id = 85893, st = { k = "station", id = 85890, edge = { k = "edge", id = 82158, p0 = { x = 1170 }, p1 = { x = 1190 } }, side = 0 } })')
    check(got == 91010, "zombified's game finds the group (91010 there) by the stop's road segment", got)
    got = L.eval('resolve({ k = "sg", id = 85893, st = { k = "station", id = 85890, edge = { k = "edge", id = 1, p0 = { x = 5 }, p1 = { x = 6 } }, side = 0 } })')
    check(got is None, "a stop that is not there: still unresolved (the games differ)", got)
print(f"\n{len(fails)} failure(s)" if fails else "\nall passed")
sys.exit(1 if fails else 0)
