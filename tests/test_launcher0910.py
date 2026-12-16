"""Offline test of the launcher fixes of 0.9.10 (#594 the stale lobby, #609 the endless reconnections), launcher/MainForm.cs.

#594 (roman host, ronny, 0.9.9, 2026-12-10 21:39-22:15): roman opened his lobby, went back to the main menu and loaded his
savegame from the game's own page. The session started without the lobby's « Start », the lobby stayed open: ronny joined it six
times over 20 minutes and was told each time that the lobby's savegame would come at the start, which never came.
  - fix: StartSession closes a lobby that was never started (LobbyStaleAtStart: open, not starting) and the players waiting in it
    get the host's game (SetJoinPending, as a player who joins a running game); MPFEVER_LOBBYSTALE=0: as before.
#609 (Pascal, Pierre host, 0.9.9, 2026-12-14 13:20): the host closed each new connection 0.45 s after it was made; each drop
started a new reconnection with a new 5-minute window: 67 drops in 5 minutes, without end.
  - fix: ReconnectWindow keeps the window of the first drop across quick drops (within 10 s of a reconnection), stops after 12 in
    a row and tells the player why; a connection that lived longer starts a new window; MPFEVER_RECONNECTWIN=0: as before.
The ReconnectWindow class is checked by a model of its rules run on its source's constants and branches.
Run: python tests/test_launcher0910.py
"""
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
fails = []


def check(what, cond):
    print(("ok   " if cond else "FAIL ") + what, flush=True)
    if not cond:
        fails.append(what)


mf = (ROOT / "launcher" / "MainForm.cs").read_text(encoding="utf-8-sig").replace("\r\n", "\n")

# ---- #594
check("#594: LobbyStaleAtStart = open, never started, switch not 0",
      'internal static bool LobbyStaleAtStart(bool lobbyOpen, bool lobbyStarting, string sw) => lobbyOpen && !lobbyStarting && sw != "0";' in mf)
ss = mf[mf.index("        void StartSession()\n"):]
ss = ss[:ss.index("\n        }\n")]
blk = ss[ss.index("if (LobbyStaleAtStart("):]
check("  StartSession asks it with MPFEVER_LOBBYSTALE", 'LobbyStaleAtStart(lobbyOpen, lobbyStarting, Environment.GetEnvironmentVariable("MPFEVER_LOBBYSTALE"))' in ss)
check("  the lobby closed, the players waiting in it get the game", "lobbyOpen = false;" in blk and "foreach (var w in waiting) SetJoinPending(w);" in blk)
check("  before the session goes to the players", ss.index("if (LobbyStaleAtStart(") < ss.index("BroadcastSession();"))
check("  the lobby's own start is not touched (lobbyStarting)", "lobbyStarting = true;\n                lobbyOpen = false;" in mf)

# ---- #609: the class
m = re.search(r"internal sealed class ReconnectWindow\n    \{\n(.*?)\n    \}\n", mf, re.S)
check("#609: ReconnectWindow found", m is not None)
cls = m.group(1) if m else ""
quick = re.search(r"Quick = TimeSpan\.FromSeconds\((\d+)\);", cls)
maxq = re.search(r"internal const int MaxQuick = (\d+);", cls)
check("  a quick drop: within 10 s of a reconnection; 12 in a row stop it", quick and quick.group(1) == "10" and maxq and maxq.group(1) == "12")
body = cls[cls.index("internal DateTime? OnDrop("):]
check("  OnDrop: a quick drop counted, a longer-lived connection starts again (count and window)",
      "bool quick = connectedAt != default(DateTime) && now - connectedAt < Quick;" in body
      and "if (quick) QuickDrops++; else { QuickDrops = 0; until = null; }" in body)
check("  stops at MaxQuick, else keeps the window of the first drop",
      body.index("if (QuickDrops >= MaxQuick) return null;") < body.index("if (until == null) until = now + window;"))
check("  switch MPFEVER_RECONNECTWIN", 'internal static bool On => Environment.GetEnvironmentVariable("MPFEVER_RECONNECTWIN") != "0";' in cls)


# a model of those rules (the same branches, in their order), #609's drops replayed
class Model:
    def __init__(self):
        self.until, self.connected, self.quick = None, None, 0

    def drop(self, now, window=300):
        q = self.connected is not None and now - self.connected < int(quick.group(1))
        if q:
            self.quick += 1
        else:
            self.quick, self.until = 0, None
        if self.quick >= int(maxq.group(1)):
            return None
        if self.until is None:
            self.until = now + window
        return self.until


w = Model()
t, ends, stopped = 0.0, set(), None
first = w.drop(t)
for k in range(67):
    t += 3.6
    w.connected = t
    t += 0.45
    e = w.drop(t)
    if e is None:
        stopped = k + 1
        break
    ends.add(e)
check("  #609 replayed: the window of the first drop kept (no new 5 minutes at each drop)", ends == {first})
check("  and the reconnections stopped after 12 quick drops (not 67, not for ever)", stopped == 12)
w2 = Model()
w2.drop(0)
w2.connected = 10
e2 = w2.drop(400)
check("  a connection that lived 6 minutes: a new window", e2 == 700 and w2.quick == 0)

# ---- #609: the wiring
cl = mf[mf.index("client.Closed += () =>"):]
cl = cl[:cl.index('{ IsBackground = true, Name = "Reconnect" }.Start();')]
check("  Closed asks the window once per drop, after the 'already under way' check",
      cl.index("Interlocked.CompareExchange(ref reconnecting, 1, 0)") < cl.index("rwin.OnDrop(DateTime.UtcNow, window)"))
check("  given up: the player told, reconnecting freed, no thread started",
      "if (until == null)" in cl and "Interlocked.Exchange(ref reconnecting, 0);" in cl
      and cl.index("if (until == null)") < cl.index("new Thread(() =>"))
check("  the thread uses that window's end", "var end = until.Value;" in cl and "var end = DateTime.UtcNow.AddMinutes(" not in cl)
check("  a reconnection made is noted (OnConnected)", "rwin.OnConnected(DateTime.UtcNow);" in cl)
check("  MPFEVER_RECONNECTWIN=0: a new window at every drop", "ReconnectWindow.On ? rwin.OnDrop(DateTime.UtcNow, window) : DateTime.UtcNow + window" in cl)

print()
print("FAILED: %d" % len(fails) if fails else "all passed")
sys.exit(1 if fails else 0)
