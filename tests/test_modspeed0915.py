"""Offline test of the speed orders of a signalling mod, sent by the host's game only (0.9.15, #700, DET.mod.speed,
DET.installModCmds, G.modSpeedLast, G.modSpeedShip).

CF and Domenik, 2026-12-29, checks 142 and 144: "vehicles" apart by one train. The top speeds that the mod Signalisation SNCF
gives a braking train left at other steps on the two games: its script runs in two Lua states, one batch of steps each in turn,
the batches are not as long on both games, and it remembers per state. Now the host's game alone sends them, every game applies
them at the same step.
The real code of the bridge runs through lupa: the simulation's part on a host and on a client, then the host's shipping.
Run: python tests/test_modspeed0915.py
"""
import os
import re
import sys

try:
    import lupa.lua52 as lupa
except ImportError:
    print("lupa is not installed (pip install lupa): test skipped")
    sys.exit(0)

HERE = os.path.dirname(os.path.abspath(__file__))
CONTENT = os.path.join(HERE, "..", "mod", "mpfever_1", "content")
fails = []


def check(cond, name, got=""):
    print(("ok   " if cond else "FAIL ") + name + (f" ({got})" if got != "" and not cond else ""))
    if not cond:
        fails.append(name)


bridge = open(os.path.join(CONTENT, "mpfever_bridge.script.lua"), encoding="utf-8").read().replace("\r\n", "\n")
common = open(os.path.join(CONTENT, "mpfever_common.lua"), encoding="utf-8").read().replace("\r\n", "\n")
i = bridge.index("DET.mod = { hostOnly")
sim = bridge[i:bridge.index("\nend\n", bridge.index("function DET.installModCmds()", i)) + 5]
j = bridge.index("G.modSpeedLast = function(list)")
ship = bridge[j:bridge.index("\nend\n", bridge.index("G.modSpeedShip = function(p, now)", j)) + 5]

PRE = r'''
ENV = ENV or {}
os.getenv = function(k) return ENV[k] end
LOGGED = {}
function log(s) LOGGED[#LOGGED + 1] = s end
function gameTime() return 1000 end
BS = "/"
DET, SDUMP = {}, { src = { on = false, CUSTOM = {} } }
FILE, ENGINE = {}, {}
C = { ACTIVE = true, ROLE = ROLE0, DIR = "d", CUSTOM_ENTITY_FNS = {}, marshal = function(v) return v end,
  line = function(k, p) return p end, appendFile = function(path, p) FILE[#FILE + 1] = p end }
api = { cmd = {}, engine = {}, type = { ComponentType = {} } }
for _, n in ipairs({ "makeEntitySetNameCmd", "makeEntitySetColorCmd", "makeLineUpdateCmd", "makeVehicleSetModifiersCmd",
  "makeVehicleSetManualDepartureCmd", "makeScriptingSendEventCmd" }) do
  api.cmd[n] = function(...) return { n = n } end
end
api.cmd.sendCommand = function(cmd, cb) ENGINE[#ENGINE + 1] = cmd.n end
'''
RUN = r'''
DET.installModCmds()
ANSWERS = 0
function AS(src, code) local f = assert(load("return function(cb) " .. code .. " end", "@" .. src))() f(function(_, ok) if ok then ANSWERS = ANSWERS + 1 end end) end
function COUNTS() return #FILE, #ENGINE end
'''
SNCF = "signalisation_francaiseplus::/block_logic/block_logic.script.lua"
CAP = "api.cmd.sendCommand(api.cmd.makeVehicleSetModifiersCmd(77, { topSpeedScale = 0.4 }), cb)"
HOLD = "api.cmd.sendCommand(api.cmd.makeVehicleSetManualDepartureCmd(77, true), cb)"
FREE = 'api.cmd.sendCommand(api.cmd.makeScriptingSendEventCmd("", "VehicleModifier", "ChangeModifier", { entity = 77, id = "x", modifications = {} }), cb)'


def game(role, env=""):
    L = lupa.LuaRuntime(unpack_returned_tuples=True)
    L.execute(f'ROLE0 = "{role}"; ENV = {{}}; {env}')
    L.execute(PRE + sim + RUN)
    return L


def sent(L, src, code):
    a = L.eval("COUNTS()")
    L.eval("AS")(src, code)
    b = L.eval("COUNTS()")
    return b[0] - a[0], b[1] - a[1]   # written for the shipping, given to this game's engine


h, c = game("host"), game("client")
for code, what in ((CAP, "a top speed"), (HOLD, "a departure held"), (FREE, "the game's speed factor asked again")):
    check(sent(h, SNCF, code) == (1, 0), f"the host: {what} is written for the shipping, not applied at once")
    check(sent(c, SNCF, code) == (0, 0), f"a client: {what} of its own copy is dropped")
