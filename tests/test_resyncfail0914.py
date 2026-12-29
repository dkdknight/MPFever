"""A resynchronisation's load that closes the game: the copy is set aside and the player told what to host (0.9.14, the plan's
S1; #666, #667; launcher/ResyncFail.cs, MainForm.ResyncLoadFailed; switch MPFEVER_RESYNCFAIL=0), offline.

laura's game (the host) wrote a copy of the session the game itself could not read ("Loading game from file MPFever resync",
"While getting JoiningFuture: type = class std::length_error, what = vector too long", the crash handler). Every game closed on
it. MPFever kept nothing of it: the bad copy stayed the newest savegame, the host hosted it again (a second crash), rafael
joined and received it twice (two more). An evening lost on one bad file.
  - ResyncFail.FailedSave: the game's log ends with a failed load of a resynchronisation's copy ("MPFever resync", "MPFever
    resync <player>"), the error less than 10 minutes after the load's first line by the lines' own times; another savegame,
    a load without that error, a failed load followed by another load, that error hours later in a game that had loaded: not;
  - ResyncFail.SetAside: that copy leaves the savegame folders (the game can no longer be given it), kept in MPFever's reports
    folder as failed-resync-<time>.sav for the problem report, the last two; nothing else is touched;
  - ResyncFail.LastAutosave: the session's newest automatic savegame (autosave_<world>_MPFever 1 or 2) of the last day;
  - MainForm.ResyncLoadFailed, when the game closes with an error, before the session is left: both, and a line in MPFever's
    window (13 languages) that says not to host that copy and what to load instead; never on a dedicated server;
  - nothing is retried, nothing is sent, no load is changed: a game that closes as before, and what the player finds after it.
The selftest (MPFever.exe --selftest, SelfTest.RunResyncFail0914) runs the three functions on the reports' lines and on files
it writes. In a game it cannot be provoked without a savegame the game cannot read (laura's file was asked for).
Run: python tests/test_resyncfail0914.py
"""
import datetime
import json
import os
import re
import sys

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
fails = []


def check(cond, name, got=""):
    print(("ok   " if cond else "FAIL ") + name + (f" ({got})" if got != "" and not cond else ""))
    if not cond:
        fails.append(name)


def read(*p):
    return open(os.path.join(ROOT, *p), encoding="utf-8-sig").read().replace("\r\n", "\n")


rf, mf, st = read("launcher", "ResyncFail.cs"), read("launcher", "MainForm.cs"), read("launcher", "SelfTest.cs")

# ---- the log
m = re.search(r"public static string FailedSave\(string log\)\n        \{.*?\n        \}\n", rf, re.S)
fs = m.group(0) if m else ""
check('int f = log.LastIndexOf(from, StringComparison.Ordinal);' in fs and 'const string from = "Loading game from file ";' in fs, "FailedSave: the LAST load of the log")
check('if (!save.StartsWith("MPFever resync", StringComparison.Ordinal)' in fs and "save.IndexOfAny(Path.GetInvalidFileNameChars()) >= 0" in fs, "  only a resynchronisation's copy, a name that is a file name")
check('int w = log.IndexOf("While getting JoiningFuture:", e, StringComparison.Ordinal);\n            if (w < 0) return null;' in fs, "  and the game's error after it")
check("DateTime? t0 = Stamp(log, f), t1 = Stamp(log, w);" in fs
      and "if (t0 == null || t1 == null || t1.Value < t0.Value || (t1.Value - t0.Value).TotalSeconds > MaxLoadSeconds) return null;" in fs
      and "public const int MaxLoadSeconds = 600;" in rf, "  less than 10 minutes after the load's first line, by the lines' own times (no time read: nothing)")


def failed_save(log):
    f = log.rfind("Loading game from file ")
    if f < 0:
        return None
    e = log.find("\n", f)
    if e < 0:
        return None
    save = log[f + len("Loading game from file "):e].strip()
    if not save.startswith("MPFever resync"):
        return None
    w = log.find("While getting JoiningFuture:", e)
    if w < 0:
        return None

    def stamp(at):
        mm = re.match(r"\[(\d{4}-\d\d-\d\d \d\d:\d\d:\d\d)", log[log.rfind("\n", 0, at) + 1:])
        return datetime.datetime.strptime(mm.group(1), "%Y-%m-%d %H:%M:%S") if mm else None

    t0, t1 = stamp(f), stamp(w)
    if t0 is None or t1 is None or t1 < t0 or (t1 - t0).total_seconds() > 600:
        return None
    return save


LOAD = "[2026-12-24 16:05:32Z - MESSAGE  - Load Game Pool 1 - Main           ]  Loading game from file MPFever resync rafael\n"
BAD = "[2026-12-24 16:05:36Z - WARNING  - Main Thread      - Main           ]  While getting JoiningFuture: type = class std::length_error, what = vector too long\n"
check(failed_save(LOAD + BAD) == "MPFever resync rafael" and failed_save(LOAD) is None and failed_save(LOAD + BAD + LOAD) is None
      and failed_save(LOAD.replace("MPFever resync rafael", "My game") + BAD) is None, "  the same reading in Python on the lines of #667")
