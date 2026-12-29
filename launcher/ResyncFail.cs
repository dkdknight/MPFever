using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Text;

namespace MPFever
{
    /// <summary>(0.9.14, the plan's S1; #666, #667) A resynchronisation's load that closes the game. laura's game (the host) wrote
    /// a copy of the session the game itself could not read ("While getting JoiningFuture: type = class std::length_error, what =
    /// vector too long", then the crash handler): every game of the session closed on it. MPFever went back to its window and
    /// kept nothing of it: the bad copy stayed the newest savegame, the host hosted it again (one more crash) and the player
    /// who joined received it twice (two more), an evening lost. When the game closes with an error and its log ends with such
    /// a failed load of the resynchronisation's copy (or of the copy a player received at its join), MPFever now takes that copy
    /// out of the savegame folders (kept in the reports folder for the problem report, the last two), and tells the player in
    /// its window not to host it again and which automatic savegame of the session to go on from (MainForm.ResyncLoadFailed).
    /// Nothing else changes: no load is retried, nothing is sent. MPFEVER_RESYNCFAIL=0: as before.</summary>
    static class ResyncFail
    {
        public static bool On => Environment.GetEnvironmentVariable("MPFEVER_RESYNCFAIL") != "0";

        /// <summary>The failed copies kept (the older ones are deleted).</summary>
        public const int Kept = 2;

        public static string KeepDir => Reporter.ReportsDir;

        /// <summary>The savegame of the failed load a game's log ends with, when it is a resynchronisation's copy ("MPFever resync",
        /// "MPFever resync <player>"), or null: the last "Loading game from file" names it and "While getting JoiningFuture"
        /// comes after it, less than <see cref="MaxLoadSeconds"/> later by the lines' own times (laura's and rafael's came 3 to
        /// 4 s after the load's first line: the load's own failure, not an error of hours later in a game that had loaded).
        /// A load that failed earlier and was followed by another load is not this one.</summary>
        public static string FailedSave(string log)
        {
            if (string.IsNullOrEmpty(log)) return null;
            const string from = "Loading game from file ";
            int f = log.LastIndexOf(from, StringComparison.Ordinal);
            if (f < 0) return null;
            int e = log.IndexOf('\n', f);
            if (e < 0) return null;
            string save = log.Substring(f + from.Length, e - f - from.Length).Trim();
            if (!save.StartsWith("MPFever resync", StringComparison.Ordinal) || save.Length > 120 || save.IndexOfAny(Path.GetInvalidFileNameChars()) >= 0) return null;
            int w = log.IndexOf("While getting JoiningFuture:", e, StringComparison.Ordinal);
            if (w < 0) return null;
            DateTime? t0 = Stamp(log, f), t1 = Stamp(log, w);
            if (t0 == null || t1 == null || t1.Value < t0.Value || (t1.Value - t0.Value).TotalSeconds > MaxLoadSeconds) return null;
            return save;
        }

        /// <summary>The longest a load is given to fail, from its first line in the game's log.</summary>
        public const int MaxLoadSeconds = 600;

        /// <summary>The time at the head of the log line that holds that position ("[2026-12-24 16:03:07Z - ..."), or null.</summary>
        static DateTime? Stamp(string log, int at)
        {
            int b = at <= 0 ? 0 : log.LastIndexOf('\n', at - 1) + 1;
            if (b + 20 > log.Length || log[b] != '[') return null;
            return DateTime.TryParseExact(log.Substring(b + 1, 19), "yyyy-MM-dd HH:mm:ss", CultureInfo.InvariantCulture, DateTimeStyles.None, out var t) ? t : (DateTime?)null;
        }

        /// <summary>The end of a log file the game may still hold.</summary>
        public static string Tail(string path, int bytes = 2 << 20)
        {
            try
            {
                if (path == null || !File.Exists(path)) return null;
                using (var fs = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite))
                {
                    long start = Math.Max(0, fs.Length - bytes);
                    fs.Seek(start, SeekOrigin.Begin);
                    var buf = new byte[fs.Length - start];
                    int n = 0, r;
                    while (n < buf.Length && (r = fs.Read(buf, n, buf.Length - n)) > 0) n += r;
                    return Encoding.UTF8.GetString(buf, 0, n);
                }
            }
            catch { return null; }
        }

        /// <summary>Takes the savegame out of the savegame folders: its newest file goes to keepDir as failed-resync-<time>.sav, the
        /// same copy in another folder (a received game is written in each) is deleted, a file of another size is left alone.
        /// The last <see cref="Kept"/> kept files stay. The kept file's path, or null (no such file, or it could not be moved:
        /// it stays where it was).</summary>
        public static string SetAside(IEnumerable<string> saveDirs, string save, string keepDir, DateTime now, Action<string> note = null)
        {
            var files = saveDirs.Select(d => Path.Combine(d, save + ".sav")).Where(File.Exists).OrderByDescending(File.GetLastWriteTimeUtc).ToList();
            if (files.Count == 0) return null;
            long len = new FileInfo(files[0]).Length;
            string kept = null;
            try
            {
                Directory.CreateDirectory(keepDir);
                string stem = Path.Combine(keepDir, "failed-resync-" + now.ToString("yyyyMMdd-HHmmss", CultureInfo.InvariantCulture)), to = stem + ".sav";
                for (int k = 2; File.Exists(to); k++) to = stem + "-" + k.ToString(CultureInfo.InvariantCulture) + ".sav";
                File.Move(files[0], to);
                kept = to;
            }
            catch (Exception e) { note?.Invoke("failed resynchronisation copy not set aside (" + e.GetType().Name + "): it stays in the savegame folder"); return null; }
            foreach (var f in files.Skip(1))
                try { if (new FileInfo(f).Length == len) File.Delete(f); } catch { }
            try
            {
                // (by name without ".sav": the time, then "-2" for a second one of the same second, in the order they were made)
                foreach (var old in Directory.GetFiles(keepDir, "failed-resync-*.sav").OrderByDescending(Path.GetFileNameWithoutExtension, StringComparer.Ordinal).Skip(Kept))
                    try { File.Delete(old); } catch { }
            }
            catch { }
            return kept;
        }

        /// <summary>The newest automatic savegame of a session on this PC ("autosave_<world>_MPFever 1" or "... 2", see
        /// MainForm.HostAutosaveName) written since that time: its name and when it was written, or null.</summary>
        public static string LastAutosave(IEnumerable<string> saveDirs, DateTime since, out DateTime when)
        {
            when = DateTime.MinValue;
            string best = null;
            foreach (var d in saveDirs)
                try
                {
                    foreach (var f in Directory.GetFiles(d, "autosave_*.sav"))
                    {
                        string n = Path.GetFileNameWithoutExtension(f);
                        if (!n.EndsWith("_MPFever 1", StringComparison.Ordinal) && !n.EndsWith("_MPFever 2", StringComparison.Ordinal)) continue;
                        var t = File.GetLastWriteTime(f);
                        if (t < since || new FileInfo(f).Length == 0) continue;
                        if (best == null || t > when) { best = n; when = t; }
                    }
                }
                catch { }
            return best;
        }
    }
}
