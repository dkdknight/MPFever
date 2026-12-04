"""The network of tracks and roads can be offered in the game (0.9.8): mpfever_feat_share.lua's M.rt.lots adds the "net" lot (and a
warehouse's station group) to the list it is given by the game's own env.lots (mpfever_bridge.script.lua, E.lotsOf), which has
neither. Before, only the module's own fallback list had the network, so a chief's offer of it was refused in the game with
"company N has no such net" (found with MPFEVER_OWNERGRANT=5 in two games). tests/test_feat_share.py replaces M.rt.lots by a small
world that already holds the network, which is why it did not show.

Needs lupa (pip install lupa). Run: python tests/test_sharenet098.py
"""
import os
import sys

try:
    import lupa.lua52 as lua52
except ImportError:
    print("lupa is not installed (pip install lupa): test skipped")
    sys.exit(0)

HERE = os.path.dirname(os.path.abspath(__file__))
SRC = open(os.path.join(HERE, "..", "mod", "mpfever_1", "content", "mpfever_feat_share.lua"), encoding="utf-8").read()
fails = []


def check(cond, what):
    print(("ok    " if cond else "FAIL  ") + what)
    if not cond:
        fails.append(what)


L = lua52.LuaRuntime(unpack_returned_tuples=True)
M = L.execute(SRC)
L.globals().M = M
res = L.execute(r'''
local c = { id = 7, ent = 70 }
-- (the game's own list: no network)
local own = M.rt.lots({ lots = function(id) return { { kind = "depot", key = "D:truck@9,9", label = "Garage" } } end, R = {} }, {}, c)
local n1, k1 = 0, nil
for _, l in ipairs(own) do if l.kind == "net" then n1 = n1 + 1; k1 = l.key end end
-- (a list that has it already: not added twice)
local twice = M.rt.lots({ lots = function(id) return { { kind = "net", key = "N:7", label = "" } } end, R = {} }, {}, c)
local n2 = 0
for _, l in ipairs(twice) do if l.kind == "net" then n2 = n2 + 1 end end
-- (a company without an entity: nothing)
local none = M.rt.lots({ lots = function() return {} end, R = {} }, {}, { id = 8 })
return n1, k1, #own, n2, #none
''')
n1, k1, n_own, n2, n_none = res
check(n1 == 1 and k1 == "N:7", "the game's own list gets the network lot, keyed N:<company id>")
check(n_own == 2, "the game's other lots are kept")
check(n2 == 1, "a list that already has the network does not get it twice")
check(n_none == 0, "a company without an entity has no lots")
check("if not hasNet then" in SRC and "env.lots(c.id)" in SRC, "the module still asks the game for its list first")

if fails:
    print("\n%d failure(s)" % len(fails))
    sys.exit(1)
print("\nall passed")
