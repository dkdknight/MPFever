"""Offline test: the game's balloons are made at the same step on every game (0.9.12, G.funEvent / G.funShip).

The autotest of 2026-12-23 (Test Leawood, two games, x4): the first step whose entities differed, 872063, had the holiday
balloon (entity 318702) on the host only; the client made it at step 872067. The game's holiday_balloon.script (and the Deluxe
pack's balloon.script) decide the spawn in their guiUpdate, each game on its own, and send
makeScriptingSendEventCmd("", "FunElements", "spawnHolidayBalloon", {}) from the game scripts' interface state: a command of
that game alone. 0.2 to 0.8 year after every load, between 2026-12-17 and 2027-01-06 for the holiday balloon.
  - such an event of the interface state is shipped by the HOST's game as an interface command (act_req), with the place the
    balloon starts from, and dropped on a client's game and during a resynchronisation;
  - other events and other commands are left alone; MPFEVER_FUNLOCAL=1: nothing is taken;
  - the place is the game's own getRandomEdge (the wind's edge, the scripts' scale), never nil;
  - the wrapper of the game scripts' interface commands asks G.funEvent before the mods' rules;
  - the autotest scenario funspawn exists and loads the module.
Needs lupa (pip install lupa). Run: python tests/test_funspawn0912.py
"""
import os, re, sys

try:
    import lupa.lua52 as lupa
except ImportError:
    print("lupa is not installed (pip install lupa): test skipped")
    sys.exit(0)

HERE = os.path.dirname(os.path.abspath(__file__))
CONTENT = os.path.join(HERE, "..", "mod", "mpfever_1", "content")
bridge = open(os.path.join(CONTENT, "mpfever_bridge.script.lua"), encoding="utf-8").read().replace("\r\n", "\n")
auto = open(os.path.join(CONTENT, "mpfever_autotest.lua"), encoding="utf-8").read().replace("\r\n", "\n")
fails = []


def check(cond, name):
    print(("ok   " if cond else "FAIL ") + name)
    if not cond:
        fails.append(name)


m = re.search(r"^G\.funEvent = function\(.*?^G\.funShip = function\(.*?^end\n", bridge, re.S | re.M)
check(m is not None, "G.funEvent .. G.funShip found")
if not m:
    sys.exit(1)


def runtime(env=None):
    L = lupa.LuaRuntime(unpack_returned_tuples=True)
    L.execute('''
    G = {}; LOG = {}; ENV = {}; SENT = {}
    os.getenv = function(k) return ENV[k] end
    function L(s) LOG[#LOG + 1] = s end
    C = {}
    C.line = function(kind, p) return { kind = kind, p = p } end
    function send(line) SENT[#SENT + 1] = line end
    function world() return { -8000, -6000, 8000, 6000 }, { x = 0.6, y = 0.8 } end
    SEQ = { 0.25, 0.9 }; RI = 0
    function rnd() RI = RI + 1; return SEQ[(RI - 1) % #SEQ + 1] end
    function ev(name, param) return { name = "makeScriptingSendEventCmd", args = { n = 4, "", "FunElements", name, param } } end
    H = { seq = 7, tok = "gsmod-1-Host", pending = {} }
    ''')
    for k, v in (env or {}).items():
        L.execute('ENV["%s"] = "%s"' % (k, v))
    L.execute(m.group(0))
    return L


L = runtime()
check(L.eval('G.funEvent(ev("spawnHolidayBalloon", {}))') == "spawnHolidayBalloon", "the holiday balloon's event is taken")
check(L.eval('G.funEvent(ev("spawnBalloon", {}))') == "spawnBalloon", "the Deluxe pack's balloon event is taken")
check(L.eval('G.funEvent({ name = "makeScriptingSendEventCmd", args = { n = 4, "", "Notifications", "add", {} } })') is None, "another script's event is left alone")
check(L.eval('G.funEvent({ name = "makeWorldBuildProposalCmd", args = { n = 1, {} } })') is None, "another command is left alone")
check(L.eval('G.funEvent(nil)') is None, "no tag: left alone")
check(runtime({"MPFEVER_FUNLOCAL": "1"}).eval('G.funEvent(ev("spawnHolidayBalloon", {}))') is None, "MPFEVER_FUNLOCAL=1: nothing is taken")

check(L.eval('(G.funVerdict("host", false))') == "send", "the host's game sends")
check(L.eval('(G.funVerdict("client", false))') == "drop", "a client's game does not")
check(L.eval('(G.funVerdict("host", true))') == "drop", "nothing during a resynchronisation")

# the host ships: one act_req, the hook's token and next id, the event with a place
check(L.eval('G.funShip(H, ev("spawnHolidayBalloon", {}), { role = "host" }, L, send, world, rnd)') == "send", "host: shipped")
check(L.eval("#SENT") == 1 and L.eval("SENT[1].kind") == "act_req", "host: one act_req")
check(L.eval("SENT[1].p.tok") == "gsmod-1-Host" and L.eval("SENT[1].p.id") == 8 and L.eval("H.seq") == 8, "host: the hook's token, the next id")
check(L.eval("SENT[1].p.fn") == "makeScriptingSendEventCmd" and L.eval("SENT[1].p.args.n") == 4 and L.eval("SENT[1].p.args[1]") == ""
      and L.eval("SENT[1].p.args[2]") == "FunElements" and L.eval("SENT[1].p.args[3]") == "spawnHolidayBalloon", "host: the game's own event")
