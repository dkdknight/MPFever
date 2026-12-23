"""Offline test: a build given in the game's own form has the signature of its capture (0.9.12, #638 #641; C.buildSig in
mpfever_common.lua, MPFEVER_SIGRAW).

#638 (nikla and BigManni, 2026-12-19 19:14) and #641 (nicoh and Max, 2026-12-19, 5 reloads in 65 minutes), both with the
Real Track Cant mod: its game script builds its "devers_render.con" pieces with a makeWorldBuildProposalCmd in the game's own
form (api.type.SimpleProposal: streetProposal, constructionsToAdd, constructionsToRemove), shipped as a "gsmod" action
(nikla:575). C.buildSig read only toAdd / toRemove (the capture's form): the action's signature was "0/0/0/0/0/0/0/0/0/0",
the engine's second application of it, captured, "0/0/0/0/0/0/0/0/7/0/devers_render.con@-3369,2494/...": every game shipped
the mod's build again as its own (nikla:576, BigManni#1:152), the others got it 23 steps late, and a game that had built
since left it out and the host's game was reloaded ("late build after another build").
  - the action in the game's form and its capture have the same signature (the seven pieces of nikla:575, in their order);
  - a removal in the game's form (entity ids) and the capture's references: the same build (C.sigSame);
  - a build with toAdd / toRemove keeps its signature (the capture's form comes first);
  - two mod builds of other places are still told apart;
  - C.rebuiltSig keeps the constructions of the game's form;
  - MPFEVER_SIGRAW=0: "0/0/0/0/0/0/0/0/0/0", as before;
  - the capture's comparison and the replays' signatures still go through C.buildSig;
  - the autotest scenario gscon exists and loads the module.
Needs lupa (pip install lupa). Run: python tests/test_sigraw0912.py
"""
import os, sys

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


src = open(os.path.join(CONTENT, "mpfever_common.lua"), encoding="utf-8").read().replace("\r\n", "\n")
bridge = open(os.path.join(CONTENT, "mpfever_bridge.script.lua"), encoding="utf-8").read().replace("\r\n", "\n")
a = src.index("function C.buildSig(m)")
b = src.index("-- Whether replaying a command can reach onPreBuildProposal")
code = src[a:b]

# the seven pieces of nikla:575 (#638), x and y as shipped
PLACES = [(-3369.4, 2494.1), (-3397.3, 2610.0), (-3371.7, 2315.3), (-3369.1, 2333.0), (-3366.5, 2468.4),
          (-3377.580078125, 2540.178955078125), (-3364.3, 2391.6)]
FILE = "devers_1::/construction/devers/devers_render.con"


def lua_con(x, y, extra=""):
    return ('{ fileName = "%s", name = "Einfache Gleise", params = { seed = 0 }, playerEntity = 9220, __ud = true, %s'
            'transf = { 1,0,0,0, 0,1,0,0, 0,0,1,0, %r, %r, 47.1, 1, __mat = true } }' % (FILE, extra, x, y))


def runtime(env=None):
    L = lupa.LuaRuntime(unpack_returned_tuples=True)
    L.execute('''
    ENV = {}
    os.getenv = function(k) return ENV[k] end
    CONS = {}
    api = { type = { ComponentType = { BASE_NODE = 1, CONSTRUCTION = 2 } }, engine = { getComponent = function(e, t)
      if t == 2 then return CONS[e] end; error("no node") end } }
    C = {}
    ''' + code)
    for k, v in (env or {}).items():
        L.execute('ENV["%s"] = "%s"' % (k, v))
    for i, (x, y) in enumerate(PLACES):
        L.execute('CONS[%d] = { fileName = "%s", transf = { 1,0,0,0, 0,1,0,0, 0,0,1,0, %r, %r, 47.1, 1 } }' % (9000 + i, FILE, x, y))
    return L


