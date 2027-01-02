"""Offline test of the lobby option « Scale company rank XP » (#726: mpfever_feat_rank.lua "rankscale",
PG.scaleOn and scaled PG.grow in mpfever_progression.lua).

Cases:
  - option declared in mpfever_feat_rank.lua (separate mode only, off by default), listed in F.MODULES,
    _content.json, and launcher/gameopts.json;
  - PG.scaleOn: off by default, enabled by st.opts.rankscale == "1" or st.optsText, overridden by MPFEVER_RANKSCALE;
  - 2-company 50/50 split: with rankscale on, each company matches single-player world-population pace;
  - uneven split: company that grows its towns more still pulls ahead of the other;
  - AFK/inactive second company: active company is capped at total world population (cannot bank phantom credit);
  - shrinking town on one company does not trim another company's already-earned credit;
  - bankrupt (gone) company is excluded from the active company multiplier and unserved-town split;
  - first-time migration on an existing savegame and late joiners;
  - deterministic regardless of town ordering;
  - off by default: PG.tally without rankscale behaves identically to before.

Run: python tests/test_rankscale.py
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
ROOT = os.path.join(HERE, "..")
CONTENT = os.path.join(ROOT, "mod", "mpfever_1", "content")

MOCK = r'''
ENV = {}
os.getenv = function(k) return ENV[k] end
BASE = 3000
OWN = 3000
GAME = {
  levelFor = function(x) if x < BASE then return 0 end return math.floor(math.log(x / BASE) / math.log(1.15)) + 1 end,
  own = function(entity) return { experience = OWN, level = 1, potentialLevel = 1 } end,
  sensitivity = function() return 0 end,
  base = function() return BASE end,
}
REG = { mode = "separate", list = { { id = 1, ent = 101 }, { id = 2, ent = 102 } } }
function TOWNS(list)
  local out = {}
  for _, x in ipairs(list) do
    local carried = {}
    for ci = 3, #x do
      if x[ci] > 0 then carried[ci - 2] = { cargo = x[ci], late = 0, passengers = 0, unhappy = 0 } end
    end
    out[#out + 1] = { town = x[1], population = x[2], state = { cachedRatings = { urban_care = { value = 1 } } }, carried = carried }
  end
  return out
end
function REC(prog, id) for _, r in ipairs(prog.records) do if r.company == id then return r end end end
function EXP(prog, id) local r = REC(prog, id) return r and r.experience end
'''

fails = []


def check(name, cond, got=""):
    print(f"{'ok  ' if cond else 'FAIL'} {name}" + (f": {got}" if got != "" and not cond else ""))
    if not cond:
        fails.append(name)


def main():
    feat_src = open(os.path.join(CONTENT, "mpfever_feat.lua"), encoding="utf-8").read()
    mod_src = open(os.path.join(CONTENT, "mpfever_feat_rank.lua"), encoding="utf-8").read()
    LF = lupa.LuaRuntime(unpack_returned_tuples=True)
    MR = LF.execute(mod_src)
    check("mpfever_feat_rank.lua declares rankscale (separate only, declaration-only)",
          MR.ID == "rank" and len(MR.OPTIONS) == 1 and MR.OPTIONS[1].id == "rankscale"
          and MR.OPTIONS[1].modes == "separate" and MR.TAB is None and MR.sim is None and MR.gui is None)
    check("listed in F.MODULES", re.search(r'F\.MODULES = \{[^}]*"rank"[^}]*\}', feat_src) is not None)
    content = json.load(open(os.path.join(ROOT, "mod", "mpfever_1", "_content.json"), encoding="utf-8"))
    check("listed in _content.json", "mpfever_feat_rank.lua" in content["files"])
    go = json.load(open(os.path.join(ROOT, "launcher", "gameopts.json"), encoding="utf-8"))
    check("listed in launcher/gameopts.json", any(o.get("id") == "rankscale" for o in go["options"]))

    L = lupa.LuaRuntime(unpack_returned_tuples=True)
    L.execute(MOCK)
    L.execute("PG = (function() " + open(os.path.join(CONTENT, "mpfever_progression.lua"), encoding="utf-8").read() + " end)()")
    run = L.eval("function(code) return assert(load(code))() end")

    # PG.scaleOn
    got = run("""
      local a = PG.scaleOn(nil)
      local b = PG.scaleOn({})
      local c = PG.scaleOn({ opts = {} })
      local d = PG.scaleOn({ opts = { rankscale = "1" } })
      local e = PG.scaleOn({ optsText = "stats=1;rankscale=1" })
      local f = PG.scaleOn({ optsText = "myrankscale=1" })
      ENV.MPFEVER_RANKSCALE = "1"
      local g = PG.scaleOn({ opts = {} })
      ENV.MPFEVER_RANKSCALE = "0"
      local h = PG.scaleOn({ opts = { rankscale = "1" } })
      ENV.MPFEVER_RANKSCALE = nil
      return table.concat({ tostring(a), tostring(b), tostring(c), tostring(d), tostring(e), tostring(f), tostring(g), tostring(h) }, ",")""")
    check("PG.scaleOn defaults off, reads st.opts/st.optsText, respects MPFEVER_RANKSCALE override",
          got == "false,false,false,true,true,false,true,false", got)

    # 2-player 50/50 split: scaled reaches full world population pace (5000 vs 4000 unscaled)
    got = run("""
      local pOff, pOn = PG.ensure({}), PG.ensure({})
      PG.tally(pOff, REG, TOWNS({ { 1, 1500, 0, 0 }, { 2, 1500, 0, 0 } }), GAME, nil, nil, false)
      PG.tally(pOff, REG, TOWNS({ { 1, 2500, 100, 0 }, { 2, 2500, 0, 100 } }), GAME, nil, nil, false)
      PG.tally(pOn,  REG, TOWNS({ { 1, 1500, 0, 0 }, { 2, 1500, 0, 0 } }), GAME, nil, nil, true)
      PG.tally(pOn,  REG, TOWNS({ { 1, 2500, 100, 0 }, { 2, 2500, 0, 100 } }), GAME, nil, nil, true)
      return EXP(pOff, 1) .. "/" .. EXP(pOff, 2) .. " vs " .. EXP(pOn, 1) .. "/" .. EXP(pOn, 2)""")
    check("50/50 map split: unscaled gets 4000/4000, scaled matches single-player 5000/5000",
          got == "4000/4000 vs 5000/5000", got)

    # Uneven split: faster-growing company still pulls ahead, capped at total world pop
    got = run("""
      local p = PG.ensure({})
      PG.tally(p, REG, TOWNS({ { 1, 1500, 0, 0 }, { 2, 1500, 0, 0 } }), GAME, nil, nil, true)
      PG.tally(p, REG, TOWNS({ { 1, 2700, 100, 0 }, { 2, 2300, 0, 100 } }), GAME, nil, nil, true)
      return EXP(p, 1) .. "/" .. EXP(p, 2)""")
    check("uneven split: faster company leads (5000) and slower still scales up (4600)",
          got == "5000/4600", got)

    # AFK second company: active company capped at world pop and cannot bank phantom credit
    got = run("""
      local p = PG.ensure({})
      PG.tally(p, REG, TOWNS({ { 1, 1500, 0, 0 }, { 2, 1500, 0, 0 } }), GAME, nil, nil, true)
      -- company 1 grows town 1 by +1000 while company 2 does nothing (world pop = 4000)
      PG.tally(p, REG, TOWNS({ { 1, 2500, 100, 0 }, { 2, 1500, 0, 0 } }), GAME, nil, nil, true)
      local e1a, c1a = EXP(p, 1), REC(p, 1).credit
      -- now company 1 stops, company 2 grows town 2 by +1000 (world pop = 5000)
      PG.tally(p, REG, TOWNS({ { 1, 2500, 100, 0 }, { 2, 2500, 0, 100 } }), GAME, nil, nil, true)
      return e1a .. "/" .. string.format("%.0f", c1a) .. " -> " .. EXP(p, 1) .. "/" .. EXP(p, 2)""")
    check("AFK second company: capped at world pop (4000) with no banked phantom credit",
          got == "4000/1000 -> 4000/5000", got)

    # Shrinking town on company 1 does not trim company 2's earned credit
    got = run("""
      local p = PG.ensure({})
      PG.tally(p, REG, TOWNS({ { 1, 1500, 0, 0 }, { 2, 1500, 0, 0 } }), GAME, nil, nil, true)
      PG.tally(p, REG, TOWNS({ { 1, 2500, 100, 0 }, { 2, 2500, 0, 100 } }), GAME, nil, nil, true)
      PG.tally(p, REG, TOWNS({ { 1, 2300, 100, 0 }, { 2, 2500, 0, 100 } }), GAME, nil, nil, true)
      return string.format("%.0f/%.0f", REC(p, 1).credit, REC(p, 2).credit)""")
    check("town shrinking on company 1 leaves company 2 credit untouched",
          got == "1600/2000", got)

    # Bankrupt (gone) company is excluded from active scale count and unserved-town split
    got = run("""
      local regG = { mode = "separate", list = { { id = 1, ent = 101 }, { id = 2, ent = 102 }, { id = 3, ent = 103, gone = true } } }
      local p = PG.ensure({})
      PG.tally(p, regG, TOWNS({ { 1, 1500, 0, 0, 0 }, { 2, 1500, 0, 0, 0 } }), GAME, nil, nil, true)
      -- town 1 grows +200 served by company 1, town 2 grows +100 unserved: active = 2 (scale = 2)
      PG.tally(p, regG, TOWNS({ { 1, 1700, 100, 0, 0 }, { 2, 1600, 0, 0, 0 } }), GAME, nil, nil, true)
      -- company 1 raw = +200*2 + 100*(1/2)*2 = +500 -> capped at world pop 3300 (credit 300)
      -- company 2 raw = +100*(1/2)*2 = +100 -> exp 3100
      -- company 3 (gone) = +0 -> exp 3000
      return EXP(p, 1) .. "/" .. EXP(p, 2) .. "/" .. EXP(p, 3)""")
    check("gone company excluded from active count and unserved-town split",
          got == "3300/3100/3000", got)

    # First-time migration on an existing savegame with rankscale on
    got = run("""
      local p = PG.ensure({})
      -- world grew from 3000 to 5000 with both companies splitting cargo 50/50
      PG.tally(p, REG, TOWNS({ { 1, 2500, 100, 0 }, { 2, 2500, 0, 100 } }), GAME, nil, nil, true)
      return EXP(p, 1) .. "/" .. EXP(p, 2)""")
    check("first-time init on existing save scales initial split and caps at world pop",
          got == "5000/5000", got)

    # Deterministic regardless of town order
    got = run("""
      local function go(rev)
        local p = PG.ensure({})
        local a = { { 7, 1200, 30, 70 }, { 8, 1000, 10, 0 }, { 9, 800, 0, 5 } }
        local b = { { 7, 1550, 30, 70 }, { 8, 1220, 10, 0 }, { 9, 1010, 0, 5 } }
        if rev then table.sort(a, function(x, y) return x[1] > y[1] end); table.sort(b, function(x, y) return x[1] > y[1] end) end
        PG.tally(p, REG, TOWNS(a), GAME, nil, nil, true)
        PG.tally(p, REG, TOWNS(b), GAME, nil, nil, true)
        return string.format("%.9f/%.9f", REC(p, 1).credit, REC(p, 2).credit)
      end
      return go(false) .. " " .. go(true)""")
    a, b = got.split()
    check("same scaled credit regardless of town order", a == b, got)

    print(f"\n{len(fails)} failure(s)" if fails else "\nall passed")
    return 1 if fails else 0


if __name__ == "__main__":
    sys.exit(main())
