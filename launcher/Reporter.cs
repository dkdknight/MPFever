using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.RegularExpressions;
using Microsoft.Win32;
using static MPFever.L;

namespace MPFever
{
    /// <summary>"Report a problem": every file a bug report needs, in one zip, and a GitHub issue ready to send.
    /// The zip goes to reports\ next to MPFever.exe and is shown in the Explorer; the browser opens a new issue of
    /// github.com/dkdknight/MPFever with its title and text filled in (version, game build, company mode, players, sync
    /// state, processor), and the text is also put on the clipboard. The player drags the zip into the issue and sends it:
    /// GitHub lets nobody create an issue or attach a file without an account of their own (a key shipped in MPFever would
    /// let anyone post anything in the project's name), so the last click is theirs.
    /// The game rewrites its log (stdout.txt) each time it starts: MPFever copies it into the session folder when the game
    /// closes, and the previous one into logs\ before it starts the game.</summary>
    static class Reporter
    {
        public static string ReportsDir => Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "reports");
        public static string LogsDir => Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "logs");
        /// <summary>GitHub's limit for a file attached to an issue.</summary>
        const long AttachLimit = 25L * 1024 * 1024;
        /// <summary>Files larger than this are left out of the zip (savegames, census dumps): the text says so.</summary>
        const long FileLimit = 20L * 1024 * 1024;
        /// <summary>Text logs larger than FileLimit: their last TextTailLimit bytes go in (up to TextReadLimit; larger ones are left out).</summary>
        const long TextTailLimit = 60L * 1024 * 1024;
        const long TextReadLimit = 2048L * 1024 * 1024;

        /// <summary>The game's crash_dump folders (one per Steam account that played it), the newest first.</summary>
        public static List<string> CrashDumpDirs()
        {
            var list = new List<string>();
            try
            {
                var steam = GameInstall.SteamPath();
                var userdata = steam == null ? null : Path.Combine(steam, "userdata");
                if (userdata != null && Directory.Exists(userdata))
                    foreach (var u in Directory.GetDirectories(userdata))
                    {
                        var d = Path.Combine(u, GameInstall.AppId, "local", "crash_dump");
                        if (Directory.Exists(d)) list.Add(d);
                    }
                // (0.9.20, #723: a GOG copy whose main menu had no Multiplayer card. Its report held three launcher logs and nothing
                // of the game: GOG's and Epic's copies keep their data in %APPDATA%\Transport Fever 3, read only once the game
                // had given its savegame folders, which it does when a game is loaded. MPFEVER_REPORTAPPDATA=0: as before)
                var other = OtherStoresDump();
                if (other != null) list.Add(other);
                // (next to the savegame folders the game gave, wherever it keeps its data: issue #80's report had no game log)
                lock (GameInstall.GameSaveDirs)
                    foreach (var s in GameInstall.GameSaveDirs)
                    {
                        var parent = Path.GetDirectoryName(s.TrimEnd('\\', '/'));
                        var d = parent == null ? null : Path.Combine(parent, "crash_dump");
                        if (d != null && Directory.Exists(d) && !list.Any(x => string.Equals(Path.GetFullPath(x), Path.GetFullPath(d), StringComparison.OrdinalIgnoreCase))) list.Add(d);
                    }
            }
            catch { }
            return list.OrderByDescending(d => LastWrite(Path.Combine(d, "stdout.txt"))).ToList();
        }

        /// <summary>(0.9.20, #723) The crash_dump folder of the copies Steam does not install (GOG, Epic), or null. `appData`: the
        /// self-test's.</summary>
        internal static string OtherStoresDump(string appData = null)
        {
            if (Environment.GetEnvironmentVariable("MPFEVER_REPORTAPPDATA") == "0") return null;
            var root = appData ?? Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData);
            if (string.IsNullOrEmpty(root)) return null;
            var d = Path.Combine(root, "Transport Fever 3", "crash_dump");
            return Directory.Exists(d) ? d : null;
        }

        static DateTime LastWrite(string f) { try { return File.Exists(f) ? File.GetLastWriteTimeUtc(f) : DateTime.MinValue; } catch { return DateTime.MinValue; } }

        /// <summary>The game's log as it is now (the newest stdout.txt), or null.</summary>
        /// <summary>(0.7.3) Waits (at most `seconds`) until a file the game is writing is done: not empty, and the same size for a
        /// second.</summary>
        public static void WaitWritten(string path, int seconds)
        {
            var end = DateTime.UtcNow.AddSeconds(seconds);
            long last = -1;
            while (DateTime.UtcNow < end)
            {
                long len = 0;
                try { len = new FileInfo(path).Length; } catch { return; }
                if (len > 0 && len == last) return;
                last = len;
                System.Threading.Thread.Sleep(1000);
            }
        }

        public static string GameLog() =>CrashDumpDirs().Select(d => Path.Combine(d, "stdout.txt")).FirstOrDefault(File.Exists);

        /// <summary>Before the game starts: the log of its previous run is kept (logs\stdout-previous.txt), the game
        /// rewrites stdout.txt at its start.</summary>
        public static void KeepPreviousGameLog()
        {
            try
            {
                var f = GameLog();
                if (f == null) return;
                Directory.CreateDirectory(LogsDir);
                File.Copy(f, Path.Combine(LogsDir, "stdout-previous.txt"), true);
            }
            catch (Exception e) { Log.Dim("report: " + e.Message); }
        }

        /// <summary>The game closed: its log goes into the session folder (complete only now).</summary>
        public static void KeepGameLog(string sessionDir)
        {
            try
            {
                var f = GameLog();
                if (f != null && sessionDir != null && Directory.Exists(sessionDir)) File.Copy(f, Path.Combine(sessionDir, "stdout.txt"), true);
            }
            catch (Exception e) { Log.Dim("report: " + e.Message); }
        }

        /// <summary>(0.9.14, #666 #667) What the game's log says of a savegame the game could not load, or null. laura's and
        /// rafael's games (2026-12-24 17:01 to 17:05) closed four times on the resynchronisation's copy of the host's game:
        /// "Loading game from file MPFever resync", then "While getting JoiningFuture: type = class std::length_error, what =
        /// vector too long". The reports said "crash" and nothing else: the load that failed, the savegame and the error had to
        /// be found by reading the log. The last such line of the log, with the savegame named by the last "Loading game from
        /// file" line before it. MPFEVER_REPORTLOADFAIL=0: none (ReportSummary).</summary>
        public static string LoadFailure(string log)
        {
            if (string.IsNullOrEmpty(log)) return null;
            const string mark = "While getting JoiningFuture:";
            int at = log.LastIndexOf(mark, StringComparison.Ordinal);
            if (at < 0) return null;
            int eol = log.IndexOfAny(new[] { '\r', '\n' }, at);
            string what = log.Substring(at + mark.Length, (eol < 0 ? log.Length : eol) - at - mark.Length).Trim();
            // ("type = class std::length_error, what = vector too long" -> "std::length_error: vector too long")
            var m = System.Text.RegularExpressions.Regex.Match(what, @"^type = (?:class |struct )?(.*?), what = (.*)$");
            if (m.Success) what = m.Groups[1].Value.Trim() + ": " + m.Groups[2].Value.Trim();
            if (what.Length > 200) what = what.Substring(0, 200);
            // (the line's own time: "[2026-12-24 16:03:10Z - WARNING ...")
            int sol = log.LastIndexOfAny(new[] { '\r', '\n' }, at) + 1;
            var stamp = System.Text.RegularExpressions.Regex.Match(log.Substring(sol, at - sol), @"^\[(\d{4}-\d\d-\d\d \d\d:\d\d:\d\dZ?)");
            const string from = "Loading game from file ";
            int lf = log.LastIndexOf(from, at, StringComparison.Ordinal);
            string save = null;
            if (lf >= 0)
            {
                int e2 = log.IndexOfAny(new[] { '\r', '\n' }, lf);
                save = log.Substring(lf + from.Length, (e2 < 0 ? log.Length : e2) - lf - from.Length).Trim();
                if (save.Length > 120) save = save.Substring(0, 120);
            }
            return "the game could not load " + (string.IsNullOrEmpty(save) ? "a savegame" : "'" + save + "'") + " (" + what + ")"
                + (stamp.Success ? " at " + stamp.Groups[1].Value : "")
                + (save != null && save.StartsWith("MPFever resync", StringComparison.Ordinal) ? ": the resynchronisation's copy of the host's game (the file is wanted: MPFever keeps it as reports\\failed-resync-<time>.sav on that PC, see the launcher's log)" : "");
        }

        /// <summary>(0.9.14) LoadFailure of the game's log now, or of the previous run's ("... (the game's previous run)"), or
        /// null. The end of each file only (8 MB: the line is written as the game closes).</summary>
        public static string LoadFailureNow()
        {
            string Tail(string path)
            {
                try
                {
                    if (path == null || !File.Exists(path)) return null;
                    using (var fs = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite))
                    {
                        long start = Math.Max(0, fs.Length - (8L << 20));
                        fs.Seek(start, SeekOrigin.Begin);
                        var buf = new byte[fs.Length - start];
                        int n = 0, r;
                        while (n < buf.Length && (r = fs.Read(buf, n, buf.Length - n)) > 0) n += r;
                        return Encoding.UTF8.GetString(buf, 0, n);
                    }
                }
                catch { return null; }
            }
            var now = LoadFailure(Tail(GameLog()));
            if (now != null) return now;
            var before = LoadFailure(Tail(Path.Combine(LogsDir, "stdout-previous.txt")));
            return before != null ? before + " (the game's previous run)" : null;
        }

        /// <summary>(0.9.14, D5) 0xCFFFFFFF is the exit code of a game that no longer answered and was closed (24 kept reports
        /// end with it: 10 after an assertion, 5 after "Possible hang detected", 5 after an error caught earlier). MPFever
        /// called them crashes whenever an older crash file of the same run existed (#687: a mod's error caught at 19:09, the
        /// game closed at 19:23), and the crash summary shown was that older error's. What the report says instead, or null
        /// for another exit code. newestDump: when the newest crash file was written; gameEnd: when the game's log was last.</summary>
        public const int HangExitCode = unchecked((int)0xCFFFFFFF);
        public const string HangWords = "the game did not answer and was closed (code 0xCFFFFFFF)";
        public static string HangNote(int? exitCode, DateTime? newestDump, DateTime? gameEnd)
        {
            if (exitCode != HangExitCode) return null;
            if (newestDump == null) return HangWords + ": no crash file";
            string at = newestDump.Value.ToString("HH:mm:ss", CultureInfo.InvariantCulture);
            if (gameEnd != null && (gameEnd.Value - newestDump.Value).TotalSeconds > 60)
                return HangWords + ": no crash file of that moment (the newest one is from " + at + ", "
                    + Math.Round((gameEnd.Value - newestDump.Value).TotalMinutes).ToString(CultureInfo.InvariantCulture) + " min before the game's last line: an earlier error the game went on after; game/crash_summary.txt is that error's)";
            return HangWords + "; a crash file was written at " + at + " (game/crash_summary.txt)";
        }

        /// <summary>(0.9.14, D5) HangNote for this PC's files now: the newest crash file of the last two days, the game's log.</summary>
        public static string HangNoteNow(int? exitCode)
        {
            if (exitCode != HangExitCode) return null;
            DateTime? dump = null, end = null;
            foreach (var d in CrashDumpDirs().Take(1))
                try
                {
                    var f = Directory.GetFiles(d, "*.dmp").OrderByDescending(File.GetLastWriteTimeUtc).FirstOrDefault();
                    if (f != null && File.GetLastWriteTime(f) > DateTime.Now.AddDays(-2)) dump = File.GetLastWriteTime(f);
                }
                catch { }
            try { var log = GameLog(); if (log != null) end = File.GetLastWriteTime(log); } catch { }
            return HangNote(exitCode, dump, end);
        }

        /// <summary>Did the game crash after <paramref name="since"/>? (a crash dump written since, and its log does not end with
        /// the game's normal shutdown: the game writes dumps of its own while it loads, at Steam events and when it quits,
        /// and every normal close was reported as a crash)</summary>
        public static bool CrashedSince(DateTime since, string sessionDir = null, int? exitCode = null, bool otherGame = false)
        {
            // (0.7.5) Two games of one Steam account on one PC write one log (the game's stdout.txt in its crash_dump folder),
            // and the game writes dumps of its own (at its load, at Steam events): the user's client game, closed normally on
            // 2026-10-29 08:45:57 while the host's game on the same PC still ran, was reported as crashed (the log's last lines
            // were the host's, no "Normal shutdown" yet; a dump of its load). A game that ended with code 0 while another game
            // ran beside it is not taken for a crash. MPFEVER_SHAREDLOGOLD=1: as before
            if (otherGame && exitCode == 0 && Environment.GetEnvironmentVariable("MPFEVER_SHAREDLOGOLD") != "1")
            {
                Log.Dim("report: the game ended with code 0, another game ran on this PC (one log for both): not a crash");
                return false;
            }
            bool dump = false;
            foreach (var d in CrashDumpDirs())
                try { if (Directory.GetFiles(d, "*.dmp").Any(f => File.GetLastWriteTime(f) > since)) dump = true; } catch { }
            if (!dump) return false;
            try
            {
                var log = sessionDir != null ? Path.Combine(sessionDir, "stdout.txt") : null;
                if (log == null || !File.Exists(log)) log = GameLog();
                if (log != null && File.Exists(log) && File.GetLastWriteTime(log) > since)
                {
                    using (var fs = new FileStream(log, FileMode.Open, FileAccess.Read, FileShare.ReadWrite))
                    {
                        long from = Math.Max(0, fs.Length - 4096);
                        fs.Seek(from, SeekOrigin.Begin);
                        var buf = new byte[fs.Length - from];
                        int n = fs.Read(buf, 0, buf.Length);
                        if (Encoding.UTF8.GetString(buf, 0, n).Contains("Normal shutdown")) return false;
                    }
                }
            }
            catch { }
            return true;
        }

        /// <summary>(0.7.5) How many Transport Fever 3 processes run on this PC besides the one of id `exceptPid` (-1: none).</summary>
        public static int OtherGamesRunning(int exceptPid)
        {
            try
            {
                int n = 0;
                foreach (var p in System.Diagnostics.Process.GetProcessesByName("TransportFever3"))
                    try { if (p.Id != exceptPid && !p.HasExited) n++; } catch { } finally { p.Dispose(); }
                return n;
            }
            catch { return 0; }
        }

        [DllImport("kernel32.dll")] static extern bool IsProcessorFeaturePresent(int feature);

        /// <summary>(0.8.4, #254 #262) What runs on this PC when the report is made: the games of Transport Fever 3 (with their start
        /// times), Steam, and whether MPFever runs as administrator (a game started by an MPFever with other rights than Steam's
        /// closes at once with code 53, as does a second game while one already runs).</summary>
        internal static string RunningNow()
        {
            var parts = new List<string>();
            try
            {
                var tf = Process.GetProcessesByName("TransportFever3");
                var since = tf.Select(p => { try { return p.StartTime.ToString("yyyy-MM-dd HH:mm", CultureInfo.InvariantCulture); } catch { return "?"; } }).ToList();
                parts.Add("Transport Fever 3 running " + tf.Length + (tf.Length > 0 ? " (started " + string.Join(", ", since) + ")" : ""));
                foreach (var p in tf) p.Dispose();
            }
            catch { parts.Add("Transport Fever 3 running ?"); }
            try { var st = Process.GetProcessesByName("steam"); parts.Add("Steam " + (st.Length > 0 ? "running" : "NOT running")); foreach (var p in st) p.Dispose(); }
            catch { parts.Add("Steam ?"); }
            try
            {
                using (var id = System.Security.Principal.WindowsIdentity.GetCurrent())
                    parts.Add("MPFever as administrator " + (new System.Security.Principal.WindowsPrincipal(id).IsInRole(System.Security.Principal.WindowsBuiltInRole.Administrator) ? "yes" : "no"));
            }
            catch { parts.Add("MPFever as administrator ?"); }
            return string.Join(", ", parts);
        }

        /// <summary>The processor, and whether it has AVX2 (the C library's maths then take their FMA3 versions: two players
        /// with and without them may compute some values a little differently).</summary>
        public static string Processor()
        {
            string name = "?";
            try { name = (Registry.GetValue(@"HKEY_LOCAL_MACHINE\HARDWARE\DESCRIPTION\System\CentralProcessor\0", "ProcessorNameString", "?") as string ?? "?").Trim(); } catch { }
            string avx2 = "?";
            try { avx2 = IsProcessorFeaturePresent(40) ? "AVX2/FMA3 yes" : "AVX2/FMA3 no"; } catch { }
            return name + " (" + Environment.ProcessorCount + " threads, " + avx2 + ")";
        }

        /// <summary>Windows' name and build, from the registry (Environment.OSVersion says 6.2 to a program without a
        /// manifest, whatever the Windows).</summary>
        public static string WindowsVersion()
        {
            try
            {
                const string k = @"HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows NT\CurrentVersion";
                var name = Registry.GetValue(k, "ProductName", null) as string;
                var build = Registry.GetValue(k, "CurrentBuild", null) as string;
                var ubr = Registry.GetValue(k, "UBR", null);
                // (Windows 11 still names itself Windows 10 there: its builds start at 22000)
                if (name != null && int.TryParse(build, out var b) && b >= 22000) name = name.Replace("Windows 10", "Windows 11");
                if (name != null) return name + " (build " + build + (ubr != null ? "." + ubr : "") + ")";
            }
            catch { }
            return "Windows " + Environment.OSVersion.Version;
        }

        /// <summary>The game build: TransportFever3.exe's link timestamp, with its name when known.</summary>
        public static string GameBuild(string gameDir)
        {
            try
            {
                var exe = Path.Combine(gameDir ?? "", "TransportFever3.exe");
                if (!File.Exists(exe)) return "?";
                using (var f = File.OpenRead(exe))
                {
                    var b = new byte[1024];
                    f.Read(b, 0, b.Length);
                    int pe = BitConverter.ToInt32(b, 0x3c);
                    uint stamp = BitConverter.ToUInt32(b, pe + 8);
                    // (0.8.17, #407: GOG's executable of 40425 is known too)
                    string known = stamp == 0x6b226566 ? "40464" : stamp == 0x6b226695 ? "40464 GOG" : stamp == 0x6b22663a ? "40464 Epic" : stamp == 0x6af6fd97 ? "40444" : stamp == 0x6ad9ce10 ? "40425" : stamp == 0x6ad9e27e ? "40425 GOG" : stamp == 0x6ad0e4e5 ? "40423" : stamp == 0x6ac50427 ? "40420" : stamp == 0x6ab69fe5 ? "40408" : "unknown build";
                    // (0.7.7, issue #135: a GOG copy, build 40393, read "unknown build (6ab3eec7)": the game's own log says which,
                    // and whether Steam installed it. MPFEVER_REPORTBUILD=0: as before)
                    string extra = "";
                    if (Environment.GetEnvironmentVariable("MPFEVER_REPORTBUILD") != "0")
                    {
                        if (known == "unknown build") { var n = BuildInLog(GameLog()); if (n != null) extra += ", build " + n + " in the game's log"; }
                        if (GameInstall.NotSteamCopy(gameDir)) extra += ", NOT a Steam copy (GOG or another store)";
                    }
                    return known + " (" + stamp.ToString("x8") + extra + ")";
                }
            }
            catch { return "?"; }
        }

        /// <summary>(0.7.7) This game's build as the host and the players tell it to each other (MainForm.BuildWarning):
        /// "stamp|number|store", the exe's link stamp (what tells two builds apart), its build number (known stamps, else the
        /// game's log, else "?") and "steam" or "other" (a copy Steam did not install). "" when the game is not found. Kept
        /// while the exe does not change (it goes with every lobby message).</summary>
        internal static string BuildTag(string gameDir)
        {
            try
            {
                var exe = Path.Combine(gameDir ?? "", "TransportFever3.exe");
                if (!File.Exists(exe)) return "";
                var key = exe + "|" + File.GetLastWriteTimeUtc(exe).Ticks;
                lock (buildTagCache) if (buildTagCache.TryGetValue(key, out var hit)) return hit;
                uint stamp;
                using (var f = File.OpenRead(exe))
                {
                    var b = new byte[1024];
                    f.Read(b, 0, b.Length);
                    int pe = BitConverter.ToInt32(b, 0x3c);
                    stamp = BitConverter.ToUInt32(b, pe + 8);
                }
                string known = stamp == 0x6b226566 || stamp == 0x6b226695 || stamp == 0x6b22663a ? "40464" : stamp == 0x6af6fd97 ? "40444" : stamp == 0x6ad9ce10 || stamp == 0x6ad9e27e ? "40425" : stamp == 0x6ad0e4e5 ? "40423" : stamp == 0x6ac50427 ? "40420" : stamp == 0x6ab69fe5 ? "40408" : null;
                var tag = stamp.ToString("x8") + "|" + (known ?? BuildInLog(GameLog()) ?? "?") + "|" + (GameInstall.NotSteamCopy(gameDir) ? "other" : "steam");
                // (an unknown build whose number the log does not give yet: not kept, the log may have it at the next call)
                if (!tag.Contains("|?|")) lock (buildTagCache) buildTagCache[key] = tag;
                return tag;
            }
            catch { return ""; }
        }
        static readonly Dictionary<string, string> buildTagCache = new Dictionary<string, string>();

        /// <summary>(0.8.17, #407) Whose executable a build stamp is: "Steam", "GOG", or null (not known).</summary>
        internal static string BuildFlavor(string stamp)
        {
            switch ((stamp ?? "").ToLowerInvariant())
            {
                case "6b226566": case "6af6fd97": case "6ad9ce10": case "6ad0e4e5": case "6ac50427": case "6ab69fe5": return "Steam";   // (0.9.2: 6af6fd97 = 40444; 0.9.11: 6b226566 = 40464)
                case "6ad9e27e": case "6b226695": return "GOG";   // (0.9.20: 6b226695 = GOG's 40464)
                case "6b22663a": return "Epic";   // (0.9.20: Epic's 40464)
                default: return null;
            }
        }

        /// <summary>(0.7.7) The build the game's log names at its start ("Starting up build version: 40393"), or null.</summary>
        internal static string BuildInLog(string logPath)
        {
            try
            {
                if (string.IsNullOrEmpty(logPath) || !File.Exists(logPath)) return null;
                using (var fs = new FileStream(logPath, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete))
                using (var r = new StreamReader(fs))
                {
                    for (int i = 0; i < 60; i++)
                    {
                        var line = r.ReadLine();
                        if (line == null) break;
                        var m = System.Text.RegularExpressions.Regex.Match(line, @"Starting up build version: (\d+)");
                        if (m.Success) return m.Groups[1].Value;
                    }
                }
            }
            catch { }
            return null;
        }

        /// <summary>(0.7.17, #195) What MPFever's report service takes (serverlist\Reports.cs MaxReport, 32 MB), with a margin.</summary>
        internal const long ServiceLimit = 31L * 1024 * 1024;

        /// <summary>(0.7.17, #195: CowboyPilot's report of three players, 32 MB, refused by the service: he was asked for a link and
        /// none came) A report over the service's limit: the largest text logs (the players' reports inside it too) cut to their
        /// last half, one after the other, until it fits (16 cuts at most). Returns the cuts made ("name: kept KB"), empty when
        /// nothing was cut. MPFEVER_REPORTTRIM=0: as before.</summary>
        public static List<string> Shrink(string zip, long max)
        {
            var cuts = new List<string>();
            if (Environment.GetEnvironmentVariable("MPFEVER_REPORTTRIM") == "0") return cuts;
            if (Environment.GetEnvironmentVariable("MPFEVER_REPORTFIT") != "0") return Fit(zip, max);
            for (int round = 0; round < 16; round++)
            {
                long size;
                try { size = new FileInfo(zip).Length; } catch { return cuts; }
                if (size <= max) return cuts;
                var bytes = File.ReadAllBytes(zip);
                var cut = CutLargest(ref bytes);
                if (cut == null) return cuts;
                File.WriteAllBytes(zip, bytes);
                cuts.Add(cut);
            }
            return cuts;
        }

        /// <summary>One file of a report, or of a player's report.zip inside it (Outer: that zip's name, else null).</summary>
        sealed class Part
        {
            public string Outer, Name, Same;
            public long Packed, Size;
            public int Act;   // 1: shortened (ShrinkText), 2: left out
            public string Path => Outer == null ? Name : Outer + " > " + Name;
            public string File => Name.Substring(Name.Replace((char)92, '/').LastIndexOf('/') + 1).ToLowerInvariant();
        }

        /// <summary>(0.9.19, #714) A report over `max` made to fit, whatever it holds. Until 0.9.18 the largest log was halved 16 times at
        /// most: a report with dozens of files of half a megabyte stayed too large, was not sent, and its player was asked to
        /// attach 32 MB by hand, more than GitHub takes (Kevin, 2027-01-01: no logs at all). In this order, until it fits:
        ///   1. the files that are there twice, the same to the last byte: one is kept (a drift dump is in the session of the player
        ///      who made it and in players_drift of the others: 13.7 MB of the 33 MB of #677). Nothing is lost;
        ///   2. the logs over 256 KB packed, the largest first (ShrinkText: their chatter, then their first half);
        ///   3. the drifts kept between the first and the last check, whole (every player's files of that check), the oldest first;
        ///   4. the logs over 64 KB, then the drift dumps over 64 KB (read from their start: shortened last);
        ///   5. any other file, the largest first; never report.txt, players.txt or the crash's summary.
        /// What was done is in left_out.txt. MPFEVER_REPORTFIT=0: as before.</summary>
        static List<string> Fit(string zip, long max)
        {
            var cuts = new List<string>();
            long size;
            try { size = new FileInfo(zip).Length; } catch { return cuts; }
            if (size <= max) return cuts;
            var bytes = File.ReadAllBytes(zip);
            long goal = max - Math.Min(16384, max / 32);   // (room for left_out.txt)
            var said = new List<string>();
            var twice = Twice(bytes, Parts(bytes));
            if (twice.Count > 0)
            {
                bytes = Apply(bytes, twice, null);
                cuts.Add(twice.Count + " identical copies left out (" + (twice.Sum(p => p.Packed) >> 10) + " KB)");
                foreach (var p in twice) said.Add(p.Path + ": the same file as " + p.Same);
            }
            // (each turn shortens or leaves out at least one file, so this ends by itself; the bound is for a zip that would not shrink)
            for (int turn = 0; turn < 200 && bytes.Length > goal; turn++)
            {
                var todo = NextCuts(Parts(bytes), bytes.Length - goal);
                if (todo.Count == 0) break;
                var notes = new List<string>();
                bytes = Apply(bytes, todo, notes);
                cuts.AddRange(notes);
                said.AddRange(notes);
            }
            using (var ms = new MemoryStream())
            {
                ms.Write(bytes, 0, bytes.Length);
                using (var z = new ZipArchive(ms, ZipArchiveMode.Update, true))
                using (var w = new StreamWriter(z.CreateEntry("left_out.txt", CompressionLevel.Optimal).Open(), new UTF8Encoding(false)))
                {
                    w.Write("The report was over what the report service takes (" + (size >> 10) + " KB, " + (max >> 10) + " KB at most). Made smaller:\r\n");
                    foreach (var l in said) w.Write("  " + l + "\r\n");
                }
                bytes = ms.ToArray();
            }
            File.WriteAllBytes(zip, bytes);
            return cuts;
        }

        static List<Part> Parts(byte[] zipBytes)
        {
            var r = new List<Part>();
            using (var ms = new MemoryStream(zipBytes))
            using (var z = new ZipArchive(ms, ZipArchiveMode.Read))
                foreach (var e in z.Entries)
                {
                    if (e.FullName.EndsWith("report.zip", StringComparison.OrdinalIgnoreCase))
                        try
                        {
                            var inner = new List<Part>();
                            using (var im = new MemoryStream(ReadEntry(e)))
                            using (var iz = new ZipArchive(im, ZipArchiveMode.Read))
                                foreach (var ie in iz.Entries) inner.Add(new Part { Outer = e.FullName, Name = ie.FullName, Packed = ie.CompressedLength, Size = ie.Length });
                            r.AddRange(inner);
                            continue;
                        }
                        catch { }
                    r.Add(new Part { Name = e.FullName, Packed = e.CompressedLength, Size = e.Length });
                }
            return r;
        }

        /// <summary>The copies of files the report holds twice, byte for byte (over 4 KB), to leave out. Kept: the file in the folder of
        /// the player who made it rather than in players_drift, then the report's own rather than a player's report inside it.</summary>
        static List<Part> Twice(byte[] zipBytes, List<Part> parts)
        {
            var r = new List<Part>();
            var groups = parts.Where(p => p.Size > 4096 && Sendable(p)).GroupBy(p => p.Size).Where(g => g.Count() > 1).ToList();
            var sums = new Dictionary<Part, string>();
            using (var sha = System.Security.Cryptography.SHA256.Create())
            using (var ms = new MemoryStream(zipBytes))
            using (var z = new ZipArchive(ms, ZipArchiveMode.Read))
                foreach (var byOuter in groups.SelectMany(g => g).GroupBy(p => p.Outer))
                {
                    if (byOuter.Key == null) { foreach (var p in byOuter) sums[p] = Convert.ToBase64String(sha.ComputeHash(ReadEntry(z.GetEntry(p.Name)))); continue; }
                    using (var im = new MemoryStream(ReadEntry(z.GetEntry(byOuter.Key))))
                    using (var iz = new ZipArchive(im, ZipArchiveMode.Read))
                        foreach (var p in byOuter) sums[p] = Convert.ToBase64String(sha.ComputeHash(ReadEntry(iz.GetEntry(p.Name))));
                }
            foreach (var g in sums.GroupBy(k => k.Value).Where(g => g.Count() > 1))
            {
                var same = g.Select(k => k.Key).OrderBy(p => p.Name.Contains("players_drift") ? 1 : 0).ThenBy(p => p.Path.StartsWith("players/", StringComparison.OrdinalIgnoreCase) ? 1 : 0).ThenBy(p => p.Path, StringComparer.Ordinal).ToList();
                foreach (var p in same.Skip(1)) { p.Act = 2; p.Same = same[0].Path; r.Add(p); }
            }
            return r;
        }

        static bool Sendable(Part p) => p.File != "report.txt" && p.File != "players.txt" && p.File != "crash_summary.txt" && p.File != "left_out.txt";

        /// <summary>The check of a kept drift a file belongs to (players_drift\&lt;name&gt;\c&lt;check&gt;\..., sdump_drift_c&lt;check&gt;.txt,
        /// drift_&lt;check&gt;_ops.txt, ids_&lt;check&gt;.txt), or -1.</summary>
        internal static int DriftCheck(string name)
        {
            var m = Regex.Match((name ?? "").Replace((char)92, '/'), @"(?:/players_drift/[^/]+/c(\d{1,9})/[^/]+|(?:^|/)(?:(?:sdump_drift|vdump_drift|sdump_epochs)_c(\d{1,9})\.txt|drift_(\d{1,9})_\w+\.txt|ids_(\d{1,9})\.txt))$", RegexOptions.IgnoreCase);
            if (!m.Success) return -1;
            for (int i = 1; i < m.Groups.Count; i++) if (m.Groups[i].Success) return int.Parse(m.Groups[i].Value, CultureInfo.InvariantCulture);
            return -1;
        }

        /// <summary>What to make smaller now, for about `over` bytes: the first kind (see Fit) that has something left.</summary>
        static List<Part> NextCuts(List<Part> parts, long over)
        {
            var logs = parts.Where(p => TrimmableText(p.Name) && Sendable(p) && !DriftDump(p.Name)).ToList();
            var r = Largest(logs, 256 * 1024, over);
            if (r.Count > 0) return r;
            var checks = parts.Where(p => DriftCheck(p.Name) >= 0).GroupBy(p => DriftCheck(p.Name)).OrderBy(g => g.Key).ToList();
            if (checks.Count > 2)
            {
                long saved = 0;
                foreach (var g in checks.Skip(1).Take(checks.Count - 2))
                {
                    if (saved >= over) break;
                    foreach (var p in g) { p.Act = 2; saved += p.Packed; r.Add(p); }
                }
                return r;
            }
            r = Largest(logs, 64 * 1024, over);
            if (r.Count > 0) return r;
            r = Largest(parts.Where(p => TrimmableText(p.Name) && Sendable(p) && DriftDump(p.Name)).ToList(), 64 * 1024, over);
            if (r.Count > 0) return r;
            long left = 0;
            foreach (var p in parts.Where(Sendable).OrderByDescending(p => p.Packed))
            {
                if (left >= over) break;
                p.Act = 2; left += p.Packed; r.Add(p);
            }
            return r;
        }

        /// <summary>The largest files of `from` over `floor` to halve, for about `over` bytes: none under half of the largest (it comes at a later turn).</summary>
        static List<Part> Largest(List<Part> from, long floor, long over)
        {
            var r = new List<Part>();
            long saved = 0, top = from.Count == 0 ? 0 : from.Max(p => p.Packed);
            foreach (var p in from.Where(p => p.Packed >= floor && p.Packed >= top / 2).OrderByDescending(p => p.Packed))
            {
                if (saved >= over) break;
                p.Act = 1; saved += p.Packed / 2; r.Add(p);
            }
            return r;
        }

        /// <summary>The zip with these files shortened or left out, written once for all of them (a player's report.zip inside too).</summary>
        static byte[] Apply(byte[] zipBytes, List<Part> parts, List<string> notes)
        {
            using (var ms = new MemoryStream())
            {
                ms.Write(zipBytes, 0, zipBytes.Length);
                using (var z = new ZipArchive(ms, ZipArchiveMode.Update, true))
                    foreach (var g in parts.GroupBy(p => p.Outer).ToList())
                    {
                        if (g.Key == null) { foreach (var p in g) ApplyOne(z, p, notes); continue; }
                        var e = z.GetEntry(g.Key);
                        using (var im = new MemoryStream())
                        {
                            var data = ReadEntry(e);
                            im.Write(data, 0, data.Length);
                            using (var iz = new ZipArchive(im, ZipArchiveMode.Update, true)) foreach (var p in g) ApplyOne(iz, p, notes);
                            e.Delete();
                            using (var to = z.CreateEntry(g.Key, CompressionLevel.NoCompression).Open()) { im.Position = 0; im.CopyTo(to); }
                        }
                    }
                return ms.ToArray();
            }
        }

        static void ApplyOne(ZipArchive z, Part p, List<string> notes)
        {
            var e = z.GetEntry(p.Name);
            if (e == null) return;
            if (p.Act == 2)
            {
                e.Delete();
                if (notes != null) notes.Add(p.Path + ": left out (" + (p.Packed >> 10) + " KB)");
                return;
            }
            var data = ShrinkText(p.Name, ReadEntry(e), out string how);
            e.Delete();
            using (var to = z.CreateEntry(p.Name, CompressionLevel.Optimal).Open()) to.Write(data, 0, data.Length);
            if (notes != null) notes.Add(p.Path + ": " + how);
        }

        /// <summary>(0.8.16, #359) The drift dumps (sdump_drift*, drift_*, native_drift.txt): what the first drift looked like, read
        /// from their start (the towns come first). Cut last: every other text is cut before them (Kasper/Eier's #359 report kept only
        /// the end of both games' first-drift dumps, alike, the towns' part gone). MPFEVER_REPORTKEEPDRIFT=0: cut as any text.</summary>
        internal static bool DriftDump(string name)
        {
            if (Environment.GetEnvironmentVariable("MPFEVER_REPORTKEEPDRIFT") == "0") return false;
            string n = name.Replace((char)92, '/');
            n = n.Substring(n.LastIndexOf('/') + 1).ToLowerInvariant();
            return n.StartsWith("sdump_drift") || n.StartsWith("sdump_epochs") || n.StartsWith("drift_") || n.StartsWith("load_diag_") || n == "native_drift.txt" || n.StartsWith("vdump_drift") || n.StartsWith("ids_");
        }

        internal static bool TrimmableText(string name) =>
            Regex.IsMatch(name, @"\.(log|txt)$", RegexOptions.IgnoreCase) && !name.EndsWith("report.txt", StringComparison.OrdinalIgnoreCase)
            && !name.EndsWith("players.txt", StringComparison.OrdinalIgnoreCase);

        static byte[] ReadEntry(ZipArchiveEntry e)
        {
            using (var es = e.Open()) using (var b = new MemoryStream()) { es.CopyTo(b); return b.ToArray(); }
        }

        /// <summary>The largest text entry (by its packed size) of the zip, or of a player's report.zip in it, cut to its last half;
        /// the zip's bytes changed in place. The entry's name and how much was kept, or null when no text entry is left to cut.</summary>
        static string CutLargest(ref byte[] zipBytes)
        {
            string best = null, bestInner = null;
            long bestLen = 0;
            // (0.8.16, #359) first every text but the drift dumps; those only when nothing else is left to cut
            for (int pass = 0; pass < 2 && (best == null || bestLen < 64 * 1024); pass++)
            {
                best = null; bestInner = null; bestLen = 0;
                bool dumpsToo = pass == 1;
                using (var ms = new MemoryStream(zipBytes))
                using (var z = new ZipArchive(ms, ZipArchiveMode.Read))
                    foreach (var e in z.Entries)
                    {
                        if (TrimmableText(e.FullName) && (dumpsToo || !DriftDump(e.FullName)) && e.CompressedLength > bestLen) { best = e.FullName; bestInner = null; bestLen = e.CompressedLength; }
                        if (e.FullName.EndsWith("report.zip", StringComparison.OrdinalIgnoreCase))
                            try
                            {
                                using (var im = new MemoryStream(ReadEntry(e)))
                                using (var inner = new ZipArchive(im, ZipArchiveMode.Read))
                                    foreach (var ie in inner.Entries)
                                        if (TrimmableText(ie.FullName) && (dumpsToo || !DriftDump(ie.FullName)) && ie.CompressedLength > bestLen) { best = e.FullName; bestInner = ie.FullName; bestLen = ie.CompressedLength; }
                            }
                            catch { }
                    }
            }
            if (best == null || bestLen < 64 * 1024) return null;
            string note;
            using (var ms = new MemoryStream())
            {
                ms.Write(zipBytes, 0, zipBytes.Length);
                using (var z = new ZipArchive(ms, ZipArchiveMode.Update, true))
                {
                    var e = z.GetEntry(best);
                    var data = ReadEntry(e);
                    if (bestInner == null)
                    {
                        data = ShrinkText(best, data, out string how);
                        note = best + ": " + how;
                    }
                    else
                    {
                        using (var im = new MemoryStream())
                        {
                            im.Write(data, 0, data.Length);
                            int keptLen;
                            string innerHow;
                            using (var iz = new ZipArchive(im, ZipArchiveMode.Update, true))
                            {
                                var ie = iz.GetEntry(bestInner);
                                var kept = ShrinkText(bestInner, ReadEntry(ie), out innerHow);
                                keptLen = kept.Length;
                                ie.Delete();
                                using (var to = iz.CreateEntry(bestInner, CompressionLevel.Optimal).Open()) to.Write(kept, 0, kept.Length);
                            }
                            data = im.ToArray();
                            note = best + " > " + bestInner + ": " + innerHow + " (" + (keptLen >> 10) + " KB)";
                        }
                    }
                    e.Delete();
                    using (var to = z.CreateEntry(best, CompressionLevel.Optimal).Open()) to.Write(data, 0, data.Length);
                }
                zipBytes = ms.ToArray();
            }
            return note;
        }

        /// <summary>(0.9.7, #473) The lines of a session's in.log / out.log that a report over the limit leaves out first: the clocks,
        /// the speeds and the tools' previews, more than half of those logs (#487: 3.9 MB of 7.1 MB), and never what was played.</summary>
        internal static readonly string[] Chatter = { "clock", "peerclock", "perf", "preview" };
        internal const string CondensedHead = "[MPFever: the clock, peerclock, perf and preview lines were left out, the report was over the report service's limit]\r\n";

        /// <summary>(0.9.7, #473) A text entry made smaller for a report over the limit. An in.log or out.log not condensed yet loses
        /// its chatter lines first (Chatter: every action, build and check kept, from the start of the session); any other text, or
        /// a log condensed already or with little chatter, keeps its last half (HalfTail). JS's report of #473 held only the end of
        /// its logs: the mod's builds refused in the pause, 40 minutes earlier, were cut away with the clocks around them.
        /// MPFEVER_REPORTCONDENSE=0: the last half at once, as before.</summary>
        internal static byte[] ShrinkText(string name, byte[] data, out string how)
        {
            var file = (name ?? "").Replace((char)92, '/');
            file = file.Substring(file.LastIndexOf('/') + 1).ToLowerInvariant();
            if ((file == "in.log" || file == "out.log") && Environment.GetEnvironmentVariable("MPFEVER_REPORTCONDENSE") != "0")
            {
                var c = Condense(data);
                if (c != null)
                {
                    how = "its clock, peerclock, perf and preview lines left out (" + (data.Length >> 10) + " KB -> " + (c.Length >> 10) + " KB)";
                    return c;
                }
            }
            var t = HalfTail(data);
            how = "its last " + (t.Length >> 10) + " KB kept";
            return t;
        }

        /// <summary>The text without its chatter lines (Chatter, "kind TAB ..."), after a line saying so; null when it was condensed or
        /// cut already, or when that would save less than a tenth of it.</summary>
        internal static byte[] Condense(byte[] data)
        {
            var head = Encoding.ASCII.GetBytes(CondensedHead);
            if (data.Length >= 9 && data[0] == (byte)'[' && Encoding.ASCII.GetString(data, 0, 9) == "[MPFever:") return null;
            var kinds = Chatter.Select(k => Encoding.ASCII.GetBytes(k + "\t")).ToArray();
            using (var o = new MemoryStream())
            {
                o.Write(head, 0, head.Length);
                int start = 0;
                while (start < data.Length)
                {
                    int end = Array.IndexOf(data, (byte)'\n', start);
                    end = end < 0 ? data.Length : end + 1;
                    bool chatter = false;
                    foreach (var k in kinds)
                    {
                        if (end - start < k.Length) continue;
                        int i = 0;
                        while (i < k.Length && data[start + i] == k[i]) i++;
                        if (i == k.Length) { chatter = true; break; }
                    }
                    if (!chatter) o.Write(data, start, end - start);
                    start = end;
                }
                if (o.Length - head.Length > data.Length * 0.9) return null;
                return o.ToArray();
            }
        }

        /// <summary>The last half of a text, from the start of a line, after a line saying it was cut.</summary>
        internal static byte[] HalfTail(byte[] data)
        {
            int from = Math.Max(1, data.Length / 2);
            while (from < data.Length && data[from - 1] != (byte)'\n') from++;
            var head = Encoding.ASCII.GetBytes("[MPFever: the start of this log was cut, the report was over the report service's limit]\r\n");
            var r = new byte[head.Length + data.Length - from];
            Buffer.BlockCopy(head, 0, r, 0, head.Length);
            Buffer.BlockCopy(data, from, r, head.Length, data.Length - from);
            return r;
        }

        sealed class Entry { public string Path, Name; }

        /// <summary>(0.8.6) The sessions of the last hours next to the current ones (the same sessions folder), newest first, two
        /// at most: a game started again (a new session after "back to the main menu", or after a crash) put its folder in place
        /// of the one where the resync happened, and the report held only the later one (#278: Creeper's first session of the
        /// evening, its first resync, was in no report; #272: the first drift). MPFEVER_REPORTEARLIER=0: the current ones only,
        /// as before; MPFEVER_REPORTEARLIER=&lt;hours&gt; (8 by default).</summary>
        public static List<string> EarlierSessions(IEnumerable<string> current)
        {
            string root = null;
            try { root = GameLink.SessionRoot(); } catch { }
            return EarlierSessions(current, root);
        }

        /// <summary>(0.9.14, #696: D9) The same, and with no current session at all the latest ones of the sessions folder `root`
        /// (those that ran: with a mod.log). A dedicated server's report held no session folder and none of the players' drift
        /// files: the server had been stopped ("stop": MPFever starts again as a new process, with no game), the report was made
        /// 5 s later from that new process, and with no current folder nothing was looked for next to it. Its session folder, where
        /// the players' files of four kept drifts were, was in no report. MPFEVER_REPORTNOCURRENT=0: nothing then, as before.</summary>
        public static List<string> EarlierSessions(IEnumerable<string> current, string root)
        {
            var res = new List<string>();
            var sw = Environment.GetEnvironmentVariable("MPFEVER_REPORTEARLIER");
            if (sw == "0") return res;
            double hours = 8;
            if (!string.IsNullOrEmpty(sw) && double.TryParse(sw, NumberStyles.Float, CultureInfo.InvariantCulture, out var h) && h > 0) hours = h;
            try
            {
                var cur = new HashSet<string>(current.Select(d => Path.GetFullPath(d).TrimEnd('\\', '/')), StringComparer.OrdinalIgnoreCase);
                var since = DateTime.Now.AddHours(-hours);
                var parents = cur.Select(Path.GetDirectoryName).Where(p => p != null && Directory.Exists(p)).Distinct(StringComparer.OrdinalIgnoreCase).ToList();
                // ((0.9.14, #696: D9) no current session: the sessions folder itself, the sessions that ran only)
                bool none = cur.Count == 0 && root != null && Directory.Exists(root) && Environment.GetEnvironmentVariable("MPFEVER_REPORTNOCURRENT") != "0";
                if (none) parents.Add(root);
                foreach (var parent in parents)
                {
                    var found = Directory.GetDirectories(parent)
                        .Where(d => !cur.Contains(Path.GetFullPath(d).TrimEnd('\\', '/')))
                        .Where(d => !none || File.Exists(Path.Combine(d, "mod.log")) || NativeOnly(d))
                        .Select(d => new { d, t = LastActivity(d) })
                        .Where(x => x.t >= since)
                        .OrderByDescending(x => x.t)
                        .Take(2)
                        .Select(x => x.d);
                    res.AddRange(found);
                }
            }
            catch { }
            return res.Take(2).ToList();
        }

        /// <summary>(0.9.20, #723) A session whose game started and never came to a map: no mod.log, but the native module's log, the
        /// one that says why the main menu has no Multiplayer card. MPFEVER_REPORTNATIVEONLY=0: left out, as before.</summary>
        static bool NativeOnly(string dir) => Environment.GetEnvironmentVariable("MPFEVER_REPORTNATIVEONLY") != "0" && File.Exists(Path.Combine(dir, "native.log"));

        /// <summary>(0.9.14, #696 #697: D9) The other players' drift files an earlier session received (players_drift\&lt;name&gt;\
        /// c&lt;check&gt;\, see DriftShare.cs), as (path, name under the session's folder). An earlier session gave its top folder's
        /// files only: in #697 the server's folder came as session-earlier/ without the files patri's and Julian's games had sent
        /// it, and patri's vehicles of the check that differed were in no report. Only the kinds of files a drift share stores
        /// (text, cleaned when they were sent and again here). MPFEVER_REPORTEARLIERDRIFT=0: not taken, as before.</summary>
        internal static List<KeyValuePair<string, string>> EarlierPlayersDrift(string dir)
        {
            var res = new List<KeyValuePair<string, string>>();
            if (Environment.GetEnvironmentVariable("MPFEVER_REPORTEARLIERDRIFT") == "0") return res;
            try
            {
                var root = Path.Combine(dir, "players_drift");
                if (!Directory.Exists(root)) return res;
                foreach (var f in Directory.GetFiles(root, "*", SearchOption.AllDirectories))
                {
                    if (!MainForm.DriftShareName(Path.GetFileName(f))) continue;
                    res.Add(new KeyValuePair<string, string>(f, "players_drift/" + f.Substring(root.Length).TrimStart('\\', '/').Replace('\\', '/')));
                }
            }
            catch { }
            return res;
        }

        /// <summary>When a session folder was last written to: its mod.log, else the folder itself.</summary>
        static DateTime LastActivity(string dir)
        {
            try
            {
                var log = Path.Combine(dir, "mod.log");
                if (!File.Exists(log)) log = Path.Combine(dir, "native.log");
                return File.Exists(log) ? File.GetLastWriteTime(log) : Directory.GetLastWriteTime(dir);
            }
            catch { return DateTime.MinValue; }
        }

        /// <summary>The files of an earlier session that a report takes: the logs and the drift diagnostic (no savegame).</summary>
        public static bool EarlierFile(string path)
        {
            var n = Path.GetFileName(path).ToLowerInvariant();
            if (n.StartsWith("ids_") || n.StartsWith("drift_") || n.StartsWith("sdump_drift") || n.StartsWith("vdump_drift") || n.StartsWith("sdump_epochs") || n.StartsWith("load_diag_") || n == "native_drift.txt" || n == "native_load.txt") return true;
            return n == "mod.log" || n == "out.log" || n == "in.log" || n == "native.log" || n == "native_events.log" || n == "results.log"
                || n == "resync_claims.txt" || n == "companies.txt" || n == "identity.txt";
        }

        /// <summary>Writes the zip: the session folders given (the current game's first), the launcher's logs of today and
        /// the previous run's, the game's log (and the previous one), its newest crash dump, and report.txt (what the zip
        /// is, the session's state). Returns the zip's path.</summary>
        public static string Collect(IEnumerable<string> sessionDirs, string summary, out List<string> left)
        {
            left = new List<string>();
            Directory.CreateDirectory(ReportsDir);
            var stamp = DateTime.Now.ToString("yyyyMMdd-HHmmss", CultureInfo.InvariantCulture);
            var zip = FreeName(Path.Combine(ReportsDir, "MPFever-report-" + stamp + ".zip"));
            var files = new List<Entry>();
            var privLeft = new List<string>();
            void Add(string path, string name)
            {
                // ((0.7.13) a crash dump and the session's chat are never put in a report: the dump is the game's memory, with
                // addresses and account numbers that cannot be taken out, the chat is the players' own words. Cowboy Pilot,
                // 2026-11-09. MPFEVER_REPORTDUMP=1 / MPFEVER_REPORTCHAT=1: put in, as before)
                if (Private(name)) { var why = PrivateNote(name); if (!privLeft.Contains(why)) privLeft.Add(why); return; }
                try { if (File.Exists(path)) files.Add(new Entry { Path = path, Name = name.Replace('\\', '/') }); } catch { }
            }
            var current = sessionDirs.Where(d => d != null && Directory.Exists(d)).Distinct().ToList();
            foreach (var dir in current)
                foreach (var f in Directory.GetFiles(dir, "*", SearchOption.AllDirectories))
                    Add(f, "session/" + Path.GetFileName(dir) + "/" + f.Substring(dir.Length).TrimStart('\\', '/'));
            // (0.8.6) the evening's earlier sessions too, their logs and drift files only (see EarlierSessions)
            int earlierTaken = 0;
            foreach (var dir in EarlierSessions(current))
            {
                earlierTaken++;
                foreach (var f in Directory.GetFiles(dir, "*", SearchOption.TopDirectoryOnly).Where(EarlierFile))
                    Add(f, "session-earlier/" + Path.GetFileName(dir) + "/" + Path.GetFileName(f));
                // (0.9.14, #696 #697: D9) and the other players' drift files that session received
                foreach (var pd in EarlierPlayersDrift(dir))
                    Add(pd.Key, "session-earlier/" + Path.GetFileName(dir) + "/" + pd.Value);
            }
            try
            {
                foreach (var f in Directory.GetFiles(LogsDir, "launcher-*.log").OrderByDescending(File.GetLastWriteTimeUtc).Take(3))
                    Add(f, "launcher/" + Path.GetFileName(f));
                Add(Path.Combine(LogsDir, "stdout-previous.txt"), "game/stdout-previous.txt");
            }
            catch { }
            var game = GameLog();
            if (game != null) Add(game, "game/stdout.txt");
            foreach (var d in CrashDumpDirs().Take(1))
                try
                {
                    var dmp = Directory.GetFiles(d, "*.dmp").OrderByDescending(File.GetLastWriteTimeUtc).FirstOrDefault();
                    // (0.7.3) a report made right after the crash got the dump while the game was still writing it: 0 bytes in
                    // issue #130. Waited for until its size is not 0 and stays the same for a second (15 s at most).
                    // MPFEVER_DUMPWAIT=0: as before
                    // ((0.7.15, #174) the dump stays here, its summary goes instead: the error and where it came in the game's code,
                    // see CrashSummary. MPFEVER_CRASHSUMMARY=0: none, as in 0.7.13)
                    bool withSummary = dmp != null && Private(dmp) && Environment.GetEnvironmentVariable("MPFEVER_CRASHSUMMARY") != "0"
                        && File.GetLastWriteTime(dmp) > DateTime.Now.AddDays(-2);
                    if (dmp != null && (!Private(dmp) || withSummary) && Environment.GetEnvironmentVariable("MPFEVER_DUMPWAIT") != "0") WaitWritten(dmp, 15);
                    if (dmp != null && File.GetLastWriteTime(dmp) > DateTime.Now.AddDays(-2)) Add(dmp, "game/" + Path.GetFileName(dmp));
                    if (withSummary)
                    {
                        var text = CrashSummary.Make(dmp, out string why);
                        // (0.9.14, D5) no summary: the report says why (the file's size, its first bytes) instead of nothing
                        if (text == null && why != null) text = "No crash summary: " + why + "\r\n";
                        if (text != null)
                        {
                            var tmp = Path.Combine(Path.GetTempPath(), "mpfever-crash-summary-" + stamp + ".txt");
                            File.WriteAllText(tmp, "dump " + Path.GetFileName(dmp) + ", written " + File.GetLastWriteTime(dmp).ToString("yyyy-MM-dd HH:mm:ss", CultureInfo.InvariantCulture) + "\r\n" + text);
                            Add(tmp, "game/crash_summary.txt");
                        }
                    }
                }
                catch { }
            left.AddRange(privLeft);
            using (var z = ZipFile.Open(zip, ZipArchiveMode.Create))
            {
                var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
                foreach (var e in files)
                {
                    if (!seen.Add(e.Name)) continue;
                    long size = 0;
                    try { size = new FileInfo(e.Path).Length; } catch { continue; }
                    // (a text log larger than that: its end, where the problem is; text packs about ten times smaller. The friends'
                    // reports lost in.log, 27 MB, the builds each game received)
                    bool tail = size > FileLimit && Redact.IsText(e.Name) && size <= TextReadLimit;
                    if (size > FileLimit && !tail) { left.Add(e.Name + " (" + (size >> 20) + " MB)"); continue; }
                    if (tail && size > TextTailLimit) left.Add(e.Name + " (" + (size >> 20) + " MB: only its last " + (TextTailLimit >> 20) + " MB)");
                    try
                    {
                        // (the game may still be writing its logs: read them shared)
                        using (var src = new FileStream(e.Path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete))
                        using (var dst = z.CreateEntry(e.Name, CompressionLevel.Optimal).Open())
                        {
                            if (tail && size > TextTailLimit) src.Seek(size - TextTailLimit, SeekOrigin.Begin);
                            // the text files without what tells who and where the player is (the issues are public)
                            if (Redact.IsText(e.Name)) Redact.Copy(src, dst);
                            else src.CopyTo(dst);
                        }
                    }
                    catch (Exception ex) { left.Add(e.Name + " (" + ex.Message + ")"); }
                }
                var info = z.CreateEntry("report.txt");
                using (var w = new StreamWriter(info.Open(), new UTF8Encoding(false)))
                {
                    w.WriteLine(Redact.Text(summary));
                    // (0.9.14, #696: D9) a report made with no game of this MPFever (a dedicated server stopped and started again)
                    if (current.Count == 0 && earlierTaken > 0)
                        w.WriteLine("No session folder of this MPFever (no game running: a server stopped and started again?): the latest session folders of this PC are in session-earlier/, with the players' drift files they received.");
                    w.WriteLine();
                    w.WriteLine("Personal data removed from the text files: Windows account and PC names in paths, Steam account numbers, public IP addresses, e-mail addresses.");
                    if (left.Count > 0) { w.WriteLine(); w.WriteLine("Left out (too large, unreadable or private):"); foreach (var l in left) w.WriteLine("  " + l); }
                }
            }
            return zip;
        }

        /// <summary>(0.6.5, #109) A name no file has yet: the same one with -2, -3... before its extension. Two reports made in
        /// the same second (the button clicked twice) named the same zip, and the second failed on "the file already exists",
        /// leaving a truncated one (Kev1505in's report of 2026-10-31).</summary>
        public static string FreeName(string path)
        {
            if (!File.Exists(path)) return path;
            var dir = Path.GetDirectoryName(path) ?? "";
            var name = Path.GetFileNameWithoutExtension(path);
            var ext = Path.GetExtension(path);
            for (int i = 2; ; i++)
            {
                var p = Path.Combine(dir, name + "-" + i + ext);
                if (!File.Exists(p)) return p;
            }
        }

        /// <summary>The browser opens a new issue with this title and text; the text is cut to what a link can carry.</summary>
        public static void OpenIssue(string title, string body)
        {
            const int max = 6000;
            if (body.Length > max) body = body.Substring(0, max) + "\n…";
            var url = "https://github.com/" + Updater.Repo + "/issues/new?title=" + Uri.EscapeDataString(title) + "&body=" + Uri.EscapeDataString(body);
            try { Process.Start(new ProcessStartInfo(url) { UseShellExecute = true }); }
            catch (Exception e) { Log.W("report: " + e.Message); }
        }

        /// <summary>(0.7.9) A player's name as a folder of the zip.</summary>
        public static string SafeName(string who)
        {
            var s = new string((who ?? "").Select(ch => char.IsLetterOrDigit(ch) || ch == '-' || ch == '_' || ch == '.' ? ch : '_').ToArray()).Trim('.');
            return s == "" ? "player" : s.Length > 40 ? s.Substring(0, 40) : s;
        }

        /// <summary>(0.7.9) The other players' reports (their zips, by name) put into this one under players\&lt;name&gt;\, and
        /// players.txt saying who sent one and who did not.</summary>
        public static void AddPlayers(string zip, IDictionary<string, byte[]> others, IEnumerable<string> notes)
        {
            using (var z = ZipFile.Open(zip, ZipArchiveMode.Update))
            {
                foreach (var kv in others)
                {
                    var dir = "players/" + SafeName(kv.Key) + "/";
                    try
                    {
                        using (var src = new ZipArchive(new MemoryStream(kv.Value), ZipArchiveMode.Read))
                            foreach (var e in src.Entries)
                            {
                                var name = e.FullName.Replace('\\', '/');
                                if (name.EndsWith("/", StringComparison.Ordinal) || name.Contains("..")) continue;
                                // ((0.7.13) the dump and the chat of a player whose MPFever still sends them: left out here too)
                                if (Private(name)) continue;
                                using (var from = e.Open())
                                using (var to = z.CreateEntry(dir + name, CompressionLevel.Optimal).Open())
                                    from.CopyTo(to);
                            }
                    }
                    catch (Exception ex)
                    {
                        // (not a zip, cut short: kept as it came)
                        using (var to = z.CreateEntry(dir + "report.zip").Open()) to.Write(kv.Value, 0, kv.Value.Length);
                        Log.W("report of " + kv.Key + ": " + ex.Message);
                    }
                }
                var info = z.CreateEntry("players.txt");
                using (var w = new StreamWriter(info.Open(), new UTF8Encoding(false)))
                {
                    w.WriteLine("The other players' reports, asked for when this one was made (MPFever 0.7.9 and later send theirs):");
                    foreach (var n in notes) w.WriteLine("  " + Redact.Text(n));
                }
            }
        }

        /// <summary>(0.7.13) A file never put in a report: a crash dump (*.dmp, the game's memory: IP addresses, Steam numbers
        /// that the text clean-up cannot reach) and the session's chat (chat.txt). MPFEVER_REPORTDUMP=1 / MPFEVER_REPORTCHAT=1:
        /// put in, as before.</summary>
        public static bool Private(string name)
        {
            var n = (name ?? "").Replace('\\', '/');
            var file = n.Substring(n.LastIndexOf('/') + 1);
            if (file.EndsWith(".dmp", StringComparison.OrdinalIgnoreCase)) return Environment.GetEnvironmentVariable("MPFEVER_REPORTDUMP") != "1";
            if (file.Equals("chat.txt", StringComparison.OrdinalIgnoreCase)) return Environment.GetEnvironmentVariable("MPFEVER_REPORTCHAT") != "1";
            return false;
        }

        static string PrivateNote(string name) =>
            name.EndsWith(".dmp", StringComparison.OrdinalIgnoreCase)
                ? "the game's crash dump (never sent: it holds addresses and account numbers; what it says of the crash is in game/crash_summary.txt)"
                : "the session's chat (never sent: the players' own words)";

        /// <summary>(0.7.9) What MPFever's report service answered: the issue it opened (or ""), the file's link (or "").</summary>
        public sealed class Uploaded { public string Issue = "", File = ""; }

        /// <summary>(0.7.9) The body POST /api/report takes: a 4-byte length, the JSON {title, body}, then the zip.</summary>
        public static byte[] UploadBody(string title, string body, byte[] zip)
        {
            var json = new UTF8Encoding(false).GetBytes("{\"title\":" + JsonQ(title) + ",\"body\":" + JsonQ(body) + "}");
            var all = new byte[4 + json.Length + zip.Length];
            BitConverter.GetBytes(json.Length).CopyTo(all, 0);
            json.CopyTo(all, 4);
            zip.CopyTo(all, 4 + json.Length);
            return all;
        }

        static string JsonQ(string s)
        {
            var sb = new StringBuilder("\"");
            foreach (var ch in s ?? "")
            {
                if (ch == '"' || ch == '\\') sb.Append('\\').Append(ch);
                else if (ch == '\n') sb.Append("\\n");
                else if (ch < 0x20) sb.Append("\\u").Append(((int)ch).ToString("x4", CultureInfo.InvariantCulture));
                else sb.Append(ch);
            }
            return sb.Append('"').ToString();
        }

        /// <summary>(0.9.15) Where each piece of total bytes begins, and its length.</summary>
        internal static IEnumerable<KeyValuePair<int, int>> Pieces(int total, int size)
        {
            for (int at = 0; at < total; at += size) yield return new KeyValuePair<int, int>(at, Math.Min(size, total - at));
        }

        /// <summary>(0.7.9) The report sent to MPFever's report service (the server list's PC, see serverlist\Reports.cs).</summary>
        public static Uploaded Upload(string url, string zip, string title, string body)
        {
            var bytes = File.ReadAllBytes(zip);
            if (bytes.Length > 32L * 1024 * 1024) throw new IOException((bytes.Length >> 20) + " MB, over the report service's 32 MB");
            var data = UploadBody(title, body.Length > 19000 ? body.Substring(0, 19000) : body, bytes);
            try { if (System.Net.ServicePointManager.SecurityProtocol != System.Net.SecurityProtocolType.SystemDefault) System.Net.ServicePointManager.SecurityProtocol |= System.Net.SecurityProtocolType.Tls12; } catch { }
            var req = (System.Net.HttpWebRequest)System.Net.WebRequest.Create(url);
            req.Method = "POST";
            // (0.9.15, #702: CF's report of 30 MB never arrived, "the request was aborted: timed out") The whole report was one write,
            // with 120 s for all of it: over 2 Mbit/s of upload needed. Now in pieces of 64 KB, each with its own 120 s, sent as they
            // are written (no copy kept by the request), then 5 minutes for the answer. MPFEVER_REPORTPIECES=0: as before
            bool pieces = Environment.GetEnvironmentVariable("MPFEVER_REPORTPIECES") != "0";
            req.Timeout = pieces ? 300000 : 120000;
            req.ReadWriteTimeout = 120000;
            if (pieces) req.AllowWriteStreamBuffering = false;
            req.UserAgent = "MPFever/" + MainForm.Version;
            req.ContentType = "application/octet-stream";
            req.ServicePoint.Expect100Continue = false;
            req.ContentLength = data.Length;
            using (var s = req.GetRequestStream())
                foreach (var pc in Pieces(data.Length, pieces ? 65536 : data.Length)) s.Write(data, pc.Key, pc.Value);
            string answer;
            try
            {
                using (var resp = (System.Net.HttpWebResponse)req.GetResponse())
                using (var r = new StreamReader(resp.GetResponseStream(), Encoding.UTF8)) answer = r.ReadToEnd();
            }
            catch (System.Net.WebException e) when (e.Response is System.Net.HttpWebResponse hr)
            {
                string why = "HTTP " + (int)hr.StatusCode;
                try { using (var r = new StreamReader(hr.GetResponseStream(), Encoding.UTF8)) if (Json.Parse(r.ReadToEnd()) is Dictionary<string, object> ed && ed.TryGetValue("error", out var ev) && ev is string es) why += ": " + es; } catch { }
                throw new IOException(why);
            }
            var d = Json.Parse(answer) as Dictionary<string, object>;
            if (d == null) throw new IOException("the report service's answer is not JSON");
            if (d.TryGetValue("error", out var er) && er is string ers) throw new IOException(ers);
            var u = new Uploaded();
            if (d.TryGetValue("issue", out var iv) && iv is string ivs && ivs.StartsWith("https://github.com/", StringComparison.Ordinal)) u.Issue = ivs;
            if (d.TryGetValue("file", out var fv) && fv is string fvs && fvs.StartsWith("http", StringComparison.OrdinalIgnoreCase)) u.File = fvs;
            if (u.Issue == "" && u.File == "") throw new IOException("the report service kept nothing");
            return u;
        }

        public static void ShowInExplorer(string file)
        {
            try { Process.Start("explorer.exe", "/select,\"" + file + "\""); }
            catch (Exception e) { Log.W("report: " + e.Message); }
        }

        /// <summary>The issue's text (English: the issues are written in English). (0.7.9) sent: the report service opens the
        /// issue and adds the logs' link itself; link: the logs' link, for an issue the player sends; players: the other players
        /// whose reports are in the zip.</summary>
        public static string IssueBody(string zipName, long zipSize, string summary, bool crashed, string link = null, bool sent = false, List<string> players = null)
        {
            summary = Redact.Text(summary);
            var sb = new StringBuilder();
            sb.AppendLine("### What happened");
            // (0.9.14, D5) a game closed because it no longer answered is not called a crash (the summary says it, see HangNote)
            string crashWords = summary != null && summary.Contains(HangWords) ? "The game did not answer and was closed (code 0xCFFFFFFF)." : "The game crashed.";
            if (sent)
            {
                sb.AppendLine(crashed ? crashWords : "A player sent this report from MPFever.");
                sb.AppendLine("At " + DateTime.Now.ToString("yyyy-MM-dd HH:mm", CultureInfo.InvariantCulture) + " (the player's clock). What they were doing can be added in a comment.");
            }
            else
            {
                sb.AppendLine(crashed ? crashWords + " What was I doing just before:" : "What I did just before (built a station, bulldozed a road, bought a vehicle...):");
                sb.AppendLine();
                sb.AppendLine("At what time (my clock): " + DateTime.Now.ToString("yyyy-MM-dd HH:mm", CultureInfo.InvariantCulture));
                sb.AppendLine("Does it happen again:");
            }
            sb.AppendLine();
            var others = players != null && players.Count > 0 ? " With the reports of " + string.Join(", ", players) + "." : "";
            if (!sent)
            {
                sb.AppendLine("### Logs");
                if (link != null)
                    sb.AppendLine("**Every player's logs:** " + link + others);
                else if (zipSize <= AttachLimit)
                    sb.AppendLine("**Drag `" + zipName + "` here** (MPFever just showed it in the Explorer, in its `reports` folder)." + (others != "" ? others : " The other players can send theirs with the same button."));
                else
                    sb.AppendLine("`" + zipName + "` is " + (zipSize >> 20) + " MB, over GitHub's 25 MB: link to it on Google Drive, Dropbox or WeTransfer.");
                sb.AppendLine("The savegame helps a lot too (over 25 MB: a link).");
            }
            else if (others != "") sb.AppendLine(others.Trim());
            sb.AppendLine();
            sb.AppendLine("### Session");
            sb.AppendLine("```");
            sb.AppendLine(summary.Trim());
            sb.AppendLine("```");
            return sb.ToString();
        }
    }
}

