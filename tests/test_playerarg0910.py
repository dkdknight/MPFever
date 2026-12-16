"""Offline test of #610 (0.9.10, C.PLAYER_ARG in mpfever_common.lua, the payer check of the bridge's executeAction; switch
MPFEVER_PLAYERARG).

#610 (Tobi host, nikzu, one company per player, 0.9.9, 2026-12-14): nikzu's game ran without its native module, so its
vehicle purchases and new lines named Tobi's company (makeVehicleBuyCmd's first argument, makeLineCreateCmd's third), and every
game made them with Tobi's money. The owner guard (C.OWNER_ARGS) checked the depot, never the company that pays.
  - repro (MPFEVER_PLAYERARG=0): a purchase of company 2 naming company 1 as its payer goes through;
  - fix: refused on every game, "it would be paid by company 1 (Tobi)";
  - the company's own purchase, a computer company's (named for itself), a payer no company has, shared mode: as before;
  - MPFEVER_NOOWNERGUARD=1 turns it off too.
Needs lupa (pip install lupa). Run: python tests/test_playerarg0910.py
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
g = re.search(r"^\tif a\.co and R\.CO and R\.CO\.mode == \"separate\" and type\(a\.args\) == \"table\" and C\.PLAYER_ARG\[a\.fn\].*?\n\tend\n", bridge, re.S | re.M)
p = re.search(r"^C\.PLAYER_ARG = \{.*?\}\n", common, re.S | re.M)
check(g is not None and p is not None, "the payer check (bridge) and C.PLAYER_ARG (mpfever_common.lua) found")
o = bridge.index("C.OWNER_ARGS[a.fn] and os.getenv(\"MPFEVER_NOOWNERGUARD\") ~= \"1\" then")
check(g is not None and bridge.index(g.group(0)) < o, "  before the owner guard")

L = lupa.LuaRuntime(unpack_returned_tuples=True)
L.execute('''
ENVV = {}
os.getenv = function(k) return ENVV[k] end
LOGS = {}
function log(s) LOGS[#LOGS + 1] = s end
C = {}
R = { CO = { mode = "separate", list = { { id = 1, ent = 1001, name = "Tobi" }, { id = 2, ent = 1002, name = "nikzu" }, { id = 5, ent = 1005, name = "AI" } } } }
CO = {}
function CO.find(reg, id) for _, c in ipairs(reg.list) do if c.id == id then return c end end return nil end
function CO.idOfEntity(reg, e) for _, c in ipairs(reg.list) do if c.ent == e then return c.id end end return nil end
''')
L.execute((p.group(0) if p else "") + "\nfunction guard(a)\n\tlocal result = {}\n" + (g.group(0) if g else "") + "\treturn nil\nend\n")


def run(code, env=None):
    L.execute("ENVV = {}; LOGS = {}")
    for k, v in (env or {}).items():
        L.execute('ENVV["%s"] = "%s"' % (k, v))
    return L.eval("(function() local r = guard(%s) return r and r.err or nil end)()" % code)


BUY_OTHER = '{ uid = "nikzu:5", co = 2, fn = "makeVehicleBuyCmd", args = { 1001, 700, {} } }'
LINE_OTHER = '{ uid = "nikzu:6", co = 2, fn = "makeLineCreateCmd", args = { "L", {}, 1001, {} } }'
err = run(BUY_OTHER)
check(err == "it would be paid by company 1 (Tobi)", "#610: company 2's purchase naming company 1 as its payer is refused on every game", err)
check(any("refused on every game: it would be paid by company 1" in x for x in [L.eval("LOGS[%d]" % k) for k in range(1, int(L.eval("#LOGS")) + 1)]),
      "  logged")
err = run(LINE_OTHER)
check(err == "it would be paid by company 1 (Tobi)", "  a new line the same (makeLineCreateCmd's third argument)", err)
check(run('{ co = 2, fn = "makeVehicleBuyCmd", args = { 1002, 700, {} } }') is None, "the company's own purchase: as before")
check(run('{ co = 5, fn = "makeLineCreateCmd", args = { "AI line", {}, 1005, {} } }') is None, "a computer company's line, named for itself: as before")
check(run('{ co = 2, fn = "makeVehicleBuyCmd", args = { 4242, 700, {} } }') is None, "a payer no company has: left to the engine, as before")
check(run('{ co = 2, fn = "makeVehicleSellCmd", args = { 1001 } }') is None, "another command: not this check")
L.execute('R.CO.mode = "shared"')
check(run(BUY_OTHER) is None, "one company for everybody: not checked")
L.execute('R.CO.mode = "separate"')
check(run(BUY_OTHER, {"MPFEVER_NOOWNERGUARD": "1"}) is None, "MPFEVER_NOOWNERGUARD=1: not checked")
check(run(BUY_OTHER, {"MPFEVER_PLAYERARG": "0"}) is None, "repro (MPFEVER_PLAYERARG=0): paid by the other company, as in 0.9.9")

print()
print("FAILED: %d" % len(fails) if fails else "all passed")
sys.exit(1 if fails else 0)
