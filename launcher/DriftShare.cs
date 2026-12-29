using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Threading;

namespace MPFever
{
    /// <summary>(0.9.13) The drift files of every game, kept on every PC at each kept drift.
    ///
    /// Of the 38 resynchronisations of the 0.9.11 reports, 5 could not be read because the report held the host's logs only
    /// (#637 resyncs 1, 2 and 4, #641 resyncs 3 and 4). Both reports were made "after a crash of the game" of the host: when the
    /// game closes MPFever leaves the session first (LeaveOnGameExit: the relay closed, every connection gone), then asks whether
    /// to make a report, so the report had nobody left to ask (GatherOthers found no session and said nothing). The same for a
    /// player whose game crashed (#263), and for anybody who left before the report was made.
    ///
    /// What tells a drift is two games' files of the same check. They now travel when the drift is kept, not when a report is
    /// made: the host's "hash" message names the check every game keeps (dkeep=1, see DriftKeepField) and a "drift_req" {check}
    /// goes with it; each player's MPFever waits for its game's files of that check (the mod's dump sdump_drift_c&lt;check&gt;.txt,
    /// the native rings drift_&lt;check&gt;_ops/steps.txt, ids_&lt;check&gt;.txt, the vehicles, the epochs, the end of mod.log), zips
    /// them with the personal data taken out as in a report, and sends them to the host in "drift_bin" parts; the host sends its
    /// own to every player. Each side stores them in its session folder, players_drift\&lt;name&gt;\c&lt;check&gt;\, which a report
    /// takes like the rest of the folder: a report made after a crash, or by one player alone, holds both sides of every kept
    /// drift. Budget: 8 MB a zip (about 1.6 MB on a middle-sized world), the first check and the last 3 of each player kept.
    /// Off with the reports' sharing (reportshare=0, MPFEVER_REPORTSHARE=0: neither sent nor asked) or MPFEVER_DRIFTSHARE=0.</summary>
    sealed partial class MainForm
    {
        internal const long DriftShareMax = 8L * 1024 * 1024;
        internal const int DriftShareKeep = 4;
        internal static bool DriftShareOn() => Environment.GetEnvironmentVariable("MPFEVER_DRIFTSHARE") != "0" && ReportShareOn();

        readonly Dictionary<string, byte[][]> driftParts = new Dictionary<string, byte[][]>(StringComparer.OrdinalIgnoreCase);

        /// <summary>The files of one check in a session folder, the most telling first (the zip stops at its budget).</summary>
        internal static List<string> DriftShareFiles(string dir, int check)
        {
            var names = new[]
            {
                "sdump_drift_c" + check + ".txt", "drift_" + check + "_steps.txt", "drift_" + check + "_ops.txt", "ids_" + check + ".txt",
                // (0.9.14, #692: D8) who sent the script events and the script commands of the last steps (the mod's SDUMP.src)
                "drift_" + check + "_src.txt",
                "vdump_drift_c" + check + ".txt", "sdump_epochs_c" + check + ".txt",
            };
            return names.Select(n => Path.Combine(dir, n)).Where(File.Exists).ToList();
        }

        static long SizeOf(string f) { try { return new FileInfo(f).Length; } catch { return -1; } }

        /// <summary>Waits for a game's files of a check: the mod's dump there, the native ring's file whole (the same size at two
        /// looks, 2 s apart), then a few seconds for ids_&lt;check&gt;.txt; `seconds` at most. True when the dump came.</summary>
        internal static bool DriftShareWait(string dir, int check, int seconds, Func<bool> stop = null)
        {
            var until = DateTime.UtcNow.AddSeconds(seconds);
            var dump = Path.Combine(dir, "sdump_drift_c" + check + ".txt");
            var ops = Path.Combine(dir, "drift_" + check + "_ops.txt");
            var ids = Path.Combine(dir, "ids_" + check + ".txt");
            long last = -2; DateTime? whole = null;
            while (DateTime.UtcNow < until && (stop == null || !stop()))
            {
                if (File.Exists(dump))
                {
                    long s = SizeOf(ops);
                    if (s > 0 && s == last) { if (whole == null) whole = DateTime.UtcNow; }
                    else whole = null;
                    last = s;
                    if (whole != null && (File.Exists(ids) || DateTime.UtcNow - whole.Value > TimeSpan.FromSeconds(6))) return true;
                }
                Thread.Sleep(seconds > 4 ? 2000 : 100);
            }
            return File.Exists(dump);
        }

