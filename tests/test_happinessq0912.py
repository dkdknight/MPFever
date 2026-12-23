"""Offline test of the towns' passenger happiness rating kept in steps (0.9.12, #658, DET.townRatingList).

#658 (Samu and Holzi, 0.9.11, no mods, 2026-12-22): five reloads in 52 minutes, four of them on "script:towns". In the dumps of
the last drift (checks 175/176, both games) the only towns' values apart were
  towns.townStates.16.cachedRatings.people_happiness.value = 0.9456360284 (Samu)  0.9455208505 (Holzi)
  towns.townStates.7.cachedRatings.people_happiness.value  = 0.9989526654 (Samu)  0.9989534327 (Holzi)
The rating comes from api.engine.util.town.getTownHappinessStats (counts of unhappy travellers): a few persons going otherwise
move it by 1e-4. Now town_util.getRatingHappiness, which the towns' script and its parallel helper call (GetRating
"people_happiness", town_util_parallel.getRatingHappiness), gives its value in steps of 1/64 as pollution, noise and traffic:
  - the report's values fall on the same step on both games (61/64 and 64/64);
  - MPFEVER_HAPPINESSQ=0: the engine's value, as before; =<n>: steps of 1/n; the other three keep their own switches;
  - wrapped once; a game without the function says so and keeps the others.
Needs lupa (pip install lupa). Run: python tests/test_happinessq0912.py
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


def check(cond, name):
    print(("ok   " if cond else "FAIL ") + name)
    if not cond:
        fails.append(name)


bridge = open(os.path.join(CONTENT, "mpfever_bridge.script.lua"), encoding="utf-8").read().replace("\r\n", "\n")
i = bridge.find("DET.townQ = function(")
j = bridge.find("\nend\n", bridge.find("function DET.installTownRatings()", i)) + 5
check(i > 0 and j > i, "DET.installTownRatings found")
code = bridge[i:j]
check('fn = "getRatingHappiness", key = "people_happiness", var = "MPFEVER_HAPPINESSQ"' in code, "people_happiness in DET.townRatingList")


def runtime(env=None, happiness=True):
    L = lupa.LuaRuntime(unpack_returned_tuples=True)
    L.execute('''
    DET = {}; C = { ACTIVE = true }; LOG = {}; ENV = {}
    os.getenv = function(k) return ENV[k] end
    function log(s) LOG[#LOG + 1] = s end
    VALUE = 0.5
    TU = {}
    TU.getRatingPollution = function(entity, townState) return VALUE end
    TU.getRatingNoise = function(entity, townState) return VALUE end
    TU.getRatingTraffic = function(entity, townState) return VALUE end
    -- as the game's: getRatingHappiness reads the engine's statistics, then calls the module's getRatingHappinessFromStats
    TU.getRatingHappinessFromStats = function(stats, townState) return VALUE end
    if %s then TU.getRatingHappiness = function(entity, townState) return TU.getRatingHappinessFromStats({}, townState) end end
    TU.GetRating = function(key)
      if key == "pollution" then return { key = key, getRating = TU.getRatingPollution } end
      if key == "noise" then return { key = key, getRating = TU.getRatingNoise } end
      if key == "traffic_congestion" then return { key = key, getRating = TU.getRatingTraffic } end
      if key == "people_happiness" then return { key = key, getRating = TU.getRatingHappiness } end
    end
    -- as town_util_parallel.getRatingHappiness: the module's field read at the call
    PAR = function(entity, townState) return TU.getRatingHappiness(entity, townState) end
    function ug_require(path)
      if path == "/game_mechanics/towns/town_util.tl" then return TU end
      error("module not found: " .. path)
    end
    ''' % ("true" if happiness else "false"))
    for k, v in (env or {}).items():
        L.execute('ENV["%s"] = "%s"' % (k, v))
    L.execute(code)
    return L


L = runtime()
L.execute("DET.installTownRatings()")
rate = L.eval('function(key, v) VALUE = v return TU.GetRating(key).getRating(1, {}) end')
par = L.eval('function(v) VALUE = v return PAR(1, {}) end')
check(rate("people_happiness", 0.9456360284) == 61 / 64 and rate("people_happiness", 0.9455208505) == 61 / 64,
      "#658 town 16: both games' happiness on the same step (61/64)")
check(rate("people_happiness", 0.9989526654) == 1.0 and rate("people_happiness", 0.9989534327) == 1.0,
      "#658 town 7: both games' happiness on the same step (64/64)")
check(par(0.9456360284) == 61 / 64 and par(0.9455208505) == 61 / 64, "the parallel helper's call gets the same steps")
check(rate("people_happiness", 0.0) == 0.0 and rate("people_happiness", 1.0) == 1.0, "0 and 1 kept")
check(rate("pollution", 0.7808833144) == 50 / 64 and rate("noise", 0.6701461792) == 43 / 64
      and rate("traffic_congestion", 0.9849569798) == 63 / 64, "pollution, noise and traffic unchanged")
line = L.eval("LOG[1]")
check("people_happiness kept in steps of 1/64" in line and "not seen" not in line, "said in the ratings' log line: " + line)
L.execute("DET.townRatings = nil; DET.installTownRatings()")
check(rate("people_happiness", 0.9456360284) == 61 / 64 and L.eval("TU.__mpfHappiness ~= nil"), "installed twice: wrapped once")
check(L.eval('(function() VALUE = 0/0; local v = TU.getRatingHappiness(1, {}) return v ~= v end)()') is True, "not a number: left as it is")

L = runtime({"MPFEVER_HAPPINESSQ": "0"})
L.execute("DET.installTownRatings()")
rate = L.eval('function(key, v) VALUE = v return TU.GetRating(key).getRating(1, {}) end')
check(rate("people_happiness", 0.9456360284) == 0.9456360284 and "MPFEVER_HAPPINESSQ=0" in L.eval("LOG[1]"),
      "MPFEVER_HAPPINESSQ=0: the engine's value, as before, and said")
check(rate("noise", 0.6701461792) == 43 / 64, "the other ratings keep their steps")
L = runtime({"MPFEVER_HAPPINESSQ": "16"})
L.execute("DET.installTownRatings()")
rate = L.eval('function(key, v) VALUE = v return TU.GetRating(key).getRating(1, {}) end')
check(rate("people_happiness", 0.9456360284) == 15 / 16, "MPFEVER_HAPPINESSQ=16: steps of 1/16")
L = runtime(happiness=False)
L.execute("DET.installTownRatings()")
check("people_happiness not found" in L.eval("LOG[1]") and "noise kept in steps" in L.eval("LOG[1]"),
      "a game without the function: said, the others still kept in steps")

print(f"\n{len(fails)} failure(s)" if fails else "\nall passed")
sys.exit(1 if fails else 0)
