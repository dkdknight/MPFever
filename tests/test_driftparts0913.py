"""The "drift parts" line of a forced check (SDUMP.parts, 0.9.13, #658) and the townburst scenario's additions, without a game.

#658: 5 reloads in 52 minutes, "script:towns" first in 4. Read from the two games' logs: every build of the session had the same
town statistics on both games, in the same order; the towns' penalties of the kept dumps were the same at the same moment (two
ring dumps of one game time, 6 builds apart in a pause, had been compared); the last drift was the people's happiness of two
towns, after persons that took other destinations. The dumps of the first four drifts were gone (three slots). So no fix of
the towns' penalties: one line of mod.log a forced check, that says which part of the dump went apart. Checked here:
  - SDUMP.parts run on made-up dumps: the same line whatever the order of the lines; a penalty changed moves "penalties" and
    that town's digest only; a happiness changed moves "happiness" and that town only; a person changed moves "persons" only;
  - the line is written at forced checks only, with its switch (MPFEVER_DRIFTPARTS=0);
  - the townburst scenario: the builds are a tool's (playerInitiated), the towns are read at the burst's end too, the count
    line says when the burst did not reach the towns, the persons' digest has its switch.
Run: python tests/test_driftparts0913.py
"""
import os
import re
import sys

import lupa

HERE = os.path.dirname(os.path.abspath(__file__))
CONTENT = os.path.join(HERE, "..", "mod", "mpfever_1", "content")
failures = []


def read(name):
    with open(os.path.join(CONTENT, name), encoding="utf-8") as f:
        return f.read().replace("\r\n", "\n")


def check(what, cond):
    print(("  ok    " if cond else "  FAIL  ") + what)
    if not cond:
        failures.append(what)


bridge = read("mpfever_bridge.script.lua")
auto = read("mpfever_autotest.lua")
common = read("mpfever_common.lua")

m = re.search(r"^function SDUMP\.parts\(dump\)\n.*?^end\n", bridge, re.S | re.M)
check("SDUMP.parts is there", m is not None)
h = re.search(r"^function C\.hashStr\(h, s\)\n.*?^end\n", common, re.S | re.M)
check("C.hashStr is there", h is not None)
if not (m and h):
    sys.exit(1)

lua = lupa.LuaRuntime(unpack_returned_tuples=True)
lua.execute("C = {} SDUMP = {}\n" + h.group(0) + m.group(0))
parts = lua.eval("function(t) return SDUMP.parts(t) end")


def run(lines):
    return parts(lua.table_from(lines))


def fields(line):
    out = {}
    for name in ("towns penalties", "happiness", "other ratings", "rest"):
        out[name] = re.search(re.escape(name) + r" (\d+)", line).group(1)
    out["persons"] = re.search(r"; persons (\S+)", line).group(1)
    out["town buildings"] = re.search(r"; town buildings (\S+)", line).group(1)
    out["pen by town"] = dict(x.split(":") for x in re.search(r"penalties by town (.*?) ; happiness", line).group(1).split() if ":" in x)
    out["hap by town"] = dict(x.split(":") for x in re.search(r"happiness by town (.*)$", line).group(1).split() if ":" in x)
    return out


BASE = [
    "celebrations.x.counter = 7897",
    "towns.townStates.18.cachedRatings.people_happiness.value = 0.9",
    "towns.townStates.18.cachedRatings.urban_care.value = 0.2437696982",
    "towns.townStates.18.eventFactors.reasonToPenalty.TerrainModification = 0.1183508936",
    "towns.townStates.18.eventFactors.reasonToPenalty.Trees = 0.2527659246",
    "towns.townStates.18.eventFactors.score = 0.2437696982",
    "towns.townStates.7.cachedRatings.people_happiness.value = 0.9989526654",
    "towns.townStates.7.cachedRatings.urban_care.value = 0.9128942129",
    "towns.townStates.7.eventFactors.reasonToPenalty.TerrainModification = 0.003519170215",
    "towns.townStates.7.lastUpdate = 112067800",
    "towns.version = 3",
    "~person 105040 = happy 1 at 96876 dest 104999,146736,96876 modes 0,1,1 last 1 times 0,0,0 upd 112076000 pick 100913200 moving",
    "~person 105147 = happy 1 at 92385 dest 105673,92385,107348 modes 0,1,1 last 1 times 0,0,0 upd 112075600 pick -1 moving",
    "~townbuilding 77767 = cap 77768 type 1 n 12 level 1 built 0 con 77766 stock -1 town 7 @10.0,20.0",
]
print("SDUMP.parts")
base = fields(run(BASE))
check("the same line whatever the order of the dump's lines", run(BASE) == run(list(reversed(BASE))))
check("persons and town buildings counted (2, 1)", base["persons"].startswith("2/") and base["town buildings"].startswith("1/"))
check("one digest a town (7 and 18), towns in the order of their numbers",
      list(base["pen by town"]) == ["7", "18"] and list(base["hap by town"]) == ["7", "18"])