# rnd: u = 0.25, then 0.9 >= 0.5: the wind's y > 0 -> the south edge, x = minX + u * width, scaled 0.42
px, py, pz = L.eval("SENT[1].p.args[4].position.x"), L.eval("SENT[1].p.args[4].position.y"), L.eval("SENT[1].p.args[4].position.z")
check(abs(px - (0.42 * -8000 + 0.25 * 0.42 * 16000)) < 0.06 and abs(py - 0.42 * -6000) < 0.06 and pz == 200, "host: the place is the game's own edge draw, scale 0.42 (%s, %s, %s)" % (px, py, pz))
check(L.eval("H.fun.sent") == 1 and L.eval("H.fun.dropped") == 0, "host: counted")
check(any("shipped as gsmod-1-Host#8" in s for s in L.eval("LOG").values()), "host: logged")

# the Deluxe balloon: the whole map (scale 1); a position given by the sender is kept
L.execute('RI = 0; G.funShip(H, ev("spawnBalloon", nil), { role = "host" }, L, send, world, rnd)')
check(abs(L.eval("SENT[2].p.args[4].position.x") - (-8000 + 0.25 * 16000)) < 0.06 and L.eval("SENT[2].p.args[4].position.y") == -6000, "Deluxe balloon: the whole map's edge")
L.execute('G.funShip(H, ev("spawnBalloon", { position = { x = 50, y = 60, z = 210 } }), { role = "host" }, L, send, world, rnd)')
check(L.eval("SENT[3].p.args[4].position.x") == 50 and L.eval("SENT[3].p.args[4].position.z") == 210, "a place given with the event is kept")
# the world cannot be read: shipped without a place
L.execute('G.funShip(H, ev("spawnBalloon", {}), { role = "host" }, L, send, function() error("no terrain") end, rnd)')
check(L.eval("#SENT") == 4 and L.eval("SENT[4].p.args[4].position") is None, "no map to read: shipped without a place")

# a client, and a resynchronisation: nothing shipped
n = L.eval("#SENT")
check(L.eval('G.funShip(H, ev("spawnHolidayBalloon", {}), { role = "client" }, L, send, world, rnd)') == "drop" and L.eval("#SENT") == n, "client: not sent")
check(L.eval('G.funShip(H, ev("spawnHolidayBalloon", {}), { role = "host", resync = true }, L, send, world, rnd)') == "drop" and L.eval("#SENT") == n, "resynchronisation: not sent")
check(L.eval("H.fun.dropped") == 2 and L.eval("H.seq") == 11, "drops counted, no id taken")

# the edge draw never returns nil (the game's own does without wind along the axis drawn)
for wind in ("{ x = 0, y = 0 }", "{ x = 1, y = 0 }", "{ x = 0, y = -1 }", "{ x = -1, y = 0 }", "{ x = -0.7, y = 0.7 }"):
    for seq in ("{ 0.1, 0.1 }", "{ 0.9, 0.9 }"):
        L.execute("SEQ = %s; RI = 0; P = G.funEdge({ -100, -50, 100, 50 }, %s, 1, rnd)" % (seq, wind))
        ok = L.eval("P ~= nil and P.z == 200 and P.x >= -100 and P.x <= 100 and P.y >= -50 and P.y <= 50 and (math.abs(P.x) == 100 or math.abs(P.y) == 50)")
        check(bool(ok), "edge draw for wind %s, draws %s: on the map's edge" % (wind, seq))

# the wrapper asks before the mods' rules; the scenario
w = bridge.index("api.cmd.sendCommand = function(cmd, cb, progress)")
check(0 < bridge.find("if G.funEvent(tag) then", w) < bridge.find("local mods = G.gsSources(getinfo, MA.isModSource)", w), "the interface state's wrapper asks G.funEvent before the mods' rules")
check("return origSend(cmd, cb, progress)" in bridge[bridge.find("if G.funEvent(tag) then", w):bridge.find("local mods = G.gsSources(getinfo, MA.isModSource)", w)], "a failure to ship leaves the event to the game")
check("H.funspawn = function(from, p)" in auto, "the autotest scenario funspawn exists")
kinds = re.search(r"G\.AUTOTEST_KINDS = \{\}\nfor n in \((.*?)\):gmatch", bridge, re.S)
check(kinds is not None and "funspawn" in re.findall(r"[a-z_0-9]+", kinds.group(1)), "'funspawn' loads the module (G.AUTOTEST_KINDS)")
lua = lupa.LuaRuntime(unpack_returned_tuples=True)
okc, err = lua.eval("function(src) local f, e = (loadstring or load)(src, '=x'); return f ~= nil, e end")(auto)
check(bool(okc), "mpfever_autotest.lua compiles" + ("" if okc else " (" + str(err) + ")"))

print()
if fails:
    print("FAILED: " + str(len(fails)))
    sys.exit(1)
print("ALL OK")
