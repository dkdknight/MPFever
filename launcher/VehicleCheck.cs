using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Text.RegularExpressions;

namespace MPFever
{
    /// <summary>(0.9.14, #693 #696 #697: V1) WHICH VEHICLE, WHICH VALUE.
    ///
    /// Three reports of 0.9.13 were resynchronisations for "vehicles" alone (the check's part: how many vehicles, and the sum of
    /// the hashes of each one's place on its path). The log said "vehicles: A=204/4125439077 | B=204/1851755643" and nothing
    /// more: which of the 204 vehicles, and which value, was only in the games' vdump_drift_c&lt;check&gt;.txt files, and in #696 and
    /// #697 the file of the one game that differed (patri's) was in no report.
    ///
    /// Each game already writes, at a kept drift, one line per vehicle with that hash at its end (the mod's SDUMP.vehicles), and
    /// the drift files travel to every PC when the drift is kept (DriftShare.cs). So when a player's files of a kept check
    /// arrive, MPFever compares its own game's vehicle lines of that check with that player's and says in its log how many
    /// vehicles differ, and for the first of them which values (the vehicle's entity, name and line, then "value: here | there").
    /// It reads two text files this MPFever already has: nothing is asked of the games, nothing is sent.
    ///
    /// The second half is OFF unless MPFEVER_VEHCHECK=wait: on the host, when "vehicles" alone is what has lasted long enough
    /// for a resynchronisation and every other player's vehicle lines of the last kept check (compared within the last minute)
    /// were identical to the host's, the resynchronisation waits one more check, once per kept check. It is off because it
    /// could not be proven harmless without a game: identical lines mean the part was alike at that check, and a part that is
    /// alike again already cancels the resynchronisation, so the delay should change nothing; a case where it does would be one
    /// where the games differ in a value the file does not write, which a later check must still resynchronise.
    /// MPFEVER_VEHCHECK=0: nothing compared, nothing said.</summary>
    sealed partial class MainForm
    {
        internal static bool VehCheckOn() => Environment.GetEnvironmentVariable("MPFEVER_VEHCHECK") != "0";
        internal static bool VehCheckWait() => Environment.GetEnvironmentVariable("MPFEVER_VEHCHECK") == "wait";

        /// <summary>The vehicles of a vdump file's text: entity -> its line, in the file's order. The first line ("t = ... check
        /// ... vehicles n") and the notes in brackets (vehicles left out, a file emptied by the budget) are no vehicle;
        /// `notes` counts the latter (the file does not hold every vehicle then).</summary>
        internal static List<KeyValuePair<string, string>> VehLines(string text, out int notes)
        {
            notes = 0;
            var res = new List<KeyValuePair<string, string>>();
            if (text == null) return res;
            foreach (var raw in text.Split('\n'))
            {
                var l = raw.TrimEnd('\r');
                if (l.Length == 0 || l.StartsWith("t = ", StringComparison.Ordinal)) continue;
                if (l[0] == '(') { notes++; continue; }
                int bar = l.IndexOf(" | ", StringComparison.Ordinal);
                if (bar <= 0) continue;
                res.Add(new KeyValuePair<string, string>(l.Substring(0, bar), l));
            }
            return res;
        }

        /// <summary>The game time a vehicles' file was written at (its first line, "t = 19830800 check 219 vehicles 204"), or
        /// null. Two games write the file of a check at the same game time: lines of two different times are not to be compared
        /// (every moving vehicle would differ).</summary>
        internal static string VehTime(string text)
        {
            if (text == null || !text.StartsWith("t = ", StringComparison.Ordinal)) return null;
            int end = text.IndexOf(' ', 4);
            return end > 4 ? text.Substring(4, end - 4) : null;
        }

        /// <summary>A vehicle's line in its parts: "entity | name | line x | onboard n | k=v k=v ... | path text #hash" (or
        /// "depot", or "entity | not read: ..."). The name and the line's name are kept as one text (either may hold " | ").</summary>
        static void VehParts(string line, out string label, out string onboard, out string fields, out string path)
        {
            var p = line.Split(new[] { " | " }, StringSplitOptions.None);
            label = onboard = fields = path = "";
            if (p.Length < 5) { label = string.Join(" | ", p.Skip(1)); return; }
            path = p[p.Length - 1];
            fields = p[p.Length - 2];
            onboard = p[p.Length - 3];
            label = string.Join(" | ", p.Skip(1).Take(p.Length - 4));
        }

        static readonly Regex VehToken = new Regex(@"(\w+) = \{|(\w+) = ([^,{}]+?)\s*,|\}", RegexOptions.Compiled);

        /// <summary>The values of a path text ("{ pathPos = { edgeIndex = 6, pos = 47.4, }, speed = 0, }"), each under its
        /// whole name (pathPos.pos), in the text's order.</summary>
        internal static List<KeyValuePair<string, string>> VehPathValues(string path)
        {
            var res = new List<KeyValuePair<string, string>>();
            var stack = new List<string>();
            foreach (Match m in VehToken.Matches(path ?? ""))
            {
                if (m.Groups[1].Success) stack.Add(m.Groups[1].Value);
                else if (m.Groups[2].Success) res.Add(new KeyValuePair<string, string>(string.Join(".", stack.Concat(new[] { m.Groups[2].Value })), m.Groups[3].Value.Trim()));
                else if (stack.Count > 0) stack.RemoveAt(stack.Count - 1);
            }
            return res;
        }

