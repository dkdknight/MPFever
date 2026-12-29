"""The same check's dump kept on every game, named by the host (0.9.13), without a game.

Night of 2026-12-23, two games, a paused session reloaded 4 times: the host's sdump_drift_first.txt was check 23 and the client's
check 22, slot 0 held check 23 on the host and 22 on the client, check 16's dump was on neither. Which forced check is kept, in
which of the three slots, and which one is "the first" were each game's own counts (SDUMP.keptN, SDUMP.firstKept, SDUMP.forcedN),
started again by a reload at another moment on each game. Now the host's MPFever says it in its "hash" message (dkeep=1 keep,
dkeep=0 a forced check not kept), and the games write the kept one under the check's number. Checked here:
  - the launcher: DriftKeepField names the first forced check of a run and the first after a resynchronisation, RequestHash adds
    it to the forced checks only, MPFEVER_DRIFTSAME=0 says nothing (the order itself is run by MPFever.exe --selftest);
  - the mod: both places that take a check read dkeep; with it the dump goes to sdump_drift_c<check>.txt whatever this game's
    own counts are, no slot and no "first" file; without it (an older host, MPFEVER_DRIFTSAME=0) the slots as before;
  - the budget: the session's first kept check and the last 3 stay (MPFEVER_DRIFTKEEPN), the others' files are removed, the
    list is in sdump_drift_kept.txt and outlives a reload;
  - the reports take the new files (Reporter.DriftDump / EarlierFile know "sdump_drift" and "sdump_epochs").
Run: python tests/test_driftsame0913.py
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
main = read("launcher", "MainForm.cs")
reporter = read("launcher", "Reporter.cs")

# --- the launcher
check("DriftKeepField: the first forced check of a run, or the first after a resynchronisation",
      "bool keep = forcedN != n - 1 || keptResync != resync;" in main and 'return ",[\\"dkeep\\"]=" + (keep ? "1" : "0");' in main)
check("  MPFEVER_DRIFTSAME=0: nothing said", 'if (Environment.GetEnvironmentVariable("MPFEVER_DRIFTSAME") == "0") return "";' in main)
rh = main[main.index("void RequestHash()"):]
rh = rh[:rh.index("volatile bool worldDumpNext")]
check("RequestHash: added to the checks asked whole only, in the message every game gets",
      'if (world != "") { var dkf = DriftKeepField(n, resyncId, ref driftForcedN, ref driftKeptResync, n == postResyncHashN); world += dkf;' in rh
      and rh.count("+ world + \"}\"") == 2)
check("  a new session starts the count again", "driftForcedN = driftKeptResync = int.MinValue;\n            hashN = 0;" in main)

# --- the mod: both places read dkeep
check("the mod reads dkeep where a check is taken (both places), and forgets it after",
      bridge.count("SDUMP.keepAsk = a.dkeep") == 2 and bridge.count("SDUMP.keepAsk = nil") == 2
      and "SDUMP.forceWorld = a.world == true\n\t\t\t\tSDUMP.keepAsk = a.dkeep\n\t\t\t\tsend(\"sync_hash\"" in bridge)
hh = bridge[bridge.index("H.hash = function(from, p)"):]
hh = hh[:hh.index("\nend\n")]
check("  H.hash carries dkeep to the simulation, in a pause too (missed in the first game run: the slots stayed)",
      "local dk = (p.dkeep == 1 or p.dkeep == 0) and p.dkeep or nil" in hh and hh.count("dkeep = dk, world = w }") == 2)
check("  the vehicles' file under the check's number too, removed with its dump",
      'if SDUMP.driftNamed == true then name = "vdump_drift_c" .. tostring(n) .. ".txt" end' in bridge
      and '"vdump_drift_c" .. k .. ".txt" }' in bridge
      and bridge.index("pcall(SDUMP.vehicles, SDUMP.driftN)") < bridge.index("SDUMP.driftNamed = nil"))
check("  the host's word decides, not this game's count of the forced checks (MPFEVER_DRIFTSAME=0 or no dkeep: the count)",
      'local named = forced and type(checkN) == "number" and (SDUMP.keepAsk == 1 or SDUMP.keepAsk == 0) and os.getenv("MPFEVER_DRIFTSAME") ~= "0"' in bridge
      and "if pAfter and SDUMP.keepAsk == 0 and os.getenv(\"MPFEVER_SDUMPPERSONSAFTER\") ~= \"each\" then pAfter = false end" in bridge
      and "elseif pAfter and SDUMP.forcedN == checkN - 1" in bridge
      and "SDUMP.driftNamed = named and SDUMP.keepAsk == 1" in bridge)


def fn(name):
    m = re.search(r"^function SDUMP\." + name + r"\(.*?^end\n", bridge, re.S | re.M)
    check("SDUMP." + name + " is there", m is not None)
    return m.group(0) if m else ""


src = fn("keepList") + fn("keepBudget") + fn("keepDrift")
if failures:
    sys.exit(1)

PRE = r"""
FILES, ENV, LOG = {}, {}, {}
os = { getenv = function(k) return ENV[k] end, clock = function() return 0 end,
	remove = function(p) if FILES[p] == nil then return nil, "no file" end FILES[p] = nil return true end }