def changed(a, b):
    return sorted(k for k in a if a[k] != b[k])


# the two values of #658 for town 7 (two moments of one pause): the penalties' digest moves, and town 7's only
pen = fields(run([l.replace("TerrainModification = 0.003519170215", "TerrainModification = 0.01808684937") for l in BASE]))
check("a penalty changed: 'towns penalties' and the towns' list only", changed(base, pen) == ["pen by town", "towns penalties"])
check("... town 7's digest, not town 18's", pen["pen by town"]["7"] != base["pen by town"]["7"] and pen["pen by town"]["18"] == base["pen by town"]["18"])
# the last drift of #658: the people's happiness of town 7 (0.9989526654 / 0.9989534327)
hap = fields(run([l.replace("0.9989526654", "0.9989534327") for l in BASE]))
check("a happiness changed: 'happiness' and the towns' list only", changed(base, hap) == ["hap by town", "happiness"])
check("... town 7's digest, not town 18's", hap["hap by town"]["7"] != base["hap by town"]["7"] and hap["hap by town"]["18"] == base["hap by town"]["18"])
rat = fields(run([l.replace("urban_care.value = 0.9128942129", "urban_care.value = 0.8932425204") for l in BASE]))
check("another rating changed: 'other ratings' only", changed(base, rat) == ["other ratings"])
rest = fields(run([l.replace("lastUpdate = 112067800", "lastUpdate = 112068000") for l in BASE]))
check("the rest of the towns' state changed: 'rest' only", changed(base, rest) == ["rest"])
per = fields(run([l.replace("dest 104999,146736,96876", "dest 104999,146736,85516") for l in BASE]))
check("a person's destination changed: 'persons' only", changed(base, per) == ["persons"])
none = fields(run([l for l in BASE if not l.startswith("~")]))
check("a dump without the persons: '-' for them, the towns' digests unchanged",
      none["persons"] == "-" and none["town buildings"] == "-" and changed(base, none) == ["persons", "town buildings"])
other = fields(run([l.replace("counter = 7897", "counter = 7898") for l in BASE]))
check("another script's state is not in the line", changed(base, other) == [])
check("an empty dump gives a line", "penalties by town - ; happiness by town -" in run([]))

print("the bridge")
call = re.search(r'if forced and os\.getenv\("MPFEVER_DRIFTPARTS"\) ~= "0" then\n\s*pcall\(function\(\) log\("drift parts check " \.\. tostring\(checkN\)[^\n]*SDUMP\.parts\(dump\)\) end\)', bridge)
check("the line is written at forced checks only, in a pcall, with its switch MPFEVER_DRIFTPARTS=0", call is not None)
check("... after the dump is sorted and written, before the drift's dump is kept",
      call is not None and bridge.find("table.sort(dump)") < call.start() < bridge.find("pcall(SDUMP.keepDrift, SDUMP.driftN, dump)"))
check("SDUMP.parts reads the dump's lines only (nothing of the game)", "api." not in m.group(0) and "getenv" not in m.group(0))

print("townburst")
tb = re.search(r"^H\.townburst = function\(from, p\)\n.*?^end\n", auto, re.S | re.M)
check("H.townburst is there", tb is not None)
TB = tb.group(0) if tb else ""
check("the builds are a tool's: playerInitiated true (the towns count nothing else)", "deferredSend(G.wbp(P, ctx, false, true)" in TB)
check("the towns before, at the burst's end and after the soak",
      all(('dumpTowns("' + p + ' town")') in TB for p in ("TOWNBURST0", "TOWNBURST1", "TOWNBURST")))
check("the burst's end is read before the session runs again, 3 s after the other game's last build",
      0 < TB.find("G.frames + 180, fn = run") < TB.find('dumpTowns("TOWNBURST1 town")') < TB.find("speedReq(1)", TB.find('dumpTowns("TOWNBURST1 town")')))
check("the count line says when the burst did not reach the towns", "TOWNBURST towns: " in TB and "THE BURST DID NOT REACH THE TOWNS" in TB)
check("the persons' destinations: one digest and a file, with its switch",
      'dumpPersons("TOWNBURST persons")' in TB and "townburst_persons.txt" in TB and 'os.getenv("MPFEVER_TOWNBURST_PERSONS") == "0"' in TB)
ok, err = lua.eval("function(src) local f, e = (loadstring or load)(src, '=autotest'); return f ~= nil, e end")(auto)
check("mpfever_autotest.lua compiles" + ("" if ok else " (" + str(err) + ")"), bool(ok))

print()
if failures:
    print(str(len(failures)) + " FAILED")
    sys.exit(1)
print("all ok")