        /// <summary>What differs between two lines of the same vehicle: "value: here | there", `max` at most then a count.</summary>
        internal static List<string> VehFieldDiff(string a, string b, int max)
        {
            var res = new List<string>();
            int more = 0;
            void Say(string what, string x, string y) { if (res.Count < max) res.Add(what + ": " + x + " | " + y); else more++; }
            VehParts(a, out var la, out var oa, out var fa, out var pa);
            VehParts(b, out var lb, out var ob, out var fb, out var pb);
            if (la != lb) Say("name and line", la, lb);
            if (oa != ob) Say("on board", oa.Replace("onboard ", ""), ob.Replace("onboard ", ""));
            if (fa != fb)
            {
                Dictionary<string, string> D(string f) => f.Split(' ').Where(t => t.Contains("=")).GroupBy(t => t.Substring(0, t.IndexOf('='))).ToDictionary(g => g.Key, g => g.First().Substring(g.Key.Length + 1));
                var da = D(fa); var db = D(fb);
                foreach (var k in da.Keys.Concat(db.Keys.Where(k => !da.ContainsKey(k))))
                {
                    da.TryGetValue(k, out var x); db.TryGetValue(k, out var y);
                    if (x != y) Say(k, x ?? "-", y ?? "-");
                }
            }
            if (pa != pb)
            {
                string Hash(string p) { int i = p.LastIndexOf(" #", StringComparison.Ordinal); return i >= 0 ? p.Substring(i + 2) : ""; }
                string Text(string p) { int i = p.LastIndexOf(" #", StringComparison.Ordinal); return i >= 0 ? p.Substring(0, i) : p; }
                var va = VehPathValues(Text(pa)); var vb = VehPathValues(Text(pb));
                int said = res.Count + more;
                if (va.Count == vb.Count && va.Count > 0)
                    for (int i = 0; i < va.Count; i++)
                        if (va[i].Key != vb[i].Key || va[i].Value != vb[i].Value) Say(va[i].Key, va[i].Value, vb[i].Key == va[i].Key ? vb[i].Value : vb[i].Key + " " + vb[i].Value);
                // (in a depot on one game, the path's shape differs, or a line cut before its end: the whole, shortly)
                if (res.Count + more == said) Say("path", Short(Text(pa)) + (Hash(pa) != "" ? " #" + Hash(pa) : ""), Short(Text(pb)) + (Hash(pb) != "" ? " #" + Hash(pb) : ""));
            }
            if (more > 0) res.Add("and " + more.ToString(CultureInfo.InvariantCulture) + " more value(s)");
            return res;
        }

        static string Short(string s) => s.Length <= 60 ? s : s.Substring(0, 57) + "...";

        /// <summary>Two games' vehicle files of one check compared: the lines for the log (the count first, then the first
        /// vehicles that differ with their values, `maxVehicles` at most). `same`: every vehicle's line is identical and both
        /// files hold every vehicle; `count`: the vehicles compared.</summary>
        internal static List<string> VehCompare(string here, string textHere, string there, string textThere, int check, int maxVehicles, out bool same, out int count)
        {
            var a = VehLines(textHere, out int notesA); var b = VehLines(textThere, out int notesB);
            var mb = new Dictionary<string, string>();
            foreach (var kv in b) mb[kv.Key] = kv.Value;
            var seen = new HashSet<string>();
            var differ = new List<KeyValuePair<string, string>>();
            var onlyA = new List<string>(); var onlyB = new List<string>();
            foreach (var kv in a)
            {
                seen.Add(kv.Key);
                if (!mb.TryGetValue(kv.Key, out var lb)) onlyA.Add(kv.Key);
                else if (lb != kv.Value) differ.Add(new KeyValuePair<string, string>(kv.Value, lb));
            }
            foreach (var kv in b) if (!seen.Contains(kv.Key)) onlyB.Add(kv.Key);
            count = seen.Count + onlyB.Count;
            same = differ.Count == 0 && onlyA.Count == 0 && onlyB.Count == 0 && notesA == 0 && notesB == 0 && a.Count > 0;
            string head = "drift diagnostic: vehicles of check " + check.ToString(CultureInfo.InvariantCulture) + ", " + here + " against " + there + ": ";
            var res = new List<string>();
            string ta = VehTime(textHere), tb = VehTime(textThere);
            if (ta != null && tb != null && ta != tb)
            {
                same = false;
                res.Add(head + "not compared, the two files were not written at the same game time (" + ta + " | " + tb + ")");
                return res;
            }
            if (a.Count == 0 || b.Count == 0)
            {
                res.Add(head + "not compared, " + (a.Count == 0 ? here : there) + " has no vehicle line of that check" + (notesA + notesB > 0 ? " (a file emptied or cut)" : ""));
                return res;
            }
            if (same) { res.Add(head + "the " + a.Count.ToString(CultureInfo.InvariantCulture) + " vehicles' lines are identical (what the part \"vehicles\" compares is alike on these two games at this check)"); return res; }
            res.Add(head + differ.Count.ToString(CultureInfo.InvariantCulture) + " of " + count.ToString(CultureInfo.InvariantCulture) + " vehicle(s) differ"
                + (onlyA.Count + onlyB.Count > 0 ? ", " + onlyA.Count.ToString(CultureInfo.InvariantCulture) + " on " + here + " only" + (onlyA.Count > 0 ? " (" + string.Join(", ", onlyA.Take(8)) + ")" : "")
                    + ", " + onlyB.Count.ToString(CultureInfo.InvariantCulture) + " on " + there + " only" + (onlyB.Count > 0 ? " (" + string.Join(", ", onlyB.Take(8)) + ")" : "") : "")
                + (notesA + notesB > 0 ? "; a file does not hold every vehicle" : "") + "; values as " + here + " | " + there);
            foreach (var d in differ.Take(maxVehicles))
            {
                VehParts(d.Key, out var label, out _, out _, out _);
                string id = d.Key.Substring(0, d.Key.IndexOf(" | ", StringComparison.Ordinal));
                res.Add("    vehicle " + id + " (" + Short(label) + "): " + string.Join("; ", VehFieldDiff(d.Key, d.Value, 6)));
            }
            if (differ.Count > maxVehicles) res.Add("    and " + (differ.Count - maxVehicles).ToString(CultureInfo.InvariantCulture) + " more vehicle(s)");
            return res;
        }