BS, NL = "\\", "\n"
local function open(path, mode)
	if mode == "rb" then
		local data = FILES[path]
		if data == nil then return nil end
		return { read = function() return data end, close = function() end, seek = function() return #data end }
	end
	local buf = {}
	FILES[path] = ""
	return { write = function(self, ...) for _, x in ipairs({ ... }) do buf[#buf + 1] = tostring(x) end FILES[path] = table.concat(buf) end,
		close = function() FILES[path] = table.concat(buf) end }
end
C = { DIR = "d", IO = { open = open } }
SDUMP = { keptN = 0, epochs = function(slot, n) FILES["d\\sdump_epochs_" .. tostring(slot) .. ".txt"] = "epochs of " .. tostring(n) end }
function log(s) LOG[#LOG + 1] = s end
function gameTime() return 174733000 end
"""


def game():
    lua = lupa.LuaRuntime(unpack_returned_tuples=True)
    lua.execute(PRE + src)
    return lua


def names(lua):
    return sorted(k[2:] for k in lua.eval("FILES").keys())


# two games whose own counts differ (the host kept two checks more before: another slot, its "first" already taken)
host, client = game(), game()
host.execute("SDUMP.keptN = 2 SDUMP.firstKept = true")
for g in (host, client):
    g.execute('SDUMP.driftNamed = true SDUMP.keepDrift(23, { "towns.a = 1", "~person 5 = x" })')
check("named by the host: the same file on two games whose own counts differ (sdump_drift_c23.txt)",
      names(host) == names(client) and "sdump_drift_c23.txt" in names(host))
check("  no slot, no 'first' file; the check's number on the first line",
      not any(re.match(r"sdump_drift_(\d|first)", n) for n in names(host))
      and host.eval('FILES["d\\\\sdump_drift_c23.txt"]').startswith("t = 174733000 check 23\n"))
check("  the epochs under the check's number too, the native rings asked for, the list written",
      "sdump_epochs_c23.txt" in names(host) and host.eval('FILES["d\\\\native_drift.txt"]') == "23\n"
      and host.eval('FILES["d\\\\sdump_drift_kept.txt"]') == "23\n")
check("  the log says the host named it", "sdump_drift_c23.txt, the check the host named" in host.eval("LOG[#LOG]"))

# without the host's word: the three slots and "first", as before
old = game()
old.execute('SDUMP.keepDrift(23, { "x" }) SDUMP.keepDrift(25, { "y" })')
check("no dkeep (an older host, MPFEVER_DRIFTSAME=0): slots and 'first' as before",
      {"sdump_drift_0.txt", "sdump_drift_1.txt", "sdump_drift_first.txt"} <= set(names(old)) and "sdump_drift_kept.txt" not in names(old))

# the budget: the first of the session and the last 3
g = game()
for n in (16, 22, 25, 31, 40, 47):
    g.execute("SDUMP.driftNamed = true SDUMP.keepDrift(%d, { 'x' })" % n)
kept = sorted(int(m.group(1)) for m in (re.match(r"sdump_drift_c(\d+)\.txt", n) for n in names(g)) if m)
check("budget: the session's first kept check and the last 3 stay (%s)" % kept, kept == [16, 31, 40, 47])
check("  the removed checks' epochs go with them", sorted(n for n in names(g) if n.startswith("sdump_epochs_c")) ==
      ["sdump_epochs_c%d.txt" % k for k in (16, 31, 40, 47)])
check("  the list says what is kept", g.eval('FILES["d\\\\sdump_drift_kept.txt"]') == "16\n31\n40\n47\n")
# a reload starts the script again: the list is read from the file
g2 = game()
g2.execute('FILES["d\\\\sdump_drift_kept.txt"] = "16\\n31\\n40\\n47\\n" FILES["d\\\\sdump_drift_c31.txt"] = "old" FILES["d\\\\ids_31.txt"] = "old"')
g2.execute("SDUMP.driftNamed = true SDUMP.keepDrift(52, { 'x' })")
check("  after a reload the list goes on (the first stays, the oldest of the others goes with its ids file)",
      g2.eval('FILES["d\\\\sdump_drift_kept.txt"]') == "16\n40\n47\n52\n" and "sdump_drift_c31.txt" not in names(g2) and "ids_31.txt" not in names(g2))
g3 = game()
g3.execute('ENV.MPFEVER_DRIFTKEEPN = "2"')
for n in (1, 2, 3):
    g3.execute("SDUMP.driftNamed = true SDUMP.keepDrift(%d, { 'x' })" % n)
check("  MPFEVER_DRIFTKEEPN sets the count", g3.eval('FILES["d\\\\sdump_drift_kept.txt"]') == "1\n3\n")
# a game whose Lua has no os.remove: the file emptied
g4 = game()
g4.execute("os.remove = nil ENV.MPFEVER_DRIFTKEEPN = '2'")
for n in (1, 2, 3):
    g4.execute("SDUMP.driftNamed = true SDUMP.keepDrift(%d, { 'x' })" % n)
# ((0.9.14, #697: D10) emptied, with one line saying why: 0 bytes and no word left two reports unexplained, see test_driftempty0914.py)
check("  no os.remove in the game's Lua: the file is emptied, and says why",
      g4.eval('FILES["d\\\\sdump_drift_c2.txt"]').startswith("(emptied when check 3 was kept: check 2 is over the budget of 2 kept checks"))

# --- the reports take them
check("the reports take the files under the check's number (sdump_drift*, sdump_epochs*)",
      reporter.count('n.StartsWith("sdump_drift")') == 2 and reporter.count('n.StartsWith("sdump_epochs")') == 2)

print()
if failures:
    print("%d FAILED" % len(failures))
    sys.exit(1)
print("drift same: all passed")
