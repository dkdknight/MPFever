"""Who sent the script events and the script commands before a drift (0.9.14, D8: #692 #694 #688), without a game.

The native rings tell a command by its kind only. In #692 batches of custom entity commands landed on other steps on the two games
until one came with 23 entities removed, and nothing named the script that sent them; in #694 and #688 the script event applied
before the split had no name. Each Lua state of the simulation now notes the script events it is given and the commands its
scripts send (SDUMP.src in the bridge), writes them at a kept drift to drift_<check>_src.txt, and tools/drift_diff.py prints both
games' notes around the first differing step. Checked here, on the bridge's real functions run by lupa:
  - an event is noted by its script, id and name, never its parameters; the same event of one step shares one record;
  - a command is noted by the script that sent it, found up the stack through the real wrapper of api.cmd.sendCommand
    (DET.installModCmds), named the same whatever folder the mods are in, with no part of a user's folder; the four custom entity
    commands are counted by kind, per script; the command itself is sent as before;
  - the bounds: 16 notes looked up between two updates (the others counted only, the game time not read again), a ring of
    MPFEVER_RINGSRCN records, one small file looked for once a second;
  - the two Lua states: the one that runs the check writes the file and asks, the other adds its part once, a state loaded later
    does not answer an old ask;
  - the minute's line in mod.log; MPFEVER_RINGSRC=0: nothing noted, nothing wrapped, no file;
  - the file travels with the drift files, is in the reports and is removed with its check;
  - tools/drift_diff.py reads the files the mod wrote and names the first step whose notes differ.
Run: python tests/test_ringsrc0914.py
"""
import os
import re
import shutil
import sys
import tempfile

try:
    import lupa.lua52 as lupa
except ImportError:
    import lupa

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(HERE, "..")
sys.path.insert(0, os.path.join(ROOT, "tools"))
import drift_diff  # noqa: E402

failures = []


def read(*parts):
    with open(os.path.join(ROOT, *parts), encoding="utf-8-sig") as f:
        return f.read().replace("\r\n", "\n")


def check(what, cond, more=None):
    print(("  ok    " if cond else "  FAIL  ") + what + ("" if cond or more is None else "  [" + str(more)[:600] + "]"))
    if not cond:
        failures.append(what)


bridge = read("mod", "mpfever_1", "content", "mpfever_bridge.script.lua")
common = read("mod", "mpfever_1", "content", "mpfever_common.lua")
share = read("launcher", "DriftShare.cs")
reporter = read("launcher", "Reporter.cs")
tool = read("tools", "drift_diff.py")

# --- where it is called from, and what goes with the drift files
check("handleEvent notes the event's script, id and name only (no parameters), in a pcall, in a session only",
      "\tif not C.ACTIVE then return end\n\tSIM.evN = (SIM.evN or 0) + 1\n" in bridge
      and "\tif SDUMP.src.on then\n\t\tlocal okS, errS = pcall(SDUMP.srcEvent, src, id, name)\n\t\tif not okS then SDUMP.srcFail(errS) end\n\tend\n\tif id == \"apply_command\"" in bridge)
check("the script's update closes the step's notes and looks for the other state's ask",
      "\tif SDUMP.src.on then\n\t\tlocal okS, errS = pcall(SDUMP.srcStep)\n\t\tif not okS then SDUMP.srcFail(errS) end\n\tend\n\tif SIM.ksoQueue then" in bridge)
check("a kept drift named by the host writes the ring, a failure is said",
      "\tif named then\n\t\tlocal okS, errS = pcall(SDUMP.srcWrite, n)\n\t\tif not okS then log(\"drift diagnostic: check \"" in bridge)
check("MPFEVER_RINGSRC=0 is the switch, MPFEVER_RINGSRCN the ring's size (100 to 20000)",
      'SDUMP.src = { on = os.getenv("MPFEVER_RINGSRC") ~= "0", max = math.max(100, math.min(20000, math.floor(tonumber(os.getenv("MPFEVER_RINGSRCN") or "") or 2000))),' in bridge)