        /// <summary>The zip of one check's files of a session folder (null: none there), the text cleaned as in a report, mod.log's
        /// end with them; a file that would take the zip over `max` is left out and named in left.txt.</summary>
        internal static byte[] DriftSharePack(string dir, int check, long max)
        {
            var files = DriftShareFiles(dir, check);
            if (files.Count == 0) return null;
            var ms = new MemoryStream();
            var left = new List<string>();
            using (var z = new ZipArchive(ms, ZipArchiveMode.Create, true))
            {
                void Put(string path, string name, long tail)
                {
                    long before = ms.Length;
                    try
                    {
                        // (measured apart first: an entry once written cannot be taken back out of the zip)
                        var one = new MemoryStream();
                        using (var zz = new ZipArchive(one, ZipArchiveMode.Create, true))
                        using (var src = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete))
                        using (var dst = zz.CreateEntry(name, CompressionLevel.Optimal).Open())
                        {
                            if (tail > 0 && src.Length > tail) src.Seek(src.Length - tail, SeekOrigin.Begin);
                            Redact.Copy(src, dst);
                        }
                        if (before + one.Length > max) { left.Add(name + " (" + (SizeOf(path) >> 10) + " KB: over the budget of " + (max >> 20) + " MB)"); return; }
                        using (var back = new ZipArchive(new MemoryStream(one.ToArray()), ZipArchiveMode.Read))
                        using (var from = back.Entries[0].Open())
                        using (var to = z.CreateEntry(name, CompressionLevel.Optimal).Open())
                            from.CopyTo(to);
                    }
                    catch (Exception e) { left.Add(name + " (" + e.Message + ")"); }
                }
                foreach (var f in files) Put(f, Path.GetFileName(f), 0);
                var log = Path.Combine(dir, "mod.log");
                if (File.Exists(log)) Put(log, "mod_tail.log", 256 * 1024);
                if (left.Count > 0)
                    using (var w = new StreamWriter(z.CreateEntry("left.txt").Open())) foreach (var l in left) w.WriteLine(l);
            }
            return ms.ToArray();
        }

        /// <summary>A name of a drift file as it is stored: no folder, one of the kinds sent, text only.</summary>
        internal static bool DriftShareName(string name)
        {
            if (string.IsNullOrEmpty(name) || name != Path.GetFileName(name) || name.Contains("..") || name.IndexOfAny(Path.GetInvalidFileNameChars()) >= 0) return false;
            var n = name.ToLowerInvariant();
            if (!(n.EndsWith(".txt") || n.EndsWith(".log"))) return false;
            return n.StartsWith("sdump_drift_c") || n.StartsWith("sdump_epochs_c") || n.StartsWith("drift_") || n.StartsWith("ids_") || n.StartsWith("vdump_drift_")
                || n == "mod_tail.log" || n == "left.txt";
        }

        /// <summary>A player's zip of a check stored in this session folder: players_drift\&lt;name&gt;\c&lt;check&gt;\; then that
        /// player's first check and last ones kept (`keep` in all). Returns how many files were written.</summary>
        internal static int DriftShareStore(string sessionDir, string who, int check, byte[] zip, int keep = DriftShareKeep)
        {
            if (sessionDir == null || !Directory.Exists(sessionDir) || zip == null || check < 0) return 0;
            var player = Path.Combine(sessionDir, "players_drift", Reporter.SafeName(who));
            var dir = Path.Combine(player, "c" + check.ToString(CultureInfo.InvariantCulture));
            int n = 0; long total = 0;
            using (var src = new ZipArchive(new MemoryStream(zip), ZipArchiveMode.Read))
                foreach (var e in src.Entries)
                {
                    if (!DriftShareName(e.FullName)) continue;
                    // (what a zip claims is not trusted: 64 MB of text at most for one check)
                    if (e.Length > 32L * 1024 * 1024 || (total += e.Length) > 64L * 1024 * 1024) break;
                    Directory.CreateDirectory(dir);
                    using (var from = e.Open())
                    using (var to = new FileStream(Path.Combine(dir, e.FullName), FileMode.Create, FileAccess.Write))
                        from.CopyTo(to);
                    n++;
                }
            try
            {
                var kept = Directory.GetDirectories(player, "c*")
                    .Select(d => new { d, k = int.TryParse(Path.GetFileName(d).Substring(1), NumberStyles.None, CultureInfo.InvariantCulture, out var k) ? k : -1 })
                    .Where(x => x.k >= 0).OrderBy(x => x.k).ToList();
                // (the first one stays: the session's first drift; then the latest ones)
                while (kept.Count > Math.Max(2, keep)) { try { Directory.Delete(kept[1].d, true); } catch { } kept.RemoveAt(1); }
            }
            catch { }
            return n;
        }

        /// <summary>The session folder of this MPFever's game: the host's, or a player's (the autotest runs both in one MPFever).</summary>
        string DriftShareDir(bool asHost)
        {
            var host = hostGame?.Dir;
            if (asHost && host != null) return host;
            return games.Select(g => g.Dir).FirstOrDefault(d => d != null && Directory.Exists(d) && (asHost || d != host));
        }

