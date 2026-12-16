using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;

namespace MPFever
{
    /// <summary>(0.9.8, after Dan1el-19's SwiftFever) The password of a server or a host is kept once it let this player in: the next
    /// join to the same address uses it when the field is left empty, from the multiplayer page as from the public servers' list. It
    /// is kept in mpfever_settings.txt as joinpw.&lt;address&gt;:&lt;port&gt;=, protected by Windows for this Windows account (see
    /// SecretStore), and forgotten when the server refuses it or the player asks. MPFEVER_KEEPJOINPW=0: nothing kept or used.</summary>
    static class JoinPasswords
    {
        const string Prefix = "joinpw.";

        static bool On => Environment.GetEnvironmentVariable("MPFEVER_KEEPJOINPW") != "0";

        /// <summary>The key of an address: the host in lower case (an IPv6 address in brackets), a colon, the port. The page's own
        /// reading of a typed address (mpfever_menu.lua, pwKey) gives the same.</summary>
        internal static string Key(string spec, int defaultPort)
        {
            // (an address as typed: one or several, each with or without its port; the first one names the server)
            var l = NetAddr.Parse(spec ?? "", defaultPort);
            if (l.Count == 0) return null;
            var h = (l[0].Key ?? "").Trim().ToLowerInvariant();
            if (h.StartsWith("[") && h.EndsWith("]")) h = h.Substring(1, h.Length - 2);
            if (h.Length == 0) return null;
            if (h.Contains(":")) h = "[" + h + "]";
            return h + ":" + l[0].Value.ToString(CultureInfo.InvariantCulture);
        }

        internal static string Get(string spec, int defaultPort)
        {
            if (!On) return null;
            var k = Key(spec, defaultPort);
            if (k == null) return null;
            if (!MainForm.LoadSettings().TryGetValue(Prefix + k, out var v) || string.IsNullOrEmpty(v)) return null;
            var plain = SecretStore.Unprotect(v);
            return string.IsNullOrEmpty(plain) ? null : plain;
        }

        internal static void Remember(string spec, int defaultPort, string password)
        {
            if (!On || string.IsNullOrEmpty(password)) return;
            var k = Key(spec, defaultPort);
            if (k == null) return;
            var protectedPw = SecretStore.Protect(password);
            if (string.IsNullOrEmpty(protectedPw) || !SecretStore.IsProtected(protectedPw)) return;
            if (MainForm.LoadSettings().TryGetValue(Prefix + k, out var old) && SecretStore.Unprotect(old) == password) return;
            MainForm.SaveSetting(Prefix + k, protectedPw);
            Log.Dim(L.F("Mot de passe gardé pour {0} (protégé par Windows) : la prochaine fois, laissez le champ vide.",
                "Password kept for {0} (protected by Windows): next time, leave the field empty.", k));
        }

        internal static bool Forget(string spec, int defaultPort)
        {
            var k = Key(spec, defaultPort);
            if (k == null) return false;
            if (!MainForm.LoadSettings().TryGetValue(Prefix + k, out var v) || string.IsNullOrEmpty(v)) return false;
            MainForm.SaveSetting(Prefix + k, "");
            return true;
        }

        /// <summary>The addresses that have a password kept, for the multiplayer page (space-separated keys).</summary>
        internal static string SavedKeys()
        {
            if (!On) return "";
            return string.Join(" ", MainForm.LoadSettings().Where(kv => kv.Key.StartsWith(Prefix, StringComparison.Ordinal) && !string.IsNullOrEmpty(kv.Value))
                .Select(kv => kv.Key.Substring(Prefix.Length)).OrderBy(x => x, StringComparer.Ordinal));
        }
    }
}