check("the file is removed with its check's other files", '"drift_" .. k .. "_src.txt", "vdump_drift_c" .. k .. ".txt" }' in bridge)
check("it travels with the drift files of the check", '"drift_" + check + "_src.txt",' in share[share.index("DriftShareFiles(string dir, int check)"):][:900])
check("  and a report takes it (the names starting with drift_)", 'n.StartsWith("drift_")' in reporter[reporter.index("bool DriftDump(string name)"):][:700]
      and 'n.StartsWith("drift_")' in reporter[reporter.index("bool EarlierFile(string path)"):][:500] and 'n.StartsWith("drift_")' in share)
check("tools/drift_diff.py prints it after the commands of the first differing step",
      tool.index('res["commands"] = rows') < tool.index("    src_report(pa, na, pb, nb, ref, res, out)") < tool.index("    if first_q is not None:"))


def piece(start, end):
    i = bridge.index(start)
    return bridge[i:bridge.index(end, i) + len(end)]


SRC = piece("SDUMP.src = { on = os.getenv(\"MPFEVER_RINGSRC\")", "\n\treturn true\nend\n")
check("the ring's functions are there", all(("function SDUMP." + n + "(") in SRC for n in
                                          ("srcWord", "srcKey", "srcPush", "srcEvent", "srcCmd", "srcFail", "srcMinute", "srcStep", "srcWrite")))
END = 'log("mod commands intercepted in the simulation (" .. C.ROLE .. ")")\nend\n'
MC = piece("DET.mod = { hostOnly", END)
HASH = re.search(r"^function C\.hashStr\(h, s\).*?^end\n", common, re.S | re.M).group(0)
FNS = re.search(r"^C\.CUSTOM_ENTITY_FNS = .*$", common, re.M).group(0)
NCE = common[common.index("C.CUSTOM_NOT = "):]
NCE = NCE[:NCE.index("\nend\n") + 5]
if failures:
    print("\n%d failure(s)" % len(failures))
    sys.exit(1)

PRE = r"""
ENV, LOG, MODLOG, SENT, CLOCK, GT, GTCALLS, OPENS = {}, {}, {}, {}, 0, 200000, 0, 0
os.getenv = function(k) return ENV[k] end
os.clock = function() return CLOCK end
BS, NL, STEP = "\\", "\n", 200
function log(s) LOG[#LOG + 1] = s end
function gameTime() GTCALLS = GTCALLS + 1 return GT end
local function open(path, mode)
	if mode == "rb" then
		OPENS = OPENS + 1
		local data = PY_READ(path)
		if data == nil then return nil end
		return { read = function() return data end, close = function() end }
	end
	local buf = {}
	if mode == "wb" then PY_WRITE(path, "", false) end
	return { write = function(self, ...) for _, x in ipairs({ ... }) do buf[#buf + 1] = tostring(x) end end,
		close = function() PY_WRITE(path, table.concat(buf), mode == "ab") end }
end
C = { DIR = "d", IO = { open = open }, ACTIVE = true, ROLE = "client",
	fileLogger = function(name) return function(msg) MODLOG[#MODLOG + 1] = name .. ": " .. msg end end }
api = { type = { ComponentType = setmetatable({}, { __index = function(_, k) return k end }) },
	engine = { entityExists = function(e) return true end, getComponent = function(e, ct) return nil end } }
local function factory(name) return function(...) return { fn = name, args = { ... } } end end
ORIG = {}
api.cmd = { sendCommand = function(cmd, cb, ...) SENT[#SENT + 1] = cmd.fn .. ":" .. tostring(cmd.args[1]) .. ":" .. select("#", ...) if cb then cb(cmd, true, {}) end end }
for _, n in ipairs({ "makeCustomEntityCreateCmd", "makeCustomEntityDestroyCmd", "makeCustomEntityUpdateTransformationCmd", "makeCustomEntityUpdateStateCmd",
	"makeVehicleSellCmd", "makeEntitySetNameCmd", "makeEntitySetColorCmd", "makeLineUpdateCmd" }) do
	api.cmd[n] = factory(n); ORIG[n] = api.cmd[n]
end
SDUMP, DET = {}, {}
"""

