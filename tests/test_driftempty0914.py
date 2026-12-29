"""No drift file left empty without a word (0.9.14, D10: #697), without a game.

In #697 Julian's and the dedicated server's vdump_drift_c114.txt had 0 bytes, with sdump_drift_c114.txt, sdump_epochs_c114.txt and
ids_114.txt. Found from the two mod.log and the code: both games had written the files (22:41, "192 vehicle(s) written to
vdump_drift_c114.txt"); at 23:06 check 221 was kept, the fifth of the session (48, 114, 118, 219, 221), and the budget of 4 kept
checks (SDUMP.keepBudget, MPFEVER_DRIFTKEEPN) took check 114 out. The game's Lua has no os.remove, so the files were emptied, and
no line of any log said so. Checked here, on the bridge's real functions run by lupa:
  - that session replayed: check 114's files are no longer 0 bytes, each says in one line why it holds nothing more, and mod.log
    names the check taken out, the check kept and the budget; a file that was not there is not made;
  - with os.remove: the files are removed, and the log says it too;
  - the two other ways to an empty or missing file are said or closed: the vehicles' and the dump's text is made before the
    file is opened (a failure leaves no file of 0 bytes), and a file that cannot be opened is named in the log.
Run: python tests/test_driftempty0914.py
"""
import os
import re
import sys

try:
    import lupa.lua52 as lupa
except ImportError:
    import lupa

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(HERE, "..")
failures = []


def check(what, cond, more=None):
    print(("  ok    " if cond else "  FAIL  ") + what + ("" if cond or more is None else "  [" + str(more)[:500] + "]"))
    if not cond:
        failures.append(what)


with open(os.path.join(ROOT, "mod", "mpfever_1", "content", "mpfever_bridge.script.lua"), encoding="utf-8-sig") as f:
    bridge = f.read().replace("\r\n", "\n")


def fn(name):
    m = re.search(r"^function SDUMP\." + name + r"\(.*?^end\n", bridge, re.S | re.M)
    check("SDUMP." + name + " is there", m is not None)
    return m.group(0) if m else ""


src = fn("keepList") + fn("keepBudget") + fn("keepDrift")
i = bridge.find("SDUMP.VFIELDS = {")
veh = bridge[i:bridge.find("\nend\n", bridge.find("function SDUMP.vehicles(n)", i)) + 5]
check("SDUMP.vehicles is there", i > 0 and "function SDUMP.vehicles(n)" in veh)
if failures:
    sys.exit(1)

PRE = r"""
FILES, ENV, LOG, NOOPEN, GTFAIL = {}, {}, {}, {}, false
os = { getenv = function(k) return ENV[k] end, clock = function() return 0 end,
	remove = function(p) if FILES[p] == nil then return nil, "no file" end FILES[p] = nil return true end }
BS, NL = "\\", "\n"
local function open(path, mode)
	if NOOPEN[path] then return nil end
	if mode == "rb" then
		local data = FILES[path]
		if data == nil then return nil end
		return { read = function() return data end, close = function() end }
	end
	local buf = {}
	FILES[path] = ""
	return { write = function(self, ...) for _, x in ipairs({ ... }) do buf[#buf + 1] = tostring(x) end FILES[path] = table.concat(buf) end,
		close = function() FILES[path] = table.concat(buf) end }
end
C = { DIR = "d", IO = { open = open }, dump = function(v) return "{ speed = " .. tostring(v.speed) .. ", }" end,
	hashStr = function(h, s) for i = 1, #s do h = (h * 31 + s:byte(i)) % 4294967296 end return h end }
SDUMP = { keptN = 0, epochs = function(slot, n) FILES["d\\sdump_epochs_" .. tostring(slot) .. ".txt"] = "epochs of " .. tostring(n) end }
R = { nameOf = function(e) return "Bus " .. e end, entitiesWith = function() return { 501, 502 } end }
api = { type = { ComponentType = setmetatable({}, { __index = function(_, k) return k end }) },
	engine = { getComponent = function(e, ct) if ct == "MOVE_PATH" then return { dyn = { speed = e } } end return { line = -1, state = 1 } end } }
function log(s) LOG[#LOG + 1] = s end
function gameTime() if GTFAIL then error("no game time") end return 19830800 end
"""


def game():
    lua = lupa.LuaRuntime(unpack_returned_tuples=True)
    lua.execute(PRE + src + veh)
    return lua


def keep(g, n):
    """A kept drift as the bridge makes it: the dump, the vehicles, and the ids file the mod writes a little later."""
    g.execute("SDUMP.driftNamed = true SDUMP.keepDrift(%d, { 'towns.x = 1' }) SDUMP.vehicles(%d)" % (n, n))
    if n != 219:   # (one check whose ids file never came)
        g.execute('FILES["d\\\\ids_%d.txt"] = "1 = ANIMAL\\n"' % n)


def names(g):
    return sorted(k[2:] for k in g.eval("FILES").keys())


