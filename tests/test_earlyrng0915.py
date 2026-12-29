"""Offline test of the shared draws put in place before a new Lua state's first script (0.9.15, #700: mpfever_early.lua, early()
and installRandom in mpfever_bridge.script.lua, the native module's prefix).

CF and Domenik, 2026-12-29: at the first step of a Lua state the engine made in the middle of the game (step 162902 on Domenik's
game), a town built there and not on CF's: town_growth.script.tl seeds math.random with the game time and builds when the draw is
under a fraction, and it is updated before MPFever's script. The state's first draw was the game's own generator's, the other
game's was MPFever's. Then every new entity had another number.
The model: a town that builds when the draw is under a fraction, on a game that goes on with its state and on one whose state is
new, with and without the early part; then the script loaded a second time in the same state, as the engine does.
Run: python tests/test_earlyrng0915.py
"""
import json
import os
import re
import sys

try:
    import lupa.lua52 as lupa
except ImportError:
    print("lupa is not installed (pip install lupa): test skipped")
    sys.exit(0)

HERE = os.path.dirname(os.path.abspath(__file__))
MOD = os.path.join(HERE, "..", "mod", "mpfever_1")
fails = []


def check(cond, name, got=""):
    print(("ok   " if cond else "FAIL ") + name + (f" ({got})" if got != "" and not cond else ""))
    if not cond:
        fails.append(name)


def read(*p):
    return open(os.path.join(HERE, "..", *p), encoding="utf-8-sig").read().replace("\r\n", "\n")


bridge = read("mod", "mpfever_1", "content", "mpfever_bridge.script.lua")
early = read("mod", "mpfever_1", "content", "mpfever_early.lua")
native = read("native", "mpfever_native.cpp")
a = bridge.index("local DET = {}\nlocal function installRandom()")
b = bridge.index("-- (0.7.13, #172, the review of the night's fix) game_time.gs's answer")
block = bridge[a:b]
e = re.search(r"^local function early\(\)\n.*?^end\n", bridge, re.S | re.M)
check(e is not None and "\t\tearly = early,\n" in bridge, "the bridge gives its early()")

PRE = r'''
ENV = { MPFEVER_DIR = "x" }
os.getenv = function(k) return ENV[k] end
LOGGED = {}
function log(s) LOGGED[#LOGGED + 1] = s end
print = function(s) LOGGED[#LOGGED + 1] = s end
T = 32580400
function gameTime() return T end
C = { ACTIVE = true }
api = { cmd = {} }
game = {}
LOADS = 0
'''
# one copy of the bridge's part, as the engine loads it (its own DET each time)
COPY = "return function()\n" + block + "\nDET.installTownRatings = function() RATINGS = (RATINGS or 0) + 1 end\nDET.installSkySpeed = function() end\n" + (e.group(0) if e else "") + r'''
return { early = early, install = installRandom, det = DET }
end
'''
TOWN = r'''
-- town_growth.script.tl:68-69
function TOWN() math.randomseed(T) return math.random() end
'''


def state(env=""):
    L = lupa.LuaRuntime(unpack_returned_tuples=True)
    L.execute(PRE + env)
    L.globals().NEW = L.execute(COPY)
    L.execute(r'''
      loaderHelper = { useFn = function(self, ref) LOADS = LOADS + 1; assert(ref == "mpfever_1::/mpfever_bridge.script@early", ref)
        game["mpfever_1::/mpfever_bridge.script"] = NEW() end }
      TOWNFN = assert(load(TOWNSRC or "", "=town"))
    ''')
    L.globals().TOWNSRC = TOWN
    L.execute('assert(load(TOWNSRC, "@town_growth.script.tl"))()')
    L.globals().EARLYSRC = early
    # as the native module makes the engine load the step's first script: the file inside a function, what it gives handed on
    L.globals().PREFIX = prefix
    L.globals().SUFFIX = suffix
    L.execute(r'''
      require = function(p) assert(p == "mpfever_1::/mpfever_early.lua", p) return assert(load(EARLYSRC, "@mpfever_early.lua"))() end
      ACH = "local ret = { update = function(a, b) UPDATES = (UPDATES or 0) + 1 return a end, guiUpdate = function() end } return ret -- end"
      function LOADFIRST() return assert(load(PREFIX .. ACH .. SUFFIX, "@achievements.script.tl"))() end
      function EARLY() FIRST = LOADFIRST() return FIRST.update(7) end
    ''')
    return L