# three scripts that send commands, each loaded under the name the game gives it: a mod in a user's folder, the same mod in
# another folder on the other PC, a script of the game itself, MPFever's own (through pcall, as its replays)
MODS = r"""
local ld = loadstring or load
local body = [[
return function(name, e, cb, ...) api.cmd.sendCommand(api.cmd[name](e, {}), cb, ...) end
]]
jb = ld(body, "@C:\\Users\\Somebody\\AppData\\Roaming\\Transport Fever 3\\mods\\jet_bridges_1\\res\\scripts\\jb.script")()
jbElsewhere = ld(body, "@D:/Games/TF3 mods/mods/jet_bridges_1/res/scripts/jb.script")()
fun = ld(body, "@H:/SteamLibrary/steamapps/common/Transport Fever 3/res/scripts/fun_elements.lua")()
workshop = ld(body, "@E:/Steam/steamapps/workshop/content/1234560/3344556677/res/scripts/crossing.lua")()
-- (a helper that sends as a tail call leaves no trace of itself on the stack: its caller, of the same script, is found)
tail = ld("local function send(c) return api.cmd.sendCommand(c) end return function(name, e) send(api.cmd[name](e, {})) end",
	"@C:/Users/Somebody/AppData/Roaming/Transport Fever 3/mods/tail_calls_2/res/scripts/t.lua")()
own = ld("return function(name, e) pcall(function() api.cmd.sendCommand(api.cmd[name](e, {})) end) end",
	"@C:/Users/Somebody/AppData/Roaming/Transport Fever 3/mods/mpfever_1/res/scripts/mpfever_bridge.script.lua")()
"""


class Disk(dict):
    def read(self, path):
        return self.get(path)

    def write(self, path, text, append):
        self[path] = (self.get(path, "") if append else "") + text


def state(disk, env=None):
    lua = lupa.LuaRuntime(unpack_returned_tuples=True)
    g = lua.globals()
    g.PY_READ, g.PY_WRITE = disk.read, disk.write
    lua.execute(PRE)
    for k, v in (env or {}).items():
        lua.execute('ENV["%s"] = "%s"' % (k, v))
    lua.execute(HASH + FNS + "\n" + NCE + SRC + MC + "\nDET.installModCmds()\n" + MODS)
    return lua


def tick(lua, steps=1, seconds=0.2):
    """The game goes on: `steps` updates of the script, the game time and the clock with them."""
    for _ in range(steps):
        lua.execute("GT = GT + 200 CLOCK = CLOCK + %s SDUMP.srcStep()" % seconds)


def lines(disk, n):
    return [l for l in disk.get("d\\drift_%d_src.txt" % n, "").split("\n") if l]


# --- events
disk = Disk()
a = state(disk)
tick(a)   # step 1001
a.execute('SDUMP.srcEvent("mpfever", "mpfever", "give")')
a.execute('SDUMP.srcEvent("mpfever", "mpfever", "give")')
a.execute('SDUMP.srcEvent("::/game_mechanics/finance/loan.script", "LoanWindow", "obtain loan now!")')
a.execute('SDUMP.srcEvent("", "apply_command", "onPostBuildProposal")')
a.execute('SDUMP.srcEvent("x.script", "C:\\\\Users\\\\Somebody\\\\Documents\\\\plan.txt", string.rep("n", 90))')
tick(a)   # step 1002
a.execute('SDUMP.srcEvent("mpfever", "mpfever", "give")')
a.execute("SDUMP.srcWrite(7)")
txt = lines(disk, 7)
mp = next((l.split()[1] for l in txt if l.startswith("= ") and l.endswith(" mpfever")), "?")
check("an event: its step, the script's short hash, id and name; the same event of one step in one record",
      "1001 e %s mpfever give x2" % mp in txt and "1002 e %s mpfever give x1" % mp in txt and re.match(r"[0-9a-f]{8}$", mp) is not None, txt)
