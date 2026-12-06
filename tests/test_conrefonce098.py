"""Offline test of #521 (0.9.8, mod/mpfever_1/content/mpfever_refs.lua R.translateIn and mpfever_common.lua C.removeOnce;
switch MPFEVER_CONREFONCE).

#521 (2026-11-28 01:11, Domenik's game, CyrilPapadakis host, separate companies, 0.9.7): the mod Devers (devers_1) had laid its
render constructions twice at the same places on CyrilPapadakis' game and demolished both of each pair in one build
(CyrilPapadakis:92 at t=714600: 11 references to devers_render.con at 6 places, e.g. 299191 and 308986 both at -5545.1,19180.4).
On Domenik's game one of each pair had another id; found again by its file and place (R.translateIn, resolveCon), it was the other
one of the pair: the same construction twice in the build, and the engine stopped ("SimEntityUpdateHelper.cpp:2013", the same
entity twice in removedTnEntities). Now a reference of a list of removals stands for a construction no other reference of the list
stands for, else it is left out; and C.removeOnce keeps a construction a build lists twice once.

mpfever_refs.lua and C.removeOnce run through lupa with a mocked game API; the engine is modelled as it behaves (it stops when one
update removes the same construction twice). Repro with the switch off, fix with it on.
Needs lupa (pip install lupa). Run: python tests/test_conrefonce098.py
"""
import os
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


def read(n):
    return open(os.path.join(CONTENT, n), encoding="utf-8").read().replace("\r\n", "\n")


common = read("mpfever_common.lua")
a = common.index("-- (0.7.15, #174) the segments and nodes a build takes away")
b = common.index("-- (0.6.9) what a script's copy of a segment keeps of it")
block = common[a:b]

F = "devers_1::/construction/devers/devers_render.con"

SETUP = r'''
ENV = {}
os.getenv = function(k) return ENV[k] end
C = {}
W = {}
api = {
  type = { ComponentType = { CONSTRUCTION = "con" } },
  engine = {
    entityExists = function(e) return W[e] ~= nil end,
    getComponent = function(e, ct) local c = W[e]; return c and c[ct] or nil end,
    forEachEntityWithComponent = function(fn, ct)
      local ks = {} for e, c in pairs(W) do if c[ct] then ks[#ks + 1] = e end end
      table.sort(ks)
      for _, e in ipairs(ks) do fn(e) end
    end,
  },
}
function CON(e, f, x, y, z)
  local t = {} for i = 1, 16 do t[i] = 0 end
  t[13], t[14], t[15] = x, y, z
  W[e] = { con = { fileName = f, transf = t } }
end
function REF(id, f, x, y, z) return { __ref = true, k = "con", id = id, f = f, p = { x = x, y = y, z = z } } end
-- the engine's update: the same construction twice stops the game
function ENGINE(list)
  local seen = {}
  for _, e in ipairs(list) do
    if seen[e] then error("SimEntityUpdateHelper.cpp:2013: entity " .. e .. " twice in removedTnEntities") end
    seen[e] = true
  end
  return #list
end
function JOIN(t) local o = {} for i, v in ipairs(t) do o[i] = tostring(v) end return table.concat(o, ",") end
'''


def runtime():
    L = lupa.LuaRuntime(unpack_returned_tuples=True)
    L.execute(SETUP)
    R = L.execute(read("mpfever_refs.lua"))
    L.globals().R = R
    L.execute(block)
    return L


# The build CyrilPapadakis:92, as shipped: pairs of references to the same place (originator's ids)
BUILD = r'''
function BUILD()
  return { { toRemove = {
    REF(308985, F, -5481.7, 19255.0, 2.26), REF(309001, F, -5802.9, 18189.1, 1.23), REF(308986, F, -5545.1, 19180.4, 2.19),
    REF(299191, F, -5545.1, 19180.4, 2.19), REF(299185, F, -5481.7, 19255.0, 2.26), REF(308928, F, -5802.9, 18189.1, 1.23) },
    toAdd = {}, proposal = { addedSegments = {}, removedSegments = {} } }, {}, false, true }
end
'''


def world_pairs(L):
    """Domenik's world: both of each pair stand there, the newer one under another id (309985 instead of 308985...)."""
    L.execute(f'''F = "{F}"
      CON(299185, F, -5481.7, 19255.0, 2.26)  CON(309985, F, -5481.7, 19255.0, 2.26)
      CON(299191, F, -5545.1, 19180.4, 2.19)  CON(309986, F, -5545.1, 19180.4, 2.19)
      CON(308928, F, -5802.9, 18189.1, 1.23)  CON(310001, F, -5802.9, 18189.1, 1.23)
      CON(77, "building/era_a/res.con", 0, 0, 0)''' + BUILD)