        // (host) the last kept check whose vehicles were compared, when, and the players whose lines were all identical to the host's
        int vehCheckN = -1, vehWaitedFor = -1;
        double vehCheckAt = -1;
        readonly HashSet<string> vehAlike = new HashSet<string>(StringComparer.OrdinalIgnoreCase);

        static string VehRead(string path)
        {
            // (a few hundred KB; never more than 16 MB read)
            using (var f = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete))
            {
                if (f.Length > 16L * 1024 * 1024) return null;
                using (var r = new StreamReader(f)) return r.ReadToEnd();
            }
        }

        /// <summary>A player's drift files of a kept check have just been stored in `dir` (this game's session folder): this
        /// game's vehicles of that check against that player's, said in the log.</summary>
        void VehicleCheckLog(string dir, string who, int check, bool asHost)
        {
            if (!VehCheckOn() || dir == null) return;
            string name = "vdump_drift_c" + check.ToString(CultureInfo.InvariantCulture) + ".txt";
            string mine = Path.Combine(dir, name);
            string theirs = Path.Combine(dir, "players_drift", Reporter.SafeName(who), "c" + check.ToString(CultureInfo.InvariantCulture), name);
            if (!File.Exists(mine) || !File.Exists(theirs))
            {
                Log.W("drift diagnostic: vehicles of check " + check + ", this game against " + who + ": not compared, " + (File.Exists(mine) ? who + " sent" : "this game wrote") + " no vehicles file of that check");
                return;
            }
            var lines = VehCompare("this game", VehRead(mine), who, VehRead(theirs), check, 5, out bool same, out _);
            foreach (var l in lines) Log.W(l);
            if (!asHost) return;
            lock (vehAlike)
            {
                if (check != vehCheckN) { vehCheckN = check; vehAlike.Clear(); }
                vehCheckAt = Now;
                if (same) vehAlike.Add(who); else vehAlike.Remove(who);
            }
        }

        /// <summary>(OFF unless MPFEVER_VEHCHECK=wait) Whether a resynchronisation that has come due waits one more check: only
        /// "vehicles" has lasted, the vehicles of a kept check were compared within the last minute, every other player's lines
        /// were identical to the host's, and that check has not been waited for yet.</summary>
        internal static bool VehWaitDecision(bool waitOn, IList<string> keys, int checkN, int waitedFor, double age, IEnumerable<string> others, ICollection<string> alike)
        {
            if (!waitOn || keys == null || keys.Count != 1 || keys[0] != "vehicles") return false;
            if (checkN < 0 || checkN == waitedFor || age < 0 || age > 60) return false;
            var o = others.ToList();
            return o.Count > 0 && o.All(alike.Contains);
        }

        /// <summary>Called where a drift's resynchronisation has come due (CheckResync). True: not now, at the next check.</summary>
        bool VehWaitOnce(List<string> keys)
        {
            if (!VehCheckWait()) return false;
            int n;
            lock (vehAlike)
            {
                // (a player's drift files come under its name without the "#n" of a second player of that name: BaseName)
                string[] others; lock (players) others = players.Where(p => p != hostName).Select(BaseName).ToArray();
                if (!VehWaitDecision(true, keys, vehCheckN, vehWaitedFor, vehCheckAt < 0 ? -1 : Now - vehCheckAt, others, vehAlike)) return false;
                vehWaitedFor = n = vehCheckN;
            }
            Log.W("drift diagnostic: \"vehicles\" alone differs and every game's vehicle lines of check " + n + " were identical: one more check before resynchronising (MPFEVER_VEHCHECK=wait)");
            return true;
        }
    }
}