check("  a script's name is its last part, other characters of an id or a name are replaced",
      any(l.endswith(" loan.script") and l.startswith("= ") for l in txt) and any(re.match(r"1001 e [0-9a-f]{8} LoanWindow obtain\?loan\?now\? x1$", l) for l in txt), txt)
check("  an id that is a path keeps its last part only, a long name is cut to 40 characters",
      any(re.match(r"1001 e [0-9a-f]{8} plan\.txt n{40} x1$", l) for l in txt) and "Somebody" not in "\n".join(txt), txt)
check("  the engine's own events too (no script: '-')", any(re.match(r"1001 e [0-9a-f]{8} apply_command onPostBuildProposal x1$", l) for l in txt)
      and any(l.startswith("= ") and l.endswith(" -") for l in txt), txt)
check("  the part says which steps it holds (from the state's first update to the check's step)",
      any(l == "# state A from step 1000 to step 1002 check 7 records 5 of 5" for l in txt), [l for l in txt if l.startswith("#")])
check("  the game's log says it", any("check 7: 5 record(s) of script events and script commands written to drift_7_src.txt" in s for s in a.eval("LOG").values()))

# --- commands, through the real wrapper
disk = Disk()
a = state(disk)
tick(a)   # step 1001
for i in range(4):
    a.execute('jb("makeCustomEntityUpdateTransformationCmd", %d)' % (10 + i))
a.execute('jb("makeCustomEntityCreateCmd", 5985) jb("makeCustomEntityUpdateStateCmd", 10) jb("makeCustomEntityUpdateStateCmd", 11)')
a.execute('fun("makeCustomEntityDestroyCmd", 77) fun("makeVehicleSellCmd", 5)')
a.execute('own("makeVehicleSellCmd", 6)')
a.execute('workshop("makeCustomEntityCreateCmd", 1)')
tick(a)   # step 1002
for i in range(12):
    a.execute('jb("makeCustomEntityDestroyCmd", %d)' % (100 + i))
tick(a)   # step 1003
for i in range(11):
    a.execute('jb("makeCustomEntityDestroyCmd", %d)' % (200 + i))
a.execute('CBS = 0 jb("makeVehicleSellCmd", 9, function(res, ok) if ok then CBS = CBS + 1 end end, "extra")')
a.execute("SDUMP.srcWrite(9)")
txt = lines(disk, 9)
names = {l.split(" ", 2)[2]: l.split(" ", 2)[1] for l in txt if l.startswith("= ")}
JB = "jet_bridges_1/res/scripts/jb.script"
check("a command: the sending script found up the stack, named by its mod's folder and its place in it",
      JB in names and "res/scripts/fun_elements.lua" in names and "3344556677/res/scripts/crossing.lua" in names, names)
check("  MPFever's own commands, sent through pcall, are named too", "mpfever_1/res/scripts/mpfever_bridge.script.lua" in names, names)
check("  no part of a user's folder, of the game's or of a library's", not re.search(r"Somebody|Users|AppData|SteamLibrary|Roaming|steamapps", "\n".join(txt)), txt)
check("  one record per script and step, the custom entity commands by kind",
      "1001 c %s x7 create 1 move 4 state 2" % names.get(JB) in txt and "1001 c %s x2 destroy 1" % names.get("res/scripts/fun_elements.lua") in txt
      and "1002 c %s x12 destroy 12" % names.get(JB) in txt and "1003 c %s x12 destroy 11" % names.get(JB) in txt, txt)
check("  a script's custom entity commands since the load (#692: 23 removals)",
      "total %s create 1 destroy 23 move 4 state 2" % names.get(JB) in txt and "total %s create 0 destroy 1 move 0 state 0" % names.get("res/scripts/fun_elements.lua") in txt, txt)
