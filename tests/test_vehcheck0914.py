"""Which vehicle and which value differ when "vehicles" alone differs (0.9.14, V1: #693 #696 #697), without a game.

Three reports of 0.9.13 were resynchronisations for the part "vehicles" alone. The host's log gave the part's values
("Julian#1=204/4125439077 | MPFeverServer=204/4125439077 | patri#2=204/1851755643") and nothing else; which of the 204 vehicles
and which value was only in the games' vdump_drift_c<check>.txt, and the file of the one game that differed was in no report.
The games already write one line per vehicle with the hash of its place on its path, and the drift files travel to every PC at
a kept drift: MPFever now compares its own game's lines with each player's when they arrive and says the vehicles and values in
its log (launcher/VehicleCheck.cs). The second half, waiting one more check before a resynchronisation when every game's lines
were identical, is OFF unless MPFEVER_VEHCHECK=wait.
Checked here, on the source (MPFever.exe --selftest runs the comparison and the decision on lines of #697: "0.9.14 V1"):
  - the mod's line ends with the hash of the very text the part "vehicles" hashes (so identical lines = an identical part);
  - the comparison runs when a player's drift files of a kept check are stored, in a try, behind MPFEVER_VEHCHECK=0;
  - the wait is asked only where a drift's resynchronisation has come due, after the delays, and only with MPFEVER_VEHCHECK=wait;
    its conditions: "vehicles" alone, every other player identical, compared within a minute, once per kept check;
  - nothing is sent or asked of the games; the self-test holds the cases.
Run: python tests/test_vehcheck0914.py
"""
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(HERE, "..")
fails = []


def check(name, cond):
    print(f"{'ok  ' if cond else 'FAIL'} {name}")
    if not cond:
        fails.append(name)


def read(*parts):
    return open(os.path.join(ROOT, *parts), encoding="utf-8-sig").read().replace("\r\n", "\n")


vc, ds, mf, st = read("launcher", "VehicleCheck.cs"), read("launcher", "DriftShare.cs"), read("launcher", "MainForm.cs"), read("launcher", "SelfTest.cs")
bridge, refs = read("mod", "mpfever_1", "content", "mpfever_bridge.script.lua"), read("mod", "mpfever_1", "content", "mpfever_refs.lua")

# --- what is compared is what the check's part hashes
check("the part \"vehicles\" hashes each vehicle's MOVE_PATH.dyn text (or \"depot\")",
      'part("vehicles", function() return count("TRANSPORT_VEHICLE", function(e)\n\t\tlocal c = comp(e, "MOVE_PATH")\n\t\treturn c and dumpFn(c.dyn) or "depot"' in refs)
check("  the vehicles' file writes that text and its hash at the end of each line, every vehicle sorted by its entity",
      'pcall(function() whole = mp and C.dump(mp.dyn) or nil end)' in bridge
      and 'local path = whole and (tostring(whole):gsub("%s+", " ") .. " #" .. tostring(C.hashStr(0, whole))) or "depot"' in bridge
      and "table.sort(list)" in bridge[bridge.index("function SDUMP.vehicles(n)"):][:1200])

# --- the comparison: when a player's files of a kept check are stored
od = ds[ds.index("void OnDriftPart(Msg m, string who, bool asHost)"):]
od = od[:od.index("internal static string DriftShareNote")]
check("compared when a player's drift files of a kept check are stored, in a try (a failure is a log line)",
      od.index("int k = DriftShareStore(dir, who, check, all);") < od.index("if (VehCheckOn()) try { VehicleCheckLog(dir, who, check, asHost); } catch (Exception e)"))
check("MPFEVER_VEHCHECK=0: nothing compared; the wait only with MPFEVER_VEHCHECK=wait",
      'internal static bool VehCheckOn() => Environment.GetEnvironmentVariable("MPFEVER_VEHCHECK") != "0";' in vc
      and 'internal static bool VehCheckWait() => Environment.GetEnvironmentVariable("MPFEVER_VEHCHECK") == "wait";' in vc)
lg = vc[vc.index("void VehicleCheckLog(string dir, string who, int check, bool asHost)"):]
lg = lg[:lg.index("internal static bool VehWaitDecision")]
check("  this game's file against the stored one of that player, both already on this PC (nothing sent, nothing asked)",
      'string mine = Path.Combine(dir, name);' in lg and 'Path.Combine(dir, "players_drift", Reporter.SafeName(who), "c" + check' in lg
      and "relay" not in lg and "ToGame" not in lg and "Broadcast" not in lg and "HostSend" not in lg)
check("  a missing file is said, not guessed", "no vehicles file of that check" in lg)
check("  identical means every line the same and both files whole",
      "same = differ.Count == 0 && onlyA.Count == 0 && onlyB.Count == 0 && notesA == 0 && notesB == 0 && a.Count > 0;" in vc)
check("  files of two different game times are not compared (the first line's t)",
      'if (ta != null && tb != null && ta != tb)' in vc and "not written at the same game time" in vc and "not written at the same game time (19830800 | 19831000)" in st)
check("  only the host remembers who was identical, per kept check", "if (!asHost) return;" in lg and "if (check != vehCheckN) { vehCheckN = check; vehAlike.Clear(); }" in lg)

# --- the wait: off by default, asked only where a drift's resynchronisation has come due
cr = mf[mf.index("void CheckResync(List<string> keys, int n)"):]
cr = cr[:cr.index("void Resync(string reason)")]
check("the wait is asked after the delays and before the resynchronisation starts, in the drift branch only",
      cr.index("if (Now - driftSince < wait || Now - lastResync < ResyncCooldownSeconds) return;") < cr.index("if (VehWaitOnce(keys)) return;")
      < cr.index("driftSince = -1;\n                int others;") and cr.count("VehWaitOnce") == 1)
wo = vc[vc.index("bool VehWaitOnce(List<string> keys)"):]
check("  never without MPFEVER_VEHCHECK=wait (OFF by default)", wo.index("if (!VehCheckWait()) return false;") < wo.index("VehWaitDecision("))
wd = vc[vc.index("internal static bool VehWaitDecision("):]
wd = wd[:wd.index("bool VehWaitOnce")]
check("  its conditions: \"vehicles\" alone; a comparison of the last minute; not waited for yet; every other player identical",
      'if (!waitOn || keys == null || keys.Count != 1 || keys[0] != "vehicles") return false;' in wd
      and "if (checkN < 0 || checkN == waitedFor || age < 0 || age > 60) return false;" in wd and "return o.Count > 0 && o.All(alike.Contains);" in wd)
check("  the other players under the name their drift files come with (BaseName)", "others = players.Where(p => p != hostName).Select(BaseName).ToArray();" in wo)
check("  once per kept check, and said in the log", "vehWaitedFor = n = vehCheckN;" in wo and "one more check before resynchronising (MPFEVER_VEHCHECK=wait)" in wo)

# --- the self-test holds the cases
check("the self-test runs the comparison and the decision (0.9.14 V1)", "ok &= RunVehCheck0914();" in st
      and st.count("MainForm.VehCompare(") >= 7 and st.count("MainForm.VehWaitDecision(") >= 8
      and "pathPos.pos: 0.026252746582031 | 0.5; speed: 0 | 1.25" in st and '"the wait: never by default"' in st)

print("all ok" if not fails else f"{len(fails)} failed")
sys.exit(1 if fails else 0)
