"""What the entities of a kept drift's ring are: ids_<check>.txt (0.9.13, #150's remaining cases), without a game.

drift_<check>_ops.txt names an entity by its number and the engine's system that made or removed it; the game scripts' ones
come as "-" with a caller's address ("872063 +318702 - ec4049"), and "an entity on one game only" told nothing. At the dump the
mod now writes, for the entities of the ring's last steps, what each one is (components, name, construction file, model, line,
place) with its last operations. Checked here, with a made-up engine:
  - SDUMP.idsOf: the entities made outside the systems ("-") first, then the game scripts', of the whole ring (the first step
    that differed was 1650 steps before the ring's end on 2026-12-23), then the systems' own of the last N steps; the count
    capped; a command's line ("c28 script -") is no entity;
  - SDUMP.idLine: gone / components / name, file, place, model, line; an engine call that fails costs that field only;
  - SDUMP.idsPoll: waits for the native module's file to be whole (the same size at two looks), reads its end only, gives up
    after 30 s; SDUMP.idsWrite's file and log line;
  - asked for when a drift is kept, polled from the script's update, MPFEVER_IDS=0: nothing; the reports take ids_*.txt.
Run: python tests/test_driftids0913.py
"""
import os
import re
import sys

import lupa

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(HERE, "..")
failures = []


def read(*parts):
    with open(os.path.join(ROOT, *parts), encoding="utf-8-sig") as f:
        return f.read().replace("\r\n", "\n")


def check(what, cond):
    print(("  ok    " if cond else "  FAIL  ") + what)
    if not cond:
        failures.append(what)


bridge = read("mod", "mpfever_1", "content", "mpfever_bridge.script.lua")
reporter = read("launcher", "Reporter.cs")


def fn(name):
    m = re.search(r"^function SDUMP\." + name + r"\(.*?^end\n", bridge, re.S | re.M)
    check("SDUMP." + name + " is there", m is not None)
    return m.group(0) if m else ""


comps = re.search(r"^SDUMP\.IDCOMPS = \{.*?\}\n", bridge, re.S | re.M)
check("SDUMP.IDCOMPS is there", comps is not None)
src = (comps.group(0) if comps else "") + fn("idsOf") + fn("idLine") + fn("idsWrite") + fn("idsPoll")
if failures:
    sys.exit(1)

PRE = r"""
FILES, ENV, LOG, CLOCK = {}, {}, {}, 0
os = { getenv = function(k) return ENV[k] end, clock = function() return CLOCK end }
BS, NL = "\\", "\n"
READS = {}
local function open(path, mode)
	if mode == "rb" then
		local data = FILES[path]
		if data == nil then return nil end
		local at = 0
		return { read = function() READS[#READS + 1] = at; return data:sub(at + 1) end, close = function() end,
			seek = function(self, whence, off) if whence == "end" then at = #data else at = off or 0 end return at end }
	end
	local buf = {}
	return { write = function(self, ...) for _, x in ipairs({ ... }) do buf[#buf + 1] = tostring(x) end end,
		close = function() FILES[path] = table.concat(buf) end }
end
C = { DIR = "d", IO = { open = open } }
SDUMP = {}
function log(s) LOG[#LOG + 1] = s end
function gameTime() return 174733000 end
R = { matPos = function(t) return { x = t[1], y = t[2] } end }
ENT = {
	[318702] = { SIM_PERSON = { targetOrAtEntity = 4411 }, SIM_ENTITY_MOVING = {} },
	[99368] = { ANIMAL = {}, MODEL_INSTANCE_LIST = { fatInstances = { { modelId = 7 } } } },
	[194753] = { TRANSPORT_VEHICLE = { line = 500 }, NAME = { name = "Bus 12" }, PLAYER_OWNED = { player = 3 } },
	[500] = { LINE = {}, NAME = { name = "Line \"A\"" } },
	[7000] = { CONSTRUCTION = { fileName = "industry/farm.con", transf = { 1200.4, -300.6 } }, TOWN_BUILDING = { town = 9 } },
	[8000] = { CONSTRUCTION = { fileName = "broken.con" } },
	[9000] = {},
}
api = { type = { ComponentType = setmetatable({}, { __index = function(t, k) if k == "RAILROAD_CROSSING" then return nil end return k end }) },
	engine = { entityExists = function(id) return ENT[id] ~= nil end,
		getComponent = function(id, ct) if ct == "STOCK_LIST" then error("no such component") end return ENT[id] and ENT[id][ct] end },
	res = { modelRep = { getName = function(m) return "animal/deer.mdl" end } } }
"""
lua = lupa.LuaRuntime(unpack_returned_tuples=True)
lua.execute(PRE + src)