check(h.eval("ANSWERS") == 3 and c.eval("ANSWERS") == 3, "  the mod gets its answer on both")
check(h.eval("FILE[1].speed") is True and h.eval("FILE[1].args[2].topSpeedScale") == 0.4, "  marked as a speed order, its value kept")
for src, what in (("other_mod::/x.script.lua", "another mod"), ("::/vehicle/vehicle_modifier.script.tl", "the game's own script")):
    check(sent(h, src, CAP) == (0, 1) and sent(c, src, CAP) == (0, 1), f"{what}: applied at once by each game, as before")
OTHER = 'api.cmd.sendCommand(api.cmd.makeScriptingSendEventCmd("", "SPF", "config", { entity = 77 }), cb)'
check(sent(h, SNCF, OTHER) == (0, 1) and sent(c, SNCF, OTHER) == (0, 1), "the listed mod's other events: as before")
NAME = 'api.cmd.sendCommand(api.cmd.makeEntitySetColorCmd(5, { x = 1 }), cb)'
check(sent(h, "other_mod::/x.lua", NAME) == (1, 0) and h.eval("FILE[#FILE].speed") is None, "a mod's colour: from the host, as before")
o = game("client", 'ENV.MPFEVER_MODSPEED = "0"')
check(sent(o, SNCF, CAP) == (0, 1), "MPFEVER_MODSPEED=0: every game its own, as before")
o = game("client", 'ENV.MPFEVER_MODSPEEDMODS = "my_signals, b"')
check(sent(o, "my_signals_2::/a.lua", CAP) == (0, 0) and sent(o, SNCF, CAP) == (0, 0), "MPFEVER_MODSPEEDMODS: another mod listed too")

# the host's shipping
L = lupa.LuaRuntime(unpack_returned_tuples=True)
L.execute(r'''
SENT, LOGGED = {}, {}
function log(s) LOGGED[#LOGGED + 1] = s end
G = { rev = {}, me = "CF", oseq = 0, epoch = 3, session = {} }
R = { translateOut = function(fn, m, rev) assert(fn == "makeVehicleSetModifiersCmd"); m[1] = { __ref = true, k = "veh", id = m[1] } end }
function gameSpeed() return 1 end
function stampFor(t) return t + 400 end
function pausedStamp(t) return t end
function send(k, a) SENT[#SENT + 1] = a end
QUEUED = {}
function queueLocal(a) QUEUED[#QUEUED + 1] = a end
''' + ship + r'''
function cap(e, v) return { speed = true, fn = "makeVehicleSetModifiersCmd", args = { n = 2, e, { topSpeedScale = v } } } end
function ev(e) return { speed = true, fn = "makeScriptingSendEventCmd", args = { n = 4, "", "VehicleModifier", "ChangeModifier", { entity = e } } } end
LIST = G.modSpeedLast({ cap(1, 0.9), cap(2, 0.5), { fn = "makeEntitySetNameCmd", args = { 1, "a" } }, cap(1, 0.8), ev(1), cap(1, 0.7) })
''')
check(L.eval("#LIST") == 4 and L.eval("LIST[1].args[1]") == 2 and L.eval("LIST[2].fn") == "makeEntitySetNameCmd"
      and L.eval("LIST[3].fn") == "makeScriptingSendEventCmd" and L.eval("LIST[4].args[2].topSpeedScale") == 0.7,
      "of several top speeds of one train between two frames, the newest only; the rest in its order")
L.execute("G.modSpeedShip(cap(1, 0.7), 5000); G.modSpeedShip(ev(9), 5000)")
check(L.eval("#SENT") == 2 and L.eval("#QUEUED") == 2 and L.eval("SENT[1].at") == 5400 and L.eval("QUEUED[1] == SENT[1]"),
      "shipped at once, for the same step on every game, the host's too")
check(L.eval("SENT[1].tok") == "mod" and L.eval("SENT[1].speed") is True and L.eval("SENT[1].co") is None,
      "  no company named: the trains of every company")
check(L.eval("SENT[1].args[1].opt") is True and L.eval("SENT[2].args[4].entity.id") == 9 and L.eval("SENT[2].args[4].entity.opt") is True,
      "  the train as a reference that may be gone (sold since), in the event too")
L.execute("G.session.resync = true; G.modSpeedShip(cap(1, 0.6), 5000)")
check(L.eval("#SENT") == 2, "  nothing during a resynchronisation")

m = re.search(r'elseif a\.tok == "mod" and a\.speed and type\(a\.args\) == "table" then\n(.*?)\n\telseif \(a\.tok == "mod" or nameGuard\)', bridge, re.S)
check(m is not None and "TRANSPORT_VEHICLE" in m.group(1) and "a.args[4].entity" in m.group(1) and "C.modSkipNote" in m.group(1),
      "every game applies it on a vehicle only, and says a skip as the mods' other commands")
check('makeVehicleSetModifiersCmd = { false, "VehicleModifiers" }' in common
      and 'VehicleModifiers = { "api.type.TransportVehicle.Modifiers" }' in common, "the factors made anew as the game's own type")
print("OK" if not fails else f"{len(fails)} FAILED")
sys.exit(1 if fails else 0)
