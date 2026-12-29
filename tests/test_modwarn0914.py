"""Offline test (0.9.14): the lobby warns about the mods whose builds go through in a session since 0.9.14 only and stopped the game before
(launcher/Mods.cs Known, launcher/lang.json, docs/MODS.md).

The stored reports of 0.9.13 (#665, #674, #675, #692): a street or track a mod's script builds with new junctions is refused in a
session (754 of the 755 seen), and on the game's build 40464 the first such build of a game stopped it four times
(street_util::CreateShapes): Parallel Tracks (parallel_tracks_1, #674), Better Road Tools' track tools (mt_road_builder, #675),
Organic Towns' town streets (square_organic_towns, #665). Sessions with Organic Towns also resynchronise often (#692: 12 times in
2 h). The lobby said "script read: nothing that desynchronises" for Parallel Tracks, "made compatible" for Organic Towns, and
judged Better Road Tools by its files. These builds are made in the mod's own form since 0.9.14 (test_gsnorenum0914.py, autotest
"modstreet"), not yet seen with the mods themselves in a long session: the lobby shows the three as "caution" with a note that
says so.
Nothing else changes: a "caution" verdict is a line in the lobby and in the log, it turns nothing off.

Run: python tests/test_modwarn0914.py
"""
import json
import os
import re
import sys

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
fails = []


def check(cond, name):
    print(("ok   " if cond else "FAIL ") + name)
    if not cond:
        fails.append(name)


def read(*p):
    return open(os.path.join(ROOT, *p), encoding="utf-8-sig").read().replace("\r\n", "\n")


mods = read("launcher", "Mods.cs")
st = read("launcher", "SelfTest.cs")
menu = read("mod", "mpfever_1", "content", "mpfever_menu.lua")
docs = read("docs", "MODS.md")
lang = json.load(open(os.path.join(ROOT, "launcher", "lang.json"), encoding="utf-8-sig"))["texts"]

TRACKS = "Risky: its builds go through in a session only since 0.9.14, and that is still new (#674, #675)."
TOWNS = "Risky: causes frequent resynchronisations in a session; its town streets are built there only since 0.9.14, and that is still new (#665, #692)."
known = mods[mods.index("static readonly Dictionary<string, Func<Verdict>> Known"):mods.index("static readonly string[] CheckedOk")]
for mod, name, note in (("parallel_tracks_1", "Parallel Tracks", TRACKS), ("mt_road_builder", "Better Road Tools", TRACKS), ("square_organic_towns", "Organic Towns", TOWNS)):
    m = re.search(r'\["' + mod + r'"\] = \(\) => new Verdict \{ Level = "(\w+)", Note = T\("([^"]*)", "([^"]*)"\) \},', known)
    check(m is not None and m.group(1) == "caution", f"{name} ({mod}): a known verdict, shown as a warning")
    check(m is not None and m.group(3) == note, "  its note in English")
    check(m is not None and m.group(2).startswith("Risqué : ") and m.group(2).count("#") == note.count("#"), "  and in French")
check("causes frequent resynchronisations in a session" in TOWNS and "resynchronisations fréquentes en session" in known, "Organic Towns: frequent resynchronisations in a session, in both languages")
for note in (TRACKS, TOWNS):
    tr = lang.get(note, {})
    check(len(tr) >= 11 and all(v.strip() for v in tr.values()), f"translated in every language of the launcher ({len(tr)}): {note[:40]}...")
    check(all(all(n in v for n in re.findall(r"#\d+", note)) for v in tr.values()), "  with the issues' numbers")

# a known verdict is looked up first: the lists the three were (and still are) in no longer decide
judge = mods[mods.index("public static Verdict Judge(string id, string kind, bool usesApi = false)"):]
judge = judge[:judge.index("\n        }\n")]
check(judge.index("Known.TryGetValue(id, out var k)) return k();") < judge.index("Checked(id)") and judge.index("Known.TryGetValue") < judge.index("usesApi &&"),
      "Mods.Judge: the known verdicts win over the lists of mods read and over the mod API")
# and "caution" only shows: the lobby turns a mod's state bad (a refused start) for "bad" alone
check('if m.level == "bad" then m.state = "bad"' in menu and 'if (v.Level == "bad") c.Bad.Add(e.Name);' in mods, "a warning turns nothing off (only \"bad\" does)")

sec = docs[docs.index("### To check, or to avoid"):docs.index("## What MPFever shows in the lobby")]
row = next((l for l in sec.split("\n") if l.startswith("| Parallel Tracks, Better Road Tools, Organic Towns |")), "")
check(row != "" and "**Risky for now**" in row and all(("issues/%d)" % n) in row for n in (665, 674, 675, 692)), "MODS.md: the three mods under « To check, or to avoid », with their issues")
check(docs.count("see « To check, or to avoid » (0.9.14)") == 2, "  and a pointer in the rows that said they worked")

check("ok &= RunModWarn0914();" in st and "static bool RunModWarn0914()" in st, "launcher self-test RunModWarn0914 registered")

print(f"\n{len(fails)} failure(s)" if fails else "\nall passed")
sys.exit(1 if fails else 0)