OPS = "\n".join([
    "872063 +249298 - 4ffa34a",                               # an old step, outside the systems: kept
    "873000 +1 LandVehicleMoveSystem.ecs 4ffa34a",            # an old step, a system's own: outside the last 3
    "873708 +99368 AnimalMoveSystem.ecs 4ffa34a",
    "873709 -194753 LandVehicleMoveSystem.ecs 4ffa55c",
    "873709 +7000 GameScriptSystem.ecs 12ab",
    "873710 c28 script -",
    "873710 +318702 - ec4049",
    "873710 +194753 AnimalMoveSystem.ecs 4ffa34a",
    "873710 -55 PersonMoveSystem.ecs 4ffa55c",
    "873710 +8000 StockListSystem.ecs 1",
    "873710 +9000 StockListSystem.ecs 1",
]) + "\n"
lua.globals().OPS = OPS
ids = lua.eval("(function() local l, all, steps = SDUMP.idsOf(OPS, 3, 100) local o = {} for i, e in ipairs(l) do o[i] = e.id end return table.concat(o, ' ') .. ' | ' .. all .. ' | ' .. steps end)()")
check("idsOf: '-' of the whole ring, the game scripts', then the systems' own of the last 3 steps (%s)" % ids,
      ids == "318702 249298 7000 55 8000 9000 194753 99368 | 8 | 3")
check("  capped (the first ones stay)", lua.eval("(function() local l = SDUMP.idsOf(OPS, 3, 2) return l[1].id .. ' ' .. l[2].id .. ' ' .. #l end)()") == "318702 249298 2")
check("  an entity's last operations kept with it, the latest first",
      lua.eval("(function() local l = SDUMP.idsOf(OPS, 3, 100) for _, e in ipairs(l) do if e.id == 194753 then return table.concat(e.ops, ' ') end end end)()")
      == "873710+AnimalMoveSystem.ecs 873709-LandVehicleMoveSystem.ecs")

line = lua.eval("SDUMP.idLine")
check("idLine: a person (%s)" % line(318702), line(318702) == "SIM_PERSON,SIM_ENTITY_MOVING ; person at 4411")
check("  an animal with its model", line(99368) == "ANIMAL,MODEL_INSTANCE_LIST ; model animal/deer.mdl")
check("  a vehicle: name, line with its name, owner (%s)" % line(194753),
      line(194753) == 'TRANSPORT_VEHICLE,PLAYER_OWNED,NAME ; name "Bus 12" ; line 500 "Line \\"A\\"" ; owner 3')
check("  a construction: file and place, the town of a town building (%s)" % line(7000),
      line(7000) == "TOWN_BUILDING,CONSTRUCTION ; file industry/farm.con ; at 1200,-301 ; town 9")
check("  a field the engine fails on is left out, the rest stays", line(8000) == "CONSTRUCTION ; file broken.con")
check("  an entity removed since: gone; one with none of the components looked at: said",
      line(55) == "gone" and line(9000) == "(none of the components looked at)")

# idsPoll: the file whole, its end only
lua.execute("ENV.MPFEVER_IDSTAIL = '200' SDUMP.idsPending = { n = 23, t0 = 0, size = -1 }")
poll = lua.eval("function(k) for i = 1, k do SDUMP.idsPoll() end end")
poll(20)
check("idsPoll: nothing while the native module's file is not there", lua.eval("SDUMP.idsPending ~= nil and FILES['d\\\\ids_23.txt'] == nil"))
lua.globals().HALF = OPS[:120]
lua.execute("FILES['d\\\\drift_23_ops.txt'] = HALF")
poll(5)
lua.execute("FILES['d\\\\drift_23_ops.txt'] = OPS")
poll(5)
check("  nor while its size still changes", lua.eval("SDUMP.idsPending ~= nil and FILES['d\\\\ids_23.txt'] == nil"))
poll(5)
out = lua.eval("FILES['d\\\\ids_23.txt']")
check("  written once the size held (looked at one update in five)", out is not None and lua.eval("SDUMP.idsPending == nil"))
out = out or ""
check("  its first line: the check, the game time, the counts",
      out.startswith("ids of check 23 read at t = 174733000: "))
check("  the file's end only was read (MPFEVER_IDSTAIL), the line cut in the middle dropped",
      lua.eval("READS[#READS]") == len(OPS) - 200 and "\n318702 = SIM_PERSON,SIM_ENTITY_MOVING ; person at 4411 ; ops 873710+-\n" in out
      and not re.search(r"^1 = ", out, re.M))
check("  the log says how many and how long", "entities named in ids_23.txt in" in lua.eval("LOG[#LOG]"))
lua.execute("SDUMP.idsPending = { n = 24, t0 = 0, size = -1 } CLOCK = 31")
poll(5)
check("  given up after 30 s", lua.eval("SDUMP.idsPending == nil and FILES['d\\\\ids_24.txt'] == nil"))

# --- wired
kd = bridge[bridge.index("function SDUMP.keepDrift(n, dump)"):]
kd = kd[:kd.index("\nend\n")]
check("asked for when a drift is kept (MPFEVER_IDS=0: not)",
      'if os.getenv("MPFEVER_IDS") ~= "0" then SDUMP.idsPending = { n = n, t0 = os.clock(), size = -1 } end' in kd)
check("polled from the script's update, one test when nothing is pending",
      "if not C.ACTIVE then return end\n\tif SDUMP.idsPending then pcall(SDUMP.idsPoll) end\n" in bridge)
check("nothing of the game is changed: read calls only",
      not re.search(r"api\.cmd|setComponent|sendCommand", src))
check("the reports take ids_<check>.txt (kept whole like the other drift files, and from an earlier session)",
      reporter.count('n.StartsWith("ids_")') == 2)

print()
if failures:
    print("%d FAILED" % len(failures))
    sys.exit(1)
print("drift ids: all passed")