def logs(g):
    return list(g.eval("LOG").values())


# --- #697 replayed on a Lua without os.remove (the game's)
g = game()
g.execute("os.remove = nil")
for n in (48, 114, 118, 219):
    keep(g, n)
check("four kept checks: nothing taken out, nothing said about it", not any("taken out" in s for s in logs(g))
      and g.eval('FILES["d\\\\vdump_drift_c114.txt"]').startswith("t = 19830800 check 114 vehicles 2\n501 | Bus 501"))
keep(g, 221)
check("the fifth kept check takes check 114 out (the session's first and the last 3 stay)", g.eval('FILES["d\\\\sdump_drift_kept.txt"]') == "48\n118\n219\n221\n")
four = ["sdump_drift_c114.txt", "sdump_epochs_c114.txt", "ids_114.txt", "vdump_drift_c114.txt"]
texts = [g.eval('FILES["d\\\\%s"]' % n) for n in four]
check("  its files are not left with 0 bytes: each says why it holds nothing more",
      all(t == "(emptied when check 221 was kept: check 114 is over the budget of 4 kept checks, MPFEVER_DRIFTKEEPN; the game's Lua cannot remove a file)\n" for t in texts), texts)
said = [s for s in logs(g) if "taken out" in s]
check("  and the log names the check taken out, the check kept and the budget",
      len(said) == 1 and said[0] == "drift diagnostic: check 114's files taken out (0 removed, 4 emptied: this Lua cannot remove a file): check 221 is kept "
      "and the budget is 4 checks, the session's first and the last ones (MPFEVER_DRIFTKEEPN)", said)
check("  a file that was not there is not made", "drift_114_src.txt" not in names(g))
check("  the kept checks' files are untouched", g.eval('FILES["d\\\\vdump_drift_c219.txt"]').startswith("t = 19830800 check 219 vehicles 2\n")
      and g.eval('FILES["d\\\\sdump_drift_c48.txt"]') == "t = 19830800 check 48\ntowns.x = 1\n")

# --- with os.remove
h = game()
for n in (48, 114, 118, 219, 221):
    keep(h, n)
check("with os.remove the files are removed", not any("114" in n for n in names(h)), names(h))
check("  and the log says so", any("check 114's files taken out (4 removed, 0 emptied" in s for s in logs(h)), logs(h))
k = game()
k.execute("ENV.MPFEVER_DRIFTKEEPN = '2'")
for n in (1, 2, 3, 4):
    keep(k, n)
check("  one line per check taken out", sum(1 for s in logs(k) if "taken out" in s) == 2 and any("budget is 2 checks" in s for s in logs(k)))

# --- the vehicles' file: no way left to 0 bytes without a word
v = game()
v.execute("GTFAIL = true")
ok = v.eval("(pcall(SDUMP.vehicles, 7))")
check("a failure while the vehicles' text is made leaves no file (it was made empty first, then the failure left it so)",
      ok is False and "vdump_drift_7.txt" not in names(v), names(v))
v.execute('GTFAIL = false NOOPEN["d\\\\vdump_drift_7.txt"] = true SDUMP.vehicles(7)')
check("  a file that cannot be opened is named in the log",
      any(s == "drift diagnostic: check 7: vdump_drift_7.txt cannot be opened, the 2 vehicle(s) are not written" for s in logs(v)), logs(v))
v.execute('NOOPEN = {} SDUMP.vehicles(7)')
check("  written as before otherwise", v.eval('FILES["d\\\\vdump_drift_7.txt"]').startswith("t = 19830800 check 7 vehicles 2\n501 | Bus 501 | line - | onboard 0 | state=1"),
      v.eval('FILES["d\\\\vdump_drift_7.txt"]')[:160])

# --- the dump itself
d = game()
d.execute('NOOPEN["d\\\\sdump_drift_c9.txt"] = true SDUMP.driftNamed = true SDUMP.keepDrift(9, { "x" })')
check("a dump that cannot be opened is named in the log",
      any(s == "drift diagnostic: check 9: sdump_drift_c9.txt cannot be opened, the dump is not written" for s in logs(d)), logs(d))
d2 = game()
d2.execute("GTFAIL = true SDUMP.driftNamed = true")
check("  a failure while its text is made leaves no file", d2.eval("(pcall(SDUMP.keepDrift, 9, { 'x' }))") is False and "sdump_drift_c9.txt" not in names(d2))
check("the source: both texts are made before their file is opened",
      bridge.index('local head, body = "t = " .. tostring(gameTime()) .. " check " .. tostring(n) .. " vehicles " .. #list, table.concat(lines, NL)')
      < bridge.index('local f = C.IO.open(C.DIR .. BS .. name, "wb")\n\tif not f then\n\t\tlog("drift diagnostic: check " .. tostring(n) .. ": " .. name .. " cannot be opened'))

print("\n%d failure(s)" % len(failures) if failures else "\nall passed")
sys.exit(1 if failures else 0)
