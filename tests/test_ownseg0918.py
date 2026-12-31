"""Offline test (0.9.18, #670): a mod's script and a station's own pieces.

barta and KnightGyuri, 2026-12-25 16:51:50: Advanced Station Builder's build to move its tracks was refused by the engine, but the
mod was told "built"; it then found no track of its own and put its signals on the station's own pieces. The engine replaced them,
the station kept the old numbers: the game stopped, and the savegame kept a station nobody can open or demolish (autotest "ownseg").
  - R.ownedPiece (mpfever_refs.lua): the piece of a construction the build replaces without the construction itself;
  - the game scripts' hook (G.installGsMods): such a build is not shipped, the mod is told "refused" on the next frame; any other
    build goes; MPFEVER_GSOWNSEG=0: shipped, as before (the bug);
  - C.engineRefuses and G.gsAnswer: a build the engine refuses is said refused to the mod; MPFEVER_GSVERDICT=0: "built", as before.
Needs lupa (pip install lupa). Run: python tests/test_ownseg0918.py
"""
import os, re, sys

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


bridge = open(os.path.join(CONTENT, "mpfever_bridge.script.lua"), encoding="utf-8").read()
i = bridge.find("G.gsHook = function()")
j = bridge.find("\nend\n", bridge.find("G.gsAnswer = function(r)", i)) + 5
check(i > 0 and j > i, "G.installGsMods found")
code = bridge[i:j]
modauto = open(os.path.join(CONTENT, "mpfever_modauto.lua"), encoding="utf-8").read()

RC = "@advanced_station_builder::/signals.lua"


def runtime(role="host", env=None, frames=True):
    L = lupa.LuaRuntime(unpack_returned_tuples=True)
    L.execute('''
    ENV = {}
    os.getenv = function(k) return ENV[k] end
    LINES, LOG, NATIVE = {}, {}, {}
    function log(s) LOG[#LOG + 1] = s end
    BS = "/"
    MODAUTO = (function() %s end)()
    function ug_require(p) if p == "mpfever_modauto.lua" then return MODAUTO end error("no " .. p) end
    ORIG = { }
    C = { ROLE = "%s", ACTIVE = true, NAME = "Knight-HD2", DIR = "D",
      FACTORIES = { "makeScriptingSendEventCmd", "makeWorldBuildProposalCmd" },
      origCmds = function() return ORIG end,
      marshal = function(v) return v end,
      appendFile = function(path, line) LINES[#LINES + 1] = { path = path, line = line } return true end,
      line = function(kind, p) return { kind = kind, p = p } end }
    R = { CO = { mode = "shared" }, translateOut = function() end, ownerOf = function() return nil end }
    CO = { idOfEntity = function(reg, e) return e end }
    G = { myCo = 1, rev = {}, session = {} }
    local function factory(name) return function(...) return { cmd = name, args = { ... } } end end
    api = { cmd = { makeScriptingSendEventCmd = factory("event"), makeWorldBuildProposalCmd = factory("build") } }
    api.cmd.sendCommand = function(cmd, cb) NATIVE[#NATIVE + 1] = cmd.cmd; if cb then cb("native", true) end end
    ORIG.sendCommand = api.cmd.sendCommand
    STACK = {}
    debug = { getinfo = function(lv, what) local s = STACK[lv - 2] if not s then return nil end return { source = s, what = s == '=[C]' and 'C' or 'Lua' } end }
    ''' % (modauto, role))
    if frames:
        # the bridge's frame queue (G.waits, G.frames, run by G.guiUpdateBody)
        L.execute('''
        G.waits, G.frames = {}, 0
        function FRAME()
          G.frames = G.frames + 1
          local cur = G.waits
          G.waits = {}
          for _, w in ipairs(cur) do if G.frames >= w.at then w.fn() else G.waits[#G.waits + 1] = w end end
        end''')
    for k, v in (env or {}).items():
        L.execute('ENV["%s"] = "%s"' % (k, v))
    L.execute(code)
    L.execute("G.installGsMods()")
    return L


refs = open(os.path.join(CONTENT, "mpfever_refs.lua"), encoding="utf-8").read().replace("\r\n", "\n")
owned = re.search(r"^function R\.ownedPiece\(p\)\n.*?^end\n", refs, re.S | re.M)
check(owned is not None, "R.ownedPiece found")
# station 500 owns the pieces 10 and 11, its part 501 the piece 12; 20 is a plain track
WORLD = """
api.engine = { system = { streetConnectorSystem = {
  getConstructionEntityForEdge = function(e) return ({ [10] = 500, [11] = 500, [12] = 501 })[e] or -1 end,
  getConstructionEntityForSubconstruction = function(c) return c == 501 and 500 or -1 end } } }
function P(edges, cons) return { streetProposal = { edgesToRemove = edges }, constructionsToRemove = cons or {} } end
"""