sent = list(a.eval("SENT").values())
check("  the commands themselves are sent as before (same command, callback and further arguments)",
      len(sent) == 35 and sent[0] == "makeCustomEntityUpdateTransformationCmd:10:0" and sent[-1] == "makeVehicleSellCmd:9:1" and a.eval("CBS") == 1, sent[-3:])
check("  no failure said", not any("failed once" in s for s in a.eval("LOG").values()), list(a.eval("LOG").values()))
b = state(Disk())
tick(b)
b.execute('jbElsewhere("makeCustomEntityDestroyCmd", 1) tail("makeCustomEntityDestroyCmd", 2) SDUMP.srcWrite(9)')
tb = b.globals().PY_READ("d\\drift_9_src.txt").split("\n")
check("  a command sent as a tail call: the script is still found (the helper's caller)",
      any(l.startswith("= ") and l.endswith(" tail_calls_2/res/scripts/t.lua") for l in tb) and sum(1 for l in tb if " c " in l) == 2, tb)
check("  the same script has the same name and hash on a PC whose mods are in another folder",
      b.eval('SDUMP.srcKey("@D:/Games/TF3 mods/mods/jet_bridges_1/res/scripts/jb.script").hash') == names.get(JB)
      and b.eval('SDUMP.srcKey("@D:/Games/TF3 mods/mods/jet_bridges_1/res/scripts/jb.script").key') == JB)
check("  a source that is no file name is cut and cleaned (never the whole text of a chunk)",
      len(b.eval('SDUMP.srcKey(string.rep("local x = 1 ", 5000)).key')) <= 72)

# --- the minute's line (mod.log only)
tick(a, steps=5, seconds=13)
ml = list(a.eval("MODLOG").values())
check("once a minute: the scripts that sent custom entity commands, by kind (mod.log only)",
      len(ml) == 1 and ml[0].startswith("mod.log: mod custom entity commands in the last ") and (JB + " create 1, destroy 23, move 4, state 2") in ml[0]
      and "res/scripts/fun_elements.lua create 0, destroy 1, move 0, state 0" in ml[0] and "3344556677/res/scripts/crossing.lua create 1, destroy 0" in ml[0], ml)
tick(a, steps=10, seconds=13)
check("  nothing new: no line", len(list(a.eval("MODLOG").values())) == 1)
a.execute('jb("makeCustomEntityDestroyCmd", 300)')
tick(a, steps=6, seconds=13)
ml = list(a.eval("MODLOG").values())
check("  the next line counts from the last one", len(ml) == 2 and (JB + " create 0, destroy 1, move 0, state 0") in ml[1] and "fun_elements" not in ml[1], ml)

# --- the bounds
c = state(Disk())
tick(c)
c.execute("GTCALLS, OPENS = 0, 0")
c.execute('for i = 1, 40 do SDUMP.srcEvent("s" .. i, "id", "name") end')
c.execute('for i = 1, 30 do jb("makeCustomEntityDestroyCmd", i) end')
check("between two updates the first 16 notes are looked up, the others counted only (the game time read 16 times)",
      c.eval("GTCALLS") == 16 and c.eval("SDUMP.src.n") == 16 and c.eval("SDUMP.src.over") == 54, (c.eval("GTCALLS"), c.eval("SDUMP.src.n"), c.eval("SDUMP.src.over")))
check("  the custom entity commands past them still count, under no script's name",
      c.eval('SDUMP.src.cust[SDUMP.src.MORE.key][2]') == 30 and len(list(c.eval("SENT").values())) == 30)
c.execute("GTCALLS = 0")
tick(c)
check("  the next update closes the step: one '+' record with the count", c.eval("SDUMP.src.ring[17].k") == "+" and c.eval("SDUMP.src.ring[17].n") == 54
      and c.eval("SDUMP.src.noted") == 0 and c.eval("SDUMP.src.over") == 0)