        /// <summary>This game's files of a check, sent in parts through `send` once they are there (a thread of its own).</summary>
        void SendDriftFiles(int check, string me, Action<Msg> send, bool asHost)
        {
            int gen = sessionGen;
            new Thread(() =>
            {
                try
                {
                    var dir = DriftShareDir(asHost);
                    if (dir == null) return;
                    DriftShareWait(dir, check, 60, () => gen != sessionGen);
                    var bytes = DriftSharePack(dir, check, DriftShareMax);
                    if (bytes == null || gen != sessionGen) return;
                    int n = Math.Max(1, (bytes.Length + ReportPart - 1) / ReportPart);
                    for (int i = 0; i < n; i++)
                    {
                        int len = Math.Min(ReportPart, bytes.Length - i * ReportPart);
                        send(Msg.MakeBinary("drift_bin", me, "[\"check\"]=" + check + ",[\"i\"]=" + i + ",[\"n\"]=" + n, bytes, i * ReportPart, len));
                    }
                    // (the launcher's log only, in English like the other diagnostic lines: no text to translate)
                    Log.W(string.Format(CultureInfo.InvariantCulture, "drift diagnostic: the files of check {0} sent to the others ({1:0.00} MB)", check, bytes.Length / 1048576.0));
                }
                catch (Exception e) { Log.W("drift files of check " + check + ": " + e.Message); }
            }) { IsBackground = true, Name = "Drift files of check " + check }.Start();
        }

        /// <summary>The host named a check to keep: every player is asked for its files of it, the host's own go to every player.</summary>
        void DriftShareAsk(int check)
        {
            var r = relay;
            if (r == null || !DriftShareOn()) return;
            try
            {
                r.Broadcast(Msg.Make("drift_req", hostName, "{[\"check\"]=" + check + "}"));
                SendDriftFiles(check, hostName, x => relay?.Broadcast(x), true);
            }
            catch (Exception e) { Log.W("drift files asked: " + e.Message); }
        }

        /// <summary>A part of somebody's drift files: stored once whole. `who`: the connection's name (the host's for a player).</summary>
        void OnDriftPart(Msg m, string who, bool asHost)
        {
            if (!DriftShareOn() || m.Data == null || string.IsNullOrEmpty(who)) return;
            var h = LuaLit.Parse(m.Payload) as Dictionary<object, object>;
            if (h == null) return;
            int N(string k) => h.TryGetValue(k, out var v) && v != null && int.TryParse(Convert.ToString(v, CultureInfo.InvariantCulture), NumberStyles.Integer, CultureInfo.InvariantCulture, out var x) ? x : -1;
            int check = N("check"), i = N("i"), n = N("n");
            if (check < 0 || n < 1 || n > DriftShareMax / ReportPart + 1 || i < 0 || i >= n) return;
            byte[] all = null;
            lock (driftParts)
            {
                var key = who + "|" + check;
                // (one check of a player at a time, a few players: what never became whole does not pile up)
                if (driftParts.Count > 16) driftParts.Clear();
                if (!driftParts.TryGetValue(key, out var parts) || parts.Length != n) driftParts[key] = parts = new byte[n][];
                parts[i] = m.Data;
                if (parts.All(p => p != null))
                {
                    all = new byte[parts.Sum(p => (long)p.Length)];
                    int at = 0;
                    foreach (var p in parts) { Buffer.BlockCopy(p, 0, all, at, p.Length); at += p.Length; }
                    driftParts.Remove(key);
                }
            }
            if (all == null) return;
            try
            {
                var dir = DriftShareDir(asHost);
                int k = DriftShareStore(dir, who, check, all);
                Log.W("drift diagnostic: the files of check " + check + " received from " + who + " (" + k + " files, kept for a report)");
                // (0.9.14, #693 #696 #697: V1) which vehicle and which value differ between this game and that one, see VehicleCheck.cs
                if (VehCheckOn()) try { VehicleCheckLog(dir, who, check, asHost); } catch (Exception e) { Log.W("vehicles of check " + check + ": " + e.Message); }
            }
            catch (Exception e) { Log.W("drift files of " + who + ": " + e.Message); }
        }

        /// <summary>What a report made with nobody left to ask says in players.txt (null: nothing to say).</summary>
        internal static string DriftShareNote(bool sessionLeft, IEnumerable<string> sessionDirs)
        {
            if (!sessionLeft) return null;
            var have = new List<string>();
            foreach (var d in sessionDirs.Where(x => x != null))
                try
                {
                    var root = Path.Combine(d, "players_drift");
                    if (Directory.Exists(root))
                        foreach (var p in Directory.GetDirectories(root))
                            have.Add(Path.GetFileName(p) + " (" + string.Join(", ", Directory.GetDirectories(p, "c*").Select(Path.GetFileName).OrderBy(x => x.Length).ThenBy(x => x)) + ")");
                }
                catch { }
            return "The session was left before this report was made (the game closed or crashed: MPFever leaves the session then): the other players' reports could not be asked for. "
                + (have.Count > 0 ? "Their drift files, sent at each kept drift, are in session/<folder>/players_drift/: " + string.Join("; ", have) + "."
                    : "No drift files of the other players were received in this session (no kept drift, an MPFever before 0.9.13, or the sharing off).");
        }
    }
}