def world(env=None):
    L = runtime(env=env)
    L.execute(WORLD + owned.group(0))
    return L


def send(L, p):
    L.execute('STACK = { "%s", "%s" }' % (RC, RC))
    L.execute('package.loaded["mpfever_local_activity"] = os.clock()')
    L.execute("LINES, ANSWER, CALLS = {}, nil, 0")
    L.execute("api.cmd.sendCommand(api.cmd.makeWorldBuildProposalCmd(" + p + "), function(_, ok) CALLS = CALLS + 1; ANSWER = ok end)")
    return len(L.eval("LINES"))


L = world()
own = lambda p: L.eval("R.ownedPiece(" + p + ")")
check(own("P({ 20, 11 })") == (11, 500), "a station's own piece is named, with its station", own("P({ 20, 11 })"))
check(own("P({ 12 })") == (12, 501), "a piece of a part of the station too")
check(own("P({ 20 })") == (None, None) and own("P({ -3 })") == (None, None), "a plain track, a new piece: nothing")
check(own("P({ 10, 12 }, { 500 })") == (None, None), "the station replaced by the same build: nothing")
check(own("{}") == (None, None) and own("nil") == (None, None), "another kind of proposal: nothing, no error")
check(send(L, "P({ 20, 11 })") == 0, "the script's build on a station's piece is not shipped")
check(L.eval("ANSWER") is None, "  not answered inside sendCommand")
L.execute("FRAME()")
check(L.eval("ANSWER") is False and L.eval("CALLS") == 1, "  the mod is told it is refused, once, on the next frame", L.eval("ANSWER"))
check(any("refused: it replaces the piece 11 of the construction 500" in s for s in L.eval("LOG").values()), "  and the log says why")
check(send(L, "P({ 20 })") == 1 and L.eval("ANSWER") is None, "its build on a plain track is shipped, answered when applied")

seq = 'package.loaded["mpfever_gs_hook"]'
L.execute("G.gsAnswer({ tok = %s.tok, id = %s.seq, success = true })" % (seq, seq))
check(L.eval("ANSWER") is True, "applied and accepted: the mod is told built")
send(L, "P({ 20 })")
L.execute("G.gsAnswer({ tok = %s.tok, id = %s.seq, success = true, modRefused = true })" % (seq, seq))
check(L.eval("ANSWER") is False, "applied but refused by the engine: the mod is told refused")
L = world({"MPFEVER_GSOWNSEG": "0"})
check(send(L, "P({ 20, 11 })") == 1, "MPFEVER_GSOWNSEG=0: shipped, the station is left broken (the bug)")

er = re.search(r"^C\.engineRefuses = function\(cargs\)\n.*?^end\n", bridge.replace("\r\n", "\n"), re.S | re.M)
check(er is not None, "C.engineRefuses found")
L.execute("C.ser = function(v) return tostring(v) end\n" + er.group(0) + """
CRIT = true
api.engine.util = { proposal = { makeProposalData = function(p, ctx) assert(p == 1 and ctx == 2); return { errorState = { critical = CRIT, messages = "Construction not possible" } } end } }""")
check(L.eval("C.engineRefuses({ 1, 2 })") == "Construction not possible", "the engine's refusal is read, with its words")
check(L.eval("(function() CRIT = false; return C.engineRefuses({ 1, 2 }) end)()") is None, "a build it accepts: nothing")
check(L.eval("C.engineRefuses({ 5, 6 })") is None, "a proposal it cannot read: nothing, no error")
check(L.eval("(function() CRIT = true; ENV.MPFEVER_GSVERDICT = '0'; return C.engineRefuses({ 1, 2 }) end)()") is None, "MPFEVER_GSVERDICT=0: always told built (the bug)")
b = bridge.replace("\r\n", "\n")
k = b.index("modNo = C.engineRefuses(cargs)")
check('if isBuild and tostring(a.tok):sub(1, 6) == "gsmod-" then' in b[k - 200:k] and b.index("oks, errs = pcall(sendCommand, cmd)", k) - k < 400, "asked for a script's build only, right before it goes; the build goes all the same")

print(f"\n{len(fails)} failure(s)" if fails else "\nall passed")
sys.exit(1 if fails else 0)
