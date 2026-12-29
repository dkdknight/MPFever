"""ids_<check>.txt keeps lines for the entities of the engine's own systems (0.9.14, D2), without a game.

ids_<check>.txt names what each entity of the drift's ring is (0.9.13): those made outside the systems, then the game scripts',
of the whole ring, then the systems' own of the last steps, 4000 lines at most. In the reports of 0.9.13 a mod's custom entities
(hundreds a minute, all "game scripts'") took the 4000 lines, and the entity one game alone had, an animal or a person of the
last steps, was not named. Now 1500 of the lines are kept for the systems' own entities; each side takes the room the other
leaves free. MPFEVER_IDSSYS=0: none kept, as before.
Checked here, with the mod's real functions (extracted from the bridge and run by lupa):
  - a ring whose scripts' entities are more than the cap: the systems' own of the last steps are in the list all the same;
  - the order stays (outside the systems, the scripts', the systems' own; the latest step first), never more than the cap;
  - few systems' own: the scripts' take the room left; few scripts': the systems' own take it;
  - no reserve: the list of 0.9.13, byte for byte; MPFEVER_IDSSYS=0 gives that; a reserve over the cap is the cap;
  - the file's first line and the log line say the counts.
Run: python tests/test_idsreserve0914.py
"""
import os
import re
import sys

try:
    from lupa import lua52 as lupa
except ImportError:
    import lupa

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(HERE, "..")
failures = []


def check(what, cond):
    print(("  ok    " if cond else "  FAIL  ") + what)
    if not cond:
        failures.append(what)


with open(os.path.join(ROOT, "mod", "mpfever_1", "content", "mpfever_bridge.script.lua"), encoding="utf-8-sig") as f:
    bridge = f.read().replace("\r\n", "\n")


def fn(name):
    m = re.search(r"^function SDUMP\." + name + r"\(.*?^end\n", bridge, re.S | re.M)
    check("SDUMP." + name + " is there", m is not None)
    return m.group(0) if m else ""


src = fn("idsOf") + fn("idsWrite")
if failures:
    sys.exit(1)

PRE = r"""
FILES, ENV, LOG = {}, {}, {}
os = { getenv = function(k) return ENV[k] end, clock = function() return 0 end }
BS, NL = "\\", "\n"
C = { DIR = "d", IO = { open = function(path, mode)
	local buf = {}
	return { write = function(self, ...) for _, x in ipairs({ ... }) do buf[#buf + 1] = tostring(x) end end,
		close = function() FILES[path] = table.concat(buf) end }
end } }
SDUMP = {}
function SDUMP.idLine(id) return "entity " .. tostring(id) end
function log(s) LOG[#LOG + 1] = s end
function gameTime() return 1000 end
function IDS(steps, max, reserve)
	local l, all, n, sys = SDUMP.idsOf(OPS, steps, max, reserve)
	local o = {}
	for i, e in ipairs(l) do o[i] = e.rank .. ":" .. e.id end
	return table.concat(o, " "), all, n, sys
end
"""
lua = lupa.LuaRuntime(unpack_returned_tuples=True)
lua.execute(PRE + src)


