"""Offline test of #566 (0.9.9, launcher/MainForm.cs HelloClock, called from the "hello" message; switch MPFEVER_HELLOCLOCK).

#566 (2026-12-04 16:51, Derrick host, Ed, 0.9.7): back to the main menu, the same savegame started again from it. Ed's game still
ran the world of the session before (t=31838400) when it reconnected: its bridge joined the new session as Ed#1 from that world
and said its time in its clocks. Its new world was ready at 16:52:33.949 (hello, "time"=31739200); its bridge connected to the
session a second later (16:52:36) and only then sent clocks of the new world. AutoStart started the session at 16:52:35.008 from
the clocks it had: "The games are not at the same time (31838400, 31739200)", and the session never started (every speed asked:
"the game is not started"). A game's hello now sets that player's clock to the time it says.

The host's clocks and StartSession's check are modelled as MainForm.cs has them, with #566's messages; then the source checks.
Run: python tests/test_helloclock099.py
"""
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
SRC = open(os.path.join(HERE, "..", "launcher", "MainForm.cs"), encoding="utf-8-sig").read().replace("\r\n", "\n")
fails = []
STEP = 200


def check(cond, name, got=""):
    print(("ok   " if cond else "FAIL ") + name + (f" ({got})" if got != "" and not cond else ""))
    if not cond:
        fails.append(name)


def start_ok(clocks):
    # StartSession: the games are within 10 steps of each other
    times = sorted(set(clocks.values()))
    return not (len(times) > 1 and max(times) - min(times) > 10 * STEP), times


def run(fix):
    clocks = {}
    # the session before ends (clocks cleared); the new session: Ed's old world joins as Ed#1 and says its time
    clocks["Ed#1"] = 31838400
    # Derrick's own game loads the savegame, connects, its clocks come (AutoStart waits for the host's clock)
    clocks["Derrick"] = 31739200
    # Ed's new world is ready: hello with its time (its clocks come a second later, after the start)
    if fix:
        clocks["Ed#1"] = 31739200
    return start_ok(clocks)


ok, times = run(False)
check(not ok and times == [31739200, 31838400], "repro (MPFEVER_HELLOCLOCK=0): Ed's old world's clock, the start refused", times)
ok, times = run(True)
check(ok, "fix: the hello's time is Ed's clock, the session starts", times)

# the source: the hello sets the clock (time of the payload), or forgets it without a time; the switch
m = re.search(r'case "hello":\n(.*?)break;', SRC, re.S)
check(m is not None and 'Environment.GetEnvironmentVariable("MPFEVER_HELLOCLOCK") != "0" && !InOtherWorld(m.From)) HelloClock(m.From, m.Payload);' in m.group(1),
      "the hello calls HelloClock unless MPFEVER_HELLOCLOCK=0 (0.9.15: nor for a game still in the world the host left)")
h = re.search(r"void HelloClock\(string from, string payload\)\n\s*\{(.*?)\n        \}\n", SRC, re.S)
check(h is not None, "HelloClock is there")
body = h.group(1) if h else ""
check('TryGetValue("time", out var tv) && tv is double td && td >= 0' in body and "clocks[from] = new PlayerClock { T = (long)td, Sp = 0, At = Now };" in body,
      "the hello's time becomes the player's clock")
check("else clocks.Remove(from);" in body, "a hello without a time forgets the player's old clock")
check("lock (clocks)" in body, "under the clocks' lock")
# the start still reads the clocks as before
check("lock (clocks) times = clocks.Values.Select(c => c.T).Distinct().ToList();" in SRC, "StartSession reads the clocks as before")

print("\n" + ("ALL PASSED" if not fails else f"{len(fails)} FAILED: {fails}"))
sys.exit(1 if fails else 0)
