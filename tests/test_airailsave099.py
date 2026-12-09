"""A railway within the computer company's reach (0.9.9, mpfever_ai.lua: RL.firstWagons, RL.saving, RL.train's wagons, the
tick's saving; MPFEVER_AIRAILFIRST, MPFEVER_AIRAILSAVE).

The A/B soak of 2026-12-08 (Test Gameplay, Normal and Hard companies, 7 years of game at x4, growth governor on and off): not
one railway. The Hard company's railway of 2.7 km waited for 15.2 million with 7.4 million: four months of running costs kept
back, stations, depot, track and a train of 6 wagons, while its buses spent all it earned. Now its first train has 3 wagons and,
while a railway waits for its money and its lines earn, new lines of buses and trucks wait once a third of the price is there.
Offline, through lupa with the mocked game of tests/ai_mock.py.
Needs lupa (pip install lupa). Run: python tests/test_airailsave099.py
"""
import os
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
src = open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "mod", "mpfever_1", "content", "mpfever_ai.lua"),
           encoding="utf-8").read().replace("\r\n", "\n")

print("RL.firstWagons")
run("ENV.MPFEVER_AIRAILFIRST = nil")
check(run("return M.f.RL.firstWagons()") == 3, "a first train of 3 wagons")
run("ENV.MPFEVER_AIRAILFIRST = '4'")
check(run("return M.f.RL.firstWagons()") == 4, "MPFEVER_AIRAILFIRST=4: 4")
run("ENV.MPFEVER_AIRAILFIRST = '0'")
check(run("return M.f.RL.firstWagons()") == run("return M.f.RL.WAGONS"), "MPFEVER_AIRAILFIRST=0: full length, as before")
run("ENV.MPFEVER_AIRAILFIRST = nil")

print("RL.saving")
run("ENV.MPFEVER_AIRAILSAVE = nil")
check(run("return M.f.RL.saving(4000000, 15200000, true, false)") is False, "4.0 of 15.2 million: not yet a third, the buses go on")
check(run("return M.f.RL.saving(5100000, 15200000, true, false)") is True, "5.1 of 15.2 million and its lines earn: it saves")
check(run("return M.f.RL.saving(14000000, 15200000, false, false)") is False, "its lines lose money: no saving (growth decides)")
check(run("return M.f.RL.saving(100000, nil, true, true)") is True, "a railway under way waits for money: it saves whatever it holds")
check(run("return M.f.RL.saving(9000000, nil, true, false)") is False, "nothing to save for: no saving")
run("ENV.MPFEVER_AIRAILSAVE = '0'")
check(run("return M.f.RL.saving(14000000, 15200000, true, true)") is False, "MPFEVER_AIRAILSAVE=0: never, as before")
run("ENV.MPFEVER_AIRAILSAVE = nil")

print("M.settleOf")
run("ENV.MPFEVER_AIRICHSETTLE = nil")
check(run("return M.settleOf(9000000, 2500000, 480000, 2000000)") == 120000, "9 million, reserve 2.5, freeCash 2: rich, a quarter of the wait")
check(run("return M.settleOf(6000000, 2500000, 480000, 2000000)") == 480000, "6 million: the level's wait")
run("ENV.MPFEVER_AIRICHSETTLE = '0'")
check(run("return M.settleOf(9e9, 2500000, 480000, 2000000)") == 480000, "MPFEVER_AIRICHSETTLE=0: as before")
run("ENV.MPFEVER_AIRICHSETTLE = nil")
me = src[src.index("local function mayExpand(E, co, lines, money)"):src.index("local function sampleUse(")]
check("local settle = M.settleOf(spare, RESERVE, LV.settle or 0, LV.freeCash or 0)" in me and "now - A.lastNewAt < settle" in me, "mayExpand: that wait")

print("RL.toSlices")
run("ENV.MPFEVER_AIRAILSLICE = nil; ENV.MPFEVER_AISLICE = nil; M.f.RL.want = {}")
check(run("return M.f.RL.toSlices({ id = 5 })") is True, "outside the slices: wait for a look in slices")
check(run("return M.f.RL.want[5]") is True and run("return M.slicingWanted()") is True, "    asked for: the bridge runs the next step in slices")
check(run("""local co = coroutine.create(function() M.f.RL.sliceOn = true; local r = M.f.RL.toSlices({ id = 5 }); M.f.RL.sliceOn = false; return r end)
local ok, r = coroutine.resume(co); return r""") is False, "in the slices: plan now")
run("M.f.RL.want = {}")
check(run("return M.slicingWanted()") is False, "no railway planned: the step in one go, as before")
run("ENV.MPFEVER_AIRAILSLICE = '0'")
check(run("return M.f.RL.toSlices({ id = 5 })") is False and run("return M.f.RL.want[5]") is None, "MPFEVER_AIRAILSLICE=0: in one go, as before")
run("ENV.MPFEVER_AIRAILSLICE = nil; M.f.RL.want = {}; M.f.RL.pend = {}; M.f.RL.frames = 100")
check(run("return M.f.RL.toSlices({ id = 7 })") is True and run("return M.f.RL.pend[7]") == 100, "the wish kept until the look is taken (RL.pend)")
check(run("""local co = coroutine.create(function() M.f.RL.sliceOn = true; local r = M.f.RL.toSlices({ id = 7 }); M.f.RL.sliceOn = false; return r end)
local ok, r = coroutine.resume(co); return r""") is False and run("return M.f.RL.pend[7]") is None, "    and dropped once taken")
run("M.f.RL.want = {}; M.f.RL.pend = {}")

