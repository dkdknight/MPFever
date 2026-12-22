"""Offline test of the vehicles' dump kept at a drift (0.9.12, #657, SDUMP.vehicles / SDUMP.vehicleLine).

#657 (CF and Domenik, 0.9.11, 111 mods): three reloads for "vehicles" (the same 42 vehicles, another digest) and no file of
either report said which vehicle or which value had parted: the dumps name a vehicle by its line only, and the last ones kept
were those of the check after the reload, alike on both games. Now, when a drift is kept (the first forced check of a run, the
same check on every game, before the reload):
  - vdump_drift_<check % 8>.txt holds one line per vehicle, sorted by entity: entity | name | line | onboard | its state's
    fields | its whole MOVE_PATH.dyn with the hash of that text (what the check's part "vehicles" hashes), "depot" without one;
  - the check's number is on the first line and picks the file: the check after the reload does not overwrite the drift's;
  - two games whose vehicle differs by one value give files that differ on that vehicle's line only;
  - at most MPFEVER_VDUMPMAX vehicles, a line at most 900 characters, a field the game does not have is left out;
  - MPFEVER_VDUMP=0: nothing written; the launcher's report keeps vdump_drift* as the other drift files (Reporter.cs).
Needs lupa (pip install lupa). Run: python tests/test_vdump0912.py
"""
import os, sys

try:
    import lupa.lua52 as lupa
except ImportError:
    print("lupa is not installed (pip install lupa): test skipped")
    sys.exit(0)

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(HERE, "..")
fails = []


def check(cond, name):
    print(("ok   " if cond else "FAIL ") + name)
    if not cond:
        fails.append(name)


bridge = open(os.path.join(ROOT, "mod", "mpfever_1", "content", "mpfever_bridge.script.lua"), encoding="utf-8").read().replace("\r\n", "\n")
i = bridge.find("SDUMP.VFIELDS = {")
j = bridge.find("\nend\n", bridge.find("function SDUMP.vehicles(n)", i)) + 5
check(i > 0 and j > i, "SDUMP.vehicles found")
code = bridge[i:j]
check("pcall(SDUMP.keepDrift, SDUMP.driftN, dump)\n\t\t\tpcall(SDUMP.vehicles, SDUMP.driftN)" in bridge,
      "written when a drift is kept, the same check as sdump_drift")


def runtime(env=None, speed=12.5, n=3):
    L = lupa.LuaRuntime(unpack_returned_tuples=True)
    L.execute('''
    SDUMP = {}; C = { DIR = "dir" }; R = {}; LOG = {}; ENV = {}; FILES = {}
    BS = "/"; NL = "\\n"
    os.getenv = function(k) return ENV[k] end
    function log(s) LOG[#LOG + 1] = s end
    function gameTime() return 23680400 end
    C.IO = { open = function(path, mode)
      local buf = {}
      return { write = function(self, ...) for _, x in ipairs({ ... }) do buf[#buf + 1] = x end end,
               close = function() FILES[path] = table.concat(buf) end }
    end }
    C.dump = function(v)
      local keys = {}
      for k in pairs(v) do keys[#keys + 1] = k end
      table.sort(keys)
      local out = {}
      for _, k in ipairs(keys) do out[#out + 1] = k .. " = " .. tostring(v[k]) end
      return "{\\n  " .. table.concat(out, ",\\n  ") .. "\\n}"
    end
    C.hashStr = function(h, s) for i = 1, #s do h = (h * 31 + s:byte(i)) %% 4294967296 end return h end
    NAMES = { [501] = "Bus 1", [502] = "Bus 2", [503] = "Train 7", [900] = "Line A" }
    R.nameOf = function(e) return NAMES[e] or "?" end
    VEH = {}
    for i = 1, %d do VEH[i] = 504 - i end      -- (not sorted, as the engine may give them)
    R.entitiesWith = function(c) return VEH end
    -- a vehicle's component: reading a field this game does not have throws, as a userdata does
    local function tv(t) return setmetatable({}, { __index = function(_, k) if t[k] == nil and k == "daysInDepot" then error("no field") end return t[k] end }) end
    TV = { [501] = tv({ line = 900, state = 2, stopIndex = 3, userStopped = false, doorsOpen = true, timeUntilDeparture = 1.25, carrier = {} }),
           [502] = tv({ line = 900, state = 1, stopIndex = 0, userStopped = false, doorsOpen = false, timeUntilDeparture = 0 }),
           [503] = tv({ line = -1, state = 0, userStopped = true, depot = 77 }) }
    MP = { [501] = { dyn = { pathPos = 4, speed = %s, brakeDecel = 0 } }, [502] = { dyn = { pathPos = 9, speed = 3, brakeDecel = 0 } } }
    api = { type = { ComponentType = { TRANSPORT_VEHICLE = 1, MOVE_PATH = 2, NAME = 3 } },
      engine = { getComponent = function(e, t)
          if t == 1 then return TV[e] end
          if t == 2 then return MP[e] end
          if t == 3 then return NAMES[e] and { name = NAMES[e] } or nil end
        end,
        system = { simEntityAtVehicleSystem = { getVehicle2Cargo2SimEntitesMap = function() return { [501] = { [1] = { 1, 2, 3 }, [2] = { 4 } } } end } } } }
    ''' % (n, repr(speed)))
    for k, v in (env or {}).items():
        L.execute('ENV["%s"] = "%s"' % (k, v))
    L.execute(code)
    return L