def ring(scripts, systems, outside=2):
    """A ring: `scripts` entities of a mod's script over many steps, then `systems` of the engine's own in the last two steps."""
    rows = []
    for i in range(outside):
        rows.append("%d +%d - 4ffa34a" % (100 + i, 10 + i))
    for i in range(scripts):
        rows.append("%d +%d GameScriptSystem.ecs 12ab" % (200 + i // 4, 1000 + i))
    for i in range(systems):
        rows.append("%d +%d %s 4ffa55c" % (5000 + (1 if i >= systems // 2 else 0), 50000 + i, "AnimalMoveSystem.ecs" if i % 2 else "PersonMoveSystem.ecs"))
    return "\n".join(rows) + "\n"


# --- #692's shape: the scripts' entities alone are more than the cap
lua.globals().OPS = ring(60, 12)
ids, total, steps, nsys = lua.eval("IDS(300, 20, 0)")
old = ids
check("no reserve (0.9.13): the scripts' entities take every line, none of the systems' own is named (%d of %d)" % (len(ids.split()), total),
      len(ids.split()) == 20 and "2:" not in ids and total == 74 and nsys == 0)
ids, total, steps, nsys = lua.eval("IDS(300, 20, 8)")
rows = ids.split()
check("8 lines kept: the systems' own of the last steps are named all the same (%s)" % ids,
      len(rows) == 20 and nsys == 8 and sum(r.startswith("2:") for r in rows) == 8 and sum(r.startswith("0:") for r in rows) == 2 and sum(r.startswith("1:") for r in rows) == 10)
check("  the order stays: outside the systems, the scripts', the systems' own; in each the latest step first",
      [r[0] for r in rows] == sorted(r[0] for r in rows) and rows[:2] == ["0:11", "0:10"] and rows[2] == "1:1056" and rows[12] == "2:50006")
check("  the lines given up are the scripts' oldest ones (the list before, less its end)", rows[:12] == old.split()[:12])

# --- each side takes the room the other leaves
lua.globals().OPS = ring(60, 3)
ids, total, steps, nsys = lua.eval("IDS(300, 20, 8)")
check("few systems' own (3): all named, the scripts' take the room left (15)", nsys == 3 and ids.count("1:") == 15 and ids.count("2:") == 3 and len(ids.split()) == 20)
lua.globals().OPS = ring(5, 40)
ids, total, steps, nsys = lua.eval("IDS(300, 20, 8)")
check("few scripts' (5): all named, the systems' own take the room left (13)", nsys == 13 and ids.count("1:") == 5 and ids.count("0:") == 2 and len(ids.split()) == 20)
lua.globals().OPS = ring(5, 4)
ids, total, steps, nsys = lua.eval("IDS(300, 20, 8)")
check("fewer entities than the cap: every one, once", len(ids.split()) == 11 == total and len(set(ids.split())) == 11)
lua.globals().OPS = ring(60, 30)
ids, total, steps, nsys = lua.eval("IDS(300, 20, 500)")
check("a reserve over the cap is the cap (the systems' own first served, never more lines than the cap)", len(ids.split()) == 20 and nsys == 20)
check("  a reserve that is no number, or negative: none", lua.eval("select(4, SDUMP.idsOf(OPS, 300, 20, -5))") == 0 and lua.eval("select(4, SDUMP.idsOf(OPS, 300, 20, 'x'))") == 0)
check("  the systems' own are still those of the last steps only (1 step asked: half of them)", lua.eval("select(4, SDUMP.idsOf(OPS, 1, 200, 100))") == 15)
check("no reserve given: the list of 0.9.13, the same call as before",
      lua.eval("(function() local a, b = IDS(300, 20), IDS(300, 20, 0) return a == b end)()") and lua.eval("IDS(300, 20)").count("2:") == 0)

# --- the file and the log line; the switch
lua.globals().OPS = ring(4200, 2000)
lua.execute('SDUMP.idsWrite(114, OPS)')
out = lua.eval('FILES["d\\\\ids_114.txt"]')
check("the mod keeps 1500 of its 4000 lines for the systems' own (#692's shape: 4200 scripts' entities, 2000 systems' own)",
      out.startswith("ids of check 114 read at t = 1000: 4000 of 6202 entities") and len(out.strip().split("\n")) == 4001
      and sum(1 for l in out.split("\n") if l.startswith("5") and "MoveSystem" in l) == 1500)
check("  the log says how many of the systems' own", lua.eval("LOG[#LOG]") == "drift diagnostic: check 114, 4000 entities named in ids_114.txt in 0.000 s (1500 of the engine's systems' own, 4000 of 6202 in all)")
lua.execute('ENV.MPFEVER_IDSSYS = "0"; SDUMP.idsWrite(115, OPS)')
out0 = lua.eval('FILES["d\\\\ids_115.txt"]')
check("MPFEVER_IDSSYS=0: none kept, as before (the scripts' take the 4000 lines)",
      sum(1 for l in out0.split("\n") if "MoveSystem" in l) == 0 and len(out0.strip().split("\n")) == 4001 and "(0 of the engine's systems' own" in lua.eval("LOG[#LOG]"))
check("the bridge: the reserve is read where the file is written, 1500 by default",
      'SDUMP.idsOf(text, steps, max, tonumber(os.getenv("MPFEVER_IDSSYS") or "") or 1500)' in bridge)

print("ids reserve: " + ("all passed" if not failures else "%d FAILED" % len(failures)))
sys.exit(1 if failures else 0)
