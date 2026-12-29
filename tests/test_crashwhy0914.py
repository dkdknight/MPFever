"""A crash summary that cannot be made says why, the dump is read in pieces, and a game closed because it no longer
answered is not called a crash (0.9.14, the plan's D5; launcher/CrashSummary.cs, Reporter.Collect / HangNote / IssueBody in
launcher/Reporter.cs, ReportSummary in launcher/ReportShare.cs; switches MPFEVER_CRASHSUMMARYWHY=0, MPFEVER_REPORTHANG=0).

  - Reports whose crash dump gave no summary said nothing (#674, #675, #651): no file, a file still empty, one too big, another
    kind of file? CrashSummary.Make(path, out why) gives the reason (the file's size, its first bytes when it is no
    minidump), and the report's game/crash_summary.txt says "No crash summary: <why>".
  - The whole dump was loaded in memory (File.ReadAllBytes, 2 GB at most). It is now read in pieces of 64 KB as the summary
    asks for them (CrashSummary.Src): the header, the lists, the crashed thread's stack, whatever the file's size.
  - 0xCFFFFFFF is the exit code of a game that no longer answered and was closed (24 kept reports: 10 after an assertion,
    5 after "Possible hang detected", 5 after an error caught earlier). With an older crash file of the same run (#687: a mod's error caught 13 minutes before), MPFever said "after a
    crash of the game" and showed that older error's summary. The report's head now says "after the game did not answer and
    was closed (code 0xCFFFFFFF): no crash file of that moment (the newest one is from ...)", and the issue's first line too.
The selftest (MPFever.exe --selftest, SelfTest.RunCrashWhy0914) runs all of it on files it writes; tests/test_crashsummary0715.py
keeps the summary itself.
Run: python tests/test_crashwhy0914.py
"""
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


cs, rep, share, st = read("launcher", "CrashSummary.cs"), read("launcher", "Reporter.cs"), read("launcher", "ReportShare.cs"), read("launcher", "SelfTest.cs")

# ---- why there is no summary
check("public static string Make(string path) => Make(path, out _);" in cs and "public static string Make(string path, out string why)" in cs,
      "CrashSummary.Make(path, out why); the call without a reason kept")
m = re.search(r"public static string Make\(string path, out string why\)\n        \{.*?\n        \}\n", cs, re.S)
mk = m.group(0) if m else ""
check('if (!fi.Exists) { why = "no such file"; return null; }' in mk and 'byte(s): too small for a crash dump' in mk, "no file, a file too small: said with its size")
check('why = "not a minidump: the file (" + Size(fi.Length) + ") starts with "' in mk and "4D 44 4D 50 (MDMP)" in mk, "another kind of file: its size and its first four bytes")
check('catch (Exception e) { if (!old) why = "the file could not be read (" + e.GetType().Name + ")"; return null; }' in mk, "a file that cannot be read: the kind of error, no path")
check('bool old = Environment.GetEnvironmentVariable("MPFEVER_CRASHSUMMARYWHY") == "0";' in mk
      and "if (!fi.Exists || fi.Length < 64 || fi.Length > (1L << 31)) return null;\n                    return Make(File.ReadAllBytes(path));" in mk,
      "MPFEVER_CRASHSUMMARYWHY=0: the whole file, 2 GB at most, no reason, as before")

# ---- read in pieces
check("using (var fs = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite))" in mk and "var d = new Src(fs);" in mk and "var text = Read(d);" in mk
      and mk.count("File.ReadAllBytes") == 1, "the dump is opened and read through Src, not loaded whole")
m = re.search(r"internal sealed class Src\n        \{.*?\n        \}\n", cs, re.S)
src = m.group(0) if m else ""
check("const int Piece = 1 << 16;" in src and "if (order.Count > 64) pieces.Remove(order.Dequeue());" in src, "Src: pieces of 64 KB, 64 kept at most (4 MB)")
check("if (n < 0 || o + (ulong)n > (ulong)Length) throw new InvalidDataException();" in src, "  nothing is read past the file's end")
check("static uint U32(Src d, ulong o) => BitConverter.ToUInt32(d.Bytes(o, 4), 0);" in cs and "static ulong U64(Src d, ulong o) => BitConverter.ToUInt64(d.Bytes(o, 8), 0);" in cs,
      "  the summary's numbers are read through it")