L = runtime()
L.execute("SDUMP.vehicles(430)")
text = L.eval('FILES["dir/vdump_drift_6.txt"]')
check(text is not None, "check 430 written to vdump_drift_6.txt (430 % 8)")
lines = (text or "").split("\n")
check(lines[0] == "t = 23680400 check 430 vehicles 3", "first line: game time, check, count: " + lines[0])
check([l.split(" | ")[0] for l in lines[1:4]] == ["501", "502", "503"], "one line per vehicle, sorted by entity")
check(lines[1].startswith("501 | Bus 1 | line Line A | onboard 4 | state=2 stopIndex=3 userStopped=false doorsOpen=true timeUntilDeparture=1.25 | { "),
      "entity, name, line, cargo on board, state fields (a table field left out): " + lines[1][:110])
check("pathPos = 4" in lines[1] and "speed = 12.5" in lines[1] and " #" in lines[1] and "\n" not in lines[1], "its whole place on the path on one line, with its hash")
check(lines[3].startswith("503 | Train 7 | line - | onboard 0 | state=0 userStopped=true depot=77 | depot"), "a vehicle in a depot: " + lines[3])
check("daysInDepot" not in text, "a field this game does not have: left out, no error")
check("3 vehicle(s) written to vdump_drift_6.txt" in L.eval("LOG[1]"), "said in the log with its cost: " + L.eval("LOG[1]"))

# another game whose bus 501 has another speed: its line only differs
L2 = runtime(speed=12.75)
L2.execute("SDUMP.vehicles(430)")
other = L2.eval('FILES["dir/vdump_drift_6.txt"]').split("\n")
diff = [k for k in range(len(lines)) if lines[k] != other[k]]
check(diff == [1], "two games apart by one value of one vehicle: that vehicle's line only differs")
check(lines[1].split(" #")[-1] != other[1].split(" #")[-1], "and its hash differs")

# the check after the reload takes another file
L.execute("SDUMP.vehicles(431)")
check(L.eval('FILES["dir/vdump_drift_7.txt"] ~= nil') and L.eval('FILES["dir/vdump_drift_6.txt"]') == text,
      "the next check (after the reload) does not overwrite the drift's file")

L = runtime({"MPFEVER_VDUMPMAX": "2"})
L.execute("SDUMP.vehicles(8)")
t2 = L.eval('FILES["dir/vdump_drift_0.txt"]').split("\n")
check(t2[0].endswith("vehicles 3") and t2[3] == "(1 more vehicle(s) not written: MPFEVER_VDUMPMAX)", "MPFEVER_VDUMPMAX=2: two written, the rest counted")
L = runtime()
L.execute('MP[501].dyn.long = string.rep("x", 5000); SDUMP.vehicles(1)')
check(max(len(l) for l in L.eval('FILES["dir/vdump_drift_1.txt"]').split("\n")) <= 900, "a line is at most 900 characters")
L = runtime({"MPFEVER_VDUMP": "0"})
L.execute("SDUMP.vehicles(430)")
check(L.eval("next(FILES) == nil and #LOG == 0"), "MPFEVER_VDUMP=0: nothing written")
L = runtime()
L.execute("SDUMP.vehicles(nil)")
check(L.eval("next(FILES) == nil"), "no check number: nothing written")

rep = open(os.path.join(ROOT, "launcher", "Reporter.cs"), encoding="utf-8").read()
check(rep.count('n.StartsWith("vdump_drift")') == 2, "Reporter: vdump_drift* kept as a drift dump and taken from an earlier session")

print(f"\n{len(fails)} failure(s)" if fails else "\nall passed")
sys.exit(1 if fails else 0)