namespace MPFever
{
    /// <summary>What a problem report must not show (the issues are public): the Windows account's and the PC's names in paths,
    /// the Steam account (its number in userdata, its 64-bit id: each becomes a short code, the same throughout one report, so
    /// that the logs can still be followed), public IP addresses (the local and private ones stay: they tell a LAN from the
    /// Internet) and e-mail addresses. The players' names stay: the logs are about them.</summary>
    static class Redact
    {
        static readonly string[] TextExt = { ".log", ".txt", ".lua", ".json", ".csv", ".cfg", ".ini", ".xml", ".md" };
        public static bool IsText(string name) => TextExt.Contains(Path.GetExtension(name).ToLowerInvariant());

        static Regex userPath, machine;
        static readonly Regex userdata = new Regex(@"(?i)(userdata[\\/]+)(\d{3,})", RegexOptions.Compiled);
        static readonly Regex steam64 = new Regex(@"\b7656119\d{10}\b", RegexOptions.Compiled);
        static readonly Regex ipv4 = new Regex(@"(?<![\d.])(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})(?![\d]|\.\d)", RegexOptions.Compiled);
        static readonly Regex ipv6 = new Regex(@"(?i)(?<![0-9a-f:])[23][0-9a-f]{3}(?::[0-9a-f]{0,4}){3,7}(?![0-9a-f:])", RegexOptions.Compiled);
        // (the relay's password and keys, in a settings line or an environment variable echoed by mistake: never in a report)
        static readonly Regex secret = new Regex(@"(?i)\b(relaypw|relaykey|serverpw|serverkey|MPFEVER_RELAYPW|MPFEVER_RELAYKEY|MPFEVER_SERVERPW|MPFEVER_SERVERKEY|MPFEVER_RELAY_PASSWORD|MPFEVER_RELAY_CHECKPOINT_OWNER_KEY|MPFEVER_RELAY_RESUME_WITHOUT_HOST)=(?!\s)\S+", RegexOptions.Compiled);
        static readonly Regex mail = new Regex(@"[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}", RegexOptions.Compiled);
        // (0.9.14, #688) the name of a Linux home folder, as a game under Wine or Proton writes it ("Z:/home/<name>/.local/share/
        // Steam/...", "Z:\home\<name>\...") and as a Linux server does ("/home/<name>/..."). It is not the account Windows
        // programs see there (Proton's is "steamuser"), so it cannot be looked for by its name: whatever follows a folder "home" at
        // the root of a path, up to the next separator, space, quote or punctuation. It stayed in the logs of 9 stored reports.
        static readonly Regex homePath = new Regex(@"(?i)(?<![\w.\-\\/])((?:[a-z]:)?[\\/]+home[\\/]+)([^\\/\s""'<>|*?:,;()\[\]{}=]+)", RegexOptions.Compiled);