def world_single(L):
    """Only one of each pair stands there (the newer one never built here)."""
    L.execute(f'''F = "{F}"
      CON(299185, F, -5481.7, 19255.0, 2.26)
      CON(299191, F, -5545.1, 19180.4, 2.19)
      CON(308928, F, -5802.9, 18189.1, 1.23)''' + BUILD)


def translate(L, off):
    L.execute("ENV.MPFEVER_CONREFONCE = " + ("'0'" if off else "nil"))
    return L.eval("(function() local m = BUILD() local miss = R.translateIn(m, nil) return m[1].toRemove, #miss end)()")


# 1. repro: both of each pair stand, the switch off -> the same construction twice, the engine stops
L = runtime()
world_pairs(L)
lst, miss = translate(L, True)
ok, err = L.eval("function(l) return pcall(ENGINE, l) end")(lst)
check(not ok and "2013" in str(err), "repro (MPFEVER_CONREFONCE=0): a pair resolves to one construction twice, the engine stops", f"{ok} {err}")

# 2. fix: each reference of the pair stands for one of the two constructions standing there
L = runtime()
world_pairs(L)
lst, miss = translate(L, False)
got = L.eval("JOIN")(lst)
ok, err = L.eval("function(l) return pcall(ENGINE, l) end")(lst)
check(ok and miss == 0, "fix: no construction twice, the engine applies it", f"{ok} {err} {miss}")
check(sorted(got.split(",")) == sorted("299185,299191,308928,309985,309986,310001".split(",")),
      "fix: the six constructions of the three places are removed, each once", got)

# 3. fix: only one of each pair stands here: the second reference is left out, the list without holes
L = runtime()
world_single(L)
lst, miss = translate(L, False)
got = L.eval("JOIN")(lst)
n = L.eval("function(l) return #l end")(lst)
ok, err = L.eval("function(l) return pcall(ENGINE, l) end")(lst)
check(ok and miss == 0 and n == 3, "fix: one construction per place here, 3 removals kept, none missing", f"{got} n={n} miss={miss} {err}")
check(sorted(got.split(",")) == ["299185", "299191", "308928"], "fix: the constructions standing here", got)
check(L.eval("R.conRefDrops") == 3, "fix: the three references counted as left out", str(L.eval("R.conRefDrops")))

# 4. as before: a list of distinct references is translated as before (each to its own id)
L = runtime()
world_pairs(L)
L.execute("ENV.MPFEVER_CONREFONCE = nil")
got = L.eval("(function() local m = { { toRemove = { REF(299185, F, -5481.7, 19255.0, 2.26), REF(299191, F, -5545.1, 19180.4, 2.19) } } }"
             " R.translateIn(m, nil) return JOIN(m[1].toRemove) end)()")
check(got == "299185,299191", "a list without pairs: each reference to its own id, as before", got)
# a reference outside a list of removals (a construction to edit) is not changed
got = L.eval("(function() local m = { { a = REF(308986, F, -5545.1, 19180.4, 2.19), b = REF(308986, F, -5545.1, 19180.4, 2.19) } }"
             " R.translateIn(m, nil) return tostring(m[1].a) .. ',' .. tostring(m[1].b) end)()")
check(got == "299191,299191", "references outside a list of removals: as before", got)

# 5. C.removeOnce: a build that lists the same construction twice (ids already this game's) keeps it once
L = runtime()
L.execute("ENV.MPFEVER_CONREFONCE = nil")
got = L.eval("(function() local m = { constructionsToRemove = { 5, 6, 5 }, constructionsToAdd = {} } local n, left = C.removeOnce(m, {})"
             " ENGINE(m.constructionsToRemove) return n .. '/' .. tostring(left) .. '/' .. JOIN(m.constructionsToRemove) end)()")
check(got == "1/true/5,6", "C.removeOnce: the same construction twice in one build kept once", got)
L.execute("ENV.MPFEVER_CONREFONCE = '0'")
got = L.eval("(function() local m = { constructionsToRemove = { 5, 6, 5 }, constructionsToAdd = {} } local n, left = C.removeOnce(m, {})"
             " return n .. '/' .. JOIN(m.constructionsToRemove) end)()")
check(got == "0/5,6,5", "C.removeOnce with MPFEVER_CONREFONCE=0: as before", got)
# #467 still: a construction an earlier build at this time took away
L.execute("ENV.MPFEVER_CONREFONCE = nil")
got = L.eval("(function() local m = { constructionsToRemove = { 9001 }, constructionsToAdd = {} } local n, left = C.removeOnce(m, { [9001] = true })"
             " return n .. '/' .. tostring(left) end)()")
check(got == "1/false", "#467 kept: a build with nothing left once the earlier one took its construction is refused", got)

print("\n" + ("ALL PASSED" if not fails else f"{len(fails)} FAILED: {fails}"))
sys.exit(1 if fails else 0)