check(failed_save(LOAD + BAD.replace("16:05:36Z", "19:05:36Z")) is None and failed_save(LOAD + BAD.replace("16:05:36Z", "16:15:32Z")) == "MPFever resync rafael"
      and failed_save(LOAD + BAD[BAD.index("While"):]) is None, "  the error hours later, or a line without its time: not")

# ---- the files
m = re.search(r"public static string SetAside\(.*?\n        \}\n", rf, re.S)
sa = m.group(0) if m else ""
check('saveDirs.Select(d => Path.Combine(d, save + ".sav")).Where(File.Exists).OrderByDescending(File.GetLastWriteTimeUtc)' in sa and "File.Move(files[0], to);" in sa
      and '"failed-resync-" + now.ToString("yyyyMMdd-HHmmss", CultureInfo.InvariantCulture)' in sa, "SetAside: the newest file of that name moved to failed-resync-<time>.sav")
check("foreach (var f in files.Skip(1))" in sa and "if (new FileInfo(f).Length == len) File.Delete(f);" in sa, "  the same copy in another savegame folder goes too, a file of another size stays")
check(sa.count("File.Delete(") == 2 and 'Directory.GetFiles(keepDir, "failed-resync-*.sav")' in sa and ".Skip(Kept))" in sa and "public const int Kept = 2;" in rf,
      "  nothing else is deleted but the kept copies beyond the last two")
check("it stays in the savegame folder\"); return null; }" in sa, "  a copy that cannot be moved stays where it was, said")
check("public static string KeepDir => Reporter.ReportsDir;" in rf, "  kept in MPFever's reports folder")
m = re.search(r"public static string LastAutosave\(.*?\n        \}\n", rf, re.S)
la = m.group(0) if m else ""
check('Directory.GetFiles(d, "autosave_*.sav")' in la and 'n.EndsWith("_MPFever 1", StringComparison.Ordinal)' in la and 'n.EndsWith("_MPFever 2", StringComparison.Ordinal)' in la
      and "if (t < since || new FileInfo(f).Length == 0) continue;" in la, "LastAutosave: the session's automatic savegames only, recent, not empty")
srv = read("launcher", "Server.cs")
check('return "autosave_" + w + "_MPFever " + (n % 2 == 0 ? 2 : 1);' in srv, "  the names MainForm.HostAutosaveName gives")

# ---- the launcher
i = mf.index("menuGame.Exited += () =>")
ex = mf[i:mf.index("MenuStatus();", i)]
check("ResyncLoadFailed(g);" in ex and ex.index("ResyncLoadFailed(g);") < ex.index("LeaveOnGameExit();") and ex.index("ResyncLoadFailed(g);") > ex.index("if (again != null)"),
      "the game closed: looked at before the session is left (not for a game MPFever restarts itself)")
m = re.search(r"void ResyncLoadFailed\(GameLink g\)\n        \{.*?\n        \}\n", mf, re.S)
rl = m.group(0) if m else ""
check("if (ServerMode || !ResyncFail.On) return;" in rl and 'public static bool On => Environment.GetEnvironmentVariable("MPFEVER_RESYNCFAIL") != "0";' in rf,
      "ResyncLoadFailed: MPFEVER_RESYNCFAIL=0 and a dedicated server: nothing")
check("if (g?.ExitCode == null || g.ExitCode.Value == 0) return;" in rl and "string save = ResyncFail.FailedSave(ResyncFail.Tail(Reporter.GameLog()));\n                if (save == null) return;" in rl,
      "  only a game closed with an error whose log ends with that failed load")
check("ResyncFail.SetAside(dirs, save, ResyncFail.KeepDir, DateTime.Now" in rl and "hostGame != null ? ResyncFail.LastAutosave(dirs, DateTime.Now.AddHours(-24), out when) : null" in rl,
      "  the copy set aside; the host is named its newest automatic savegame of the last day")
check("Log.Err(text);" in rl and rl.rstrip().endswith('catch (Exception e) { Log.Dim("resynchronisation load failure check: " + e.Message); }\n        }'), "  said in MPFever's window; an error there stops nothing")
check("ToGame(" not in rl and ".Send(" not in rl and "HostChat(" not in rl, "  nothing is sent to a game or to a player")
lang = json.loads(read("launcher", "lang.json"))["texts"]
texts = re.findall(r'"((?:The game could not load the copy|That copy was set aside)[^"]*)"', rl)
check(len(texts) == 3 and all(t in lang and len(lang[t]) == 11 for t in texts), "  its three texts in French, English and the 11 other languages", len(texts))
check("ok &= RunResyncFail0914();" in st and "static bool RunResyncFail0914()" in st and "ResyncFail.SetAside(" in st and "ResyncFail.LastAutosave(" in st, "the selftest runs it")
chg = read("docs", "CHANGELOG.txt")
check("MPFEVER_RESYNCFAIL=0" in chg[:chg.index("0.9.13 - ")], "the changelog of 0.9.14 names it")

print(f"\n{len(fails)} failure(s)" if fails else "\nall passed")
sys.exit(1 if fails else 0)