c.execute("GTCALLS, OPENS = 0, 0")
tick(c, steps=50, seconds=0.25)
check("  50 steps with nothing to note: the game time never read, the ask file looked for once a second (12.5 s: 12 or 13 times)",
      c.eval("GTCALLS") == 0 and 12 <= c.eval("OPENS") <= 13, (c.eval("GTCALLS"), c.eval("OPENS")))
r = state(Disk(), {"MPFEVER_RINGSRCN": "100"})
tick(r)
for i in range(300):
    r.execute('SDUMP.srcEvent("s", "id", "n%d")' % i)
    tick(r)
r.execute("SDUMP.srcWrite(3)")
ring_disk = r.globals().PY_READ("d\\drift_3_src.txt").split("\n")
check("the ring keeps the last MPFEVER_RINGSRCN records and says from which step it is whole",
      sum(1 for l in ring_disk if " e " in l) == 100 and "# state A from step 1201 to step 1301 check 3 records 100 of 300" in ring_disk
      and any(l.endswith(" id n299 x1") for l in ring_disk) and not any(l.endswith(" id n199 x1") for l in ring_disk), ring_disk[:4])
check("  a size out of range is brought back (100 to 20000)", state(Disk(), {"MPFEVER_RINGSRCN": "5"}).eval("SDUMP.src.max") == 100
      and state(Disk(), {"MPFEVER_RINGSRCN": "99999999"}).eval("SDUMP.src.max") == 20000 and state(Disk()).eval("SDUMP.src.max") == 2000)

# --- the two Lua states of one game
disk = Disk()
s1, s2 = state(disk), state(disk)
tick(s1), tick(s2)
s1.execute('SDUMP.srcEvent("mpfever", "mpfever", "give")')
s2.execute('GT = GT + 200 SDUMP.srcEvent("mpfever", "mpfever", "share")')
s1.execute("GT = GT + 400 SDUMP.srcWrite(12)")
check("the state that runs the check writes its part and asks the other one", disk.get("d\\drift_src_ask.txt") == "12\n"
      and sum(1 for l in lines(disk, 12) if l.startswith("# state")) == 1)
tick(s1, steps=10)
check("  it does not answer its own ask", sum(1 for l in lines(disk, 12) if l.startswith("# state")) == 1)
tick(s2, steps=10)
txt = lines(disk, 12)
check("  the other state adds its part within a second of its next update, once",
      [l[:9] for l in txt if l.startswith("# state")] == ["# state A", "# state B"] and any(l.endswith(" mpfever share x1") for l in txt)
      and any(l.endswith(" mpfever give x1") for l in txt), txt)
tick(s2, steps=10)
check("    (once)", sum(1 for l in lines(disk, 12) if l.startswith("# state")) == 2)
check("  its log says so", any("added to drift_12_src.txt (the other Lua state's)" in s for s in s2.eval("LOG").values()))
s3 = state(disk)
tick(s3, steps=20)
check("  a state loaded later (after a resynchronisation) does not answer the old ask", sum(1 for l in lines(disk, 12) if l.startswith("# state")) == 2)
s1.execute("SDUMP.srcWrite(15)")
tick(s3, steps=10)
check("    but the next one", [l[:9] for l in lines(disk, 15) if l.startswith("# state")] == ["# state A", "# state B"])

# --- off
disk = Disk()
off = state(disk, {"MPFEVER_RINGSRC": "0"})
check("MPFEVER_RINGSRC=0: the custom entity commands' makers are left as they are when the guard does not wrap them",
      off.eval("api.cmd.makeCustomEntityCreateCmd == ORIG.makeCustomEntityCreateCmd") and not a.eval("api.cmd.makeCustomEntityCreateCmd == ORIG.makeCustomEntityCreateCmd"))
off.execute('jb("makeCustomEntityDestroyCmd", 1) jb("makeCustomEntityCreateCmd", 2)')
check("  nothing noted, the commands sent, no file", off.eval("SDUMP.src.n") == 0 and len(list(off.eval("SENT").values())) == 2
      and off.eval("SDUMP.srcWrite(4)") is False and not disk)