EMPTY_STREET = ('{ edgeObjectsToAdd = {}, nodesToAdd = {}, __ud = true, edgesToRemove = {}, node2rcType = {}, nodesToRemove = {}, '
                'edgesToAdd = {}, nodeConfigsToRemove = {}, edgeObjectsToRemove = {}, nodeConfigsToAdd = {} }')
EMPTY_PROP = ('{ addedSegments = {}, edgeObjectsToRemove = {}, frozenNodes = {}, removedNodes = {}, removedSegments = {}, '
              'nodeConfigsToAdd = {}, addedNodes = {}, nodeConfigsToRemove = {}, edgeObjectsToAdd = {} }')
cons = ", ".join(lua_con(x, y) for x, y in PLACES)
RAW_ADD = '{ old2new = {}, constructionsToRemove = {}, streetProposal = %s, __ud = true, constructionsToAdd = { %s } }' % (EMPTY_STREET, cons)
CAP_ADD = '{ proposal = %s, toAdd = { %s }, toRemove = {} }' % (EMPTY_PROP, cons)
WANT = "0/0/0/0/0/0/0/0/7/0/" + "/".join("devers_render.con@%s" % p for p in
                                         ["-3369,2494", "-3397,2610", "-3372,2315", "-3369,2333", "-3366,2468", "-3378,2540", "-3364,2392"])

L = runtime()
raw, cap = L.eval("C.buildSig(%s)" % RAW_ADD), L.eval("C.buildSig(%s)" % CAP_ADD)
check(cap == WANT, "the capture of nikla:575 reads as in the players' log", cap)
check(raw == cap, "the mod's action in the game's form has its capture's signature", raw)
check(raw != "0/0/0/0/0/0/0/0/0/0", "it no longer reads as a build of nothing", raw)

# the bridge's comparison at the capture, as captureNativeBuild does it
L.execute('''
function captured(list, sig)
  for i, s in ipairs(list) do
    if (C.sigSame and C.sigSame(s, sig)) or s == sig then table.remove(list, i); return "not shipped" end
  end
  return "shipped"
end
''')
L.globals().RAWSIG, L.globals().CAPSIG = raw, cap
check(L.eval('captured({ RAWSIG }, CAPSIG)') == "not shipped", "the engine's second application of the mod's build is not shipped again")
check(L.eval('(function() local l = { RAWSIG }; captured(l, CAPSIG); return captured(l, CAPSIG) end)()') == "shipped",
      "a third build alike at that time is still a build of its own (once, as before)")

# a removal: ids in the game's form, references in the capture
RAW_RM = '{ streetProposal = %s, constructionsToAdd = {}, constructionsToRemove = { 9000, 9005 } }' % EMPTY_STREET
CAP_RM = ('{ proposal = %s, toAdd = {}, toRemove = { { k = "con", f = "%s", p = { x = -3369.4, y = 2494.1 } }, '
          '{ k = "con", f = "%s", p = { x = -3377.58, y = 2540.18 } } } }' % (EMPTY_PROP, FILE, FILE))
rr, cr = L.eval("C.buildSig(%s)" % RAW_RM), L.eval("C.buildSig(%s)" % CAP_RM)
check(rr.startswith("0/0/0/0/0/0/0/0/0/2/|rm|"), "a removal in the game's form counts its constructions", rr)
L.globals().X, L.globals().Y = rr, cr
check(L.eval("C.sigSame(X, Y)") is True, "a removal in the game's form and its capture: the same build", rr + " | " + cr)
OTHER_RM = '{ streetProposal = %s, constructionsToRemove = { 9001, 9002 } }' % EMPTY_STREET
L.globals().Y = L.eval("C.buildSig(%s)" % OTHER_RM)
check(L.eval("C.sigSame(X, Y)") is not True, "two removals of other constructions are told apart")
GONE_RM = '{ streetProposal = %s, constructionsToRemove = { 777, 778 } }' % EMPTY_STREET
L.globals().Y = L.eval("C.buildSig(%s)" % GONE_RM)
check(L.eval("C.sigSame(X, Y)") is True, 'a removal whose constructions are not known here reads "?" and matches any (as before)')