        static void Init()
        {
            if (userPath != null) return;
            var names = new List<string>();
            try { names.Add(Environment.UserName); } catch { }
            try
            {
                var home = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
                names.Add(Path.GetFileName(home));
                var sb = new StringBuilder(520);
                if (GetShortPathName(home, sb, sb.Capacity) > 0) names.Add(Path.GetFileName(sb.ToString()));
            }
            catch { }
            var alts = names.Where(n => !string.IsNullOrEmpty(n)).Distinct(StringComparer.OrdinalIgnoreCase).Select(Regex.Escape).ToList();
            // C:\Users\<name>\..., C:/Users/<name>/..., C:\\Users\\<name> (in Lua strings)
            userPath = new Regex(@"(?i)([\\/]+users[\\/]+)(" + (alts.Count > 0 ? string.Join("|", alts) : "(?!x)x") + @")(?=[\\/""'\s]|$)", RegexOptions.Compiled | RegexOptions.Multiline);
            string m = null;
            try { m = Environment.MachineName; } catch { }
            machine = m != null && m.Length >= 4 ? new Regex(@"(?i)(?<![\w-])" + Regex.Escape(m) + @"(?![\w-])", RegexOptions.Compiled) : null;
        }

        [DllImport("kernel32.dll", CharSet = CharSet.Unicode)]
        static extern int GetShortPathName(string path, StringBuilder shortPath, int size);