print("betterVehicle (a vehicle within reach)")
run("ENV.MPFEVER_AIAFFORD = nil")
run("""BV = M.f.betterVehicle
big = { seats = 60, from = 2015, price = 1916100 }
small = { seats = 30, from = 2000, price = 900000 }
tiny = { seats = 20, from = 2010, price = 700000 }""")
check(run("return BV(small, big, 1900000)") is True, "1.9 million to spend: the 30 seats it can pay before the 60 it cannot")
check(run("return BV(big, small, 5000000)") is True, "5 million: the 60 seats")
check(run("return BV(small, tiny, 1900000)") is True, "both within reach: the most seats")
check(run("return BV(tiny, small, 500000)") is True, "none within reach: the cheapest")
check(run("return BV(big, small, nil)") is True, "no reach given: most seats, as before")
run("ENV.MPFEVER_AIAFFORD = '0'")
check(run("return BV(big, small, 1900000)") is True, "MPFEVER_AIAFFORD=0: most seats, as before")
run("ENV.MPFEVER_AIAFFORD = nil")
check("bestBus(E, balanceOf(E, co.ent) - FLOOR)" in src and "bestTruck(E, cargo, balanceOf(E, co.ent) - FLOOR)" in src, "buyBus and buyTruck: what the company can spend")
check(src.count("if betterVehicle(c, best, reach) then best = c end") == 2, "bestBus and bestTruck choose with it")

print("the code")
rt = src[src.index("function RL.train(E, cargo, wagons)"):src.index("function RL.route(")]
check("math.min(wagons or RL.WAGONS, RL.WAGONS," in rt, "RL.train: at most the wagons asked, never more than RL.WAGONS")
pj = src[src.index("function RL.project(E, co, lines, money, begin)"):src.index("function RL.manage(E, co, money)")]
check(pj.count("RL.firstWagons()") == 3, "RL.project: its price and its first train with the short train")
check("A.railWant = RESERVE + need" in pj, "RL.project: what it waits for noted")
check(pj.count("if RL.toSlices(co) then return \"wait\" end") == 2, "RL.project: its way planned in slices, when it starts to save and when it builds")
check("A.railWayOk[key] = true" in pj and "not saved for" in pj, "    a route with no way is left before it saves for it")
check("RL.want[co.id] = (RL.slicesOn() and (u ~= nil or A.rail ~= nil or pend ~= nil)) or nil" in pj, "    the slices kept while its railway is under way or a look waits for them")
check("E.G.frames - pend > 3600" in pj, "    a look not taken within a minute is no longer waited for")
tp = src[src.index("function RL.trackProposal("):src.index("local crossings = {}", src.index("function RL.trackProposal("))]
check("goto nextHouse" in tp and "hi % 64 == 0 then RL.yield()" in tp, "RL.trackProposal: only the houses near it, the frame given back meanwhile")
mg = src[src.index("function RL.manage(E, co, money)"):src.index("function RL.manage(E, co, money)") + 6000]
check("RL.train(E, cargo)" in mg, "RL.manage: a train more is full length")
tk = src[src.index("local saving = false"):src.index("local pairsFirst = LV.profitFirst")]
check("RL.saving(money - (A.loanCash or 0), A.railWant" in tk and "grow, saving, A.railSaving = false, true, true" in tk, "the tick: saving holds the growth")
check("if not saving and (grow or" in tk, "the tick: no long-term freight line while saving")
check("A.railWant = nil" in tk, "    what it waits for read anew each look")
check("(res ~= nil and res > 0) or A.railSaving == true" in tk and "grow, saving, A.railSaving = false, true, true" in tk
      and 'if r ~= "wait" then A.railSaving = nil end' in tk, "    once begun, it goes on through a bad two months until the railway no longer waits")
cr = src[src.index("function RL.corridorIn("):src.index("function RL.buildTrack(")]
check("whys[#whys + 1]" in cr and 'table.concat(whys, "; ")' in cr and "ways.planWhy" in cr, "RL.corridorIn: why each way was refused, the way round's search too")
wy = src[src.index("function RL.ways("):src.index("function RL.box(")]
check('out.planWhy = "no way round: "' in wy, "RL.ways: why there is no way round kept")
ci = src[src.index("local function connectIndustry(E, co, ind)"):src.index("local function connectIndustry(E, co, ind)") + 600]
check("if con == nil or con.frozenEdges == nil then" in ci, "connectIndustry: an industry closed since it was picked is given up, no failed step")

if failures:
    print("FAILED:", len(failures))
    sys.exit(1)
print("OK")