# the capture's form comes first; other places are other builds
both = L.eval('C.buildSig({ proposal = %s, toAdd = { %s }, constructionsToAdd = { %s } })' % (EMPTY_PROP, lua_con(1, 2), cons))
check(both == "0/0/0/0/0/0/0/0/1/0/devers_render.con@1,2", "toAdd, when given, is the one read", both)
o1 = L.eval('C.buildSig({ streetProposal = %s, constructionsToAdd = { %s } })' % (EMPTY_STREET, lua_con(10, 20)))
o2 = L.eval('C.buildSig({ streetProposal = %s, constructionsToAdd = { %s } })' % (EMPTY_STREET, lua_con(30, 40)))
check(o1 != o2 and o1.endswith("@10,20"), "two mod builds of other places are told apart", o1 + " | " + o2)
plain = L.eval('C.buildSig({ proposal = { addedNodes = { 1, 2 }, addedSegments = { 1, 2, 3 }, removedSegments = { 1 } } })')
check(plain == "2/0/3/1/0/0/0/0/0/0", "a street build keeps its signature", plain)

# the rebuilt form keeps the constructions
rb = L.eval('C.rebuiltSig({ streetProposal = { edgesToAdd = { 1 }, nodeConfigsToAdd = { 1, 2 } }, constructionsToAdd = { %s } }, { add = {}, rm = {} })'
            % lua_con(10, 20))
check(rb == "0/0/1/0/0/0/0/0/1/0/devers_render.con@10,20", "C.rebuiltSig keeps the constructions of the game's form", rb)

# the switch
Lo = runtime({"MPFEVER_SIGRAW": "0"})
check(Lo.eval("C.buildSig(%s)" % RAW_ADD) == "0/0/0/0/0/0/0/0/0/0", "MPFEVER_SIGRAW=0: a build of nothing, as before")
check(Lo.eval("C.buildSig(%s)" % CAP_ADD) == WANT, "MPFEVER_SIGRAW=0: the capture's form unchanged")

# the bridge still compares through C.buildSig
check("pcall(C.buildSig, compact)" in bridge, "the capture's comparison goes through C.buildSig")
check(bridge.count("pcall(C.buildSig, ") >= 4, "the replays' signatures go through C.buildSig")
check('os.getenv("MPFEVER_SIGRAW") ~= "0"' in src, "the switch MPFEVER_SIGRAW is read")

# the autotest scenario that sends a game script's construction build
import re
auto = open(os.path.join(CONTENT, "mpfever_autotest.lua"), encoding="utf-8").read()
check("H.gscon = function(from, p)" in auto, "the autotest scenario gscon exists")
# (2026-12-23) a scenario never writes into a component's own matrix or params: C.plain alone hands back the userdata,
# and gscon moved its SOURCE depot on one game only (conParams/constructions apart). Copies go through C.marshal.
check(re.search(r"C\.plain\((s|tpl)\.c\.(transf|params)\)", auto) is None,
      "no scenario edits a construction component's own transf/params (copy through C.marshal)")
kinds = re.search(r'G\.AUTOTEST_KINDS = \{\}\nfor n in \((.*?)\):gmatch', bridge, re.S)
check(kinds is not None and "gscon" in re.findall(r"[a-z_0-9]+", kinds.group(1)), "'gscon' loads the autotest module")
check('tok = "gsmod-auto-" .. C.ROLE, id = 7000 + k, fn = "makeWorldBuildProposalCmd"' in auto and "sp.constructionsToAdd = { ce }" in auto,
      "gscon writes the build in the game's form with a game script's token")

print()
if fails:
    print("FAILED: " + ", ".join(fails))
    sys.exit(1)
print("all checks passed")
