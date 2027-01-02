"""A report with no game of this MPFever still holds the session (0.9.14, D9: #696 #697), without a game.

#696 is a dedicated server's report: "role: dedicated server", "game running: no", no session folder and none of the players'
drift files. Found from its launcher logs: the server was stopped ("> stop" at 23:06:26); a stop starts MPFever again as a new
process, which has no game; the report was made from it 5 s later. Reporter.Collect got no session folder, and the earlier
sessions were only looked for next to a current one. The server's session folder (MPFeverServer-221710-...), where the files
patri's and Julian's games had sent at four kept drifts were stored, was in no report. #697 (Julian's report, same PC) took that
folder as an earlier session, but an earlier session gave its top folder's files only: no players_drift.
Checked here, on the source (MPFever.exe --selftest runs the functions: "0.9.14 D9"):
  - with no current session, EarlierSessions looks in the sessions folder itself, for the sessions that ran (a mod.log);
  - an earlier session gives the players' drift files it received, the kinds a drift share stores only;
  - Collect puts them under session-earlier/<folder>/players_drift/..., and report.txt says where the session is;
  - the switches MPFEVER_REPORTNOCURRENT=0 and MPFEVER_REPORTEARLIERDRIFT=0.
Run: python tests/test_reportnocurrent0914.py
"""
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
fails = []


def check(name, cond):
    print(f"{'ok  ' if cond else 'FAIL'} {name}")
    if not cond:
        fails.append(name)


def read(name):
    return open(os.path.join(HERE, "..", "launcher", name), encoding="utf-8-sig").read().replace("\r\n", "\n")


rp, st, ds = read("Reporter.cs"), read("SelfTest.cs"), read("DriftShare.cs")
e = rp[rp.index("public static List<string> EarlierSessions(IEnumerable<string> current)"):]
e = e[:e.index("static DateTime LastActivity(string dir)")]
check("the reports' call looks in MPFever's sessions folder", "try { root = GameLink.SessionRoot(); } catch { }\n            return EarlierSessions(current, root);" in e)
check("no current session: the sessions folder itself is searched",
      'bool none = cur.Count == 0 && root != null && Directory.Exists(root) && Environment.GetEnvironmentVariable("MPFEVER_REPORTNOCURRENT") != "0";' in e
      and "if (none) parents.Add(root);" in e)
check("  for the sessions that ran only (a mod.log, or since 0.9.20 a native.log), never when there is a current session",
      '.Where(d => !none || File.Exists(Path.Combine(d, "mod.log")) || NativeOnly(d))' in e)
check("  still within the hours, newest first, two at most", ".Where(x => x.t >= since)" in e and ".OrderByDescending(x => x.t)" in e and "return res.Take(2).ToList();" in e)
p = rp[rp.index("internal static List<KeyValuePair<string, string>> EarlierPlayersDrift(string dir)"):]
p = p[:p.index("static DateTime LastActivity(string dir)")]
check("an earlier session's players_drift: the kinds a drift share stores only (text files of a drift, never a savegame)",
      'Path.Combine(dir, "players_drift")' in p and "if (!MainForm.DriftShareName(Path.GetFileName(f))) continue;" in p
      and 'n.EndsWith(".txt") || n.EndsWith(".log")' in ds)
check("  MPFEVER_REPORTEARLIERDRIFT=0: not taken", 'if (Environment.GetEnvironmentVariable("MPFEVER_REPORTEARLIERDRIFT") == "0") return res;' in p)
c = rp[rp.index("public static string Collect(IEnumerable<string> sessionDirs"):]
c = c[:c.index("public static string FreeName(string path)")]
check("Collect puts them under the earlier session's folder", 'foreach (var pd in EarlierPlayersDrift(dir))\n                    Add(pd.Key, "session-earlier/" + Path.GetFileName(dir) + "/" + pd.Value);' in c)
check("  every text of the zip is still cleaned of personal data", "if (Redact.IsText(e.Name)) Redact.Copy(src, dst);" in c)
check("  report.txt says where the session is when this MPFever had no game",
      'if (current.Count == 0 && earlierTaken > 0)' in c and "No session folder of this MPFever (no game running" in c)
check("the self-test runs both functions (0.9.14 D9)", "ok &= RunReportNoCurrent0914();" in st and "Reporter.EarlierSessions(new string[0], root)" in st
      and "Reporter.EarlierPlayersDrift(server)" in st)

print("all ok" if not fails else f"{len(fails)} failed")
sys.exit(1 if fails else 0)
