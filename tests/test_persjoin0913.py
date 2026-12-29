"""0.9.13 (#645 #648): a mod whose absence changes how the savegame loads is not a personal mod.

Report #648 (lukas host, Philipp, 0.9.11): the host's savegame had "Grid Build Menu" (grid_build_menu, interface files only, so
found personal); Philipp's PC did not have it, his launcher left it out of his loads ("drop grid_build_menu") and every load of
his made another world (free-id queue 362 against 252): a reload every 5 minutes. The 0.9.12 fallback loads again a mod a
player TURNED OFF and has; Philipp did not have the mod, so the first resynchronisation and all the next ones stayed.

Checks the launcher's source (the behaviour itself runs in the launcher's self-test, "0.9.13 mod that changes the load when left
out", through run_all.py --exe):
  - Mods.Info turns a load-unsafe mod's personal verdict into a reason (so Describe sends no "auto" mark, IsMine is false);
  - grid_build_menu is known; MPFEVER_PERSONALUNSAFE=0 restores 0.9.12;
  - a proven load split teaches the ids to every PC ("plandropsoff" carries them, settings personal.unsafe);
  - the 0.9.12 behaviours stay: LoadSplitDrops, PlanWithoutDrops, MPFEVER_NOPERSONALOFF.
"""
import pathlib, re, sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
mods = (ROOT / "launcher" / "Mods.cs").read_text(encoding="utf-8")
main = (ROOT / "launcher" / "MainForm.cs").read_text(encoding="utf-8")
selft = (ROOT / "launcher" / "SelfTest.cs").read_text(encoding="utf-8")
fails = []


def check(cond, what):
    print(("ok    " if cond else "FAIL  ") + what)
    if not cond:
        fails.append(what)


def body(src, head):
    i = src.index(head)
    j = src.index("{", i)
    depth, k = 0, j
    while True:
        if src[k] == "{":
            depth += 1
        elif src[k] == "}":
            depth -= 1
            if depth == 0:
                return src[j:k + 1]
        k += 1


info = body(mods, "static Tuple<string, string, string> Info(string id)")
check("IsLoadUnsafe(id)" in info and "LoadUnsafeWhy" in info, "Mods.Info: a load-unsafe mod found personal gets a reason not to be")
check(re.search(r't\.Item3 == ""\s*&&\s*IsLoadUnsafe\(id\)', info) is not None, "  only a mod found personal is changed (the others keep their own reason)")
# ((0.9.16) the cache, kept in mpfever_mods.txt too, is filled by InfoOf, which knows nothing of the learned mods)
infoof = body(mods, "static Tuple<string, string, string> InfoOf(string d, string key)")
check("infoCache[key] = l" in infoof and "LoadUnsafe" not in infoof and info.index("InfoOf(d, Stamp(d))") < info.index("IsLoadUnsafe(id)"), "  the cache keeps the files' verdict: a mod learned later changes at once")

known = re.search(r"LoadUnsafeKnown\s*=\s*new HashSet<string>\([^)]*\)\s*\{([^}]*)\}", mods)
check(known is not None and '"grid_build_menu"' in known.group(1), "grid_build_menu is in the known list (#648)")
unsafe = body(mods, "public static bool IsLoadUnsafe(string id)")
check('"MPFEVER_PERSONALUNSAFE") == "0"' in unsafe and "return false" in unsafe, "MPFEVER_PERSONALUNSAFE=0: no mod is load-unsafe (0.9.12)")
check("LoadUnsafeLearned.Contains(id)" in unsafe, "  the mods a session proved count too")

ismine = body(mods, "public static bool IsMine(string id)")
check("Forced.Contains(id)) return true" in ismine and 'Info(id).Item3 == ""' in ismine, "IsMine still goes by Info: such a mod is not added to a game without it; taken by hand stays the player's choice")
describe = body(mods, "public static string Describe(string list)")
check('i.Item3 == "" ? "auto"' in describe, "Describe still marks by Info: the host sends such a mod without the personal mark")

dropped = body(mods, "public static List<string> DroppedIds(IEnumerable<string> loadMods)")
check('StartsWith("-")' in dropped and "mpfever_1" in dropped, "DroppedIds: the '-id' entries of the loads, never MPFever itself")

split = body(main, "void OnLoadSplit(List<string> names, Dictionary<string, Dictionary<object, object>> got)")
check("Mods.DroppedIds(mods.Values)" in split and '[\\"ids\\"]=' in split and "NoteLoadUnsafe(dropped, true)" in split, "OnLoadSplit: the host notes the mods left out and names them to the players")
check('"MPFEVER_NOPERSONALOFF") != "1"' in split and "LoadSplitDrops(names, mods)" in split, "  0.9.12: only when a load left a mod out, MPFEVER_NOPERSONALOFF=1 tells only")
note = body(main, "void NoteLoadUnsafe(List<string> ids, bool chat)")
check('SaveSetting("personal.unsafe"' in note and '"MPFEVER_PERSONALUNSAFE") == "0"' in note, "NoteLoadUnsafe: kept in the settings; not with the switch off")
check('Mods.LoadUnsafeLearned = Set("personal.unsafe")' in main, "the settings are read at start")
check(re.search(r'm\.Kind == "plandropsoff"\)\s*\{[^}]*planDropsOff = true;[\s\S]{0,400}?NoteLoadUnsafe\(Mods\.DroppedIds', main) is not None, "a player's launcher notes the ids the host names")
check("PlanWithoutDrops(plan, id => Mods.Dir(id) != null" in main, "0.9.12: a mod turned off and present is still loaded again at the next resynchronisation")

check("ok &= RunLoadUnsafe0913();" in selft and "static bool RunLoadUnsafe0913()" in selft, "the launcher's self-test runs the behaviour")

if fails:
    print("\n%d check(s) failed" % len(fails))
    sys.exit(1)
print("\nall passed")
