"""The check right after a reload is never the kept one (0.9.14, D1), without a game.

The host names the check whose drift files every game keeps (0.9.13: the first check asked whole of a run of differing checks,
and the first after a resynchronisation). The check MPFever asks right after a resynchronisation was both: asked whole, because
the last differing check before the reload had asked for it and the reload came first, and "the first after a
resynchronisation". So every game kept, and every player sent, the files of a check taken on the savegame just loaded, where
nothing has parted yet. In #697 the kept checks were 48, 114, 118, 219, 221: 118 and 221 are those; with the budget of 4 kept
checks they pushed out check 114, the first check of a real drift (its files had 0 bytes in the report).
Now that check is told not to keep and is not counted as one of a run: a drift found right after the reload has its own first
check kept. The budget itself stays at 4 (MPFEVER_DRIFTKEEPN): one check's files are 1.7 MB in a report's zip per game, and the
report service takes 31 MB.
Checked here, on the source (MPFever.exe --selftest runs the sequences: "0.9.14 D1"):
  - RequestHash tells DriftKeepField whether this check is the one asked right after a reload (postResyncHashN, set just before
    that check is asked, by a resynchronisation and by a player's join);
  - such a check: dkeep=0 before anything is counted; MPFEVER_DRIFTKEEPRELOAD=1 as before; MPFEVER_DRIFTSAME=0 still says nothing;
  - the mod keeps nothing of a check told dkeep=0.
Run: python tests/test_driftreload0914.py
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


mf, st, bridge = read("launcher", "MainForm.cs"), read("launcher", "SelfTest.cs"), read("mod", "mpfever_1", "content", "mpfever_bridge.script.lua")
rh = mf[mf.index("void RequestHash()"):]
rh = rh[:rh.index("volatile bool worldDumpNext")]
check("RequestHash says whether this check is the one asked right after a reload",
      "DriftKeepField(n, resyncId, ref driftForcedN, ref driftKeptResync, n == postResyncHashN)" in rh)
check("  that number is set just before the check is asked, after a resynchronisation and after a player's join",
      mf.count("postResyncHashN = hashN + 1;\n                RequestHash();") + mf.count("postResyncHashN = hashN + 1;\n            RequestHash();") == mf.count("postResyncHashN = hashN + 1;")
      and mf.count("postResyncHashN = hashN + 1;") >= 2)
kf = mf[mf.index("internal static string DriftKeepField(int n, int resync, ref int forcedN, ref int keptResync, bool afterReload)"):]
kf = kf[:kf.index("internal static bool WantsWorldDump")]
check("such a check is told not to keep, before anything is counted (not one of a run)",
      kf.index('if (afterReload && Environment.GetEnvironmentVariable("MPFEVER_DRIFTKEEPRELOAD") != "1") return ",[\\"dkeep\\"]=0";')
      < kf.index("bool keep = forcedN != n - 1 || keptResync != resync;") < kf.index("forcedN = n;"))
check("  MPFEVER_DRIFTSAME=0 still says nothing at all",
      kf.index('if (Environment.GetEnvironmentVariable("MPFEVER_DRIFTSAME") == "0") return "";') < kf.index("if (afterReload"))
check("  the call without the word is the rule of 0.9.13 (no check is after a reload)",
      "internal static string DriftKeepField(int n, int resync, ref int forcedN, ref int keptResync) => DriftKeepField(n, resync, ref forcedN, ref keptResync, false);" in mf)
check("the mod keeps nothing of a check told dkeep=0", "SDUMP.driftNamed = named and SDUMP.keepAsk == 1" in bridge)
check("the self-test runs the sequences (0.9.14 D1)",
      '"114:1 115:0 116:0 117:0 118:1 119:0 131:1 140:0 150:1"' in st and '"114:1 115:0 117:1 118:0"' in st and "MPFEVER_DRIFTKEEPRELOAD" in st)

print("all ok" if not fails else f"{len(fails)} failed")
sys.exit(1 if fails else 0)