# --- tools/drift_diff.py on what the mod wrote: two games, two states each; game B's script sends its batch one step later
tmp = tempfile.mkdtemp(prefix="mpf_ringsrc_")
try:
    def game(folder, late):
        d = Disk()
        g1, g2 = state(d), state(d)
        tick(g1), tick(g2)   # step 1001
        for step in range(1002, 1009):
            st = g1 if step % 2 == 0 else g2   # (the states take the steps in turn)
            for g in (g1, g2):
                g.execute("GT = %d" % (step * 200))
            st.execute("CLOCK = CLOCK + 0.2 SDUMP.srcStep()")
            st.execute('SDUMP.srcEvent("mpfever", "mpfever", "tick")')
            if step == (1006 if late else 1005):
                for i in range(6):
                    st.execute('jb("makeCustomEntity%sCmd", %d)' % ("Destroy" if i < 2 else "UpdateTransformation", i))
        g1.execute("SDUMP.srcWrite(21)")
        for g in (g1, g2):
            g.execute("CLOCK = CLOCK + 2 SDUMP.srcStep()")
        os.makedirs(os.path.join(tmp, folder))
        with open(os.path.join(tmp, folder, "drift_21_src.txt"), "w", encoding="utf-8", newline="\n") as f:
            f.write(d["d\\drift_21_src.txt"])
        with open(os.path.join(tmp, folder, "drift_21_steps.txt"), "w", encoding="utf-8", newline="\n") as f:
            for s in range(1000, 1009):
                f.write("step %d queue 5 6 7 adds %d rems %d set 1\n" % (s, 0, 2 if s == (1007 if late else 1006) else 0))
        with open(os.path.join(tmp, folder, "drift_21_ops.txt"), "w", encoding="utf-8", newline="\n") as f:
            f.write("%d c6 script -\n" % (1006 if late else 1005))
        return d

    game("A", False), game("B", True)
    said = []
    res = drift_diff.compare(os.path.join(tmp, "A"), os.path.join(tmp, "B"), None, said.append)
    text = "\n".join(said)
    check("drift_diff: the first differing step of the rings is 1006", res is not None and res["first_ops_step"] == 1006, text)
    check("  it prints who sent what around it, a step that is not the same marked",
          ("step 1005: A commands %s x6, custom entity destroy %s x2, custom entity move %s x4, event mpfever mpfever/tick x1 | B event mpfever mpfever/tick x1   <- NOT THE SAME" % (JB, JB, JB)) in text, text)
    check("  and the first step whose notes differ, of the steps both games hold", res.get("src_first") == 1005 and "FIRST STEP WHOSE NOTES DIFFER: 1005" in text, text)
    check("  a script's custom entity commands since the load, per game",
          ("A, custom entity commands since the load: %s create 0 destroy 2 move 4 state 0" % JB) in text and res["src_totals"][1] == {JB: [0, 2, 4, 0]}, text)
    check("  both states' parts were there: nothing said missing", "one Lua state's part only" not in text and "no file" not in text, text)
    # one game without the file (an older version), and a part missing
    os.remove(os.path.join(tmp, "B", "drift_21_src.txt"))
    said = []
    drift_diff.compare(os.path.join(tmp, "A"), os.path.join(tmp, "B"), None, said.append)
    check("  one game without the file: said, the other game's notes still printed",
          any("B: no file" in s for s in said) and any(s.startswith("  step 1005: A commands") for s in said), said)
    os.remove(os.path.join(tmp, "A", "drift_21_src.txt"))
    said = []
    check("  neither: as before, nothing about it", drift_diff.compare(os.path.join(tmp, "A"), os.path.join(tmp, "B"), None, said.append) is not None
          and not any("who sent what" in s for s in said))
finally:
    shutil.rmtree(tmp, ignore_errors=True)

print("\n%d failure(s)" % len(failures) if failures else "\nall passed")
sys.exit(1 if failures else 0)
