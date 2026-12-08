"""Offline test of #586 (0.9.9, mpfever_ai.lua M.stuckOn, M.foreignGroups, M.stuckGiveUp, M.memSave/M.memLoad, SH.use, the
vehicles' noPath in myVehicles and manageLines; switch MPFEVER_AISTUCK).

#586 (Martas76 host, TheFloxiCz, 0.9.8, 2026-12-07): the computer company's buses stood 15 to 45 minutes with "No path" at the
player company's stops until the player removed one of his stops. The engine's line problems never reported those lines, and
the company never looked at its vehicles' noPath. It also forgot after each resynchronisation (a reload of the game) which lines
it had given up, and made « Česká Lípa - Březnice » a third time with the same stops.
  - repro (MPFEVER_AISTUCK=0): a line whose two buses found no path keeps them, look after look;
  - fix: the stuck buses make a problem: seen at one look, at the next one the line's buses are sold (then the line goes), and
    the other company's stop of that line is not used again (SH.use answers "dear"); its own stops stay usable;
  - what it learnt is written to the session's folder and read back after a load (a new interface state);
  - a line without stuck buses: nothing changes.
Needs lupa (pip install lupa). Run: python tests/test_aistuck099.py
"""
import os
import re
import sys
import tempfile

try:
    import lupa.lua52  # noqa: F401
except ImportError:
    print("lupa is not installed (pip install lupa): test skipped")
    sys.exit(0)

from ai_mock import load, checker

check, failures = checker()
L, M = load()
run = L.eval("function(code) local f = assert(load(code)) return f() end")

# a sorted serializer for the memory file (the real C.ser and C.deser in the game)
run(r'''
local function ser(v)
  if type(v) == "number" then return tostring(v) end
  if type(v) == "string" then return string.format("%q", v) end
  if type(v) == "boolean" then return tostring(v) end
  if type(v) == "table" then
    local ks = {}
    for k in pairs(v) do ks[#ks + 1] = k end
    table.sort(ks, function(a, b) return tostring(a) < tostring(b) end)
    local p = {}
    for _, k in ipairs(ks) do p[#p + 1] = "[" .. ser(k) .. "]=" .. ser(v[k]) end
    return "{" .. table.concat(p, ",") .. "}"
  end
  return "nil"
end
E.C.ser = ser
E.C.deser = function(s) local f = load("return " .. s, "m", "t", {}) if not f then return nil end local ok, v = pcall(f) return ok and v or nil end
E.C.IO = io
''')
TMP = tempfile.mkdtemp(prefix="aistuck099_")
L.globals().E.C.DIR = TMP.replace("\\", "/")

SETUP = r'''
ENV = ENV or {}
G.AI = {}
G.frames = 100000
ACTS, LOG = {}, {}
LINES, VEH, OWN, STOPS, VLINE, LBAL, USE = {}, {}, {}, {}, {}, {}, {}
CO = { id = 2, ent = 700 }
addLine(7000, { 55, 66 }, 2, { bal = 50000, use = 0.5 })
-- group 55: the player company's stop (another company's, in the others' cache); 66: the computer company's own
G.AI.othersCache = { ent = 700, frame = G.frames, list = { { station = 550, group = 55, co = 3, town = 1, pos = { x = 0, y = 0, z = 0 } } } }
'''


def look(stuck):
    """one look at the lines (manageLines), the buses stuck or not; the next look 2 minutes later"""
    return run(r'''
local stuck = ''' + ("true" if stuck else "false") + r'''
local veh = {}
for _, v in ipairs(VEH) do veh[#veh + 1] = { e = v, line = VLINE[v], noPath = stuck } end
G.AI.othersCache.frame = G.frames
M.f.manageLines(E, CO, { { e = 7000, groups = STOPS[7000], use = 0.5, bal = 50000 } }, veh, 3000000)
G.frames = G.frames + 8000
local n = 0
for _, a in ipairs(ACTS) do if a.fn == "makeVehicleSellCmd" then n = n + 1 end end
return n
''')


print("repro: MPFEVER_AISTUCK=0")
run('ENV.MPFEVER_AISTUCK = "0"')
run(SETUP)
sold = [look(True) for _ in range(3)]
check(sold[-1] == 0, "three looks with both buses stuck: none sold, the line kept (as in #586)")
check(run('return (G.AI.stuckBad or {})[55]') is None, "and the player's stop still used")

print("fix")
run('ENV.MPFEVER_AISTUCK = nil')
run(SETUP)
look(True)   # (the first look repays a loan and ends there, as in the game with money to spare)
n1 = look(True)
check(n1 == 0, "first look at the lines: the problem seen, nothing sold yet")
check(run('return logHas("vehicles without a path (2)")') is True, "the line's problem logged: vehicles without a path (2)")
n2 = look(True)
check(n2 == 1, "second look: a bus sold (then the next, then the line)")
check(run('return G.AI.stuckBad ~= nil and G.AI.stuckBad[55] == true') is True, "the player company's stop 55 not used again")
check(run('return (G.AI.stuckBad or {})[66]') is None, "its own stop 66 still usable")
check(run('return (M.f.SH.use(E, { group = 55, co = 3 }))') == "dear", "SH.use: 55 answers dear")
check(run('return (M.f.SH.use(E, { group = 77, co = 3 }))') != "dear", "another stop: as before")
check(run('return logHas("found no path through other companies\' stops 55")') is True, "logged")

print("memory kept across a load")
run('G.AI.badPair = { ["55-66"] = true }; M.memSave(E, G.AI, 1, 2)')
path = os.path.join(TMP, "ai_memory_1_2.txt")
check(os.path.exists(path), "written to the session's folder: ai_memory_1_2.txt")
cnt = run('local A = {}; local n = M.memLoad(E, A, 1, 2); RELOADED = A; return n')
check(cnt == 2, f"read back after a load: 2 marks ({cnt})")
check(run('return RELOADED.stuckBad[55] == true and RELOADED.badPair["55-66"] == true') is True, "the stop and the pair given up")
check(run('return M.memLoad(E, {}, 1, 9)') == 0, "another company (a bankruptcy): nothing read")
run('ENV.MPFEVER_AISTUCK = "0"')
check(run('return M.memLoad(E, {}, 1, 2)') == 0, "MPFEVER_AISTUCK=0: nothing read")
run('ENV.MPFEVER_AISTUCK = nil')

print("a line without stuck buses")
run(SETUP)
sold = [look(False) for _ in range(3)]
check(sold[-1] == 0 and run('return G.AI.stuckBad') is None, "three looks: nothing sold, nothing marked")

src = open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "mod", "mpfever_1", "content", "mpfever_ai.lua"), encoding="utf-8").read()
check("np = tv ~= nil and tv.noPath == true" in src and "noPath = np }" in src, "myVehicles reads each vehicle's noPath")
check(re.search(r"if known and not G\.AI\.memLoaded then", src) is not None and "pcall(M.memSave, E, G.AI, cur.n, known.id)" in src,
      "the tick reads the memory once per interface state and saves it after each step")

print("\n" + ("ALL PASSED" if not failures else f"{len(failures)} FAILED: {failures}"))
sys.exit(1 if failures else 0)
