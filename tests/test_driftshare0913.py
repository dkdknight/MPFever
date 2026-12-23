"""The drift files of every game kept on every PC when a drift is kept (0.9.13, launcher/DriftShare.cs), without a game.

5 of the 38 resynchronisations of the 0.9.11 reports could not be read: the report held the host's logs only (#637 resyncs 1, 2
and 4; #641 resyncs 3 and 4). Both reports were made "after a crash of the game" of the host: MPFever leaves the session when
the game closes (LeaveOnGameExit closes the relay and every connection), THEN asks whether to make a report; GatherOthers found
no session, asked nobody and said nothing. Now the files of a kept check travel when the drift is kept: "drift_req" {check}
from the host with the "hash" message that names the check, "drift_bin" parts back (and the host's own to every player), stored
in the session folder (players_drift/<name>/c<check>/) which a report takes whole. Checked here (the packing, the storing, the
budget and the names refused are run by MPFever.exe --selftest, "drift share"):
  - the host asks when it names a check to keep, and only then; "drift_req" is the host's alone (a player's is not passed on);
  - a player's parts are stored by the host under the connection's name, never passed on to the games; the host's are stored
    by the players;
  - the switches: MPFEVER_DRIFTSHARE=0, and the reports' sharing off (reportshare=0) sends and stores nothing;
  - a report made with the session left says so in players.txt and names the drift files it holds;
  - a report takes the session folder with its sub-folders; the texts are cleaned before they leave the PC;
  - no new text to translate.
Run: python tests/test_driftshare0913.py
"""
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(HERE, "..")
failures = []


def read(*parts):
    with open(os.path.join(ROOT, *parts), encoding="utf-8-sig") as f:
        return f.read().replace("\r\n", "\n")


def check(what, cond):
    print(("  ok    " if cond else "  FAIL  ") + what)
    if not cond:
        failures.append(what)


main = read("launcher", "MainForm.cs")
share = read("launcher", "ReportShare.cs")
ds = read("launcher", "DriftShare.cs")
reporter = read("launcher", "Reporter.cs")
selftest = read("launcher", "SelfTest.cs")

rh = main[main.index("void RequestHash()"):]
rh = rh[:rh.index("volatile bool worldDumpNext")]
check("the host asks for the files of the check it names to keep, and of no other",
      'driftKeep = dkf.EndsWith("=1", StringComparison.Ordinal);' in rh and "if (driftKeep) DriftShareAsk(n);" in rh and rh.count("DriftShareAsk(") == 1)
ask = ds[ds.index("void DriftShareAsk(int check)"):]
ask = ask[:ask.index("/// <summary>")]
check("  to every player, and its own files go to every player",
      'r.Broadcast(Msg.Make("drift_req", hostName, "{[\\"check\\"]=" + check + "}"));' in ask and "SendDriftFiles(check, hostName, x => relay?.Broadcast(x), true);" in ask
      and "if (r == null || !DriftShareOn()) return;" in ask)
hk = main[main.index("static readonly HashSet<string> HostOnlyKinds"):]
hk = hk[:hk.index("};")]
check('"drift_req" is the host\'s alone: a player\'s is never passed on', '"drift_req"' in hk)

host = share[share.index("bool OnHostReportMessage(Msg m, Peer from)"):]
check("the host stores a player's parts under the connection's name and never passes them on to the games",
      'if (m.Kind == "drift_bin") { if (from != null) OnDriftPart(m, BaseName(from.Name), true); return true; }' in host
      and 'if (m.Kind == "drift_req") return true;' in host)
cl = share[share.index("bool OnReportMessage(Msg m, Client client)"):share.index("bool OnHostReportMessage(Msg m, Peer from)")]
check("a player answers the host's request with its own game's files, and stores the host's",
      'case "drift_req":' in cl and "SendDriftFiles(check, me, x => client.Send(x), false);" in cl
      and 'case "drift_bin":\n                    OnDriftPart(m, BaseName(m.From ?? ""), false);\n                    return true;' in cl)
check("  (reached before a host's message goes to the game)", "if (OnReportMessage(m, client)) return;" in main and "if (OnHostReportMessage(m, from)) return;" in main)

check("switches: MPFEVER_DRIFTSHARE=0, and off with the reports' sharing (reportshare=0 / MPFEVER_REPORTSHARE=0)",
      'internal static bool DriftShareOn() => Environment.GetEnvironmentVariable("MPFEVER_DRIFTSHARE") != "0" && ReportShareOn();' in ds
      and "if (!DriftShareOn() || m.Data == null" in ds and "&& DriftShareOn() &&" in cl)
check("the host's and a player's folders told apart (the autotest runs both games in one MPFever)",
      "return games.Select(g => g.Dir).FirstOrDefault(d => d != null && Directory.Exists(d) && (asHost || d != host));" in ds)
check("the files sent are those of the check's number: the mod's dump first, the vehicles too",
      '"sdump_drift_c" + check + ".txt", "drift_" + check + "_steps.txt"' in ds and '"vdump_drift_c" + check + ".txt"' in ds and "check % 8" not in ds)
check("the texts cleaned before they leave the PC, as in a report", "Redact.Copy(src, dst);" in ds)
check("the parts' count bounded by the budget (8 MB a check)", "n > DriftShareMax / ReportPart + 1" in ds and "DriftShareMax = 8L * 1024 * 1024" in ds)
check("a stopped session sends nothing more", "if (bytes == null || gen != sessionGen) return;" in ds)

ro = share[share.index("void ReportOnce(bool crashed)"):]
check("a report with the session left says the players could not be asked, and names the drift files it holds",
      "DriftShareNote(leftSession != null && relay == null && clients.Count == 0, dirs);" in ro
      and ro.index("var others = GatherOthers(notes);") < ro.index("DriftShareNote(") < ro.index("Reporter.AddPlayers(zip, others, notes);")
      and "could not be asked for" in ds)
check("a report takes the session folder with its sub-folders (players_drift/<name>/c<check>/)",
      'foreach (var f in Directory.GetFiles(dir, "*", SearchOption.AllDirectories))' in reporter)
check("the selftest runs it: packing, storing, names refused, budget, the note",
      "MainForm.DriftSharePack(cdir, 23, MainForm.DriftShareMax)" in selftest and 'MainForm.DriftShareStore(hdir, "Eve", 1, evil.ToArray()) == 0' in selftest
      and '"c30,c52,c63,c74"' in selftest and "MainForm.DriftShareNote(true" in selftest)
check("no new text to translate (the launcher's log lines in English, like the other diagnostic lines)",
      not re.search(r"\b[TF]\(\"", ds))

print()
if failures:
    print("%d FAILED" % len(failures))
    sys.exit(1)
print("drift share: all passed")