check("public static string Make(byte[] d)" in cs and "return Read(new Src(d));" in cs and "internal static string Read(Src d)" in cs, "one reading for a file and for bytes in memory")
check("(1L << 31)" not in mk.replace("if (!fi.Exists || fi.Length < 64 || fi.Length > (1L << 31)) return null;", ""), "no size limit any more outside the switch's old path")

# ---- the report
i = rep.find("public static string Collect(")
body = rep[i:rep.find("using (var z = ZipFile.Open(zip, ZipArchiveMode.Create))", i)]
check('var text = CrashSummary.Make(dmp, out string why);' in body and 'if (text == null && why != null) text = "No crash summary: " + why + "\\r\\n";' in body
      and body.index("No crash summary: ") < body.index('Add(tmp, "game/crash_summary.txt");'), "Reporter.Collect: no summary, the reason goes in game/crash_summary.txt")

# ---- a game closed because it no longer answered
check("public const int HangExitCode = unchecked((int)0xCFFFFFFF);" in rep and 'public const string HangWords = "the game did not answer and was closed (code 0xCFFFFFFF)";' in rep,
      "0xCFFFFFFF and its words")
m = re.search(r"public static string HangNote\(int\? exitCode, DateTime\? newestDump, DateTime\? gameEnd\)\n        \{.*?\n        \}\n", rep, re.S)
hn = m.group(0) if m else ""
check("if (exitCode != HangExitCode) return null;" in hn and '": no crash file of that moment (the newest one is from "' in hn and "TotalSeconds > 60" in hn
      and '": no crash file"' in hn and '"; a crash file was written at "' in hn, "HangNote: another code nothing; no crash file, an older one (more than a minute), one of that moment")
i = share.index("string ReportSummary(bool crashed, string forWhom = null)")
sbody = share[i:share.index("\n        }\n", i)]
check('if (crashed && Environment.GetEnvironmentVariable("MPFEVER_REPORTHANG") != "0")' in sbody and "Reporter.HangNoteNow(games.Select(x => x.ExitCode).LastOrDefault(x => x != null))" in sbody,
      "ReportSummary asks it for the game's last exit code (MPFEVER_REPORTHANG=0: not)")
check('(hang != null ? " after " + hang : crashed ? " after a crash of the game" : "")' in sbody, "  'after the game did not answer and was closed ...' in place of 'after a crash of the game'; any other case as before")
i = rep.index("public static string IssueBody(")
ib = rep[i:rep.index("\n        }\n", i)]
check('string crashWords = summary != null && summary.Contains(HangWords) ? "The game did not answer and was closed (code 0xCFFFFFFF)." : "The game crashed.";' in ib
      and ib.count("crashWords") == 3, "the issue's first line says the same, 'The game crashed.' otherwise")
check("ok &= RunCrashWhy0914();" in st and "static bool RunCrashWhy0914()" in st and "CrashSummary.Make(P(\"a.dmp\"), out string why)" in st and "Reporter.HangNote(" in st
      and "new CrashSummary.Src(fs)" in st, "the selftest runs the reasons, the pieces, the hang note and the issue's line")
pv = read("docs", "PRIVACY.txt")
check("Since 0.9.14, when no summary can be made" in pv, "PRIVACY.txt says what the file holds then")
chg = read("docs", "CHANGELOG.txt")
head = chg[:chg.index("0.9.13 - ")]
check("MPFEVER_CRASHSUMMARYWHY=0" in head and "MPFEVER_REPORTHANG=0" in head, "the changelog of 0.9.14 names both switches")

print(f"\n{len(fails)} failure(s)" if fails else "\nall passed")
sys.exit(1 if fails else 0)
