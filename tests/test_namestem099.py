"""Offline test of #569 (0.9.9, mod/mpfever_1/content/mpfever_bridge.script.lua G.nameStemOk, G.gsNameKey, G.gsNameRefused,
G.gsAnswer and the name check of the actions; switches MPFEVER_NAMESTEM and MPFEVER_GSNAMEONCE).

#569 (2026-12-05, julia host, Henrik, 0.9.7): the mod A Corporate World names the industries after brands with
makeEntitySetNameCmd(industry, "Kuwait Petroleum Vang", false). An industry has no Name component: the engine renames its name
stem (forceSameEntity false), as the base game's name_util does for the industries, stations and depots of a construction.
NAMEGUARD (#162) skipped every such rename on every game ("mod command on entity 18884, which is not something with a name here"),
the mod saw the old name and sent it again: 19409 actions relayed, 18421 refused, 75 industries about 200 times a minute.
Now: such a rename of an industry, station or depot whose name stem exists goes to the engine; anything else without a name is
still skipped (#162's cargo item); and a rename every game refused is not shipped again for 10 minutes.
Needs lupa (pip install lupa). Run: python tests/test_namestem099.py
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
a = bridge.index("-- (0.9.9, #569: julia and Henrik, 2026-12-05, the mod A Corporate World)")
b = bridge.index("local function executeActionOnce(", a)
helpers = bridge[a:b]
a = bridge.index("-- (0.9.9, #569) A game script's rename that every game refused")
b = bridge.index("-- (0.9.4) A mod's command that another game sends", a)
helpers += bridge[a:b]
g0 = bridge.index("G.gsAnswer = function(r)")
g1 = bridge.index("\nend\n", g0) + 5
answer = bridge[g0:g1]
# the name check of the actions, as the bridge has it (from the guard's local to the skip)
c0 = bridge.index("\tlocal nameGuard = os.getenv(\"MPFEVER_NAMEGUARD\") ~= \"0\"")
c1 = bridge.index("\t-- (0.7.11, #156: Julian's game", c0)
guard = bridge[c0:c1]

L = lupa.LuaRuntime(unpack_returned_tuples=True)
L.execute(r'''
ENV = {}
os.getenv = function(k) return ENV[k] end
G = {}
LOGS = {}
log = function(t) LOGS[#LOGS + 1] = t end
C = { notColourable = function() return nil end }
-- the world of julia's game: 18884 an industry (no name; its stem, the construction 18890, has one), 500 a cargo item (#162:
-- no name, no stem), 700 a station (stem 701), 900 a station group with a name, 18890 the construction
COMP = { [18884] = { INDUSTRY = true }, [500] = { SIM_CARGO = true }, [700] = { STATION = true }, [900] = { NAME = true, STATION_GROUP = true },
  [18890] = { NAME = true, CONSTRUCTION = true } }
STEM = { [18884] = 18890, [700] = 701, [500] = -1 }
api = { type = { ComponentType = { NAME = "NAME", INDUSTRY = "INDUSTRY", STATION = "STATION", VEHICLE_DEPOT = "VEHICLE_DEPOT",
  LINE = "LINE", COLOR = "COLOR", SIM_CARGO = "SIM_CARGO" } },
  engine = { getComponent = function(e, c) return (COMP[e] or {})[c] end,
    entityExists = function(e) return COMP[e] ~= nil or e == 701 end,
    util = { getEntityNameStem = function(e) return { "stem", STEM[e] or -1 } end } } }
''' + helpers + answer + r'''
-- the action's check, as in the bridge's apply (a: the action, args translated); "applied" when it reaches the engine
function APPLY(a)
  local result = { success = false }
''' + guard.replace("\treturn result", "\treturn \"skipped: \" .. tostring(result.err)") + r'''
  return "applied"
end
function RENAME(e, force) return { uid = "julia:110", tok = "gsmod-1-julia", fn = "makeEntitySetNameCmd", args = { e, "Kuwait Petroleum Vang", force } } end
''')

ap = L.eval("function(env, e, force) ENV = env or {}; return APPLY(RENAME(e, force)) end")
E = lambda **k: L.table_from(k)

res = ap(E(), 18884, False)
check(res.startswith("skipped") and "not something with a name" in res, "default (MPFEVER_NAMESTEM off until checked in game): the industry's rename is skipped on every game, as in #569", res)
res = ap(E(MPFEVER_NAMESTEM="1"), 18884, False)
check(res == "applied", "fix: the industry's rename goes to the engine (its name stem is renamed)", res)
res = ap(E(MPFEVER_NAMESTEM="1"), 18884, True)
check(res.startswith("skipped"), "with forceSameEntity (the entity itself asked): still skipped", res)
res = ap(E(MPFEVER_NAMESTEM="1"), 500, False)
check(res.startswith("skipped"), "#162: a cargo item (no name, no stem) is still skipped", res)
res = ap(E(MPFEVER_NAMESTEM="1"), 700, False)
check(res == "applied", "a station without a name of its own: renamed by its stem, as the game does", res)
res = ap(E(MPFEVER_NAMESTEM="1"), 900, False)
check(res == "applied", "an entity with a name: applied, as before", res)
res = ap(E(MPFEVER_NAMEGUARD="0"), 500, False)
check(res == "applied", "MPFEVER_NAMEGUARD=0: no check at all, as before", res)

# the refused rename not shipped again for 10 minutes
L.execute(r'''
H = { tok = "gsmod-1-julia", pending = {} }
package.loaded["mpfever_gs_hook"] = H
''')
key = L.eval("function(env) ENV = env or {}; return G.gsNameKey('makeEntitySetNameCmd', { 18884, 'Kuwait Petroleum Vang', false }) end")
k = key(E())
check(k == "18884|Kuwait Petroleum Vang", "the rename's key: entity and name", k)
check(key(E(MPFEVER_GSNAMEONCE="0")) is None, "MPFEVER_GSNAMEONCE=0: no key, every rename shipped as before")
check(L.eval("function() return G.gsNameKey('makeEntitySetColorCmd', { 1, 2 }) end")() is None, "only renames are kept")
flow = L.eval(r'''function(success, t)
  ENV = {}
  H.nameRefused = nil
  H.nameKeys = { [7] = "18884|Kuwait Petroleum Vang" }
  G.gsAnswer({ tok = H.tok, id = 7, success = success })
  return G.gsNameRefused(H, "18884|Kuwait Petroleum Vang", os.clock() + t)
end''')
check(flow(False, 0) is True, "a rename refused on every game: not shipped again")
check(flow(True, 0) is False, "a rename that was applied: shipped again when the mod sends it")
check(flow(False, 601) is False, "10 minutes later: shipped again")
check(L.eval("function() return G.gsNameRefused(H, '1|other', os.clock()) end")() is False, "another rename: shipped")

# the bridge: the hook asks G.gsNameRefused before shipping, and keeps the key of what it ships
i1 = bridge.index("if nameKey and G.gsNameRefused(h, nameKey, os.clock()) then")
i2 = bridge.index("pcall(R.translateOut, tag.name, margs, ctx.rev or {})")
check(i1 < i2, "the game scripts' hook drops a refused rename before shipping it")
check("if nameKey then h.nameKeys = h.nameKeys or {}; h.nameKeys[h.seq] = nameKey end" in bridge, "the hook keeps the key of a shipped rename")

print("\n" + ("ALL PASSED" if not fails else f"{len(fails)} FAILED: {fails}"))
sys.exit(1 if fails else 0)