def cstr(name):
    m = re.search(r'static const char ' + name + r'\[\] = "(.*)";\n', native)
    return m.group(1).replace('\\n', "\n").replace('\\"', '"') if m else ""


prefix, suffix = cstr("EARLY_PREFIX"), cstr("EARLY_SUFFIX")
check(bool(prefix and suffix), "the native module's text around the file")

old = state()
old.execute("B = NEW(); B.install()")
want = old.eval("TOWN()")
new = state()
check(new.eval("TOWN()") != want, "a new state's first draw without the early part: another number (the bug)")
new = state()
new.execute("local h = loaderHelper; loaderHelper = false; FIRST = LOADFIRST(); loaderHelper = h")
check(new.eval("LOADS") == 0 and new.eval("#LOGGED") == 0, "the file loaded ahead, the game's loader not there yet: nothing done, nothing said")
check(new.eval("FIRST.update(7)") == 7 and new.eval("UPDATES") == 1, "  its first update runs as the game wrote it")
check(new.eval("TOWN()") == want, "with it: the same draw as on the game whose state goes on", new.eval("LOGGED[1]"))
check(new.eval("RATINGS") == 1, "  the towns' ratings in steps from the first step too")
new.execute("FIRST.update(7); EARLY()")
check(new.eval("LOADS") == 1 and new.eval("UPDATES") == 3, "  once per state")
new.execute('game["mpfever_1::/mpfever_bridge.script"] = nil; package.loaded["mpfever_early_wrap"] = nil; package.loaded["mpfever_det"] = nil')
new.execute('ENV.MPFEVER_DIR = "x"; game["mpfever_1::/mpfever_bridge.script"] = { early = function() READY = true end }; EARLY()')
check(new.eval("READY") is True and new.eval("LOADS") == 1, "  a bridge the engine has loaded already is the one used")
new = state()
new.execute("EARLY()")

# the engine loads the bridge again: the same draws go on, their counts kept
seq = r'''
function DRAWS(n) local s = {} for i = 1, n do s[i] = string.format("%.12f", math.random()) end return table.concat(s, " ") end
'''
old.execute(seq)
new.execute(seq)
o1, o2 = old.eval("DRAWS(3)"), old.eval("DRAWS(3)")
n1 = new.eval("DRAWS(3)")
new.execute("SECOND = NEW(); R0 = math.random; SECOND.install()")
n2 = new.eval("DRAWS(3)")
check(new.eval("math.random == R0"), "a second copy of the script in the state takes over the first one's draws")
check((o1, o2) == (n1, n2), "  the counts go on (the same draws as the other game's)", (o2, n2))
new.execute('P = SECOND.det.ctxEnter("loan|x"); IN1 = math.random(1000000); SECOND.det.ctxLeave(P)')
old.execute('P = B.det.ctxEnter("loan|x"); IN1 = math.random(1000000); B.det.ctxLeave(P)')
check(new.eval("IN1") == old.eval("IN1"), "  the draws of an event's context (#470) still counted from the event")
new.execute("SECOND.install()")
check(new.eval("math.random == R0"), "  installed again at each update: nothing changes")

for env, what in (('ENV.MPFEVER_EARLYRNG = "0"', "MPFEVER_EARLYRNG=0"), ("ENV.MPFEVER_DIR = nil", "a game MPFever did not start"),
                  ):
    L = state(env)
    L.execute("EARLY()")
    check(L.eval("LOADS") == 0 and L.eval("TOWN()") != want, f"{what}: nothing is changed")
L = state()
L.execute('require = function() error("no such file") end; EARLY()')
check(L.eval("UPDATES") == 1 and "no such file" in str(L.eval("LOGGED[1]")), "the mod's file cannot be loaded: the game's script runs as it is, said once")
check(L.eval('type(assert(load(PREFIX .. "x = 1" .. SUFFIX))())') == "nil", "  a file that gives nothing: nothing")

check('EndsWith(chunkname, "game_mechanics/achievements/achievements.script.tl") && !EnvIsZero("MPFEVER_EARLYRNG")' in native
      and "EARLY_PREFIX, sizeof(EARLY_PREFIX) - 1, EARLY_SUFFIX, sizeof(EARLY_SUFFIX) - 1" in native and 'mpfever_1::/mpfever_early.lua' in native,
      "the native module puts it around the step's first script")
check("mpfever_early.lua" in json.loads(read("mod", "mpfever_1", "_content.json"))["files"], "the mod lists the file (the game finds it)")
check("\\" not in early, "no backslash in the file")
print("OK" if not fails else f"{len(fails)} FAILED")
sys.exit(1 if fails else 0)