        static string Code(string what, string v)
        {
            uint h = 2166136261;
            foreach (char c in v) { h ^= c; h *= 16777619; }
            return what + (h % 0xFFFFFF).ToString("x6", CultureInfo.InvariantCulture);
        }

        static bool KeepIp(int a, int b, int c, int d)
        {
            if (a > 255 || b > 255 || c > 255 || d > 255) return true;    // not an address (a version number...)
            if (a == 127 || a == 10 || a == 0 || (a == 192 && b == 168) || (a == 172 && b >= 16 && b <= 31) || (a == 169 && b == 254)) return true;
            if (a == 100 && b >= 64 && b <= 127) return true;               // the provider's shared space (CGNAT): not the player's
            if (a >= 224) return true;                                       // multicast, broadcast
            return false;
        }

        public static string Text(string s)
        {
            if (string.IsNullOrEmpty(s)) return s;
            Init();
            s = userPath.Replace(s, x => x.Groups[1].Value + "user");
            s = homePath.Replace(s, x => x.Groups[1].Value + "user");
            if (machine != null) s = machine.Replace(s, "pc");
            s = userdata.Replace(s, x => x.Groups[1].Value + Code("account-", x.Groups[2].Value));
            s = steam64.Replace(s, x => Code("steam-", x.Value));
            s = ipv4.Replace(s, x => KeepIp(int.Parse(x.Groups[1].Value), int.Parse(x.Groups[2].Value), int.Parse(x.Groups[3].Value), int.Parse(x.Groups[4].Value))
                ? x.Value : Code("ip-", x.Value));
            s = ipv6.Replace(s, x => Code("ipv6-", x.Value.ToLowerInvariant()));
            s = mail.Replace(s, "mail");
            s = secret.Replace(s, x => x.Value.Substring(0, x.Value.IndexOf('=') + 1) + "<secret>");
            return s;
        }

        /// <summary>A text file (read as UTF-8, else as Windows-1252), written back as UTF-8 without the personal data.</summary>
        public static void Copy(Stream src, Stream dst)
        {
            var ms = new MemoryStream();
            src.CopyTo(ms);
            var bytes = ms.ToArray();
            string text;
            try { text = new UTF8Encoding(false, true).GetString(bytes); }
            catch { text = Encoding.GetEncoding(1252).GetString(bytes); }
            var outBytes = new UTF8Encoding(false).GetBytes(Text(text));
            dst.Write(outBytes, 0, outBytes.Length);
        }
    }
}
