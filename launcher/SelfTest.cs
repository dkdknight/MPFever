using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Net;
using System.Net.Sockets;
using System.Text;
using System.Threading;

namespace MPFever
{
    /// <summary>Headless check of relay + client + file links, simulating two games (MPFever.exe --selftest).</summary>
    static class SelfTest
    {
        // (a stream that gives at most n bytes per read, as a network stream may)
        sealed class ChunkStream : Stream
        {
            readonly byte[] data; readonly int n; int at;
            public ChunkStream(byte[] data, int n) { this.data = data; this.n = n; }
            public override int Read(byte[] buffer, int offset, int count)
            {
                int k = Math.Min(Math.Min(count, n), data.Length - at);
                Buffer.BlockCopy(data, at, buffer, offset, k);
                at += k;
                return k;
            }
            public override bool CanRead => true;
            public override bool CanSeek => false;
            public override bool CanWrite => false;
            public override long Length => data.Length;
            public override long Position { get => at; set => throw new NotSupportedException(); }
            public override void Flush() { }
            public override long Seek(long offset, SeekOrigin origin) => throw new NotSupportedException();
            public override void SetLength(long value) => throw new NotSupportedException();
            public override void Write(byte[] buffer, int offset, int count) => throw new NotSupportedException();
        }

        static void GameWrites(GameLink g, string line)
        {
            File.AppendAllText(Path.Combine(g.Dir, "out.log"), line + "\n", new UTF8Encoding(false));
        }

        public static int Run()
        {
            int port = 28191;
            var relay = new Relay();
            var hostGame = new GameLink("Host", "host");
            var clientGame = new GameLink("Client", "client");
            relay.Received += (p, m) => hostGame.ToGame(m);
            relay.Joined += p => relay.Send(p, Msg.Make("welcome", "Host", "{[\"you\"]=\"" + p.Name + "\"}"));
            hostGame.FromGame += (g, m) => { m.From = "Host"; relay.Broadcast(m); };
            relay.Start(port);

            var client = new Client();
            client.Received += m => clientGame.ToGame(m);
            clientGame.FromGame += (g, m) => client.Send(m);
            client.Connect("127.0.0.1", port, "Client");

            GameWrites(hostGame, "hello\tHost\t{[\"name\"]=\"Host\"}");
            GameWrites(clientGame, "det_hash\tClient\t{[\"round\"]=0,[\"parts\"]={[\"time\"]=123,[\"txt\"]=\"a\\\"b\"}}");
            File.AppendAllText(Path.Combine(clientGame.Dir, "out.log"), "act_req" + (char)9 + "Client" + (char)9 + "{}" + (char)10, new UTF8Encoding(false));
            Thread.Sleep(800);

            var hostIn = File.ReadAllText(Path.Combine(hostGame.Dir, "in.log"));
            var clientIn = File.ReadAllText(Path.Combine(clientGame.Dir, "in.log"));
            Log.W("host in.log  : " + hostIn.Replace("\n", " | "));
            Log.W("client in.log: " + clientIn.Replace("\n", " | "));
            var parsed = LuaLit.Show(LuaLit.Parse("{[\"round\"]=0,[\"parts\"]={[\"time\"]=123,[\"txt\"]=\"a\\\"b\"}}"));
            Log.W("parse: " + parsed);
            bool ok = hostIn.Contains("act_req" + (char)9 + "Client#1") && hostIn.Contains("det_hash\tClient#1\t") && clientIn.Contains("welcome\tHost") && clientIn.Contains("hello\tHost") && parsed == "{parts={time=123,txt=a\"b},round=0}";
            client.Dispose(); relay.Dispose();
            Log.W("transport: " + (ok ? "ok" : "FAILED"));
            ok &= RunResume();
            ok &= RunServer();
            ok &= RunGameOpts();
            ok &= RunOptsKept();
            ok &= RunPublic();
            ok &= RunUpdater();
            ok &= RunPortMap();
            ok &= RunRedact();
            ok &= RunRelaySecrets();
            ok &= RunHostRules();
            ok &= RunGameDir();
            ok &= RunSmartAppControl();
            ok &= RunDiag();
            ok &= RunIssue111();
            ok &= RunSession067();
            ok &= RunModStore();
            ok &= RunSpeedVote();
            ok &= RunDlcs();
            ok &= RunSaveMods();
            ok &= RunServerConfig();
            ok &= RunReportMode();
            ok &= RunFineTimer();
            ok &= RunServerJoin074();
            ok &= RunSharedLog075();
            ok &= RunModRoot086();
            ok &= RunNativeFx0816();
            ok &= RunServer076();
            ok &= RunReport077();
            ok &= RunReportNoCurrent0914();
            ok &= RunReportGog0920();
            ok &= RunVehCheck0914();
            ok &= RunReport079();
            ok &= RunModIdTop0712();
            ok &= RunDeadDirect0713();
            ok &= RunLinks0713();
            ok &= RunExpOpts0713();
            ok &= RunResyncSpeed0713();
            ok &= RunPersonDigest0713();
            ok &= RunReportPrivate0713();
            ok &= RunVersionInfo0714();
            ok &= RunCrashSummary0715();
            ok &= RunSync0717();
            ok &= RunInstall0717();
            ok &= RunTrim0717();
            ok &= RunReportFit0919();
            ok &= RunPlatforms0718();
            ok &= RunOldCopy081();
            ok &= RunKnownMods0916();
            ok &= RunOldCopiesOut091();
            ok &= RunLuaGate081();
            ok &= RunModStop088();
            ok &= RunPersonalWorld0817();
            ok &= RunPersonalModels096();
            ok &= RunLaunchGuard0918();
            ok &= RunNewModRestart098();
            ok &= RunFailClock0817();
            ok &= RunSafeInstall0817();
            ok &= RunBuildStamp0817();
            ok &= RunPauseStanding0817();
            ok &= RunSpeedAt090();
            ok &= RunHashAdapt0817();
            ok &= RunSessionDisk094();
            ok &= RunLoadSplit098();
            ok &= RunLoadChk0912();
            ok &= RunPersonalOff0912();
            ok &= RunLoadUnsafe0913();
            ok &= RunModFlood0913();
            ok &= RunLoadFail0914();
            ok &= RunCrashWhy0914();
            ok &= RunResyncFail0914();
            ok &= RunBuiltInCheck0914();
            ok &= RunTodCheck0914();
            ok &= RunLoadCmp0914();
            ok &= RunSteamManifest0914();
            ok &= RunModWarn0914();
            ok &= RunRejoin0915();
            Log.W(ok ? "SELFTEST OK" : "SELFTEST FAILED");
            return ok ? 0 : 1;
        }

        /// <summary>(0.9.14, the plan's S1; #666 #667) A resynchronisation's load that closed the game (ResyncFail): recognised in the
        /// game's log, the copy taken out of the savegame folders, the session's newest automatic savegame found.</summary>
        static bool RunResyncFail0914()
        {
            bool ok = true;
            void C(bool c, string what) { Log.W((c ? "ok    " : "FAIL  ") + "0.9.14 failed resynchronisation load: " + what); ok &= c; }
            const string LOAD = "[2026-12-24 16:03:07Z - MESSAGE  - Load Game Pool 2 - Main           ]  Loading game from file MPFever resync\n";
            const string PRE = "[2026-12-24 16:03:07Z - VERBOSE  - Main Thread      - Main           ]  Preloading savegame successful\n";
            const string BAD = "[2026-12-24 16:03:10Z - WARNING  - Main Thread      - Main           ]  While getting JoiningFuture: type = class std::length_error, what = vector too long\n";
            const string DUMP = "[2026-12-24 16:03:10Z - WARNING  -                  - Main           ]  Minidump callback called\n";
            string other = LOAD.Replace("MPFever resync", "My game");
            C(ResyncFail.FailedSave(LOAD + PRE + BAD + DUMP) == "MPFever resync", "the host's log of #666: the resynchronisation's copy");
            C(ResyncFail.FailedSave(LOAD.Replace("MPFever resync", "MPFever resync rafael") + PRE + BAD + DUMP) == "MPFever resync rafael", "a player's log of #667: the copy it received");
            C(ResyncFail.FailedSave(LOAD + PRE + DUMP) == null, "a load without that error: nothing");
            C(ResyncFail.FailedSave(other + PRE + BAD + DUMP) == null, "another savegame's failed load: nothing (a player's own savegame is never moved)");
            C(ResyncFail.FailedSave(LOAD + BAD + LOAD + PRE) == null && ResyncFail.FailedSave(LOAD + BAD + other + PRE + DUMP) == null, "a failed load followed by another load: nothing");
            C(ResyncFail.FailedSave(LOAD + PRE + BAD.Replace("16:03:10Z", "18:40:10Z") + DUMP) == null && ResyncFail.FailedSave(LOAD + PRE + BAD.Replace("16:03:10Z", "16:12:07Z") + DUMP) == "MPFever resync"
                && ResyncFail.FailedSave(LOAD + PRE + BAD.Replace("16:03:10Z", "16:13:08Z") + DUMP) == null, "that error hours after the load's first line (a game that had loaded): nothing; up to 10 minutes after: the load's");
            C(ResyncFail.FailedSave(LOAD.Substring(LOAD.IndexOf("Loading")) + PRE + BAD) == null && ResyncFail.FailedSave(LOAD + PRE + BAD.Substring(BAD.IndexOf("While"))) == null, "lines without their time: nothing");
            C(ResyncFail.FailedSave(null) == null && ResyncFail.FailedSave("") == null && ResyncFail.FailedSave("Loading game from file MPFever resync") == null
                && ResyncFail.FailedSave(LOAD.Replace("MPFever resync", "MPFever resync ..\\x") + BAD) == null, "no log, an empty one, a cut line, a name that is no file name: nothing");
            var root = Path.Combine(Path.GetTempPath(), "mpfever-resyncfail-" + Guid.NewGuid().ToString("N"));
            string a = Path.Combine(root, "A", "save"), b = Path.Combine(root, "B", "save"), keep = Path.Combine(root, "reports");
            var prev = Environment.GetEnvironmentVariable("MPFEVER_RESYNCFAIL");
            try
            {
                Directory.CreateDirectory(a); Directory.CreateDirectory(b);
                var t0 = new DateTime(2026, 12, 24, 17, 0, 0);
                void W(string dir, string name, int size, DateTime t) { var f = Path.Combine(dir, name + ".sav"); File.WriteAllBytes(f, new byte[size]); File.SetLastWriteTime(f, t); }
                bool Has(string dir, string name) => File.Exists(Path.Combine(dir, name + ".sav"));
                var dirs = new[] { a, b };
                // a player: the received copy is in each savegame folder
                W(a, "MPFever resync rafael", 100, t0); W(b, "MPFever resync rafael", 100, t0.AddSeconds(1)); W(b, "My game", 100, t0); W(a, "MPFever resync", 70, t0.AddHours(-30));
                var kept = ResyncFail.SetAside(dirs, "MPFever resync rafael", keep, new DateTime(2026, 12, 24, 17, 3, 10));
                C(kept == Path.Combine(keep, "failed-resync-20261224-170310.sav") && File.Exists(kept) && new FileInfo(kept).Length == 100 && !Has(a, "MPFever resync rafael") && !Has(b, "MPFever resync rafael"),
                    "a received copy: out of every savegame folder, one kept as failed-resync-20261224-170310.sav");
                C(Has(b, "My game") && Has(a, "MPFever resync"), "  the other savegames stay");
                // a host: its copy; an older file of that name and another size in another folder is left alone
                W(b, "MPFever resync", 90, t0.AddMinutes(3));
                var kept2 = ResyncFail.SetAside(dirs, "MPFever resync", keep, new DateTime(2026, 12, 24, 17, 3, 10));
                C(kept2 == Path.Combine(keep, "failed-resync-20261224-170310-2.sav") && new FileInfo(kept2).Length == 90 && !Has(b, "MPFever resync") && Has(a, "MPFever resync"),
                    "the host's copy: the newest file moved (a second one of the same second: -2), a file of another size in another folder left");
                W(b, "MPFever resync", 80, t0.AddMinutes(9));
                var kept3 = ResyncFail.SetAside(new[] { b }, "MPFever resync", keep, new DateTime(2026, 12, 24, 17, 9, 0));
                var left = Directory.GetFiles(keep, "failed-resync-*.sav").Select(Path.GetFileName).OrderBy(x => x, StringComparer.Ordinal).ToArray();
                C(kept3 != null && left.Length == 2 && left[0] == "failed-resync-20261224-170310-2.sav" && left[1] == "failed-resync-20261224-170900.sav", "the last two failed copies are kept, the older one deleted (" + string.Join(", ", left) + ")");
                C(ResyncFail.SetAside(dirs, "MPFever resync nobody", keep, t0) == null && Directory.GetFiles(keep).Length == 2, "no such file: nothing done");
                // the session's newest automatic savegame
                W(a, "autosave_World_MPFever 1", 50, t0.AddMinutes(-16)); W(b, "autosave_World_MPFever 2", 50, t0.AddMinutes(-6)); W(b, "autosave_World", 50, t0);
                W(a, "autosave_Old_MPFever 3", 50, t0); W(a, "autosave_Empty_MPFever 1", 0, t0);
                var auto = ResyncFail.LastAutosave(dirs, t0.AddHours(-24), out var when);
                C(auto == "autosave_World_MPFever 2" && when == t0.AddMinutes(-6), "the session's newest automatic savegame: autosave_World_MPFever 2 (the game's own autosave, an empty file, another name: not)");
                C(ResyncFail.LastAutosave(dirs, t0.AddMinutes(-1), out when) == null && ResyncFail.LastAutosave(new[] { Path.Combine(root, "none") }, t0.AddHours(-24), out when) == null, "  none recent enough, or no folder: none");
                Environment.SetEnvironmentVariable("MPFEVER_RESYNCFAIL", "0");
                bool off = !ResyncFail.On;
                Environment.SetEnvironmentVariable("MPFEVER_RESYNCFAIL", null);
                C(off && ResyncFail.On, "MPFEVER_RESYNCFAIL=0 turns it off; on without it");
            }
            catch (Exception e) { C(false, "the files' test: " + e.Message); }
            finally
            {
                Environment.SetEnvironmentVariable("MPFEVER_RESYNCFAIL", prev);
                try { Directory.Delete(root, true); } catch { }
            }
            return ok;
        }

        /// <summary>(0.9.14, the plan's D5) A crash summary that cannot be made says why; the dump is read in pieces; a game closed
        /// because it no longer answered (0xCFFFFFFF) is not called a crash. The minidump is the one of RunCrashSummary0715.</summary>
        static bool RunCrashWhy0914()
        {
            bool ok = true;
            void C(bool c, string what) { Log.W((c ? "ok    " : "FAIL  ") + "0.9.14 crash summary, why none: " + what); ok &= c; }
            const ulong B = 0x140000000UL;
            var d = new byte[1600];
            void W32(int o, uint v) => BitConverter.GetBytes(v).CopyTo(d, o);
            void W64(int o, ulong v) => BitConverter.GetBytes(v).CopyTo(d, o);
            W32(0, 0x504D444D); W32(4, 0xA793); W32(8, 3); W32(12, 32);
            W32(32, 4); W32(36, 112); W32(40, 68); W32(44, 6); W32(48, 168); W32(52, 400); W32(56, 3); W32(60, 52); W32(64, 1300);
            W32(68, 1); W64(72, B); W32(80, 0x5000000); W32(92, 180);
            var name = System.Text.Encoding.Unicode.GetBytes(@"C:\Users\Someone\Games\TransportFever3.exe");
            W32(180, (uint)name.Length); name.CopyTo(d, 184);
            W32(400, 7); W32(408, 0xC0000005); W64(424, B + 0x1234); W32(432, 2); W64(440, 0); W64(448, 0x10);
            W32(560, 0x4D0); W32(564, 700);
            W64(700 + 0x98, 0x1000000UL + 16); W64(700 + 0xF8, B + 0x1234);
            W32(1300, 1); W32(1304, 7); W64(1328, 0x1000000UL); W32(1336, 64); W32(1340, 1400);
            ulong[] stack = { B + 0x9999, 0, B + 0x2000, 0x12345, B + 0x3000, B, 0, B + 0x4abc };
            for (int k = 0; k < stack.Length; k++) W64(1400 + 8 * k, stack[k]);
            string want = CrashSummary.Make(d) ?? "";
            var dir = Path.Combine(Path.GetTempPath(), "mpfever-crashwhy-" + Guid.NewGuid().ToString("N"));
            Directory.CreateDirectory(dir);
            var prev = Environment.GetEnvironmentVariable("MPFEVER_CRASHSUMMARYWHY");
            try
            {
                Environment.SetEnvironmentVariable("MPFEVER_CRASHSUMMARYWHY", null);
                string P(string n) => Path.Combine(dir, n);
                File.WriteAllBytes(P("a.dmp"), d);
                var got = CrashSummary.Make(P("a.dmp"), out string why);
                C(want.Contains("at TransportFever3.exe+0x1234") && got == want && why == null, "a dump read from its file: the same summary as from its bytes, no reason");
                // the same dump with 3 MB after it: the parts the summary needs only
                var big = new byte[3 << 20];
                d.CopyTo(big, 0);
                File.WriteAllBytes(P("big.dmp"), big);
                using (var fs = new FileStream(P("big.dmp"), FileMode.Open, FileAccess.Read, FileShare.ReadWrite))
                {
                    var src = new CrashSummary.Src(fs);
                    var s2 = CrashSummary.Read(src);
                    C(s2 == want && src.PiecesRead >= 1 && src.PiecesRead <= 2, "a 3 MB file: the same summary, read in pieces (" + src.PiecesRead + " of 48 pieces of 64 KB)");
                }
                // a value that lies across two pieces
                var cross = new byte[(1 << 16) + 64];
                BitConverter.GetBytes(0x1122334455667788UL).CopyTo(cross, (1 << 16) - 3);
                File.WriteAllBytes(P("cross.bin"), cross);
                using (var fs = new FileStream(P("cross.bin"), FileMode.Open, FileAccess.Read, FileShare.ReadWrite))
                {
                    var src = new CrashSummary.Src(fs);
                    bool past = false;
                    try { src.Bytes((ulong)cross.Length - 4, 8); } catch (InvalidDataException) { past = true; }
                    C(BitConverter.ToUInt64(src.Bytes((1 << 16) - 3, 8), 0) == 0x1122334455667788UL && past, "a value across two pieces is read whole; past the file's end: refused");
                }
                File.WriteAllBytes(P("small.dmp"), new byte[10]);
                C(CrashSummary.Make(P("small.dmp"), out why) == null && why != null && why.Contains("10 byte(s)") && why.Contains("too small"), "a file of 10 bytes: no summary, the reason says its size (" + why + ")");
                File.WriteAllText(P("text.dmp"), new string('x', 200));
                C(CrashSummary.Make(P("text.dmp"), out why) == null && why != null && why.Contains("not a minidump") && why.Contains("200 bytes") && why.Contains("starts with 78 78 78 78"),
                    "another kind of file: the reason says its size and its first bytes (" + why + ")");
                C(CrashSummary.Make(P("none.dmp"), out why) == null && why == "no such file", "no file: said");
                C(CrashSummary.Make(P("small.dmp")) == null && CrashSummary.Make(P("a.dmp")) == want, "the call without a reason: as before");
                Environment.SetEnvironmentVariable("MPFEVER_CRASHSUMMARYWHY", "0");
                C(CrashSummary.Make(P("small.dmp"), out why) == null && why == null && CrashSummary.Make(P("text.dmp"), out why) == null && why == null
                    && CrashSummary.Make(P("a.dmp"), out why) == want, "MPFEVER_CRASHSUMMARYWHY=0: read whole, no reason given, as before");
            }
            finally
            {
                Environment.SetEnvironmentVariable("MPFEVER_CRASHSUMMARYWHY", prev);
                try { Directory.Delete(dir, true); } catch { }
            }
            // a game that no longer answered and was closed
            var end = new DateTime(2026, 12, 27, 19, 23, 12);
            var h = Reporter.HangNote(Reporter.HangExitCode, new DateTime(2026, 12, 27, 19, 9, 48), end) ?? "";
            C(h.StartsWith("the game did not answer and was closed (code 0xCFFFFFFF): no crash file of that moment (the newest one is from 19:09:48, 13 min before"), "0xCFFFFFFF, a crash file 13 min older (#687): no crash file of that moment (" + h + ")");
            C((Reporter.HangNote(Reporter.HangExitCode, end.AddSeconds(-5), end) ?? "").Contains("a crash file was written at 19:23:07"), "  a crash file of that moment: said");
            C(Reporter.HangNote(Reporter.HangExitCode, null, end) == "the game did not answer and was closed (code 0xCFFFFFFF): no crash file", "  no crash file at all: said");
            C(Reporter.HangNote(unchecked((int)0xC0000005), end, end) == null && Reporter.HangNote(0, null, end) == null && Reporter.HangNote(null, null, null) == null, "another exit code, or none: nothing (a crash stays a crash)");
            var body = Reporter.IssueBody("r.zip", 10, "Report made 2026-12-27 19:25:00 after " + h, true, sent: true);
            C(body.Contains("The game did not answer and was closed (code 0xCFFFFFFF).") && !body.Contains("The game crashed."), "the issue says it in place of 'The game crashed.'");
            var body2 = Reporter.IssueBody("r.zip", 10, "Report made 2026-12-27 19:25:00 after a crash of the game", true, sent: true);
            C(body2.Contains("The game crashed.") && !body2.Contains("did not answer"), "  a crash: 'The game crashed.', as before");
            return ok;
        }

        /// <summary>(0.9.15, #700 #701 #702) A player who comes back with their game still running, a host who loads another savegame
        /// by the game's own menu, a report sent in pieces.</summary>
        static bool RunRejoin0915()
        {
            bool ok = true;
            void C(bool c, string what) { Log.W((c ? "ok    " : "FAIL  ") + "0.9.15 " + what); ok &= c; }
            C(MainForm.UncomparedPlayer(true, false, false, false, false, false), "return: a player who builds and is not among the games gets the host's game");
            C(MainForm.UncomparedPlayer(true, false, false, true, true, false), "  so does one left among those who look at the mods");
            C(!MainForm.UncomparedPlayer(true, false, false, true, false, false), "  not a player who is compared");
            C(!MainForm.UncomparedPlayer(true, true, false, false, false, false) && !MainForm.UncomparedPlayer(true, false, true, false, false, false)
                && !MainForm.UncomparedPlayer(false, false, false, false, false, false), "  not during a resynchronisation or the lobby's start, nor before the session");
            C(!MainForm.UncomparedPlayer(true, false, false, false, false, true), "  once per connection");
            C(MainForm.HostLoadedAnother(true, false, true, false, false, null), "host's reload: ready again without an order of MPFever = another savegame");
            C(!MainForm.HostLoadedAnother(true, true, true, false, false, null), "  not after a resynchronisation's or the lobby's load");
            C(!MainForm.HostLoadedAnother(false, false, true, false, false, null), "  not another player's game");
            C(!MainForm.HostLoadedAnother(true, false, false, false, false, null) && !MainForm.HostLoadedAnother(true, false, true, false, true, null), "  not without a session, nor on a dedicated server");
            C(!MainForm.HostLoadedAnother(true, false, true, false, false, "0"), "  MPFEVER_HOSTRELOAD=0: as before");
            C(MainForm.MissingParts(new[] { new byte[1], null, new byte[1], null }) == "1,3" && MainForm.MissingParts(new[] { new byte[1] }) == ""
                && MainForm.MissingParts(null) == "*", "lost parts: the missing ones are named, all of them when none came");
            C(string.Join(",", MainForm.PartsNamed("1,3,3,-1,9,x", 4)) == "1,3" && MainForm.PartsNamed("*", 3).Length == 3 && MainForm.PartsNamed("", 3).Length == 0
                && MainForm.PartsNamed(null, 3).Length == 0, "  only numbers of that game, each once");
            var kd = Path.Combine(Path.GetTempPath(), "mpf_prev_" + Guid.NewGuid().ToString("N"));
            Directory.CreateDirectory(kd);
            try
            {
                string At(string n) => Path.Combine(kd, n);
                File.WriteAllText(At("MPFever resync.sav"), "new"); File.WriteAllText(At("MPFever resync.jpg"), "pic"); File.WriteAllText(At("MPFever resync previous.sav"), "old");
                C(MainForm.KeepPrevious(At("MPFever resync.sav"), "MPFever resync previous", 0) == null && File.ReadAllText(At("MPFever resync previous.sav")) == "new"
                    && File.Exists(At("MPFever resync previous.jpg")) && !File.Exists(At("MPFever resync.sav")), "the resynchronisation's copy before is kept, in place of the older one");
                File.WriteAllText(At("MPFever resync.sav"), "newer");
                C(MainForm.KeepPrevious(At("MPFever resync.sav"), "MPFever resync previous", long.MaxValue) != null && File.ReadAllText(At("MPFever resync previous.sav")) == "new"
                    && File.Exists(At("MPFever resync.sav")) && MainForm.KeepPrevious(null, "x", 0) == null, "  not on a full disk, nothing without a savegame");
            }
            finally { try { Directory.Delete(kd, true); } catch { } }
            var p = Reporter.Pieces(150000, 65536).ToArray();
            C(p.Length == 3 && p[0].Key == 0 && p[0].Value == 65536 && p[1].Key == 65536 && p[2].Key == 131072 && p[2].Value == 150000 - 131072, "report: 150000 bytes in 3 pieces that follow each other");
            C(Reporter.Pieces(65536, 65536).Count() == 1 && Reporter.Pieces(1, 65536).Single().Value == 1 && !Reporter.Pieces(0, 65536).Any(), "  a full piece alone, one byte, nothing");
            return ok;
        }

        /// <summary>(0.9.14, #666 #667) The report's line for a savegame the game could not load (Reporter.LoadFailure), on the
        /// lines of laura's and rafael's game logs.</summary>
        static bool RunLoadFail0914()
        {
            bool ok = true;
            void C(bool c, string what) { Log.W((c ? "ok    " : "FAIL  ") + "0.9.14 load failure in the report: " + what); ok &= c; }
            const string A = "[2026-12-24 16:03:07Z - MESSAGE  - Load Game Pool 2 - Main           ]  Loading game from file ";
            const string W = " - WARNING  - Main Thread      - Main           ]  While getting JoiningFuture: type = class std::length_error, what = vector too long";
            string log = "[2026-12-24 15:00:00Z - MESSAGE  - Load Game Pool 2 - Main           ]  Loading game from file Liada de domingo\r\n"
                + A + "MPFever resync\r\n[2026-12-24 16:03:07Z - VERBOSE  - Main Thread      - Main           ]  Preloading savegame successful\r\n[2026-12-24 16:03:10Z" + W + "\r\n";
            var s = Reporter.LoadFailure(log) ?? "";
            C(s.StartsWith("the game could not load 'MPFever resync' (std::length_error: vector too long) at 2026-12-24 16:03:10Z"), "the savegame, the error, the time (" + s + ")");
            C(s.Contains("the resynchronisation's copy of the host's game") && s.Contains("the file is wanted"), "  the resynchronisation's copy: said, and that its file is wanted");
            var c = Reporter.LoadFailure(A + "MPFever resync rafael\n[2026-12-24 16:03:37Z" + W + "\n") ?? "";
            C(c.StartsWith("the game could not load 'MPFever resync rafael' (") && c.Contains("the resynchronisation's copy"), "a player's copy (" + c + ")");
            var o = Reporter.LoadFailure(A + "My world\n[2026-12-24 16:03:37Z - WARNING  - Main Thread      - Main           ]  While getting JoiningFuture: type = struct Oops, what = bad thing\n") ?? "";
            C(o == "the game could not load 'My world' (Oops: bad thing) at 2026-12-24 16:03:37Z", "another savegame: no word of the resynchronisation (" + o + ")");
            var n = Reporter.LoadFailure("x\nWhile getting JoiningFuture: something else\n") ?? "";
            C(n == "the game could not load a savegame (something else)", "no savegame line, another wording: said as it is (" + n + ")");
            C(Reporter.LoadFailure(A + "MPFever resync\r\n[2026-12-24 16:03:10Z - MESSAGE  - Main Thread      - Main           ]  Normal shutdown\r\n") == null
                && Reporter.LoadFailure("") == null && Reporter.LoadFailure(null) == null, "a log without the failure, an empty one, none: no line");
            return ok;
        }

        /// <summary>(0.9.14, #668) The mods put by hand into the game's own mods folder (the game's source "BuiltInMods") are compared
        /// between the host and the players: Mods.GameCopy, GameFolderInfo (the host's fingerprint), GameFolderCompare.</summary>
        static bool RunBuiltInCheck0914()
        {
            bool ok = true;
            void Check(bool cond, string what) { Log.W((cond ? "  ok    " : "  FAIL  ") + "0.9.14 mods of the game's own folder: " + what); ok &= cond; }
            var root = Path.Combine(Path.GetTempPath(), "mpfever-selftest-builtin-" + Guid.NewGuid().ToString("N"));
            var kept = Environment.GetEnvironmentVariable("MPFEVER_BUILTINCHECK");
            try
            {
                Environment.SetEnvironmentVariable("MPFEVER_BUILTINCHECK", null);
                // a copy of a mod, <root>\<where>\<folder>: its mod.json and one script, whose content is its revision
                string Copy(string where, string folder, string id, string rev)
                {
                    var d = Path.Combine(root, where, folder);
                    Directory.CreateDirectory(Path.Combine(d, "res"));
                    File.WriteAllText(Path.Combine(d, "mod.json"), "{\"modId\":\"" + id + "\"}");
                    File.WriteAllText(Path.Combine(d, "res", "models.lua"), "return { rev = " + rev + " }");
                    return d;
                }
                // one PC: the copy MPFever finds first of each mod, and the copies of its game's own mods folder
                void Pc(Dictionary<string, string> found, Dictionary<string, string> inGame)
                {
                    Mods.TestDirs = new Dictionary<string, string>(found, StringComparer.OrdinalIgnoreCase);
                    Mods.TestGameCopies = new Dictionary<string, string>(inGame, StringComparer.OrdinalIgnoreCase);
                    Mods.Rescan();
                    Mods.NoteLaunch();
                }
                var none = new Dictionary<string, string>();
                string[] Row(Mods.Check c, string id) => c.View.Split(new[] { ";;" }, StringSplitOptions.None).Select(r => r.Split('|')).First(r => r[0] == id);

                // 1. the host (#668): BR 189 "rev. 2" put into <game>\mods, the game's own campaign in <game>\mods\release
                var hostBr = Copy("host-game", "mw_br189", "mw_br189", "2");
                var campaign = Copy("release", "urbangames_campaign", "urbangames_campaign", "1");
                Pc(new Dictionary<string, string> { ["mw_br189"] = hostBr, ["urbangames_campaign"] = campaign }, new Dictionary<string, string> { ["mw_br189"] = hostBr });
                const string menu = "mw_br189|BR 189|BuiltInMods|;;urbangames_campaign|Campaign|BuiltInMods|";
                var hostList = Mods.Describe(menu);
                var sent = Mods.Parse(hostList);
                Check(sent.First(e => e.Id == "mw_br189").Fp != "" && sent.First(e => e.Id == "mw_br189").Fp == Mods.Fingerprint(hostBr), "the host: a copy put into the game's mods folder is sent with its fingerprint");
                Check(sent.First(e => e.Id == "urbangames_campaign").Fp == "", "  the game's own mod (mods\\release): none, as before");
                var own = Row(Mods.Compare(hostList, true), "mw_br189");
                Check(own[5] == "" && own[10] == "", "  the host's own list: nothing compared");
                Environment.SetEnvironmentVariable("MPFEVER_BUILTINCHECK", "0");
                Check(Mods.Parse(Mods.Describe(menu)).All(e => e.Fp == ""), "  MPFEVER_BUILTINCHECK=0: no fingerprint, as before");
                Environment.SetEnvironmentVariable("MPFEVER_BUILTINCHECK", null);

                // 2. a player with the same files in its game's mods folder
                var same = Copy("p-same", "mw_br189", "mw_br189", "2");
                Pc(new Dictionary<string, string> { ["mw_br189"] = same, ["urbangames_campaign"] = campaign }, new Dictionary<string, string> { ["mw_br189"] = same });
                var c = Mods.Compare(hostList, false);
                Check(Row(c, "mw_br189")[5] == "ok" && c.Differs.Count == 0 && c.Missing.Count == 0, "a player with the same copy in its game's mods folder: ok");
                Check(Row(c, "urbangames_campaign")[5] == "", "  the game's own mod: not compared");

                // 3. #668: "rev. 1" in the player's game folder
                var old = Copy("p-old", "mw_br189_rev1", "mw_br189", "1");
                Pc(new Dictionary<string, string> { ["mw_br189"] = old }, new Dictionary<string, string> { ["mw_br189"] = old });
                c = Mods.Compare(hostList, false);
                var r = Row(c, "mw_br189");
                Check(r[5] == "differs" && r[7] == "" && r[10] == "game" && r[11] == "1", "another revision there (#668): other version than the host's, needed, the copy to take away told to the menu");
                Check(c.Differs.Count == 1 && c.Differs[0].StartsWith("BR 189 (") && c.Differs[0].Contains("mods\\mw_br189_rev1") && !c.Differs[0].Contains(root), "  the join stops; the message names the folder, not its full path");
                Environment.SetEnvironmentVariable("MPFEVER_BUILTINCHECK", "0");
                c = Mods.Compare(hostList, false);
                Check(Row(c, "mw_br189")[5] == "" && Row(c, "mw_br189")[10] == "" && c.Differs.Count == 0, "  MPFEVER_BUILTINCHECK=0: not compared (the bug: the games loaded with two revisions)");
                Environment.SetEnvironmentVariable("MPFEVER_BUILTINCHECK", null);
                // ... also when the same PC holds the host's version elsewhere: the game takes its own folder's copy
                var hub = Copy("p-hub", "4711", "mw_br189", "2");
                Pc(new Dictionary<string, string> { ["mw_br189"] = hub }, new Dictionary<string, string> { ["mw_br189"] = old });
                Check(Row(Mods.Compare(hostList, false), "mw_br189")[10] == "game", "  the host's version installed elsewhere too: the game folder's copy is the one compared");

                // 4. a player with no copy in its game's mods folder: the installed one compared
                Pc(new Dictionary<string, string> { ["mw_br189"] = hub }, none);
                c = Mods.Compare(hostList, false);
                Check(Row(c, "mw_br189")[5] == "ok" && c.Differs.Count == 0, "no copy in the player's game folder, the host's version installed: ok");
                var hubOld = Copy("p-hub-old", "4711", "mw_br189", "1");
                Pc(new Dictionary<string, string> { ["mw_br189"] = hubOld }, none);
                c = Mods.Compare(hostList, false);
                r = Row(c, "mw_br189");
                Check(r[5] == "differs" && r[10] == "hostgame" && r[11] == "1" && c.Differs.Count == 1 && c.Differs[0] == "BR 189", "  another version installed: other version, the host's game folder copy told to the menu");
                Pc(none, none);
                c = Mods.Compare(hostList, false);
                Check(Row(c, "mw_br189")[5] == "" && c.Differs.Count == 0 && c.Missing.Count == 0, "  not found on this PC: left to the menu, which asks the game, as before");

                // 5. a host of an older version sends no fingerprint: not compared
                Pc(new Dictionary<string, string> { ["mw_br189"] = old }, new Dictionary<string, string> { ["mw_br189"] = old });
                c = Mods.Compare("mw_br189|BR 189|BuiltInMods||assets||||", false);
                Check(Row(c, "mw_br189")[5] == "" && c.Differs.Count == 0, "a host of an older version (no fingerprint): not compared");

                // 6. the other way round: the host has the mod from the Mod Hub, the player a copy in its game's mods folder
                var hostHub = Copy("host-hub", "9000", "selftest_wagons", "7");
                var wagons = "selftest_wagons|Wagons|mod.io|" + Mods.Fingerprint(hostHub) + "|assets||9000|1|1";
                var mine = Copy("p-wagons-hub", "9000", "selftest_wagons", "7");
                var mineGame = Copy("p-wagons-game", "wagons_old", "selftest_wagons", "6");
                Pc(new Dictionary<string, string> { ["selftest_wagons"] = mine }, new Dictionary<string, string> { ["selftest_wagons"] = mineGame });
                c = Mods.Compare(wagons, false);
                r = Row(c, "selftest_wagons");
                Check(r[5] == "differs" && r[10] == "game" && c.Differs.Count == 1 && c.Differs[0].Contains("mods\\wagons_old"), "a Mod Hub mod of the host, another copy in the player's game folder: that copy is the one compared");
                Environment.SetEnvironmentVariable("MPFEVER_BUILTINCHECK", "0");
                c = Mods.Compare(wagons, false);
                Check(Row(c, "selftest_wagons")[5] == "ok" && c.Differs.Count == 0, "  MPFEVER_BUILTINCHECK=0: the Mod Hub's copy compared, as before");
                Environment.SetEnvironmentVariable("MPFEVER_BUILTINCHECK", null);
                // (the installed copy is an old one, the game folder's is the host's version: the game runs the host's version)
                Pc(new Dictionary<string, string> { ["selftest_wagons"] = mineGame }, new Dictionary<string, string> { ["selftest_wagons"] = mine });
                c = Mods.Compare(wagons, false);
                Check(Row(c, "selftest_wagons")[5] == "ok" && Row(c, "selftest_wagons")[10] == "" && c.Differs.Count == 0, "  the game folder's copy is the host's version: ok, nothing listed");
                // (no copy in the game's folder: as before)
                Pc(new Dictionary<string, string> { ["selftest_wagons"] = mineGame }, none);
                c = Mods.Compare(wagons, false);
                Check(Row(c, "selftest_wagons")[5] == "differs" && Row(c, "selftest_wagons")[10] == "" && c.Differs.Count == 1 && c.Differs[0] == "Wagons", "  no copy in the game's folder: as before");
            }
            catch (Exception e) { Check(false, "exception " + e.Message); }
            finally
            {
                Environment.SetEnvironmentVariable("MPFEVER_BUILTINCHECK", kept);
                Mods.TestDirs = null;
                Mods.TestGameCopies = null;
                Mods.Rescan();
                Mods.NoteLaunch();
                try { Directory.Delete(root, true); } catch { }
            }
            return ok;
        }

        /// <summary>(0.9.14, #666) The time of day is a diagnostic part of the sync checks (two PCs' clocks in the calendar's "Local"
        /// mode): MainForm.TodDiagnostic, DiagSignature, WantsWorldDump.</summary>
        static bool RunTodCheck0914()
        {
            bool ok = true;
            void Check(bool cond, string what) { Log.W((cond ? "  ok    " : "  FAIL  ") + "0.9.14 time of day: " + what); ok &= cond; }
            bool old = Environment.GetEnvironmentVariable("MPFEVER_TODCHECK") == "1";
            Check(MainForm.TodIsDiagnostic == !old && MainForm.WantsWorldDump("timeOfDay") == old, "a diagnostic part: no whole dump asked for it (MPFEVER_TODCHECK=1: as before)");
            Check(MainForm.WantsWorldDump("script:gametime") && MainForm.WantsWorldDump("vehicles"), "  the calendar's own state and the vehicles: compared as before");
            var diag = new HashSet<string> { "buildIds", "timeOfDay" };
            var never = new HashSet<string> { "money", "timeOfDay" };
            Check(MainForm.TodDiagnostic(diag, never, null) && diag.Contains("timeOfDay") && never.Contains("timeOfDay"), "  by default: in both lists (logged, never \"a local measure\")");
            Check(MainForm.TodDiagnostic(diag, never, "0") && diag.Count == 2, "  MPFEVER_TODCHECK=0: the same");
            Check(!MainForm.TodDiagnostic(diag, never, "1") && !diag.Contains("timeOfDay") && !never.Contains("timeOfDay") && diag.Contains("buildIds") && never.Contains("money"),
                "  MPFEVER_TODCHECK=1: out of both lists, a reason to reload as before");
            // #666: two checks, the clocks one second apart both times: one line in the log, not one per check
            var c1099 = new[] { "timeOfDay: laura=49910 | rafael#4=49911" };
            var c1100 = new[] { "timeOfDay: laura=49920 | rafael#4=49921" };
            Check(MainForm.DiagSignature(c1099) == MainForm.DiagSignature(c1100) && MainForm.DiagSignature(c1099) != "", "#666's two checks: the same diagnostic, logged once");
            Check(MainForm.DiagSignature(new[] { "buildIds: a=1 | b=2" }) != MainForm.DiagSignature(new[] { "buildIds: a=1 | b=3" })
                && MainForm.DiagSignature(new[] { "buildIds: a=1 | b=2", c1099[0] }) != MainForm.DiagSignature(c1099), "  the other diagnostic parts: logged again when a value changes, as before");
            return ok;
        }

        /// <summary>(0.9.14, #678) "The games loaded the savegame differently" only for two measures of the same load, and not for the
        /// measures already told: MainForm.LoadSplitProven, LoadSplitShown, LoadSplitSame.</summary>
        static bool RunLoadCmp0914()
        {
            bool ok = true;
            void Check(bool cond, string what) { Log.W((cond ? "  ok    " : "  FAIL  ") + "0.9.14 load split (#678): " + what); ok &= cond; }
            string strict = Environment.GetEnvironmentVariable("MPFEVER_LOADCHKSTRICT"), old = Environment.GetEnvironmentVariable("MPFEVER_LOADCMPOLD");
            try
            {
                Environment.SetEnvironmentVariable("MPFEVER_LOADCHKSTRICT", null);
                Environment.SetEnvironmentVariable("MPFEVER_LOADCMPOLD", null);
                // #678's check at 22:15:45: the host's own reload (step 105082) against the session's load on marce's game (104915)
                var two = new[] { "105082/2169065497", "104915/1675933612" };
                Check(!MainForm.LoadSplitProven(two), "the measures of two different loads (the host loaded again by the game's menu): no message");
                Check(MainForm.LoadSplitProven(new[] { "274619/4086880949", "274619/4122356283" }), "  two measures of the same load that differ (#648): the message, as before");
                Check(!MainForm.LoadSplitProven(new[] { "274619/1", "274619/2", "274620/2" }), "  three games, one of another load: no message");
                Check(MainForm.LoadSplitProven(new[] { "\"3763/17\"", "\"3763/16\"", "\"3763/17\"" }), "  three games of the same load, one apart: the message");
                var names = new List<string> { "Erdzengel", "marce#1" };
                var got = new Dictionary<string, Dictionary<object, object>>
                {
                    ["Erdzengel"] = new Dictionary<object, object> { ["loadDigest"] = "274619/4086880949", ["loadMods"] = "none" },
                    ["marce#1"] = new Dictionary<object, object> { ["loadDigest"] = "274619/4122356283" },
                };
                string shown = MainForm.LoadSplitShown(names, got);
                Check(shown == "Erdzengel=274619/4086880949|marce#1=274619/4122356283", "the measures of a check as one text (" + shown + ")");
                got["marce#1"] = null;
                Check(MainForm.LoadSplitShown(names, got) == "Erdzengel=274619/4086880949|marce#1=absent", "  a game without a measure: \"absent\"");
                Check(!MainForm.LoadSplitSame(shown, null) && !MainForm.LoadSplitSame(shown, ""), "nothing told yet in the session: told");
                Check(MainForm.LoadSplitSame(shown, shown), "  the measures last told, shown again after a reload: not told again");
                Check(!MainForm.LoadSplitSame("Erdzengel=274700/1|marce#1=274700/2", shown), "  the measures of a new load: told");
                Environment.SetEnvironmentVariable("MPFEVER_LOADCMPOLD", "1");
                Check(MainForm.LoadSplitProven(two) && !MainForm.LoadSplitSame(shown, shown), "MPFEVER_LOADCMPOLD=1: two loads compared and the message repeated, as before");
                Check(!MainForm.LoadSplitProven(new[] { "274619/4086880949", "off" }), "  a measure against \"off\": still no message (0.9.12)");
            }
            catch (Exception e) { Check(false, "exception " + e.Message); }
            finally
            {
                Environment.SetEnvironmentVariable("MPFEVER_LOADCHKSTRICT", strict);
                Environment.SetEnvironmentVariable("MPFEVER_LOADCMPOLD", old);
            }
            return ok;
        }

        /// <summary>(0.9.14, #688) A Steam copy of the game whose path does not name "steamapps" (Proton's own drive for the library)
        /// is known by Steam's manifest next to its "common" folder: GameInstall.NotSteamCopy, SteamManifestNear.</summary>
        static bool RunSteamManifest0914()
        {
            bool ok = true;
            void Check(bool cond, string what) { Log.W((cond ? "  ok    " : "  FAIL  ") + "0.9.14 Steam copy (#688): " + what); ok &= cond; }
            var root = Path.Combine(Path.GetTempPath(), "mpfever-selftest-steamcopy-" + Guid.NewGuid().ToString("N"));
            string old = Environment.GetEnvironmentVariable("MPFEVER_STEAMPATHOLD"), gog = Environment.GetEnvironmentVariable("MPFEVER_GOG");
            try
            {
                Environment.SetEnvironmentVariable("MPFEVER_STEAMPATHOLD", null);
                Environment.SetEnvironmentVariable("MPFEVER_GOG", null);
                // the library as Proton shows it: <drive>\common\Transport Fever 3, the manifests in the drive's root
                var lib = Path.Combine(root, "S");
                var game = Path.Combine(lib, "common", "Transport Fever 3");
                Directory.CreateDirectory(game);
                Check(GameInstall.NotSteamCopy(game), "a folder \"common\" without Steam's manifest: not a Steam copy, as before");
                File.WriteAllText(Path.Combine(lib, "appmanifest_1066780.acf"), "");
                Check(GameInstall.NotSteamCopy(game), "  another game's manifest: not a Steam copy");
                File.WriteAllText(Path.Combine(lib, "appmanifest_3493540.acf"), "");
                Check(!GameInstall.NotSteamCopy(game) && !GameInstall.NotSteamCopy(game + "\\") && !GameInstall.NotSteamCopy(game.Replace('\\', '/')), "the game's manifest next to \"common\" (Proton, #688): a Steam copy");
                Check(GameInstall.SteamManifestNear(game), "  SteamManifestNear");
                Environment.SetEnvironmentVariable("MPFEVER_STEAMPATHOLD", "1");
                Check(GameInstall.NotSteamCopy(game), "  MPFEVER_STEAMPATHOLD=1: the path alone, as before");
                Check(!GameInstall.NotSteamCopy(@"E:\SteamLibrary\steamapps\common\Transport Fever 3"), "  a Steam library's path: Steam's, either way");
                Environment.SetEnvironmentVariable("MPFEVER_STEAMPATHOLD", null);
                // a copy elsewhere with a manifest lying around: its folder is not "common"
                var gogGame = Path.Combine(root, "GOG Games", "Transport Fever 3");
                Directory.CreateDirectory(gogGame);
                File.WriteAllText(Path.Combine(root, "appmanifest_3493540.acf"), "");
                Check(GameInstall.NotSteamCopy(gogGame), "a copy outside a folder \"common\": not a Steam copy, as before");
                Check(!GameInstall.SteamManifestNear(null) && !GameInstall.SteamManifestNear("") && !GameInstall.SteamManifestNear(@"S:\"), "  no folder: no manifest");
                Environment.SetEnvironmentVariable("MPFEVER_GOG", "0");
                Check(!GameInstall.NotSteamCopy(gogGame), "  MPFEVER_GOG=0: any copy taken for Steam's, as before");
            }
            catch (Exception e) { Check(false, "exception " + e.Message); }
            finally
            {
                Environment.SetEnvironmentVariable("MPFEVER_STEAMPATHOLD", old);
                Environment.SetEnvironmentVariable("MPFEVER_GOG", gog);
                try { Directory.Delete(root, true); } catch { }
            }
            return ok;
        }

        /// <summary>(0.9.14, #665 #674 #675 #692) The lobby warns about the mods whose builds go through in a session since 0.9.14
        /// only and stopped the game before: Parallel Tracks, Better Road Tools, Organic Towns (Mods.Judge).</summary>
        static bool RunModWarn0914()
        {
            bool ok = true;
            void Check(bool cond, string what) { Log.W((cond ? "  ok    " : "  FAIL  ") + "0.9.14 mods warned about: " + what); ok &= cond; }
            try
            {
                var pt = Mods.Judge("parallel_tracks_1", Mods.Sim);
                var brt = Mods.Judge("mt_road_builder", Mods.Sim);
                var ot = Mods.Judge("square_organic_towns", Mods.Sim);
                Check(pt.Level == "caution" && pt.Note.Contains("#674"), "Parallel Tracks: a warning with its note (" + pt.Level + ": " + pt.Note + ")");
                Check(brt.Level == "caution" && brt.Note == pt.Note, "Better Road Tools: the same warning");
                Check(ot.Level == "caution" && ot.Note.Contains("#692") && ot.Note.Contains("#665") && ot.Note != pt.Note, "Organic Towns: frequent resynchronisations (" + ot.Level + ": " + ot.Note + ")");
                Check(Mods.Judge("parallel_tracks_1", Mods.Sim, true).Level == "caution" && Mods.Judge("square_organic_towns", Mods.Load).Level == "caution", "  whatever their files do or ask: the known verdict wins");
                Check(Mods.Judge("parallel_roads_1", Mods.Sim).Level == "ok" && Mods.Judge("line_role_renamer", Mods.Sim).Level == "fixed" && Mods.Judge("auto_signals_1", Mods.Sim).Level == "fixed",
                    "  the other mods read or made compatible: as before");
            }
            catch (Exception e) { Check(false, "exception " + e.Message); }
            return ok;
        }

        /// <summary>(0.9.13, #657) A mod's own commands: their log lines thinned out, the skipped ones counted apart in the
        /// report's header.</summary>
        static bool RunModFlood0913()
        {
            bool ok = true;
            void C(bool c, string what) { Log.W((c ? "ok    " : "FAIL  ") + "0.9.13 mod commands (#657): " + what); ok &= c; }
            string before = Environment.GetEnvironmentVariable("MPFEVER_MODSKIPLOG");
            try
            {
                Environment.SetEnvironmentVariable("MPFEVER_MODSKIPLOG", null);
                C(MainForm.ModActLogged(false, 0) && MainForm.ModActLogged(false, 123456), "a player's action always has its log line");
                C(MainForm.ModActLogged(true, 1) && MainForm.ModActLogged(true, 20), "a mod's first 20 commands have theirs");
                C(!MainForm.ModActLogged(true, 21) && !MainForm.ModActLogged(true, 499) && MainForm.ModActLogged(true, 500) && !MainForm.ModActLogged(true, 501), "then one in 500");
                int lines = 0; for (int i = 1; i <= 128797; i++) if (MainForm.ModActLogged(true, i)) lines++;
                C(lines == 20 + 257, "the 128797 mod actions of #657: " + lines + " lines");
                C(MainForm.ModSkippedText(0) == "" && MainForm.ModSkippedText(124888) == ", mod commands skipped on every game 124888", "the report's header: nothing when none, the count apart from \"refused\"");
                Environment.SetEnvironmentVariable("MPFEVER_MODSKIPLOG", "1");
                C(MainForm.ModActLogged(true, 21), "MPFEVER_MODSKIPLOG=1: every line, as in 0.9.12");
            }
            finally { Environment.SetEnvironmentVariable("MPFEVER_MODSKIPLOG", before); }
            return ok;
        }

        /// <summary>(0.9.12, #647) "The games loaded the savegame differently" only when every game measured its load and the
        /// measures differ: "off" against "absent" (two ways of having no value) said it on games in sync.</summary>
        static bool RunLoadChk0912()
        {
            bool ok = true;
            void C(bool c, string what) { Log.W((c ? "ok    " : "FAIL  ") + "0.9.12 load check (#647): " + what); ok &= c; }
            string before = Environment.GetEnvironmentVariable("MPFEVER_LOADCHKSTRICT");
            try
            {
                Environment.SetEnvironmentVariable("MPFEVER_LOADCHKSTRICT", null);
                C(!MainForm.LoadSplitProven(new[] { "off", "absent" }), "\"off\" on one game, \"absent\" on the other (#647): no alarm");
                C(!MainForm.LoadSplitProven(new[] { "absent", "off", "absent" }), "  three games, none measured: no alarm");
                C(!MainForm.LoadSplitProven(new[] { "274619/4086880949", "absent" }), "  a measure against \"absent\": no alarm (nothing proven)");
                C(!MainForm.LoadSplitProven(new[] { "274619/4086880949", "off" }), "  a measure against \"off\": no alarm");
                C(!MainForm.LoadSplitProven(new[] { "274619/4086880949", "274619/4086880949" }), "  the same measure everywhere: no alarm");
                C(MainForm.LoadSplitProven(new[] { "274619/4086880949", "274619/4122356283" }), "two measures that differ (#648, lukas and Philipp): the alarm, as before");
                C(MainForm.LoadSplitProven(new[] { "\"3763/17\"", "\"3763/16\"" }), "  quoted texts (LuaLit.Show): the alarm too");
                C(!MainForm.LoadSplitProven(new string[0]) && !MainForm.LoadSplitProven(null) && !MainForm.LoadSplitProven(new[] { "off" }), "  no game or one game: no alarm");
                Environment.SetEnvironmentVariable("MPFEVER_LOADCHKSTRICT", "1");
                C(MainForm.LoadSplitProven(new[] { "off", "absent" }), "MPFEVER_LOADCHKSTRICT=1: \"off\" against \"absent\" is the alarm, as in 0.9.11");
                C(!MainForm.LoadSplitProven(new[] { "off", "off" }), "  the same text: none, as in 0.9.11");
            }
            finally { Environment.SetEnvironmentVariable("MPFEVER_LOADCHKSTRICT", before); }
            return ok;
        }

        /// <summary>(0.9.13, #645 #648) A mod whose absence changes how the savegame loads is not personal: the host's list does not
        /// mark it, a player's plan neither leaves it out nor adds it; a proven load split teaches the others.</summary>
        static bool RunLoadUnsafe0913()
        {
            bool ok = true;
            void C(bool c, string what) { Log.W((c ? "ok    " : "FAIL  ") + "0.9.13 mod that changes the load when left out (#648): " + what); ok &= c; }
            string sw = Environment.GetEnvironmentVariable("MPFEVER_PERSONALUNSAFE");
            var learned = new HashSet<string>(Mods.LoadUnsafeLearned, StringComparer.OrdinalIgnoreCase);
            try
            {
                Environment.SetEnvironmentVariable("MPFEVER_PERSONALUNSAFE", null);
                lock (Mods.LoadUnsafeLearned) Mods.LoadUnsafeLearned.Clear();
                C(Mods.IsLoadUnsafe("grid_build_menu") && Mods.IsLoadUnsafe("GRID_BUILD_MENU"), "grid_build_menu is known (report #648)");
                C(!Mods.IsLoadUnsafe("bobdike_achievements_unbound") && !Mods.IsLoadUnsafe("") && !Mods.IsLoadUnsafe(null), "  another personal mod is not");
                // lukas's list as his 0.9.11 launcher sent it (report #648): the mod marked "auto"
                string old = "grid_build_menu|Grid Build Menu - See more, scroll less|mod.io|5281ae9e8b7f|ui|auto|6428725|0.1|0";
                C(Mods.LoadPlan(old).Contains("drop\tgrid_build_menu") || Mods.Dir("grid_build_menu") != null, "an older host that still marks it personal: left out as before on a PC without it (that host decides)");
                // ... and as a 0.9.13 host sends it: no personal mark, so no drop line on any PC
                string now = "grid_build_menu|Grid Build Menu - See more, scroll less|mod.io|5281ae9e8b7f|ui||6428725|0.1|0";
                C(!Mods.LoadPlan(now).Contains("grid_build_menu"), "a 0.9.13 host's list (no personal mark): the plan does not leave it out");
                C(Mods.RiskyPlan(now).Count == 0, "  nothing risky to tell");
                // what a load split teaches
                var ids = Mods.DroppedIds(new[] { "none", "\"-grid_build_menu\"", "+mine_1,-other_ui_1", "off", null, "-mpfever_1", "-bad id;x", "-other_ui_1" });
                C(ids.Count == 2 && ids[0] == "grid_build_menu" && ids[1] == "other_ui_1", "the mods left out of the loads, once each: " + string.Join(",", ids));
                C(Mods.DroppedIds(null).Count == 0 && Mods.DroppedIds(new[] { "+a,+b" }).Count == 0, "  added mods only: none");
                C(Mods.LearnLoadUnsafe(ids) && Mods.IsLoadUnsafe("other_ui_1"), "a proven split: the other mod is noted");
                C(!Mods.LearnLoadUnsafe(ids), "  told twice: nothing new");
                bool onlyOther; lock (Mods.LoadUnsafeLearned) onlyOther = Mods.LoadUnsafeLearned.Count == 1;
                C(onlyOther, "  a known one is not written again to the settings");
                Environment.SetEnvironmentVariable("MPFEVER_PERSONALUNSAFE", "0");
                C(!Mods.IsLoadUnsafe("grid_build_menu") && !Mods.IsLoadUnsafe("other_ui_1"), "MPFEVER_PERSONALUNSAFE=0: as in 0.9.12");
            }
            catch (Exception ex) { C(false, "exception: " + ex.Message); }
            finally
            {
                Environment.SetEnvironmentVariable("MPFEVER_PERSONALUNSAFE", sw);
                lock (Mods.LoadUnsafeLearned) { Mods.LoadUnsafeLearned.Clear(); foreach (var x in learned) Mods.LoadUnsafeLearned.Add(x); }
            }
            return ok;
        }

        /// <summary>(0.9.12, #645 #648) The loads made other worlds and a player had turned a mod of the savegame off for themselves:
        /// that mod's "drop" line leaves the player's plan when the PC has the mod; the other lines stay.</summary>
        static bool RunPersonalOff0912()
        {
            bool ok = true;
            void C(bool c, string what) { Log.W((c ? "ok    " : "FAIL  ") + "0.9.12 savegame mod turned off by a player (#648): " + what); ok &= c; }
            var names = new List<string> { "lukas", "Philipp" };
            // report #648: the chat said "Persönliche Mods dieses Ladens: Philipp (-grid_build_menu)"
            var mods = new Dictionary<string, string> { ["lukas"] = "none", ["Philipp"] = "-grid_build_menu" };
            C(MainForm.LoadSplitDrops(names, mods), "Philipp's load left grid_build_menu out: seen");
            string text = MainForm.LoadSplitText(names, mods, out bool adds);
            C(!adds && text.Contains("Philipp (-grid_build_menu)"), "  the warning names it; no added mod to take away (as in 0.9.8)");
            C(!MainForm.LoadSplitDrops(new List<string> { "lulei", "Niklas" }, new Dictionary<string, string> { ["lulei"] = "none", ["Niklas"] = "+auto_signals_1,+mine_1" }), "added mods only (#502): no mod to load again");
            C(MainForm.LoadSplitDrops(names, new Dictionary<string, string> { ["lukas"] = "off", ["Philipp"] = "+mine_1,-grid_build_menu" }), "  added and left out: seen");
            C(!MainForm.LoadSplitDrops(names, new Dictionary<string, string> { ["lukas"] = "absent", ["Philipp"] = "off" }) && !MainForm.LoadSplitDrops(names, null), "  nothing measured: none");
            var back = new List<string>();
            string plan = "drop\tgrid_build_menu\ndrop\tnot_on_this_pc_1\nadd\tmine_1\n";
            string got = MainForm.PlanWithoutDrops(plan, id => id == "grid_build_menu" || id == "mine_1", back);
            C(got == "drop\tnot_on_this_pc_1\nadd\tmine_1\n", "Philipp's plan: grid_build_menu is loaded again, a mod this PC does not have stays left out, his own mod stays added");
            C(back.Count == 1 && back[0] == "grid_build_menu", "  the mod loaded again is named for the log");
            C(MainForm.PlanWithoutDrops(plan, id => false) == plan, "  no mod of the plan on this PC: the plan as it was");
            C(MainForm.PlanWithoutDrops(plan, null) == plan && MainForm.PlanWithoutDrops(plan, id => { throw new Exception("x"); }) == plan, "  no answer about the PC's mods: the plan as it was");
            C(MainForm.PlanWithoutDrops("", id => true) == "" && MainForm.PlanWithoutDrops(null, id => true) == "", "  an empty plan stays empty");
            C(MainForm.PlanWithoutDrops("drop\tgrid_build_menu\r\nadd\tmine_1\r\n", id => true) == "add\tmine_1\n", "  Windows line ends: the same");
            C(MainForm.PlanWithoutAdds(MainForm.PlanWithoutDrops(plan, id => true)) == "", "  both fallbacks together: the savegame's mods only");
            return ok;
        }

        /// <summary>(0.9.8, #502) The loads made other worlds: the players' own personal mods ("add" lines) are what a plan without adds
        /// leaves out, the host's left-out ones stay; the warning names each game's personal mods and says whether some were added.</summary>
        static bool RunLoadSplit098()
        {
            bool ok = true;
            void C(bool c, string what) { Log.W((c ? "ok    " : "FAIL  ") + "0.9.8 loads apart (#502): " + what); ok &= c; }
            // Niklas's plan of report #502: nine mods of his own added
            string niklas = "add\tauto_signals_1\nadd\tbobdike_achievements_unbound\nadd\tzhenya_doubleclick_to_edit\n";
            C(MainForm.PlanWithoutAdds(niklas) == "", "Niklas's plan without his own mods: nothing added any more");
            string mixed = "drop\tauto_line_namer_1\nadd\tmine_1\n";
            C(MainForm.PlanWithoutAdds(mixed) == "drop\tauto_line_namer_1\n", "  a host's personal mod left out stays left out");
            C(MainForm.PlanWithoutAdds("") == "" && MainForm.PlanWithoutAdds(null) == "", "  an empty plan stays empty");
            var mods = new Dictionary<string, string> { ["lulei"] = "none", ["Niklas"] = "+auto_signals_1,+bobdike_achievements_unbound" };
            string text = MainForm.LoadSplitText(new List<string> { "lulei", "Niklas" }, mods, out bool adds);
            C(adds && text.Contains("Niklas (+auto_signals_1,+bobdike_achievements_unbound)") && !text.Contains("lulei ("), "the warning names Niklas's added mods, not the host");
            MainForm.LoadSplitText(new List<string> { "Sascha", "david" }, new Dictionary<string, string> { ["Sascha"] = "-auto_line_namer_1" }, out bool adds2);
            C(!adds2, "  a game with a mod left out only: no own mods to leave out");
            return ok;
        }

        /// <summary>(0.9.4, #455, SessionDisk) A full disk: the failure recognised; over a real relay, a handler that fails on a full
        /// disk ends the player's connection (MPFEVER_DISKFULL=0, the bug: cut and back without end) or keeps it (the fix: said
        /// once, the message lost); the session folders cleaned by age, a folder in use never touched.</summary>
        static bool RunSessionDisk094()
        {
            bool ok = true;
            void C(bool c, string what) { Log.W((c ? "ok    " : "FAIL  ") + "0.9.4 full disk (#455): " + what); ok &= c; }
            bool Wait(Func<bool> f) { for (int i = 0; i < 100 && !f(); i++) Thread.Sleep(50); return f(); }
            IOException DiskFull(int code) => new IOException("There is not enough space on the disk.", unchecked((int)0x80070000) | code);
            C(SessionDisk.IsFull(DiskFull(112)) && SessionDisk.IsFull(DiskFull(39)) && SessionDisk.IsFull(new Exception("x", DiskFull(112)))
                && SessionDisk.IsFull(new IOException("No space left on device")), "a full disk recognised (112, 39, inside another, Linux's text)");
            C(!SessionDisk.IsFull(new IOException("Access denied")) && !SessionDisk.IsFull(new InvalidOperationException("x")) && !SessionDisk.IsFull(null),
                "  other failures are not");
            var was = Environment.GetEnvironmentVariable("MPFEVER_DISKFULL");
            int Run(string mode, int port, out int said, out int cuts)
            {
                Environment.SetEnvironmentVariable("MPFEVER_DISKFULL", mode);
                var relay = new Relay { Grace = 30, MayWait = _ => true };
                int handled = 0, s = 0, c = 0;
                Peer peer = null;
                Action<string> onSaid = t => Interlocked.Increment(ref s);
                SessionDisk.Said += onSaid;
                relay.Joined += p => { peer = p; relay.Send(p, Msg.Make("welcome", "Host", "{[\"you\"]=\"" + p.Name + "\",[\"rtok\"]=\"" + p.Link.Token + "\"}")); };
                // (the host's handler writes the player's message for its game: here the disk is full for the odd ones)
                relay.Received += (p, m) => { if (m.Kind != "t") return; int n = Interlocked.Increment(ref handled); if (n % 2 == 1) throw DiskFull(112); };
                relay.Away += p => Interlocked.Increment(ref c);
                relay.Left += p => Interlocked.Increment(ref c);
                relay.Start(port);
                var cl = new Client();
                try
                {
                    cl.Connect("127.0.0.1", port, "Client");
                    Wait(() => peer != null);
                    for (int i = 1; i <= 4; i++) cl.Send(Msg.Make("t", "Client", "{[\"i\"]=" + i + "}"));
                    Wait(() => Volatile.Read(ref handled) >= 4 || Volatile.Read(ref c) > 0);
                    Thread.Sleep(300);
                    return Volatile.Read(ref handled);
                }
                finally
                {
                    said = Volatile.Read(ref s); cuts = Volatile.Read(ref c);
                    SessionDisk.Said -= onSaid;
                    try { cl.Dispose(); } catch { }
                    try { relay.Dispose(); } catch { }
                }
            }
            try
            {
                Run("0", 28194, out int said0, out int cuts0);
                C(cuts0 > 0 && said0 == 0, "bug reproduced (MPFEVER_DISKFULL=0): the first failure ends the player's connection, nothing said (cut " + cuts0 + ")");
                int h1 = Run(null, 28195, out int said1, out int cuts1);
                C(cuts1 == 0 && h1 == 4, "fix: the player stays connected, every message reaches the handler (" + h1 + " of 4, cut " + cuts1 + ")");
                C(said1 <= 1, "  said once at most within 30 s (" + said1 + ")");
            }
            catch (Exception e) { C(false, "relay: exception " + e.Message); }
            finally { Environment.SetEnvironmentVariable("MPFEVER_DISKFULL", was); }

            // the session folders
            var root = Path.Combine(Path.GetTempPath(), "mpfever-selftest-455-" + Guid.NewGuid().ToString("N").Substring(0, 8));
            try
            {
                var now = DateTime.UtcNow;
                string Folder(string name, double hoursAgo, params string[] files)
                {
                    var d = Path.Combine(root, name);
                    Directory.CreateDirectory(Path.Combine(d, "sub"));
                    foreach (var f in files)
                    {
                        var p = Path.Combine(d, f);
                        File.WriteAllBytes(p, new byte[f.EndsWith(".sav") ? 4096 : 16]);
                        File.SetLastWriteTimeUtc(p, now.AddHours(-hoursAgo));
                    }
                    Directory.SetLastWriteTimeUtc(Path.Combine(d, "sub"), now.AddHours(-hoursAgo));
                    Directory.SetLastWriteTimeUtc(d, now.AddHours(-hoursAgo));
                    return d;
                }
                var running = Folder("Host-101010-aaaaaa", 0.1, "delta_base.sav", "in.log", "mod.log");
                var stale = Folder("Host-090909-bbbbbb", 8, "delta_base.sav", "mod.log", "sub/old.sav");
                var old = Folder("Client-080808-cccccc", 24 * 8, "in.log", "out.log");
                // (a session that runs for days without a new copy: its copy is old, its logs are not)
                var longRun = Folder("Host-070707-dddddd", 0.05, "mod.log");
                File.WriteAllBytes(Path.Combine(longRun, "delta_base.sav"), new byte[4096]);
                File.SetLastWriteTimeUtc(Path.Combine(longRun, "delta_base.sav"), now.AddDays(-3));
                File.WriteAllText(Path.Combine(root, "recplay.txt"), "x");
                var (dirs, files, bytes) = SessionDisk.Clean(root, now, SessionDisk.SavIdle, SessionDisk.FolderIdle);
                C(!Directory.Exists(old) && dirs == 1, "a folder no game wrote in for 8 days: removed whole");
                C(Directory.Exists(stale) && !File.Exists(Path.Combine(stale, "delta_base.sav")) && !File.Exists(Path.Combine(stale, "sub", "old.sav"))
                    && File.Exists(Path.Combine(stale, "mod.log")), "a folder idle for 8 hours: its game copies removed, its logs kept (the reports)");
                C(File.Exists(Path.Combine(running, "delta_base.sav")) && File.Exists(Path.Combine(running, "in.log")), "a folder in use: untouched");
                C(File.Exists(Path.Combine(longRun, "delta_base.sav")), "a session that runs (its logs written): its old copy kept");
                C(File.Exists(Path.Combine(root, "recplay.txt")), "files beside the folders: untouched");
                C(files == 2 + 2 && bytes == 4096 * 2 + 32, "counted: " + files + " file(s), " + bytes + " bytes");
                C(SessionDisk.Clean(Path.Combine(root, "none"), now, SessionDisk.SavIdle, SessionDisk.FolderIdle).dirs == 0, "no session folder yet: nothing");
            }
            catch (Exception e) { C(false, "folders: exception " + e.Message); }
            finally { try { Directory.Delete(root, true); } catch { } }
            var wasClean = Environment.GetEnvironmentVariable("MPFEVER_SESSIONCLEAN");
            Environment.SetEnvironmentVariable("MPFEVER_SESSIONCLEAN", "0");
            C(!SessionDisk.CleanOn, "MPFEVER_SESSIONCLEAN=0: no cleaning");
            Environment.SetEnvironmentVariable("MPFEVER_SESSIONCLEAN", wasClean);
            return ok;
        }

        /// <summary>(0.7.18) An Epic copy of the game is started with the portal's arguments (it stays MPFever's process); any other
        /// copy as before.</summary>
        /// <summary>(0.8.1) MODOLDCOPY / MODFPSTAMP: a file replaced in a mod changes its stamp; a local copy moved out next to
        /// its folder, whole, with where-it-was.txt; InRoots.</summary>
        static bool RunOldCopy081()
        {
            bool ok = true;
            void C(bool c, string what) { Log.W((c ? "ok    " : "FAIL  ") + "0.8.1 old mod copies: " + what); ok &= c; }
            var dir = Path.Combine(Path.GetTempPath(), "mpfever-selftest-oldcopy-" + Guid.NewGuid().ToString("N"));
            try
            {
                var mod = Path.Combine(dir, "local", "mods", "some_mod_1");
                Directory.CreateDirectory(Path.Combine(mod, "content"));
                var f = Path.Combine(mod, "content", "a.lua");
                File.WriteAllText(f, "return 1");
                var when = new DateTime(2026, 10, 22, 3, 57, 0, DateTimeKind.Utc);
                File.SetLastWriteTimeUtc(f, when);
                Directory.SetLastWriteTimeUtc(mod, when);
                var s1 = Mods.Stamp(mod);
                File.WriteAllText(f, "return 2");
                File.SetLastWriteTimeUtc(f, when.AddDays(-3));
                Directory.SetLastWriteTimeUtc(mod, when);
                C(Mods.Stamp(mod) != s1, "a file replaced (older date, same size, same folder date): another stamp");
                C(Mods.InRoots(mod, new[] { Path.Combine(dir, "local", "mods") }) && !Mods.InRoots(mod, new[] { Path.Combine(dir, "local", "staging_area") }), "InRoots");
                var to = Mods.MoveOut(mod);
                C(!Directory.Exists(mod) && File.Exists(Path.Combine(to, "content", "a.lua")), "moved whole");
                C(to.StartsWith(Path.Combine(dir, "local", "mpfever-old-mods") + "\\", StringComparison.OrdinalIgnoreCase), "  next to the mods folder, out of the game's reach");
                C(File.ReadAllText(Path.Combine(Path.GetDirectoryName(to), "where-it-was.txt")).Contains(mod), "  where-it-was.txt");
            }
            catch (Exception e) { C(false, "exception " + e.Message); }
            finally { try { Directory.Delete(dir, true); } catch { } }
            return ok;
        }

        /// <summary>(0.9.16) The installed mods read once, then known from mpfever_mods.txt at the next start: only a changed mod is
        /// read again, a file of another version (or cut short) is not trusted; the verdicts are those of MineView.</summary>
        static bool RunKnownMods0916()
        {
            bool ok = true;
            void C(bool c, string what) { Log.W((c ? "ok    " : "FAIL  ") + "0.9.16 installed mods known at the start: " + what); ok &= c; }
            var dir = Path.Combine(Path.GetTempPath(), "mpfever-selftest-known-" + Guid.NewGuid().ToString("N"));
            var dirsBefore = Mods.TestDirs; var forced = new List<string>(Mods.Forced); var off = new List<string>(Mods.Off);
            try
            {
                string Make(string id, string file, string text)
                {
                    var d = Path.Combine(dir, id);
                    Directory.CreateDirectory(Path.Combine(d, "content"));
                    File.WriteAllText(Path.Combine(d, "mod.json"), "{ \"modId\": \"" + id + "\" }");
                    File.WriteAllText(Path.Combine(d, "content", file), text);
                    return d;
                }
                var a = Make("selftest_look", "look.css.lua", "return {}");
                var b = Make("selftest_truck", "truck.mdl", "x");
                Mods.TestDirs = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase) { ["selftest_look"] = a, ["selftest_truck"] = b };
                var file = Mods.KnownModsFileForTest = Path.Combine(dir, "mpfever_mods.txt");
                int Start() { Mods.ForgetKnownMods(); Mods.Rescan(); int n0 = Mods.ModsReadNow; Mods.ReadMods(null); return Mods.ModsReadNow - n0; }
                Mods.ForgetKnownMods(); Mods.Rescan();
                C(Mods.MineViewKnown() == "", "nothing before the first reading");
                int seen = 0, of = 0;
                C(Mods.ReadMods((i, all) => { seen++; of = all; }) == 2 && seen == 2 && of == 2, "both read, told one by one");
                C(Mods.MineViewKnown() == "selftest_look|auto|1", "the interface mod is personal, the truck is not");
                C(File.Exists(file) && File.ReadAllLines(file).Length == 3, "kept in the file");
                C(Start() == 0 && Mods.MineViewKnown() == "selftest_look|auto|1", "next start: none read again, the same verdicts");
                Mods.Off.Add("selftest_look"); Mods.Forced.Add("selftest_truck");
                C(Mods.MineViewKnown() == "selftest_look|auto|0;;selftest_truck|forced|1", "the player's choices at once, without a reading");
                Mods.Off.Remove("selftest_look"); Mods.Forced.Remove("selftest_truck");
                File.WriteAllText(Path.Combine(a, "content", "look.css.lua"), "return { api.cmd }");
                C(Start() == 1 && Mods.MineViewKnown() == "", "a changed mod alone is read again (it now sends commands: not personal)");
                C(Start() == 0, "  and known from then on");
                var ls = File.ReadAllLines(file);
                File.WriteAllLines(file, new[] { ls[0], ls[1], ls[2].Substring(0, ls[2].Length - 3) });
                C(Start() == 1, "a line cut short: that mod read again");
                File.WriteAllLines(file, new[] { ls[0].Replace(MainForm.Version, "0.0.1"), ls[1], ls[2] });
                C(Start() == 2, "another version of MPFever: all read again");
                Mods.TestDirs.Remove("selftest_truck");
                C(Start() == 0 && File.ReadAllLines(file).Length == 2, "a mod taken away leaves the file");
                Environment.SetEnvironmentVariable("MPFEVER_MODSKNOWN", "0");
                C(Start() == 1, "MPFEVER_MODSKNOWN=0: read at every start, as before");
                C(MainForm.MineDue(false, true, TimeSpan.Zero, TimeSpan.Zero) && !MainForm.MineDue(true, false, TimeSpan.FromSeconds(19), TimeSpan.Zero)
                    && MainForm.MineDue(true, false, TimeSpan.FromSeconds(20), TimeSpan.Zero) && !MainForm.MineDue(true, true, TimeSpan.FromHours(1), TimeSpan.Zero)
                    && !MainForm.MineDue(true, false, TimeSpan.FromSeconds(300), TimeSpan.FromSeconds(60)), "read at the start, then in the menu only, rarely when it is slow");
            }
            catch (Exception e) { C(false, "exception " + e.Message); }
            finally
            {
                Environment.SetEnvironmentVariable("MPFEVER_MODSKNOWN", null);
                Mods.TestDirs = dirsBefore; Mods.KnownModsFileForTest = null; Mods.ForgetKnownMods(); Mods.Rescan();
                Mods.Forced.Clear(); foreach (var x in forced) Mods.Forced.Add(x);
                Mods.Off.Clear(); foreach (var x in off) Mods.Off.Add(x);
                try { Directory.Delete(dir, true); } catch { }
            }
            return ok;
        }

        /// <summary>(0.9.1, #427) MPFever unpacked into the game's mods folder: the copies of the mod it moves out go out of the game,
        /// and are not found again at the next start (MPFEVER_OLDCOPIESOUT=0: next to MPFever.exe, found again, the bug).</summary>
        static bool RunOldCopiesOut091()
        {
            bool ok = true;
            void C(bool c, string what) { Log.W((c ? "ok    " : "FAIL  ") + "0.9.1 old copies out of the game (#427): " + what); ok &= c; }
            var root = Path.Combine(Path.GetTempPath(), "mpfever-selftest-427-" + Guid.NewGuid().ToString("N").Substring(0, 8));
            var was = Environment.GetEnvironmentVariable("MPFEVER_OLDCOPIESOUT");
            try
            {
                void Mod(string dir, string bridge)
                {
                    Directory.CreateDirectory(Path.Combine(dir, "content"));
                    File.WriteAllText(Path.Combine(dir, "mod.json"), "{\"modId\": \"mpfever_1\"}");
                    File.WriteAllText(Path.Combine(dir, "content", "mpfever_bridge.script.lua"), bridge);
                }
                var game = Path.Combine(root, "Transport Fever 3");
                var mp = Path.Combine(game, "mods", "MPFever");          // MPFever.exe there, as the player of #427 had it
                var src = Path.Combine(mp, "mod", "mpfever_1");
                Mod(src, "-- bridge 0.9.1");
                Mod(Path.Combine(game, "mods", "release", "mpfever_1"), "-- bridge 0.8.17, older");
                var outside = Path.Combine(root, "LocalAppData", "MPFever");
                C(ModCopies.InsideGame(mp, game) && !ModCopies.InsideGame(Path.Combine(root, "MPFever"), game)
                    && !ModCopies.InsideGame(Path.Combine(root, "Transport Fever 3 copy", "MPFever"), game), "MPFever's folder inside the game's seen (a folder whose name only begins like the game's is not)");
                // the bug: moved next to MPFever.exe, in the game's mods folder, and found again at the next start
                Environment.SetEnvironmentVariable("MPFEVER_OLDCOPIESOUT", "0");
                var d0 = ModCopies.OldCopiesDir(mp, game, outside);
                var first = ModCopies.Stale(game, src);
                C(first.Count == 1, "an old copy of the mod found (" + string.Join("; ", first) + ")");
                foreach (var c in first) ModCopies.MoveAside(c, d0);
                var again = ModCopies.Stale(game, src);
                C(d0.StartsWith(game, StringComparison.OrdinalIgnoreCase) && again.Count == 1 && again[0].IndexOf("old-mod-copies", StringComparison.OrdinalIgnoreCase) >= 0,
                    "before (MPFEVER_OLDCOPIESOUT=0): moved into MPFever's old-mod-copies, inside the game's mods folder, and found again");
                // the fix
                Environment.SetEnvironmentVariable("MPFEVER_OLDCOPIESOUT", null);
                var d1 = ModCopies.OldCopiesDir(mp, game, outside);
                C(string.Equals(d1, Path.Combine(outside, "old-mod-copies"), StringComparison.OrdinalIgnoreCase), "after: the copies go out of the game, to the user's own MPFever folder");
                foreach (var c in again) ModCopies.MoveAside(c, d1);
                C(ModCopies.Stale(game, src).Count == 0, "  moved once, none found at the next start");
                C(string.Equals(ModCopies.OldCopiesDir(Path.Combine(root, "MPFever"), game, outside), Path.Combine(root, "MPFever", "old-mod-copies"), StringComparison.OrdinalIgnoreCase),
                    "MPFever in a folder of its own: next to MPFever.exe, as before");
            }
            catch (Exception e) { C(false, "exception " + e.Message); }
            finally { Environment.SetEnvironmentVariable("MPFEVER_OLDCOPIESOUT", was); try { Directory.Delete(root, true); } catch { } }
            return ok;
        }

        /// <summary>(0.8.1, LUAERRGATE) The Lua errors of a game's logs are found, the others not.</summary>
        static bool RunLuaGate081()
        {
            bool ok = true;
            void C(bool c, string what) { Log.W((c ? "ok    " : "FAIL  ") + "0.8.1 Lua error gate: " + what); ok &= c; }
            var dir = Path.Combine(Path.GetTempPath(), "mpfever-selftest-luagate-" + Guid.NewGuid().ToString("N"));
            try
            {
                Directory.CreateDirectory(dir);
                File.WriteAllText(Path.Combine(dir, "mod.log"), "18:43:06 simulation apply failed: [string \"x\"]:460: attempt to index global 'SIM' (a nil value)\n18:43:07 engine: post build t=1\n");
                File.WriteAllText(Path.Combine(dir, "ui.log"), "deferred action failed: Invalid entity\nSTOPALIGNPROBE no proposal data (bad argument #2)\n");
                var l = MainForm.LuaErrorLines(dir, 3, out int n);
                C(n == 1 && l.Count == 1 && l[0].StartsWith("mod.log: "), "the 0.7.17 error found, the engine's own messages not (" + n + ")");
                File.Delete(Path.Combine(dir, "mod.log"));
                MainForm.LuaErrorLines(dir, 3, out n);
                C(n == 0, "clean logs: none");
            }
            catch (Exception e) { C(false, "exception " + e.Message); }
            finally { try { Directory.Delete(dir, true); } catch { } }
            return ok;
        }

        static bool RunPlatforms0718()
        {
            bool ok = true;
            void C(bool c, string what) { Log.W((c ? "ok    " : "FAIL  ") + "0.7.18 platforms: " + what); ok &= c; }
            var dir = Path.Combine(Path.GetTempPath(), "mpfever-selftest-epic-" + Guid.NewGuid().ToString("N"));
            var old = Environment.GetEnvironmentVariable("MPFEVER_EPICAPP");
            try
            {
                Directory.CreateDirectory(dir);
                Environment.SetEnvironmentVariable("MPFEVER_EPICAPP", "abc123");
                C(GameInstall.EpicLaunchArgs(dir) == null, "a copy without the EOS SDK (Steam, GOG): no argument");
                File.WriteAllText(Path.Combine(dir, "EOSSDK-Win64-Shipping.dll"), "");
                C(GameInstall.EpicLaunchArgs(dir) == "-EpicPortal -epicapp=abc123", "an Epic copy: -EpicPortal -epicapp=AppName");
                Environment.SetEnvironmentVariable("MPFEVER_EPICAPP", "bad name;x");
                C(GameInstall.EpicLaunchArgs(dir) == null, "  an AppName that is not one: none");
                C(GameInstall.EpicLaunchArgs(@"C:
owhere-" + Guid.NewGuid().ToString("N")) == null, "  no folder: none");
                // (0.8.0) the store of a copy, by the files next to it
                C(GameInstall.PlatformOf(dir) == "Epic", "0.8.0: an EOS SDK: Epic");
                var gog = Path.Combine(dir, "gog");
                Directory.CreateDirectory(gog);
                File.WriteAllText(Path.Combine(gog, "goggame-1721456477.info"), "{}");
                C(GameInstall.PlatformOf(gog) == "GOG", "  goggame-*.info: GOG");
                var steam = Path.Combine(dir, "steamapps", "common", "Transport Fever 3");
                Directory.CreateDirectory(steam);
                C(GameInstall.PlatformOf(steam) == "Steam", "  a Steam library's folder: Steam");
                var plain = Path.Combine(dir, "plain");
                Directory.CreateDirectory(plain);
                C(GameInstall.PlatformOf(plain) == "", "  none of them: unknown");
                // the chosen copy first (a PC with Steam and GOG started Steam's before)
                File.WriteAllText(Path.Combine(gog, "TransportFever3.exe"), "");
                var oldChosen = GameInstall.ChosenDir;
                GameInstall.ChosenDir = gog;
                try { C(GameInstall.FindGameDir() == gog, "  the chosen copy is the one used"); }
                finally { GameInstall.ChosenDir = oldChosen; }
            }
            catch (Exception e) { C(false, e.Message); }
            finally { Environment.SetEnvironmentVariable("MPFEVER_EPICAPP", old); try { Directory.Delete(dir, true); } catch { } }
            return ok;
        }

        /// <summary>(0.7.17, #195) A report over the service's limit: its largest logs (a player's report inside too) cut to
        /// their end until it fits.</summary>
        static bool RunReportFit0919()
        {
            bool ok = true;
            void C(bool c, string what) { Log.W((c ? "ok    " : "FAIL  ") + "0.9.19 report fit: " + what); ok &= c; }
            var dir = Path.Combine(Path.GetTempPath(), "mpfever-selftest-fit-" + Guid.NewGuid().ToString("N"));
            try
            {
                Directory.CreateDirectory(dir);
                // text that packs badly, another one for each seed
                string Text(int seed, int kb)
                {
                    var rnd = new Random(seed); var raw = new byte[kb * 768]; rnd.NextBytes(raw);
                    var b = Convert.ToBase64String(raw); var sb = new StringBuilder("first line " + seed + "\n");
                    for (int i = 0; i < b.Length; i += 100) sb.Append(b, i, Math.Min(100, b.Length - i)).Append('\n');
                    return sb.Append("last line " + seed + "\n").ToString();
                }
                void Put(System.IO.Compression.ZipArchive z, string name, string text)
                {
                    using (var w = new StreamWriter(z.CreateEntry(name, System.IO.Compression.CompressionLevel.Fastest).Open())) w.Write(text);
                }
                // two players, 5 kept drifts, each game's dump on both sides, many logs of a middle size, a file that is no text
                string Make(string file)
                {
                    var p = Path.Combine(dir, file);
                    byte[] inner;
                    using (var im = new MemoryStream())
                    {
                        using (var iz = new System.IO.Compression.ZipArchive(im, System.IO.Compression.ZipArchiveMode.Create, true))
                        {
                            Put(iz, "report.txt", "Bob\r\n");
                            foreach (int c in new[] { 3, 20, 40, 60, 80 })
                            {
                                Put(iz, "session/Bob-1/sdump_drift_c" + c + ".txt", Text(1000 + c, 90));
                                Put(iz, "session/Bob-1/players_drift/Ann/c" + c + "/sdump_drift_c" + c + ".txt", Text(2000 + c, 90));
                            }
                            for (int i = 0; i < 20; i++) Put(iz, "session/Bob-1/log" + i + ".log", Text(3000 + i, 100));
                        }
                        inner = im.ToArray();
                    }
                    using (var z = System.IO.Compression.ZipFile.Open(p, System.IO.Compression.ZipArchiveMode.Create))
                    {
                        Put(z, "report.txt", "MPFever 0.9.19\r\n");
                        Put(z, "players.txt", "Bob\r\n");
                        Put(z, "game/crash_summary.txt", "summary\r\n");
                        foreach (int c in new[] { 3, 20, 40, 60, 80 })
                        {
                            Put(z, "session/Ann-1/sdump_drift_c" + c + ".txt", Text(2000 + c, 90));
                            Put(z, "session/Ann-1/players_drift/Bob/c" + c + "/sdump_drift_c" + c + ".txt", Text(1000 + c, 90));
                        }
                        for (int i = 0; i < 20; i++) Put(z, "session/Ann-1/log" + i + ".log", Text(4000 + i, 100));
                        Put(z, "session/Ann-1/other.bin", Text(5000, 200));
                        Put(z, "session/Ann-1/bindings.log", Text(6000, 20));
                        Put(z, "players/Cid/session/Cid-1/bindings.log", Text(6000, 20));
                        using (var s2 = z.CreateEntry("players/Bob/report.zip").Open()) s2.Write(inner, 0, inner.Length);
                    }
                    return p;
                }
                // every file of a report: "name" or "outer > name", with its text
                Dictionary<string, string> Read(string file)
                {
                    var r = new Dictionary<string, string>();
                    void From(System.IO.Compression.ZipArchive z, string pre)
                    {
                        foreach (var e in z.Entries)
                            using (var b = new MemoryStream())
                            {
                                using (var es = e.Open()) es.CopyTo(b);
                                if (e.FullName.EndsWith("report.zip")) { b.Position = 0; using (var iz = new System.IO.Compression.ZipArchive(b, System.IO.Compression.ZipArchiveMode.Read)) From(iz, e.FullName + " > "); }
                                else r[pre + e.FullName] = Encoding.UTF8.GetString(b.ToArray());
                            }
                    }
                    using (var z = System.IO.Compression.ZipFile.OpenRead(file)) From(z, "");
                    return r;
                }
                const string bob = "players/Bob/report.zip > session/Bob-1/", ann = "session/Ann-1/";
                var a = Make("a.zip");
                var whole = Read(a);
                long before = new FileInfo(a).Length;

                // the copies alone are enough: nothing else is touched
                long max = before * 88 / 100;
                Reporter.Shrink(a, max);
                var got = Read(a);
                C(new FileInfo(a).Length <= max && got.ContainsKey(ann + "sdump_drift_c20.txt") && got.ContainsKey(bob + "sdump_drift_c20.txt")
                    && !got.Keys.Any(k => k.Contains("players_drift")) && got.Count == whole.Count - 11 + 1 && got.ContainsKey(ann + "bindings.log") && got.All(k => k.Key == "left_out.txt" || whole[k.Key] == k.Value),
                    "a file there twice is kept once, where its player made it; every other file untouched (" + (before >> 10) + " KB -> " + (new FileInfo(a).Length >> 10) + " KB)");
                C(got["left_out.txt"].Contains("players_drift/Bob/c20/sdump_drift_c20.txt: the same file as players/Bob/report.zip > session/Bob-1/sdump_drift_c20.txt"), "  left_out.txt says which and where the same one is");

                // far over: 16 cuts were not enough
                max = before * 45 / 100;
                var o = Make("o.zip");
                Environment.SetEnvironmentVariable("MPFEVER_REPORTFIT", "0");
                Reporter.Shrink(o, max);
                Environment.SetEnvironmentVariable("MPFEVER_REPORTFIT", null);
                C(new FileInfo(o).Length > max, "  MPFEVER_REPORTFIT=0: too large after 16 cuts, as before (" + (new FileInfo(o).Length >> 10) + " KB for " + (max >> 10) + " KB)");
                a = Make("b.zip");
                var clock = System.Diagnostics.Stopwatch.StartNew();
                Reporter.Shrink(a, max);
                got = Read(a);
                C(new FileInfo(a).Length <= max, "a report far over the limit fits (" + (before >> 10) + " KB -> " + (new FileInfo(a).Length >> 10) + " KB for " + (max >> 10) + " KB, " + clock.ElapsedMilliseconds + " ms)");
                C(!got.Keys.Any(k => k.Contains("_c20.txt") || k.Contains("_c40.txt") || k.Contains("_c60.txt")), "  the drifts between the first and the last left out, on both sides");
                C(got.TryGetValue(ann + "sdump_drift_c3.txt", out var f1) && f1 == whole[ann + "sdump_drift_c3.txt"] && got.TryGetValue(bob + "sdump_drift_c80.txt", out var f2) && f2 == whole[bob + "sdump_drift_c80.txt"],
                    "  the first and the last whole, for both players");
                C(got.ContainsKey(ann + "log7.log") && got[ann + "log7.log"].EndsWith("last line 4007\n"), "  a log keeps its end");

                // whatever the limit, the report goes with what tells it
                max = 40 * 1024;
                a = Make("c.zip");
                Reporter.Shrink(a, max);
                got = Read(a);
                C(new FileInfo(a).Length <= max && got["report.txt"] == "MPFever 0.9.19\r\n" && got["players.txt"] == "Bob\r\n" && got["game/crash_summary.txt"] == "summary\r\n",
                    "a limit far too low: still fits, report.txt, players.txt and the crash's summary kept (" + (new FileInfo(a).Length >> 10) + " KB)");

                C(Reporter.DriftCheck("session/x/sdump_drift_c12.txt") == 12 && Reporter.DriftCheck("session/x/drift_7_ops.txt") == 7 && Reporter.DriftCheck("session/x/ids_9.txt") == 9
                    && Reporter.DriftCheck("session/x/players_drift/Bob/c5/mod_tail.log") == 5 && Reporter.DriftCheck("session/x/sdump_drift_first.txt") == -1 && Reporter.DriftCheck("session/x/mod.log") == -1,
                    "the check of a kept drift's files by their names");
            }
            catch (Exception e) { C(false, e.ToString()); }
            finally { Environment.SetEnvironmentVariable("MPFEVER_REPORTFIT", null); try { Directory.Delete(dir, true); } catch { } }
            return ok;
        }

        static bool RunTrim0717()
        {
            bool ok = true;
            void C(bool c, string what) { Log.W((c ? "ok    " : "FAIL  ") + "0.7.17 trim: " + what); ok &= c; }
            var dir = Path.Combine(Path.GetTempPath(), "mpfever-selftest-trim-" + Guid.NewGuid().ToString("N"));
            try
            {
                Directory.CreateDirectory(dir);
                var rnd = new Random(7);
                string Noise(int lines) { var sb = new StringBuilder(); for (int i = 0; i < lines; i++) sb.Append(i).Append(' ').Append(rnd.Next()).Append(' ').Append(rnd.Next()).Append("\r\n"); return sb.ToString(); }
                var zip = Path.Combine(dir, "r.zip");
                byte[] innerZip;
                using (var im = new MemoryStream())
                {
                    using (var iz = new System.IO.Compression.ZipArchive(im, System.IO.Compression.ZipArchiveMode.Create, true))
                    using (var w = new StreamWriter(iz.CreateEntry("session/x/mod.log").Open())) w.Write(Noise(60000));
                    innerZip = im.ToArray();
                }
                using (var z = System.IO.Compression.ZipFile.Open(zip, System.IO.Compression.ZipArchiveMode.Create))
                {
                    using (var w = new StreamWriter(z.CreateEntry("session/h/mod.log").Open())) w.Write(Noise(40000));
                    using (var w = new StreamWriter(z.CreateEntry("report.txt").Open())) w.Write("MPFever 0.7.17\r\n");
                    using (var s2 = z.CreateEntry("players/Bob/report.zip").Open()) s2.Write(innerZip, 0, innerZip.Length);
                }
                long before = new FileInfo(zip).Length;
                var cuts = Reporter.Shrink(zip, before / 3);
                long after = new FileInfo(zip).Length;
                C(after <= before / 3 && cuts.Count > 0, "cut until it fits (" + (before >> 10) + " KB -> " + (after >> 10) + " KB, " + cuts.Count + " cut(s))");
                C(cuts.Any(c => c.Contains("players/Bob/report.zip > session/x/mod.log")), "  a player's report inside cut too");
                using (var z = System.IO.Compression.ZipFile.OpenRead(zip))
                {
                    string rep; using (var r = new StreamReader(z.GetEntry("report.txt").Open())) rep = r.ReadToEnd();
                    string log; using (var r = new StreamReader(z.GetEntry("session/h/mod.log").Open())) log = r.ReadToEnd();
                    C(rep == "MPFever 0.7.17\r\n", "  report.txt never cut");
                    C(log.StartsWith("[MPFever: the start of this log was cut") && log.Contains("\r\n39999 ") && !log.Contains("\r\n100 "),"  a log keeps its end, said at its start");
                }
                var small = Path.Combine(dir, "s.zip");
                File.Copy(zip, small);
                C(Reporter.Shrink(small, 1L << 40).Count == 0, "a report that fits: nothing cut");
                C(Reporter.HalfTail(Encoding.ASCII.GetBytes("a\nb\nc\nd\n")).Length > 0 && Encoding.ASCII.GetString(Reporter.HalfTail(Encoding.ASCII.GetBytes("aa\nbb\ncc\ndd\n"))).EndsWith("cc\ndd\n"), "the half kept from a line's start");
                // (0.9.7, #473) a session's in.log / out.log loses its clocks first, every action from the start kept
                {
                    var sb = new StringBuilder();
                    sb.Append("act\tJS\t{[\"uid\"]=\"JS:10\"}\r\n");
                    for (int i = 0; i < 2000; i++) sb.Append("clock\tJS\t{[\"t\"]=").Append(i * 200).Append("}\r\npeerclock\tH\t{[\"t\"]=").Append(i).Append("}\r\npreview\tH\t{[\"r\"]=6}\r\nperf\tJS\t{}\r\n");
                    sb.Append("act\tJS\t{[\"uid\"]=\"JS:11\"}\r\nsync_hash\tJS\t{[\"n\"]=7}\r\n");
                    var raw = Encoding.ASCII.GetBytes(sb.ToString());
                    var c1 = Reporter.ShrinkText("players/JS/session/JS-1/out.log", raw, out string how1);
                    var t1 = Encoding.ASCII.GetString(c1);
                    C(t1.StartsWith("[MPFever: the clock, peerclock, perf and preview lines were left out") && t1.Contains("\"JS:10\"") && t1.Contains("\"JS:11\"")
                        && t1.Contains("sync_hash\t") && !t1.Contains("clock\t") && !t1.Contains("preview\t") && !t1.Contains("perf\t") && how1.Contains("left out"),
                        "an out.log over the limit: its clocks, previews and speeds left out, its first and last actions kept (" + how1 + ")");
                    var c2 = Reporter.ShrinkText("session/JS-1/out.log", c1, out string how2);
                    C(Encoding.ASCII.GetString(c2).StartsWith("[MPFever: the start of this log was cut") && how2.Contains("last"), "  condensed already: then its last half, as before");
                    var c3 = Reporter.ShrinkText("session/JS-1/mod.log", raw, out string how3);
                    C(Encoding.ASCII.GetString(c3).StartsWith("[MPFever: the start of this log was cut"), "  another log (mod.log): its last half, as before");
                    var few = Encoding.ASCII.GetBytes("act\tA\t{}\r\nact\tA\t{}\r\nclock\tA\t{}\r\n" + new string('x', 400) + "\r\n");
                    C(Reporter.Condense(few) == null, "  a log with little chatter (less than a tenth): its last half instead");
                    Environment.SetEnvironmentVariable("MPFEVER_REPORTCONDENSE", "0");
                    var c4 = Reporter.ShrinkText("session/JS-1/in.log", raw, out string how4);
                    Environment.SetEnvironmentVariable("MPFEVER_REPORTCONDENSE", null);
                    C(Encoding.ASCII.GetString(c4).StartsWith("[MPFever: the start of this log was cut"), "  MPFEVER_REPORTCONDENSE=0: its last half, as before");
                }
                // (0.8.16, #359) a drift dump, larger than the logs, is cut last: the logs first
                var dz = Path.Combine(dir, "d.zip");
                using (var z = System.IO.Compression.ZipFile.Open(dz, System.IO.Compression.ZipArchiveMode.Create))
                {
                    using (var w = new StreamWriter(z.CreateEntry("session/h/sdump_drift_first.txt").Open())) w.Write("towns first\r\n" + Noise(60000));
                    using (var w = new StreamWriter(z.CreateEntry("session/h/mod.log").Open())) w.Write(Noise(40000));
                }
                long dBefore = new FileInfo(dz).Length;
                var dCuts = Reporter.Shrink(dz, dBefore * 3 / 4);
                using (var z = System.IO.Compression.ZipFile.OpenRead(dz))
                {
                    string dump; using (var r = new StreamReader(z.GetEntry("session/h/sdump_drift_first.txt").Open())) dump = r.ReadToEnd();
                    C(dCuts.Count > 0 && dCuts.All(c => c.Contains("mod.log")) && dump.StartsWith("towns first"),
                        "0.8.16: a drift dump keeps its start, the logs are cut first (" + string.Join("; ", dCuts) + ")");
                }
            }
            catch (Exception e) { C(false, e.Message); }
            finally { try { Directory.Delete(dir, true); } catch { } }
            return ok;
        }

        /// <summary>(0.7.17, #192 #196) A Steam account that never started the game: its "local" folder is made for the mod.</summary>
        /// <summary>(0.8.8, #294) The game is not started when it could not find MPFever's mod (GameInstall.ModReachable).</summary>
        static bool RunModStop088()
        {
            bool ok = true;
            void C(bool c, string what) { Log.W((c ? "ok    " : "FAIL  ") + "0.8.8 mod stop: " + what); ok &= c; }
            var root = Path.Combine(Path.GetTempPath(), "mpfever-selftest-ms-" + Guid.NewGuid().ToString("N"));
            try
            {
                var rel = Path.Combine(root, "game", "mods", "release");
                var loc = Path.Combine(root, "userdata", "111", GameInstall.AppId, "local", "mods");
                Directory.CreateDirectory(rel);
                Directory.CreateDirectory(loc);
                var dirs = new[] { rel, loc, null, "" };
                C(!GameInstall.ModReachable(null, dirs), "no mod folder beside MPFever.exe, no copy in the game: the game would not find it");
                C(!GameInstall.ModReachable("", null), "  no folder at all: the same");
                C(GameInstall.ModReachable(Path.Combine(root, "mod", "mpfever_1"), dirs), "the mod folder beside MPFever.exe: started (it is installed at every start)");
                Directory.CreateDirectory(Path.Combine(loc, "mpfever_1"));
                C(!GameInstall.ModReachable(null, dirs), "an empty mpfever_1 folder in the game: not a mod");
                File.WriteAllText(Path.Combine(loc, "mpfever_1", "mod.json"), "{}");
                C(GameInstall.ModReachable(null, dirs), "a copy of the mod in an account's local\\mods: started, as before");
                File.Delete(Path.Combine(loc, "mpfever_1", "mod.json"));
                Directory.CreateDirectory(Path.Combine(rel, "mpfever_1"));
                File.WriteAllText(Path.Combine(rel, "mpfever_1", "mod.json"), "{}");
                C(GameInstall.ModReachable(null, dirs), "a copy in the game's mods\\release: started, as before");
            }
            catch (Exception e) { C(false, e.Message); }
            finally { try { Directory.Delete(root, true); } catch { } }
            return ok;
        }

        static bool RunInstall0717()
        {
            bool ok = true;
            void C(bool c, string what) { Log.W((c ? "ok    " : "FAIL  ") + "0.7.17 install: " + what); ok &= c; }
            var root = Path.Combine(Path.GetTempPath(), "mpfever-selftest-ud-" + Guid.NewGuid().ToString("N"));
            try
            {
                var ud = Path.Combine(root, "userdata");
                Directory.CreateDirectory(Path.Combine(ud, "111", "7"));
                var want = Path.Combine(ud, "111", GameInstall.AppId, "local");
                C(GameInstall.LocalToMake(ud, null) == want, "the only account, never started the game: its folder made");
                C(GameInstall.LocalToMake(ud, "111") == want, "  the signed-in account: the same");
                Directory.CreateDirectory(Path.Combine(ud, "222"));
                C(GameInstall.LocalToMake(ud, null) == null, "two accounts, none signed in: none chosen");
                C(GameInstall.LocalToMake(ud, "222") == Path.Combine(ud, "222", GameInstall.AppId, "local"), "  the signed-in one's");
                Directory.CreateDirectory(want);
                C(GameInstall.LocalToMake(ud, "111") == null, "the folder there already: nothing made");
                C(GameInstall.LocalToMake(ud, null) == null, "  one account with it, none signed in: nothing made");
                C(GameInstall.LocalToMake(Path.Combine(root, "none"), "111") == null, "no userdata: nothing");
            }
            catch (Exception e) { C(false, e.Message); }
            finally { try { Directory.Delete(root, true); } catch { } }
            return ok;
        }

        /// <summary>(0.7.17) #188: a sync check whose games gave different game times is not compared (DifferentTimes); #193: a
        /// refused build's reports are waited for up to 5 s (FailWaitTicks).</summary>
        static bool RunSync0717()
        {
            bool ok = true;
            void C(bool c, string what) { Log.W((c ? "ok    " : "FAIL  ") + "0.7.17 sync: " + what); ok &= c; }
            Dictionary<object, object> H(double t) => new Dictionary<object, object> { { "time", t }, { "money", "1:5" } };
            var same = new Dictionary<string, Dictionary<object, object>> { { "olihf", H(27534600) }, { "Tezla#1", H(27534600) } };
            var diff = new Dictionary<string, Dictionary<object, object>> { { "olihf", H(27534600) }, { "Tezla#1", H(27535800) } };
            var none = new Dictionary<string, Dictionary<object, object>> { { "olihf", H(27534600) }, { "Tezla#1", null } };
            C(!MainForm.DifferentTimes(same), "games at the same time: compared");
            C(MainForm.DifferentTimes(diff), "games 6 steps apart (#188, 19:17:28): not compared");
            C(!MainForm.DifferentTimes(none), "a game without a time: compared as before");
            C(MainForm.ReportSyncText("—", true).StartsWith("checked by the host") && MainForm.ReportSyncText("—", false) == "—"
                && MainForm.ReportSyncText("IN SYNC ✔", true) == "IN SYNC ✔", "a player's report: « checked by the host » for « — » (#184)");
            C(1.5 + MainForm.FailWaitTicks * 0.25 >= 5.0 - 1e-9, "a refused build's reports waited for 5 s in all (#193: 2.65 s apart)");
            return ok;
        }

        /// <summary>(0.7.13) The launcher's left card: the old « Connection » card only in developer mode or with MPFEVER_CONNCARD=1;
        /// the port of a lobby from port= in mpfever_settings.txt, 28090 without it; an address joined without a port: 28090 (the
        /// old card's field with it).</summary>
        static bool RunLinks0713()
        {
            bool ok = true;
            void C(bool c, string what) { Log.W((c ? "ok    " : "FAIL  ") + "0.7.13: " + what); ok &= c; }
            C(!MainForm.ConnCard(false, null), "a player's window: settings, Ko-fi and Discord instead of host / join");
            C(MainForm.ConnCard(true, null), "  developer mode (--dev, the autotests): the old card and its buttons");
            C(MainForm.ConnCard(false, "1") && !MainForm.ConnCard(false, "0") && !MainForm.ConnCard(false, ""), "  MPFEVER_CONNCARD=1: the old card, as before");
            C(MainForm.PortSetting(null) == 28090 && MainForm.PortSetting("") == 28090, "port: 28090 without port= in mpfever_settings.txt, as before");
            // hosting through a server (and taking over as the host): the address as the player typed it, with or without its port
            {
                string sh; int sp;
                MainForm.ParseRelayAddress("my.server.example", out sh, out sp);
                C(sh == "my.server.example" && sp == 28090, "server address without a port: 28090");
                MainForm.ParseRelayAddress("203.0.113.7:28091", out sh, out sp);
                C(sh == "203.0.113.7" && sp == 28091, "  with its port: that port");
                MainForm.ParseRelayAddress("[2001:db8::1]:28092", out sh, out sp);
                C(sh == "2001:db8::1" && sp == 28092, "  an IPv6 address in brackets with its port");
                MainForm.ParseRelayAddress(NetAddr.First("203.0.113.7:28090", 28090), out sh, out sp);
                C(sh == "203.0.113.7" && sp == 28090, "  the address of a join, as the takeover reuses it (the port is not added twice)");
                MainForm.ParseRelayAddress(NetAddr.First("203.0.113.7", 28090), out sh, out sp);
                C(sh == "203.0.113.7" && sp == 28090, "  the same without a port in what was typed");
                C(MainForm.InviteConnect("203.0.113.7:28090") == "+mpfever_connect 203.0.113.7:28090", "a Steam invitation of a host that uses a server names the server");
                C(NetAddr.First(MainForm.InviteConnect("203.0.113.7:28090").Substring("+mpfever_connect".Length).Trim(), 28090) == "203.0.113.7:28090", "  and the friend's game reads it back as the address to join");
            }
            C(MainForm.PortSetting(" 28100 ") == 28100 && MainForm.PortSetting("1024") == 1024 && MainForm.PortSetting("65535") == 65535, "  port=28100: that port");
            C(MainForm.PortSetting("80") == 28090 && MainForm.PortSetting("70000") == 28090 && MainForm.PortSetting("abc") == 28090 && MainForm.PortSetting("-5") == 28090, "  out of 1024-65535 or not a number: 28090");
            // (a hardening of the review: port= is the port of this player's own lobby, not of a friend's)
            C(MainForm.JoinPort(false, 28100) == 28090 && MainForm.JoinPort(false, 28090) == 28090, "a join by an address without a port: 28090, whatever port= says");
            C(MainForm.JoinPort(true, 28100) == 28100 && MainForm.JoinPort(true, 28090) == 28090, "  with the old card (--dev, MPFEVER_CONNCARD=1): its « Port » field, as before");
            return ok;
        }

        /// <summary>(0.7.13, Cowboy Pilot 2026-11-09) A report never carries the game's crash dump (its memory: addresses, Steam
        /// numbers) nor the session's chat, also from another player's report; MPFEVER_REPORTDUMP=1 / MPFEVER_REPORTCHAT=1: as before.</summary>
        static bool RunReportPrivate0713()
        {
            bool ok = true;
            void C(bool c, string what) { Log.W((c ? "ok    " : "FAIL  ") + "0.7.13 report: " + what); ok &= c; }
            string oldD = Environment.GetEnvironmentVariable("MPFEVER_REPORTDUMP"), oldC = Environment.GetEnvironmentVariable("MPFEVER_REPORTCHAT");
            try
            {
                Environment.SetEnvironmentVariable("MPFEVER_REPORTDUMP", null);
                Environment.SetEnvironmentVariable("MPFEVER_REPORTCHAT", null);
                C(Reporter.Private("game/3556b1e1-f5e9-4555-a584-84da0ef85a41_0.dmp") && Reporter.Private("players/Bob/game/X.DMP"), "a crash dump is never put in");
                C(Reporter.Private("session/Host-1/chat.txt") && Reporter.Private("players/Bob/session/Client-2/chat.txt"), "  nor the session's chat");
                C(!Reporter.Private("session/Host-1/mod.log") && !Reporter.Private("game/stdout.txt") && !Reporter.Private("session/Host-1/chat_log_settings.txt"),
                    "  every other file as before");
                var tmp = Path.Combine(Path.GetTempPath(), "mpfever-selftest-private-" + Guid.NewGuid().ToString("N") + ".zip");
                byte[] other;
                using (var ms = new MemoryStream())
                {
                    using (var z = new System.IO.Compression.ZipArchive(ms, System.IO.Compression.ZipArchiveMode.Create, true))
                        foreach (var n in new[] { "game/x.dmp", "session/Client-2/chat.txt", "session/Client-2/mod.log" })
                            using (var w = new StreamWriter(z.CreateEntry(n).Open())) w.Write("89.88.206.99 hello");
                    other = ms.ToArray();
                }
                using (System.IO.Compression.ZipFile.Open(tmp, System.IO.Compression.ZipArchiveMode.Create)) { }
                Reporter.AddPlayers(tmp, new Dictionary<string, byte[]> { { "Bob", other } }, new string[0]);
                List<string> names;
                using (var z = System.IO.Compression.ZipFile.OpenRead(tmp)) names = z.Entries.Select(e => e.FullName).ToList();
                try { File.Delete(tmp); } catch { }
                C(names.Contains("players/Bob/session/Client-2/mod.log") && !names.Any(n => n.EndsWith(".dmp") || n.EndsWith("chat.txt")),
                    "another player's report (an older MPFever): its dump and chat left out (" + string.Join(",", names) + ")");
                Environment.SetEnvironmentVariable("MPFEVER_REPORTDUMP", "1");
                Environment.SetEnvironmentVariable("MPFEVER_REPORTCHAT", "1");
                C(!Reporter.Private("game/x.dmp") && !Reporter.Private("session/Host-1/chat.txt"), "MPFEVER_REPORTDUMP=1 / MPFEVER_REPORTCHAT=1: put in, as before");
            }
            finally
            {
                Environment.SetEnvironmentVariable("MPFEVER_REPORTDUMP", oldD);
                Environment.SetEnvironmentVariable("MPFEVER_REPORTCHAT", oldC);
            }
            return ok;
        }

        /// <summary>(0.7.15, #174) The crash summary a report carries in place of the dump (CrashSummary): made from a small
        /// minidump written here (one module, an access violation, the crashed thread's stack): the error, where it came as
        /// module+offset, the stack's values that point into the module from the crash up; no path, no value outside a module.</summary>
        static bool RunCrashSummary0715()
        {
            bool ok = true;
            void C(bool c, string what) { Log.W((c ? "ok    " : "FAIL  ") + "0.7.15 crash summary: " + what); ok &= c; }
            const ulong B = 0x140000000UL;
            var d = new byte[1600];
            void W32(int o, uint v) => BitConverter.GetBytes(v).CopyTo(d, o);
            void W64(int o, ulong v) => BitConverter.GetBytes(v).CopyTo(d, o);
            W32(0, 0x504D444D); W32(4, 0xA793); W32(8, 3); W32(12, 32);
            W32(32, 4); W32(36, 112); W32(40, 68);          // module list
            W32(44, 6); W32(48, 168); W32(52, 400);         // exception
            W32(56, 3); W32(60, 52); W32(64, 1300);         // thread list
            W32(68, 1); W64(72, B); W32(80, 0x5000000); W32(92, 180);
            var name = System.Text.Encoding.Unicode.GetBytes(@"C:\Users\Someone\Games\TransportFever3.exe");
            W32(180, (uint)name.Length); name.CopyTo(d, 184);
            W32(400, 7); W32(408, 0xC0000005); W64(424, B + 0x1234); W32(432, 2); W64(440, 0); W64(448, 0x10);
            W32(560, 0x4D0); W32(564, 700);
            W64(700 + 0x98, 0x1000000UL + 16); W64(700 + 0xF8, B + 0x1234);
            W32(1300, 1); W32(1304, 7); W64(1328, 0x1000000UL); W32(1336, 64); W32(1340, 1400);
            ulong[] stack = { B + 0x9999, 0, B + 0x2000, 0x12345, B + 0x3000, B, 0, B + 0x4abc };
            for (int k = 0; k < stack.Length; k++) W64(1400 + 8 * k, stack[k]);
            var s = CrashSummary.Make(d) ?? "";
            C(s.Contains("error 0xc0000005 (access violation), reading near address 0 (0x10)"), "the error, its kind (" + s.Split('\n').Skip(1).FirstOrDefault()?.Trim() + ")");
            C(s.Contains("at TransportFever3.exe+0x1234"), "  where it came, as module+offset");
            int i2 = s.IndexOf("+0x2000", StringComparison.Ordinal), i3 = s.IndexOf("+0x3000", StringComparison.Ordinal), i4 = s.IndexOf("+0x4abc", StringComparison.Ordinal);
            C(i2 > 0 && i2 < i3 && i3 < i4, "  the stack's values in the module, from the crash up");
            C(!s.Contains("9999") && !s.Contains("12345") && !s.Contains("Someone") && !s.Contains(@"C:\") && !s.Contains("+0x0\r"),
                "  nothing below the crash, outside a module, no path, no module start");
            C(CrashSummary.Make(new byte[100]) == null && CrashSummary.Make(Path.Combine(Path.GetTempPath(), "mpfever-none-" + Guid.NewGuid().ToString("N") + ".dmp")) == null,
                "not a minidump, or no file: none");
            return ok;
        }

        /// <summary>(0.7.14, the user's request of 2026-11-09) The files' details (Properties > Details) of this program and of
        /// the native module next to it: the same publisher, product and copyright (tools/mkres.py for winhttp.dll, the .csproj
        /// files for the programs). A program without them looks unknown to antivirus programs.</summary>
        static bool RunVersionInfo0714()
        {
            bool ok = true;
            void C(bool c, string what) { Log.W((c ? "ok    " : "FAIL  ") + "0.7.14 file details: " + what); ok &= c; }
            const string copy = "Copyright (C) 2026 dkdknight and the MPFever contributors. GPL-3.0-or-later";
            var exe = System.Diagnostics.FileVersionInfo.GetVersionInfo(System.Reflection.Assembly.GetExecutingAssembly().Location);
            C(exe.CompanyName == "dkdknight" && exe.ProductName == "MPFever" && exe.LegalCopyright == copy
                && (exe.FileDescription ?? "").StartsWith("MPFever launcher", StringComparison.Ordinal) && exe.OriginalFilename == "MPFever.exe",
                "MPFever.exe: dkdknight, MPFever, its description and copyright (" + exe.CompanyName + " / " + exe.FileDescription + ")");
            C(exe.ProductVersion == MainForm.Version || exe.ProductVersion == "0.1.0",
                "  MPFever.exe: the release's version (build.bat) or the plain build's (" + exe.ProductVersion + ")");
            var dll = Path.Combine(Path.GetDirectoryName(System.Reflection.Assembly.GetExecutingAssembly().Location) ?? ".", "winhttp.dll");
            if (File.Exists(dll))
            {
                var n = System.Diagnostics.FileVersionInfo.GetVersionInfo(dll);
                C(n.CompanyName == "dkdknight" && n.ProductName == "MPFever" && n.LegalCopyright == copy && n.OriginalFilename == "winhttp.dll",
                    "  winhttp.dll next to it: the same publisher and copyright (" + n.CompanyName + ")");
            }
            return ok;
        }

        /// <summary>(0.7.13) « Same platform order (test) » (the player's) is gone: off on every game, a value kept in
        /// mpfever_settings.txt goes neither to the mod nor to the game's environment. (0.7.14, the user's choice) « Other players'
        /// builds without waiting » and « Several players building without stopping », gone in 0.7.13, are the host's settings again,
        /// on by default, kept under new names (their values kept before, off then, are not read): settings.txt carries them with a
        /// value ("1" or "0"), the host's for the whole session.</summary>
        static bool RunExpOpts0713()
        {
            bool ok = true;
            void C(bool c, string what) { Log.W((c ? "ok    " : "FAIL  ") + "0.7.13/0.7.14: " + what); ok &= c; }
            var payload = Options.SessionPayload();
            var mod = Options.ModFile();
            var ml = mod.Split('\n');
            C(!Options.All.Any(o => o.Key == "MPFEVER_ORDER2") && !Options.NativeEnv().Any() && !mod.Contains("MPFEVER_ORDER2=")
                && !Options.InfoFile().Contains("MPFEVER_ORDER2\t"), "the platform order setting is gone (0.7.13)");
            foreach (var k in new[] { "MPFEVER_NOWAIT", "MPFEVER_NOSTOP" })
            {
                var o = Options.All.FirstOrDefault(x => x.Key == k);
                C(o != null && o.Session && o.DefaultOn && !o.Expert && o.OnValue == "1" && o.OffValue == "0" && o.StoreName == "opt." + k + ".0714",
                    "  " + k + ": the host's setting again, on by default, kept under a new name (0.7.14)");
                C(ml.Count(l => l.StartsWith(k + "=")) == 1 && !ml.Contains(k + "=") && payload.Contains(k + "="),
                    "  " + k + ": once in the mod's settings.txt with a value, and in the host's payload");
            }
            C(payload.Contains("MPFEVER_BUILDLEAD=") && payload.Contains("MPFEVER_NOREFUND=") && mod.Contains("MPFEVER_SMOOTH="),
                "  the other settings as before");
            return ok;
        }

        /// <summary>(0.7.13) #161/#166: a resynchronisation's savegames read with half the memory (Zstd.ReadSaveRaw: the same bytes
        /// as Zstd.DecompressFile, whatever the file), its big arrays given back once used (MainForm.FreeResyncMemory).</summary>
        static bool RunResyncSpeed0713()
        {
            bool ok = true;
            void C(bool c, string what) { Log.W((c ? "ok    " : "FAIL  ") + "0.7.13: " + what); ok &= c; }
            string dir = Path.Combine(Path.GetTempPath(), "mpfever-selftest-0713-" + Guid.NewGuid().ToString("N").Substring(0, 8));
            try
            {
                Directory.CreateDirectory(dir);
                string At(string name) => Path.Combine(dir, name);
                bool Same(byte[] a, byte[] b) => a != null && b != null && a.Length == b.Length && a.SequenceEqual(b);
                byte[] Straight(string file) { using (var s = File.OpenRead(file)) return Zstd.ReadRawFrame(s); }
                string Error(Func<byte[]> read) { try { read(); return "none"; } catch (Exception e) { return e.GetType().Name; } }

                // 1. a savegame MPFever wrote (LoadReceivedSave: WriteRawFrame) is read straight, the same bytes as DecompressFile's
                var rnd = new Random(713);
                var data = new byte[5 * 1048576 + 12345];
                rnd.NextBytes(data);
                Zstd.WriteRawFrame(At("raw.sav"), data);
                var fast = Zstd.ReadSaveRaw(At("raw.sav"));
                C(Straight(At("raw.sav")) != null && Same(fast, data) && Same(fast, Zstd.DecompressFile(At("raw.sav"))),
                    "a raw frame of 5 MB read straight: the data, as DecompressFile gives it");
                foreach (int size in new[] { 0, 1, 131072, 262144, 262145 })
                {
                    var d = new byte[size];
                    rnd.NextBytes(d);
                    Zstd.WriteRawFrame(At("size.sav"), d);
                    C(Straight(At("size.sav")) != null && Same(Zstd.ReadSaveRaw(At("size.sav")), d) && Same(Zstd.DecompressFile(At("size.sav")), d), "  " + size + " bytes");
                }

                // 2. a real zstd frame (two compressed blocks and a checksum, as the game's own savegames): decompressed as before
                var text = Encoding.ASCII.GetBytes(string.Concat(Enumerable.Range(0, 10000).Select(k => "MPFever resync " + (k % 50) + " of " + (k % 13) + "\n")));
                File.WriteAllBytes(At("zstd.sav"), Convert.FromBase64String(ZstdFrame0713));
                var dz = Zstd.DecompressFile(At("zstd.sav"));
                C(Straight(At("zstd.sav")) == null && Same(dz, text) && Same(Zstd.ReadSaveRaw(At("zstd.sav")), dz),
                    "a compressed zstd frame: not read straight, decompressed as before (" + dz.Length + " bytes)");

                // 3. look-alikes: WriteRawFrame's header with another kind of block, a frame after it, cut short, not zstd, no file
                var rle = new byte[] { 0x28, 0xB5, 0x2F, 0xFD, 0x80, 0x58, 0xE8, 0x03, 0, 0, 0, 0, 0, 0x41 };
                int v = (1000 << 3) | (1 << 1) | 1;
                rle[10] = (byte)v; rle[11] = (byte)(v >> 8); rle[12] = (byte)(v >> 16);
                File.WriteAllBytes(At("rle.sav"), rle);
                var drle = Zstd.DecompressFile(At("rle.sav"));
                C(Straight(At("rle.sav")) == null && drle.Length == 1000 && drle.All(x => x == 0x41) && Same(Zstd.ReadSaveRaw(At("rle.sav")), drle),
                    "  the same header, an RLE block: decompressed as before");
                using (var s = new MemoryStream())
                {
                    Zstd.WriteRawFrame(s, data);
                    s.Write(new byte[] { 0x50, 0x2A, 0x4D, 0x18, 4, 0, 0, 0, 1, 2, 3, 4 }, 0, 12);
                    File.WriteAllBytes(At("skip.sav"), s.ToArray());
                }
                C(Straight(At("skip.sav")) == null && Same(Zstd.ReadSaveRaw(At("skip.sav")), data), "  a raw frame, then a skippable frame: decompressed as before");
                var whole = File.ReadAllBytes(At("raw.sav"));
                var cut = new byte[whole.Length - 1000];
                Buffer.BlockCopy(whole, 0, cut, 0, cut.Length);
                File.WriteAllBytes(At("cut.sav"), cut);
                string e1 = Error(() => Zstd.ReadSaveRaw(At("cut.sav"))), e2 = Error(() => Zstd.DecompressFile(At("cut.sav")));
                C(e1 == e2 && e1 != "none", "  a raw frame cut short: the same error as DecompressFile's (" + e1 + ")");
                File.WriteAllText(At("text.sav"), "not a savegame at all, longer than a header");
                e1 = Error(() => Zstd.ReadSaveRaw(At("text.sav"))); e2 = Error(() => Zstd.DecompressFile(At("text.sav")));
                C(e1 == e2 && e1 != "none", "  not zstd: the same error (" + e1 + ")");
                e1 = Error(() => Zstd.ReadSaveRaw(At("none.sav"))); e2 = Error(() => Zstd.DecompressFile(At("none.sav")));
                C(e1 == e2 && e1 != "none", "  no file: the same error (" + e1 + ")");

                // 4. the differences applied to a base read straight rebuild the new savegame (SaveDelta.Apply checks its SHA-256)
                var baseData = new byte[3_000_000];
                for (int k = 0; k < baseData.Length; k++) baseData[k] = (byte)(k % 251 < 200 ? (k / 977) : rnd.Next(256));
                var nd = new List<byte>(baseData);
                nd.InsertRange(1_000_000, new byte[] { 9, 8, 7 });
                for (int k = 2_000_000; k < 2_000_300; k++) nd[k] ^= 0x33;
                var newData = nd.ToArray();
                Zstd.WriteRawFrame(At("base.sav"), baseData);
                var delta = SaveDelta.Make(baseData, newData);
                C(Same(SaveDelta.Apply(Zstd.ReadSaveRaw(At("base.sav")), delta), newData), "the differences applied to a base read straight: the new savegame");
            }
            catch (Exception e) { C(false, "savegame read straight: " + e.Message); }
            finally { try { Directory.Delete(dir, true); } catch { } }

            // 5. the big arrays dropped are given back to Windows (MPFEVER_RESYNCGC=0: nothing collected, as before)
            var was = Environment.GetEnvironmentVariable("MPFEVER_RESYNCGC");
            try
            {
                Environment.SetEnvironmentVariable("MPFEVER_RESYNCGC", "0");
                Garbage0713(3, 300);
                long off = MainForm.FreeResyncMemory("selftest, MPFEVER_RESYNCGC=0");
                Environment.SetEnvironmentVariable("MPFEVER_RESYNCGC", null);
                long freed = MainForm.FreeResyncMemory("selftest");
                C(off == -1, "MPFEVER_RESYNCGC=0: nothing collected, as before");
                C(freed >= 600, "3 x 300 MB dropped: given back (" + freed + " MB)");
            }
            catch (Exception e) { C(false, "memory given back: " + e.Message); }
            finally { Environment.SetEnvironmentVariable("MPFEVER_RESYNCGC", was); }
            string mem = MainForm.MemNow();
            C(mem.StartsWith("launcher ", StringComparison.Ordinal) && mem.Contains(" MB private, RAM free ") && mem.EndsWith(" MB", StringComparison.Ordinal), "the memory line: " + mem);
            return ok;
        }

        /// <summary>(RunResyncSpeed0713) count arrays of mb MB, every page written, all dropped when it returns.</summary>
        [System.Runtime.CompilerServices.MethodImpl(System.Runtime.CompilerServices.MethodImplOptions.NoInlining)]
        static long Garbage0713(int count, int mb)
        {
            var keep = new List<byte[]>();
            long sum = 0;
            for (int k = 0; k < count; k++)
            {
                var a = new byte[mb << 20];
                for (int j = 0; j < a.Length; j += 4096) a[j] = (byte)(j >> 12);
                keep.Add(a);
                sum += a[a.Length - 4096];
            }
            return sum + keep.Count;
        }

        /// <summary>(RunResyncSpeed0713) "MPFever resync {k % 50} of {k % 13}\n" for k = 0..9999 (230307 bytes), compressed by
        /// zstd 1.5 at level 3 with a checksum (python zstandard 0.25): two compressed blocks.</summary>
        const string ZstdFrame0713 =
            "KLUv/aSjgwMAFCIAJuM9FqApywEAdfFkA+IojBGy904yUVjx1AhPAC4AMABJkhxGAnEYxbFDAnEYxfGQGPGxcfFn78OJIHLESJGTmHJIQoSHhoUb"
            + "VaOiS1aqSiQQiOMwjKL4RAvgEHCQEHAIKEBoWDBQCFAwYDAQIBgIVf//nyRJkqiqalVVIYrY//8nSZJEVVWrwygSRjr8/38CcRjFMaqqWlVV//+f"
            + "JCeJqqpWVVUCcRj5//8kSZJEVVWrqiqRQBzGkURVVauqKoE4jCL+/3+SJEeiqqpVFf//nyRJjqiqalVVJYwi/v9/kiRJVFW1qqr+/z9JkiRRVdWq"
            + "qkogiv//D4dRBIL2qKLKu/8Zkg2K0EjEtDoSYEBQDMEjEAsRxPy6/f/vmMR9+vR1DmDnCDt3sXMYO6cswcrOldm5zY443DTTdkd1B+SOxR34dgzb"
            + "gdox+6awD1LLbooiPL5FwowdewKOsbsyhq4KyRVqFmILpQvtF+ogo4SLZKeo+tnVtftw2o3ZHdnt7BbG2N2em+SLnc7GrvWxu0N2esmuP5az5Tyz"
            + "O5qdvrODiUi7OBP0Pbu47NQLQ6Qf56zYcU5goxxkjAuNoa7Q5hjNjnEKLt9dmIAMyhixnnY0vzGYM1KDKLXL0Y5ml5Kd2dxtV13JSOyunpCh0KaQ"
            + "q9BsjI7lvOVkj3F/DB20e69YtrvDde8/hat3te3sCy/GGWPoZ4yGxjhtDC2O0e4Yx1x+dGG7QQZVADMBm4IZQY1BzOBNsAawllK3jGNRAINstZNp"
            + "R2aXZWevJ1+OI+5l7O5O6FFoppCp0K6QY6Fa6Fxozm5DtOv1Tea6u6ZdqUZ9yCDl7Jbskl7Jo/3TH2Mn1tftwa4m7NzFzjF23lhCKjun2TmfnQPt"
            + "zLr6Xn8yM2lXZ5fIbsPYGrZZekXsFMrj7O60469AznK1HFzuvZyJ1P17d093O3cX7vh2YNuxawdQ2lFmB8sOwKCEtWM3KwaportnlWLIIHIngOxu"
            + "Z8dUUGt3lIVsoQaXrMtHXqS7+/+7GwZx1olFQIJUyy4hKoSuUYlR7I6yo7OD0I66dkC2o90OIhfi3F3JDOlxd5fuOHcw7vjtgO3o2sHRjmYHyI4g"
            + "FEGodQ98gVQTM4Mg7k0UCO7Yk4rCLisqycEHcdtWECrlMf5AVlflB0H2OGmFB4F4+O7Hr4heQDAbMfBo7FpEnUIPKy9oxAa56lYQUcVobvEG0q4g"
            + "yH3PFRG5N1EguGNPVTqxQa61EURZvcEfiN6iIK5l1KnouPKCxq47rZJCB3GKjSDq+mO+QJoaBLnrNojM4J8Isy2cseE/D7NGnHfi74rZFudnnDBn"
            + "HW60/Wr70MatdzpfvY76uPX11uFH29c8LSvmDKjdhDnp2vkXUT6PbIY/1pnfUDP8MZ35BjTDH88Lo1ChvAXkzRpvtHiL4U0Hzw2BdDAFSgFpMAVO"
            + "gWkgNQS8JAzRCk0AAAhyAQCfgzkQAipmAk0=";

        /// <summary>(0.7.13) Issues #150/#166: the persons' digest of the checks is a diagnostic part, logged only: never a reason to
        /// reload nor to ask for the whole dump.</summary>
        static bool RunPersonDigest0713()
        {
            bool ok = true;
            void C(bool c, string what) { Log.W((c ? "ok    " : "FAIL  ") + "0.7.13: " + what); ok &= c; }
            C(!MainForm.WantsWorldDump("personsDigest"), "personsDigest is a diagnostic part (no whole dump asked for it)");
            C(MainForm.WantsWorldDump("persons") && MainForm.WantsWorldDump("script:towns") && !MainForm.WantsWorldDump("buildIds"), "  the persons' count and the towns as before, buildIds a diagnostic as before");
            C(MainForm.NotMeasured("off"), "  its \"off\" (MPFEVER_PERSONDIGEST=0) is not measured, not compared");
            return ok;
        }

        /// <summary>(0.7.13) Issues #164/#165: a direct address that let nothing of the host through is left out of the next joins.</summary>
        static bool RunDeadDirect0713()
        {
            bool ok = true;
            void C(bool c, string what) { Log.W((c ? "ok    " : "FAIL  ") + "0.7.13: " + what); ok &= c; }
            var dead = new HashSet<string>(StringComparer.OrdinalIgnoreCase) { "100.65.42.253:28090" };
            var dropped = new List<string>();
            var left = NetAddr.WithoutDead("100.65.42.253:28090,[2a02:810d:1:2::5]:28090", 28090, dead, dropped);
            C(left == "[2a02:810d:1:2::5]:28090" && dropped.Count == 1 && dropped[0] == "100.65.42.253:28090", "the dead IPv4 left out, the IPv6 kept (" + left + ")");
            C(NetAddr.WithoutDead("100.65.42.253", 28090, dead, null) == "", "  an address without its port: the default port compared");
            C(NetAddr.WithoutDead("100.65.42.253:28091,example.org:28090", 28090, dead, null) == "100.65.42.253:28091,example.org:28090", "  another port, a name: kept");
            var d6 = new HashSet<string> { "[2a02:810d:1:2::5]:28090" };
            C(NetAddr.WithoutDead("[2a02:810d:1:2::5]:28090,1.2.3.4:28090", 28090, d6, null) == "1.2.3.4:28090", "  a dead IPv6 left out");
            C(NetAddr.WithoutDead("1.2.3.4:28090", 28090, new HashSet<string>(), null) == "1.2.3.4:28090", "  nothing dead: the list as it was");
            return ok;
        }

        /// <summary>(0.7.12) Issue #159: a mod's own id is the top level's "modId", not a dependency's.</summary>
        static bool RunModIdTop0712()
        {
            bool ok = true;
            void C(bool c, string what) { Log.W((c ? "ok    " : "FAIL  ") + "0.7.12: " + what); ok &= c; }
            // (BR189's mod.json, as the game writes it: the dependencies first, in alphabetical order)
            var br189 = "{\n  \"dependencies\": [\n    {\n      \"mod\": { \"modId\": \"mw_basis\", \"revisionMin\": 1, \"revisionMax\": -1 },\n"
                + "      \"modInfo\": { \"displayName\": \"ModWerkstatt Base Mod\" }, \"loadBefore\": true, \"optional\": false\n    }\n  ],\n"
                + "  \"incompatibilities\": [ { \"mod\": { \"modId\": \"other_mod\" } } ],\n  \"modId\": \"mw_br189\",\n  \"revision\": 1\n}";
            C(Mods.TopModId(br189) == "mw_br189", "a mod that needs another one: its own id, not its dependency's (" + Mods.TopModId(br189) + ")");
            C(Mods.TopModId("{\"modId\": \"mpfever_1\"}") == "mpfever_1", "  a mod.json with its id only");
            C(Mods.TopModId("{\"cosmetic\": true, \"dependencies\": null, \"modId\": \"urbangames_campaign\", \"params\": null}") == "urbangames_campaign", "  the game's own mods");
            C(Mods.TopModId("{\"name\": \"a \\\"modId\\\": \\\"x\\\" in a text\", \"modId\": \"real_1\"}") == "real_1", "  a \"modId\" inside a text is not one");
            C(Mods.TopModId("{\"dependencies\": [ { \"mod\": { \"modId\": \"mw_basis\" } } ]}") == null, "  none at the top level: none (the folder's name is used)");
            C(Mods.TopModId("not json") == null && Mods.TopModId(null) == null, "  no mod.json text: none");
            var was = Environment.GetEnvironmentVariable("MPFEVER_MODIDTOP");
            try
            {
                Environment.SetEnvironmentVariable("MPFEVER_MODIDTOP", "0");
                C(Mods.TopModId(br189) == "mw_basis", "MPFEVER_MODIDTOP=0: the first \"modId\" of the file, as before");
            }
            finally { Environment.SetEnvironmentVariable("MPFEVER_MODIDTOP", was); }
            return ok;
        }

        /// <summary>(0.7.9) Issue #136: another copy of the mod in the game's folders, the mod's version said by the game, and the
        /// players' reports in one zip sent to the report service.</summary>
        static bool RunReport079()
        {
            bool ok = true;
            void C(bool c, string what) { Log.W((c ? "ok    " : "FAIL  ") + "0.7.9: " + what); ok &= c; }
            var root = Path.Combine(Path.GetTempPath(), "mpfever-selftest-079-" + Guid.NewGuid().ToString("N").Substring(0, 8));
            try
            {
                // (STALEMODS) the host of #136: an old MPFever unpacked into the game's mods\release folder
                var src = Path.Combine(root, "MPFever", "mod", "mpfever_1");
                void Mod(string dir, string bridge)
                {
                    Directory.CreateDirectory(Path.Combine(dir, "content"));
                    File.WriteAllText(Path.Combine(dir, "mod.json"), "{\"modId\": \"mpfever_1\"}");
                    File.WriteAllText(Path.Combine(dir, "content", "mpfever_bridge.script.lua"), bridge);
                }
                Mod(src, "-- bridge 0.7.9");
                var game = Path.Combine(root, "Transport Fever 3");
                var old = Path.Combine(game, "mods", "release", "MPFever", "mod", "mpfever_1");
                Mod(old, "-- bridge 0.7.4, older");
                var same = Path.Combine(game, "mods", "release", "mpfever_1");
                Mod(same, "-- bridge 0.7.9");
                // (a mod of its own is not looked into)
                Mod(Path.Combine(game, "mods", "some_mod_1", "res", "mpfever_1"), "x");
                File.WriteAllText(Path.Combine(game, "mods", "some_mod_1", "mod.lua"), "");
                var stale = ModCopies.Stale(game, src);
                C(stale.Count == 1 && stale[0].EndsWith(Path.Combine("MPFever", "mod", "mpfever_1"), StringComparison.OrdinalIgnoreCase),
                    "an old copy of the mod in the game's mods folder found (" + string.Join("; ", stale) + ")");
                C(!stale.Any(x => x.EndsWith(Path.Combine("release", "mpfever_1"), StringComparison.OrdinalIgnoreCase)),
                    "  a copy the same as this MPFever's (its own, under Wine or GOG): no harm, left alone");
                var staging = Path.Combine(root, "userdata", "staging_area");
                Mod(Path.Combine(staging, "mpfever_1"), "-- other");
                C(ModCopies.Stale(game, src, new[] { staging }).Count == 2, "  a player's staging_area looked at too");
                var to = ModCopies.MoveAside(old, Path.Combine(root, "MPFever", "old-mod-copies"));
                C(!Directory.Exists(old) && File.Exists(Path.Combine(to, "mod.json")) && File.ReadAllText(Path.Combine(Path.GetDirectoryName(to), "where-it-was.txt")).Contains("release"),
                    "  moved out, with where it was");
                C(ModCopies.Stale(game, src).Count == 0, "  then none left");
                // (MODVERCHECK) the version a game's mod says in its "hello"
                C(ModCopies.VersionProblem("Peter", "0.7.9", "0.7.9") == null, "the same mod version: nothing said");
                // (0.7.10, ORDER2: the hello's word on « Same platform order (test) » is gone since 0.7.13, see RunExpOpts0713)
                var vp = ModCopies.VersionProblem("Peter", null, "0.7.9");
                C(vp != null && vp.StartsWith("Peter") && vp.Contains("0.7.9"), "a mod that says no version (before 0.7.9): warned (" + vp + ")");
                var vp2 = ModCopies.VersionProblem("Jakob", "0.7.8", "0.7.9");
                C(vp2 != null && vp2.Contains("0.7.8") && vp2.Contains("0.7.9"), "  another version: warned with both");
                // (REPORTSHARE) the other players' reports in this one
                var zip = Path.Combine(root, "own.zip");
                using (var z = System.IO.Compression.ZipFile.Open(zip, System.IO.Compression.ZipArchiveMode.Create))
                using (var w = new StreamWriter(z.CreateEntry("report.txt").Open())) w.Write("Peter's report");
                var ms = new MemoryStream();
                using (var z = new System.IO.Compression.ZipArchive(ms, System.IO.Compression.ZipArchiveMode.Create, true))
                using (var w = new StreamWriter(z.CreateEntry("session/Jakob-1/mod.log").Open())) w.Write("Jakob's log");
                var others = new Dictionary<string, byte[]> { ["Jakob"] = ms.ToArray(), ["Bad/Name"] = new byte[] { 1, 2, 3 } };
                Reporter.AddPlayers(zip, others, new[] { "Jakob: report included", "Til: no answer" });
                using (var z = System.IO.Compression.ZipFile.OpenRead(zip))
                {
                    var names = z.Entries.Select(e => e.FullName).ToList();
                    C(names.Contains("report.txt") && names.Contains("players/Jakob/session/Jakob-1/mod.log"), "a player's report under players/<name>/ (" + string.Join(", ", names) + ")");
                    C(names.Contains("players/Bad_Name/report.zip"), "  a part that is not a zip kept as it came, its name made safe");
                    using (var r = new StreamReader(z.GetEntry("players.txt").Open())) C(r.ReadToEnd().Contains("Til: no answer"), "  players.txt says who did not answer");
                }
                // (0.9.13, DRIFTSHARE) the drift files of a kept check, sent when the drift is kept and stored for a report
                {
                    var cdir = Path.Combine(root, "Client-ds"); var hdir = Path.Combine(root, "Host-ds");
                    Directory.CreateDirectory(cdir); Directory.CreateDirectory(hdir);
                    File.WriteAllText(Path.Combine(cdir, "sdump_drift_c23.txt"), "t = 174733000 check 23\ntowns.x = 1\nmail somebody@example.com\n");
                    File.WriteAllText(Path.Combine(cdir, "drift_23_ops.txt"), "873711 +99368 AnimalMoveSystem.ecs 4ffa34a\n");
                    File.WriteAllText(Path.Combine(cdir, "drift_23_steps.txt"), "step 0 queue 198\n");
                    File.WriteAllText(Path.Combine(cdir, "ids_23.txt"), "99368 = ANIMAL\n");
                    File.WriteAllText(Path.Combine(cdir, "sdump_drift_c22.txt"), "another check\n");
                    File.WriteAllText(Path.Combine(cdir, "mod.log"), "drift parts check 23\n");
                    File.WriteAllText(Path.Combine(cdir, "delta_base.sav"), "a savegame");
                    C(MainForm.DriftShareWait(cdir, 23, 2), "drift share: the files of the check are waited for");
                    var dz = MainForm.DriftSharePack(cdir, 23, MainForm.DriftShareMax);
                    C(dz != null && MainForm.DriftSharePack(cdir, 99, MainForm.DriftShareMax) == null, "  packed (a check with no file: nothing)");
                    using (var z = new System.IO.Compression.ZipArchive(new MemoryStream(dz)))
                    {
                        var names = z.Entries.Select(e => e.FullName).OrderBy(x => x).ToList();
                        C(string.Join(",", names) == "drift_23_ops.txt,drift_23_steps.txt,ids_23.txt,mod_tail.log,sdump_drift_c23.txt", "  that check's files and mod.log's end only (" + string.Join(",", names) + ")");
                        using (var r = new StreamReader(z.GetEntry("sdump_drift_c23.txt").Open())) C(!r.ReadToEnd().Contains("somebody@example.com"), "  the personal data taken out as in a report");
                    }
                    var tiny = MainForm.DriftSharePack(cdir, 23, 300);
                    using (var z = new System.IO.Compression.ZipArchive(new MemoryStream(tiny)))
                        C(z.GetEntry("left.txt") != null && z.Entries.Count < 6, "  over the budget: files left out, named in left.txt");
                    C(MainForm.DriftShareStore(hdir, "Bob/..", 23, dz) == 5 && File.Exists(Path.Combine(hdir, "players_drift", Reporter.SafeName("Bob/.."), "c23", "ids_23.txt")), "  stored under players_drift/<name>/c<check>/, the name made safe");
                    var evil = new MemoryStream();
                    using (var z = new System.IO.Compression.ZipArchive(evil, System.IO.Compression.ZipArchiveMode.Create, true))
                    {
                        using (var w = new StreamWriter(z.CreateEntry("../../evil.txt").Open())) w.Write("x");
                        using (var w = new StreamWriter(z.CreateEntry("sub/drift_1_ops.txt").Open())) w.Write("x");
                        using (var w = new StreamWriter(z.CreateEntry("drift_1.exe").Open())) w.Write("x");
                        using (var w = new StreamWriter(z.CreateEntry("mod.lua").Open())) w.Write("x");
                    }
                    C(MainForm.DriftShareStore(hdir, "Eve", 1, evil.ToArray()) == 0 && !File.Exists(Path.Combine(root, "evil.txt")) && !Directory.Exists(Path.Combine(hdir, "players_drift", "Eve", "c1")),
                        "  a zip's other names (folders, .., other kinds) never written");
                    foreach (var k in new[] { 30, 41, 52, 63 }) MainForm.DriftShareStore(hdir, "Bob", k, dz);
                    var keptDirs = Directory.GetDirectories(Path.Combine(hdir, "players_drift", "Bob")).Select(Path.GetFileName).OrderBy(x => x).ToList();
                    C(string.Join(",", keptDirs) == "c30,c41,c52,c63", "  a player's first check and last three kept (" + string.Join(",", keptDirs) + ")");
                    MainForm.DriftShareStore(hdir, "Bob", 74, dz);
                    keptDirs = Directory.GetDirectories(Path.Combine(hdir, "players_drift", "Bob")).Select(Path.GetFileName).OrderBy(x => x).ToList();
                    C(string.Join(",", keptDirs) == "c30,c52,c63,c74", "    the first one stays when a fifth comes (" + string.Join(",", keptDirs) + ")");
                    var note = MainForm.DriftShareNote(true, new[] { hdir });
                    C(note != null && note.Contains("could not be asked for") && note.Contains("Bob (c30, c52, c63, c74)"), "  a report with nobody left to ask says so and names the drift files it has");
                    C(MainForm.DriftShareNote(false, new[] { hdir }) == null && MainForm.DriftShareNote(true, new[] { cdir }).Contains("No drift files"), "    nothing said in a live session; none received: said too");
                    // the host names the check every game keeps
                    int fN = int.MinValue, kR = int.MinValue;
                    var seq = new List<string>();
                    foreach (var q in new[] { new[] { 16, 1 }, new[] { 22, 2 }, new[] { 23, 2 }, new[] { 24, 2 }, new[] { 25, 3 }, new[] { 28, 3 } }) seq.Add(q[0] + MainForm.DriftKeepField(q[0], q[1], ref fN, ref kR).Replace(",[\"dkeep\"]=", ":"));
                    C(string.Join(" ", seq) == "16:1 22:1 23:0 24:0 25:1 28:1", "the host names the check to keep: the first of a run and the first after a resynchronisation (" + string.Join(" ", seq) + ")");
                    // (0.9.14: D1) never the check asked right after a reload (#697: checks 118 and 221 pushed out check 114)
                    {
                        int f2 = int.MinValue, k2 = int.MinValue;
                        var s2 = new List<string>();
                        // a drift (114 kept, 115 and 116 of the same run), the reload, its check (117), then a drift found right after
                        // it (118: the first check of that drift), a later one (131), another reload (140) and a drift (150)
                        foreach (var q in new[] { new[] { 114, 1, 0 }, new[] { 115, 1, 0 }, new[] { 116, 1, 0 }, new[] { 117, 2, 1 }, new[] { 118, 2, 0 }, new[] { 119, 2, 0 }, new[] { 131, 2, 0 }, new[] { 140, 3, 1 }, new[] { 150, 3, 0 } })
                            s2.Add(q[0] + MainForm.DriftKeepField(q[0], q[1], ref f2, ref k2, q[2] == 1).Replace(",[\"dkeep\"]=", ":"));
                        C(string.Join(" ", s2) == "114:1 115:0 116:0 117:0 118:1 119:0 131:1 140:0 150:1", "0.9.14 D1: the check right after a reload is never kept, the first check of each drift is (" + string.Join(" ", s2) + ")");
                        f2 = k2 = int.MinValue;
                        Environment.SetEnvironmentVariable("MPFEVER_DRIFTKEEPRELOAD", "1");
                        var s3 = new List<string>();
                        foreach (var q in new[] { new[] { 114, 1, 0 }, new[] { 115, 1, 0 }, new[] { 117, 2, 1 }, new[] { 118, 2, 0 } })
                            s3.Add(q[0] + MainForm.DriftKeepField(q[0], q[1], ref f2, ref k2, q[2] == 1).Replace(",[\"dkeep\"]=", ":"));
                        Environment.SetEnvironmentVariable("MPFEVER_DRIFTKEEPRELOAD", null);
                        C(string.Join(" ", s3) == "114:1 115:0 117:1 118:0", "0.9.14 D1:   MPFEVER_DRIFTKEEPRELOAD=1: kept as before (" + string.Join(" ", s3) + ")");
                    }
                    Environment.SetEnvironmentVariable("MPFEVER_DRIFTSAME", "0");
                    C(MainForm.DriftKeepField(40, 3, ref fN, ref kR) == "", "  MPFEVER_DRIFTSAME=0: nothing said");
                    Environment.SetEnvironmentVariable("MPFEVER_DRIFTSAME", null);
                }
                // (REPORTUPLOAD) the body of POST /api/report
                var b = Reporter.UploadBody("Problem (MPFever 0.7.9)", "line 1\nline \"2\"", new byte[] { (byte)'P', (byte)'K', 3, 4, 9 });
                int jl = BitConverter.ToInt32(b, 0);
                var meta = Json.Parse(System.Text.Encoding.UTF8.GetString(b, 4, jl)) as Dictionary<string, object>;
                C(meta != null && (string)meta["title"] == "Problem (MPFever 0.7.9)" && (string)meta["body"] == "line 1\nline \"2\"" && b[4 + jl] == 'P' && b.Length == 4 + jl + 5,
                    "the report's upload: length, JSON (title, body), then the zip");
                var sent = Reporter.IssueBody("r.zip", 1000, "MPFever 0.7.9", false, sent: true, players: new List<string> { "Jakob" });
                C(!sent.Contains("Drag") && sent.Contains("Jakob") && sent.Contains("### Session"), "  the issue the service opens: nothing to drag, the players named");
                var linked = Reporter.IssueBody("r.zip", 1000, "MPFever 0.7.9", false, link: "https://mpfever.knight-hd.fr/r/x.zip");
                C(linked.Contains("https://mpfever.knight-hd.fr/r/x.zip") && !linked.Contains("Drag"), "  the issue the player sends: the logs' link in it");
                C(Reporter.IssueBody("r.zip", 1000, "s", false).Contains("Drag"), "  the service out of reach: as before");
            }
            catch (Exception e) { C(false, "0.7.9 cases: " + e); }
            finally { try { Directory.Delete(root, true); } catch { } }
            return ok;
        }

        /// <summary>(0.7.7) A player's report says who plays and whether the game runs (from the host's messages: it read
        /// "Players: -; game running: no" in a running game), and the build of a game MPFever does not know (issue #135: a GOG copy,
        /// build 40393, read "unknown build").</summary>
        /// <summary>(0.9.14, #696 #697: D9) A report made with no game of this MPFever (a dedicated server stopped and started
        /// again) takes the latest session folders of the sessions folder, and an earlier session gives the players' drift files
        /// it received.</summary>
        static bool RunReportNoCurrent0914()
        {
            bool ok = true;
            void C(bool c, string what) { Log.W((c ? "ok    " : "FAIL  ") + "0.9.14 D9: " + what); ok &= c; }
            var root = Path.Combine(Path.GetTempPath(), "mpfever-selftest-d9-" + Guid.NewGuid().ToString("N").Substring(0, 8));
            try
            {
                string Mk(string name, bool log, int minutesAgo)
                {
                    var d = Path.Combine(root, name);
                    Directory.CreateDirectory(d);
                    if (log) { var f = Path.Combine(d, "mod.log"); File.WriteAllText(f, "x"); File.SetLastWriteTime(f, DateTime.Now.AddMinutes(-minutesAgo)); }
                    return d;
                }
                // (#696: the server's session, a player's game on the same PC, the new process's own folder with no game yet)
                var server = Mk("MPFeverServer-221710-3762f0", true, 5);
                var julian = Mk("Julian-221731-3147ee", true, 4);
                var third = Mk("Third-200000-cccccc", true, 50);
                Mk("Old-101010-aaaaaa", true, 60 * 30);
                var menu = Mk("MPFeverServer-230627-bbbbbb", false, 0);
                var none = Reporter.EarlierSessions(new string[0], root);
                C(none.Count == 2 && none[0] == julian && none[1] == server, "no current session: the latest two sessions that ran, newest first (" + string.Join(", ", none.Select(Path.GetFileName)) + ")");
                C(!none.Contains(menu), "  a folder with no mod.log (no game ran in it) is not one");
                var withCur = Reporter.EarlierSessions(new[] { julian }, root);
                C(withCur.Contains(server) && !withCur.Contains(julian) && withCur.Count == 2, "a current session: the folders next to it, as before (" + string.Join(", ", withCur.Select(Path.GetFileName)) + ")");
                C(Reporter.EarlierSessions(new string[0], null).Count == 0 && Reporter.EarlierSessions(new string[0], Path.Combine(root, "missing")).Count == 0, "  no sessions folder: nothing");
                Environment.SetEnvironmentVariable("MPFEVER_REPORTNOCURRENT", "0");
                C(Reporter.EarlierSessions(new string[0], root).Count == 0, "  MPFEVER_REPORTNOCURRENT=0: nothing, as before");
                Environment.SetEnvironmentVariable("MPFEVER_REPORTNOCURRENT", null);
                // the players' drift files that session received
                var c219 = Path.Combine(server, "players_drift", "patri", "c219");
                Directory.CreateDirectory(c219);
                File.WriteAllText(Path.Combine(c219, "vdump_drift_c219.txt"), "t = 19830800 check 219 vehicles 204\n");
                File.WriteAllText(Path.Combine(c219, "mod_tail.log"), "x");
                File.WriteAllText(Path.Combine(c219, "delta_base.sav"), "a savegame");
                File.WriteAllText(Path.Combine(c219, "tool.exe"), "x");
                var pd = Reporter.EarlierPlayersDrift(server).Select(x => x.Value).OrderBy(x => x).ToList();
                C(string.Join(",", pd) == "players_drift/patri/c219/mod_tail.log,players_drift/patri/c219/vdump_drift_c219.txt", "an earlier session gives the players' drift files it received, those kinds only (" + string.Join(",", pd) + ")");
                C(Reporter.EarlierPlayersDrift(julian).Count == 0, "  none received: none");
                Environment.SetEnvironmentVariable("MPFEVER_REPORTEARLIERDRIFT", "0");
                C(Reporter.EarlierPlayersDrift(server).Count == 0, "  MPFEVER_REPORTEARLIERDRIFT=0: not taken, as before");
                Environment.SetEnvironmentVariable("MPFEVER_REPORTEARLIERDRIFT", null);
                C(!none.Contains(third), "  three sessions that ran in the last hours: the two latest only");
            }
            catch (Exception e) { C(false, "exception: " + e.Message); }
            finally
            {
                Environment.SetEnvironmentVariable("MPFEVER_REPORTNOCURRENT", null);
                Environment.SetEnvironmentVariable("MPFEVER_REPORTEARLIERDRIFT", null);
                try { Directory.Delete(root, true); } catch { }
            }
            return ok;
        }

        /// <summary>(0.9.20, #723) The report of a player whose main menu has no Multiplayer card: the game's logs of GOG's and
        /// Epic's copies, and the session of a game that never came to a map.</summary>
        static bool RunReportGog0920()
        {
            bool ok = true;
            void C(bool c, string what) { Log.W((c ? "ok    " : "FAIL  ") + "0.9.20 #723: " + what); ok &= c; }
            var root = Path.Combine(Path.GetTempPath(), "mpf_selftest_gog_" + Guid.NewGuid().ToString("N").Substring(0, 8));
            try
            {
                C(Reporter.OtherStoresDump(root) == null, "no such data folder: nothing");
                var dump = Path.Combine(root, "Transport Fever 3", "crash_dump");
                Directory.CreateDirectory(dump);
                C(Reporter.OtherStoresDump(root) == dump, "GOG's and Epic's data folder in %APPDATA%: its crash_dump is read");
                Environment.SetEnvironmentVariable("MPFEVER_REPORTAPPDATA", "0");
                C(Reporter.OtherStoresDump(root) == null, "  MPFEVER_REPORTAPPDATA=0: not read, as before");
                Environment.SetEnvironmentVariable("MPFEVER_REPORTAPPDATA", null);
                var sessions = Path.Combine(root, "sessions");
                string Mk(string name, string file)
                {
                    var d = Path.Combine(sessions, name);
                    Directory.CreateDirectory(d);
                    File.WriteAllText(Path.Combine(d, file), "x");
                    return d;
                }
                var menu = Mk("Jaak-101500-aaaaaa", "native.log");
                Mk("Jaak-101600-bbbbbb", "launcher.txt");
                var got = Reporter.EarlierSessions(new string[0], sessions);
                C(got.Count == 1 && got[0] == menu, "a game that never came to a map (native.log, no mod.log) is in the report; a folder with no game's log is not (" + string.Join(", ", got.Select(Path.GetFileName)) + ")");
                Environment.SetEnvironmentVariable("MPFEVER_REPORTNATIVEONLY", "0");
                C(Reporter.EarlierSessions(new string[0], sessions).Count == 0, "  MPFEVER_REPORTNATIVEONLY=0: left out, as before");
                C(Reporter.BuildFlavor("6b226695") == "GOG", "GOG's 40464 is named");
                C(Reporter.BuildFlavor("6b22663a") == "Epic", "Epic's 40464 is named");
            }
            catch (Exception e) { C(false, "exception: " + e.Message); }
            finally
            {
                Environment.SetEnvironmentVariable("MPFEVER_REPORTAPPDATA", null);
                Environment.SetEnvironmentVariable("MPFEVER_REPORTNATIVEONLY", null);
                try { Directory.Delete(root, true); } catch { }
            }
            return ok;
        }

        /// <summary>(0.9.14, #693 #696 #697: V1) Two games' vehicle lines of a kept check compared (VehicleCheck.cs): which
        /// vehicle and which value differ, said for the log; and the decision to wait one more check, off by default.</summary>
        static bool RunVehCheck0914()
        {
            bool ok = true;
            void C(bool c, string what) { Log.W((c ? "ok    " : "FAIL  ") + "0.9.14 V1: " + what); ok &= c; }
            try
            {
                // (three lines as the mod writes them, from the file of #697's check 219)
                string head = "t = 19830800 check 219 vehicles 3\n";
                string v1 = "293797 | Strassenfahrzeug 1 | line Bus 1 | onboard 13 | state=1 stopIndex=2 userStopped=false doorsOpen=false depot=205217 | { pathPos = { edgeIndex = 6, pos01 = 0.84696769714355, pos = 47.42834854126, }, pathPos0 = nil, speed = 0, timeStanding = 30.400043487549, approachingStation = true, } #2513930126";
                string v2 = "294041 | Strassenfahrzeug 2 | line Bus Passagiere-Atl-LO-1 | onboard 14 | state=2 stopIndex=0 userStopped=false doorsOpen=true depot=259023 | { pathPos = { edgeIndex = 1, pos01 = 0.00076857930980623, pos = 0.026252746582031, }, pathPos0 = nil, speed = 0, timeStanding = 0, approachingStation = false, } #2556329781";
                string v3 = "294065 | Zug 3 | line - | onboard 0 | state=0 userStopped=true depot=77 | depot";
                string a = head + v1 + "\n" + v2 + "\n" + v3 + "\n";
                var same = MainForm.VehCompare("this game", a, "patri", a.Replace("\n", "\r\n"), 219, 5, out bool s1, out int n1);
                C(s1 && n1 == 3 && same.Count == 1 && same[0] == "drift diagnostic: vehicles of check 219, this game against patri: the 3 vehicles' lines are identical (what the part \"vehicles\" compares is alike on these two games at this check)",
                    "identical lines (other line ends): said in one line (" + string.Join(" / ", same) + ")");
                string v2b = v2.Replace("onboard 14", "onboard 15").Replace("stopIndex=0", "stopIndex=1").Replace("pos = 0.026252746582031", "pos = 0.5").Replace("speed = 0, timeStanding = 0", "speed = 1.25, timeStanding = 0").Replace("#2556329781", "#77");
                var diff = MainForm.VehCompare("this game", a, "patri", head + v1 + "\n" + v2b + "\n" + v3 + "\n", 219, 5, out bool s2, out _);
                C(!s2 && diff.Count == 2 && diff[0] == "drift diagnostic: vehicles of check 219, this game against patri: 1 of 3 vehicle(s) differ; values as this game | patri",
                    "one vehicle differs: counted (" + diff[0] + ")");
                C(diff.Count == 2 && diff[1] == "    vehicle 294041 (Strassenfahrzeug 2 | line Bus Passagiere-Atl-LO-1): on board: 14 | 15; stopIndex: 0 | 1; pathPos.pos: 0.026252746582031 | 0.5; speed: 0 | 1.25",
                    "  the vehicle and each value that differs, this game's first (" + (diff.Count > 1 ? diff[1] : "-") + ")");
                var hashOnly = MainForm.VehCompare("this game", a, "patri", a.Replace("#2513930126", "#1"), 219, 5, out bool s3, out _);
                C(!s3 && hashOnly.Count == 2 && hashOnly[1].StartsWith("    vehicle 293797 (Strassenfahrzeug 1 | line Bus 1): path: ") && hashOnly[1].Contains("#2513930126 | ") && hashOnly[1].EndsWith("#1"),
                    "  the path's hash alone differs (a value the text shows alike): both hashes said (" + (hashOnly.Count > 1 ? hashOnly[1] : "-") + ")");
                string b = head + v1 + "\n" + v3.Replace("| depot", "| { speed = 3, } #5") + "\n300001 | Neu | line - | onboard 0 | state=0 | depot\n";
                var only = MainForm.VehCompare("this game", a, "patri", b, 219, 5, out bool s4, out int n4);
                C(!s4 && n4 == 4 && only[0] == "drift diagnostic: vehicles of check 219, this game against patri: 1 of 4 vehicle(s) differ, 1 on this game only (294041), 1 on patri only (300001); values as this game | patri",
                    "a vehicle on one game only is named (" + only[0] + ")");
                C(only.Count == 2 && only[1] == "    vehicle 294065 (Zug 3 | line -): path: depot | { speed = 3, } #5", "  in a depot on one game: said (" + (only.Count > 1 ? only[1] : "-") + ")");
                var emptied = MainForm.VehCompare("this game", a, "patri", "(emptied when check 221 was kept: check 219 is over the budget of 4 kept checks)\n", 219, 5, out bool s5, out _);
                C(!s5 && emptied.Count == 1 && emptied[0].EndsWith("not compared, patri has no vehicle line of that check (a file emptied or cut)"), "a file emptied by the budget: not compared, said (" + emptied[0] + ")");
                var times = MainForm.VehCompare("this game", a, "patri", a.Replace("t = 19830800 ", "t = 19831000 "), 219, 5, out bool s7, out _);
                C(!s7 && times.Count == 1 && times[0].EndsWith("not compared, the two files were not written at the same game time (19830800 | 19831000)"),
                    "two files of different game times are not compared, and never 'identical' (" + times[0] + ")");
                MainForm.VehCompare("this game", a + "(12 more vehicle(s) not written: MPFEVER_VDUMPMAX)\n", "patri", a, 219, 5, out bool s6, out _);
                C(!s6, "  a file that does not hold every vehicle is never 'identical'");
                var many = new System.Text.StringBuilder(head); var many2 = new System.Text.StringBuilder(head);
                for (int i = 0; i < 9; i++) { many.Append(500 + i).Append(" | V | line L | onboard 0 | state=1 | depot\n"); many2.Append(500 + i).Append(" | V | line L | onboard 1 | state=1 | depot\n"); }
                var capped = MainForm.VehCompare("this game", many.ToString(), "patri", many2.ToString(), 7, 5, out _, out _);
                C(capped.Count == 7 && capped[6] == "    and 4 more vehicle(s)", "  five vehicles listed at most, the others counted");
                // the decision to wait one more check: off unless MPFEVER_VEHCHECK=wait
                var keys = new List<string> { "vehicles" };
                var others = new[] { "patri", "Julian" };
                var alike = new HashSet<string> { "patri", "Julian" };
                C(!MainForm.VehWaitDecision(false, keys, 219, -1, 5, others, alike), "the wait: never by default");
                C(MainForm.VehWaitDecision(true, keys, 219, -1, 5, others, alike), "  MPFEVER_VEHCHECK=wait: \"vehicles\" alone and every game's lines identical: one more check");
                C(!MainForm.VehWaitDecision(true, keys, 219, 219, 5, others, alike), "    once per kept check");
                C(!MainForm.VehWaitDecision(true, keys, 219, -1, 5, others, new HashSet<string> { "Julian" }), "    one game's lines differ (or were not compared): no wait");
                C(!MainForm.VehWaitDecision(true, new List<string> { "persons", "vehicles" }, 219, -1, 5, others, alike), "    another part differs too: no wait");
                C(!MainForm.VehWaitDecision(true, keys, 219, -1, 61, others, alike) && !MainForm.VehWaitDecision(true, keys, -1, -1, 5, others, alike) && !MainForm.VehWaitDecision(true, keys, 219, -1, 5, new string[0], alike),
                    "    a comparison older than a minute, none, or nobody else: no wait");
                var before = Environment.GetEnvironmentVariable("MPFEVER_VEHCHECK");
                Environment.SetEnvironmentVariable("MPFEVER_VEHCHECK", null);
                bool d1 = MainForm.VehCheckOn() && !MainForm.VehCheckWait();
                Environment.SetEnvironmentVariable("MPFEVER_VEHCHECK", "0");
                bool d2 = !MainForm.VehCheckOn() && !MainForm.VehCheckWait();
                Environment.SetEnvironmentVariable("MPFEVER_VEHCHECK", "wait");
                bool d3 = MainForm.VehCheckOn() && MainForm.VehCheckWait();
                Environment.SetEnvironmentVariable("MPFEVER_VEHCHECK", before);
                C(d1 && d2 && d3, "the switch: compared by default without the wait, MPFEVER_VEHCHECK=0 nothing, =wait both");
            }
            catch (Exception e) { C(false, "exception: " + e.Message); }
            return ok;
        }

        static bool RunReport077()
        {
            bool ok = true;
            void C(bool c, string what) { Log.W((c ? "ok    " : "FAIL  ") + "0.7.7 report: " + what); ok &= c; }
            C(MainForm.SessionStarted("{[\"started\"]=true,[\"speed\"]=4,[\"cmode\"]=\"shared\"}") == true, "the host's session message: the game runs");
            C(MainForm.SessionStarted("{[\"started\"]=false,[\"speed\"]=0}") == false, "  or not");
            C(MainForm.SessionStarted("{[\"speed\"]=0}") == null && MainForm.SessionStarted("not lua") == null, "  nothing said: unknown");
            C(MainForm.HostRunningText(1) == "yes" && MainForm.HostRunningText(0) == "no" && MainForm.HostRunningText(-1).StartsWith("?"), "  written yes / no / ?");
            C(MainForm.NotesPeer("peerclock", "Kai") && MainForm.NotesPeer("act", "Eric#3") && !MainForm.NotesPeer("session", "MPFever")
                && !MainForm.NotesPeer("chatmsg", "Kai") && !MainForm.NotesPeer("act", ""), "the players: the names the host's messages come with, not MPFever's own");
            var f = Path.Combine(Path.GetTempPath(), "mpfever-selftest-stdout-" + Guid.NewGuid().ToString("N") + ".txt");
            try
            {
                File.WriteAllText(f, "[2026-11-07 21:29:09Z - MESSAGE  - Main             - Main           ]  Application startup. Hello!\n"
                    + "[2026-11-07 21:29:09Z - MESSAGE  - Main             - Main           ]  Starting up build version: 40393, build name \"Build\"\n");
                C(Reporter.BuildInLog(f) == "40393", "the build the game's log names (a GOG copy, #135)");
                File.WriteAllText(f, "nothing here\n");
                C(Reporter.BuildInLog(f) == null && Reporter.BuildInLog(f + ".none") == null && Reporter.BuildInLog(null) == null, "  none named, or no log: none");
            }
            catch (Exception e) { C(false, "the game's log: " + e.Message); }
            finally { try { File.Delete(f); } catch { } }
            // (FAILALIKE) a build refused on every game, its builder's own too: the games did not part
            C(MainForm.FailedUid("{[\"why\"]=\"native construction refused\",[\"uid\"]=\"Host:58\"}") == "Host:58" && MainForm.FailedUid("{}") == null,
                "a failed replay's uid");
            C(MainForm.RefusedEverywhere("Host:58", new[] { "Client", "Host" }, new[] { "Host", "Client#1" }),
                "refused on every game, the builder's (the host, an AI's build) too: alike, no reload");
            C(!MainForm.RefusedEverywhere("Host:58", new[] { "Client" }, new[] { "Host", "Client#1" }),
                "  the builder's game built it (a player's own build, or its report not there yet): reloaded, as before");
            C(!MainForm.RefusedEverywhere("Bence#11:3", new[] { "Bence", "yoyo" }, new[] { "yoyo", "Bence#11", "YkeWoudstra#2" }),
                "  a game that did not say it refused: reloaded");
            C(MainForm.RefusedEverywhere("Bence#11:3", new[] { "Bence#11", "yoyo", "YkeWoudstra#2" }, new[] { "yoyo", "Bence#11", "YkeWoudstra#2" })
                && !MainForm.RefusedEverywhere("nocolon", new[] { "a" }, new[] { "a" }) && !MainForm.RefusedEverywhere("a:1", new[] { "a" }, new string[0]),
                "  a player's build refused everywhere: alike; nothing known: reloaded");
            // (BUILDWARN) another game build than the host's: a warning, never a refusal
            C(MainForm.BuildWarning(null, "6ad9ce10|40425|steam", "6ad9ce10|40425|steam") == "", "the same game build: no warning");
            var bw = MainForm.BuildWarning(null, "6ad9ce10|40425|steam", "6ab3eec7|40393|other");
            C(bw.Contains("40393") && bw.Contains("40425"), "a player on another build (a GOG copy, #135): warned with both numbers (" + bw + ")");
            var hw = MainForm.BuildWarning("Til", "6ad9ce10|40425|steam", "6ab3eec7|?|other");
            C(hw.StartsWith("Til") && hw.Contains("6ab3eec7") && hw.Contains("40425"), "  the host's view: the player named, an unknown number shown by its stamp");
            C(MainForm.BuildWarning(null, "", "6ab3eec7|40393|other") == "" && MainForm.BuildWarning("x", "6ad9ce10|40425|steam", "") == "",
                "  an older MPFever that says nothing: no warning");
            // (DLCSESSION) the savegame's DLCs some game lacks: off for the whole session
            var off = Mods.DlcOff("urbangames_deluxe_upgrade_pack", new[] { "urbangames_deluxe_upgrade_pack,urbangames_preorder_pack", "none" });
            C(off.Count == 1 && off[0] == "urbangames_deluxe_upgrade_pack", "a DLC of the savegame a player lacks: off for the session");
            C(Mods.DlcOff("urbangames_deluxe_upgrade_pack", new[] { "urbangames_deluxe_upgrade_pack", "urbangames_deluxe_upgrade_pack" }).Count == 0,
                "  every game has it: kept");
            C(Mods.DlcOff("none", new[] { "none" }).Count == 0 && Mods.DlcOff("urbangames_deluxe_upgrade_pack", new[] { "", "urbangames_deluxe_upgrade_pack" }).Count == 0,
                "  a savegame without DLC, or a list not known (an older MPFever): nothing off");
            C(Mods.DlcMinus("urbangames_deluxe_upgrade_pack,urbangames_preorder_pack", new[] { "urbangames_preorder_pack" }) == "urbangames_deluxe_upgrade_pack"
                && Mods.DlcMinus("urbangames_preorder_pack", new[] { "urbangames_preorder_pack" }) == "none", "  the session's DLCs said without those off");
            C(Mods.DlcWarning("Til", "urbangames_deluxe_upgrade_pack", "none") == "" && Mods.DlcWarning("Til", "none", "urbangames_deluxe_upgrade_pack") == "",
                "  no more 'desyncs possible' warnings: an unused DLC does nothing, a used one some player lacks is switched off");
            // (MSGZ) a big text message goes compressed and comes back as it was; a small one as text
            try
            {
                var sb = new System.Text.StringBuilder("{[\"args\"]={");
                for (int i = 0; sb.Length < 800000; i++) sb.Append("[" + i + "]={[\"comp\"]={[\"node0\"]=" + (100000 + i) + ",[\"tangent\"]={[\"x\"]=0.25,[\"y\"]=-1.5}}},");
                sb.Append("}}");
                var big = Msg.Make("act", "Knight-HD#2", sb.ToString());
                var small = Msg.Make("act", "yoyo", "{[\"fn\"]=\"makeVehicleBuyCmd\",[\"at\"]=12345}");
                var ms = new MemoryStream();
                var w = new StreamWriter(ms, new System.Text.UTF8Encoding(false));
                big.WriteTo(w); small.WriteTo(w); big.WriteTo(w); w.Flush();
                long wire = ms.Length;
                ms.Position = 0;
                var r = new NetReader(ms);
                var b1 = r.Read(); var s1 = r.Read(); var b2 = r.Read();
                C(b1 != null && b1.Kind == "act" && b1.From == "Knight-HD#2" && b1.Payload == big.Payload && b2 != null && b2.Payload == big.Payload,
                    "a big act read back exactly as sent (twice)");
                C(s1 != null && s1.Kind == "act" && s1.Payload == small.Payload, "  a small one as text, as before");
                C(wire < big.Payload.Length / 4, "  the big one compressed on the wire (" + wire + " bytes for 2 x " + big.Payload.Length + ")");
                C(ReferenceEquals(big.Zipped(), big.Zipped()), "  compressed once per message (a relay to several players reuses it)");
            }
            catch (Exception e) { C(false, "msgz: " + e.Message); }
            // (0.9.8) NetReader.ReadLine decodes a line whole in its buffer there: the same lines as before whatever the reads' sizes (a
            // line across reads, CR LF, an empty line, a UTF-8 character cut between two reads, a line longer than the buffer), a
            // line cut by the end of the stream is not one, and MaxLine still ends the connection
            try
            {
                var text = "a\r\n\nété 漢字 x\n" + new string('y', 70000) + "\r\nlast\ncut";
                var bytes = new UTF8Encoding(false).GetBytes(text);
                bool same = true;
                foreach (int chunk in new[] { 1, 3, 7, 4096, 1 << 16 })
                {
                    var rd = new NetReader(new ChunkStream(bytes, chunk));
                    var got = new List<string>();
                    string l;
                    while ((l = rd.ReadLine()) != null) got.Add(l);
                    same = same && got.Count == 5 && got[0] == "a" && got[1] == "" && got[2] == "été 漢字 x" && got[3] == new string('y', 70000) && got[4] == "last";
                }
                C(same, "NetReader.ReadLine: the same lines whatever the reads' sizes (1, 3, 7, 4096, 65536 bytes), CR LF, UTF-8 cut, a line longer than the buffer");
                bool tooLong = false;
                try { var rd = new NetReader(new ChunkStream(new UTF8Encoding(false).GetBytes("0123456789AB\n"), 1 << 16)) { MaxLine = 10 }; rd.ReadLine(); }
                catch (IOException) { tooLong = true; }
                bool tooLongParts = false;
                try { var rd = new NetReader(new ChunkStream(new UTF8Encoding(false).GetBytes("0123456789AB\n"), 4)) { MaxLine = 10 }; rd.ReadLine(); }
                catch (IOException) { tooLongParts = true; }
                C(tooLong && tooLongParts, "  a line longer than MaxLine ends the connection, whole in the buffer or across reads");
            }
            catch (Exception e) { C(false, "readline: " + e.Message); }
            // (0.9.8) the key a kept join password goes under: the first address of what was typed, the host in lower case (IPv6 in
            // brackets), its port or the default one; the multiplayer page's pwKey (tests/test_joinpw098.py) gives the same
            C(JoinPasswords.Key("1.2.3.4", 28090) == "1.2.3.4:28090" && JoinPasswords.Key("Example.com:28091", 28090) == "example.com:28091"
                && JoinPasswords.Key("[2a02::1]:28092", 28090) == "[2a02::1]:28092" && JoinPasswords.Key("2a02::1", 28090) == "[2a02::1]:28090"
                && JoinPasswords.Key("a.b:1 , c.d", 28090) == "a.b:1" && JoinPasswords.Key("", 28090) == null,
                "join passwords: the key of an address (the first one, lower case, IPv6 in brackets, the default port)");
            // (HOSTAUTOSAVE) the session's autosave: two names in turn, never the savegame the player started from
            C(MainForm.HostAutosaveName("Game Knight 6", 1) == "autosave_Game Knight 6_MPFever 1" && MainForm.HostAutosaveName("Game Knight 6", 2) == "autosave_Game Knight 6_MPFever 2"
                && MainForm.HostAutosaveName("Game Knight 6", 3) == "autosave_Game Knight 6_MPFever 1" && MainForm.HostAutosaveName("", 1) == "autosave_MPFever_MPFever 1",
                "session autosave: two names in turn, the savegame played never written");
            {
                var was = Environment.GetEnvironmentVariable("MPFEVER_HOSTAUTOSAVE");
                try
                {
                    Environment.SetEnvironmentVariable("MPFEVER_HOSTAUTOSAVE", "15"); bool a = MainForm.HostAutosaveMinutes(false) == 15 && MainForm.HostAutosaveMinutes(true) == 15;
                    Environment.SetEnvironmentVariable("MPFEVER_HOSTAUTOSAVE", "0"); bool b = MainForm.HostAutosaveMinutes(false) == 0;
                    Environment.SetEnvironmentVariable("MPFEVER_HOSTAUTOSAVE", null); bool c = MainForm.HostAutosaveMinutes(true) == 0 && MainForm.HostAutosaveMinutes(false) >= 0;
                    C(a && b && c, "  MPFEVER_HOSTAUTOSAVE=<minutes> (0: off); none in the autotests unless asked; else the game's option");
                }
                finally { Environment.SetEnvironmentVariable("MPFEVER_HOSTAUTOSAVE", was); }
            }
            // (MODLOCALFIRST) a mod installed twice: the local copy the game runs is named in the "other version" message
            C(Mods.DiffersName("Industry Evolution", null) == "Industry Evolution", "a mod of another version: its name");
            C(Mods.DiffersName("Industry Evolution", @"E:\Steam\userdata\1\3493540\local\mods\spy_industry_evolution").Contains(@"local\mods\spy_industry_evolution"),
                "  installed twice: the local copy that replaces the Mod Hub's named");
            // (SDUMPAFTER) the check after a difference of the simulation: the whole dump on every game
            C(MainForm.WantsWorldDump("vehicles") && MainForm.WantsWorldDump("script:towns") && MainForm.WantsWorldDump("edges"),
                "a difference of the simulation: the next check's dump whole");
            C(!MainForm.WantsWorldDump("money") && !MainForm.WantsWorldDump("names") && !MainForm.WantsWorldDump("buildIds") && !MainForm.WantsWorldDump(""),
                "  not for money, names or a diagnostic part");
            return ok;
        }

        /// <summary>(0.7.6) The user's server, 2026-11-07 20:02-20:10: a player gone during a resynchronisation is found in its
        /// wait under any of its connections' names (RESYNCLEFTNAME); a player who joins during a resynchronisation gets the game
        /// being sent (JOINMIDRESYNC); a stop or a restart cuts a resynchronisation short (STOPRESYNC).</summary>
        static bool RunServer076()
        {
            bool ok = true;
            void C(bool c, string what) { Log.W((c ? "ok    " : "FAIL  ") + "0.7.6 server: " + what); ok &= c; }
            var w = new HashSet<string> { "Knight-HD#2", "chris#10" };
            C(MainForm.WaitedFor(w, "chris#12", false), "chris#12 gone: the wait for chris#10 is his (the same player)");
            C(!MainForm.WaitedFor(w, "chris#12", true), "  MPFEVER_RESYNCLEFTNAME=0: this name only, as before (not found)");
            C(MainForm.WaitedFor(w, "chris#10", true) && MainForm.WaitedFor(w, "chris#10", false), "  its own name: found both ways");
            C(!MainForm.WaitedFor(w, "chrisB#4", false) && !MainForm.WaitedFor(new HashSet<string>(), "chris#12", false), "  another player, or nobody waited for: no");
            // (then the 20 s wait drops chris#10 once no connection of chris is there: DropDeparted, 0.7.4)
            C(MainForm.DropDeparted(w, "chris#12", new[] { "Knight-HD#2" }) == 1 && !w.Contains("chris#10"), "  chris gone for good: chris#10 no longer waited for");
            C(MainForm.JoinDuringResync(false, true, false, 3, 0, false) == "pending", "join, no resynchronisation: one of its own, as before");
            C(MainForm.JoinDuringResync(true, false, false, 0, 0, false) == "pending", "join before the game is saved: as before");
            C(MainForm.JoinDuringResync(true, true, true, 3, 2, false) == "send", "join while the game is being sent: it gets it too");
            C(MainForm.JoinDuringResync(true, true, true, 3, 3, false) == "pending", "join once the wait is over: a resynchronisation of its own afterwards");
            C(MainForm.JoinDuringResync(true, true, false, 3, 2, false) == "pending", "join after the sending: one of its own afterwards");
            C(MainForm.JoinDuringResync(true, true, true, 3, 2, true) == "none", "MPFEVER_JOINMIDRESYNC=0: nothing, as before");
            // (0.9.2, #440) a player who joined before the game was saved, then listed by that resynchronisation: no second one
            var jp = new HashSet<string> { "Andy#3" };
            C(MainForm.JoinOnce(true, jp, new[] { "berni1212#1", "Andy#3" }) && jp.Count == 0, "#440: the joiner listed by the resynchronisation under way gets it, no second one");
            jp = new HashSet<string> { "Andy#3", "Bob#4" };
            C(!MainForm.JoinOnce(true, jp, new[] { "Andy#3" }) && jp.SetEquals(new[] { "Bob#4" }), "  another joiner not listed (still reviewing): still a resynchronisation for them after");
            C(!MainForm.JoinOnce(false, new HashSet<string> { "Andy#3" }, new[] { "Andy#3" }) && !MainForm.JoinOnce(true, new HashSet<string>(), new[] { "Andy#3" }),
              "  nothing pending, or pending without a name: as before");
            // (0.9.4, #449, HOSTSILENT) the host's silence cut on the timeline of yoyo's session: the differences sent to Bence over
            // Steam from 16:26:50 to 16:27:06, Bence's last word reaching the host at about 16:26:55, the cut at 16:27:11
            long At449(int s) => new DateTime(2026, 11, 20, 16, 26, 0, DateTimeKind.Utc).AddSeconds(s).Ticks;
            long recv449 = At449(55), sent449 = At449(66);
            C(Relay.SilenceSeconds(At449(71), recv449, sent449, false) > Relay.SilenceLimit(true, false, false),
                "#449, MPFEVER_HOSTSILENT=0 (the bug): Bence cut at 16:27:11, 16 s after his last word, 5 s after the sending");
            C(Relay.SilenceSeconds(At449(71), recv449, sent449, true) <= Relay.SilenceLimit(true, false, true),
                "#449 now: not cut at 16:27:11 (5 s after the sending, 40 s allowed through Steam)");
            C(Relay.SilenceSeconds(At449(64), recv449, 0, true) <= Relay.SilenceLimit(true, true, true),
                "  nor during the sending, before it ends");
            C(Relay.SilenceSeconds(At449(66 + 41), recv449, sent449, true) > Relay.SilenceLimit(true, false, true),
                "  a player who stays silent is still cut, 41 s after the sending");
            C(Relay.SilenceLimit(false, false, true) == 15 && Relay.SilenceLimit(false, false, false) == 15
                && Relay.SilenceSeconds(At449(72), At449(56), At449(66), false) == 16,
                "  a direct connection: 15 s, as before; switched off, the sending's end is not counted");
            C(Relay.SilenceLimit(true, true, true) == Relay.SendingSilence && Relay.SilenceLimit(false, true, true) == Relay.SendingSilence,
                "  during a sending: cut only after " + Relay.SendingSilence + " s of silence (a sending that hangs still ends)");
            C(MainForm.StopCutsResync(true, false) && !MainForm.StopCutsResync(false, false) && !MainForm.StopCutsResync(true, true),
                "a stop or restart cuts a resynchronisation short (MPFEVER_STOPRESYNC=0: not)");
            // (MODIOROOT) the folders mod.io keeps the Mod Hub mods in, as its settings move them
            var dir = Path.Combine(Path.GetTempPath(), "mpfever-selftest-modio-" + Guid.NewGuid().ToString("N"));
            try
            {
                var lad = Path.Combine(dir, "local");
                Directory.CreateDirectory(Path.Combine(lad, "mod.io", "10640", "u2"));
                Directory.CreateDirectory(Path.Combine(lad, "mod.io", "10640", "u1"));
                File.WriteAllText(Path.Combine(lad, "mod.io", "10640", "u1", "user.json"), "{\"OAuth\":{\"token\":\"secret\"},\"RootLocalStoragePath\":\"E:\\\\Games\\\\modio\"}");
                File.WriteAllText(Path.Combine(lad, "mod.io", "10640", "u2", "user.json"), "{\"RootLocalStoragePath\":\"\"}");
                File.WriteAllText(Path.Combine(lad, "mod.io", "globalsettings.json"), "{ \"RootLocalStoragePath\" : \"D:/mods/modio\" }");
                var got = Mods.ModioStorages(lad, @"C:\Users\Public", false);
                C(got.Count == 3 && got[0] == @"E:\Games\modio" && got[1] == "D:/mods/modio" && got[2] == @"C:\Users\Public\mod.io",
                    "mod.io: a user's folder, then mod.io's settings, then the default (" + string.Join(" | ", got) + ")");
                File.WriteAllText(Path.Combine(lad, "mod.io", "globalsettings.json"), "{\"RootLocalStoragePath\":\"relative\\\\x\"}");
                File.Delete(Path.Combine(lad, "mod.io", "10640", "u1", "user.json"));
                got = Mods.ModioStorages(lad, @"C:\Users\Public", false);
                C(got.Count == 1 && got[0] == @"C:\Users\Public\mod.io", "mod.io: an empty or relative folder moves nothing (" + string.Join(" | ", got) + ")");
                File.WriteAllText(Path.Combine(lad, "mod.io", "globalsettings.json"), "{\"RootLocalStoragePath\":\"C:\\\\Users\\\\Public\\\\mod.io\\\\\"}");
                got = Mods.ModioStorages(lad, @"C:\Users\Public", false);
                C(got.Count == 1, "mod.io: the default named again: once");
                got = Mods.ModioStorages(Path.Combine(dir, "nothing"), @"C:\Users\Public", false);
                C(got.Count == 1 && got[0] == @"C:\Users\Public\mod.io", "mod.io: no settings: the default");
                File.WriteAllText(Path.Combine(lad, "mod.io", "globalsettings.json"), "{\"RootLocalStoragePath\":\"D:\\\\m\"}");
                got = Mods.ModioStorages(lad, @"C:\Users\Public", true);
                C(got.Count == 1 && got[0] == @"C:\Users\Public\mod.io", "mod.io: MPFEVER_MODIOROOT=0, the default only, as before");
            }
            catch (Exception e) { C(false, "mod.io: " + e.Message); }
            finally { try { Directory.Delete(dir, true); } catch { } }
            return ok;
        }

        /// <summary>(0.8.6, #280) A mod whose resources are at its own root, without a content/ folder ("Canadian Names":
        /// names/canada_wp/canada_wp.names.lua), is not an interface mod: the game loads them. MPFEVER_MODROOTFILES=0: as before.</summary>
        /// <summary>(0.8.16) Every game's native fixes compared with the host's (MainForm.NativeFxProblem).</summary>
        static bool RunNativeFx0816()
        {
            bool ok = true;
            void Check(bool cond, string what) { Log.W((cond ? "  ok    " : "  FAIL  ") + "0.8.16 native fixes: " + what); ok &= cond; }
            Check(MainForm.NativeFxProblem("Bob", "wear;sharedmaint;", "sharedmaint;wear;") == null, "the same fixes in another order: nothing said");
            var t = MainForm.NativeFxProblem("Bob", "wear;", "wear;sharedmaint;tick epochs;") ?? "";
            Check(t.Contains("Bob") && t.Contains("sharedmaint") && t.Contains("tick epochs"), "the fixes a player's game lacks are named: " + t);
            var t2 = MainForm.NativeFxProblem("Bob", "wear;sharedmaint;", "wear;") ?? "";
            Check(t2.Contains("sharedmaint"), "and those it has on top");
            Check(MainForm.NativeFxProblem("Bob", null, "wear;") == null && MainForm.NativeFxProblem("Bob", "wear;", null) == null, "an older mod (no list): nothing said");
            var t3 = MainForm.NativeOldProblem("Cowboy", null) ?? "";
            Check(t3.Contains("Cowboy") && t3.Length > 40, "an old native module named: " + t3);
            return ok;
        }

        /// <summary>(0.8.17, #395) A resynchronisation's pause asked while the session stands stays where the games stand.</summary>
        /// <summary>(0.8.17, perf) The checks' interval grows with their cost on the slowest game (MainForm.HashInterval).</summary>
        static bool RunHashAdapt0817()
        {
            bool ok = true;
            void C(bool c, string what) { Log.W((c ? "  ok    " : "  FAIL  ") + "0.8.17 checks' interval: " + what); ok &= c; }
            var andy = new[] { 0.41, 0.38, 0.45, 0.40, 0.36, 0.43, 0.39 };
            C(MainForm.HashInterval(andy, false, "0") == 10, "MPFEVER_HASHADAPT=0: every 10 s on Andy's map (0.4 s a check: 4 % of the time, the slowdown)");
            double a = MainForm.HashInterval(andy, false, null);
            C(a > 15.5 && a < 16.5, "now: Andy's map every " + a.ToString("0.0") + " s (2.5 % of the time)");
            C(MainForm.HashInterval(new[] { 1.2, 1.5, 0.9, 1.1, 1.3, 1.0, 1.2 }, false, null) == 20, "Bence's map (1.2 s a check): 20 s at most (the host's money values go with each check)");
            C(MainForm.HashInterval(new[] { 0.21, 0.23, 0.20 }, false, null) == 10, "a small map (0.2 s): 10 s as before");
            C(MainForm.HashInterval(andy, true, null) == 10, "games apart: the next check at 10 s as before");
            C(MainForm.HashInterval(new double[0], false, null) == 10 && MainForm.HashInterval(new[] { 0.0, 0.0 }, false, null) == 10, "no cost known (the paused checks send 0): 10 s");
            C(MainForm.HashInterval(new[] { double.NaN, 0.3 }, false, null) == 12, "a cost that is not a number left out");
            return ok;
        }

        /// <summary>(0.9.0, #150) A speed changed while the session runs takes effect at a common step, a multiple of 4 steps
        /// (800 ms of game time) at or past the future stamp; at once from a pause, with the switch off, or for the same speed.</summary>
        static bool RunSpeedAt090()
        {
            bool ok = true;
            void C(bool c, string what) { Log.W((c ? "  ok    " : "  FAIL  ") + "0.9.0 speed at a common step: " + what); ok &= c; }
            C(MainForm.SpeedChangeStep(true, 2, 4, null, 12209200) == 12209600, "x2 -> x4 running: at 12209600 (the multiple of 800 at or past 12209200)");
            C(MainForm.SpeedChangeStep(true, 4, 1, null, 12209600) == 12209600, "  a stamp already at a multiple: itself");
            C(MainForm.SpeedChangeStep(true, 2, 4, 12208000, 12209200) == null, "from a pause: at once (every game stands at the pause's step)");
            C(MainForm.SpeedChangeStep(true, 0, 4, null, 12209200) == null, "from speed 0 (the start): at once");
            C(MainForm.SpeedChangeStep(true, 4, 4, null, 12209200) == null, "the same speed: nothing to change");
            C(MainForm.SpeedChangeStep(false, 2, 4, null, 12209200) == null, "MPFEVER_SPEEDAT=0: at once, as before");
            return ok;
        }

        static bool RunPauseStanding0817()
        {
            bool ok = true;
            void C(bool c, string what) { Log.W((c ? "  ok    " : "  FAIL  ") + "0.8.17 pause while standing: " + what); ok &= c; }
            C(MainForm.PauseStamp(12209200, 12208000, 0, 12208000, false) == 12209200, "MPFEVER_PAUSESTANDING=0: the future stamp no standing game reaches (the bug of #395)");
            C(MainForm.PauseStamp(12209200, 12208000, 0, 12208000, true) == 12208000, "now: the session standing at 12208000 pauses there, the resynchronisation goes on");
            C(MainForm.PauseStamp(12209200, 12208000, 0, 12208400, true) == 12208000, "  a game a step further: still the pause, every game at or past it");
            C(MainForm.PauseStamp(12209200, 12208000, 4, 12208000, true) == 12209200, "a running session: the future stamp, as before");
            C(MainForm.PauseStamp(12209200, null, 0, 12208000, true) == 12209200, "no pause yet: the future stamp, as before");
            return ok;
        }

        /// <summary>(0.8.17, #407) Two builds of the same number: the warning names each one's executable.</summary>
        static bool RunBuildStamp0817()
        {
            bool ok = true;
            void C(bool c, string what) { Log.W((c ? "  ok    " : "  FAIL  ") + "0.8.17 build warning: " + what); ok &= c; }
            var kept = Environment.GetEnvironmentVariable("MPFEVER_BUILDSTAMP");
            try
            {
                Environment.SetEnvironmentVariable("MPFEVER_BUILDSTAMP", null);
                var w = MainForm.BuildWarning("Eric", "6ad9e27e|40425|other", "6ad9ce10|40425|other");
                C(w.Contains("GOG") && (w.Contains("Steam's executable, outside Steam") || w.Contains("exécutable de Steam, hors de Steam")), "Til (GOG) and Eric (Steam's executable outside Steam) told apart: " + w);
                C(MainForm.BuildWarning("Eric", "6ad9e27e|40425|other", "6ad9e27e|40425|other") == "", "two GOG copies of 40425: no warning");
                var w2 = MainForm.BuildWarning("Bob", "6ad9ce10|40425|steam", "6ad0e4e5|40423|steam");
                C(w2.Contains("40423") && w2.Contains("40425") && !w2.Contains("GOG"), "two numbers: as before (" + w2 + ")");
                C(Reporter.BuildFlavor("6ad9e27e") == "GOG" && Reporter.BuildFlavor("6ad9ce10") == "Steam" && Reporter.BuildFlavor("12345678") == null, "the known executables");
                Environment.SetEnvironmentVariable("MPFEVER_BUILDSTAMP", "0");
                var w3 = MainForm.BuildWarning("Eric", "6ad9e27e|40425|other", "6ad9ce10|40425|other");
                C(!w3.Contains("GOG"), "MPFEVER_BUILDSTAMP=0: the same words for both, as before (the confusion of #407)");
            }
            catch (Exception e) { C(false, e.Message); }
            finally { Environment.SetEnvironmentVariable("MPFEVER_BUILDSTAMP", kept); }
            return ok;
        }

        /// <summary>(0.8.17, #401) The mod is copied beside the mods folder, then put in place; a copy that fails leaves the old one
        /// whole (MPFEVER_SAFEINSTALL=0: deleted first, as before: nothing left).</summary>
        static bool RunSafeInstall0817()
        {
            bool ok = true;
            void C(bool c, string what) { Log.W((c ? "  ok    " : "  FAIL  ") + "0.8.17 mod installation: " + what); ok &= c; }
            var dir = Path.Combine(Path.GetTempPath(), "mpfever-selftest-install-" + Guid.NewGuid().ToString("N"));
            var kept = Environment.GetEnvironmentVariable("MPFEVER_SAFEINSTALL");
            try
            {
                Environment.SetEnvironmentVariable("MPFEVER_SAFEINSTALL", null);
                var src = Path.Combine(dir, "src"); var dst = Path.Combine(dir, "local", "mods", "mpfever_1"); var tmp = Path.Combine(dir, "local", "mpfever_1.install");
                Directory.CreateDirectory(Path.Combine(src, "content")); Directory.CreateDirectory(dst);
                File.WriteAllText(Path.Combine(src, "mod.json"), "new"); File.WriteAllText(Path.Combine(src, "content", "a.lua"), "new");
                File.WriteAllText(Path.Combine(dst, "mod.json"), "old"); File.WriteAllText(Path.Combine(dst, "gone.lua"), "old");
                GameInstall.InstallCopy(src, dst, tmp);
                C(File.ReadAllText(Path.Combine(dst, "mod.json")) == "new" && File.Exists(Path.Combine(dst, "content", "a.lua")), "the new copy in place");
                C(!File.Exists(Path.Combine(dst, "gone.lua")), "a mirror: a file taken out of the mod is gone");
                C(!Directory.Exists(tmp) && !Directory.Exists(tmp + ".old"), "no folder left beside it");
                File.WriteAllText(Path.Combine(dst, "mod.json"), "old");
                bool threw = false;
                try { GameInstall.InstallCopy(Path.Combine(dir, "missing"), dst, tmp); } catch { threw = true; }
                C(threw && File.ReadAllText(Path.Combine(dst, "mod.json")) == "old", "a copy that fails (a full disk): the old copy kept whole, the error said");
                C(!Directory.Exists(tmp), "  and no half copy left");
                Environment.SetEnvironmentVariable("MPFEVER_SAFEINSTALL", "0");
                threw = false;
                try { GameInstall.InstallCopy(Path.Combine(dir, "missing"), dst, tmp); } catch { threw = true; }
                C(threw && !File.Exists(Path.Combine(dst, "mod.json")), "MPFEVER_SAFEINSTALL=0: the old copy deleted first, nothing whole left (the bug)");
                // ((0.9.8, #538) an account's local folder without its mods folder: the copy goes in all the same)
                Environment.SetEnvironmentVariable("MPFEVER_SAFEINSTALL", null);
                var local2 = Path.Combine(dir, "local2");
                Directory.CreateDirectory(local2);
                var dst2 = Path.Combine(local2, "mods", "mpfever_1");
                bool failed2 = false;
                try { GameInstall.InstallCopy(src, dst2, Path.Combine(local2, "mpfever_1.install")); } catch { failed2 = true; }
                C(!failed2 && File.ReadAllText(Path.Combine(dst2, "mod.json")) == "new", "a local folder without a mods folder (#538): the mods folder made, the copy in place");
            }
            catch (Exception e) { C(false, e.Message); }
            finally { Environment.SetEnvironmentVariable("MPFEVER_SAFEINSTALL", kept); try { Directory.Delete(dir, true); } catch { } }
            return ok;
        }

        /// <summary>(0.8.17, #400) A refused action's reports are waited for until every silent game's clock is 20 steps past its
        /// time (20 s at most), not 5 s: Bence's second sale, refused alike, its third report 6.5 s after the first.</summary>
        static bool RunFailClock0817()
        {
            bool ok = true;
            void C(bool c, string what) { Log.W((c ? "  ok    " : "  FAIL  ") + "0.8.17 refused everywhere: " + what); ok &= c; }
            C(MainForm.FailedAt("{[\"uid\"]=\"Bence#6:6\",[\"why\"]=\"DESYNC unresolved\",[\"at\"]=32718200}") == 32718200, "the action's time read from the report");
            C(MainForm.FailedAt("{[\"uid\"]=\"Bence#6:6\",[\"why\"]=\"x\"}") == null, "an older version's report: no time (5 s as before)");
            var players = new[] { "yoyo", "Bence#6", "YkeWoudstra#2" };
            var who = new List<string> { "Bence#6", "yoyo" };
            var ct = new Dictionary<string, long>(StringComparer.OrdinalIgnoreCase) { ["yoyo"] = 32718200 + 6000, ["Bence"] = 32718200 + 200, ["YkeWoudstra"] = 32716000 };
            C(!MainForm.FailWaitDecided(32718200, who, players, ct, MainForm.FailClockSlack), "YkeWoudstra 11 steps behind the action and silent: still waited for (it reported 6.5 s later)");
            ct["YkeWoudstra"] = 32718200 + 1400;
            C(!MainForm.FailWaitDecided(32718200, who, players, ct, MainForm.FailClockSlack), "7 steps past it: still waited for");
            ct["YkeWoudstra"] = 32718200 + 1600;
            C(MainForm.FailWaitDecided(32718200, who, players, ct, MainForm.FailClockSlack), "8 steps past it and silent: it built it, the games differ (no longer waited for)");
            ct.Remove("YkeWoudstra");
            C(!MainForm.FailWaitDecided(32718200, who, players, ct, MainForm.FailClockSlack), "no clock of a silent game yet: waited for");
            C(1.5 + MainForm.FailWaitClockTicks * 0.25 >= 20.0 - 1e-9 && 1.5 + MainForm.FailWaitClockTicks * 0.25 <= 20.5, "20 s at most in all");
            return ok;
        }

        /// <summary>(0.9.6, #471) A host's mod whose things its world uses (models, a train's configuration) is never left out of a
        /// player's game, even taken for personal by hand; an interface mod still may be; a host before 0.9.6 (no "res" field): kinds
        /// assets and load count; MPFEVER_PERSONALMODELS=0 as before.</summary>
        /// <summary>(0.9.8, #557) A mod of the host's game installed while the player's game ran (the join review's Mod Hub) makes
        /// MPFever restart the game before the host's game is loaded: JanBl's game stopped on a mod's rendering program that a game
        /// started before the mod was there does not have ("ProgramManager: Couldn't find program", just_more_weather_1).</summary>
        static bool RunNewModRestart098()
        {
            bool ok = true;
            void Check(bool cond, string what) { Log.W((cond ? "  ok    " : "  FAIL  ") + "0.9.8 mods installed while the game ran: " + what); ok &= cond; }
            var root = Path.Combine(Path.GetTempPath(), "mpfever-selftest-newmods-" + Guid.NewGuid().ToString("N"));
            var kept = Environment.GetEnvironmentVariable("MPFEVER_NEWMODRESTART");
            try
            {
                Environment.SetEnvironmentVariable("MPFEVER_NEWMODRESTART", null);
                string Mod(string id)
                {
                    var d = Path.Combine(root, id);
                    Directory.CreateDirectory(d);
                    File.WriteAllText(Path.Combine(d, "mod.json"), "{\"modId\":\"" + id + "\"}");
                    return d;
                }
                // the game starts with one of the host's mods; the review's Mod Hub then installs the weather mod
                Mods.TestDirs = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase) { ["selftest_rail"] = Mod("selftest_rail") };
                Mods.Rescan();
                Mods.NoteLaunch();
                Mods.TestDirs["selftest_weather"] = Mod("selftest_weather");
                Mods.Rescan();
                var host = "selftest_rail|Rail Pack|mod.io||assets||1|1|1;;selftest_weather|Just More Weather|mod.io||assets||2|1|1";
                var c = Mods.Compare(host, false);
                var view = c.View.Split(new[] { ";;" }, StringSplitOptions.None).Select(r => r.Split('|')).ToList();
                Check(view.First(r => r[0] == "selftest_weather")[5] == "restartnew", "the mod installed after the start: \"restartnew\" for the menu");
                Check(view.First(r => r[0] == "selftest_rail")[5] != "restartnew", "  the one found at the start: as before");
                Check(c.Restart.Count == 1 && c.Restart[0] == "Just More Weather" && c.Missing.Count == 0, "  listed to restart for, not missing");
                Check(MainForm.NewModsAction(c, true) == "restart", "  nothing else to fix: MPFever restarts the game and joins again");
                c.Missing.Add("Dark UI");
                Check(MainForm.NewModsAction(c, true) == "", "  another mod still missing: no restart yet (the Mod Hub still downloads it)");
                Check(MainForm.NewModsAction(Mods.Compare(host, false), false) == "", "  switched off: no restart");
                // the game started again: it found both
                Mods.NoteLaunch();
                Check(Mods.Compare(host, false).Restart.Count == 0, "the game started again: nothing to restart for");
                // MPFEVER_NEWMODRESTART=0: not looked at (the bug: the host's game loaded at once)
                Mods.TestDirs.Remove("selftest_weather"); Mods.Rescan(); Mods.NoteLaunch();
                Mods.TestDirs["selftest_weather"] = Mod("selftest_weather2"); Mods.Rescan();
                Environment.SetEnvironmentVariable("MPFEVER_NEWMODRESTART", "0");
                var off = Mods.Compare(host, false);
                Check(off.Restart.Count == 0 && !off.View.Contains("restartnew"), "MPFEVER_NEWMODRESTART=0: the host's game would be loaded at once (the bug)");
            }
            catch (Exception e) { Check(false, "exception " + e.Message); }
            finally
            {
                Environment.SetEnvironmentVariable("MPFEVER_NEWMODRESTART", kept);
                Mods.TestDirs = null;
                Mods.Rescan();
                Mods.NoteLaunch();
                try { Directory.Delete(root, true); } catch { }
            }
            return ok;
        }

        /// <summary>(0.9.18, #683) What is looked at right before the game is started: LaunchGuard's two decisions.</summary>
        static bool RunLaunchGuard0918()
        {
            bool ok = true;
            void Check(bool cond, string what) { Log.W((cond ? "  ok    " : "  FAIL  ") + "0.9.18 start of the game (#683): " + what); ok &= cond; }
            Check(LaunchGuard.StartSteamFirst("Steam", false, false, null), "Steam's copy, Steam not running: Steam first");
            Check(!LaunchGuard.StartSteamFirst("Steam", true, false, null), "  Steam running: the game at once");
            Check(!LaunchGuard.StartSteamFirst("GOG", false, false, null) && !LaunchGuard.StartSteamFirst("Epic", false, false, null) && !LaunchGuard.StartSteamFirst("", false, false, null),
                "  another store's copy: Steam is not started");
            Check(!LaunchGuard.StartSteamFirst("Steam", false, true, null), "  under Wine or Proton, where Steam is not seen: the game at once");
            Check(!LaunchGuard.StartSteamFirst("Steam", false, false, "0"), "  MPFEVER_STEAMFIRST=0: as before");
            Check(LaunchGuard.AskFirst(1, null) && !LaunchGuard.AskFirst(0, null), "a game already running is said, none is not");
            Check(!LaunchGuard.AskFirst(1, "0"), "  MPFEVER_ONEGAME=0: as before");
            return ok;
        }

        static bool RunPersonalModels096()
        {
            bool ok = true;
            void Check(bool cond, string what) { Log.W((cond ? "  ok    " : "  FAIL  ") + "0.9.6 personal mods with models: " + what); ok &= cond; }
            var root = Path.Combine(Path.GetTempPath(), "mpfever-selftest-personalmodels-" + Guid.NewGuid().ToString("N"));
            var kept = Environment.GetEnvironmentVariable("MPFEVER_PERSONALMODELS");
            var forcedBefore = new HashSet<string>(Mods.Forced, StringComparer.OrdinalIgnoreCase);
            try
            {
                Environment.SetEnvironmentVariable("MPFEVER_PERSONALMODELS", null);
                // a vehicle pack (#471: Lufthansa A220-300 Pack): a model
                var veh = Path.Combine(root, "veh");
                Directory.CreateDirectory(Path.Combine(veh, "content", "res", "models", "model", "vehicle", "plane"));
                File.WriteAllText(Path.Combine(veh, "mod.json"), "{\"modId\":\"selftest_veh\"}");
                File.WriteAllText(Path.Combine(veh, "content", "res", "models", "model", "vehicle", "plane", "a220.mdl"), "function data() return {} end");
                File.WriteAllText(Path.Combine(veh, "content", "preview.tga"), "x");
                var w = Mods.WorldResources(veh);
                Check(w.EndsWith("a220.mdl"), "a vehicle pack's model is found (" + w + ")");
                // a train's configuration alone (plain Lua in multiple_unit/)
                var mu = Path.Combine(root, "mu");
                Directory.CreateDirectory(Path.Combine(mu, "content", "res", "config", "multiple_unit"));
                File.WriteAllText(Path.Combine(mu, "mod.json"), "{\"modId\":\"selftest_mu\"}");
                File.WriteAllText(Path.Combine(mu, "content", "res", "config", "multiple_unit", "talent2.lua"), "function data() return {} end");
                Check(Mods.WorldResources(mu) != "", "a train's configuration counts (" + Mods.WorldResources(mu) + ")");
                // an interface mod: react plugin, style, images, strings
                var ui = Path.Combine(root, "ui");
                Directory.CreateDirectory(Path.Combine(ui, "content", "res", "ui"));
                File.WriteAllText(Path.Combine(ui, "mod.json"), "{\"modId\":\"selftest_ui\"}");
                File.WriteAllText(Path.Combine(ui, "content", "res", "ui", "x.res.lua"), "return \"react-plugin\"");
                File.WriteAllText(Path.Combine(ui, "content", "res", "ui", "x.css.lua"), "return {}");
                File.WriteAllText(Path.Combine(ui, "content", "res", "ui", "icon.tga"), "x");
                File.WriteAllText(Path.Combine(ui, "content", "strings.lua"), "return {}");
                Check(Mods.WorldResources(ui) == "", "an interface mod holds nothing the world uses");
                // archives of content: fail closed
                var arc = Path.Combine(root, "arc");
                Directory.CreateDirectory(arc);
                File.WriteAllText(Path.Combine(arc, "mod.json"), "{\"modId\":\"selftest_arc\",\"archives\":[\"a.zip\"]}");
                Check(Mods.WorldResources(arc).StartsWith("archives of content"), "archives of content count");

                Mods.Entry E(string line) => Mods.Parse(line)[0];
                var vehE = E("selftest_veh_x|A220 Pack|mod.io|abc|assets||6416075|72.7|1");
                var uiE = E("selftest_ui_x|Line Colours|mod.io|abc|sim||6400000|0.1|0");
                Check(vehE.Res == "1" && uiE.Res == "0", "the host's 9th field read");
                Check(!Mods.MayLeaveOut(vehE), "a host's vehicle pack may not be left out");
                Check(Mods.MayLeaveOut(uiE), "a mod without models may (a desync at worst, as before)");
                Check(Mods.MayLeaveOut(E("selftest_ui_y|Overlay|mod.io|abc|ui|auto|1|0.1|1")), "the host's own interface mods (auto): left out as before");
                Check(!Mods.MayLeaveOut(E("selftest_old_a|Pack|mod.io|abc|assets||1|5")) && !Mods.MayLeaveOut(E("selftest_old_l|Trailers|mod.io|abc|load||1|5")),
                    "a host before 0.9.6 (no 9th field): kinds assets and load count");
                Check(Mods.MayLeaveOut(E("selftest_old_s|Script|mod.io|abc|sim||1|5")), "  its scripts (sim) may still be left out");
                Check(!Mods.WithWorld(E("dlc_x|Deluxe|DLC||assets||||1")), "a DLC is never counted (built in: never left out anyway)");

                // #471: fritz took the host's mods for personal (not installed on his PC): the vehicle pack is no longer dropped
                var host = "selftest_veh_x|A220 Pack|mod.io|abc|assets||6416075|72.7|1;;selftest_ui_x|Line Colours|mod.io|abc|sim||6400000|0.1|0";
                Mods.Forced.Add("selftest_veh_x");
                Mods.Forced.Add("selftest_ui_x");
                var plan = Mods.LoadPlan(host);
                Check(!plan.Contains("drop\tselftest_veh_x"), "#471: the vehicle pack taken for personal is not left out of the load");
                Check(plan.Contains("drop\tselftest_ui_x"), "  the other one is, as before");
                var view = Mods.Compare(host, false).View.Split(new[] { ";;" }, StringSplitOptions.None).Select(r => r.Split('|')).ToList();
                var vr = view.First(r => r[0] == "selftest_veh_x");
                var ur = view.First(r => r[0] == "selftest_ui_x");
                Check(vr[7] == "" && vr.Length > 11 && vr[11] == "1", "  the menu: needed (not \"mine\"), no \"play without it\"");
                Check(ur[7] == "mine" && ur[11] == "0", "  the menu: the other one stays \"mine\"");
                Check(Mods.Compare(host, false).Missing.Contains("A220 Pack"), "  missing here: the host's game is not loaded without it");
                Environment.SetEnvironmentVariable("MPFEVER_PERSONALMODELS", "0");
                Check(Mods.LoadPlan(host).Contains("drop\tselftest_veh_x") && Mods.MayLeaveOut(vehE), "MPFEVER_PERSONALMODELS=0: left out as before (the bug)");
            }
            catch (Exception e) { Check(false, "exception " + e.Message); }
            finally
            {
                Environment.SetEnvironmentVariable("MPFEVER_PERSONALMODELS", kept);
                Mods.Forced.Clear();
                foreach (var f in forcedBefore) Mods.Forced.Add(f);
                try { Directory.Delete(root, true); } catch { }
            }
            return ok;
        }

        /// <summary>(0.8.17, #402 #403) A street template in content/infrastructure/ (griese_narrow_single_tram) is no interface mod;
        /// nor any Lua file named as a resource of the world; an interface mod stays personal; MPFEVER_PERSONALWORLD=0 as before.</summary>
        static bool RunPersonalWorld0817()
        {
            bool ok = true;
            void Check(bool cond, string what) { Log.W((cond ? "  ok    " : "  FAIL  ") + "0.8.17 personal mods: " + what); ok &= cond; }
            var dir = Path.Combine(Path.GetTempPath(), "mpfever-selftest-personalworld-" + Guid.NewGuid().ToString("N"));
            var kept = Environment.GetEnvironmentVariable("MPFEVER_PERSONALWORLD");
            try
            {
                Environment.SetEnvironmentVariable("MPFEVER_PERSONALWORLD", null);
                var tram = Path.Combine(dir, "content", "infrastructure", "griese_single_tram");
                Directory.CreateDirectory(tram);
                File.WriteAllText(Path.Combine(dir, "mod.json"), "{\"modId\":\"griese_narrow_single_tram\"}");
                File.WriteAllText(Path.Combine(tram, "narrow.street_template.lua"), "function data() return { name = 'narrow' } end");
                File.WriteAllText(Path.Combine(tram, "narrow@2x.tga"), "x");
                var why = Mods.Personal(dir);
                Check(why.StartsWith("game resources (infrastructure/"), "the tram street template of #403 is shared (" + why + ")");
                Environment.SetEnvironmentVariable("MPFEVER_PERSONALWORLD", "0");
                Check(Mods.Personal(dir) == "", "MPFEVER_PERSONALWORLD=0: taken for personal as before (the bug)");
                Environment.SetEnvironmentVariable("MPFEVER_PERSONALWORLD", null);
                Directory.Delete(Path.Combine(dir, "content", "infrastructure"), true);
                var other = Path.Combine(dir, "content", "my_things");
                Directory.CreateDirectory(other);
                File.WriteAllText(Path.Combine(other, "fence.con.lua"), "function data() return {} end");
                why = Mods.Personal(dir);
                Check(why.StartsWith("a resource of the game's world (my_things/fence.con.lua"), "a construction in a folder of its own is shared (" + why + ")");
                Directory.Delete(other, true);
                var ui = Path.Combine(dir, "content", "res", "ui");
                Directory.CreateDirectory(ui);
                File.WriteAllText(Path.Combine(ui, "x.res.lua"), "local t = \"react-plugin\" return t");
                File.WriteAllText(Path.Combine(ui, "x.css.lua"), "return {}");
                File.WriteAllText(Path.Combine(ui, "strings.lang.lua"), "return {}");
                File.WriteAllText(Path.Combine(ui, "helper.lua"), "return {}");
                var gui = Path.Combine(dir, "content", "gui");
                Directory.CreateDirectory(gui);
                File.WriteAllText(Path.Combine(gui, "dut.script.lua"), "local function f() return 1 end return { f = f }");
                Check(Mods.Personal(dir) == "", "an interface mod (react plugin, styles, strings, plain Lua, an interface script in gui/ as zhenya's) stays personal (" + Mods.Personal(dir) + ")");
                Check(Mods.WorldLua("a.street_template.lua") && Mods.WorldLua("x.module.lua") && Mods.WorldLua("m.mat.lua") && !Mods.WorldLua("a.lua") && !Mods.WorldLua("a.res.lua") && !Mods.WorldLua("a.lang.lua") && !Mods.WorldLua("dkjson.min.lua") && !Mods.WorldLua("ui.helpers.lua"), "the kinds of Lua files (a library's dotted name stays the interface's, the review)");
            }
            catch (Exception e) { Check(false, e.Message); }
            finally { Environment.SetEnvironmentVariable("MPFEVER_PERSONALWORLD", kept); try { Directory.Delete(dir, true); } catch { } }
            return ok;
        }

        static bool RunModRoot086()
        {
            bool ok = true;
            void Check(bool cond, string what) { Log.W((cond ? "  ok    " : "  FAIL  ") + what); ok &= cond; }
            var dir = Path.Combine(Path.GetTempPath(), "mpfever-selftest-modroot-" + Guid.NewGuid().ToString("N"));
            var kept = Environment.GetEnvironmentVariable("MPFEVER_MODROOTFILES");
            try
            {
                Environment.SetEnvironmentVariable("MPFEVER_MODROOTFILES", null);
                Directory.CreateDirectory(Path.Combine(dir, "names", "canada_wp", "en"));
                File.WriteAllText(Path.Combine(dir, "mod.json"), "{\"modId\":\"spearin_names_canadian\"}");
                File.WriteAllText(Path.Combine(dir, "names", "canada_wp", "canada_wp.names.lua"), "function data() return {} end");
                File.WriteAllText(Path.Combine(dir, "names", "canada_wp", "en", "towns.lua"), "return {}");
                var why = Mods.Personal(dir);
                Check(why.StartsWith("game resources (names/"), "mod root: a names mod without content/ is no interface mod (" + why + ")");
                Environment.SetEnvironmentVariable("MPFEVER_MODROOTFILES", "0");
                Check(Mods.Personal(dir) == "", "mod root: MPFEVER_MODROOTFILES=0, as before (personal)");
                Environment.SetEnvironmentVariable("MPFEVER_MODROOTFILES", null);
                Directory.Delete(Path.Combine(dir, "names"), true);
                Directory.CreateDirectory(Path.Combine(dir, "content", "res", "ui"));
                File.WriteAllText(Path.Combine(dir, "content", "res", "ui", "x.res.lua"), "local t = \"react-plugin\" return t");
                File.WriteAllText(Path.Combine(dir, "preview.png"), "x");
                File.WriteAllText(Path.Combine(dir, "README.md"), "x");
                Check(Mods.Personal(dir) == "", "mod root: an interface mod with an image and a readme at its root stays personal (" + Mods.Personal(dir) + ")");
            }
            catch (Exception e) { Check(false, "mod root: " + e.Message); }
            finally { Environment.SetEnvironmentVariable("MPFEVER_MODROOTFILES", kept); try { Directory.Delete(dir, true); } catch { } }
            return ok;
        }

        /// <summary>(0.7.5) Two games of one Steam account on one PC share one game log: a game that ended with code 0 while
        /// another game ran is not taken for a crash (MPFEVER_SHAREDLOGOLD=1: as before).</summary>
        static bool RunSharedLog075()
        {
            bool ok = true;
            void Check(bool cond, string what) { Log.W((cond ? "  ok    " : "  FAIL  ") + what); ok &= cond; }
            var kept = Environment.GetEnvironmentVariable("MPFEVER_SHAREDLOGOLD");
            try
            {
                Environment.SetEnvironmentVariable("MPFEVER_SHAREDLOGOLD", null);
                Check(!Reporter.CrashedSince(DateTime.MinValue, null, 0, true), "shared log: code 0 with another game on the PC is no crash");
                Check(Reporter.OtherGamesRunning(-1) >= 0, "shared log: the other games counted");
                // (the other cases read this PC's own crash dumps: the same answer as the call of before)
                Check(Reporter.CrashedSince(DateTime.MaxValue, null, 0, false) == Reporter.CrashedSince(DateTime.MaxValue), "shared log: alone, as before");
                Check(Reporter.CrashedSince(DateTime.MaxValue, null, unchecked((int)0xC0000005), true) == Reporter.CrashedSince(DateTime.MaxValue), "shared log: another exit code, as before");
                Environment.SetEnvironmentVariable("MPFEVER_SHAREDLOGOLD", "1");
                Check(Reporter.CrashedSince(DateTime.MaxValue, null, 0, true) == Reporter.CrashedSince(DateTime.MaxValue), "shared log: MPFEVER_SHAREDLOGOLD=1, as before");
            }
            catch (Exception e) { Check(false, "shared log: " + e.Message); }
            finally { Environment.SetEnvironmentVariable("MPFEVER_SHAREDLOGOLD", kept); }
            return ok;
        }

        /// <summary>(0.7.4) The user's server, 2026-11-06 23:13: a player gone during a resynchronisation is no longer waited for
        /// once not back (RESYNCLEFT); a dedicated server tries its world again when a published mod is missing, not a local one,
        /// three times (MODRETRY); a player's MPFever never cuts itself for silence while it handles a message (BUSYCUT).</summary>
        static bool RunServerJoin074()
        {
            bool ok = true;
            void C(bool c, string what) { Log.W((c ? "ok    " : "FAIL  ") + "0.7.4 server: " + what); ok &= c; }
            var w = new HashSet<string> { "Ann#2", "dickj#53", "Bob#3" };
            C(MainForm.DropDeparted(w, "dickj#53", new[] { "Ann#2", "Bob#3" }) == 1 && !w.Contains("dickj#53") && w.Count == 2, "a player gone and not back: no longer waited for");
            w = new HashSet<string> { "Ann#2", "dickj#53" };
            C(MainForm.DropDeparted(w, "dickj#53", new[] { "Ann#2", "dickj#55" }) == 0 && w.Contains("dickj#53"), "back under another connection: still waited for (it says so itself)");
            w = new HashSet<string> { "Ann#2" };
            C(MainForm.DropDeparted(w, "dickj#53", new string[0]) == 0 && w.Count == 1, "a player nobody waited for: nothing changes");
            C(MainForm.ServerModRetry(true, false, 0) && MainForm.ServerModRetry(true, false, 2) && !MainForm.ServerModRetry(true, false, 3), "a server tries its world again three times");
            C(!MainForm.ServerModRetry(true, true, 0), "a local mod of the host: no try again (nobody can install it)");
            C(!MainForm.ServerModRetry(false, false, 0), "a player's game: never (it is told to install the mods)");
            Environment.SetEnvironmentVariable("MPFEVER_MODRETRY", "0");
            C(!MainForm.ServerModRetry(true, false, 0), "MPFEVER_MODRETRY=0: as before");
            Environment.SetEnvironmentVariable("MPFEVER_MODRETRY", null);
            C(Client.BusyHolds(DateTime.UtcNow.Ticks) && !Client.BusyHolds(0), "a message being handled: no silence cut; none: the usual cut");
            Environment.SetEnvironmentVariable("MPFEVER_BUSYCUT", "1");
            C(!Client.BusyHolds(DateTime.UtcNow.Ticks), "MPFEVER_BUSYCUT=1: as before");
            Environment.SetEnvironmentVariable("MPFEVER_BUSYCUT", null);
            // (0.7.4, the launcher) the game starts by itself only when asked; the percent of a game sent
            C(!MainForm.LaunchAtStart(false, false, new string[0]), "launcher: the game waits for the player's click by default");
            C(MainForm.LaunchAtStart(true, false, new string[0]), "launcher: the box ticked, the game starts by itself");
            C(MainForm.LaunchAtStart(false, true, new string[0]), "launcher: a Steam invitation starts it at once");
            C(MainForm.LaunchAtStart(false, false, new[] { "--updated", "--launch" }), "launcher: « Start Transport Fever 3 again » (--launch) starts it at once");
            Environment.SetEnvironmentVariable("MPFEVER_AUTOLAUNCH", "1");
            C(MainForm.LaunchAtStart(false, false, new string[0]), "launcher: MPFEVER_AUTOLAUNCH=1, always, as before");
            Environment.SetEnvironmentVariable("MPFEVER_AUTOLAUNCH", null);
            C(MainForm.PartsPct(0, 1282) == 0 && MainForm.PartsPct(641, 1282) == 50 && MainForm.PartsPct(1281, 1282) == 99 && MainForm.PartsPct(1282, 1282) == 100,
                "the percent of a game sent: 0, 50, never 100 before its last part, 100");
            return ok;
        }

        /// <summary>A player's connection cut while both sides keep sending (the host to a player it waits for, the player into
        /// its link while it has no connection): back with its link, every message arrives once and in order on both sides,
        /// with no new welcome; a claim the host does not know gets a plain welcome; a player not back within the grace leaves.</summary>
        static bool RunResume()
        {
            int port = 28192;
            var relay = new Relay { Grace = 4, MayWait = _ => true };
            var fromClient = new List<int>();
            int welcomes = 0, aways = 0, resumes = 0, lefts = 0;
            Peer peer = null;
            relay.Joined += p => { peer = p; relay.Send(p, Msg.Make("welcome", "Host", "{[\"you\"]=\"" + p.Name + "\",[\"rtok\"]=\"" + p.Link.Token + "\"}")); };
            relay.Received += (p, m) => { if (m.Kind == "t") lock (fromClient) fromClient.Add((int)SessionLink.ReadN(m, "i")); };
            relay.Away += p => Interlocked.Increment(ref aways);
            relay.Resumed += (p, s, n) => Interlocked.Increment(ref resumes);
            relay.Left += p => Interlocked.Increment(ref lefts);
            relay.Start(port);
            var link = new SessionLink();
            var fromHost = new List<int>();
            Client current = null;
            Client Wire(Client c)
            {
                c.Received += m =>
                {
                    if (m.Kind == "welcome") Interlocked.Increment(ref welcomes);
                    if (m.Kind == "t") lock (fromHost) fromHost.Add((int)SessionLink.ReadN(m, "i"));
                };
                return c;
            }
            int hostN = 0, clientN = 0;
            void Exchange(int n)
            {
                for (int k = 0; k < n; k++)
                {
                    if (peer != null) relay.Send(peer, Msg.Make("t", "Host", "{[\"i\"]=" + (++hostN) + "}"));
                    var m = Msg.Make("t", "Client", "{[\"i\"]=" + (++clientN) + "}");
                    var to = current;
                    if (to != null) to.Send(m); else link.Sent(m);
                }
            }
            bool Wait(Func<bool> f) { for (int i = 0; i < 100 && !f(); i++) Thread.Sleep(50); return f(); }
            bool InOrder(List<int> l, int n) { lock (l) return l.Count == n && l.Select((v, i) => v == i + 1).All(x => x); }
            bool ok = true;
            try
            {
                current = Wire(new Client(link));
                current.Connect("127.0.0.1", port, "Client");
                ok &= Wait(() => welcomes == 1 && link.Token != null);
                Exchange(300);
                // (the welcome a host sends when the player's game has loaded a world names no link: the link goes on)
                relay.Send(peer, Msg.Make("welcome", "Host", "{}"));
                ok &= Wait(() => welcomes == 2) && link.Token != null;
                // a cut with messages on their way, both sides going on while it lasts
                var old = current; current = null; old.Dispose();
                ok &= Wait(() => aways == 1);
                Exchange(200);
                current = Wire(new Client(link));
                current.Connect("127.0.0.1", port, "Client", null, true);
                ok &= Wait(() => resumes == 1);
                Exchange(100);
                ok &= Wait(() => InOrder(fromClient, clientN) && InOrder(fromHost, hostN));
                Log.W("resume: " + fromHost.Count + "/" + hostN + " from the host, " + fromClient.Count + "/" + clientN + " from the player in order, welcomes " + welcomes + ", away " + aways + ", resumed " + resumes + ", left " + lefts);
                ok &= welcomes == 2 && lefts == 0 && InOrder(fromClient, clientN) && InOrder(fromHost, hostN);
                // an unknown claim: a plain welcome (the player is a new one), and the player waited for under that name leaves
                link.Token = "0123456789abcdef0123456789abcdef";
                var old2 = current; current = null; old2.Dispose();
                ok &= Wait(() => aways == 2);
                current = Wire(new Client(link));
                current.Connect("127.0.0.1", port, "Client", null, true);
                ok &= Wait(() => welcomes == 3 && lefts == 1);
                // a player not back within the grace leaves
                var old3 = current; current = null; old3.Dispose();
                ok &= Wait(() => aways == 3);
                ok &= Wait(() => lefts == 2);
                Log.W("resume: a claim the host does not know gets a welcome (" + welcomes + "), the player away " + aways + " time(s), left " + lefts + " time(s)");
            }
            catch (Exception e) { Log.Err("resume: " + e.Message); ok = false; }
            try { current?.Dispose(); } catch { }
            relay.Dispose();
            Log.W("resume: " + (ok ? "ok" : "FAILED"));
            return ok;
        }

        /// <summary>Automatic update: which release of GitHub's list is taken (newest published one with a zip, the players' or
        /// the server's archive), and the files put into a folder from a release zip (the player's settings kept).</summary>
        static bool RunUpdater()
        {
            bool ok = true;
            void Check(bool cond, string what) { Log.W((cond ? "  ok    " : "  FAIL  ") + what); ok &= cond; }
            string Asset(string name) => "{\"name\":\"" + name + "\",\"size\":10,\"digest\":\"sha256:AB\",\"browser_download_url\":\"https://github.com/x/" + name + "\"}";
            string Rel(string tag, bool draft, bool pre, params string[] assets) =>
                "{\"tag_name\":\"" + tag + "\",\"draft\":" + (draft ? "true" : "false") + ",\"prerelease\":" + (pre ? "true" : "false")
                + ",\"html_url\":\"https://github.com/x/" + tag + "\",\"assets\":[" + string.Join(",", assets) + "]}";
            var json = "[" + string.Join(",",
                Rel("0.3.20", true, false, Asset("MPFever-0.3.20.zip")),
                Rel("0.3.19", false, true, Asset("MPFever-0.3.19.zip")),
                Rel("0.3.15", false, false, Asset("MPFever-0.3.15-experimental-server.zip"), Asset("MPFever-0.3.15-experimental.zip")),
                Rel("0.3.14", false, false, Asset("MPFever-0.3.14-experimental.zip")),
                Rel("0.3.16", false, false, Asset("notes.txt"))) + "]";
            var u = Updater.Newest(json, "0.3.14-experimental");
            Check(u != null && u.Version == "0.3.15" && u.ZipUrl.EndsWith("MPFever-0.3.15-experimental.zip") && u.Sha256 == "ab",
                "update: newest published release with a zip, the players' archive (" + (u == null ? "none" : u.Version + " " + u.ZipUrl) + ")");
            var us = Updater.Newest(json, "0.3.14-experimental", true);
            Check(us != null && us.ZipUrl.EndsWith("-server.zip"), "update: a dedicated server takes the server's archive");
            Check(Updater.Newest(json, "0.3.15-experimental") == null, "update: nothing newer than 0.3.15");
            Check(Updater.CompareVersions(Updater.ParseVersion("0.3.10"), Updater.ParseVersion("0.3.9")) > 0, "update: 0.3.10 is newer than 0.3.9");
            Check(Updater.CompareVersions(Updater.ParseVersion("0.4.0"), Updater.ParseVersion("0.3.25")) > 0, "update: 0.4.0 is newer than 0.3.25");
            // (from 0.3.22 the archives lose "-experimental": the older launchers must still take them)
            var json2 = "[" + Rel("0.3.22", false, false, Asset("MPFever-0.3.22-server.zip"), Asset("MPFever-0.3.22.zip")) + ","
                + Rel("0.3.21", false, false, Asset("MPFever-0.3.21-experimental-server.zip"), Asset("MPFever-0.3.21-experimental.zip")) + "]";
            var u2 = Updater.Newest(json2, "0.3.21-experimental");
            Check(u2 != null && u2.Version == "0.3.22" && u2.ZipUrl.EndsWith("/MPFever-0.3.22.zip"), "update: 0.3.21-experimental takes MPFever-0.3.22.zip");
            var us2 = Updater.Newest(json2, "0.3.21-experimental", true);
            Check(us2 != null && us2.ZipUrl.EndsWith("/MPFever-0.3.22-server.zip"), "update: a 0.3.21-experimental server takes MPFever-0.3.22-server.zip");
            Check(Updater.Newest(json2, "0.3.22") == null, "update: nothing newer than 0.3.22");
            // (0.9.1) 0.9.0's release, its assets as GitHub listed them: the relay's Windows zip came first and was taken ("MPFever.exe
            // is missing from the update"); the exact names now
            var json3 = "[" + Rel("0.9.0", false, false, Asset("MPFever-0.9.0-relay-linux-x64.tar.gz"), Asset("MPFever-0.9.0-relay-win-x64.zip"),
                Asset("MPFever-0.9.0-server.zip"), Asset("MPFever-0.9.0.zip")) + "]";
            Environment.SetEnvironmentVariable("MPFEVER_UPDATEEXACT", "0");
            var u3old = Updater.Newest(json3, "0.8.17");
            Environment.SetEnvironmentVariable("MPFEVER_UPDATEEXACT", null);
            Check(u3old != null && u3old.ZipUrl.EndsWith("/MPFever-0.9.0-relay-win-x64.zip"), "update: before (MPFEVER_UPDATEEXACT=0), 0.8.17's rule took the relay's zip (the bug)");
            var u3 = Updater.Newest(json3, "0.8.17");
            Check(u3 != null && u3.ZipUrl.EndsWith("/MPFever-0.9.0.zip"), "update: the players' archive by its exact name, never the relay's (" + (u3 == null ? "none" : u3.ZipUrl) + ")");
            var us3 = Updater.Newest(json3, "0.8.17", true);
            Check(us3 != null && us3.ZipUrl.EndsWith("/MPFever-0.9.0-server.zip"), "update: a server takes MPFever-0.9.0-server.zip");
            var json4 = "[" + Rel("0.9.2", false, false, Asset("MPFever-relay-test.zip"), Asset("MPFever-0.9.2-b.zip")) + "]";
            var u4 = Updater.Newest(json4, "0.9.0");
            Check(u4 != null && u4.ZipUrl.EndsWith("/MPFever-0.9.2-b.zip"), "update: no exact name: the first zip that is not the relay's");

            var root = Path.Combine(Path.GetTempPath(), "mpfever_selftest_update_" + System.Diagnostics.Process.GetCurrentProcess().Id);
            try
            {
                if (Directory.Exists(root)) Directory.Delete(root, true);
                var app = Path.Combine(root, "app");
                Directory.CreateDirectory(Path.Combine(app, "mod", "mpfever_1", "old"));
                File.WriteAllText(Path.Combine(app, "MPFever.exe"), "old");
                File.WriteAllText(Path.Combine(app, "mpfever_settings.txt"), "name=me");
                File.WriteAllText(Path.Combine(app, "mod", "mpfever_1", "old", "gone.lua"), "x");
                var zip = Path.Combine(root, "u.zip");
                using (var z = System.IO.Compression.ZipFile.Open(zip, System.IO.Compression.ZipArchiveMode.Create))
                {
                    void Add(string name, string text) { using (var w = new StreamWriter(z.CreateEntry(name).Open())) w.Write(text); }
                    Add("MPFever/MPFever.exe", "new");
                    Add("MPFever/mpfever_settings.txt", "name=default");
                    Add("MPFever/mod/mpfever_1/mod.json", "{}");
                }
                var files = Path.Combine(root, "files");
                Updater.Unpack(zip, files);
                Updater.Install(files, app);
                Check(File.ReadAllText(Path.Combine(app, "MPFever.exe")) == "new", "update: files replaced");
                Check(File.ReadAllText(Path.Combine(app, "mpfever_settings.txt")) == "name=me", "update: the player's settings kept");
                Check(File.Exists(Path.Combine(app, "mod", "mpfever_1", "mod.json")) && !Directory.Exists(Path.Combine(app, "mod", "mpfever_1", "old")),
                    "update: the mod folder replaced as a whole");
                // (#103) the cleanup after an update spares the download of this MPFever (it updated itself, then found a newer one)
                var dl = Path.Combine(root, "dl");
                Directory.CreateDirectory(Path.Combine(dl, "111"));
                Directory.CreateDirectory(Path.Combine(dl, "222"));
                var others = Updater.OldDownloads(dl, Path.Combine(dl, "222") + Path.DirectorySeparatorChar);
                Check(others.Count == 1 && Path.GetFileName(others[0]) == "111", "update: the cleanup leaves this MPFever's download alone");
            }
            catch (Exception e) { Check(false, "update: " + e.Message); }
            finally { try { Directory.Delete(root, true); } catch { } }
            return ok;
        }

        /// <summary>(0.6.3) A game MPFever does not find itself (GOG, a folder of its own): the folder chosen by hand, GOG's
        /// folders, a copy Steam did not install; MPFEVER_GOG=0: as before.</summary>
        static bool RunGameDir()
        {
            bool ok = true;
            void Check(bool cond, string what) { Log.W((cond ? "  ok    " : "  FAIL  ") + what); ok &= cond; }
            var root = Path.Combine(Path.GetTempPath(), "mpfever_gamedir_" + Guid.NewGuid().ToString("N"));
            var keptChosen = GameInstall.ChosenDir;
            try
            {
                var game = Path.Combine(root, "GOG Games", "Transport Fever 3");
                Directory.CreateDirectory(game);
                Check(!GameInstall.IsGameDir(game), "game folder: a folder without TransportFever3.exe is not one");
                File.WriteAllText(Path.Combine(game, "TransportFever3.exe"), "");
                Check(GameInstall.IsGameDir(game), "game folder: a folder with TransportFever3.exe is one");
                Check(!GameInstall.NotSteamCopy(@"E:\SteamLibrary\steamapps\common\Transport Fever 3"), "game folder: a Steam library's copy is Steam's");
                Check(!GameInstall.NotSteamCopy(@"C:\Program Files (x86)\Steam\steamapps\common\Transport Fever 3\"), "game folder: Steam's own library too");
                Check(GameInstall.NotSteamCopy(game), "game folder: a GOG folder is not Steam's");
                Check(GameInstall.GogDirs().Any(d => d.EndsWith(Path.Combine("GOG Games", "Transport Fever 3"))), "game folder: GOG's usual folder looked at");
                Environment.SetEnvironmentVariable("MPFEVER_GAMEDIR", game);
                Check(GameInstall.FindGameDir() == game, "game folder: MPFEVER_GAMEDIR used");
                Environment.SetEnvironmentVariable("MPFEVER_GAMEDIR", null);
                // the chosen folder after the usual places only: here when the game is found nowhere else, never before Steam's copy
                GameInstall.ChosenDir = game;
                var found = GameInstall.FindGameDir();
                Check(found == game || (found != null && !GameInstall.NotSteamCopy(found)), "game folder: the chosen one, after Steam's (" + found + ")");
                Environment.SetEnvironmentVariable("MPFEVER_GOG", "0");
                Check(GameInstall.FindGameDir() != game, "game folder: MPFEVER_GOG=0, the chosen one not looked at");
                Check(!GameInstall.NotSteamCopy(game), "game folder: MPFEVER_GOG=0, any copy taken for Steam's, as before");
            }
            catch (Exception e) { Check(false, "game folder: " + e.Message); }
            finally
            {
                Environment.SetEnvironmentVariable("MPFEVER_GAMEDIR", null);
                Environment.SetEnvironmentVariable("MPFEVER_GOG", null);
                GameInstall.ChosenDir = keptChosen;
                try { Directory.Delete(root, true); } catch { }
            }
            return ok;
        }

        /// <summary>(0.6.4.1) The diagnostic build: its logs on in every game it starts (MPFEVER_DIAG=1 here, diag.txt for the
        /// players), a test's own values kept, nothing without it.</summary>
        /// <summary>(0.6.9) The game's DLCs compared between the host and a player (AMD and keviK, 2026-11-02: keviK with the
        /// Deluxe and pre-order packs, AMD with none, 7 reloads): the list of this PC, what differs, the warnings of both sides,
        /// nothing when one side is an older MPFever.</summary>
        static bool RunDlcs()
        {
            bool ok = true;
            void Check(bool cond, string what) { Log.W((cond ? "  ok    " : "  FAIL  ") + what); ok &= cond; }
            var kept = Environment.GetEnvironmentVariable("MPFEVER_DLCS");
            // (0.7.7: the 0.6.9-0.7.6 warnings, still given with MPFEVER_DLCSESSION=0; RunReport077 checks the session's DLC set)
            var keptSession = Environment.GetEnvironmentVariable("MPFEVER_DLCSESSION");
            Environment.SetEnvironmentVariable("MPFEVER_DLCSESSION", "0");
            try
            {
                const string D = "urbangames_deluxe_upgrade_pack", P = "urbangames_preorder_pack";
                Environment.SetEnvironmentVariable("MPFEVER_DLCS", P + "," + D);
                Check(Mods.InstalledDlcs() == D + "," + P, "dlcs: this PC's list, sorted");
                Environment.SetEnvironmentVariable("MPFEVER_DLCS", " ");
                Check(Mods.InstalledDlcs() == "none", "dlcs: none said so");
                var (a, b) = Mods.DlcDiff("none", D + "," + P);
                Check(a.Count == 0 && b.Count == 2 && b[0] == Mods.DlcName(D), "dlcs: the player has two packs the host has not");
                Check(Mods.DlcWarning("keviK", "none", D + "," + P).Contains("keviK") && Mods.DlcWarning("keviK", "none", D).Contains(Mods.DlcName(D)), "dlcs: the host's warning names the player and the pack");
                Check(Mods.DlcWarning("AMD", D, "none").Contains(Mods.DlcName(D)), "dlcs: a pack of the host's only is said too");
                Check(Mods.DlcWarning("x", D + "," + P, P + "," + D) == "", "dlcs: the same packs: no warning");
                Check(Mods.DlcWarning("x", "", D) == "" && Mods.DlcWarning("x", D, "") == "", "dlcs: an older MPFever (no list): nothing said");
                // (0.7.0) the warning: every player's differences, then the advice once (switch them off in the savegame, or get them;
                // the game can still be started); nothing when the DLCs are alike
                var two = Mods.DlcWarningText(new List<string> { Mods.DlcWarning("keviK", D, "none"), Mods.DlcWarning("AMD", D, P + "," + D) });
                Check(two.Contains("keviK") && two.Contains("AMD") && two.Split(new[] { Mods.DlcAdvice().Trim() }, StringSplitOptions.None).Length == 2, "dlc warning: both players, the advice once");
                Check(Mods.DlcWarningText(new List<string> { "", Mods.DlcWarning("x", D, D) }) == "", "dlc warning: the same DLCs: none");
                // (0.7.0) the session's DLCs are the savegame's when its mods are known (the host switched the pack off in it)
                Check(Mods.SaveDlcs("mpfever_1|MPFever|UserMods;;" + D + "|Deluxe|DLC", true) == D, "session dlcs: the savegame's");
                Check(Mods.SaveDlcs("auto_signals_1|x|UserMods", true) == "none", "session dlcs: a savegame without DLC uses none");
                Check(Mods.SaveDlcs("", false) == null, "session dlcs: unknown mods: the installed ones are said");
                // (0.7.0) the DLC list of the join review: the host's first, what this PC lacks with the Deluxe's store page
                var view = Mods.DlcListView(D, P);
                Check(view.StartsWith(D + "|") && view.Contains("|host|steam://store/3979620") && view.Contains(P + "|") && view.Contains("|mine|"), "dlc list: host's pack to get, this PC's own");
                Check(Mods.DlcListView(D, D).Contains("|both|") && Mods.DlcListView("", D) == "", "dlc list: alike; an older MPFever: none");
            }
            catch (Exception e) { Check(false, "dlcs: " + e.Message); }
            finally { Environment.SetEnvironmentVariable("MPFEVER_DLCS", kept); Environment.SetEnvironmentVariable("MPFEVER_DLCSESSION", keptSession); }
            return ok;
        }

        /// <summary>(0.7.0) The dedicated server's settings written by its window (ServerConfig.Save) and read back by the server: every
        /// value kept, the comments there, the new keys (bankruptcy months, computer companies) read and checked, the game options'
        /// catalog of the window loaded.</summary>
        static bool RunServerConfig()
        {
            bool ok = true;
            void Check(bool cond, string what) { Log.W((cond ? "  ok    " : "  FAIL  ") + what); ok &= cond; }
            var file = Path.Combine(Path.GetTempPath(), "mpfever_selftest_server.properties");
            try
            {
                if (File.Exists(file)) File.Delete(file);
                var c = new ServerConfig { Name = "Serveur de test", World = "Test Monde", Port = 28111, Password = "pw", MaxPlayers = 5, CompanyMode = "separate", Owner = "Knight",
                    StartMoney = 5000000, ShareRules = false, GameOptions = "stats=1;goal=1;goal.target=x", StartSpeed = 2, PauseWhenEmpty = false, PlayerSpeedControl = false,
                    AutosaveMinutes = 15, Backups = 3, RestartOnCrash = false, WatchdogSeconds = 240, Motd = "Bonjour\nà tous", Public = false, PublicAddress = "mp.example.org:28111",
                    BankruptMonths = 6, AiCompanies = "2:11:3:5000000,1:12:1" };
                c.AiCompanies = ServerConfig.AiCanon(c.AiCompanies);
                c.Save(file);
                var problems = new List<string>();
                var r = ServerConfig.Load(file, problems, out bool created);
                Check(!created && problems.Count == 0, "server config: written and read back without a problem");
                Check(r.Name == c.Name && r.World == c.World && r.Port == 28111 && r.Password == "pw" && r.MaxPlayers == 5 && r.CompanyMode == "separate" && r.Owner == "Knight", "server config: the server's values");
                Check(r.StartMoney == 5000000 && !r.ShareRules && r.BankruptMonths == 6 && r.AiCompanies == "1:12:1,2:11:3:5000000", "server config: the companies' rules and the computer companies");
                Check(r.GameOptions == "goal=1;goal.target=x;stats=1" && r.StartSpeed == 2 && !r.PauseWhenEmpty && !r.PlayerSpeedControl, "server config: the game options and the speed");
                Check(r.AutosaveMinutes == 15 && r.Backups == 3 && !r.RestartOnCrash && r.WatchdogSeconds == 240 && r.Motd == "Bonjour à tous" && !r.Public && r.PublicAddress == "mp.example.org:28111", "server config: the rest, a line break of the motd made a space");
                var text = File.ReadAllText(file);
                Check(text.Contains("# The world: the name of a savegame") && text.Contains("bankruptcy-months=6") && text.Contains("# separate only: the computer companies"), "server config: the comments are in the file");
                Check(ServerConfig.AiCanon("1:12:2,1:11:2") == null && ServerConfig.AiCanon("1:12:2,2:12:2") == null && ServerConfig.AiCanon("9:1:2") == null && ServerConfig.AiCanon("1:1:4") == null,
                    "server config: a computer company twice, a colour twice, a number or a level out of range: refused");
                Check(ServerConfig.AiCanon("") == "" && ServerConfig.AiCanon("3:5:2:-1") == "3:5:2", "server config: none; the players' money said by no amount");
                Check(new ServerConfig().Text() == ServerConfig.Template() && ServerConfig.Template().Contains("world=\r\n"), "server config: the template is the defaults' text");
                var cat = GameOptsCatalog.All;
                Check(cat.Count >= 10 && cat.Any(o => o.Id == "goal" && o.Params.Any(p => p.Id == "target" && p.Values.Count > 1)), "server window: the game options' catalog");
                Check(GameOptsCatalog.ForServer("shared").All(o => o.Module != "public" && o.Modes != "separate") && GameOptsCatalog.ForServer("separate").Any(o => o.Id == "goal"), "server window: the options of a mode, without the public games'");
            }
            catch (Exception e) { Check(false, "server config: " + e.Message); }
            finally { try { File.Delete(file); } catch { } }
            return ok;
        }

        /// <summary>(0.7.0) A savegame's mods read from the start of its file (a dedicated server's world, the server window's list):
        /// the list as the game writes it found after other bytes, its DLC, a mod.io number, MPFever's own left out of the menu's list;
        /// only the head decompressed; nothing found in other data.</summary>
        static bool RunSaveMods()
        {
            bool ok = true;
            void Check(bool cond, string what) { Log.W((cond ? "  ok    " : "  FAIL  ") + what); ok &= cond; }
            try
            {
                var ms = new MemoryStream();
                var w = new BinaryWriter(ms);
                w.Write(Encoding.ASCII.GetBytes("tf**")); w.Write(605); w.Write(new byte[81]);
                void Str(string s) { var b = Encoding.UTF8.GetBytes(s); w.Write(b.Length); w.Write(b); }
                w.Write(3);
                Str("urbangames_deluxe_upgrade_pack"); Str("DLC"); Str("DLC,urbangames_deluxe_upgrade_pack"); Str("Mise à niveau Deluxe"); Str(""); w.Write(1);
                Str("timetables_1"); Str("mod.io"); Str("6037864"); Str("Timetables"); Str("https://mod.io"); w.Write(0);
                Str("mpfever_1"); Str("UserMods"); Str("UserMods,mpfever_1"); Str("MPFever Multiplayer"); Str(""); w.Write(0);
                w.Write(new byte[3 << 20]);   // (the world after it: not decompressed)
                var file = Path.Combine(Path.GetTempPath(), "mpfever_selftest_mods.sav");
                Zstd.WriteRawFrame(file, ms.ToArray());
                var head = Zstd.DecompressHead(file, 1 << 20);
                Check(head.Length == 1 << 20, "save mods: only the head decompressed");
                var mods = SaveInfo.Mods(file);
                Check(mods != null && mods.Count == 3 && mods[0].Source == "DLC" && mods[0].Name == "Mise à niveau Deluxe" && mods[1].Hub == "6037864" && mods[2].Hub == "", "save mods: the list, its DLC and a mod.io number");
                var list = SaveInfo.MenuList(mods);
                Check(list.StartsWith("urbangames_deluxe_upgrade_pack|Mise à niveau Deluxe|DLC|;;timetables_1|Timetables|mod.io|6037864") && !list.Contains("mpfever_1"), "save mods: the menu's list without MPFever");
                Check(Mods.SaveDlcs(Mods.Describe(list), true) == "urbangames_deluxe_upgrade_pack", "save mods: the world's DLCs");
                Check(SaveInfo.ModsOf(new byte[70000]) == null, "save mods: none in other data");
                File.Delete(file);
            }
            catch (Exception e) { Check(false, "save mods: " + e.Message); }
            return ok;
        }

        /// <summary>(0.6.12, #125) The company mode a player's problem report names: the host's, from its "session" message, then
        /// its lobby; the host's own report names its choice; MPFEVER_REPORTMODE=0 as before.</summary>
        static bool RunReportMode()
        {
            bool ok = true;
            void Check(bool cond, string what) { Log.W((cond ? "  ok    " : "  FAIL  ") + what); ok &= cond; }
            var kept = Environment.GetEnvironmentVariable("MPFEVER_REPORTMODE");
            try
            {
                Environment.SetEnvironmentVariable("MPFEVER_REPORTMODE", null);
                Check(MainForm.SessionMode("{[\"started\"]=true,[\"speed\"]=1,[\"cmode\"]=\"separate\",[\"cstart\"]=2000000}") == "separate", "report mode: read from the host's session message");
                Check(MainForm.SessionMode("{[\"started\"]=false,[\"speed\"]=0}") == "" && MainForm.SessionMode("garbage{") == "", "report mode: none in MPFever's own stop message, nor in garbage");
                Check(MainForm.ModeForReport(false, "shared", "separate", "") == "separate", "report mode: a player names the host's separate companies (#125: it said shared)");
                Check(MainForm.ModeForReport(false, "shared", "", "separate") == "separate", "report mode: else its lobby's");
                Check(MainForm.ModeForReport(false, "shared", "", "") == "shared", "report mode: nothing known: as before");
                Check(MainForm.ModeForReport(true, "separate", "shared", "shared") == "separate", "report mode: the host names its own choice");
                Environment.SetEnvironmentVariable("MPFEVER_REPORTMODE", "0");
                Check(MainForm.ModeForReport(false, "shared", "separate", "separate") == "shared", "report mode: MPFEVER_REPORTMODE=0 as before");
            }
            catch (Exception e) { Check(false, "report mode: " + e.Message); }
            finally { Environment.SetEnvironmentVariable("MPFEVER_REPORTMODE", kept); }
            return ok;
        }

        /// <summary>(0.6.12) The 1 ms timer: asked and given back, measured on a Thread.Sleep(5); MPFEVER_TIMER1MS=0 asks nothing.</summary>
        static bool RunFineTimer()
        {
            bool ok = true;
            void Check(bool cond, string what) { Log.W((cond ? "  ok    " : "  FAIL  ") + what); ok &= cond; }
            var kept = Environment.GetEnvironmentVariable("MPFEVER_TIMER1MS");
            try
            {
                Environment.SetEnvironmentVariable("MPFEVER_TIMER1MS", null);
                bool on = FineTimer.Begin();
                Check(on, "timer: 1 ms asked");
                var sw = System.Diagnostics.Stopwatch.StartNew();
                for (int i = 0; i < 20; i++) System.Threading.Thread.Sleep(5);
                double avg = sw.Elapsed.TotalMilliseconds / 20;
                if (on) FineTimer.End();
                Check(avg < 10, "timer: Thread.Sleep(5) lasts " + avg.ToString("0.0", System.Globalization.CultureInfo.InvariantCulture) + " ms (15.6 with the system's timer)");
                Environment.SetEnvironmentVariable("MPFEVER_TIMER1MS", "0");
                Check(!FineTimer.Begin(), "timer: MPFEVER_TIMER1MS=0 asks nothing");
                // (0.8.9) the 1 ms timer kept when Windows would leave it unheeded; MPFEVER_TIMERKEEP=0 asks nothing
                var keptKeep = Environment.GetEnvironmentVariable("MPFEVER_TIMERKEEP");
                Environment.SetEnvironmentVariable("MPFEVER_TIMERKEEP", "0");
                Check(!FineTimer.KeepResolution(), "timer: MPFEVER_TIMERKEEP=0 does not ask Windows to keep it");
                Environment.SetEnvironmentVariable("MPFEVER_TIMERKEEP", keptKeep);
                Log.W("  timer: kept by Windows: " + FineTimer.KeepResolution());
            }
            catch (Exception e) { Check(false, "timer: " + e.Message); }
            finally { Environment.SetEnvironmentVariable("MPFEVER_TIMER1MS", kept); }
            return ok;
        }

        static bool RunDiag()
        {
            bool ok = true;
            void Check(bool cond, string what) { Log.W((cond ? "  ok    " : "  FAIL  ") + what); ok &= cond; }
            var kept = Environment.GetEnvironmentVariable("MPFEVER_DIAG");
            try
            {
                bool file = File.Exists(Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "diag.txt"));
                Environment.SetEnvironmentVariable("MPFEVER_DIAG", null);
                var env = new System.Collections.Specialized.StringDictionary();
                GameInstall.DiagEnv(env);
                Check(file || env.Count == 0, "diagnostic: off without diag.txt, no variable set");
                Environment.SetEnvironmentVariable("MPFEVER_DIAG", "1");
                Check(GameInstall.DiagOn(), "diagnostic: MPFEVER_DIAG=1 turns it on");
                env = new System.Collections.Specialized.StringDictionary();
                env["MPFEVER_SDUMP"] = "0";
                GameInstall.DiagEnv(env);
                Check(env["MPFEVER_FREEQLOG"] == "1" && env["MPFEVER_STEPLOG"] == "1", "diagnostic: the free-id log and the detailed logs on");
                Check(env["MPFEVER_SDUMP"] == "0", "diagnostic: a test's own value kept");
                Check(Options.ModFile().Contains("MPFEVER_STEPLOG=1"), "diagnostic: the mod's settings ask for the detailed logs");
            }
            catch (Exception e) { Check(false, "diagnostic: " + e.Message); }
            finally { Environment.SetEnvironmentVariable("MPFEVER_DIAG", kept); }
            return ok;
        }

        /// <summary>(0.9.3) The players' pause and speed requests as votes (speed-vote=true): the property is read and written, and a request is carried by more than half of the connected players.</summary>
        static bool RunSpeedVote()
        {
            bool ok = true;
            void Check(bool cond, string what) { Log.W((cond ? "  ok    " : "  FAIL  ") + what); ok &= cond; }
            var c = new ServerConfig { SpeedVote = true, ShutdownWarning = 45, Relay = "relay.example.org:28091", RelayHostKey = "host-key-123", RelayPassword = "relay-pw" };
            var problems = new List<string>();
            var path = Path.Combine(Path.GetTempPath(), "mpf-vote-" + Guid.NewGuid().ToString("N") + ".properties");
            try
            {
                c.Save(path);
                var r = ServerConfig.Load(path, problems, out _);
                Check(r.SpeedVote && !new ServerConfig().SpeedVote, "speed vote: written and read, off by default");
                Check(r.ShutdownWarning == 45 && new ServerConfig().ShutdownWarning == 0, "shutdown warning: written and read, none by default");
                Check(r.Relay == "relay.example.org:28091" && r.RelayHostKey == "host-key-123" && r.RelayPassword == "relay-pw" && new ServerConfig().Relay == "", "server relay: written and read, none by default");
                Check(r.ListedAddress == "relay.example.org:28091" && new ServerConfig { PublicAddress = "mp.example.org:1", Relay = "r:2" }.ListedAddress == "mp.example.org:1", "server relay: the list shows the public address, else the relay's");
            }
            finally { try { File.Delete(path); } catch { } }
            var v = new MainForm.SpeedVotes();
            int n, need;
            Check(v.Cast("Ann", 2, 1, 0, out n, out need) && need == 1, "speed vote: one player alone decides at once");
            Check(!v.Cast("Ann", 0, 3, 0, out n, out need) && n == 1 && need == 2, "speed vote: 1 of 3 is not enough (2 needed)");
            Check(v.Cast("Bob", 0, 3, 10, out n, out need) && n == 2, "speed vote: a second player asking the same carries it");
            Check(!v.Cast("Ann", 0, 3, 20, out n, out need) && n == 1, "speed vote: the votes were cleared when it was carried");
            Check(!v.Cast("Bob", 4, 3, 30, out n, out need) && n == 1, "speed vote: another speed is another vote");
            Check(!v.Cast("Cid", 0, 3, 100, out n, out need) && n == 1, "speed vote: votes older than a minute no longer count (Ann's pause at 20, Bob's x4 at 30)");
            Check(!v.Cast("Ann", 2, 2, 200, out n, out need) && need == 2, "speed vote: 2 players need both");
            v.Forget("Ann");
            Check(!v.Cast("Bob", 2, 2, 210, out n, out need) && n == 1, "speed vote: the vote of a player who left is forgotten");
            return ok;
        }

        /// <summary>(0.9.2) A Docker server keeps each mod.io mod in full beside the reduced copy the game runs from: found by the mod's name, sent without its own note.</summary>
        static bool RunModStore()
        {
            bool ok = true;
            void Check(bool cond, string what) { Log.W((cond ? "  ok    " : "  FAIL  ") + what); ok &= cond; }
            var root = Path.Combine(Path.GetTempPath(), "mpf-store-" + Guid.NewGuid().ToString("N"));
            var old = Environment.GetEnvironmentVariable("MPFEVER_MODSTORE");
            try
            {
                var dir = Path.Combine(root, "6440137");
                Directory.CreateDirectory(Path.Combine(dir, "res"));
                File.WriteAllText(Path.Combine(dir, ".modio.json"), "{\"mod_id\": 6440137, \"name\": \"apasz_zigzag\"}");
                File.WriteAllText(Path.Combine(dir, "mod.lua"), "x");
                File.WriteAllBytes(Path.Combine(dir, "res", "big.dds"), new byte[5000]);
                Environment.SetEnvironmentVariable("MPFEVER_MODSTORE", root);
                Check(Mods.Store == root, "mod store: the folder comes from MPFEVER_MODSTORE");
                Check(Mods.StoreDir("apasz_zigzag") == dir, "mod store: a mod is found by its name");
                Check(Mods.StoreDir("unknown_mod") == null, "mod store: an unknown mod is not found");
                var zip = Path.Combine(root, "t.zip");
                Mods.ZipFolder(dir, zip);
                using (var z = System.IO.Compression.ZipFile.OpenRead(zip))
                {
                    var names = z.Entries.Select(e => e.FullName).OrderBy(x => x).ToList();
                    Check(string.Join(",", names) == "mod.lua,res/big.dds", "mod store: the zip holds the files, not the store's own note (" + string.Join(",", names) + ")");
                }
                Environment.SetEnvironmentVariable("MPFEVER_MODSTORE", "");
                Check(Mods.Store == "" && Mods.StoreDir("apasz_zigzag") == null, "mod store: none set, none used");
            }
            finally
            {
                Environment.SetEnvironmentVariable("MPFEVER_MODSTORE", old);
                try { Directory.Delete(root, true); } catch { }
            }
            return ok;
        }

        /// <summary>(0.6.7) The session of 2026-11-01: a local mod (StagingArea) is the host's to send, found in staging_area; Real
        /// Track Cant judged incompatible, the game's No costs made compatible.</summary>
        static bool RunSession067()
        {
            bool ok = true;
            void Check(bool cond, string what) { Log.W((cond ? "  ok    " : "  FAIL  ") + what); ok &= cond; }
            Check(Mods.LocalSource("StagingArea") && Mods.LocalSource("Local") && Mods.LocalSource("user"), "mods: StagingArea, Local, User are local origins");
            Check(!Mods.LocalSource("Workshop") && !Mods.LocalSource("ModIo") && !Mods.LocalSource("BuiltIn") && !Mods.LocalSource(""), "mods: Workshop, mod.io, the game's are not");
            // (0.7.0: no longer incompatible, its automatic builds go from one game only; to confirm in a session)
            Check(Mods.Judge("devers_1", Mods.Sim).Level == "caution", "mods: Real Track Cant (devers_1) to confirm (0.7.0)");
            // (0.7.0: the script mods read one by one)
            // (0.9.14: Parallel Tracks itself is warned about since, see RunModWarn0914; Parallel Roads stands for the mods read)
            Check(Mods.Judge("parallel_roads_1", Mods.Sim).Level == "ok", "mods: Parallel Roads read, works");
            Check(Mods.Judge("line_role_renamer", Mods.Sim).Level == "fixed", "mods: Line Roles made compatible (0.7.0)");
            Check(Mods.Judge("stombor_zoning", Mods.Sim).Level == "caution", "mods: Town Zoning still to check");
            Check(Mods.Judge("some_unknown_mod", Mods.Sim).Level == "caution" && Mods.Judge("some_unknown_mod", Mods.Assets).Level == "ok", "mods: an unknown mod judged by its files, as before");
            Check(Mods.Judge("urbangames_no_costs_1", Mods.Load).Level == "fixed", "mods: the game's No costs made compatible");
            // (0.8.17) a script mod that uses MPFever's public API (docs/MOD-API.md) is made for MPFever; a known verdict still wins
            Check(Mods.Judge("some_unknown_mod", Mods.Sim, true).Level == "ok" && Mods.Judge("some_unknown_mod", Mods.Ui, true).Level == "ok", "mods: a script mod using the mod API is made for MPFever");
            Check(Mods.Judge("tpf3mp_1", Mods.Sim, true).Level == "bad" && Mods.Judge("some_unknown_mod", Mods.Assets, true).Level == "ok", "mods: a known verdict still wins over the API");
            Check(Mods.ApiUse.IsMatch("local mp = package.loaded[\"mpfever\"]") && Mods.ApiUse.IsMatch("local mp = package.loaded['mpfever']") && Mods.ApiUse.IsMatch("if package.loaded.mpfever then end")
                && !Mods.ApiUse.IsMatch("package.loaded[\"mpfever_gs_hook\"]") && !Mods.ApiUse.IsMatch("package.loaded.mpfever_skyspeed"), "mods: the API's use found in a mod's file, not MPFever's own keys");
            {
                var tmp = Path.Combine(Path.GetTempPath(), "mpfever_apitest_" + Guid.NewGuid().ToString("N"));
                try
                {
                    Directory.CreateDirectory(Path.Combine(tmp, "my_mod_1", "res", "scripts"));
                    File.WriteAllText(Path.Combine(tmp, "my_mod_1", "res", "scripts", "a.lua"), "local mp = package.loaded[\"mpfever\"]");
                    Directory.CreateDirectory(Path.Combine(tmp, "other_1"));
                    File.WriteAllText(Path.Combine(tmp, "other_1", "b.lua"), "return 1");
                    Directory.CreateDirectory(Path.Combine(tmp, "mpfever_1"));
                    File.WriteAllText(Path.Combine(tmp, "mpfever_1", "c.lua"), "package.loaded[\"mpfever\"] = mp");
                    Check(Mods.UsesApi(Path.Combine(tmp, "my_mod_1")) && !Mods.UsesApi(Path.Combine(tmp, "other_1")) && !Mods.UsesApi(Path.Combine(tmp, "mpfever_1")) && !Mods.UsesApi(null),
                        "mods: a folder using the API found; another, MPFever's own and none not");
                }
                finally { try { Directory.Delete(tmp, true); } catch { } }
            }
            var roots = Mods.LocalRoots(@"C:\x\local");
            Check(roots.Contains(Path.Combine(@"C:\x\local", "mods")) && roots.Contains(Path.Combine(@"C:\x\local", "staging_area")), "mods: local\\mods and local\\staging_area searched");
            return ok;
        }

        /// <summary>(0.6.5, #111, #109) MPFever.exe copied alone: InstallNative says "missing" (then installs when the file is there,
        /// nothing when it is the same); a part a game does not measure ("off", "none", "absent") is no difference; a report's
        /// zip never takes the name of one that exists.</summary>
        static bool RunIssue111()
        {
            bool ok = true;
            void Check(bool cond, string what) { Log.W((cond ? "  ok    " : "  FAIL  ") + what); ok &= cond; }
            var tmp = Path.Combine(Path.GetTempPath(), "mpfever-selftest-111-" + Guid.NewGuid().ToString("N"));
            try
            {
                var game = Path.Combine(tmp, "game");
                var app = Path.Combine(tmp, "app");
                Directory.CreateDirectory(game);
                Directory.CreateDirectory(app);
                Check(GameInstall.InstallNative(game, app) == "missing", "#111: no winhttp.dll next to MPFever.exe: \"missing\"");
                Check(!File.Exists(Path.Combine(game, "winhttp.dll")), "#111: nothing put in the game folder then");
                File.WriteAllText(Path.Combine(app, "winhttp.dll"), "mpfever_native test 1");
                Check(GameInstall.InstallNative(game, app) == null && File.ReadAllText(Path.Combine(game, "winhttp.dll")) == "mpfever_native test 1", "#111: the file there: installed");
                Check(GameInstall.InstallNative(game, app) == null, "#111: the same file: nothing to do");
                File.WriteAllText(Path.Combine(game, "winhttp.dll"), "some other dll");
                Check(GameInstall.InstallNative(game, app) == "other", "#111: another mod's dll in the game folder: \"other\", left alone");
                Check(MainForm.NotMeasured("off") && MainForm.NotMeasured("none") && MainForm.NotMeasured("absent"), "#111: off/none/absent are no measure");
                Check(!MainForm.NotMeasured("459/1535190763") && !MainForm.NotMeasured("0") && !MainForm.NotMeasured(""), "#111: a value is one");
                var zip = Path.Combine(tmp, "MPFever-report-20261031-164508.zip");
                Check(Reporter.FreeName(zip) == zip, "#109: a free name is kept");
                File.WriteAllText(zip, "x");
                Check(Reporter.FreeName(zip) == Path.Combine(tmp, "MPFever-report-20261031-164508-2.zip"), "#109: a taken name gets -2");
                File.WriteAllText(Path.Combine(tmp, "MPFever-report-20261031-164508-2.zip"), "x");
                Check(Reporter.FreeName(zip) == Path.Combine(tmp, "MPFever-report-20261031-164508-3.zip"), "#109: then -3");
            }
            catch (Exception e) { Check(false, "#111: " + e.Message); }
            finally { try { Directory.Delete(tmp, true); } catch { } }
            return ok;
        }

        /// <summary>(0.6.4) Windows' Smart App Control: told only when it is on (1), not off (0), in evaluation (2) or unknown
        /// (-1); MPFEVER_SACWARN=0: never, as before. The state read from the registry here is whatever this PC has.</summary>
        static bool RunSmartAppControl()
        {
            bool ok = true;
            void Check(bool cond, string what) { Log.W((cond ? "  ok    " : "  FAIL  ") + what); ok &= cond; }
            try
            {
                foreach (var c in new[] { (1, true), (0, false), (2, false), (-1, false) })
                {
                    Environment.SetEnvironmentVariable("MPFEVER_SACSTATE", c.Item1.ToString());
                    Check(GameInstall.SmartAppControlState() == c.Item1 && GameInstall.SmartAppControlBlocks() == c.Item2,
                          "smart app control: state " + c.Item1 + (c.Item2 ? " told" : " not told"));
                }
                Environment.SetEnvironmentVariable("MPFEVER_SACSTATE", "1");
                Environment.SetEnvironmentVariable("MPFEVER_SACWARN", "0");
                Check(!GameInstall.SmartAppControlBlocks(), "smart app control: MPFEVER_SACWARN=0, never told");
                Environment.SetEnvironmentVariable("MPFEVER_SACSTATE", null);
                Environment.SetEnvironmentVariable("MPFEVER_SACWARN", null);
                var here = GameInstall.SmartAppControlState();
                Check(here >= -1 && here <= 2, "smart app control: this PC's state read (" + here + ")");
            }
            catch (Exception e) { Check(false, "smart app control: " + e.Message); }
            finally
            {
                Environment.SetEnvironmentVariable("MPFEVER_SACSTATE", null);
                Environment.SetEnvironmentVariable("MPFEVER_SACWARN", null);
            }
            return ok;
        }

        /// <summary>Problem reports: what tells who and where the player is taken out of the text (see Redact).</summary>
        /// <summary>The relay's password and key in the settings file: protected by Windows, read back, kept out of reports.</summary>
        static bool RunRelaySecrets()
        {
            bool ok = true;
            void Check(bool cond, string what) { Log.W((cond ? "  ok    " : "  FAIL  ") + what); ok &= cond; }
            string p = SecretStore.Protect("pa=ss word/Z");
            Check(SecretStore.IsProtected(p) && !p.Contains("pa=ss") && SecretStore.Unprotect(p) == "pa=ss word/Z", "relay secrets: protected by Windows, then read back");
            Check(SecretStore.Unprotect("typed-by-hand") == "typed-by-hand" && SecretStore.Protect("") == "" && SecretStore.Unprotect("") == "", "relay secrets: a value without the prefix is read as it is, an empty one stays empty");
            Check(SecretStore.Unprotect(SecretStore.Prefix + "not-base64!!") == null && SecretStore.Unprotect(SecretStore.Prefix + Convert.ToBase64String(new byte[] { 1, 2, 3 })) == null,
                "relay secrets: a protected value that cannot be opened here gives null, not an exception");
            Check(SecretStore.Protect(p) == p, "relay secrets: a value already protected is not protected again");
            var s = new Dictionary<string, string> { ["relaypw"] = p, ["relaykey"] = "plain-key", ["serverpw"] = "old-password", ["relay"] = "host:28090" };
            Check(MainForm.RelayConf(s, "relaypw") == "pa=ss word/Z" && MainForm.RelayConf(s, "relaykey") == "plain-key" && MainForm.RelayConf(s, "relay") == "host:28090",
                "relay settings: read protected or as typed");
            var legacy = new Dictionary<string, string> { ["serverpw"] = "old-password", ["serverkey"] = "old-key", ["server"] = "old.example:28090" };
            Check(MainForm.RelayConf(legacy, "relaypw") == "old-password" && MainForm.RelayConf(legacy, "relaykey") == "old-key" && MainForm.RelayConf(legacy, "relay") == "old.example:28090",
                "relay settings: the names of the first versions are still read");
            string r = Redact.Text("relaykey=abcdef0123456789 and MPFEVER_RELAYPW=hunter2 and serverpw=old, but relaypw= in the text stays, relay=host:28090");
            Check(!r.Contains("abcdef0123456789") && !r.Contains("hunter2") && !r.Contains("serverpw=old") && r.Contains("relaykey=<secret>") && r.Contains("relaypw= in the text") && r.Contains("relay=host:28090"),
                "report: the relay's password and keys are never in it (" + r + ")");
            return ok;
        }

        /// <summary>The host's rules that travel to a player who may take over (host migration): the message, and what a player accepts of it.</summary>
        static bool RunHostRules()
        {
            bool ok = true;
            void Check(bool cond, string what) { Log.W((cond ? "  ok    " : "  FAIL  ") + what); ok &= cond; }
            string payload = HostRules.Payload("3500000", "6", "0", "company:10", "1:5:2,2:7:3:900000", "MPFEVER_FOO=1", 15);
            var r = HostRules.Parse(payload);
            Check(r != null && r.Money == "3500000" && r.Bankrupt == "6" && r.Share == "0" && r.Auction == "company:10" && r.Ai == "1:5:2,2:7:3:900000" && r.AutosaveMinutes == 15,
                "host change: the host's rules read back as sent (start money, bankruptcy, sharing, auction, computer companies, autosave)");
            var bad = HostRules.Parse(HostRules.Payload("-5", "7", "yes", "weird:9", "1;DROP", "", 5000));
            Check(bad != null && bad.Money == null && bad.Bankrupt == null && bad.Share == null && bad.Auction == null && bad.Ai == null && bad.AutosaveMinutes == -1,
                "host change: a value that is not valid is left out, this player's own is used then");
            Check(HostRules.Parse("{[\"v\"]=2}") == null && HostRules.Parse("not a table") == null && HostRules.Parse("{}") == null,
                "host change: a message of another version, or that is no table, is not taken");
            Check(MainForm.TakeoverAllowedValue(null) && MainForm.TakeoverAllowedValue("1") && !MainForm.TakeoverAllowedValue("0") && !MainForm.TakeoverAllowedValue(" 0 "),
                "host change: takeover=0 in the settings says this PC is never asked to take over");
            // the public game's name, the players let in and the names banned
            var r2 = HostRules.Parse(HostRules.Payload("2000000", "12", "1", "assets:5", "", "", 10, "Lena's trains", new[] { "Ann", "Bob Lee" }, new[] { "Troll", "Tr oll	X", "ok-1" }));
            Check(r2 != null && r2.PublicName == "Lena's trains" && r2.Members.SequenceEqual(new[] { "Ann", "Bob Lee" }) && r2.Banned.SequenceEqual(new[] { "Troll", "ok-1" }),
                "host change: the public game's name, the players let in and the names banned (names only) read back, a name with a tab left out");
            var r3 = HostRules.Parse(HostRules.Payload("1", "12", "1", "assets:5", "", "", 10, new string('x', 41), null, null));
            Check(r3 != null && r3.PublicName == null && r3.Members.Count == 0 && r3.Banned.Count == 0, "host change: a public name over 40 characters is not taken, no names means none");
            // the gate of a player who took over: it does not ask again the players the host let in, refuses the names banned
            string dir = Path.Combine(Path.GetTempPath(), "mpfever-selftest-hs-" + Guid.NewGuid().ToString("N").Substring(0, 6));
            Directory.CreateDirectory(dir);
            try
            {
                var gate = new PublicGate { BanFile = Path.Combine(dir, "mpfever_bans.txt"), AskSeconds = 1, Options = () => GameOpts.Canon("join_approve=1;join_bans=1") };
                gate.InheritFromHost(new[] { "Ann", "Bob" }, new[] { "Troll" });
                string ann = gate.Admit(new Peer { Name = "Ann#3" }, () => 1, null);
                string troll = gate.Admit(new Peer { Name = "Troll#4" }, () => 1, null);
                string stranger = gate.Admit(new Peer { Name = "Eve#5" }, () => 1, null);
                Check(ann == null, "host change: a player the host before had let in is not asked again (every player is announced to the new host as an arrival)");
                Check(troll != null && troll.Contains("banned"), "host change: a name the host before had banned is refused");
                Check(stranger != null && stranger.Contains("refused"), "host change: a stranger is still asked (and refused when nobody answers)");
                var list = gate.Bans();
                Check(list.Count == 1 && list[0].Date == "session" && !File.Exists(gate.BanFile), "host change: the inherited ban is listed (\"session\") and never written to this host's own file");
                Check(gate.RemoveBan("Troll") && gate.BannedAs("Troll", "", "") == null && gate.Bans().Count == 0, "host change: the host can unban an inherited name");
                gate.InheritFromHost(new string[0], new[] { "Troll2" });
                gate.ForgetInherited();
                Check(gate.Bans().Count == 0, "host change: the names inherited are forgotten when the session ends");
            }
            finally { try { Directory.Delete(dir, true); } catch { } }
            return ok;
        }

        static bool RunRedact()
        {
            bool ok = true;
            void Check(bool cond, string what) { Log.W((cond ? "  ok    " : "  FAIL  ") + what); ok &= cond; }
            string user = Environment.UserName;
            string home = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
            string a = Redact.Text("save " + home + "\\AppData\\Local\\Temp\\mpfever\\x.txt and " + home.Replace('\\', '/') + "/y");
            Check(!a.Contains(Path.GetFileName(home)) && a.Contains("\\Users\\user\\AppData") && a.Contains("/Users/user/y"), "report: the Windows account in paths (" + a + ")");
            string lua = Redact.Text("C:\\\\Users\\\\" + user + "\\\\AppData");
            Check(!lua.Contains(user) || user.Length < 2, "report: the Windows account in a Lua string (" + lua + ")");
            string b = Redact.Text("Knight-HD joined; E:/Steam/userdata/55376607/3493540/local/save and sid 76561198015642335 again 76561198015642335");
            Check(b.Contains("Knight-HD joined") && !b.Contains("55376607") && !b.Contains("76561198015642335") && b.Contains("userdata/account-"), "report: Steam account numbers (" + b + ")");
            int i1 = b.IndexOf("steam-", StringComparison.Ordinal), i2 = b.LastIndexOf("steam-", StringComparison.Ordinal);
            Check(i1 >= 0 && i2 > i1 && b.Substring(i1, 12) == b.Substring(i2, 12), "report: one Steam id gives one code");
            string c = Redact.Text("public 89.88.206.99:28090, lan 192.168.1.20, 10.0.0.2, 127.0.0.1:28090, cgnat 100.80.1.2, Windows 10.0.26200.6584, v 0.4.6, 2a01:cb00:1234:5600::1 fe80::1");
            Check(!c.Contains("89.88.206.99") && c.Contains(":28090") && c.Contains("192.168.1.20") && c.Contains("10.0.0.2") && c.Contains("127.0.0.1")
                && c.Contains("100.80.1.2") && c.Contains("10.0.26200.6584") && c.Contains("0.4.6") && !c.Contains("2a01:cb00") && c.Contains("fe80::1"), "report: public addresses only (" + c + ")");
            string d = Redact.Text("mail me at someone.name@example.org please, time 21:34:08");
            Check(!d.Contains("example.org") && d.Contains("21:34:08"), "report: e-mail addresses (" + d + ")");
            // (0.9.14, #688) a Linux home folder's name, as a game under Proton writes it
            string h = Redact.Text("Saving to file Z:/home/tux-fan/.local/share/Steam/x and folders: Z:\\home\\tux-fan\\.local, /home/tux-fan/mp \"/home/tux-fan\"\n/home/tux-fan\nhttps://example.net/home/page res/home/textures Z:/home/user/kept (/home/tux-fan) PATH=/home/tux-fan:/usr/bin, /home/tux-fan, x");
            Check(!h.Contains("tux-fan") && h.Contains("Z:/home/user/.local/share/Steam/x") && h.Contains("Z:\\home\\user\\.local") && h.Contains("/home/user/mp \"/home/user\"\n/home/user\n") && h.Contains("(/home/user) PATH=/home/user:/usr/bin, /home/user, x"),
                "report: a Linux home folder's name in paths (" + h + ")");
            Check(h.Contains("example.net/home/page") && h.Contains("res/home/textures") && h.Contains("Z:/home/user/kept"), "report:   a folder \"home\" inside a path or an address: kept");

            // the savegame's differences (0.5.0): a raw zstd frame reads back, and a changed copy is rebuilt from its base
            try
            {
                var rnd = new Random(7);
                var baseData = new byte[3_000_000];
                for (int k = 0; k < baseData.Length; k++) baseData[k] = (byte)(k % 251 < 200 ? (k / 977) : rnd.Next(256));
                var newData = new List<byte>(baseData);
                newData.InsertRange(1_000_000, new byte[] { 1, 2, 3, 4, 5, 6, 7 });
                for (int k = 2_000_000; k < 2_000_400; k++) newData[k] ^= 0x5a;
                var nd = newData.ToArray();
                string tmp = Path.Combine(Path.GetTempPath(), "mpfever-selftest-" + Guid.NewGuid().ToString("N") + ".sav");
                Zstd.WriteRawFrame(tmp, nd);
                var back = Zstd.DecompressFile(tmp);
                File.Delete(tmp);
                var delta = SaveDelta.Make(baseData, nd);
                var rebuilt = SaveDelta.Apply(baseData, delta);
                Check(back.SequenceEqual(nd) && rebuilt.SequenceEqual(nd) && delta.Length < nd.Length / 10,
                    "savegame differences: raw frame read back, rebuilt from its base (" + delta.Length + " bytes for " + nd.Length + ")");
                bool refused = false;
                try { SaveDelta.Apply(nd, delta); } catch (InvalidDataException) { refused = true; }
                Check(refused, "savegame differences: refused on another base");
            }
            catch (Exception e) { Check(false, "savegame differences: " + e.Message); }

            // the game's rules kept in a savegame (0.5.14): the text "mpfrules:..." of mpfever_eco.lua's co_rules, a Lua string
            // of the game's state (its length right before it), read back for the lobby opened on that savegame
            try
            {
                byte[] Lua(string s)
                {
                    var t = Encoding.ASCII.GetBytes(s);
                    return BitConverter.GetBytes(t.Length).Concat(t).ToArray();
                }
                var junk = Enumerable.Range(0, 5000).Select(k => (byte)(k * 7 % 256)).ToArray();
                var save = junk.Concat(Lua("mpfrules:bankrupt=6;share=0;start=5000000;ai=1:7:3:1000000,2:3:1:-1;")).Concat(junk).ToArray();
                string tmp = Path.Combine(Path.GetTempPath(), "mpfever-selftest-" + Guid.NewGuid().ToString("N") + ".sav");
                Zstd.WriteRawFrame(tmp, save);
                var r = SaveInfo.Rules(tmp);
                Zstd.WriteRawFrame(tmp, junk);
                var none = SaveInfo.Rules(tmp);
                File.Delete(tmp);
                Check(r != null && r.Count == 4 && r["bankrupt"] == "6" && r["share"] == "0" && r["start"] == "5000000" && r["ai"] == "1:7:3:1000000,2:3:1:-1",
                    "savegame rules: read back (" + (r == null ? "none" : string.Join(";", r.Select(kv => kv.Key + "=" + kv.Value))) + ")");
                Check(none == null, "savegame rules: none in a savegame without them");
            }
            catch (Exception e) { Check(false, "savegame rules: " + e.Message); }
            return ok;
        }

        /// <summary>Port mapping: a router's description read, and the SOAP requests a fake router on this PC receives.</summary>
        static bool RunPortMap()
        {
            bool ok = true;
            void Check(bool cond, string what) { Log.W((cond ? "  ok    " : "  FAIL  ") + what); ok &= cond; }
            var desc = "<root><URLBase>http://192.168.1.1:5000/</URLBase><device><serviceList>"
                + "<service><serviceType>urn:schemas-upnp-org:service:Layer3Forwarding:1</serviceType><controlURL>/l3f</controlURL></service>"
                + "<service><serviceType>urn:schemas-upnp-org:service:WANIPConnection:1</serviceType><controlURL>/ctl/IPConn</controlURL></service>"
                + "</serviceList></device></root>";
            var igd = PortMap.FromDescription("http://192.168.1.1:5000/rootDesc.xml", desc);
            Check(igd != null && igd.ControlUrl == "http://192.168.1.1:5000/ctl/IPConn" && igd.ServiceType.EndsWith("WANIPConnection:1"), "upnp: WAN connection service of a description");
            Check(PortMap.ProblemOf("100.72.3.4") != null && PortMap.ProblemOf("192.168.0.2") != null && PortMap.ProblemOf("82.64.10.20") == null, "upnp: CGNAT and private router addresses recognised");

            // a fake router: answers every SOAP request, keeps what it was asked
            var listener = new TcpListener(IPAddress.Loopback, 0);
            listener.Start();
            int port = ((IPEndPoint)listener.LocalEndpoint).Port;
            var asked = new List<string>();
            var server = new Thread(() =>
            {
                try
                {
                    for (int i = 0; i < 3; i++)
                    {
                        using (var c = listener.AcceptTcpClient())
                        using (var st = c.GetStream())
                        {
                            var buf = new byte[8192]; int n = 0; string text = "";
                            st.ReadTimeout = 3000;
                            // (headers, then the body announced by Content-Length)
                            while (true)
                            {
                                int k = st.Read(buf, n, buf.Length - n); if (k <= 0) break; n += k;
                                text = Encoding.UTF8.GetString(buf, 0, n);
                                int he = text.IndexOf("\r\n\r\n", StringComparison.Ordinal);
                                if (he < 0) continue;
                                var cl = System.Text.RegularExpressions.Regex.Match(text, @"Content-Length:\s*(\d+)", System.Text.RegularExpressions.RegexOptions.IgnoreCase);
                                if (!cl.Success || n - he - 4 >= int.Parse(cl.Groups[1].Value)) break;
                            }
                            lock (asked) asked.Add(text);
                            var body = text.Contains("GetExternalIPAddress") ? "<NewExternalIPAddress>100.80.1.2</NewExternalIPAddress>" : "<ok/>";
                            var resp = "HTTP/1.1 200 OK\r\nContent-Type: text/xml\r\nContent-Length: " + body.Length + "\r\nConnection: close\r\n\r\n" + body;
                            var rb = Encoding.UTF8.GetBytes(resp);
                            st.Write(rb, 0, rb.Length);
                        }
                    }
                }
                catch { }
            }) { IsBackground = true };
            server.Start();
            var fake = new PortMap.Igd { Host = "127.0.0.1", ControlUrl = "http://127.0.0.1:" + port + "/ctl/IPConn", ServiceType = "urn:schemas-upnp-org:service:WANIPConnection:1" };
            string ext = null;
            try
            {
                ext = fake.ExternalAddress();
                fake.AddMapping(28190, "192.168.1.20");
                fake.DeleteMapping(28190);
            }
            catch (Exception e) { Check(false, "upnp: SOAP " + e.Message); }
            server.Join(5000);
            listener.Stop();
            string all; lock (asked) all = string.Join("\n----\n", asked);
            Check(ext == "100.80.1.2", "upnp: the router's public address read (" + ext + ")");
            Check(all.Contains("SOAPAction: \"urn:schemas-upnp-org:service:WANIPConnection:1#AddPortMapping\"") && all.Contains("<NewExternalPort>28190</NewExternalPort>")
                && all.Contains("<NewInternalClient>192.168.1.20</NewInternalClient>") && all.Contains("<NewProtocol>TCP</NewProtocol>"), "upnp: AddPortMapping sent as a router expects it");
            Check(all.Contains("#DeletePortMapping\""), "upnp: the mapping removed");

            // (0.6.7) every WAN service of a description, in its order
            var two = "<root><device><serviceList>"
                + "<service><serviceType>urn:schemas-upnp-org:service:WANPPPConnection:1</serviceType><controlURL>/ppp</controlURL></service>"
                + "<service><serviceType>urn:schemas-upnp-org:service:WANIPConnection:1</serviceType><controlURL>/ip</controlURL></service>"
                + "</serviceList></device></root>";
            var both = PortMap.FromDescriptionAll("http://192.168.1.1:49000/igd.xml", two);
            Check(both.Count == 2 && both[0].ControlUrl.EndsWith("/ppp") && both[1].ControlUrl.EndsWith("/ip"), "upnp: every WAN service of a description, in order");
            // (0.6.7) a router's 718 (the port mapped already): the mapping removed and asked again; its code read from the fault
            var l2 = new TcpListener(IPAddress.Loopback, 0);
            l2.Start();
            int port2 = ((IPEndPoint)l2.LocalEndpoint).Port;
            var asked2 = new List<string>();
            var server2 = new Thread(() =>
            {
                try
                {
                    for (int i = 0; i < 3; i++)
                    {
                        using (var c = l2.AcceptTcpClient())
                        using (var st = c.GetStream())
                        {
                            var buf = new byte[8192]; int n = 0; string text = "";
                            st.ReadTimeout = 3000;
                            while (true)
                            {
                                int k = st.Read(buf, n, buf.Length - n); if (k <= 0) break; n += k;
                                text = Encoding.UTF8.GetString(buf, 0, n);
                                int he = text.IndexOf("\r\n\r\n", StringComparison.Ordinal);
                                if (he < 0) continue;
                                var cl = System.Text.RegularExpressions.Regex.Match(text, @"Content-Length:\s*(\d+)", System.Text.RegularExpressions.RegexOptions.IgnoreCase);
                                if (!cl.Success || n - he - 4 >= int.Parse(cl.Groups[1].Value)) break;
                            }
                            lock (asked2) asked2.Add(text);
                            bool fault = i == 0;
                            var body = fault ? "<s:Envelope><s:Body><s:Fault><detail><UPnPError><errorCode>718</errorCode><errorDescription>ConflictInMappingEntry</errorDescription></UPnPError></detail></s:Fault></s:Body></s:Envelope>" : "<ok/>";
                            var resp = (fault ? "HTTP/1.1 500 Internal Server Error" : "HTTP/1.1 200 OK") + "\r\nContent-Type: text/xml\r\nContent-Length: " + body.Length + "\r\nConnection: close\r\n\r\n" + body;
                            var rb = Encoding.UTF8.GetBytes(resp);
                            st.Write(rb, 0, rb.Length);
                        }
                    }
                }
                catch { }
            }) { IsBackground = true };
            server2.Start();
            var fake2 = new PortMap.Igd { Host = "127.0.0.1", ControlUrl = "http://127.0.0.1:" + port2 + "/ctl/IPConn", ServiceType = "urn:schemas-upnp-org:service:WANIPConnection:1" };
            int lease2 = -1;
            try { lease2 = fake2.AddMapping(28190, "192.168.1.20"); } catch (Exception e) { Check(false, "upnp 718: " + e.Message); }
            server2.Join(5000);
            l2.Stop();
            string all2; lock (asked2) all2 = string.Join("\n----\n", asked2);
            Check(lease2 == 0 && asked2.Count == 3 && asked2[1].Contains("#DeletePortMapping\"") && asked2[2].Contains("#AddPortMapping\""), "upnp: 718 read from the fault, the old mapping removed, asked again (" + asked2.Count + " requests)");

            // (0.6.7) PCP's MAP request and answer (RFC 6887)
            var nonce = new byte[12]; for (int i = 0; i < 12; i++) nonce[i] = (byte)(i + 1);
            var q = PortMap.Pcp.Request(IPAddress.Parse("192.168.1.20"), 28090, 7200, nonce);
            Check(q.Length == 60 && q[0] == 2 && q[1] == 1 && q[36] == 6 && ((q[40] << 8) | q[41]) == 28090 && q[20] == 192 && q[23] == 20 && q[18] == 0xff && q[24] == 1, "pcp: MAP request (version, opcode, TCP, port, client ::ffff:a.b.c.d, nonce)");
            var a = (byte[])q.Clone(); a[1] = 0x81; a[3] = 0; a[56] = 82; a[57] = 64; a[58] = 10; a[59] = 20;
            Check(PortMap.Pcp.Parse(a, nonce, out int ep, out var ea, out int life, out _) && ep == 28090 && ea.ToString() == "82.64.10.20" && life == 7200, "pcp: MAP answer read (port, public address, lifetime)");
            a[3] = 2;
            Check(!PortMap.Pcp.Parse(a, nonce, out _, out _, out _, out var w2) && w2.Contains("2"), "pcp: a refusal read with its code");
            var other = (byte[])nonce.Clone(); other[0] = 99; a[3] = 0;
            Check(!PortMap.Pcp.Parse(a, other, out _, out _, out _, out _), "pcp: an answer to another request ignored");
            return ok;
        }

        /// <summary>(0.6) The game options' string (GameOpts): its canon, the host's requests, the server's setting and the text a
        /// savegame keeps (SaveInfo.Opts).</summary>
        static bool RunGameOpts()
        {
            bool ok = true;
            void Check(bool cond, string what) { Log.W((cond ? "  ok    " : "  FAIL  ") + what); ok &= cond; }
            Check(GameOpts.Canon("b=1;a.x=2;a=1;c=0;c.y=3;BAD=1;d=1;d.z=A B") == "a=1;a.x=2;b=1;d=1", "game options: canon (sorted, the options on and their parameters, syntax)");
            Check(GameOpts.Canon("") == "" && GameOpts.Canon(new string('a', GameOpts.MaxText + 1) + "=1") == "", "game options: empty, too long");
            Check(GameOpts.Apply("", "goal=1", out _) == "goal=1", "game options: an option on");
            Check(GameOpts.Apply("goal=1", "goal.years=30", out _) == "goal=1;goal.years=30", "game options: a parameter");
            Check(GameOpts.Apply("goal=1;goal.years=30;stock=1", "goal=0", out _) == "stock=1", "game options: off forgets its parameters");
            Check(GameOpts.Apply("", "goal.years=30", out var e1) == null && e1 == "option off", "game options: no parameter for an option off");
            Check(GameOpts.Apply("", "Goal=1", out var e2) == null && e2 == "syntax" && GameOpts.Apply("", "goal=2", out var e3) == null && e3 == "value"
                  && GameOpts.Apply("", "goal=1;x=1", out _) == null && GameOpts.Apply("", "goal.y.z=1", out _) == null, "game options: requests of another syntax refused");
            var dir = Path.Combine(Path.GetTempPath(), "mpfever-selftest-" + Guid.NewGuid().ToString("N").Substring(0, 6));
            Directory.CreateDirectory(dir);
            try
            {
                // the server's line
                var path = Path.Combine(dir, ServerConfig.FileName);
                var problems = new List<string>();
                var c = ServerConfig.Load(path, problems, out _);
                Check(c.GameOptions == "" && problems.Count == 0, "game options: the server's template has none");
                File.WriteAllText(path, "game-options=stock=1;goal.years=30;goal=1\n", new UTF8Encoding(false));
                c = ServerConfig.Load(path, problems, out _);
                Check(c.GameOptions == "goal=1;goal.years=30;stock=1", "game options: the server's line (" + c.GameOptions + ")");
                // a savegame's text: a Lua string of the game's state (type 3, its length, its bytes)
                byte[] Save(string text)
                {
                    var b = new List<byte>(Encoding.ASCII.GetBytes("....some state...."));
                    if (text != null)
                    {
                        b.AddRange(BitConverter.GetBytes(3));
                        b.AddRange(BitConverter.GetBytes(text.Length));
                        b.AddRange(Encoding.ASCII.GetBytes(text));
                    }
                    b.AddRange(Encoding.ASCII.GetBytes("....more state...."));
                    return b.ToArray();
                }
                string Read(string text)
                {
                    var f = Path.Combine(dir, "save.sav");
                    Zstd.WriteRawFrame(f, Save(text));
                    return SaveInfo.Opts(f);
                }
                Check(Read("mpfopts:goal=1;goal.years=30;") == "goal=1;goal.years=30", "game options: read back from a savegame");
                Check(Read("mpfopts:;") == "" && Read(null) == null, "game options: a savegame with them all off, one without");
            }
            catch (Exception e) { Check(false, "game options: " + e.Message); }
            finally { try { Directory.Delete(dir, true); } catch { } }
            return ok;
        }

        /// <summary>(0.6, review of 2026-10-30) The game options kept in memory (a settings file that cannot be read never turns them
        /// off, nor loses the other settings), the lobby's one reading of its savegame (computer companies, rules and options at once;
        /// the host's choice made meanwhile wins), the public games' rules with MPFEVER_ANYVERSION=1, and the server list read once a
        /// cycle from an older list (404 on /api/games) and not twice when it does not answer.</summary>
        static bool RunOptsKept()
        {
            bool ok = true;
            void Check(bool cond, string what) { Log.W((cond ? "  ok    " : "  FAIL  ") + what); ok &= cond; }
            var dir = Path.Combine(Path.GetTempPath(), "mpfever-selftest-" + Guid.NewGuid().ToString("N").Substring(0, 6));
            Directory.CreateDirectory(dir);
            var keepFile = MainForm.SettingsFileForTest;
            try
            {
                // the options in memory
                var file = Path.Combine(dir, "mpfever_settings.txt");
                File.WriteAllText(file, "name=me\ngameopts=stock=1;goal=1\n", new UTF8Encoding(false));
                MainForm.SettingsFileForTest = file;
                MainForm.ForgetGameOptions();
                Check(MainForm.KeptGameOptions() == "goal=1;stock=1", "options kept: read from the settings the first time");
                using (new FileStream(file, FileMode.Open, FileAccess.ReadWrite, FileShare.None))
                {
                    Check(MainForm.KeptGameOptions() == "goal=1;stock=1", "options kept: the file locked (written by another request), still on");
                    MainForm.SaveSetting("bankrupt", "6");
                }
                var after = File.ReadAllText(file);
                Check(after.Contains("name=me") && after.Contains("gameopts=") && !after.Contains("bankrupt"), "settings: a file that could not be read is not written again with one setting only");
                MainForm.SaveSetting("gameopts", "goal=1");
                Check(MainForm.KeptGameOptions() == "goal=1" && File.ReadAllText(file).Contains("gameopts=goal=1"), "options kept: a choice saved, in memory and in the file");
                MainForm.ForgetGameOptions();
                using (new FileStream(file, FileMode.Open, FileAccess.ReadWrite, FileShare.None))
                    Check(MainForm.KeptGameOptions() == "", "options kept: unreadable at the first reading, none (not kept)");
                Check(MainForm.KeptGameOptions() == "goal=1", "options kept: read again once the file can be read");

                // the lobby's savegame: one reading for its companies, its rules and its options
                byte[] Lua(string s)
                {
                    var t = Encoding.ASCII.GetBytes(s);
                    return BitConverter.GetBytes(3).Concat(BitConverter.GetBytes(t.Length)).Concat(t).ToArray();
                }
                var junk = Enumerable.Range(0, 3000).Select(k => (byte)(k * 7 % 256)).ToArray();
                var save = Path.Combine(dir, "save.sav");
                Zstd.WriteRawFrame(save, junk.Concat(Lua("mpfrules:bankrupt=6;share=0;")).Concat(junk).Concat(Lua("mpfopts:goal=1;")).Concat(junk).ToArray());
                var mk = SaveInfo.Read(save, true);
                Check(mk != null && mk.Ai != null && mk.Ai.Count == 0 && mk.Rules != null && mk.Rules["bankrupt"] == "6" && mk.Opts == "goal=1",
                    "savegame: its companies, rules and options from one decompression");
                Check(SaveInfo.Read(save, false).Ai == null && SaveInfo.Read(Path.Combine(dir, "none.sav"), true) == null, "savegame: no companies unless asked; none when unreadable");
                Check(MainForm.SaveOptsToTake("goal=1", "", "") == "goal=1" && MainForm.SaveOptsToTake(null, "", "") == null
                      && MainForm.SaveOptsToTake("goal=1", "goal=1", "goal=1") == null, "savegame options: taken, none, already the session's");
                Check(MainForm.SaveOptsToTake("goal=1", "stock=1", "") == null, "savegame options: the host chose others since the lobby opened: its choice kept");

                // the public games' rules with MPFEVER_ANYVERSION=1
                int versionAsked = 0;
                var admit = MainForm.HostAdmit(true, m => { versionAsked++; return "old"; }, p => p.Name == "banned" ? "banned" : null);
                Check(admit(new Peer { Name = "banned" }, Msg.Make("join", "x")) == "banned" && admit(new Peer { Name = "bob" }, Msg.Make("join", "x")) == null && versionAsked == 0,
                    "MPFEVER_ANYVERSION=1: no version check, the ban list still");
                var admit2 = MainForm.HostAdmit(false, m => "old", p => null);
                Check(admit2(new Peer { Name = "bob" }, Msg.Make("join", "x")) == "old", "without it: the version first");

                // the server list: an older list (404 on /api/games), a list that does not answer
                var listener = new TcpListener(IPAddress.Loopback, 0);
                listener.Start();
                int lport = ((IPEndPoint)listener.LocalEndpoint).Port;
                var asked = new List<string>();
                var server = new Thread(() =>
                {
                    try
                    {
                        while (true)
                        {
                            using (var c = listener.AcceptTcpClient())
                            {
                                var s = c.GetStream();
                                var buf = new byte[4096];
                                var head = new StringBuilder();
                                while (!head.ToString().Contains("\r\n\r\n")) { int n = s.Read(buf, 0, buf.Length); if (n <= 0) break; head.Append(Encoding.ASCII.GetString(buf, 0, n)); }
                                var path = head.ToString().Split(' ').Skip(1).FirstOrDefault() ?? "";
                                lock (asked) asked.Add(path);
                                var body = path == "/api/servers" ? "{\"servers\":[{\"name\":\"S\"}]}" : "";
                                var status = path == "/api/servers" ? "200 OK" : "404 Not Found";
                                var bytes = Encoding.UTF8.GetBytes(body);
                                var resp = Encoding.ASCII.GetBytes("HTTP/1.1 " + status + "\r\nContent-Type: application/json\r\nContent-Length: " + bytes.Length + "\r\nConnection: close\r\n\r\n");
                                s.Write(resp, 0, resp.Length);
                                s.Write(bytes, 0, bytes.Length);
                            }
                        }
                    }
                    catch { }
                }) { IsBackground = true };
                server.Start();
                var until = DateTime.MinValue;
                var url = "http://127.0.0.1:" + lport;
                var l1 = MainForm.FetchList(url, true, ref until);
                var l2 = MainForm.FetchList(url, true, ref until);
                listener.Stop();
                lock (asked)
                    Check(l1 != null && l1.Count == 1 && l2 != null && l2.Count == 1 && asked.Count == 3 && asked[0] == "/api/games" && asked[1] == "/api/servers" && asked[2] == "/api/servers",
                        "server list: an older list, /api/games once, then /api/servers only (" + string.Join(" ", asked) + ")");
                var until2 = DateTime.MinValue;
                bool threw = false;
                try { MainForm.FetchList(url, true, ref until2); } catch (WebException) { threw = true; }
                Check(threw && until2 == DateTime.MinValue, "server list: a list that does not answer: the error at once, not taken as an older list");
            }
            catch (Exception e) { Check(false, "options kept: " + e.Message); }
            finally
            {
                MainForm.SettingsFileForTest = keepFile;
                MainForm.ForgetGameOptions();
                try { Directory.Delete(dir, true); } catch { }
            }
            return ok;
        }

        /// <summary>Dedicated server: its settings file, and who its relay lets in (password, version, places), over TCP.</summary>
        static bool RunServer()
        {
            bool ok = true;
            void Check(bool cond, string what) { Log.W((cond ? "  ok    " : "  FAIL  ") + what); ok &= cond; }

            // 1. the settings: the file written the first time reads back as the defaults; values, and lines that are ignored
            var dir = Path.Combine(Path.GetTempPath(), "mpfever-selftest-" + Guid.NewGuid().ToString("N").Substring(0, 6));
            Directory.CreateDirectory(dir);
            var path = Path.Combine(dir, ServerConfig.FileName);
            var problems = new List<string>();
            var c = ServerConfig.Load(path, problems, out bool created);
            Check(created && problems.Count == 0 && c.Port == 28090 && c.World == "" && c.Password == "" && c.MaxPlayers == 8
                  && c.CompanyMode == "shared" && c.PauseWhenEmpty && c.AutosaveMinutes == 10 && c.RestartOnCrash && c.ShareRules, "settings: template = defaults");
            File.WriteAllText(path, "# comment\nworld=My Map 2\nport=28100\npassword=s3cr#t = x\nmax-players=1\ncompany-mode=separate\nowner=Lena\n"
                + "start-speed=3\nwatchdog-seconds=5\nstart-money=abc\npause-when-empty=no\nsharing-rules=false\nbogus\n", new UTF8Encoding(false));
            problems.Clear();
            c = ServerConfig.Load(path, problems, out created);
            // (0.5.14: sharing-rules=false, everything open and free between the companies)
            Check(!created && c.World == "My Map 2" && c.Port == 28100 && c.Password == "s3cr#t = x" && c.MaxPlayers == 1 && c.CompanyMode == "separate"
                  && c.Owner == "Lena" && c.StartSpeed == 1 && c.WatchdogSeconds == 30 && c.StartMoney == 2000000 && !c.PauseWhenEmpty && !c.ShareRules && problems.Count == 3,
                  "settings: values, " + problems.Count + " line(s) ignored");
            try { Directory.Delete(dir, true); } catch { }

            // The regular host and Windows dedicated server read the same fields when a launcher also supports the Linux relay.
            foreach (var version in new[] { MainForm.Version, "0.0.1" })
            foreach (var password in new[] { c.Password, "wrong" })
            foreach (var others in new[] { 0, c.MaxPlayers })
            {
                string join = "{[\"v\"]=" + LuaLit.Quote(version) + ",[\"pw\"]=" + LuaLit.Quote(password);
                string plain = join + "}";
                string extra = join + ",[\"rp\"]=" + RelayProtocol.Number + ",[\"mig\"]=true}";
                Check(MainForm.VersionAdmit(plain) == MainForm.VersionAdmit(extra), "host admission ignores rp and mig");
                string expected = c.Admission(plain, others, out var expectedReason);
                string actual = c.Admission(extra, others, out var actualReason);
                Check(expected == actual && expectedReason == actualReason, "dedicated admission ignores rp and mig");
            }

            // the relay's own kinds are never a player's: a host does not pass them on (OnHostMessage), the relay drops them
            Check(RelayProtocol.IsReserved("tun_host") && RelayProtocol.IsReserved("tun_join") && RelayProtocol.IsReserved("tun_"), "reserved kinds: tun_*");
            Check(!RelayProtocol.IsReserved("hash") && !RelayProtocol.IsReserved("welcome") && !RelayProtocol.IsReserved("Tun_host") && !RelayProtocol.IsReserved(null) && !RelayProtocol.IsReserved(""), "reserved kinds: the game's kinds are not");
            Check(RelayProtocol.IsRouting("@Bob#2:tun_host") && RelayProtocol.IsRouting("!Bob#2:chat") && !RelayProtocol.IsRouting("@") && !RelayProtocol.IsRouting("chat") && !RelayProtocol.IsRouting(null), "routing prefixes: @name: and !name:");

            // 2. who comes in
            int port = 28192;
            var relay = new Relay();
            relay.Admit = (p, m) => c.Admission(m.Payload, MainForm.OthersConnected(relay, p), out _);
            relay.Start(port);

            Dictionary<object, object> Join(string name, string pw, out Client cl, out List<Msg> got)
            {
                Dictionary<object, object> denied = null;
                var closed = new ManualResetEvent(false);
                var list = new List<Msg>();
                cl = new Client();
                cl.Denied += d => denied = d;
                cl.Closed += () => closed.Set();
                cl.Received += m => { lock (list) list.Add(m); };
                cl.Connect("127.0.0.1", port, name, pw);
                closed.WaitOne(1500);
                got = list;
                return denied;
            }
            string Reason(Dictionary<object, object> d) => d != null && d.TryGetValue("reason", out var r) ? r as string : null;

            var d1 = Join("Lena", "wrong", out var c1, out _);
            Check(Reason(d1) == "password", "wrong password refused (" + Reason(d1) + ")");
            var d2 = Join("Lena", null, out var c2, out _);
            Check(Reason(d2) == "password", "missing password refused (" + Reason(d2) + ")");

            // an older MPFever (no version in its join) is refused
            string oldReply = null;
            using (var raw = new TcpClient("127.0.0.1", port))
            {
                var w = new StreamWriter(raw.GetStream(), new UTF8Encoding(false)) { NewLine = "\n", AutoFlush = true };
                w.WriteLine("join\tOld\t{}");
                raw.ReceiveTimeout = 1500;
                try { oldReply = new StreamReader(raw.GetStream()).ReadLine(); } catch { }
            }
            Check(oldReply != null && oldReply.StartsWith("denied\t") && oldReply.Contains("\"version\""), "other version refused (" + oldReply + ")");

            var d3 = Join("Lena", "s3cr#t = x", out var lena, out var lenaGot);
            Check(d3 == null && relay.AdmittedCount == 1, "right password let in");
            var d4 = Join("Max", "s3cr#t = x", out var c4, out _);
            Check(Reason(d4) == "full" && relay.AdmittedCount == 1, "server full (" + Reason(d4) + ")");

            // the same player coming back (a reconnection) keeps its place
            var d5 = Join("lena", "s3cr#t = x", out var lena2, out _);
            Check(d5 == null, "reconnection of a player keeps its place");
            lena2.Dispose();
            Thread.Sleep(300);

            // a binary message (the host's savegame, 0.5.0): its bytes arrive whole, and the text messages around it too
            {
                var data = new byte[300000];
                for (int k = 0; k < data.Length; k++) data[k] = (byte)(k * 31 + 7);
                var pl = relay.Admitted().FirstOrDefault();
                if (pl != null)
                {
                    relay.Send(pl, Msg.Make("chat", "Server", "{[\"text\"]=\"before\"}"));
                    relay.Send(pl, Msg.MakeBinary("resync_bin", "Server", "[\"id\"]=1,[\"i\"]=0,[\"n\"]=1", data, 0, data.Length));
                    relay.Send(pl, Msg.Make("chat", "Server", "{[\"text\"]=\"after\"}"));
                    Thread.Sleep(800);
                    Msg bin; bool after;
                    lock (lenaGot) { bin = lenaGot.LastOrDefault(m => m.Kind == "resync_bin"); after = lenaGot.Any(m => m.Kind == "chat" && m.Payload.Contains("after")); }
                    Check(bin != null && bin.Data != null && bin.Data.Length == data.Length && bin.Data.SequenceEqual(data) && after, "binary message: " + (bin?.Data?.Length ?? -1) + " bytes, the text after it too");
                }
                else Check(false, "binary message: nobody to send it to");
            }

            // a connection not let in gets nothing of the session
            using (var idle = new TcpClient("127.0.0.1", port))
            {
                Thread.Sleep(200);
                relay.Broadcast(Msg.Make("session", "Server", "{[\"started\"]=true}"));
                Thread.Sleep(400);
                idle.ReceiveTimeout = 300;
                bool leaked = false;
                try { leaked = idle.GetStream().ReadByte() >= 0; } catch { }
                bool lenaGets; lock (lenaGot) lenaGets = lenaGot.Any(m => m.Kind == "session");
                Check(!leaked && lenaGets, "broadcast: to the players let in only");
            }

            // kicked: told why, and not reconnected
            Dictionary<object, object> kicked = null;
            var gone = new ManualResetEvent(false);
            lena.Denied += d => kicked = d;
            lena.Closed += () => gone.Set();
            int n = relay.Kick("lena", "{[\"reason\"]=\"kicked\"}");
            gone.WaitOne(2000);
            Check(n == 1 && Reason(kicked) == "kicked", "kick");
            Check(MainForm.DeniedText(new Dictionary<object, object> { ["reason"] = "full", ["max"] = 8.0 }).Contains("8"), "refusal told to the player");

            foreach (var x in new[] { c1, c2, lena, c4 }) x.Dispose();
            relay.Dispose();
            return ok;
        }

        sealed class Joiner
        {
            public Client C;
            public volatile Dictionary<object, object> Denied;
            public int Waits;
        }

        /// <summary>(0.6, public games) A player's own game: who its relay lets in when the host's game options ask for it (the
        /// ban list kept in its file, a public game's places, the host's answer to every arrival, told to the arrival while it
        /// waits), and that nothing changes while those options are off; the refusals' texts.</summary>
        static bool RunPublic()
        {
            bool ok = true;
            void Check(bool cond, string what) { Log.W((cond ? "  ok    " : "  FAIL  ") + what); ok &= cond; }
            bool Wait(Func<bool> f, int ms = 4000) { for (int i = 0; i < ms / 50 && !f(); i++) Thread.Sleep(50); return f(); }

            // 1. the game options' string, as the lobby gives it
            var o = "public=1;public.max=6; join_bans=0;public.ip=1";
            Check(MainForm.OptValue(o, "public") == "1" && MainForm.OptValue(o, "public.max") == "6" && MainForm.OptValue(o, "join_bans") == "0"
                  && MainForm.OptValue(o, "public.ip") == "1" && MainForm.OptValue(o, "join_approve") == null && MainForm.OptValue("", "public") == null, "options: values read");

            // 2. the ban list, kept in its file
            var dir = Path.Combine(Path.GetTempPath(), "mpfever-selftest-" + Guid.NewGuid().ToString("N").Substring(0, 6));
            Directory.CreateDirectory(dir);
            string opts = "";
            var gate = new PublicGate { BanFile = Path.Combine(dir, "mpfever_bans.txt"), AskSeconds = 30, Options = () => opts };
            // (the lobby's string, as GameOpts keeps it: a parameter left at its default may be absent)
            opts = GameOpts.Canon("public=1;join_bans=0");
            int max8 = gate.MaxPlayers;
            opts = GameOpts.Apply(opts, "public.max=3", out _);
            int max3 = gate.MaxPlayers;
            opts = GameOpts.Apply(opts, "public=0", out _);
            Check(max8 == 8 && max3 == 3 && gate.MaxPlayers == 0 && opts == "", "options: the lobby's string read (" + max8 + ", " + max3 + ", " + gate.MaxPlayers + ")");
            gate.AddBan("Lena", "76561198000000002", "");
            gate.AddBan("Troll", "", "203.0.113.9");
            var again = new PublicGate { BanFile = gate.BanFile };
            Check(again.Bans().Count == 2 && again.BannedAs("lena", "", "") != null && again.BannedAs("Other", "76561198000000002", "") != null
                  && again.BannedAs("Other", "", "203.0.113.9") != null && again.BannedAs("Other", "1", "203.0.113.10") == null, "bans: kept in the file, by name, Steam id or address");

            // 3. who comes in, over TCP
            int port = 28193;
            var relay = new Relay();
            relay.Admit = (p, m) => MainForm.VersionAdmit(m.Payload) ?? gate.Admit(p, () => MainForm.OthersConnected(relay, p), q => relay.TrySend(q, Msg.Make("admitwait", "MPFever", "{}")));
            relay.Start(port);
            var all = new List<Joiner>();
            Joiner Join(string name)
            {
                var j = new Joiner { C = new Client() };
                j.C.Denied += d => j.Denied = d;
                j.C.Waiting += () => Interlocked.Increment(ref j.Waits);
                j.C.Connect("127.0.0.1", port, name);
                all.Add(j);
                return j;
            }
            string Reason(Joiner j) => j.Denied != null && j.Denied.TryGetValue("reason", out var r) ? r as string : null;
            bool Leave(Joiner j) { j.C.Dispose(); return Wait(() => relay.AdmittedCount == 0); }
            try
            {
                // options off: a banned player comes in, as in 0.5.14
                var lena = Join("Lena");
                Check(Wait(() => relay.AdmittedCount == 1) && lena.Denied == null && lena.Waits == 0, "options off: everybody comes in (the ban list not read)");
                Leave(lena);

                opts = "join_bans=1";
                var lena2 = Join("LENA");
                Check(Wait(() => lena2.Denied != null) && Reason(lena2) == "banned" && lena2.Denied.ContainsKey("game"), "ban list on: a banned name refused (" + Reason(lena2) + ")");
                var max = Join("Max");
                Check(Wait(() => relay.AdmittedCount == 1) && max.Denied == null, "ban list on: the others come in");

                // a public game: 2 players at most here, the host counted
                opts = "join_bans=1;public=1;public.max=2";
                var zoe = Join("Zoe");
                Check(Wait(() => zoe.Denied != null) && Reason(zoe) == "full" && Convert.ToString(zoe.Denied["max"]) == "2", "public game: full (" + Reason(zoe) + ")");
                Leave(max);

                // the host lets every arrival in by hand: the arrival waits, told so, and is not a player before the answer
                opts = "join_approve=1";
                var ann = Join("Ann");
                Check(Wait(() => gate.Waiting().Length == 1 && ann.Waits > 0) && relay.AdmittedCount == 0 && gate.Waiting()[0].StartsWith("Ann#"), "approval: the arrival waits, told so");
                Check(gate.Answer("Ann", true) && Wait(() => relay.AdmittedCount == 1) && ann.Denied == null && gate.Waiting().Length == 0, "approval: let in");
                // (the waiting notices are not session messages: the link counts from the admission)
                Check(ann.C.Link.Rx == 0, "approval: the notices not counted in the session link (" + ann.C.Link.Rx + ")");
                var bob = Join("Bob");
                Check(Wait(() => gate.Waiting().Length == 1) && gate.Answer(gate.Waiting()[0], false) && Wait(() => bob.Denied != null) && Reason(bob) == "refused", "approval: refused (" + Reason(bob) + ")");
                // a player let in that comes back is not asked again
                Leave(ann);
                var ann2 = Join("Ann");
                Check(Wait(() => relay.AdmittedCount == 1) && gate.Waiting().Length == 0 && ann2.Waits == 0, "approval: a player let in comes back without asking");
                // the places of a public game are checked before asking
                opts = "join_approve=1;public=1;public.max=2";
                var dan = Join("Dan");
                Check(Wait(() => dan.Denied != null) && Reason(dan) == "full" && dan.Waits == 0, "approval: a full game refuses before asking");
                Leave(ann2);
                // a player kicked is asked again
                gate.Forget("ann");
                var ann3 = Join("Ann");
                Check(Wait(() => gate.Waiting().Length == 1) && gate.Answer("Ann", false) && Wait(() => ann3.Denied != null), "approval: a kicked player is asked again");
                // no answer in time: refused; the session's end refuses those still waiting
                opts = "join_approve=1";
                gate.AskSeconds = 1;
                var cid = Join("Cid");
                Check(Wait(() => cid.Denied != null) && Reason(cid) == "refused", "approval: no answer in time, refused");
                gate.AskSeconds = 30;
                var eve = Join("Eve");
                Check(Wait(() => gate.Waiting().Length == 1), "approval: waiting again");
                gate.EndSession();
                Check(Wait(() => eve.Denied != null) && Reason(eve) == "refused" && gate.Waiting().Length == 0, "approval: the session's end refuses those waiting");
            }
            finally
            {
                foreach (var j in all) try { j.C.Dispose(); } catch { }
                relay.Dispose();
            }

            // 4. the ban taken back; the refusals told to the player
            Check(gate.RemoveBan("lena") && gate.BannedAs("Lena", "", "") == null && gate.Bans().Count == 1, "bans: one taken back");
            try { Directory.Delete(dir, true); } catch { }
            string Text(string reason, bool game) => MainForm.DeniedText(new Dictionary<object, object> { ["reason"] = reason, ["max"] = 4.0, ["game"] = game });
            string fallback = Text("nothing", true);
            Check(new[] { Text("banned", true), Text("refused", true), Text("kicked", true), Text("full", true) }.All(t => t != fallback && t.Length > 10)
                  && Text("kicked", true) != Text("kicked", false) && Text("full", true).Contains("4") && Text("full", true) != Text("full", false), "refusals of a player's game told to the player");
            return ok;
        }
    }
}
