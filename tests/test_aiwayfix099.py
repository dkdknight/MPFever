"""The way of a computer company's railway round towns and lakes (0.9.9, mpfever_ai.lua: RL.plan; MPFEVER_AIWAYFIX).

The soaks of 2026-12-08 on Test Gameplay: every railway refused, "town houses in its way" or "water 429 m wide in its way",
though RL.plan's search goes round both. Its ways left out every turn closer than RL.LEG m to the last one, also the turn that
took it round a town (the track went back through the houses), and it crossed a lake 429 m wide where going round cost more
than RL.WET a cell of water (RL.trackProposal refuses water wider than RL.WATER). Now a turn is left out only when the line past
it stays clear, and a cell of water more than RL.DEEP cells from dry ground is closed to the search. MPFEVER_AIWAYFIX=0: as before.
Offline, through lupa with the mocked game of tests/ai_mock.py.
Needs lupa (pip install lupa). Run: python tests/test_aiwayfix099.py
"""
import sys

try:
    import lupa.lua52  # noqa: F401
except ImportError:
    print("lupa is not installed (pip install lupa): test skipped")
    sys.exit(0)

from ai_mock import load, checker

check, failures = checker()
L, M = load()
run = L.eval("function(code) local f = assert(load(code)) return f() end")

run('''
  api.res.bridgeTypeRep = { getAll = function() return { [0] = "::/infrastructure/bridge/cable.bridge", [1] = "::/infrastructure/bridge/concrete.bridge" } end }
  P0, P1 = { x = 0, y = 0, z = 10 }, { x = 6000, y = 0, z = 10 }
  function TRY(W)
    W.box = M.f.RL.box(P0, P1)
    local way, why = M.f.RL.plan(E, P0, { x = 1, y = 0 }, P1, { x = -1, y = 0 }, W)
    if not way then return false, "no way: " .. tostring(why) end
    local sp, len, why2 = M.f.RL.trackProposal(E, { ent = 700 }, 11, P0, { x = 1, y = 0 }, 22, P1, { x = -1, y = 0 }, 1972, way, W)
    return sp ~= nil, #way .. " points, " .. tostring(why2)
  end
''')

print("metres along a track with a way (RL.spline's t along the length)")
run('''
  function WAYP(way)
    return M.f.RL.trackProposal(E, { ent = 700 }, 11, P0, { x = 1, y = 0 }, 22, P1, { x = -1, y = 0 }, 1972, way, { edges = {}, houses = {}, cons = {} }, true)
  end
  STRAIGHT = { { x = 500, y = 0 }, { x = 5500, y = 0 } }
  E.groundZ = function(x, y, z) if x > 2800 and x < 3250 then return -3 end return 10 end
''')
for env, want in ((None, False), ("0", True)):
    run(f"ENV.MPFEVER_AIWAYFIX = {repr(env) if env else 'nil'}")
    sp, ln, why = run("local sp, l, why = WAYP(STRAIGHT) return sp ~= nil, l, why")
    check(sp is want, f"MPFEVER_AIWAYFIX={env}: a lake 450 m wide in the 5 km span " + ("let through, measured 180 m, as before" if want else "refused") + f" ({why})")
run("E.groundZ = function(x, y, z) if x > 2000 and x < 2180 then return -3 end return 10 end")
run("ENV.MPFEVER_AIWAYFIX = nil")
sp, ln, why = run("local sp, l, why = WAYP(STRAIGHT) return sp ~= nil, l, why")
check(sp, f"a river 180 m wide: crossed on a bridge ({why})")
n, longest = run('''
  E.groundZ = function(x, y, z) return 10 end
  local sp = WAYP(STRAIGHT)
  local m = 0
  for _, e in ipairs(sp.streetProposal.edgesToAdd) do local c = e.comp; m = math.max(m, math.sqrt((c.position1.x - c.position0.x) ^ 2 + (c.position1.y - c.position0.y) ^ 2)) end
  return #sp.streetProposal.edgesToAdd, m
''')
check(longest <= 62, f"pieces of about 60 m in the long span too ({n} pieces, the longest {longest:.0f} m)")

print("a lake 450 m wide and 5 km long across the way")
run('''
  E.groundZ = function(x, y, z) if x > 2800 and x < 3250 and math.abs(y) < 2500 then return -3 end return 10 end
  P1 = { x = 6000, y = 0, z = 10 }
''')
ok, why = run("return TRY({ edges = {}, houses = {}, cons = {}, segmap = {} })")
check(ok, f"the way goes round the lake: the track is laid ({why})")
run("ENV.MPFEVER_AIWAYFIX = '0'")
ok0, why0 = run("return TRY({ edges = {}, houses = {}, cons = {}, segmap = {} })")
run("ENV.MPFEVER_AIWAYFIX = nil")
check(ok0 and str(why0).startswith("2 points"), f"MPFEVER_AIWAYFIX=0: straight across it, let through as before ({why0})")

print("a town in the way")
run('''
  E.groundZ = function(x, y, z) return 10 end
  HOUSES = {}
  for x = 1800, 2500, 50 do for y = -500, 150, 50 do HOUSES[#HOUSES + 1] = { x = x, y = y } end end
  function WAYS(W)
    W.box = M.f.RL.box(P0, P1)
    local list = M.f.RL.ways(E, P0, { x = 1, y = 0 }, P1, { x = -1, y = 0 }, W)
    local whats, laid = {}, nil
    for _, w in ipairs(list) do
      local sp, l, why = M.f.RL.trackProposal(E, { ent = 700 }, 11, P0, { x = 1, y = 0 }, 22, P1, { x = -1, y = 0 }, 1972, w.way, W, true)
      whats[#whats + 1] = w.what .. ": " .. tostring(sp and "laid" or why)
      if sp and not laid then laid = w.what end
    end
    return laid, table.concat(whats, "; ")
  end
''')
laid, whats = run("return WAYS({ edges = {}, houses = HOUSES, cons = {}, segmap = {} })")
check(laid is not None and str(laid).startswith("way round"), f"a way round the town is laid ({laid})")
print(f"  ({whats})")
run("ENV.MPFEVER_AIWAYFIX = '0'")
n0 = run("return #M.f.RL.ways(E, P0, { x = 1, y = 0 }, P1, { x = -1, y = 0 }, { edges = {}, houses = HOUSES, cons = {}, segmap = {}, box = M.f.RL.box(P0, P1) })")
run("ENV.MPFEVER_AIWAYFIX = nil")
n1 = run("return #M.f.RL.ways(E, P0, { x = 1, y = 0 }, P1, { x = -1, y = 0 }, { edges = {}, houses = HOUSES, cons = {}, segmap = {}, box = M.f.RL.box(P0, P1) })")
check(n1 == n0 + 2, f"two ways more, with the houses kept 160 and 250 m off ({n0} -> {n1}); MPFEVER_AIWAYFIX=0: as before")

src = open(__file__.replace("tests", "mod/mpfever_1/content").replace("test_aiwayfix099.py", "mpfever_ai.lua") if False else
           __import__("os").path.join(__import__("os").path.dirname(__import__("os").path.abspath(__file__)), "..", "mod", "mpfever_1", "content", "mpfever_ai.lua"),
           encoding="utf-8").read()
check("not closed[nk] and not deep(a, b)" in src, "the search: deep water closed")
check("if closed[key(i, j)] or deep(i, j) then return false end" in src, "the straightened way: over no deep water either")

sys.exit(1 if failures else 0)
