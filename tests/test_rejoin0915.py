"""A player back with their game still running, a host who loads another savegame by the game's menu, a report in pieces (0.9.15,
#678 #700 #701 #702; launcher/MainForm.cs, launcher/Reporter.cs), offline.

CF's session (2026-12-29): Domenik's place was given up during a resynchronisation, their game kept running, and their MPFever came
back as a new player. It had no page to show (menuMode && !game.InGame), so it never said "joinready", only "resync_have": the host
kept it among those who look at the mods. 63 checks said "identical on 1 game" and the host's own "Resynchronise" was refused.
rober's session (#701): the host loaded another savegame by the game's menu, and the resynchronisation waited 120 s for a time of
the new world in the old one.
The rules themselves run in the selftest (MPFever.exe --selftest, SelfTest.RunRejoin0915); here, that the code calls them.
Run: python tests/test_rejoin0915.py
"""
import os
import sys

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
fails = []


def check(cond, name):
    print(("ok   " if cond else "FAIL ") + name)
    if not cond:
        fails.append(name)


def read(*p):
    return open(os.path.join(ROOT, *p), encoding="utf-8-sig").read().replace("\r\n", "\n")


mf, rep, st = read("launcher", "MainForm.cs"), read("launcher", "Reporter.cs"), read("launcher", "SelfTest.cs")

i = mf.index('case "resync_have":')
b = mf[i:i + 6000]
check("stillReviewing = RejoinOn && reviewing.Remove(from.Name);" in b, "resync_have: a player still among those who look at the mods is taken out of them")
check(b.index("if (!resyncing) { SetJoinPending(from.Name); break; }") < b.index("if (!resyncing) break;"), "  outside a resynchronisation, one is asked for them, before the usual way out")
check("if (hid == 0 && !resyncSending) { if (stillReviewing) SetJoinPending(from.Name); break; }" in b, "  during one, they get their own")
check("bool review" in mf and "menuMode && !game.InGame" in mf, "  (the reason: a player whose game runs shows no page)")

i = mf.index('case "act":')
b = mf[i:i + 6000]
check("if (from != null) NoticeUncompared(from.Name);" in b, "a remote player's action: is that player compared?")
check("if (InOtherWorld(m.From))" in b and b.index("if (InOtherWorld(m.From))") < b.index("lock (sendGate)"), "  an action of the world the host left does not go on")
i = mf.index('case "clock":')
check("if (InOtherWorld(m.From)) break;" in mf[i:i + 400], "  nor does its clock count")
check("if (RejoinOn && others == 0) others = relay?.PeerNames()?.Length ?? 0;" in mf, "the host's button counts every player connected")

# (#686) parts lost with a Steam bulk connection; (#666) the resynchronisation's copy before
check('relay.TrySend(p, Msg.Make("parts_sent"' in mf and 'if (m.Kind == "parts_sent") { OnPartsSent(client, name, m); return; }' in mf, "lost parts: the host says all is sent, the player looks")
check('case "parts_miss":' in mf and '"delta_bin", "parts_sent",' in mf, "  the player names what is missing; only the host may say all is sent")
i = mf.index("void OnPartsSent(")
b = mf[i:i + 2600]
check("asked < 5" in b and "lastWholeId == id" in b, "  nothing asked for once the game is whole, five requests at most")
check('Environment.GetEnvironmentVariable("MPFEVER_SENDCHECK") != "0"' in mf, "  MPFEVER_SENDCHECK=0: as before")
i = mf.index('Msg.Make("resync_save", hostName')
check("KeepPreviousResync();" in mf[i - 120:i] and '"MPFEVER_RESYNCPREV") == "0"' in mf, "the copy of the resynchronisation before is kept (MPFEVER_RESYNCPREV=0: overwritten)")

i = mf.index('case "hello":\n')
b = mf[i:i + 3000]
check("if (from == null) OnHostReady(m.Payload);" in b, "the host's game ready: OnHostReady")
check(b.index("if (from != null && otherWorldSent) lock (otherWorld) otherWorld.Remove(m.From);") < b.index("HelloClock(m.From, m.Payload);"),
      "  a player's game ready again after the send counts again, its clock too")
check(mf.count("hostLoadExpected = true;") == 2 and mf.count("hostLoadExpected = false;") == 2, "expected loads: the lobby's start and a resynchronisation; forgotten once ready and at the session's end")
i = mf.index('hostGame.ToGame(Msg.Make("resync_load"')
check("hostLoadExpected = true;\n                otherWorldSent = true;" in mf[i - 400:i], "  told before the host's game gets its order")
i = mf.index("lock (uncomparedTold) uncomparedTold.Clear();")
check("lock (otherWorld) otherWorld.Clear();" in mf[i:i + 200], "both lists emptied with the session")
check('"MPFEVER_REJOINREVIEW") != "0"' in mf and '"MPFEVER_HOSTRELOAD"' in mf and '"MPFEVER_REPORTPIECES") != "0"' in rep, "the three switches")
check("foreach (var pc in Pieces(data.Length, pieces ? 65536 : data.Length)) s.Write(data, pc.Key, pc.Value);" in rep
      and "if (pieces) req.AllowWriteStreamBuffering = false;" in rep and "req.ContentLength = data.Length;" in rep, "the report goes piece by piece, its length said first")
# (MPFEVER_TESTREJOIN: an autotest on two PCs goes through the same code as a session of the main menu; never set for a player)
check('bool LikeMenu => menuMode || Environment.GetEnvironmentVariable("MPFEVER_TESTREJOIN") == "1";' in mf
      and "if (LikeMenu && !menuMode)" in mf and "bool likeMenu = menuMode || (started && LikeMenu);" in mf, "without MPFEVER_TESTREJOIN=1, LikeMenu is menuMode and nothing else")
check(mf.count("ServeJoinPending();") == 2 and "if (!(joinPending && started && !resyncing)) return;" in mf, "one way to send the game to an arrival: the menu's loop, and the test's")

check("ok &= RunRejoin0915();" in st and st.count("MainForm.HostLoadedAnother(") >= 6, "the selftest runs the rules")

print("\n" + ("FAILED: " + ", ".join(fails) if fails else "all good"))
sys.exit(1 if fails else 0)
