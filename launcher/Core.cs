using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Net;
using System.Net.Sockets;
using System.Text;
using System.Threading;
using Microsoft.Win32;

namespace MPFever
{
    /// <summary>Launcher language. The French and English texts are written in the code as T("français", "English");
    /// the other languages come from lang.json (embedded in MPFever.exe), keyed by the English text.
    /// The language is the one chosen in the launcher, else the game's language, else Windows', else English.</summary>
    static class L
    {
        public sealed class Language
        {
            public readonly string Code, Name;
            public Language(string code, string name) { Code = code; Name = name; }
        }

        /// <summary>The languages of Transport Fever 3, each named in its own language.</summary>
        public static readonly Language[] All =
        {
            new Language("de", "Deutsch"), new Language("en", "English"), new Language("es", "Español"),
            new Language("fr", "Français"), new Language("it", "Italiano"), new Language("nl", "Nederlands"),
            new Language("pl", "Polski"), new Language("pt-BR", "Português (Brasil)"), new Language("ru", "Русский"),
            new Language("ja", "日本語"), new Language("ko", "한국어"), new Language("zh-CN", "简体中文"),
            new Language("zh-TW", "繁體中文"),
        };

        public static string Code { get; private set; } = "en";
        public static bool Fr => Code == "fr";
        public static string Name => All.First(l => l.Code == Code).Name;
        public static string NameOf(string code) => All.FirstOrDefault(l => l.Code == code)?.Name ?? code;
        static volatile Dictionary<string, string> table = new Dictionary<string, string>();

        /// <summary>Raised after the language changed (on the thread that changed it).</summary>
        public static event Action Changed;

        public static string T(string fr, string en)
        {
            var c = Code;
            if (c == "fr") return fr;
            if (c == "en") return en;
            return table.TryGetValue(en, out var v) ? v : en;
        }

        /// <summary>T with {0} {1}... placeholders.</summary>
        public static string F(string fr, string en, params object[] args)
        {
            try { return string.Format(T(fr, en), args); }
            catch (FormatException) { return string.Format(Fr ? fr : en, args); }   // a broken translation
        }

        public static void Set(string code)
        {
            if (!All.Any(l => l.Code == code)) code = "en";
            table = Load(code);
            Code = code;
            Changed?.Invoke();
        }

        static Dictionary<string, object> texts;

        /// <summary>The translations of one language from lang.json: { "texts": { "English": { "de": "...", ... } } }.</summary>
        static Dictionary<string, string> Load(string code)
        {
            var d = new Dictionary<string, string>();
            if (code == "en" || code == "fr") return d;
            try
            {
                if (texts == null)
                {
                    using (var st = typeof(L).Assembly.GetManifestResourceStream("lang.json"))
                    using (var r = new StreamReader(st, Encoding.UTF8))
                    {
                        var root = Json.Parse(r.ReadToEnd()) as Dictionary<string, object>;
                        texts = root != null && root.TryGetValue("texts", out var t) ? t as Dictionary<string, object> : null;
                    }
                }
                if (texts == null) return d;
                foreach (var kv in texts)
                    if (kv.Value is Dictionary<string, object> tr && tr.TryGetValue(code, out var v) && v is string s && s.Length > 0)
                        d[kv.Key] = s;
            }
            catch (Exception e) { Log.W("lang.json: " + e.Message); }
            return d;
        }

        /// <summary>The table for the mod (lang.txt in each game's session folder): "@lang TAB code", then
        /// "English TAB translation" lines (the mod's Lua code looks its texts up by their English version).</summary>
        public static string ModTable()
        {
            var sb = new StringBuilder("@lang\t" + Code + "\n");
            foreach (var kv in table)
                if (kv.Key.IndexOfAny(new[] { '\t', '\n', '\r' }) < 0 && kv.Value.IndexOfAny(new[] { '\t', '\n', '\r' }) < 0)
                    sb.Append(kv.Key).Append('\t').Append(kv.Value).Append('\n');
            return sb.ToString();
        }

        /// <summary>A language code from a Steam language name ("german"), a game setting ("de", "de_DE") or a Windows
        /// culture ("de-DE"); null when it is none of the game's languages.</summary>
        public static string Normalize(string s)
        {
            if (string.IsNullOrWhiteSpace(s)) return null;
            s = s.Trim().ToLowerInvariant().Replace('_', '-');
            switch (s)
            {
                case "german": case "deutsch": return "de";
                case "english": return "en";
                case "french": case "francais": case "français": return "fr";
                case "italian": return "it";
                case "spanish": case "latam": return "es";
                case "dutch": return "nl";
                case "polish": return "pl";
                case "russian": return "ru";
                case "japanese": case "jp": return "ja";
                case "korean": case "koreana": case "kr": return "ko";
                case "brazilian": case "portuguese": case "pt": return "pt-BR";
                case "schinese": case "chinese": case "cn": case "zh": return "zh-CN";
                case "tchinese": case "tw": return "zh-TW";
            }
            if (s.StartsWith("zh")) return s.Contains("tw") || s.Contains("hk") || s.Contains("mo") || s.Contains("hant") ? "zh-TW" : "zh-CN";
            if (s.StartsWith("pt")) return "pt-BR";
            var two = s.Length >= 2 ? s.Substring(0, 2) : s;
            return All.Any(l => l.Code == two) && (s.Length == 2 || s[2] == '-') ? two : null;
        }

        /// <summary>The language to use and where it comes from: the launcher's setting ("auto" or empty: none),
        /// else the game's, else Windows', else English.</summary>
        public static string Detect(string saved, out string source)
        {
            var c = Normalize(saved);
            if (c != null) { source = "setting"; return c; }
            try
            {
                c = Normalize(GameInstall.GameLanguage(out var where));
                if (c != null) { source = where; return c; }
            }
            catch { }
            c = Normalize(CultureInfo.CurrentUICulture.Name);
            if (c != null) { source = "windows"; return c; }
            source = "default";
            return "en";
        }
    }

    /// <summary>Minimal JSON reader (objects, arrays, strings, numbers, true/false/null) for lang.json: keys and values
    /// are kept exactly as written, spaces included.</summary>
    static class Json
    {
        public static object Parse(string s)
        {
            int i = 0;
            var v = Value(s, ref i);
            Skip(s, ref i);
            if (i < s.Length) throw new FormatException("JSON: unexpected text at " + i);
            return v;
        }

        static void Skip(string s, ref int i) { while (i < s.Length && char.IsWhiteSpace(s[i])) i++; }

        static object Value(string s, ref int i)
        {
            Skip(s, ref i);
            if (i >= s.Length) throw new FormatException("JSON: unexpected end");
            char c = s[i];
            if (c == '{')
            {
                var d = new Dictionary<string, object>();
                i++; Skip(s, ref i);
                if (s[i] == '}') { i++; return d; }
                while (true)
                {
                    Skip(s, ref i);
                    var k = Str(s, ref i);
                    Skip(s, ref i);
                    if (s[i++] != ':') throw new FormatException("JSON: ':' expected at " + (i - 1));
                    d[k] = Value(s, ref i);
                    Skip(s, ref i);
                    if (s[i] == ',') { i++; continue; }
                    if (s[i++] == '}') return d;
                    throw new FormatException("JSON: ',' or '}' expected at " + (i - 1));
                }
            }
            if (c == '[')
            {
                var l = new List<object>();
                i++; Skip(s, ref i);
                if (s[i] == ']') { i++; return l; }
                while (true)
                {
                    l.Add(Value(s, ref i));
                    Skip(s, ref i);
                    if (s[i] == ',') { i++; continue; }
                    if (s[i++] == ']') return l;
                    throw new FormatException("JSON: ',' or ']' expected at " + (i - 1));
                }
            }
            if (c == '"') return Str(s, ref i);
            if (string.CompareOrdinal(s, i, "true", 0, 4) == 0) { i += 4; return true; }
            if (string.CompareOrdinal(s, i, "false", 0, 5) == 0) { i += 5; return false; }
            if (string.CompareOrdinal(s, i, "null", 0, 4) == 0) { i += 4; return null; }
            int start = i;
            while (i < s.Length && "+-0123456789.eE".IndexOf(s[i]) >= 0) i++;
            if (i == start) throw new FormatException("JSON: unexpected '" + c + "' at " + i);
            return double.Parse(s.Substring(start, i - start), CultureInfo.InvariantCulture);
        }

        static string Str(string s, ref int i)
        {
            if (s[i] != '"') throw new FormatException("JSON: string expected at " + i);
            var sb = new StringBuilder();
            for (i++; s[i] != '"'; i++)
            {
                if (s[i] != '\\') { sb.Append(s[i]); continue; }
                char e = s[++i];
                switch (e)
                {
                    case 'n': sb.Append('\n'); break;
                    case 't': sb.Append('\t'); break;
                    case 'r': sb.Append('\r'); break;
                    case 'b': sb.Append('\b'); break;
                    case 'f': sb.Append('\f'); break;
                    case 'u': sb.Append((char)Convert.ToInt32(s.Substring(i + 1, 4), 16)); i += 4; break;
                    default: sb.Append(e); break;   // \" \\ \/
                }
            }
            i++;
            return sb.ToString();
        }
    }

    enum LogLevel { Auto, Muted, Success, Warning, Error, Section }

    static class Log
    {
        static readonly object Gate = new object();
        static string file;
        public static event Action<string> Line;
        /// <summary>Each line with its kind (colours of the launcher's log).</summary>
        public static event Action<string, LogLevel> Entry;

        public static void Init(string dir)
        {
            Directory.CreateDirectory(dir);
            file = Path.Combine(dir, "launcher-" + DateTime.Now.ToString("yyyyMMdd-HHmmss") + ".log");
        }

        public static void W(string s) => Write(s, LogLevel.Auto);
        public static void Ok(string s) => Write(s, LogLevel.Success);
        public static void Warn(string s) => Write(s, LogLevel.Warning);
        public static void Err(string s) => Write(s, LogLevel.Error);
        public static void Dim(string s) => Write(s, LogLevel.Muted);

        /// <summary>MPFEVER_LOG_JSON=1 (the Docker server): each line of the log file is one JSON object {"ts","level","component","msg"} (UTC time; level debug, info, warn
        /// or error) instead of "HH:mm:ss.fff text"; the lines shown in a window are unchanged.</summary>
        static readonly bool Json = Environment.GetEnvironmentVariable("MPFEVER_LOG_JSON") == "1";

        static string JsonEscape(string s)
        {
            var b = new System.Text.StringBuilder();
            foreach (var c in s ?? "")
            {
                if (c == '"') b.Append("\\\"");
                else if (c == '\\') b.Append("\\\\");
                else if (c == '\n') b.Append("\\n");
                else if (c == '\r') b.Append("\\r");
                else if (c == '\t') b.Append("\\t");
                else if (c < ' ') b.Append("\\u" + ((int)c).ToString("x4"));
                else b.Append(c);
            }
            return b.ToString();
        }

        public static void Write(string s, LogLevel level)
        {
            var l = DateTime.Now.ToString("HH:mm:ss.fff") + " " + s;
            var fileLine = l;
            if (Json)
            {
                var lv = level == LogLevel.Warning ? "warn" : level == LogLevel.Error ? "error" : level == LogLevel.Muted ? "debug" : "info";
                fileLine = "{\"ts\":\"" + DateTime.UtcNow.ToString("yyyy-MM-dd'T'HH:mm:ss.fff'Z'") + "\",\"level\":\"" + lv + "\",\"component\":\"launcher\",\"msg\":\"" + JsonEscape(s) + "\"}";
            }
            lock (Gate) { try { if (file != null) File.AppendAllText(file, fileLine + Environment.NewLine); } catch { } }
            Line?.Invoke(l);
            Entry?.Invoke(l, level);
        }
    }

    /// <summary>One protocol message: kind TAB from TAB payload (payload = single-line Lua table literal). A message whose
    /// kind ends with "_bin" (0.5.0: the host's savegame) carries Data, raw bytes right after its line (their count in the
    /// payload's "len"): a quarter less to send than the base64 parts of before.</summary>
    sealed class Msg
    {
        public string Kind, From, Payload;
        public byte[] Data;
        public bool IsBinary => Kind != null && Kind.EndsWith("_bin", StringComparison.Ordinal);

        public static Msg Parse(string line)
        {
            if (string.IsNullOrEmpty(line)) return null;
            var p = line.Split(new[] { '\t' }, 3);
            if (p.Length < 3) return null;
            return new Msg { Kind = p[0], From = p[1], Payload = p[2] };
        }

        public static Msg Make(string kind, string from, string payload = "{}") => new Msg { Kind = kind, From = from, Payload = payload };

        /// <summary>A binary message: its payload gets the bytes' count ("len").</summary>
        public static Msg MakeBinary(string kind, string from, string fields, byte[] data, int offset, int count)
        {
            var d = new byte[count];
            Buffer.BlockCopy(data, offset, d, 0, count);
            return new Msg { Kind = kind, From = from, Payload = "{" + fields + (fields.Length > 0 ? "," : "") + "[\"len\"]=" + count + "}", Data = d };
        }

        public override string ToString() => Kind + "\t" + From + "\t" + Payload;

        // (0.7.7, MSGZ) see WriteTo
        internal const string ZipKind = "z_bin";
        internal const int ZipMin = 16 * 1024;
        internal static bool ZipOn = Environment.GetEnvironmentVariable("MPFEVER_MSGZ") != "0";
        byte[] zipped;
        bool zipTried;

        /// <summary>(0.7.7) This text message deflated, once, when it is big enough and compression is on; else null.</summary>
        internal byte[] Zipped()
        {
            if (!ZipOn || Payload == null || Payload.Length < ZipMin || Kind == null || Kind.EndsWith("_bin", StringComparison.Ordinal)) return null;
            lock (this)
            {
                if (!zipTried)
                {
                    zipTried = true;
                    try
                    {
                        var bytes = Encoding.UTF8.GetBytes(Payload);
                        using (var ms = new MemoryStream())
                        {
                            using (var ds = new System.IO.Compression.DeflateStream(ms, System.IO.Compression.CompressionLevel.Fastest, true)) ds.Write(bytes, 0, bytes.Length);
                            if (ms.Length < bytes.Length) zipped = ms.ToArray();
                        }
                    }
                    catch { zipped = null; }
                }
                return zipped;
            }
        }

        /// <summary>(0.7.7) A "z_bin" message read from a connection back as the text message it was (null: not one).</summary>
        internal static Msg Unzip(Msg m)
        {
            if (m == null || m.Kind != ZipKind || m.Data == null) return null;
            var t = LuaLit.Parse(m.Payload) as Dictionary<object, object>;
            var k = t != null && t.TryGetValue("k", out var kv) && kv is string ks ? ks : null;
            if (string.IsNullOrEmpty(k)) throw new IOException("compressed message without its kind");
            using (var ms = new MemoryStream(m.Data))
            using (var ds = new System.IO.Compression.DeflateStream(ms, System.IO.Compression.CompressionMode.Decompress))
            using (var r = new StreamReader(ds, Encoding.UTF8))
                return new Msg { Kind = k, From = m.From, Payload = r.ReadToEnd() };
        }

        /// <summary>Writes the message on a connection (its line, then its bytes for a binary one). The caller holds the
        /// connection's lock.</summary>
        public void WriteTo(StreamWriter w)
        {
            // (0.7.7) a big text message (a station edit's act: 838 KB in #133) goes compressed, as a binary "z_bin" whose bytes
            // are the payload deflated (12 to 16 times smaller, 2 to 5 ms): NetReader.Read gives it back as it was, so nothing
            // else sees a difference. Uncompressed, it held its sender's ordered link 0.8 to 3.3 s per hop and the receivers
            // stood until it came (2.6 s after its announce in the middle, 10.6 s at most). Compressed once per message, a
            // relay to several players reuses the bytes. MPFEVER_MSGZ=0: as before
            var z = Data == null ? Zipped() : null;
            if (z != null)
            {
                w.WriteLine(ZipKind + "\t" + From + "\t{[\"k\"]=" + LuaLit.Quote(Kind) + ",[\"len\"]=" + z.Length + "}");
                w.Flush();
                w.BaseStream.Write(z, 0, z.Length);
                w.BaseStream.Flush();
                return;
            }
            w.WriteLine(ToString());
            if (Data != null)
            {
                w.Flush();
                w.BaseStream.Write(Data, 0, Data.Length);
                w.BaseStream.Flush();
            }
        }
    }

    /// <summary>Reads a connection's messages: UTF-8 lines, and the raw bytes after the line of a binary message (a
    /// StreamReader cannot: its buffer takes them).</summary>
    sealed class NetReader
    {
        readonly Stream s;
        readonly byte[] buf = new byte[1 << 16];
        int pos, count;
        public NetReader(Stream s) { this.s = s; }

        /// <summary>True: a binary message of more than 1 MB is kept in parts as the bytes arrive, so a size announced and never sent does
        /// not reserve that memory (the cost: the bytes are copied once more). Only a Relay with StrictBeforeAdmission (the Linux relay) sets
        /// it; everywhere else the message is read straight into one buffer, as it always was.</summary>
        public bool ChunkLargeBinary;

        /// <summary>Longest text line taken, in bytes (a longer one ends the connection). A Relay lowers it for a connection that is not let
        /// in yet: nothing is needed from it but a short "join".</summary>
        public int MaxLine = int.MaxValue;
        /// <summary>False: a binary message ends the connection (nothing binary is expected before a player is let in).</summary>
        public bool AllowBinary = true;

        bool Fill()
        {
            if (pos < count) return true;
            pos = 0;
            count = s.Read(buf, 0, buf.Length);
            return count > 0;
        }

        public string ReadLine()
        {
            // (0.9.8, after HexonDev's fork of MPFever: most lines arrive whole in the receive buffer and are decoded there, without
            // a copy; a line that spans reads is gathered as before. MaxLine, the trailing CR and a line cut by the end of the
            // connection are handled as before)
            MemoryStream line = null;
            while (true)
            {
                // (a line the end of the connection cut is not a message: its sender still has it, and sends it again)
                if (!Fill()) return null;
                int start = pos;
                int nl = Array.IndexOf(buf, (byte)'\n', pos, count - pos);
                int end = nl >= 0 ? nl : count;
                pos = nl >= 0 ? nl + 1 : count;
                if (line == null && nl >= 0)
                {
                    int len = end - start;
                    if (len > MaxLine) throw new IOException("line of more than " + MaxLine + " bytes");
                    if (len > 0 && buf[end - 1] == (byte)'\r') len--;
                    return Encoding.UTF8.GetString(buf, start, len);
                }
                if (line == null) line = new MemoryStream();
                line.Write(buf, start, end - start);
                if (line.Length > MaxLine) throw new IOException("line of more than " + MaxLine + " bytes");
                if (nl >= 0) break;
            }
            var bytes = line.GetBuffer();
            int n = (int)line.Length;
            if (n > 0 && bytes[n - 1] == (byte)'\r') n--;
            return Encoding.UTF8.GetString(bytes, 0, n);
        }

        public byte[] ReadBytes(int n)
        {
            if (!AllowBinary) throw new IOException("binary message not expected here");
            if (n < 0 || n > 64 << 20) throw new IOException("binary message of " + n + " bytes");
            // (a size announced and never sent must not reserve that memory: past 1 MB the bytes are kept as they arrive)
            if (ChunkLargeBinary && n > 1 << 20)
            {
                var parts = new List<byte[]>();
                int have = 0;
                while (have < n)
                {
                    if (!Fill()) throw new IOException("connection closed in a binary message");
                    int k = Math.Min(n - have, count - pos);
                    var part = new byte[k];
                    Buffer.BlockCopy(buf, pos, part, 0, k);
                    parts.Add(part);
                    pos += k; have += k;
                }
                var all = new byte[n];
                int at = 0;
                foreach (var part in parts) { Buffer.BlockCopy(part, 0, all, at, part.Length); at += part.Length; }
                return all;
            }
            var d = new byte[n];
            int got = 0;
            while (got < n)
            {
                if (!Fill()) throw new IOException("connection closed in a binary message");
                int k = Math.Min(n - got, count - pos);
                Buffer.BlockCopy(buf, pos, d, got, k);
                pos += k; got += k;
            }
            return d;
        }

        /// <summary>The next message (null at the end of the connection; a line that is no message is skipped).</summary>
        public Msg Read()
        {
            while (true)
            {
                string line = ReadLine();
                if (line == null) return null;
                var m = Msg.Parse(line);
                if (m == null) continue;
                if (m.IsBinary)
                {
                    int len = LuaLit.Parse(m.Payload) is Dictionary<object, object> t && t.TryGetValue("len", out var lv) && lv is double ld ? (int)ld : -1;
                    m.Data = ReadBytes(len);
                    // (0.7.7: a compressed text message, as it was sent; a bad one ends the connection, its sender sends it again)
                    if (m.Kind == Msg.ZipKind) return Msg.Unzip(m);
                }
                return m;
            }
        }
    }

    /// <summary>Tiny parser for the Lua table literals produced by the mod serializer.</summary>
    static class LuaLit
    {
        public static object Parse(string s)
        {
            int i = 0;
            var v = Value(s, ref i, 0);
            return v;
        }

        /// <summary>How deep a table may hold tables: past it the text is skipped, not followed (a line of braces from a player must not
        /// overflow the stack of this process, which no catch can stop).</summary>
        const int MaxDepth = 64;

        static void Ws(string s, ref int i) { while (i < s.Length && char.IsWhiteSpace(s[i])) i++; }

        static object Value(string s, ref int i, int depth)
        {
            Ws(s, ref i);
            if (i >= s.Length) return null;
            char c = s[i];
            if (c == '{') return depth >= MaxDepth ? Skip(s, ref i) : Table(s, ref i, depth + 1);
            if (c == '"') return Str(s, ref i);
            // (compared in place: a copy of the rest of the text at every value made a station's 850 KB build take 30 s to read,
            // and the reader of that player's messages, their clock among them, stood still meanwhile: issue #54)
            if (string.CompareOrdinal(s, i, "true", 0, 4) == 0) { i += 4; return true; }
            if (string.CompareOrdinal(s, i, "false", 0, 5) == 0) { i += 5; return false; }
            if (string.CompareOrdinal(s, i, "nil", 0, 3) == 0) { i += 3; return null; }
            int st = i;
            while (i < s.Length && "+-0123456789.eE".IndexOf(s[i]) >= 0) i++;
            // (a character that starts nothing known is skipped: else a table made of such characters was read for ever)
            if (i == st) { i++; return null; }
            double.TryParse(s.Substring(st, i - st), NumberStyles.Float, CultureInfo.InvariantCulture, out var d);
            return d;
        }

        /// <summary>A table nested too deep: its text is passed over, with no recursion.</summary>
        static object Skip(string s, ref int i)
        {
            int open = 0;
            while (i < s.Length)
            {
                char c = s[i++];
                if (c == '"') { while (i < s.Length && s[i] != '"') { if (s[i] == '\\') i++; i++; } i++; }
                else if (c == '{') open++;
                else if (c == '}' && --open <= 0) break;
            }
            return null;
        }

        static Dictionary<object, object> Table(string s, ref int i, int depth)
        {
            var t = new Dictionary<object, object>();
            i++; // {
            while (true)
            {
                Ws(s, ref i);
                if (i >= s.Length) return t;
                if (s[i] == '}') { i++; return t; }
                if (s[i] == ',') { i++; continue; }
                if (s[i] == '[')
                {
                    i++;
                    var k = Value(s, ref i, depth);
                    Ws(s, ref i);
                    if (i < s.Length && s[i] == ']') i++;
                    Ws(s, ref i);
                    if (i < s.Length && s[i] == '=') i++;
                    var v = Value(s, ref i, depth);
                    if (k != null) t[Norm(k)] = v;
                }
                else { Value(s, ref i, depth); }
            }
        }

        static object Norm(object k) => k is double d && d == Math.Floor(d) ? (object)(long)d : k;

        static string Str(string s, ref int i)
        {
            var sb = new StringBuilder();
            i++; // opening quote
            while (i < s.Length && s[i] != '"')
            {
                if (s[i] == '\\' && i + 1 < s.Length)
                {
                    i++;
                    char e = s[i];
                    if (e == 'n') sb.Append('\n');
                    else if (e == 'r') sb.Append('\r');
                    else if (e >= '0' && e <= '9')
                    {
                        int st = i;
                        while (i < s.Length && i - st < 3 && s[i] >= '0' && s[i] <= '9') i++;
                        sb.Append((char)int.Parse(s.Substring(st, i - st)));
                        continue;
                    }
                    else sb.Append(e);
                    i++;
                }
                else { sb.Append(s[i]); i++; }
            }
            i++; // closing quote
            return sb.ToString();
        }

        public static string Show(object v)
        {
            if (v == null) return "nil";
            if (v is double d) return d.ToString("R", CultureInfo.InvariantCulture);
            if (v is Dictionary<object, object> t)
                return "{" + string.Join(",", t.OrderBy(kv => kv.Key.ToString(), StringComparer.Ordinal).Select(kv => kv.Key + "=" + Show(kv.Value))) + "}";
            return v.ToString();
        }

        public static string Quote(string s)
        {
            var sb = new StringBuilder("\"");
            foreach (var c in s)
            {
                if (c == '"' || c == '\\') sb.Append('\\').Append(c);
                else if (c == '\n') sb.Append("\\n");
                else if (c < 32) sb.Append('\\').Append(((int)c).ToString("000"));
                else sb.Append(c);
            }
            return sb.Append('"').ToString();
        }
    }

    /// <summary>(0.9.4, #455) The disk of the session folders. The bug (flubixx's and John's session, 2026-11-21): the host's
    /// disk C: was full (its %TEMP%\mpfever kept every session folder ever made, with a copy of the game of 80 MB and more for each
    /// game hosted). Writing a player's message for the host's game failed, the failure in the relay's handler ended that player's
    /// connection, the player came back and sent its messages again, they failed again: cut and back every half second, without
    /// end, and the host's game said "no answer from MPFever.exe". Now a full disk is said clearly (which disk, what to free) and
    /// the player stays connected (the message that could not be written is lost: the checks resynchronise once there is room),
    /// and the launcher cleans its session folders as it starts: the game copies (*.sav) of a folder no game wrote in for 6 hours,
    /// a folder no game wrote in for 7 days; the host's copy of the game goes at the end of its session.
    /// MPFEVER_DISKFULL=0 / MPFEVER_SESSIONCLEAN=0: as before.</summary>
    static class SessionDisk
    {
        public static bool FullOn => Environment.GetEnvironmentVariable("MPFEVER_DISKFULL") != "0";
        public static bool CleanOn => Environment.GetEnvironmentVariable("MPFEVER_SESSIONCLEAN") != "0";
        public static readonly TimeSpan SavIdle = TimeSpan.FromHours(6), FolderIdle = TimeSpan.FromDays(7);

        /// <summary>The failure of a write on a full disk (Windows: ERROR_DISK_FULL 112, ERROR_HANDLE_DISK_FULL 39; Linux: no space
        /// left on device), also inside another exception.</summary>
        public static bool IsFull(Exception e)
        {
            for (var x = e; x != null; x = x.InnerException)
            {
                if (!(x is IOException)) continue;
                int code = x.HResult & 0xFFFF;
                if (code == 112 || code == 39) return true;
                if ((x.Message ?? "").IndexOf("No space left on device", StringComparison.OrdinalIgnoreCase) >= 0) return true;
            }
            return false;
        }

        static long lastSaid;
        /// <summary>The text said, for the launcher's window (a dialog).</summary>
        public static event Action<string> Said;

        /// <summary>A write failed on a full disk: said in the log (at most every 30 s), and to the window.</summary>
        public static void Full(Exception e, string what)
        {
            long now = DateTime.UtcNow.Ticks, last = Interlocked.Read(ref lastSaid);
            if (last != 0 && now - last < 30 * TimeSpan.TicksPerSecond) return;
            if (Interlocked.CompareExchange(ref lastSaid, now, last) != last) return;
            string root = Path.GetTempPath(), drive = "";
            try { root = GameLink.SessionRoot(); } catch { }
            try { drive = Path.GetPathRoot(Path.GetFullPath(root)); } catch { }
            var text = L.F("Le disque {0} est plein : MPFever ne peut plus écrire les fichiers de la session ({1}). Le joueur reste connecté, mais ce message est perdu. Libérez de la place sur {0} (le dossier {2} peut être vidé quand aucune partie ne tourne) : la session se resynchronisera ensuite.",
                "The disk {0} is full: MPFever can no longer write the session's files ({1}). The player stays connected, but this message is lost. Free some space on {0} (the folder {2} can be emptied while no game runs): the session will resynchronise afterwards.",
                drive, what + ": " + e.Message, root);
            Log.Err(text);
            try { Said?.Invoke(text); } catch { }
        }

        /// <summary>Cleans the session folders under root: a folder where nothing was written for folderIdle goes whole; one where
        /// nothing was written for savIdle loses its game copies (*.sav); a folder written in lately (a game of a session that
        /// runs, another launcher's on this PC) is never touched. Returns the folders and files removed and the bytes freed.</summary>
        public static (int dirs, int files, long bytes) Clean(string root, DateTime nowUtc, TimeSpan savIdle, TimeSpan folderIdle)
        {
            int dirs = 0, files = 0;
            long bytes = 0;
            if (string.IsNullOrEmpty(root) || !Directory.Exists(root)) return (0, 0, 0);
            foreach (var d in Directory.GetDirectories(root))
            {
                try
                {
                    var all = new DirectoryInfo(d).GetFiles("*", SearchOption.AllDirectories);
                    var last = Directory.GetLastWriteTimeUtc(d);
                    foreach (var f in all) if (f.LastWriteTimeUtc > last) last = f.LastWriteTimeUtc;
                    var idle = nowUtc - last;
                    if (idle >= folderIdle)
                    {
                        long b = all.Sum(f => f.Length);
                        Directory.Delete(d, true);
                        dirs++; files += all.Length; bytes += b;
                    }
                    else if (idle >= savIdle)
                    {
                        foreach (var f in all.Where(f => string.Equals(f.Extension, ".sav", StringComparison.OrdinalIgnoreCase)))
                        {
                            long b = f.Length;
                            f.Delete();
                            files++; bytes += b;
                        }
                    }
                }
                catch { }
            }
            return (dirs, files, bytes);
        }
    }

    /// <summary>File link with one game instance: in.log (launcher to game) and out.log (game to launcher).</summary>
    sealed class GameLink : IDisposable
    {
        static readonly UTF8Encoding Utf8 = new UTF8Encoding(false);
        public readonly string Dir;
        public string Name { get; private set; }
        public string Role { get; private set; }
        /// <summary>The game has loaded a savegame and its bridge said hello (false while it shows the main menu).</summary>
        public volatile bool InGame;
        readonly string inPath, outPath;
        readonly object writeGate = new object();
        volatile bool stop;
        Thread poll;
        Process proc;
        /// <summary>(0.7.5) The game's exit code once it closed (null: unknown), and whether another Transport Fever 3 ran on
        /// this PC while it did (two games of one Steam account write one log, stdout.txt: see Reporter.CrashedSince).</summary>
        public int? ExitCode { get; private set; }
        public bool OtherGameSeen { get; private set; }

        public event Action<GameLink, Msg> FromGame;

        public GameLink(string name, string role)
        {
            Name = name;
            Role = role;
            // (the folder's name in ASCII as well: the player's name goes to the game in identity.txt)
            var folder = new string((name ?? "").Select(c => c < 128 && (char.IsLetterOrDigit(c) || c == '-' || c == '_') ? c : '_').ToArray());
            Dir = Path.Combine(SessionRoot(), folder + "-" + DateTime.Now.ToString("HHmmss") + "-" + Guid.NewGuid().ToString("N").Substring(0, 6));
            Directory.CreateDirectory(Dir);
            inPath = Path.Combine(Dir, "in.log");
            outPath = Path.Combine(Dir, "out.log");
            File.WriteAllText(inPath, "");
            File.WriteAllText(outPath, "");
            poll = new Thread(Poll) { IsBackground = true, Name = "GameLink " + name };
            poll.Start();
        }

        [System.Runtime.InteropServices.DllImport("kernel32.dll", CharSet = System.Runtime.InteropServices.CharSet.Unicode)]
        static extern int GetShortPathNameW(string longPath, StringBuilder shortPath, int size);

        static bool IsAscii(string s) => s.All(c => c < 128);

        /// <summary>Folder of the session folders. The game's Lua cannot open a path with letters outside ASCII: with a
        /// Windows account named "Thöny" (the temporary folder is in the account's folder) no file of the session could be
        /// read or written by the mod, and the game had no multiplayer page (issue #59). Such a temporary folder is used by
        /// its short name (C:\Users\MAXEMI~1\...), or else replaced by an ASCII folder shared by the PC's accounts.</summary>
        public static string SessionRoot()
        {
            var temp = Path.Combine(Path.GetTempPath(), "mpfever");
            if (IsAscii(temp)) return temp;
            try
            {
                Directory.CreateDirectory(temp);
                var sb = new StringBuilder(1024);
                int n = GetShortPathNameW(temp, sb, sb.Capacity);
                if (n > 0 && n < sb.Capacity && IsAscii(sb.ToString())) return sb.ToString();
            }
            catch { }
            foreach (var root in new[] { Environment.GetFolderPath(Environment.SpecialFolder.CommonApplicationData), Environment.GetEnvironmentVariable("PUBLIC") })
            {
                if (string.IsNullOrEmpty(root) || !IsAscii(root)) continue;
                try
                {
                    var dir = Path.Combine(root, "MPFever", "sessions");
                    Directory.CreateDirectory(dir);
                    File.WriteAllText(Path.Combine(dir, "write_test.txt"), "");
                    File.Delete(Path.Combine(dir, "write_test.txt"));
                    return dir;
                }
                catch { }
            }
            Log.Warn(L.T("Le dossier temporaire contient des lettres que le jeu ne sait pas lire : le mod risque de ne pas fonctionner (", "The temporary folder has letters the game cannot read: the mod may not work (") + temp + ")");
            return temp;
        }

        public bool GameRunning => proc != null && !proc.HasExited;
        /// <summary>The game's main window (0 when unknown): the autotests move the mouse over it.</summary>
        public IntPtr Window { get { try { if (proc == null || proc.HasExited) return IntPtr.Zero; proc.Refresh(); return proc.MainWindowHandle; } catch { return IntPtr.Zero; } } }

        /// <summary>The game of a dedicated server (MPFever.exe --server): the mod knows it from MPFEVER_SERVER=1 and plays
        /// no company of its own there.</summary>
        public bool Server;

        /// <summary>A dedicated server started without display: the native module hides the game's window, does not draw the
        /// world and silences it (MPFEVER_HEADLESS=1).</summary>
        public bool Headless;

        /// <summary>Name and role chosen in the main menu, read by the mod when the game loads (identity.txt).</summary>
        public void SetIdentity(string name, string role)
        {
            Name = name;
            Role = role;
            File.WriteAllText(Path.Combine(Dir, "identity.txt"), "name=" + name + "\nrole=" + role + "\n", Utf8);
        }

        /// <summary>State shown by the MPFever window of the game's main menu (menu_state.txt, key=value lines).</summary>
        /// <summary>The settings of the settings window for the mod (settings.txt, read when a game loads): the session's
        /// (the host's once received) and this player's own. Not written for the autotests (their variables decide).</summary>
        public void WriteSettings()
        {
            if (Options.Disabled) return;
            try { lock (writeGate) File.WriteAllText(Path.Combine(Dir, "settings.txt"), Options.ModFile(), Utf8); }
            catch (Exception e) { Log.W("settings.txt: " + e.Message); }
            // (their names in this player's language, for the Settings tab of the in-game MPFever window)
            try { lock (writeGate) File.WriteAllText(Path.Combine(Dir, "settings_info.txt"), Options.InfoFile(), Utf8); }
            catch (Exception e) { Log.W("settings_info.txt: " + e.Message); }
        }

        /// <summary>The texts of the current language for the mod (lang.txt, read by its Lua code).</summary>
        public void WriteLang()
        {
            try { lock (writeGate) File.WriteAllText(Path.Combine(Dir, "lang.txt"), L.ModTable(), Utf8); }
            catch (Exception e) { Log.W("lang.txt: " + e.Message); }
        }

        /// <summary>The session as the in-game MPFever window shows it (mp_status.txt: key=value lines and one
        /// "p=id TAB name TAB state TAB lag TAB role" line per player), replaced in one go.</summary>
        public void WriteStatus(string text)
        {
            var tmp = Path.Combine(Dir, "mp_status.tmp");
            var dst = Path.Combine(Dir, "mp_status.txt");
            lock (writeGate)
            {
                File.WriteAllText(tmp, text, Utf8);
                try { if (File.Exists(dst)) File.Replace(tmp, dst, null); else File.Move(tmp, dst); }
                catch { File.Copy(tmp, dst, true); }
            }
        }

        public void WriteMenuState(IDictionary<string, string> st)
        {
            var sb = new StringBuilder();
            foreach (var kv in st) sb.Append(kv.Key).Append('=').Append((kv.Value ?? "").Replace("\r", " ").Replace("\n", " ")).Append('\n');
            // the last line: the menu takes a state only when it reads it (a file read while being written is not taken)
            sb.Append("end=1\n");
            var tmp = Path.Combine(Dir, "menu_state.tmp");
            var dst = Path.Combine(Dir, "menu_state.txt");
            lock (writeGate)
            {
                File.WriteAllText(tmp, sb.ToString(), Utf8);
                // (the game may be reading it: a few tries of the swap, which the menu never sees half done, before a copy)
                for (int i = 0; ; i++)
                {
                    try { if (File.Exists(dst)) File.Replace(tmp, dst, null); else File.Move(tmp, dst); break; }
                    catch
                    {
                        if (i < 4) { Thread.Sleep(15); continue; }
                        File.Copy(tmp, dst, true);
                        break;
                    }
                }
            }
        }

        long chatOutOff;

        /// <summary>The messages written in the in-game chat since the last call (chat_out.txt, appended by the mod: one
        /// "seq TAB text" line per message).</summary>
        public List<string> ReadChatOut()
        {
            var res = new List<string>();
            try
            {
                var f = Path.Combine(Dir, "chat_out.txt");
                if (!File.Exists(f)) return res;
                using (var fs = new FileStream(f, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete))
                {
                    if (fs.Length < chatOutOff) chatOutOff = 0;
                    if (fs.Length == chatOutOff) return res;
                    fs.Seek(chatOutOff, SeekOrigin.Begin);
                    var buf = new byte[fs.Length - chatOutOff];
                    int n = 0;
                    while (n < buf.Length) { int r = fs.Read(buf, n, buf.Length - n); if (r <= 0) break; n += r; }
                    int last = n > 0 ? Array.LastIndexOf(buf, (byte)'\n', n - 1) : -1;
                    if (last < 0) return res;   // a line still being written
                    chatOutOff += last + 1;
                    foreach (var raw in Utf8.GetString(buf, 0, last + 1).Split('\n'))
                    {
                        var line = raw.TrimEnd('\r');
                        int tab = line.IndexOf('\t');
                        if (tab >= 0) line = line.Substring(tab + 1);
                        if (line.Trim().Length > 0) res.Add(line);
                    }
                }
            }
            catch { }
            return res;
        }

        /// <summary>A line of the in-game chat (chat.txt, read by the mod): id TAB unix time TAB kind (msg, join, left,
        /// unsent) TAB player TAB text.</summary>
        public void AppendChat(long id, long time, string kind, string name, string text)
        {
            string Clean(string s) => (s ?? "").Replace('\t', ' ').Replace('\r', ' ').Replace('\n', ' ');
            try
            {
                lock (writeGate)
                    File.AppendAllText(Path.Combine(Dir, "chat.txt"), id + "\t" + time + "\t" + Clean(kind) + "\t" + Clean(name) + "\t" + Clean(text) + "\n", Utf8);
            }
            catch (Exception e) { Log.W("chat.txt: " + e.Message); }
        }

        /// <summary>The last request of the main menu's MPFever window: seq, command, argument, player name (or null).</summary>
        public string[] ReadMenuRequest()
        {
            try
            {
                var f = Path.Combine(Dir, "menu_req.txt");
                if (!File.Exists(f)) return null;
                var line = File.ReadAllText(f, Utf8).Trim('\r', '\n');
                var parts = line.Split('\t');
                return parts.Length >= 4 ? parts : null;
            }
            catch { return null; }
        }

        public event Action Exited;

        public void ToGame(Msg m)
        {
            lock (writeGate)
            {
                var b = Utf8.GetBytes(m + "\n");
                using (var fs = new FileStream(inPath, FileMode.Append, FileAccess.Write, FileShare.ReadWrite))
                    fs.Write(b, 0, b.Length);
            }
        }

        /// <summary>Autotest: savegame loaded by the autopilot script (null = the player loads one).</summary>
        public static string AutoSave;

        public void Kill()
        {
            try { if (proc != null && !proc.HasExited) proc.Kill(); } catch { }
        }

        public void Launch(string gameDir)
        {
            // (0.8.1) a new game finds the mods as they are now: an old copy moved out no longer needs a restart
            lock (Mods.MovedOut) Mods.MovedOut.Clear();
            // (0.9.8, #557) and the mods it finds now: one installed while it runs needs a restart before a game using it is loaded
            if (!Server) Mods.NoteLaunch();
            // (0.7.18, tests of the GOG and Epic copies: MPFEVER_GAMEDIR_<NAME>, this game's own copy of Transport Fever 3, e.g.
            // MPFEVER_GAMEDIR_CLIENT=H:\GOG\...; unset: the launcher's copy, as always)
            var ownDir = Environment.GetEnvironmentVariable("MPFEVER_GAMEDIR_" + new string((Name ?? "").Where(char.IsLetterOrDigit).ToArray()).ToUpperInvariant());
            if (!string.IsNullOrEmpty(ownDir) && File.Exists(Path.Combine(ownDir, "TransportFever3.exe"))) gameDir = ownDir;
            var exe = Path.Combine(gameDir, "TransportFever3.exe");
            var psi = new ProcessStartInfo(exe) { UseShellExecute = false, WorkingDirectory = gameDir };
            psi.EnvironmentVariables["MPFEVER_DIR"] = Dir;
            psi.EnvironmentVariables["MPFEVER_NAME"] = Name;
            psi.EnvironmentVariables["MPFEVER_ROLE"] = Role;
            psi.EnvironmentVariables["MPFEVER_LANG"] = L.Code;
            // the native module's places by signature, for a game build it does not know (made by tools/mksigs.py)
            var sigs = Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "mpfever_sigs.txt");
            if (File.Exists(sigs)) psi.EnvironmentVariables["MPFEVER_SIGS"] = sigs;
            if (Server) psi.EnvironmentVariables["MPFEVER_SERVER"] = "1";
            if (Headless) psi.EnvironmentVariables["MPFEVER_HEADLESS"] = "1";
            WriteLang();
            WriteSettings();
            // application script: starts the host's savegame after a resynchronisation (and loads the autotest save)
            psi.Arguments = "--script mpfever_1::/mpfever_auto.lua";
            // (0.7.18) the Epic copy (its EOS SDK next to the game): started directly, the game asks the Epic launcher to start it
            // again, without MPFever's arguments and settings. With the portal's own arguments (no account, no token) it stays ours
            var epic = GameInstall.EpicLaunchArgs(gameDir);
            if (epic != null) psi.Arguments += " " + epic;
            if (AutoSave != null) psi.EnvironmentVariables["MPFEVER_SAVE"] = AutoSave;
            GameInstall.DiagEnv(psi.EnvironmentVariables);
            // (0.7.10) this player's settings the native module reads at the game's start (none since 0.7.13, see Options.NativeEnv)
            foreach (var kv in Options.NativeEnv()) psi.EnvironmentVariables[kv.Key] = kv.Value;
            // (0.8.6) the autotests: the session settings their environment leaves unset, at the players' defaults (see Options.TestDefaults)
            foreach (var kv in Options.TestDefaults()) psi.EnvironmentVariables[kv.Key] = kv.Value;
            // tests: settings for one game only, MPFEVER_ENV_HOST / MPFEVER_ENV_CLIENT = "NAME=value;NAME=value"
            var roleEnv = Environment.GetEnvironmentVariable("MPFEVER_ENV_" + (Role ?? "").ToUpperInvariant());
            if (!string.IsNullOrEmpty(roleEnv))
                foreach (var kv in roleEnv.Split(';'))
                {
                    int eq = kv.IndexOf('=');
                    if (eq > 0) psi.EnvironmentVariables[kv.Substring(0, eq).Trim()] = kv.Substring(eq + 1);
                }
            if (GameInstall.WineMode)
            {
                // Linux dedicated server (server/): the Windows game runs under Wine. With MPFEVER_DOCK (the Windows path of Madeira Dock's
                // dockhost.exe) Valve's own client library signs in, checks the licence and starts the game with these arguments, as Steam would;
                // otherwise the game's executable is started directly (a Steam client must then already run in the Wine prefix).
                var dock = Environment.GetEnvironmentVariable("MPFEVER_DOCK");
                psi.FileName = "wine";
                if (!string.IsNullOrEmpty(dock))
                {
                    psi.EnvironmentVariables["MADEIRA_STEAM_HOST_ARGUMENTS"] = psi.Arguments;
                    psi.EnvironmentVariables["MADEIRA_STEAM_HOST_LAUNCH"] = "1";
                    psi.Arguments = "\"" + dock + "\"";
                }
                else
                    psi.Arguments = "\"" + exe + "\" " + psi.Arguments;
                psi.EnvironmentVariables["WINEDLLOVERRIDES"] = "winhttp=n,b;mscoree,mshtml=";
                psi.EnvironmentVariables["WINEDEBUG"] = "-all";
                psi.EnvironmentVariables["MPFEVER_DIR"] = GameInstall.WinPath(Dir);
                if (psi.EnvironmentVariables["MPFEVER_SIGS"] != null) psi.EnvironmentVariables["MPFEVER_SIGS"] = GameInstall.WinPath(psi.EnvironmentVariables["MPFEVER_SIGS"]);
                Log.W("Wine: " + psi.FileName + " " + psi.Arguments);
            }
            if (Reporter.OtherGamesRunning(-1) > 0) OtherGameSeen = true;
            proc = Process.Start(psi);
            proc.EnableRaisingEvents = true;
            proc.Exited += (s, e) =>
            {
                try { ExitCode = proc.ExitCode; } catch { ExitCode = null; }
                if (Reporter.OtherGamesRunning(proc.Id) > 0) OtherGameSeen = true;
                Exited?.Invoke();
            };
            // experiment (MPFEVER_AFFINITY=mask): pin the game to some CPU cores; (0.7.15, tests of #150) MPFEVER_AFFINITY_HOST /
            // MPFEVER_AFFINITY_CLIENT: one game only (two games of one PC then run their thread pools at other speeds, as two PCs do)
            var aff = Environment.GetEnvironmentVariable("MPFEVER_AFFINITY_" + (Role ?? "").ToUpperInvariant());
            if (string.IsNullOrEmpty(aff)) aff = Environment.GetEnvironmentVariable("MPFEVER_AFFINITY");
            if (!string.IsNullOrEmpty(aff)) try { proc.ProcessorAffinity = (IntPtr)Convert.ToInt64(aff, 16); } catch (Exception e) { Log.W("affinity: " + e.Message); }
            Log.W(L.F("[{0}] jeu lancé (pid {1}), session {2}", "[{0}] game started (pid {1}), session {2}", Name, proc.Id, Dir));
        }

        void Poll()
        {
            // two producers inside the game: the game-script bridge (out.log) and the UI hook (ui.log)
            var sources = new[] { new Tail(outPath) }; // the game script forwards the UI hook's actions itself, in order with its clock
            while (!stop)
            {
                foreach (var src in sources)
                {
                    try
                    {
                        foreach (var line in src.ReadLines())
                        {
                            var m = Msg.Parse(line);
                            if (m != null) FromGame?.Invoke(this, m);
                        }
                    }
                    catch (Exception e) { Log.Warn(L.F("[{0}] lecture {1} : {2}", "[{0}] reading {1}: {2}", Name, Path.GetFileName(src.Path), e.Message)); src.Dispose(); Thread.Sleep(500); }
                }
                LogMemory();
                Thread.Sleep(5);
            }
            foreach (var src in sources) src.Dispose();
        }

        DateTime memAt = DateTime.MinValue;
        /// <summary>Every 5 minutes, the game's memory in the launcher's log: the frame rate of a long session fell by
        /// three quarters after the fifth resynchronisation (two games on one PC, issue #50), each reload of a 165 MB
        /// savegame may keep some of the game's memory.</summary>
        void LogMemory()
        {
            if ((DateTime.UtcNow - memAt).TotalMinutes < 5) return;
            memAt = DateTime.UtcNow;
            LogMemoryNow(null);
        }

        /// <summary>(0.7.13, #161/#166: a resynchronisation lasted until the slowest PC's game had loaded, 248 s, and a reload in a
        /// running game took 1.6 to 2.7 times as long as the first load, while the reports said the game's memory every 5 minutes
        /// only, and nothing of the PC's) The game's memory now (the line of every 5 minutes), with why: at each order to reload and
        /// at each game ready, followed by the launcher's own memory and the PC's free memory (MainForm.MemNow).</summary>
        internal void LogMemoryNow(string why)
        {
            try
            {
                if (proc == null || proc.HasExited) return;
                proc.Refresh();
                Log.W(L.F("[{0}] mémoire du jeu : {1} Mo privés, {2} Mo en mémoire vive (pointe {3} Mo)", "[{0}] game memory: {1} MB private, {2} MB in RAM (peak {3} MB)",
                    Name, proc.PrivateMemorySize64 >> 20, proc.WorkingSet64 >> 20, proc.PeakWorkingSet64 >> 20)
                    + (why != null ? " (" + why + "; " + MainForm.MemNow() + ")" : ""));
            }
            catch { }
        }

        /// <summary>The lines a game appends to a file. The file stays open: an open of a file another program has just
        /// written waits for the antivirus to read it again (about 9 ms with Windows Defender, and its processor time), and
        /// this one is read 200 times a second.</summary>
        sealed class Tail : IDisposable
        {
            public readonly string Path;
            long off;
            FileStream fs;
            readonly List<byte> pending = new List<byte>();
            public Tail(string path) { Path = path; }

            public IEnumerable<string> ReadLines()
            {
                var lines = new List<string>();
                if (fs == null)
                {
                    if (!File.Exists(Path)) return lines;
                    fs = new FileStream(Path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete);
                }
                long len = fs.Length;
                if (len < off) { off = 0; pending.Clear(); }
                if (len > off)
                {
                    fs.Seek(off, SeekOrigin.Begin);
                    var buf = new byte[len - off];
                    int n = fs.Read(buf, 0, buf.Length);
                    off += n;
                    for (int k = 0; k < n; k++)
                    {
                        if (buf[k] == 10) { lines.Add(Utf8.GetString(pending.ToArray()).TrimEnd((char)13)); pending.Clear(); }
                        else pending.Add(buf[k]);
                    }
                }
                return lines;
            }

            public void Dispose() { fs?.Dispose(); fs = null; }
        }

        public void Dispose() { stop = true; }
    }

    /// <summary>The session's messages between the host and one player, numbered at both ends, so that a player whose
    /// connection dropped for a while (Wi-Fi, a router, a Steam relay) comes back into the same session: each end keeps what
    /// it sent until the other says it has it ("~ack"), and a player back within the grace gets what it missed, in order,
    /// instead of the host's game sent again and loaded by everybody. "join", "denied", "resumed" and the link's own
    /// messages (kinds starting with "~") are not counted.</summary>
    sealed class SessionLink
    {
        /// <summary>Above this, waiting for the other end, the link cannot be resumed: the player joins again as before.</summary>
        public const long MaxOutBytes = 64L << 20;
        public string Token;
        long tx, rx, outBytes;
        readonly Queue<KeyValuePair<long, Msg>> outbox = new Queue<KeyValuePair<long, Msg>>();
        bool overflowed;
        /// <summary>More than MaxOutBytes wait for the other end now (or twice that once: then nothing more is kept).</summary>
        public bool Broken { get { lock (outbox) return overflowed || outBytes > MaxOutBytes; } }

        public static bool IsControl(string kind) => kind == "join" || kind == "denied" || kind == "resumed" || kind == "steamtun" || kind == "bulk"
            || (kind != null && kind.StartsWith("~", StringComparison.Ordinal));

        public static string NewToken()
        {
            var b = new byte[16];
            using (var r = System.Security.Cryptography.RandomNumberGenerator.Create()) r.GetBytes(b);
            return BitConverter.ToString(b).Replace("-", "").ToLowerInvariant();
        }

        public long Rx => Interlocked.Read(ref rx);
        public long Tx { get { lock (outbox) return tx; } }
        public int Pending { get { lock (outbox) return outbox.Count; } }

        /// <summary>A message given to the link (written now, or later after a cut): numbered and kept until acknowledged.</summary>
        public void Sent(Msg m)
        {
            lock (outbox)
            {
                tx++;
                if (overflowed) return;
                outbox.Enqueue(new KeyValuePair<long, Msg>(tx, m));
                outBytes += Size(m);
                // (an end that never acknowledges: nothing kept from here on, the link cannot go on after a cut)
                if (outBytes > 2 * MaxOutBytes) { overflowed = true; outbox.Clear(); outBytes = 0; }
            }
        }

        public void Received() => Interlocked.Increment(ref rx);

        /// <summary>The other end has every message up to n.</summary>
        public void Ack(long n)
        {
            lock (outbox) while (outbox.Count > 0 && outbox.Peek().Key <= n) outBytes -= Size(outbox.Dequeue().Value);
        }

        /// <summary>The messages after n (the other end has those up to n), in order.</summary>
        public List<Msg> After(long n) { lock (outbox) return outbox.Where(kv => kv.Key > n).Select(kv => kv.Value).ToList(); }

        /// <summary>The link starts again from nothing (a player that joined again as a new one).</summary>
        public void Reset(string token)
        {
            lock (outbox) { tx = 0; outbox.Clear(); outBytes = 0; overflowed = false; }
            Interlocked.Exchange(ref rx, 0);
            Token = token;
        }

        static long Size(Msg m) => (m.Payload?.Length ?? 0) + (m.Data?.Length ?? 0) + 64;
        public static Msg AckMsg(long n) => Msg.Make("~ack", "-", "{[\"n\"]=" + n + "}");
        public static long ReadN(Msg m, string key = "n") => LuaLit.Parse(m.Payload) is Dictionary<object, object> t && t.TryGetValue(key, out var v) && v is double d ? (long)d : -1;

        /// <summary>How long a player whose connection dropped is waited for (MPFEVER_RESUMEGRACE, seconds; 0 or
        /// MPFEVER_RESUME=0: not waited for, it joins again as before).</summary>
        public static double Grace
        {
            get
            {
                if (Environment.GetEnvironmentVariable("MPFEVER_RESUME") == "0") return 0;
                return double.TryParse(Environment.GetEnvironmentVariable("MPFEVER_RESUMEGRACE"), NumberStyles.Float, CultureInfo.InvariantCulture, out var g) ? Math.Max(0, g) : 60;
            }
        }
    }

    /// <summary>One more Steam connection of a player, for the host's game only (savegame parts, SendParts): Steam limits each
    /// connection's rate, several carry it faster (design: 3.7). It carries no session message and is never a player.</summary>
    sealed class BulkLink
    {
        public TcpClient Tcp;
        public StreamWriter Writer;
        public readonly object Gate = new object();
        public volatile bool Dead;
        public int Index;
    }

    sealed class Peer
    {
        public int Id;
        /// <summary>When the connection was accepted (a Relay may drop one that is not let in within UnadmittedTimeoutSeconds).</summary>
        public readonly DateTime Born = DateTime.UtcNow;
        public string Name;
        public TcpClient Tcp;
        public StreamWriter Writer;
        public readonly object Gate = new object();
        /// <summary>The player was let in (its "join" accepted): only then does it receive and send session messages.</summary>
        public volatile bool Admitted;
        public string Address;
        /// <summary>The session's messages with this player (numbered from its admission), see SessionLink.</summary>
        public SessionLink Link;
        /// <summary>Its connection dropped and the host waits for it to come back (Relay.Away): what is sent to it is kept.</summary>
        public volatile bool Away;
        public DateTime AwaySince;
        /// <summary>When it last sent anything; and whether it acknowledges (an older MPFever does not: no watchdog then).</summary>
        public long LastRecvTicks;
        public volatile bool Acks;
        /// <summary>Its connection is closed on purpose (refused, kicked, replaced by a new join): it is not waited for.</summary>
        public volatile bool NoWait;
        /// <summary>The connection the watchdog cut (once).</summary>
        public TcpClient CutTcp;
        /// <summary>The player came through Steam (its game's module tunnels it to the Relay): its Steam id.</summary>
        public string SteamId;
        /// <summary>A Steam bulk connection, not a player (its first lines: steamtun kind=bulk, then "bulk" with the player's link).</summary>
        public volatile bool IsBulk;
        /// <summary>This player's bulk connections (Steam), live ones.</summary>
        public readonly List<BulkLink> Bulk = new List<BulkLink>();
        /// <summary>(0.9.4, #449, HOSTSILENT) How many sendings of a game (or of its differences) to this player are under way
        /// (MainForm.SendParts), and when the last one ended (ticks, 0 before any): see Relay.SilenceLimit.</summary>
        public int Sending;
        public long SentEndTicks;
    }

    /// <summary>The version of the relay protocol: what a launcher and the Linux relay (relay/) must agree on, whatever their MPFever
    /// versions. A launcher sends it in its join ("rp"); the relay refuses another number. Raise it only when the message format, the
    /// admission, the reconnection or the tun_ messages change (docs/RELAY.md). The "same MPFever version between players" rule is
    /// the host's, as with a host that listens itself.</summary>
    static class RelayProtocol
    {
        public const int Number = 1;

        /// <summary>The relay's own kinds ("tun_..."): the relay tells the host who joined and who hosts with them, and the host tells the relay
        /// what to do. A player never sends one, and a host never passes one of a player's on (a "tun_host" with migrate=true would make every
        /// player that receives it take over as the host).</summary>
        public static bool IsReserved(string kind) => kind != null && kind.StartsWith("tun_", StringComparison.Ordinal);

        /// <summary>The routing prefixes of a host's message to the relay: "@name:kind" to one player, "!name:kind" to all but one. Nothing a player
        /// sends starts with them: through a host that passes on what it does not know, one would aim a reserved kind at another player.</summary>
        public static bool IsRouting(string kind) => kind != null && kind.Length > 1 && (kind[0] == '@' || kind[0] == '!');
    }

    /// <summary>What the host's code (MainForm.OnHostMessage and the session around it) needs from the place its players connect to:
    /// a Relay (the host's own TCP listener) or a RemoteRelay (a server the host and the players all connect to, relay/).</summary>
    interface IRelay : IDisposable
    {
        event Action<Peer, Msg> Received;
        event Action<Peer> Joined, Left, Away;
        event Action<Peer, double, int> Resumed;
        Func<Peer, bool> MayWait { get; set; }
        double Grace { get; set; }
        Func<Peer, Msg, string> Admit { get; set; }
        string SteamSecret { get; set; }
        int Count { get; }
        int AdmittedCount { get; }
        int Port { get; }
        string[] PeerNames();
        Peer[] Admitted();
        Peer Find(string name);
        Dictionary<string, double> AwayNames();
        BulkLink[] BulkOf(Peer p);
        void Start(int port);
        void Send(Peer p, Msg m);
        bool TrySend(Peer p, Msg m);
        void Broadcast(Msg m, Peer except = null);
        void DropOlder(Peer p);
        void Deny(Peer p, string payload);
        int Kick(string name, string payload);
        void FinalizeAway(string why);
    }

    /// <summary>Host side: accepts TCP clients and relays every message to everybody else.</summary>
    sealed class Relay : IRelay
    {
        TcpListener listener;
        readonly List<Peer> peers = new List<Peer>();
        int nextId = 1;
        volatile bool stop;

        public event Action<Peer, Msg> Received;
        public event Action<Peer> Joined, Left;
        /// <summary>A player's connection dropped and the host waits for it (MayWait said so): it stays a player, its clock
        /// holds every game where it stopped, and what is sent to it is kept. Back within the grace: Resumed (seconds away,
        /// messages it got again); else Left.</summary>
        public event Action<Peer> Away;
        public event Action<Peer, double, int> Resumed;
        public Func<Peer, bool> MayWait { get; set; }
        public double Grace { get; set; } = 60;
        /// <summary>The secret the host's game module writes in the first line of every Steam tunnel it opens to this Relay
        /// (SteamNet): a connection that says "steamtun" is let in only from this PC with it. Null: no Steam tunnel.</summary>
        public string SteamSecret { get; set; }

        /// <summary>Decides whether a player who says "join" may come in (a dedicated server checks its password, its
        /// version and the number of players): null lets it in, otherwise the payload of the "denied" message it receives
        /// before its connection is closed. Unset: everybody comes in.</summary>
        public Func<Peer, Msg, string> Admit { get; set; }
        /// <summary>True: a connection that is not let in yet (it has an Admit that has not said yes) may only send a short text line
        /// (64 KB), no binary message, so that anybody on the Internet cannot make this process hold megabytes for nothing. False (the
        /// default): nothing is limited, as it always was. Only the Linux relay (relay/) sets it; a launcher's host, a dedicated
        /// server and public games never do.</summary>
        public bool StrictBeforeAdmission { get; set; }
        /// <summary>With Admit: seconds a connection may stay without being let in before it is cut (0: no limit, as before). A host that
        /// listens on the Internet (the Linux relay) sets it: a connection that says nothing otherwise stays for ever.</summary>
        public int UnadmittedTimeoutSeconds { get; set; }
        /// <summary>Connections accepted at once, let in or not (0: no limit, as before); the others are closed at once.</summary>
        public int MaxConnections { get; set; }

        public int Count { get { lock (peers) return peers.Count; } }

        /// <summary>The players let in, connected right now.</summary>
        public int AdmittedCount { get { lock (peers) return peers.Count(p => p.Admitted); } }

        /// <summary>The players connected right now (name#id), including those whose game is not ready yet.</summary>
        public string[] PeerNames() { lock (peers) return peers.Where(p => In(p) && p.Name != null).Select(p => p.Name).ToArray(); }

        /// <summary>A connection that takes part in the session: every one, unless an Admit rule decides (then the players
        /// it let in only).</summary>
        bool In(Peer p) => p.Admitted || Admit == null;

        /// <summary>The players connected right now, with their address.</summary>
        public Peer[] Admitted() { lock (peers) return peers.Where(p => p.Admitted).ToArray(); }

        /// <summary>The player of this name (name#id) taking part in the session, or null.</summary>
        public Peer Find(string name) { lock (peers) return peers.FirstOrDefault(p => In(p) && p.Name == name); }

        /// <summary>(0.6, the autotest pubtest) the port it listens on; 0 before Start.</summary>
        public int Port { get { try { return (listener?.LocalEndpoint as IPEndPoint)?.Port ?? 0; } catch { return 0; } } }

        /// <summary>(the standalone relay's --listen) the one address to listen on, for a relay that only a private network (a VPN, a LAN)
        /// may reach; null: every address, as always (a host's own listener never sets it).</summary>
        public IPAddress BindTo { get; set; }

        public void Start(int port)
        {
            // IPv4 and IPv6 on one socket (players behind DS-Lite, without a public IPv4 of their own, are reached over
            // IPv6); IPv4 only where the PC has no IPv6
            if (BindTo != null)
            {
                listener = new TcpListener(BindTo, port);
                listener.Start();
            }
            else
            try
            {
                listener = new TcpListener(IPAddress.IPv6Any, port);
                listener.Server.DualMode = true;
                listener.Start();
            }
            catch (Exception)
            {
                try { listener?.Stop(); } catch { }
                listener = new TcpListener(IPAddress.Any, port);
                listener.Start();
            }
            new Thread(AcceptLoop) { IsBackground = true, Name = "Relay accept" }.Start();
            new Thread(LinkLoop) { IsBackground = true, Name = "Relay links" }.Start();
            Log.W(L.F("Hôte : écoute TCP sur le port {0}", "Host: listening on TCP port {0}", port));
        }

        /// <summary>Twice a second: every player is told what the host has received from it (at least every 2 s, which also
        /// shows the link is alive); a player silent for 15 s is cut (Windows takes 20 to 45 s to notice a dead link); a
        /// player away for longer than the grace leaves.</summary>
        // (0.9.4, issue #449, HOSTSILENT) yoyo's session, 2026-11-20 16:26: a resynchronisation sent Bence 54.6 MB of differences over
        // four Steam connections (16 s); the Steam relay was full ("Connection already has 2 MB pending", Bence's side dropping
        // fragments) and nothing of Bence reached the host for 15 s: "nothing received for 15 s, connection cut", 5 s after the
        // sending. A player cut during a resynchronisation is not waited for: Bence came back as a new player, his game was restarted
        // and loaded the whole 449 MB game, two more resynchronisations, about 15 minutes for everybody. The client already gives a
        // host 40 s through Steam (Client.SilentLimit, #115); the host gave a player 15 s whatever the route. Now the host waits as
        // long as the client does (40 s through Steam, 15 s direct), the silence counts from the end of the last sending of a game
        // to that player, and during one it is cut only after SendingSilence s. MPFEVER_HOSTSILENT=0: 15 s, as before.
        internal const int SendingSilence = 120;
        internal static bool HostSilentOn() => Environment.GetEnvironmentVariable("MPFEVER_HOSTSILENT") != "0";

        /// <summary>(HOSTSILENT) The seconds of silence after which the host cuts a player: through Steam or not, a game being sent
        /// to it or not.</summary>
        internal static int SilenceLimit(bool steam, bool sending, bool on)
        {
            if (!on) return 15;
            int limit = Client.SilentLimit(steam);
            return sending ? Math.Max(limit, SendingSilence) : limit;
        }

        /// <summary>(HOSTSILENT) The whole seconds a player has been silent: since the last thing received from it, or, when later,
        /// since the end of the last sending of a game to it (the Steam relay still carries it for a while).</summary>
        internal static long SilenceSeconds(long nowTicks, long lastRecvTicks, long sentEndTicks, bool on)
        {
            long from = on && sentEndTicks > lastRecvTicks ? sentEndTicks : lastRecvTicks;
            return (nowTicks - from) / TimeSpan.TicksPerSecond;
        }

        void LinkLoop()
        {
            var told = new Dictionary<Peer, KeyValuePair<long, DateTime>>();
            while (!stop)
            {
                Thread.Sleep(500);
                var now = DateTime.UtcNow;
                if (UnadmittedTimeoutSeconds > 0 && Admit != null)
                {
                    Peer[] idle;
                    lock (peers) idle = peers.Where(q => !q.Admitted && !q.IsBulk && q.SteamId == null && q.Tcp != null && q.Tcp != q.CutTcp && (now - q.Born).TotalSeconds > UnadmittedTimeoutSeconds).ToArray();
                    foreach (var q in idle) { q.CutTcp = q.Tcp; NetAddr.Cut(q.Tcp); }
                }
                Peer[] all;
                lock (peers) all = peers.Where(q => q.Admitted && q.Link != null).ToArray();
                foreach (var q in all)
                {
                    if (q.Away)
                    {
                        if ((now - q.AwaySince).TotalSeconds > Grace) Finalize(q, L.T("pas revenu à temps", "not back in time"));
                        continue;
                    }
                    int limit = SilenceLimit(q.SteamId != null, Volatile.Read(ref q.Sending) > 0, HostSilentOn());
                    if (q.Acks && SilenceSeconds(now.Ticks, Interlocked.Read(ref q.LastRecvTicks), Interlocked.Read(ref q.SentEndTicks), HostSilentOn()) > limit
                        && q.Tcp != null && q.Tcp != q.CutTcp)
                    {
                        // (also frees a writer blocked on that connection)
                        Log.Warn(L.F("{0} : plus rien reçu depuis {1} s, connexion coupée", "{0}: nothing received for {1} s, connection cut", q.Name, limit));
                        q.CutTcp = q.Tcp;
                        NetAddr.Cut(q.Tcp);
                        continue;
                    }
                    long rx = q.Link.Rx;
                    if ((!told.TryGetValue(q, out var t) || t.Key != rx || (now - t.Value).TotalSeconds >= 2) && Monitor.TryEnter(q.Gate))
                    {
                        // (a writer busy on this player's connection - a savegame part on a slow link - delays its ack, not the others')
                        try { if (!q.Away) { SessionLink.AckMsg(rx).WriteTo(q.Writer); told[q] = new KeyValuePair<long, DateTime>(rx, now); } }
                        catch { }
                        finally { Monitor.Exit(q.Gate); }
                    }
                }
                foreach (var q in told.Keys.Where(q => !all.Contains(q)).ToList()) told.Remove(q);
            }
        }

        /// <summary>A player the host waited for leaves the session (the grace ran out, a resynchronisation starts, or it
        /// joined again as a new player).</summary>
        public void Finalize(Peer q, string why)
        {
            lock (q.Gate) lock (peers) { if (!q.Away || !peers.Remove(q)) return; q.Away = false; q.NoWait = true; }
            Log.Warn(L.F("{0} : plus attendu ({1})", "{0}: no longer waited for ({1})", q.Name, why));
            Left?.Invoke(q);
        }

        /// <summary>Every player the host waits for leaves (a resynchronisation replaces their world: they join again).</summary>
        public void FinalizeAway(string why)
        {
            Peer[] away;
            lock (peers) away = peers.Where(q => q.Away).ToArray();
            foreach (var q in away) Finalize(q, why);
        }

        /// <summary>The players the host waits for, with the seconds since their connection dropped.</summary>
        public Dictionary<string, double> AwayNames()
        {
            lock (peers) return peers.Where(q => q.Away && q.Name != null).ToDictionary(q => q.Name, q => (DateTime.UtcNow - q.AwaySince).TotalSeconds);
        }

        void AcceptLoop()
        {
            while (!stop)
            {
                try
                {
                    var c = listener.AcceptTcpClient();
                    if (MaxConnections > 0 && Count >= MaxConnections) { try { c.Close(); } catch { } continue; }
                    c.NoDelay = true;
                    NetAddr.KeepAlive(c);
                    var p = new Peer { Id = nextId++, Tcp = c, Writer = new StreamWriter(c.GetStream(), new UTF8Encoding(false)) { NewLine = "\n", AutoFlush = true } };
                    p.Name = "Player" + p.Id;
                    try { p.Address = c.Client.RemoteEndPoint?.ToString(); } catch { }
                    lock (peers) peers.Add(p);
                    Log.Dim(L.F("Connexion entrante de {0} (id {1})", "Incoming connection from {0} (id {1})", c.Client.RemoteEndPoint, p.Id));
                    new Thread(() => ReadLoop(p)) { IsBackground = true, Name = "Relay peer " + p.Id }.Start();
                }
                catch (Exception e) { if (!stop) Log.W("accept: " + e.Message); }
            }
        }

        void ReadLoop(Peer first)
        {
            var p = first;           // the player this connection speaks for: another one once it resumes a player's link
            var tcp = first.Tcp;     // this connection
            string endWhy = null;
            try
            {
                var r = new NetReader(tcp.GetStream()) { ChunkLargeBinary = StrictBeforeAdmission };
                Msg m;
                while (true)
                {
                    // (StrictBeforeAdmission, the Linux relay only: a connection not let in yet may send a short text line, nothing else)
                    bool strict = StrictBeforeAdmission && !In(p);
                    r.MaxLine = strict ? 64 * 1024 : int.MaxValue;
                    r.AllowBinary = !strict || p.IsBulk;
                    if ((m = r.Read()) == null) break;
                    Interlocked.Exchange(ref p.LastRecvTicks, DateTime.UtcNow.Ticks);
                    if (m.Kind == "steamtun")
                    {
                        // a player through Steam: the host's own game module, which carries it (first line only)
                        if (p.Admitted || p.SteamId != null || !SteamTunnel(p, m)) break;
                        continue;
                    }
                    if (p.IsBulk)
                    {
                        // (a bulk connection: its one line names the player's link; it then only carries the host's savegame parts)
                        if (m.Kind == "bulk") { AttachBulk(p, tcp, m); return; }
                        break;
                    }
                    if (p.Tcp != tcp) break;   // (the player went on over a newer connection)
                    if (m.Kind == "~ack") { p.Acks = true; long n = SessionLink.ReadN(m); if (n >= 0) p.Link?.Ack(n); continue; }
                    // (the player leaves on purpose: not waited for)
                    if (m.Kind == "~bye") { p.NoWait = true; continue; }
                    if (m.Kind.StartsWith("~", StringComparison.Ordinal)) continue;
                    if (m.Kind == "join")
                    {
                        if (p.Admitted) continue;
                        var back = Resume(p, m);
                        if (back != null) { p = back; continue; }
                        p.Name = Sanitize(m.From) + "#" + p.Id;
                        string refused = null;
                        try { refused = Admit?.Invoke(p, m); }
                        catch (Exception e) { Log.W("admit: " + e.Message); }
                        if (refused != null) { Deny(p, refused); break; }
                        // (a player the host waited for, back as a new one: it left)
                        Peer[] waited;
                        lock (peers) waited = peers.Where(q => q != p && q.Away && BaseOf(q.Name) == BaseOf(p.Name)).ToArray();
                        foreach (var q in waited) Finalize(q, L.T("revenu comme un nouveau joueur", "back as a new player"));
                        p.Link = new SessionLink { Token = SessionLink.NewToken() };
                        p.Admitted = true;
                        Joined?.Invoke(p);
                        continue;
                    }
                    if (!In(p)) continue;   // nothing counts before the player is let in
                    m.From = p.Name; // the relay decides who is speaking; the host decides who receives it
                    // (counted under the player's lock, which a claim takes to move the player to its new connection)
                    if (p.Link != null) lock (p.Gate) { if (p.Tcp != tcp) break; p.Link.Received(); }
                    // (0.9.4, #455) a full disk ends nobody's connection: said, the message lost (see SessionDisk)
                    try { Received?.Invoke(p, m); }
                    catch (Exception e) when (SessionDisk.FullOn && SessionDisk.IsFull(e)) { SessionDisk.Full(e, p.Name + " " + m.Kind); }
                }
            }
            catch (Exception e) { if (!stop && In(p)) Log.W($"{p.Name} : {e.Message}"); endWhy = e.Message; }
            // (0.6.7) a connection that ends before it joined said nothing: a join by Steam whose tunnel closed at once left only
            // "incoming connection from 127.0.0.1" in the host's log (2026-11-01 00:49:30). MPFEVER_QUIETCLOSE=1: as before
            if (!stop && p == first && !p.Admitted && !p.IsBulk && Environment.GetEnvironmentVariable("MPFEVER_QUIETCLOSE") != "1")
                Log.Warn(L.F("Connexion {0} (id {1}) fermée avant de rejoindre la session ({2})", "Connection {0} (id {1}) closed before joining the session ({2})",
                    p.Address, p.Id, endWhy ?? (p.SteamId == null ? L.T("rien reçu : pour Steam, voir native.log du jeu de l'hôte", "nothing received: for Steam, see the host game's native.log") : L.T("tunnel Steam ouvert, pas de demande de connexion", "Steam tunnel open, no join request"))));
            Ended(p, tcp);
        }

        /// <summary>The first line of a Steam tunnel: from this PC (the host's game module dials the Relay), with the session's
        /// secret; then the connection is that Steam player's (its join comes next). Anything else is closed.</summary>
        bool SteamTunnel(Peer p, Msg m)
        {
            var t = SteamNet.TunnelLine(m);
            bool local = false;
            try { var ep = p.Tcp.Client.RemoteEndPoint as IPEndPoint; local = ep != null && (IPAddress.IsLoopback(ep.Address) || (ep.Address.IsIPv4MappedToIPv6 && IPAddress.IsLoopback(ep.Address.MapToIPv4()))); } catch { }
            string k = t != null && t.TryGetValue("k", out var kv) ? kv as string : null;
            string kind = t != null && t.TryGetValue("kind", out var kd) ? kd as string : null;
            string who = m.From ?? "";
            bool idOk = SteamNet.IsSteamId("steam:" + who, out _) || (who.StartsWith("ip:", StringComparison.Ordinal) && SteamNet.TestIpPort > 0);
            var secret = SteamSecret;
            if (!local || secret == null || k == null || k.Length != secret.Length || !idOk || (kind != "main" && kind != "bulk")
                || !k.Select((c, i) => c == secret[i]).Aggregate(true, (a, b) => a & b))
            {
                Log.Warn(L.F("Connexion Steam refusée ({0})", "Steam connection refused ({0})", !local ? "not local" : secret == null ? "no secret" : !idOk ? "id" : kind != "main" ? "kind " + kind : "secret"));
                return false;
            }
            p.SteamId = who;
            p.IsBulk = kind == "bulk";
            p.Address = "steam:" + who + " (" + SteamNet.RouteText(t) + ")";
            Log.Dim(L.F("Connexion entrante par Steam de {0} ({1})", "Incoming connection through Steam from {0} ({1})", who, SteamNet.RouteText(t)));
            return true;
        }

        /// <summary>A Steam bulk connection named its player's link (tok): it joins that player's bulk connections until it ends.</summary>
        void AttachBulk(Peer conn, TcpClient tcp, Msg m)
        {
            var t = LuaLit.Parse(m.Payload) as Dictionary<object, object>;
            string tok = t != null && t.TryGetValue("tok", out var tv) ? tv as string : null;
            int index = t != null && t.TryGetValue("i", out var iv) && iv is double d ? (int)d : 0;
            Peer owner;
            lock (peers)
            {
                peers.Remove(conn);
                owner = string.IsNullOrEmpty(tok) ? null : peers.FirstOrDefault(q => q.Admitted && q.Link != null && q.Link.Token == tok);
            }
            if (owner == null) { Log.Warn(L.T("Connexion Steam supplémentaire refusée (joueur inconnu)", "Extra Steam connection refused (unknown player)")); NetAddr.Cut(tcp); return; }
            var b = new BulkLink { Tcp = tcp, Writer = conn.Writer, Index = index };
            lock (owner.Bulk) owner.Bulk.Add(b);
            Log.Dim(L.F("{0} : connexion Steam supplémentaire n°{1} pour les parties envoyées", "{0}: extra Steam connection #{1} for the games sent", owner.Name, index));
            try { var r = new NetReader(tcp.GetStream()); while (!stop && r.Read() != null) { } } catch { }
            b.Dead = true;
            lock (owner.Bulk) owner.Bulk.Remove(b);
            NetAddr.Cut(tcp);
        }

        /// <summary>A player's live bulk connections.</summary>
        public BulkLink[] BulkOf(Peer p) { lock (p.Bulk) return p.Bulk.Where(b => !b.Dead).ToArray(); }

        /// <summary>A connection ended. Its player is waited for when MayWait says so (Away), otherwise it leaves (Left);
        /// nothing when the player went on over a newer connection (it came back before this one was noticed dead).</summary>
        void Ended(Peer p, TcpClient tcp)
        {
            try { tcp.Close(); } catch { }
            bool wait = false, gone = false;
            lock (peers)
            {
                if (p.Tcp != tcp) return;
                if (!stop && !p.NoWait && p.Admitted && p.Link != null && !p.Link.Broken && Grace > 0 && MayWaitFor(p))
                {
                    if (!p.Away) p.AwaySince = DateTime.UtcNow;   // (still away: its connection back died while it was told what it missed)
                    p.Away = true;
                    wait = true;
                }
                else gone = peers.Remove(p);
            }
            if (wait) Away?.Invoke(p);
            else if (gone && In(p)) Left?.Invoke(p);
        }

        bool MayWaitFor(Peer p)
        {
            try { return MayWait != null && MayWait(p); }
            catch (Exception e) { Log.W("resume: " + e.Message); return false; }
        }

        /// <summary>A join that asks to go on with a link ("resume" = {tok, rx}): the player of that link takes this connection
        /// (the old one, if it still looked alive, is closed), is told what the host received from it ("resumed", rx), gets every
        /// message after the last it has, in order, and is a player of the session again; all under the player's lock, so that no
        /// message slips in between. Null: a plain join (unknown, gone, kicked, too much waiting, or more acknowledged than sent).
        /// If writing fails, the player is waited for again.</summary>
        Peer Resume(Peer conn, Msg join)
        {
            if (!(LuaLit.Parse(join.Payload) is Dictionary<object, object> t) || !t.TryGetValue("resume", out var rv) || !(rv is Dictionary<object, object> rc)) return null;
            string tok = rc.TryGetValue("tok", out var tv) ? tv as string : null;
            long rx = rc.TryGetValue("rx", out var xv) && xv is double xd ? (long)xd : -1;
            if (string.IsNullOrEmpty(tok) || rx < 0) return null;
            Peer old;
            lock (peers) old = peers.FirstOrDefault(q => q != conn && q.Admitted && q.Link != null && q.Link.Token == tok);
            string why = old == null ? L.T("inconnu ou parti", "unknown or gone") : null;
            TcpClient prev = null;
            int n = 0;
            double away = 0;
            if (old != null)
                lock (old.Gate)
                {
                    lock (peers)
                    {
                        if (!peers.Contains(old) || old.NoWait) why = L.T("inconnu ou parti", "unknown or gone");
                        else if (old.Link.Broken) why = L.T("trop de messages en attente", "too many messages waiting");
                        else if (rx > old.Link.Tx) why = "rx";
                        else { peers.Remove(conn); prev = old.Tcp; old.Tcp = conn.Tcp; }
                    }
                    if (why == null)
                    {
                        bool wasAway = old.Away;
                        old.Away = true;   // (until it has what it missed: what is sent to it meanwhile is only kept)
                        if (!wasAway) old.AwaySince = DateTime.UtcNow;
                        old.Writer = conn.Writer;
                        old.Address = conn.Address;
                        old.Acks = conn.Acks;
                        old.SteamId = conn.SteamId;
                        Interlocked.Exchange(ref old.LastRecvTicks, DateTime.UtcNow.Ticks);
                        away = wasAway ? (DateTime.UtcNow - old.AwaySince).TotalSeconds : 0;
                        old.Link.Ack(rx);
                        var missed = old.Link.After(rx);
                        Msg.Make("resumed", "MPFever", "{[\"rx\"]=" + old.Link.Rx + "}").WriteTo(old.Writer);
                        foreach (var m in missed) m.WriteTo(old.Writer);
                        n = missed.Count;
                        old.Away = false;
                    }
                }
            if (why != null)
            {
                Log.Warn(L.F("{0} : reprise de la session impossible ({1}), il la rejoint comme un nouveau joueur", "{0}: the session cannot go on ({1}), it joins it as a new player", Sanitize(join.From), why));
                return null;
            }
            if (prev != null && prev != old.Tcp) NetAddr.Cut(prev);   // (a connection that still looked alive: taken over)
            Log.Ok(L.F("{0} est revenu après {1:0} s : la session continue ({2} message(s) envoyé(s) à nouveau)", "{0} is back after {1:0} s: the session goes on ({2} message(s) sent again)", old.Name, away, n));
            Resumed?.Invoke(old, away, n);
            return old;
        }

        static string BaseOf(string n) { if (n == null) return ""; int i = n.LastIndexOf('#'); return i < 0 ? n : n.Substring(0, i); }

        /// <summary>Tells a player why it may not stay ("denied", payload: { reason = "...", ... }), then closes its
        /// connection (its MPFever does not reconnect).</summary>
        public void Deny(Peer p, string payload)
        {
            p.NoWait = true;
            Send(p, Msg.Make("denied", "MPFever", payload));
            try { p.Tcp.Client.Shutdown(SocketShutdown.Send); } catch { }
            Thread.Sleep(300);   // (closed at once, the message could be lost with the connection)
            try { p.Tcp.Close(); } catch { }
        }

        /// <summary>Closes the connections of a player known by its name (without #id, any case): it is told why first.
        /// Returns how many connections were closed.</summary>
        public int Kick(string name, string payload)
        {
            string Base(string n) { int i = n.LastIndexOf('#'); return i < 0 ? n : n.Substring(0, i); }
            var found = Admitted().Where(p => string.Equals(Base(p.Name), name, StringComparison.OrdinalIgnoreCase) || p.Name == name).ToList();
            foreach (var p in found)
            {
                // (a player the host waits for has no connection: it leaves now, and may not come back with its link)
                if (p.Away) { p.NoWait = true; Finalize(p, L.T("exclu", "kicked")); continue; }
                new Thread(() => Deny(p, payload)) { IsBackground = true, Name = "Kick " + p.Id }.Start();
            }
            return found.Count;
        }

        static string Sanitize(string s)
        {
            var t = new string((s ?? "").Where(ch => char.IsLetterOrDigit(ch) || ch == '_' || ch == '-').ToArray());
            return t.Length == 0 ? "Player" : (t.Length > 24 ? t.Substring(0, 24) : t);
        }

        /// <summary>A player who comes back (reconnection) under the same name: the old connection, which may still look
        /// alive after a network cut, is closed.</summary>
        public void DropOlder(Peer p)
        {
            string Base(string n) { int i = n.LastIndexOf('#'); return i < 0 ? n : n.Substring(0, i); }
            Peer[] all;
            lock (peers) all = peers.ToArray();
            foreach (var o in all)
                if (o != p && Base(o.Name) == Base(p.Name))
                {
                    Log.Warn(L.F("{0} : ancienne connexion fermée (reconnexion)", "{0}: old connection closed (reconnection)", o.Name));
                    o.NoWait = true;
                    NetAddr.Cut(o.Tcp);
                }
        }

        public void Send(Peer p, Msg m) => TrySend(p, m);

        /// <summary>Sends, and says whether it went (a closed connection: false). A session message goes into the player's
        /// link first: to a player the host waits for, it is only kept there (it gets it when it comes back).</summary>
        public bool TrySend(Peer p, Msg m)
        {
            try
            {
                lock (p.Gate)
                {
                    bool counted = p.Link != null && !SessionLink.IsControl(m.Kind);
                    if (counted) p.Link.Sent(m);
                    if (p.Away) return counted;
                    m.WriteTo(p.Writer);
                }
                return true;
            }
            catch (Exception e) { if (!p.Away) Log.Warn(L.F("envoi vers {0} : {1}", "sending to {0}: {1}", p.Name, e.Message)); return false; }
        }

        public void Broadcast(Msg m, Peer except = null)
        {
            Peer[] all;
            lock (peers) all = peers.Where(In).ToArray();   // (a connection not let in gets nothing, a savegame least of all)
            foreach (var p in all) if (p != except) Send(p, m);
        }

        public void Dispose()
        {
            stop = true;
            try { listener?.Stop(); } catch { }
            lock (peers) foreach (var p in peers) NetAddr.Cut(p.Tcp);
        }
    }

    /// <summary>Client side: one TCP connection to the host.</summary>
    sealed class Client : IDisposable
    {
        TcpClient tcp;
        StreamWriter writer;
        readonly object gate = new object();
        volatile bool stop;
        /// <summary>This player's session messages with the host, kept across its connections (see SessionLink).</summary>
        public readonly SessionLink Link;
        /// <summary>The join asked the host to go on with the link: the session's messages wait until it answers.</summary>
        volatile bool claimPending;
        long lastRecvTicks = DateTime.UtcNow.Ticks;
        volatile bool hostAcks;
        public event Action<Msg> Received;
        public event Action Closed;
        /// <summary>The host went on with this player's link after a cut ("resumed"): no welcome, no reload.</summary>
        public event Action Resumed;
        /// <summary>The host answered a claim with a plain welcome: the link starts again from nothing (what waited is lost).</summary>
        public event Action ResumeRefused;

        public Client(SessionLink link = null) { Link = link ?? new SessionLink(); }

        // (0.7.5, tests only: MPFEVER_TESTLAGMS=<ms>, 1 to 2000) this player's session messages, to the host and from it, held that
        // long each, in their order, as over a far network (two games on one PC answer each other in a few ms; the pacing of a real
        // server, its clocks arriving late, cannot be tried otherwise). Never set for a game: 0, nothing held
        internal static readonly int TestLagMs = int.TryParse(Environment.GetEnvironmentVariable("MPFEVER_TESTLAGMS"), out var tlag) && tlag > 0 && tlag <= 2000 ? tlag : 0;
        readonly Queue<KeyValuePair<long, Action>> lagQ = new Queue<KeyValuePair<long, Action>>();
        Thread lagThread;
        void Later(Action a)
        {
            lock (lagQ)
            {
                lagQ.Enqueue(new KeyValuePair<long, Action>(Environment.TickCount + TestLagMs, a));
                Monitor.Pulse(lagQ);
                if (lagThread == null)
                {
                    lagThread = new Thread(() =>
                    {
                        while (!stop)
                        {
                            KeyValuePair<long, Action> it;
                            lock (lagQ)
                            {
                                while (lagQ.Count == 0 && !stop) Monitor.Wait(lagQ, 200);
                                if (stop) break;
                                it = lagQ.Dequeue();
                            }
                            int wait = (int)(it.Key - Environment.TickCount);
                            if (wait > 0) Thread.Sleep(wait);
                            try { it.Value(); } catch (Exception e) { Log.W("test lag: " + e.Message); }
                        }
                    }) { IsBackground = true, Name = "MPFever test lag" };
                    lagThread.Start();
                    Log.Warn("TESTLAG: this player's messages held " + TestLagMs + " ms each way (MPFEVER_TESTLAGMS, tests only)");
                }
            }
        }
        /// <summary>The host refused this player (wrong password, server full, other version, kicked): raised with the
        /// "denied" payload, before Closed.</summary>
        public event Action<Dictionary<object, object>> Denied;
        /// <summary>(0.6) The host lets every arrival in by hand: this player waits for its answer ("admitwait", every 3 s
        /// before its welcome; not a message of the session's link).</summary>
        public event Action Waiting;

        /// <summary>Connects to the host. host may list several addresses (a Steam invitation gives the host's IPv4 and
        /// IPv6 addresses, "1.2.3.4:28090,[2a02:...]:28090"); each one may carry its port, else port. IPv6 is tried first:
        /// a host behind DS-Lite is only reachable that way. On a PC without IPv6 those attempts fail at once: the error
        /// then names the other attempts first and ends with one short note on IPv6 (issue #31).
        /// The password is the one of a dedicated server (none: null); the join also tells this MPFever's version
        /// (a dedicated server only lets in its own).</summary>
        /// <summary>(a host through a relay) the host does not want a player to take over when it leaves: the relay ends the session then (host migration, docs/RELAY.md).</summary>
        public bool NoHandover;

        /// <summary>(0.9.3) The key a host shows to a relay that has --host-key (the "hk" of its join); empty: none.</summary>
        public string HostKey;

        public void Connect(string host, int port, string name, string password = null, bool resume = false, bool tunnelHost = false, bool canTakeOver = false, string migrationToken = null)
        {
            // "steam:<id>" entries: through the host's Steam (the game's module, SteamNet), tried at the same time as the
            // addresses; a direct connection is taken when there is one (no rate limit), unless Steam was 1.5 s faster
            var specs = (host ?? "").Split(new[] { ',', ';', ' ' }, StringSplitOptions.RemoveEmptyEntries).Select(x => x.Trim()).ToList();
            var steamIds = specs.Where(x => SteamNet.IsSteamId(x, out _)).Select(x => x.Substring(6)).Distinct().ToList();
            var plain = string.Join(",", specs.Where(x => !x.StartsWith("steam:", StringComparison.OrdinalIgnoreCase)));
            if (Environment.GetEnvironmentVariable("MPFEVER_JOINSTEAM") == "1" && steamIds.Count > 0) plain = "";   // (tests: Steam only)
            var errors = new List<string>();
            string used = null;
            bool trySteam = steamIds.Count > 0 && SteamDir != null && SteamNet.Enabled;
            if (steamIds.Count > 0 && !trySteam) errors.Add("Steam : " + (SteamNet.Enabled ? L.T("pas de jeu pour s'y connecter", "no game to connect through") : L.T("désactivé", "turned off")));
            if (!trySteam)
            {
                tcp = ConnectTcp(plain, port, errors, out used);
                if (tcp == null) throw new IOException(errors.Count > 0 ? string.Join("  |  ", errors) : L.T("adresse vide", "empty address"));
            }
            else
            {
                // (0.7.13, see deadDirect) an address that let nothing of the host through before: Steam only for it
                if (DeadDirectOn() && plain.Length > 0)
                {
                    var dropped = new List<string>();
                    lock (deadDirect) plain = NetAddr.WithoutDead(plain, port, deadDirect, dropped);
                    if (dropped.Count > 0) Log.W("join: " + string.Join(", ", dropped) + " skipped (nothing of the host came through it before): through Steam");
                }
                var tcpErrors = new List<string>();
                string tcpUsed = null, steamUsed = null, steamErr = null;
                var tcpTask = plain.Length == 0 ? null : System.Threading.Tasks.Task.Run(() => ConnectTcp(plain, port, tcpErrors, out tcpUsed));
                var steamTask = System.Threading.Tasks.Task.Run(() =>
                {
                    try { return ConnectSteam(steamIds[0], out steamUsed); }
                    catch (Exception e) { steamErr = e.Message; return null; }
                });
                DateTime? steamAt = null;
                while (true)
                {
                    bool tcpDone = tcpTask == null || tcpTask.IsCompleted, steamDone = steamTask.IsCompleted;
                    var tcpRes = tcpTask != null && tcpTask.IsCompleted ? tcpTask.Result : null;
                    var steamRes = steamDone ? steamTask.Result : null;
                    if (steamRes != null && steamAt == null) steamAt = DateTime.UtcNow;
                    if (tcpRes != null) { tcp = tcpRes; used = tcpUsed; break; }
                    if (steamRes != null && (tcpDone || (DateTime.UtcNow - steamAt.Value).TotalSeconds >= 1.5)) { tcp = steamRes; used = steamUsed; break; }
                    if (tcpDone && steamDone) break;
                    Thread.Sleep(50);
                }
                // (the other way goes, when it connects later too)
                var won = tcp;
                steamTask.ContinueWith(t => { if (t.Result != null && t.Result != won) { SteamCancel(); NetAddr.Cut(t.Result); } });
                if (tcpTask != null) tcpTask.ContinueWith(t => { if (t.Result != null && t.Result != won) NetAddr.Cut(t.Result); });
                if (tcp == null)
                {
                    errors.AddRange(tcpErrors);
                    errors.Add("Steam : " + (steamErr ?? "?"));
                    throw new IOException(string.Join("  |  ", errors));
                }
                if (!(steamTask.IsCompleted && steamTask.Result == tcp)) steamReader = null;
            }
            writer = new StreamWriter(tcp.GetStream(), new UTF8Encoding(false)) { NewLine = "\n", AutoFlush = true };
            // (back after a cut, with the link of a session the host let this player into: the host goes on with it if it
            // still waits for this player)
            string claim = "";
            if (resume && !string.IsNullOrEmpty(Link.Token) && !Link.Broken)
            {
                claim = ",[\"resume\"]={[\"tok\"]=" + LuaLit.Quote(Link.Token) + ",[\"rx\"]=" + Link.Rx + "}";
                claimPending = true;
            }
            else Link.Reset(null);   // (a new player: the host counts from this join; what waited is dropped)
            myName = name;
            Send(Msg.Make("join", name, "{[\"v\"]=" + LuaLit.Quote(MainForm.Version)
                + (string.IsNullOrEmpty(password) ? "" : ",[\"pw\"]=" + LuaLit.Quote(password)) + claim + (tunnelHost ? ",[\"host\"]=true" + (string.IsNullOrEmpty(HostKey) ? "" : ",[\"hk\"]=" + LuaLit.Quote(HostKey)) : "") + (canTakeOver ? ",[\"mig\"]=true" : "") + (tunnelHost && NoHandover ? ",[\"nomig\"]=true" : "") + ",[\"rp\"]=" + RelayProtocol.Number + (string.IsNullOrEmpty(migrationToken) ? "" : ",[\"mtok\"]=" + LuaLit.Quote(migrationToken)) + "}"));
            viaSteam = used != null && used.StartsWith("steam:", StringComparison.Ordinal);
            usedDirect = viaSteam ? null : used;
            gotAny = false;
            new Thread(ReadLoop) { IsBackground = true, Name = "Client read" }.Start();
            new Thread(LinkLoop) { IsBackground = true, Name = "Client link" }.Start();
            Log.Ok(L.F("Client : connecté à {0}", "Client: connected to {0}", used));
        }

        /// <summary>The first address of the list that answers (IPv6 first), or null with the errors.</summary>
        static TcpClient ConnectTcp(string host, int port, List<string> errors, out string usedText)
        {
            usedText = null;
            var targets = new List<IPEndPoint>();
            foreach (var t in NetAddr.Parse(host, port))
            {
                if (IPAddress.TryParse(t.Key, out var ip)) { targets.Add(new IPEndPoint(ip, t.Value)); continue; }
                try { foreach (var a in Dns.GetHostAddresses(t.Key)) targets.Add(new IPEndPoint(a, t.Value)); }
                catch (Exception e) { errors.Add(NetAddr.Show(t.Key, t.Value) + " : " + e.Message); }
            }
            targets = targets.Where(e => e.AddressFamily == AddressFamily.InterNetworkV6).Concat(targets.Where(e => e.AddressFamily != AddressFamily.InterNetworkV6)).ToList();
            bool noIPv6 = false;   // an IPv6 address failed because this PC has no IPv6
            foreach (var ep in targets)
            {
                TcpClient c = null;
                try
                {
                    c = new TcpClient(ep.AddressFamily) { NoDelay = true };   // fails at once on a PC without IPv6
                    var task = c.ConnectAsync(ep.Address, ep.Port);
                    if (!task.Wait(TimeSpan.FromSeconds(targets.Count > 1 ? 8 : 20))) throw new TimeoutException(L.T("pas de réponse", "no answer"));
                    NetAddr.KeepAlive(c);
                    usedText = NetAddr.Show(ep.Address.ToString(), ep.Port);
                    return c;
                }
                catch (Exception e)
                {
                    try { c?.Close(); } catch { }
                    var inner = e is AggregateException ae && ae.InnerException != null ? ae.InnerException : e;
                    // no route to IPv6 or IPv6 turned off: this PC has no IPv6, not an error of the host. Its long Windows
                    // message per address came first and hid the reason of the IPv4 attempt ("host unreachable" stays an
                    // error of the host)
                    if (ep.AddressFamily == AddressFamily.InterNetworkV6 && inner is SocketException se
                        && (se.SocketErrorCode == SocketError.NetworkUnreachable || se.SocketErrorCode == SocketError.AddressFamilyNotSupported))
                        noIPv6 = true;
                    else
                        errors.Add(NetAddr.Show(ep.Address.ToString(), ep.Port) + " : " + inner.Message);
                }
            }
            // (after the other errors, and kept: for a host only reachable over IPv6 it is the reason)
            if (noIPv6) errors.Add(L.T("IPv6 : indisponible sur ce PC", "IPv6: not available on this PC"));
            return null;
        }

        /// <summary>The game whose module carries this player's Steam connection (its session folder), or null.</summary>
        public string SteamDir;
        NetReader steamReader;
        string steamCid, steamSid, myName;
        static int steamCids;
        readonly List<TcpClient> bulk = new List<TcpClient>();

        /// <summary>How many extra Steam connections a player opens for the host's savegame (MPFEVER_STEAMBULK, 0 to 8; 4).</summary>
        static int BulkWanted => int.TryParse(Environment.GetEnvironmentVariable("MPFEVER_STEAMBULK"), out int k) ? Math.Max(0, Math.Min(8, k)) : 4;

        /// <summary>Through Steam, once the host named this player's link: the extra connections that carry the host's game
        /// (each Steam connection has its own rate: four together are about four times as fast). Their messages go to Received
        /// like the main connection's; they are not counted in the link.</summary>
        void OpenBulk()
        {
            if (steamSid == null || SteamDir == null || BulkWanted == 0 || string.IsNullOrEmpty(Link.Token)) return;
            lock (bulk) { bulk.RemoveAll(c => !c.Connected); if (bulk.Count > 0) return; }
            string tok = Link.Token;
            for (int i = 0; i < BulkWanted; i++)
            {
                int index = i;
                new Thread(() =>
                {
                    try
                    {
                        var c = ConnectSteamTunnel(steamSid, SteamNet.MainPort + 1, "bulk", out var reader, out _, out _);
                        if (stop) { NetAddr.Cut(c); return; }
                        lock (bulk) bulk.Add(c);
                        var w = new StreamWriter(c.GetStream(), new UTF8Encoding(false)) { NewLine = "\n", AutoFlush = true };
                        Msg.Make("bulk", myName ?? "", "{[\"tok\"]=" + LuaLit.Quote(tok) + ",[\"i\"]=" + index + "}").WriteTo(w);
                        Msg m;
                        while (!stop && (m = reader.Read()) != null)
                            if (m.IsBinary) Received?.Invoke(m);
                    }
                    catch (Exception e) { if (!stop) Log.W(L.F("Client : connexion Steam supplémentaire n°{0} : {1}", "Client: extra Steam connection #{0}: {1}", index, e.Message)); }
                }) { IsBackground = true, Name = "Client bulk " + index }.Start();
            }
        }

        /// <summary>A connection to the host's Steam id through this PC's game: its module connects over Steam (P2P or Steam's
        /// relays) and dials a one-shot loopback listener here, whose first line carries the nonce given to it.</summary>
        TcpClient ConnectSteam(string sid, out string usedText)
        {
            // (0.6.7) tried three times: a tunnel the host's game closed at once (its dial-back timed out, see Since in
            // mpf_steamnet.cpp) failed the join, with no line in the log and no second try (2026-11-01). MPFEVER_STEAMTRIES=1: once
            int tries = int.TryParse(Environment.GetEnvironmentVariable("MPFEVER_STEAMTRIES"), out var nt) && nt >= 1 ? nt : 3;
            TcpClient c = null; NetReader reader = null; string cid = null;
            // (only a tunnel that failed quickly is tried again: one that waited for an answer in vain would only wait again)
            for (int a = 1; ; a++)
            {
                var t0 = DateTime.UtcNow;
                try { c = ConnectSteamTunnel(sid, SteamNet.MainPort, "main", out reader, out usedText, out cid); break; }
                catch (Exception e) when (a < tries && !stop && (DateTime.UtcNow - t0).TotalSeconds < 15)
                {
                    Log.Warn(L.F("Client : connexion par Steam, essai {0} sur {1} : {2}", "Client: connection through Steam, attempt {0} of {1}: {2}", a, tries, e.Message));
                    Thread.Sleep(1000);
                }
            }
            steamReader = reader;
            steamCid = cid;
            steamSid = sid;
            return c;
        }

        TcpClient ConnectSteamTunnel(string sid, int vport, string kind, out NetReader readerOut, out string usedText, out string cidOut)
        {
            usedText = null; readerOut = null; cidOut = null;
            if (!SteamNet.WaitReady(SteamDir, 120, out _, out string why)) throw new IOException(why);
            // (tests on one PC: the module's IP mode, once, by the main connection; a bulk one asking it again cut another's)
            int ipPort = SteamNet.TestIpPort;
            if (ipPort > 0 && kind == "main") SteamNet.Cmd(SteamDir, "ipmode connect 127.0.0.1:" + ipPort);
            var listener = new TcpListener(IPAddress.Loopback, 0);
            listener.Start();
            try
            {
                int local = ((IPEndPoint)listener.LocalEndpoint).Port;
                string nonce = SessionLink.NewToken();
                string cid = "c" + Process.GetCurrentProcess().Id + "-" + Interlocked.Increment(ref steamCids);
                cidOut = cid;
                SteamNet.Cmd(SteamDir, "connect " + cid + " " + sid + " " + vport + " " + local + " " + nonce + " " + kind);
                var accept = listener.AcceptTcpClientAsync();
                var end = DateTime.UtcNow.AddSeconds(45);
                while (!accept.Wait(250))
                {
                    var t = SteamNet.Tunnel(SteamDir, cid);
                    if (t != null && t.TryGetValue("state", out var state) && state == "closed")
                        throw new IOException(L.F("Steam a refusé ou perdu la connexion ({0} {1})", "Steam refused or lost the connection ({0} {1})",
                            t.TryGetValue("code", out var code) ? code : "?", t.TryGetValue("why", out var w) ? w : ""));
                    if (DateTime.UtcNow > end) { SteamNet.Cmd(SteamDir, "close " + cid); throw new TimeoutException(L.T("pas de réponse par Steam", "no answer through Steam")); }
                }
                var c = accept.Result;
                c.NoDelay = true;
                var reader = new NetReader(c.GetStream());
                var first = reader.Read();
                var f = SteamNet.TunnelLine(first);
                if (f == null || first.From != cid || !(f.TryGetValue("n", out var n) && n as string == nonce))
                {
                    NetAddr.Cut(c);
                    throw new IOException(L.T("tunnel Steam inattendu", "unexpected Steam tunnel"));
                }
                readerOut = reader;
                usedText = "steam:" + sid + " (" + SteamNet.RouteText(f) + ")";
                return c;
            }
            finally { try { listener.Stop(); } catch { } }
        }

        /// <summary>The Steam connection of this client, given up (another way won, or the client is closed).</summary>
        void SteamCancel()
        {
            var cid = steamCid;
            if (cid != null && SteamDir != null) try { SteamNet.Cmd(SteamDir, "close " + cid); } catch { }
        }

        void ReadLoop()
        {
            try
            {
                // (through Steam, the reader that took the tunnel's first line goes on: it may hold what came after it)
                var r = steamReader ?? new NetReader(tcp.GetStream());
                Msg m;
                while ((m = r.Read()) != null)
                {
                    Interlocked.Exchange(ref lastRecvTicks, DateTime.UtcNow.Ticks);
                    gotAny = true;
                    if (m.Kind == "~ack") { hostAcks = true; long n = SessionLink.ReadN(m); if (n >= 0) Link.Ack(n); continue; }
                    if (m.Kind.StartsWith("~", StringComparison.Ordinal)) continue;
                    if (m.Kind == "denied")
                    {
                        Denied?.Invoke(LuaLit.Parse(m.Payload) as Dictionary<object, object> ?? new Dictionary<object, object>());
                        continue;
                    }
                    if (m.Kind == "admitwait") { Waiting?.Invoke(); continue; }
                    if (m.Kind == "resumed")
                    {
                        // the host has this player's messages up to rx: the others, and those kept while the link was cut, go now
                        long rx = SessionLink.ReadN(m, "rx");
                        int n;
                        lock (gate)
                        {
                            Link.Ack(rx);
                            var again = Link.After(rx);
                            foreach (var x in again) x.WriteTo(writer);
                            n = again.Count;
                            claimPending = false;
                        }
                        Log.Ok(L.F("Client : la session continue ({0} message(s) envoyé(s) à nouveau)", "Client: the session goes on ({0} message(s) sent again)", n));
                        Resumed?.Invoke();
                        OpenBulk();
                        continue;
                    }
                    if (m.Kind == "welcome")
                    {
                        // a welcome names the link (after a claim the host could not take, it starts again from nothing: the
                        // messages kept for the host were never sent on this connection)
                        string tok = LuaLit.Parse(m.Payload) is Dictionary<object, object> w && w.TryGetValue("rtok", out var tv) ? tv as string : null;
                        bool refused;
                        lock (gate)
                        {
                            refused = claimPending;
                            if (refused) Link.Reset(tok);
                            else if (!string.IsNullOrEmpty(tok)) Link.Token = tok;   // (the welcomes after a world's load name none)
                            claimPending = false;
                        }
                        if (refused) { Log.Warn(L.T("Client : l'hôte n'attendait plus ce joueur : il rejoint la session comme un nouveau joueur", "Client: the host no longer waited for this player: it joins the session as a new player")); ResumeRefused?.Invoke(); }
                        OpenBulk();
                    }
                    // (a claim the host could not take: it let this player in as a new one, and a broadcast came before its welcome)
                    if (claimPending && !SessionLink.IsControl(m.Kind))
                    {
                        lock (gate) { Link.Reset(null); claimPending = false; }
                        Log.Warn(L.T("Client : l'hôte n'attendait plus ce joueur : il rejoint la session comme un nouveau joueur", "Client: the host no longer waited for this player: it joins the session as a new player"));
                        ResumeRefused?.Invoke();
                    }
                    Link.Received();
                    // (0.7.4, BUSYCUT: no silence cut while a message is handled, see LinkLoop)
                    Interlocked.Exchange(ref handlingSince, DateTime.UtcNow.Ticks);
                    if (TestLagMs > 0 && !SessionLink.IsControl(m.Kind) && !m.IsBinary)
                    {
                        // (tests, see TestLagMs: handed on later, in order)
                        var held = m;
                        Later(() => Received?.Invoke(held));
                        Interlocked.Exchange(ref handlingSince, 0);
                        Interlocked.Exchange(ref lastRecvTicks, DateTime.UtcNow.Ticks);
                        continue;
                    }
                    try { Received?.Invoke(m); }
                    // (0.9.4, #455) a full disk ends nobody's connection: said, the message lost (see SessionDisk)
                    catch (Exception e) when (SessionDisk.FullOn && SessionDisk.IsFull(e)) { SessionDisk.Full(e, m.Kind); }
                    finally
                    {
                        Interlocked.Exchange(ref handlingSince, 0);
                        Interlocked.Exchange(ref lastRecvTicks, DateTime.UtcNow.Ticks);
                    }
                }
            }
            catch (Exception e) { if (!stop) Log.W("client : " + e.Message); }
            bool leftHere = stop;
            stop = true;
            // (0.7.13, see deadDirect: a direct connection cut before anything of the host came, this player not leaving)
            if (!gotAny && !leftHere && usedDirect != null && DeadDirectOn())
                lock (deadDirect)
                    if (deadDirect.Add(usedDirect))
                        Log.W("join: nothing of the host came through " + usedDirect + ": the next attempts go through Steam");
            lock (bulk) { foreach (var c in bulk) NetAddr.Cut(c); bulk.Clear(); }
            Closed?.Invoke();
        }

        // (0.7.13, #164/#165: Hansen and ChristianHansen, 2026-11-08, the host behind a shared address of its provider (CGNAT) and
        // its router, which answers its own public address from inside: the player's direct connection to the host's address
        // connected at once, but nothing of the host ever came through it; the Steam tunnel, opened at the same time and working,
        // was let go for it ("closed before joining the session"), and after 19 s of silence the connection was lost, again and
        // again for 10 minutes. A direct address that let nothing of the host through, the player not leaving, is not tried
        // again in this MPFever's run when Steam can carry the session. MPFEVER_DEADDIRECT=0: tried every time, as before)
        static readonly HashSet<string> deadDirect = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        internal static bool DeadDirectOn() => Environment.GetEnvironmentVariable("MPFEVER_DEADDIRECT") != "0";
        volatile bool gotAny;
        string usedDirect;

        static int connections;
        bool viaSteam;
        /// <summary>(0.7.4, BUSYCUT) When the message being handled was read (ticks), 0 when none.</summary>
        long handlingSince;
        internal static bool BusyHolds(long handlingSince) => handlingSince != 0 && Environment.GetEnvironmentVariable("MPFEVER_BUSYCUT") != "1";

        /// <summary>(0.6.8, #115) How long the host may stay silent before the connection is cut: 15 s, 40 s through Steam.
        /// The Steam tunnel lives in the host's game, which can stay busy longer than 15 s with a world of 300 MB and more
        /// (saving it, sending it): a player was cut again and again while the host's game came down and after each reload.
        /// MPFEVER_SILENTCUT=s: s seconds; MPFEVER_STEAMSILENT=0: 15 s through Steam too, as before.</summary>
        internal static int SilentLimit(bool steam)
        {
            if (int.TryParse(Environment.GetEnvironmentVariable("MPFEVER_SILENTCUT"), NumberStyles.Integer, CultureInfo.InvariantCulture, out int s) && s > 0) return s;
            return steam && Environment.GetEnvironmentVariable("MPFEVER_STEAMSILENT") != "0" ? 40 : 15;
        }

        /// <summary>Twice a second the host is told what this player has received (at least every 2 s: the link is alive);
        /// a host silent for 15 s is cut. MPFEVER_TEST_CUT=s (tests): every connection is cut s seconds after it was made, the
        /// first one after MPFEVER_TEST_CUT_FIRST seconds (once the session runs).</summary>
        void LinkLoop()
        {
            long told = -1;
            var toldAt = DateTime.MinValue;
            var start = DateTime.UtcNow;
            double.TryParse(Environment.GetEnvironmentVariable("MPFEVER_TEST_CUT"), NumberStyles.Float, CultureInfo.InvariantCulture, out double cut);
            if (cut > 0 && Interlocked.Increment(ref connections) == 1
                && double.TryParse(Environment.GetEnvironmentVariable("MPFEVER_TEST_CUT_FIRST"), NumberStyles.Float, CultureInfo.InvariantCulture, out double first))
                cut = Math.Max(cut, first);
            while (!stop)
            {
                Thread.Sleep(500);
                var now = DateTime.UtcNow;
                long rx = Link.Rx;
                if (rx != told || (now - toldAt).TotalSeconds >= 2)
                {
                    told = rx; toldAt = now;
                    try { lock (gate) SessionLink.AckMsg(rx).WriteTo(writer); } catch { }
                }
                int silent = SilentLimit(viaSteam);
                // (0.7.4) Nothing is read while a message is handled: a player's MPFever that puts the host's game together and writes
                // it (82 MB on the user's server, 2026-11-06) heard nothing for more than 15 s and cut itself, then joined again and
                // again. The silence counts from the end of that handling. MPFEVER_BUSYCUT=1: as before
                if (BusyHolds(Interlocked.Read(ref handlingSince))) continue;
                if (hostAcks && (now.Ticks - Interlocked.Read(ref lastRecvTicks)) / TimeSpan.TicksPerSecond > silent)
                {
                    Log.Warn(L.F("Client : plus rien reçu de l'hôte depuis {0} s, connexion coupée", "Client: nothing received from the host for {0} s, connection cut", silent));
                    NetAddr.Cut(tcp);
                    break;
                }
                if (cut > 0 && (now - start).TotalSeconds >= cut)
                {
                    Log.Warn(L.F("Client : connexion coupée pour le test (MPFEVER_TEST_CUT={0})", "Client: connection cut for the test (MPFEVER_TEST_CUT={0})", cut));
                    NetAddr.Cut(tcp);
                    start = DateTime.MaxValue;
                }
            }
        }

        /// <summary>Sends a message to the host. A session message goes into the link first, and waits there while the host
        /// has not answered a claim (it goes after its "resumed", or is dropped by its plain welcome).</summary>
        public void Send(Msg m)
        {
            if (TestLagMs > 0 && !SessionLink.IsControl(m.Kind)) { Later(() => SendNow(m)); return; }
            SendNow(m);
        }
        void SendNow(Msg m)
        {
            try
            {
                lock (gate)
                {
                    bool counted = !SessionLink.IsControl(m.Kind);
                    if (counted) Link.Sent(m);
                    if (counted && claimPending) return;
                    m.WriteTo(writer);
                }
            }
            catch (Exception e) { Log.Warn(L.T("envoi vers l'hôte : ", "sending to the host: ") + e.Message); }
        }

        /// <summary>Leaves the session on purpose: the host is told ("~bye"), it does not wait for this player.</summary>
        public void Leave()
        {
            try { lock (gate) Msg.Make("~bye", "-", "{}").WriteTo(writer); } catch { }
            Dispose();
        }

        public void Dispose()
        {
            stop = true;
            NetAddr.Cut(tcp);
            lock (bulk) { foreach (var c in bulk) NetAddr.Cut(c); bulk.Clear(); }
        }
    }

    /// <summary>MPFever's connections over Steam, carried by the game's own Steam (the native module, mpf_steamnet.cpp): no port to
    /// open on a router. The module tunnels each Steam connection to a loopback TCP connection it dials itself, whose first line is
    /// "steamtun": on the host, to the Relay's port with the session's secret; on a player's PC, to a one-shot listener of its
    /// Client with a nonce. Commands are appended to steamnet_cmd.txt in the game's session folder; the module rewrites
    /// steamnet_status.txt every 500 ms. MPFEVER_STEAMNET=0: no Steam connection (the module stays off too).
    /// MPFEVER_STEAMNET_IP=&lt;port&gt; (tests on one PC, where both games are one Steam account): the same tunnels over UDP on
    /// 127.0.0.1:&lt;port&gt; (Steam's own sockets, "ipmode").</summary>
    static class SteamNet
    {
        public const int MainPort = 28090;
        static long seq;
        static readonly object cmdGate = new object();
        public static bool Enabled => Environment.GetEnvironmentVariable("MPFEVER_STEAMNET") != "0";
        public static int TestIpPort => int.TryParse(Environment.GetEnvironmentVariable("MPFEVER_STEAMNET_IP"), out int p) && p > 0 && p < 65535 ? p : 0;

        public static void Cmd(string dir, string line)
        {
            var path = Path.Combine(dir, "steamnet_cmd.txt");
            var text = Environment.TickCount + "-" + Interlocked.Increment(ref seq) + "\t" + line + "\r\n";
            var b = new UTF8Encoding(false).GetBytes(text);
            // (one writer at a time: FileMode.Append seeks to the end when the file opens, so two lines written at once - the
            // bulk connections are asked for together - landed on the same place and one was lost)
            lock (cmdGate)
                using (var fs = new FileStream(path, FileMode.Append, FileAccess.Write, FileShare.ReadWrite | FileShare.Delete)) fs.Write(b, 0, b.Length);
        }

        /// <summary>The module's status lines (the file is complete once its line "end=1" is read), or null.</summary>
        public static List<string> Status(string dir)
        {
            try
            {
                var path = Path.Combine(dir, "steamnet_status.txt");
                if (!File.Exists(path) || (DateTime.UtcNow - File.GetLastWriteTimeUtc(path)).TotalSeconds > 5) return null;
                string text;
                using (var fs = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete))
                using (var r = new StreamReader(fs, Encoding.UTF8)) text = r.ReadToEnd();
                var lines = text.Split(new[] { '\r', '\n' }, StringSplitOptions.RemoveEmptyEntries).ToList();
                int end = lines.IndexOf("end=1");
                return end < 0 ? null : lines.Take(end).ToList();
            }
            catch { return null; }
        }

        /// <summary>The fields of a status line ("a=1 b=2 ... why=text to the end of the line").</summary>
        public static Dictionary<string, string> Fields(string line)
        {
            var d = new Dictionary<string, string>();
            int w = line.IndexOf(" why=", StringComparison.Ordinal);
            if (w >= 0) { d["why"] = line.Substring(w + 5); line = line.Substring(0, w); }
            else if (line.StartsWith("why=", StringComparison.Ordinal)) { d["why"] = line.Substring(4); line = ""; }
            foreach (var kv in line.Split(' '))
            {
                int e = kv.IndexOf('=');
                if (e > 0) d[kv.Substring(0, e)] = kv.Substring(e + 1);
            }
            return d;
        }

        /// <summary>This game's Steam networking: ready (its Steam id), or not (why), within the seconds given.</summary>
        public static bool WaitReady(string dir, double seconds, out string sid, out string why)
        {
            sid = null; why = L.T("le jeu ne répond pas (Steam pas encore prêt dans le jeu)", "the game does not answer (Steam not ready in the game yet)");
            var end = DateTime.UtcNow.AddSeconds(seconds);
            while (true)
            {
                var st = Status(dir);
                if (st != null && st.Count > 0)
                {
                    var f = Fields(st[0]);
                    if (f.TryGetValue("ready", out var rd))
                    {
                        if (rd == "1" && f.TryGetValue("sid", out sid) && sid.Length > 0) return true;
                        if (rd == "-1") { why = f.TryGetValue("why", out var w) ? w : "off"; return false; }
                    }
                }
                if (DateTime.UtcNow >= end) return false;
                Thread.Sleep(250);
            }
        }

        /// <summary>A tunnel's status line (t=&lt;id&gt;), or null.</summary>
        public static Dictionary<string, string> Tunnel(string dir, string id)
        {
            var st = Status(dir);
            var line = st?.FirstOrDefault(l => l.StartsWith("t=" + id + " ", StringComparison.Ordinal));
            return line == null ? null : Fields(line);
        }

        /// <summary>A Steam id as a player gives it: "steam:7656119..." (an individual account of the public universe).</summary>
        public static bool IsSteamId(string s, out ulong sid)
        {
            sid = 0;
            if (s == null || !s.StartsWith("steam:", StringComparison.OrdinalIgnoreCase)) return false;
            if (!ulong.TryParse(s.Substring(6), NumberStyles.None, CultureInfo.InvariantCulture, out sid)) return false;
            return ((sid >> 52) & 0xF) == 1 && (sid >> 56) == 1;
        }

        /// <summary>The "steamtun" first line of a tunnel: its fields, or null.</summary>
        public static Dictionary<object, object> TunnelLine(Msg m) => m != null && m.Kind == "steamtun" ? LuaLit.Parse(m.Payload) as Dictionary<object, object> : null;

        /// <summary>"relay, 35 ms" for a tunnel's first line.</summary>
        public static string RouteText(Dictionary<object, object> t)
        {
            string route = t.TryGetValue("route", out var r) ? Convert.ToString(r, CultureInfo.InvariantCulture) : "?";
            string ping = t.TryGetValue("ping", out var p) ? Convert.ToString(p, CultureInfo.InvariantCulture) : "?";
            return route + ", " + ping + " ms";
        }
    }

    /// <summary>Host addresses as players type them: "1.2.3.4:28090", "[2a02:8071::1]:28090", "2a02:8071::1" (IPv6 without
    /// port), "name:28090", several separated by commas.</summary>
    static class NetAddr
    {
        /// <summary>Closes a connection so that its own reading thread ends at once and the other end sees it closed: a
        /// TcpClient only closed left its blocked read waiting (2 minutes, until Windows' keepalive gave up, in the test of
        /// 2026-10-25), and the other end was not told.</summary>
        public static void Cut(TcpClient c)
        {
            if (c == null) return;
            try { c.Client?.Shutdown(SocketShutdown.Both); } catch { }
            try { c.Client?.Close(); } catch { }
            try { c.Close(); } catch { }
        }

        /// <summary>TCP keepalive after 15 s of silence, every 3 s: a connection that died without a word (a router, a lost
        /// Wi-Fi) is noticed within about half a minute instead of hours. Issue #60: the host kept a player's dead connection
        /// until the player came back on a new one.</summary>
        public static void KeepAlive(TcpClient c)
        {
            try
            {
                c.Client.SetSocketOption(SocketOptionLevel.Socket, SocketOptionName.KeepAlive, true);
#if NET
                // (the Linux relay, relay/: no IOControl there, the same values as socket options)
                if (!OperatingSystem.IsWindows())
                {
                    c.Client.SetSocketOption(SocketOptionLevel.Tcp, SocketOptionName.TcpKeepAliveTime, 15);
                    c.Client.SetSocketOption(SocketOptionLevel.Tcp, SocketOptionName.TcpKeepAliveInterval, 3);
                    c.Client.SetSocketOption(SocketOptionLevel.Tcp, SocketOptionName.TcpKeepAliveRetryCount, 5);
                    return;
                }
#endif
                var v = new byte[12];
                BitConverter.GetBytes(1u).CopyTo(v, 0);
                BitConverter.GetBytes(15000u).CopyTo(v, 4);
                BitConverter.GetBytes(3000u).CopyTo(v, 8);
                c.Client.IOControl(IOControlCode.KeepAliveValues, v, null);
            }
            catch (Exception e) { Log.W("keepalive: " + e.Message); }
        }

        public static List<KeyValuePair<string, int>> Parse(string spec, int defaultPort)
        {
            var res = new List<KeyValuePair<string, int>>();
            foreach (var raw in (spec ?? "").Split(new[] { ',', ';', ' ' }, StringSplitOptions.RemoveEmptyEntries))
            {
                var s = raw.Trim();
                string host = s;
                int port = defaultPort;
                if (s.StartsWith("["))
                {
                    int close = s.IndexOf(']');
                    if (close < 0) { host = s.Trim('['); }
                    else
                    {
                        host = s.Substring(1, close - 1);
                        var rest = s.Substring(close + 1);
                        if (rest.StartsWith(":") && int.TryParse(rest.Substring(1), out int p)) port = p;
                    }
                }
                else if (s.Count(ch => ch == ':') == 1)
                {
                    int c = s.IndexOf(':');
                    if (int.TryParse(s.Substring(c + 1), out int p)) { port = p; host = s.Substring(0, c); }
                }
                if (host.Length > 0) res.Add(new KeyValuePair<string, int>(host, port));
            }
            return res;
        }

        public static string Show(string host, int port) => (host.Contains(":") ? "[" + host + "]" : host) + ":" + port;

        /// <summary>(0.7.13, #164/#165) The addresses of a list but those in dead (as Show writes them, "1.2.3.4:28090"); the ones
        /// left out go into dropped.</summary>
        public static string WithoutDead(string spec, int defaultPort, ICollection<string> dead, List<string> dropped)
        {
            var keep = new List<string>();
            foreach (var t in Parse(spec, defaultPort))
            {
                string shown = IPAddress.TryParse(t.Key, out var ip) ? Show(ip.ToString(), t.Value) : Show(t.Key, t.Value);
                if (dead != null && dead.Contains(shown)) { dropped?.Add(shown); continue; }
                keep.Add(Show(t.Key, t.Value));
            }
            return string.Join(",", keep);
        }

        /// <summary>The first address of a list, to show it: "1.2.3.4:28090".</summary>
        public static string First(string spec, int defaultPort)
        {
            var l = Parse(spec, defaultPort);
            return l.Count == 0 ? (spec ?? "") : Show(l[0].Key, l[0].Value);
        }

        /// <summary>This PC's public IPv6 addresses for invitations, the best first, or an empty list. First the address
        /// Windows uses for its own connections to the Internet (often a temporary one): routers that open a port per
        /// device (Vodafone Station "IPv6 Host Exposure") open it for the address they see that device use. Then the
        /// most stable one, when it is another.</summary>
        public static List<string> PublicIPv6List()
        {
            var res = new List<string>();
            try
            {
                // the source address of a route to a public IPv6 address (UDP "connect": nothing is sent)
                using (var u = new Socket(AddressFamily.InterNetworkV6, SocketType.Dgram, ProtocolType.Udp))
                {
                    u.Connect(IPAddress.Parse("2001:4860:4860::8888"), 53);
                    var a = ((IPEndPoint)u.LocalEndPoint).Address;
                    var b = a.GetAddressBytes();
                    if ((b[0] & 0xE0) == 0x20 && !(b[0] == 0x20 && b[1] == 0x02) && !a.IsIPv6Teredo) { a.ScopeId = 0; res.Add(a.ToString()); }
                }
            }
            catch { }
            var stable = PublicIPv6();
            if (stable != null && !res.Contains(stable)) res.Add(stable);
            return res;
        }

        /// <summary>This PC's public IPv6 address (global, the most stable one: given by the router's DHCPv6, else not a
        /// temporary one), or null.</summary>
        public static string PublicIPv6()
        {
            try
            {
                var found = new List<KeyValuePair<int, IPAddress>>();
                foreach (var nic in System.Net.NetworkInformation.NetworkInterface.GetAllNetworkInterfaces())
                {
                    if (nic.OperationalStatus != System.Net.NetworkInformation.OperationalStatus.Up) continue;
                    if (nic.NetworkInterfaceType == System.Net.NetworkInformation.NetworkInterfaceType.Loopback
                        || nic.NetworkInterfaceType == System.Net.NetworkInformation.NetworkInterfaceType.Tunnel) continue;
                    foreach (var u in nic.GetIPProperties().UnicastAddresses)
                    {
                        var a = u.Address;
                        if (a.AddressFamily != AddressFamily.InterNetworkV6) continue;
                        var b = a.GetAddressBytes();
                        if ((b[0] & 0xE0) != 0x20 || (b[0] == 0x20 && b[1] == 0x02) || a.IsIPv6Teredo) continue;   // global unicast, not 6to4 / Teredo
                        int rank = 2;
                        try
                        {
                            if (u.PrefixOrigin == System.Net.NetworkInformation.PrefixOrigin.Dhcp) rank = 0;
                            else if (u.SuffixOrigin != System.Net.NetworkInformation.SuffixOrigin.Random) rank = 1;
                            else if (u.AddressPreferredLifetime < 86400 * 2) rank = 3;   // a temporary address
                        }
                        catch { }
                        found.Add(new KeyValuePair<int, IPAddress>(rank, a));
                    }
                }
                return found.Count == 0 ? null : found.OrderBy(kv => kv.Key).First().Value.ToString();
            }
            catch { return null; }
        }
    }

    static class GameInstall
    {
        public const string AppId = "3493540";
        /// <summary>This launcher runs on Linux (under Mono): the dedicated server of server/.</summary>
        public static readonly bool IsLinux = Environment.OSVersion.Platform == PlatformID.Unix;
        /// <summary>MPFEVER_WINE=1: this Linux launcher starts the Windows game under Wine (same executable and same winhttp.dll module as the players').</summary>
        public static readonly bool WineMode = IsLinux && Environment.GetEnvironmentVariable("MPFEVER_WINE") == "1";
        /// <summary>A Linux path as Wine sees it (Z: is the Linux root).</summary>
        public static string WinPath(string p) => string.IsNullOrEmpty(p) ? p : "Z:" + p.Replace('/', '\\');

        /// <summary>(0.6.3) The game folder the player chose by hand (setting "gamedir"), for a game MPFever does not find itself (a
        /// GOG copy, a folder of its own): looked at after the usual places only. MPFEVER_GOG=0: not.</summary>
        public static string ChosenDir;

        public static bool IsGameDir(string d)
        {
            try { return !string.IsNullOrEmpty(d) && File.Exists(Path.Combine(d, "TransportFever3.exe")); } catch { return false; }
        }

        /// <summary>A copy of the game that Steam did not install (GOG, a folder of its own): not in a Steam library's
        /// steamapps\common. Its mods folder is not Steam's userdata, MPFever puts its mod into the game's mods\release.</summary>
        public static bool NotSteamCopy(string gameDir)
        {
            if (string.IsNullOrEmpty(gameDir) || Environment.GetEnvironmentVariable("MPFEVER_GOG") == "0") return false;
            var d = gameDir.Replace('/', '\\').TrimEnd('\\') + "\\";
            if (d.IndexOf(@"\steamapps\common\", StringComparison.OrdinalIgnoreCase) >= 0) return false;
            // (0.9.14, #688: two players on Linux with Proton) their Steam copy is at "S:\common\Transport Fever 3" for the game: a
            // drive of its own for the library's steamapps folder, whose name is not in the path. It was taken for another store's
            // copy: "experimental support", no steam_appid.txt, joining through Steam turned off. A copy in a folder "common" with
            // Steam's manifest of the game next to that folder is Steam's. MPFEVER_STEAMPATHOLD=1: the path alone, as before
            return Environment.GetEnvironmentVariable("MPFEVER_STEAMPATHOLD") == "1" || !SteamManifestNear(gameDir);
        }

        /// <summary>(0.9.14, #688) Whether Steam's manifest of the game (appmanifest_3493540.acf) lies where a Steam library keeps
        /// it for this game folder: &lt;library&gt;\steamapps\appmanifest_3493540.acf for &lt;library&gt;\steamapps\common\&lt;game&gt;,
        /// whatever the steamapps folder is called here (a drive's root under Proton, a mounted library).</summary>
        internal static bool SteamManifestNear(string gameDir)
        {
            try
            {
                var common = Path.GetDirectoryName(gameDir.Replace('/', '\\').TrimEnd('\\'));
                if (common == null || !Path.GetFileName(common).Equals("common", StringComparison.OrdinalIgnoreCase)) return false;
                var apps = Path.GetDirectoryName(common);
                return apps != null && File.Exists(Path.Combine(apps, "appmanifest_" + AppId + ".acf"));
            }
            catch { return false; }
        }

        /// <summary>(0.6.4.1) The diagnostic build sent to the players whose sessions resync without a known cause (#107, #109): a
        /// file diag.txt next to MPFever.exe (or MPFEVER_DIAG=1) turns on, in every game this launcher starts, the logs that tell
        /// where two games part: the free-id queue at every 50th step (native.log, "freeq step ...", compared by
        /// tools/freeq_diff.py: the first step where the games give new entities other ids), a dump of the state at every
        /// check (sdump rings) and the detailed logs. Off without that file: nothing changes for the other players.</summary>
        public static bool DiagOn()
            => Environment.GetEnvironmentVariable("MPFEVER_DIAG") == "1"
               || File.Exists(Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "diag.txt"));

        /// <summary>(0.6.4.1) The diagnostic build's variables for a game (see DiagOn); a test's own values are kept.</summary>
        public static void DiagEnv(System.Collections.Specialized.StringDictionary env)
        {
            if (!DiagOn()) return;
            foreach (var kv in new[] { ("MPFEVER_FREEQLOG", "1"), ("MPFEVER_SDUMP", "all"), ("MPFEVER_STEPLOG", "1") })
                if (string.IsNullOrEmpty(env[kv.Item1])) env[kv.Item1] = kv.Item2;
        }

        /// <summary>(0.6.4) Windows 11's Smart App Control (Defender's "Intelligent App Control"): 0 off, 1 on, 2 evaluation, -1
        /// unknown (an older Windows). When on, it blocks every file not signed by a known publisher: MPFever's winhttp.dll is
        /// not, and the game only says "Bad Image ... winhttp.dll ... error status 0xc0e90002", which the players could not
        /// understand. MPFEVER_SACSTATE=n: that state (tests).</summary>
        public static int SmartAppControlState()
        {
            if (int.TryParse(Environment.GetEnvironmentVariable("MPFEVER_SACSTATE"), out var forced)) return forced;
            try
            {
                using (var k = Registry.LocalMachine.OpenSubKey(@"SYSTEM\CurrentControlSet\Control\CI\Policy"))
                    if (k?.GetValue("VerifiedAndReputablePolicyState") is int v) return v;
            }
            catch { }
            return -1;
        }

        /// <summary>(0.6.4) Whether Smart App Control blocks MPFever's winhttp.dll: on only (in evaluation it blocks nothing).
        /// MPFEVER_SACWARN=0: never told, as before.</summary>
        public static bool SmartAppControlBlocks()
        {
            if (Environment.GetEnvironmentVariable("MPFEVER_SACWARN") == "0") return false;
            return SmartAppControlState() == 1;
        }

        /// <summary>(0.6.3) Where GOG installs the game: the folders its installer writes in the registry, then GOG's usual folders.</summary>
        public static IEnumerable<string> GogDirs()
        {
            var found = new List<string>();
            foreach (var root in new[] { @"SOFTWARE\WOW6432Node\GOG.com\Games", @"SOFTWARE\GOG.com\Games" })
            {
                try
                {
                    using (var k = Registry.LocalMachine.OpenSubKey(root))
                        if (k != null)
                            foreach (var id in k.GetSubKeyNames())
                                try { using (var g = k.OpenSubKey(id)) if (g?.GetValue("path") is string p) found.Add(p); } catch { }
                }
                catch { }
            }
            try
            {
                foreach (var drive in DriveInfo.GetDrives())
                {
                    if (drive.DriveType != DriveType.Fixed) continue;
                    var r = drive.RootDirectory.FullName;
                    found.Add(Path.Combine(r, "GOG Games", "Transport Fever 3"));
                    found.Add(Path.Combine(r, "Program Files (x86)", "GOG Galaxy", "Games", "Transport Fever 3"));
                    found.Add(Path.Combine(r, "Program Files", "GOG Galaxy", "Games", "Transport Fever 3"));
                    found.Add(Path.Combine(r, "Games", "Transport Fever 3"));
                }
            }
            catch { }
            return found;
        }

        public static string FindGameDir()
        {
            // 0. tests: the folder given (MPFEVER_GAMEDIR)
            var envDir = Environment.GetEnvironmentVariable("MPFEVER_GAMEDIR");
            if (IsGameDir(envDir)) return envDir;
            // (0.8.0) the copy the player chose (Steam, GOG or Epic, setting "gamedir"): first. Before, it came after Steam's, and a
            // PC with Steam and GOG (or Epic) always started Steam's. Only a player who chose one has it. MPFEVER_CHOSENFIRST=0: after
            // the usual places, as before
            if (Environment.GetEnvironmentVariable("MPFEVER_CHOSENFIRST") != "0" && Environment.GetEnvironmentVariable("MPFEVER_GOG") != "0" && IsGameDir(ChosenDir)) return ChosenDir;
            // 1. launcher placed inside the game folder (MPFever\...)
            var d = new DirectoryInfo(AppDomain.CurrentDomain.BaseDirectory);
            while (d != null)
            {
                if (File.Exists(Path.Combine(d.FullName, "TransportFever3.exe"))) return d.FullName;
                d = d.Parent;
            }
            // 2. Steam libraries
            foreach (var lib in SteamLibraries())
            {
                var p = Path.Combine(lib, "steamapps", "common", "Transport Fever 3");
                if (File.Exists(Path.Combine(p, "TransportFever3.exe"))) return p;
            }
            if (Environment.GetEnvironmentVariable("MPFEVER_GOG") == "0") return null;
            // 3. (0.6.3) the folder the player chose, 4. GOG
            if (IsGameDir(ChosenDir)) return ChosenDir;
            foreach (var p in GogDirs())
                if (IsGameDir(p)) return p;
            // 5. (0.8.0) the Epic Games Store's copy
            foreach (var p in EpicDirs())
                if (IsGameDir(p)) return p;
            return null;
        }

        /// <summary>(0.8.0) Where the Epic Games Store installed the game: its launcher's manifests (ProgramData) whose game is
        /// TransportFever3.exe (the DLCs' manifests have none).</summary>
        public static IEnumerable<string> EpicDirs()
        {
            var found = new List<string>();
            try
            {
                var dir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.CommonApplicationData), "Epic", "EpicGamesLauncher", "Data", "Manifests");
                if (Directory.Exists(dir))
                    foreach (var f in Directory.GetFiles(dir, "*.item"))
                        try
                        {
                            var t = File.ReadAllText(f);
                            var exe = System.Text.RegularExpressions.Regex.Match(t, "\"LaunchExecutable\"\\s*:\\s*\"([^\"]*)\"");
                            var loc = System.Text.RegularExpressions.Regex.Match(t, "\"InstallLocation\"\\s*:\\s*\"([^\"]*)\"");
                            if (!exe.Success || !loc.Success || !exe.Groups[1].Value.EndsWith("TransportFever3.exe", StringComparison.OrdinalIgnoreCase)) continue;
                            found.Add(loc.Groups[1].Value.Replace("\\\\", "\\"));
                        }
                        catch { }
            }
            catch { }
            return found;
        }

        /// <summary>(0.8.0) The store a copy of the game comes from, by the files next to it: "Epic" (EOS SDK), "GOG" (Galaxy or its
        /// goggame files), "Steam" (Steamworks, or a Steam library), "" otherwise.</summary>
        public static string PlatformOf(string gameDir)
        {
            try
            {
                if (string.IsNullOrEmpty(gameDir) || !Directory.Exists(gameDir)) return "";
                if (File.Exists(Path.Combine(gameDir, "EOSSDK-Win64-Shipping.dll"))) return "Epic";
                if (File.Exists(Path.Combine(gameDir, "Galaxy64.dll")) || Directory.GetFiles(gameDir, "goggame-*.info").Length > 0) return "GOG";
                if (File.Exists(Path.Combine(gameDir, "steam_api64.dll")) || !NotSteamCopy(gameDir)) return "Steam";
            }
            catch { }
            return "";
        }

        /// <summary>(0.8.0) Every copy of the game found on this PC (Steam's libraries, GOG, the Epic Games Store, the one chosen by
        /// hand), each once.</summary>
        public static List<string> AllCopies()
        {
            var all = new List<string>();
            void Add(string p)
            {
                try
                {
                    if (!IsGameDir(p)) return;
                    var f = Path.GetFullPath(p).TrimEnd('\\', '/');
                    if (!all.Any(x => string.Equals(x, f, StringComparison.OrdinalIgnoreCase))) all.Add(f);
                }
                catch { }
            }
            try { foreach (var lib in SteamLibraries()) Add(Path.Combine(lib, "steamapps", "common", "Transport Fever 3")); } catch { }
            try { foreach (var p in GogDirs()) Add(p); } catch { }
            try { foreach (var p in EpicDirs()) Add(p); } catch { }
            Add(ChosenDir);
            return all;
        }

        /// <summary>The game's language as written by the game or Steam (raw value, see L.Normalize), and where it was
        /// found: "game" (the language chosen in the game's options: profile.lua, language = { code = "de" }) or "steam"
        /// (the language Steam uses for the game, appmanifest_3493540.acf). Null when neither has one.</summary>
        public static string GameLanguage(out string where)
        {
            where = null;
            var steam = SteamPath();
            if (steam == null) return null;
            // 1. the game's own option: the most recently written profile.lua of the Steam users of this computer
            try
            {
                var userdata = Path.Combine(steam, "userdata");
                if (Directory.Exists(userdata))
                {
                    var files = Directory.GetDirectories(userdata)
                        .SelectMany(u => new[] { Path.Combine(u, AppId, "local", "profile.lua"), Path.Combine(u, AppId, "local", "settings.lua") })
                        .Where(File.Exists).OrderByDescending(File.GetLastWriteTimeUtc).ToList();
                    foreach (var f in files)
                    {
                        var code = LanguageInLua(File.ReadAllText(f));
                        if (code != null) { where = "game"; return code; }
                    }
                }
            }
            catch { }
            // 2. Steam's language for the game (Properties > General > Language)
            foreach (var lib in SteamLibraries())
            {
                try
                {
                    var acf = Path.Combine(lib, "steamapps", "appmanifest_" + AppId + ".acf");
                    if (!File.Exists(acf)) continue;
                    var m = System.Text.RegularExpressions.Regex.Match(File.ReadAllText(acf), @"""language""\s+""([^""]+)""");
                    if (m.Success) { where = "steam"; return m.Groups[1].Value; }
                }
                catch { }
            }
            return null;
        }

        /// <summary>The language code in the game's profile.lua (language = { code = "de", mod = { "" } }), or a plain
        /// language = "de" line; null when there is none.</summary>
        public static string LanguageInLua(string text)
        {
            var m = System.Text.RegularExpressions.Regex.Match(text, @"(?s)\blanguage\s*=\s*\{.{0,300}?\bcode\s*=\s*""([^""]+)""");
            if (!m.Success) m = System.Text.RegularExpressions.Regex.Match(text, @"(?m)^\s*(?:language|lang|locale)\s*=\s*""([^""]+)""");
            return m.Success && L.Normalize(m.Groups[1].Value) != null ? m.Groups[1].Value : null;
        }

        public static string SteamPath()
        {
            // The user's SteamPath can be stale (Steam reinstalled elsewhere: it still named the old folder, where only a
            // library was left, so the mod went nowhere and no savegame was found): the first of these that holds steam.exe,
            // then the running Steam's folder
            var cands = new List<string>();
            if (WineMode) { var ws = Environment.GetEnvironmentVariable("MPFEVER_STEAMPATH"); if (!string.IsNullOrEmpty(ws)) cands.Add(ws); }
            try { cands.Add(Registry.GetValue(@"HKEY_CURRENT_USER\Software\Valve\Steam", "SteamPath", null) as string); } catch { }
            try { cands.Add(Registry.GetValue(@"HKEY_LOCAL_MACHINE\SOFTWARE\WOW6432Node\Valve\Steam", "InstallPath", null) as string); } catch { }
            try { cands.Add(Registry.GetValue(@"HKEY_LOCAL_MACHINE\SOFTWARE\Valve\Steam", "InstallPath", null) as string); } catch { }
            try { cands.Add(Path.GetDirectoryName(Registry.GetValue(@"HKEY_CURRENT_USER\Software\Valve\Steam", "SteamExe", null) as string ?? "")); } catch { }
            try { foreach (var p in System.Diagnostics.Process.GetProcessesByName("steam")) try { cands.Add(Path.GetDirectoryName(p.MainModule.FileName)); } catch { } } catch { }
            foreach (var c in cands)
            {
                if (string.IsNullOrEmpty(c)) continue;
                var d = c.Replace('/', Path.DirectorySeparatorChar);
                try { if (File.Exists(Path.Combine(d, "steam.exe")) && Directory.Exists(Path.Combine(d, "userdata"))) return d; } catch { }
            }
            return cands.FirstOrDefault(c => !string.IsNullOrEmpty(c))?.Replace('/', Path.DirectorySeparatorChar);
        }

        public static IEnumerable<string> SteamLibraries()
        {
            var steam = SteamPath();
            if (steam == null) yield break;
            yield return steam;
            var vdf = Path.Combine(steam, "steamapps", "libraryfolders.vdf");
            if (!File.Exists(vdf)) yield break;
            foreach (var line in File.ReadAllLines(vdf))
            {
                var t = line.Trim();
                if (!t.StartsWith("\"path\"")) continue;
                var parts = t.Split('"');
                if (parts.Length >= 4) yield return parts[3].Replace(@"\\", @"\");
            }
        }

        /// <summary>Allows direct launches (and several instances) without Steam restarting the game.</summary>
        /// <summary>(0.7.18) The arguments that keep an Epic copy of the game from asking the Epic launcher to start it again
        /// ("-EpicPortal -epicapp=AppName"; AppName from the Epic launcher's manifest of that folder, MPFEVER_EPICAPP otherwise);
        /// null for any other copy (no EOSSDK-Win64-Shipping.dll next to the game). MPFEVER_EPICARGS=0: none.</summary>
        public static string EpicLaunchArgs(string gameDir)
        {
            try
            {
                if (Environment.GetEnvironmentVariable("MPFEVER_EPICARGS") == "0") return null;
                if (string.IsNullOrEmpty(gameDir) || !File.Exists(Path.Combine(gameDir, "EOSSDK-Win64-Shipping.dll"))) return null;
                var app = EpicAppName(gameDir) ?? Environment.GetEnvironmentVariable("MPFEVER_EPICAPP");
                if (string.IsNullOrEmpty(app) || !System.Text.RegularExpressions.Regex.IsMatch(app, "^[A-Za-z0-9]+$")) return null;
                return "-EpicPortal -epicapp=" + app;
            }
            catch { return null; }
        }

        /// <summary>(0.7.18) The Epic launcher's AppName of the game installed in that folder (its manifests in ProgramData), or null.</summary>
        public static string EpicAppName(string gameDir)
        {
            try
            {
                var dir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.CommonApplicationData), "Epic", "EpicGamesLauncher", "Data", "Manifests");
                if (!Directory.Exists(dir)) return null;
                string norm(string p) => Path.GetFullPath(p).TrimEnd('\\', '/').ToLowerInvariant();
                var want = norm(gameDir);
                foreach (var f in Directory.GetFiles(dir, "*.item"))
                {
                    var t = File.ReadAllText(f);
                    var loc = System.Text.RegularExpressions.Regex.Match(t, "\"InstallLocation\"\\s*:\\s*\"([^\"]*)\"");
                    var exe = System.Text.RegularExpressions.Regex.Match(t, "\"LaunchExecutable\"\\s*:\\s*\"([^\"]*)\"");
                    var app = System.Text.RegularExpressions.Regex.Match(t, "\"AppName\"\\s*:\\s*\"([^\"]*)\"");
                    if (!loc.Success || !app.Success || !exe.Success || exe.Groups[1].Value == "") continue;
                    if (norm(loc.Groups[1].Value.Replace("\\\\", "\\")) == want) return app.Groups[1].Value;
                }
            }
            catch { }
            return null;
        }

        public static void EnsureSteamAppId(string gameDir)
        {
            var f = Path.Combine(gameDir, "steam_appid.txt");
            if (!File.Exists(f)) { File.WriteAllText(f, AppId); Log.W(L.T("steam_appid.txt créé dans le dossier du jeu", "steam_appid.txt created in the game folder")); }
        }

        public static string FindModSource()
        {
            var d = new DirectoryInfo(AppDomain.CurrentDomain.BaseDirectory);
            while (d != null)
            {
                var m = Path.Combine(d.FullName, "mod", "mpfever_1");
                if (File.Exists(Path.Combine(m, "mod.json"))) return m;
                d = d.Parent;
            }
            return null;
        }

        /// <summary>Running under Wine or Proton (Linux, Steam Deck): Wine keeps its own key in the registry it emulates.</summary>
        public static bool UnderWine()
        {
            try { using (var k = Microsoft.Win32.Registry.CurrentUser.OpenSubKey(@"Software\Wine")) return k != null; } catch { return false; }
        }

        /// <summary>Copies the mod into every Steam user's TF3 mods folder. Under Wine or Proton (issue #93) also into the game's
        /// mods\release folder, where the game finds it there: each update of MPFever then reaches it too (MPFEVER_WINEMODS=0: not).</summary>
        public static int InstallMod()
        {
            var src = FindModSource();
            int w = 0;
            string game = null;
            // (0.8.17: this installation's own failure, see InstallFailed)
            InstallFailed = null;
            string anyFailed = null;
            try { game = FindGameDir(); } catch { }
            // (0.6.3) a copy Steam did not install (GOG): the same folder, where the game finds it too
            bool notSteam = NotSteamCopy(game);
            if (src != null && ((UnderWine() && Environment.GetEnvironmentVariable("MPFEVER_WINEMODS") != "0") || notSteam))
            {
                try
                {
                    var g = game;
                    var rel = g == null ? null : Path.Combine(g, "mods", "release");
                    if (rel != null && Directory.Exists(rel))
                    {
                        var dst = Path.Combine(rel, "mpfever_1");
                        InstallCopy(src, dst, Path.Combine(g, "mpfever_1.install"));
                        w = 1;
                        Log.Ok(L.T("Mod installé dans ", "Mod installed in ") + dst + (notSteam ? "" : " (Wine/Proton)"));
                    }
                }
                catch (Exception e)
                {
                    Log.W("mods\\release: " + e.Message);
                    // ((0.8.17, the review) a copy Steam did not install (GOG) finds the mod there only: its failure stops the start too)
                    if (notSteam) InstallFailed = e.Message;
                }
            }
            var steam = SteamPath();
            if (src == null || steam == null) { if (w == 0) Log.Err(L.T("Mod ou Steam introuvable, installation du mod ignorée", "Mod or Steam not found, mod installation skipped")); return w; }
            int n = w;
            var userdata = Path.Combine(steam, "userdata");
            // (0.7.17, #192 #196) a Steam account that never started Transport Fever 3 has no folder of the game yet: the mod went
            // nowhere, without a word, and the game stopped at once ("Mod was not cached in filesystem: mpfever_1::/mpfever_auto.lua").
            // The folder of the account signed in to Steam (or of the only account of this PC) is made. MPFEVER_MKLOCAL=0: as before
            bool mk = Environment.GetEnvironmentVariable("MPFEVER_MKLOCAL") != "0";
            if (mk)
                try
                {
                    var made = LocalToMake(userdata, ActiveSteamUser());
                    if (made != null) { Directory.CreateDirectory(made); Log.W(L.T("Dossier du jeu créé pour ce compte Steam : ", "The game's folder made for this Steam account: ") + made); }
                }
                catch (Exception e) { Log.W("local: " + e.Message); }
            if (!Directory.Exists(userdata)) { if (mk && w == 0) Log.Err(NoInstallText()); return w; }
            foreach (var u in Directory.GetDirectories(userdata))
            {
                var local = Path.Combine(u, AppId, "local");
                if (!Directory.Exists(local)) continue;
                var dst = Path.Combine(local, "mods", "mpfever_1");
                // (0.8.17, #401: see InstallCopy)
                try { InstallCopy(src, dst, Path.Combine(local, "mpfever_1.install")); }
                catch (Exception e)
                {
                    // ((0.8.17, the review) the start is stopped for the account signed in to Steam, or when no account got the mod)
                    anyFailed = e.Message;
                    var active = ActiveSteamUser();
                    if (active != null && string.Equals(Path.GetFileName(u), active, StringComparison.OrdinalIgnoreCase)) InstallFailed = e.Message;
                    Log.Err(L.T("Le mod n'a pas pu être installé dans ", "The mod could not be installed in ") + dst + " (" + e.Message + ")"
                        + (Directory.Exists(dst) ? L.T(" : l'ancienne copie est gardée.", ": the copy there before is kept.") : ""));
                    continue;
                }
                n++;
                Log.Ok(L.T("Mod installé dans ", "Mod installed in ") + dst);
            }
            if (n == 0 && mk) Log.Err(NoInstallText());
            if (n == 0 && anyFailed != null && InstallFailed == null) InstallFailed = anyFailed;
            // (0.6.9: the game's DLCs on this PC, which every player of a session needs alike, see Mods.InstalledDlcs)
            try { Log.W(L.T("DLC du jeu sur ce PC : ", "The game's DLCs on this PC: ") + Mods.InstalledDlcs()); } catch { }
            return n;
        }

        /// <summary>(0.8.8, #294) Whether the game can find MPFever's mod once started: this MPFever has its mod folder beside it
        /// (it is installed at every start), or a copy is already in one of the folders given (the game's mods\release, each Steam
        /// account's local\mods). MPFever.exe started alone (out of the archive, or its files taken away by an antivirus) has
        /// neither: the game, started with "--script mpfever_1::/mpfever_auto.lua", stopped at once ("File not found (unknown mod)").</summary>
        public static bool ModReachable(string modSource, IEnumerable<string> modsDirs)
        {
            if (!string.IsNullOrEmpty(modSource)) return true;
            foreach (var d in modsDirs ?? new string[0])
            {
                try { if (!string.IsNullOrEmpty(d) && File.Exists(Path.Combine(d, "mpfever_1", "mod.json"))) return true; } catch { }
            }
            return false;
        }

        /// <summary>The folders the game looks for MPFever's mod in: the game's mods\release, each Steam account's local\mods.</summary>
        public static List<string> ModsDirs(string gameDir)
        {
            var r = new List<string>();
            try { if (!string.IsNullOrEmpty(gameDir)) r.Add(Path.Combine(gameDir, "mods", "release")); } catch { }
            try
            {
                var steam = SteamPath();
                var userdata = steam == null ? null : Path.Combine(steam, "userdata");
                if (userdata != null && Directory.Exists(userdata))
                    foreach (var u in Directory.GetDirectories(userdata)) r.Add(Path.Combine(u, AppId, "local", "mods"));
            }
            catch { }
            return r;
        }

        static string NoInstallText() => L.T("Le mod n'a pu être installé nulle part : lancez une fois Transport Fever 3 depuis Steam (jusqu'au menu principal), fermez-le, puis relancez MPFever.",
            "The mod could not be installed anywhere: start Transport Fever 3 once from Steam (up to its main menu), close it, then start MPFever again.");

        /// <summary>(0.7.17, #192) The Steam account signed in now (its number, the name of its folder in userdata), null if none.</summary>
        public static string ActiveSteamUser()
        {
            try
            {
                using (var k = Microsoft.Win32.Registry.CurrentUser.OpenSubKey(@"Software\Valve\Steam\ActiveProcess"))
                {
                    var v = k?.GetValue("ActiveUser");
                    if (v is int i && i != 0) return ((uint)i).ToString();
                }
            }
            catch { }
            return null;
        }

        /// <summary>(0.7.17, #192) The game's "local" folder to make so that the mod can be put in: the signed-in account's (active,
        /// its folder in userdata), or the only account's of this PC; null when there is one already, or no account to choose.</summary>
        public static string LocalToMake(string userdata, string active)
        {
            if (string.IsNullOrEmpty(userdata) || !Directory.Exists(userdata)) return null;
            var accounts = Directory.GetDirectories(userdata).Where(d => { var nm = Path.GetFileName(d); return nm.Length > 0 && nm.All(char.IsDigit) && nm != "0"; }).ToList();
            if (accounts.Any(d => Directory.Exists(Path.Combine(d, AppId, "local")))
                && (active == null || Directory.Exists(Path.Combine(userdata, active, AppId, "local")))) return null;
            string acc = null;
            if (active != null && Directory.Exists(Path.Combine(userdata, active))) acc = Path.Combine(userdata, active);
            else if (accounts.Count == 1) acc = accounts[0];
            if (acc == null) return null;
            var local = Path.Combine(acc, AppId, "local");
            return Directory.Exists(local) ? null : local;
        }

        /// <summary>(0.7.7) The game's autosave interval in minutes (its options, settings.lua: autosaveIntervalMinutes) from the
        /// most recently written settings.lua of the Steam users of this computer; null when none says it.</summary>
        public static int? GameAutosaveMinutes()
        {
            try
            {
                var steam = SteamPath();
                var userdata = steam == null ? null : Path.Combine(steam, "userdata");
                if (userdata == null || !Directory.Exists(userdata)) return null;
                var files = Directory.GetDirectories(userdata).Select(u => Path.Combine(u, AppId, "local", "settings.lua"))
                    .Where(File.Exists).OrderByDescending(File.GetLastWriteTimeUtc);
                foreach (var f in files)
                {
                    var m = System.Text.RegularExpressions.Regex.Match(File.ReadAllText(f), @"autosaveIntervalMinutes\s*=\s*(\d+)");
                    if (m.Success && int.TryParse(m.Groups[1].Value, out var v)) return Math.Max(0, Math.Min(1440, v));
                }
            }
            catch { }
            return null;
        }

        /// <summary>Adds the mod to the game's default mod selection (settings.lua, mainMenuState.activeModsState), so
        /// that every new game includes it. Only while the game is closed (it rewrites settings.lua on exit).</summary>
        public static void EnsureModActive()
        {
            if (Process.GetProcessesByName("TransportFever3").Length > 0) return;
            var steam = SteamPath();
            if (steam == null) return;
            var userdata = Path.Combine(steam, "userdata");
            if (!Directory.Exists(userdata)) return;
            foreach (var u in Directory.GetDirectories(userdata))
            {
                var f = Path.Combine(u, AppId, "local", "settings.lua");
                if (!File.Exists(f)) continue;
                var s = File.ReadAllText(f);
                int i = s.IndexOf("activeModsState = {", StringComparison.Ordinal);
                if (i < 0) continue;
                int open = s.IndexOf('{', i), close = s.IndexOf('}', open);
                if (close < 0) continue;
                if (s.Substring(open, close - open).Contains("\"mpfever_1\"")) continue;
                var bak = f + ".bak_mpfever";
                if (!File.Exists(bak)) File.Copy(f, bak);
                s = s.Substring(0, open + 1) + " \"mpfever_1\"," + s.Substring(open + 1);
                File.WriteAllText(f, s);
                Log.Ok(L.T("Mod activé pour les nouvelles parties (", "Mod enabled for new games (") + f + ")");
            }
        }

        /// <summary>Puts the native module next to the game as winhttp.dll: the game imports WINHTTP.dll and Windows
        /// looks in the game folder first, so the game loads the module itself at startup (it relays every WinHTTP
        /// call to the system library, and stays inert unless the game was started by MPFever).</summary>
        public static void InstallNative(string gameDir) { NativeStatus = InstallNative(gameDir, AppDomain.CurrentDomain.BaseDirectory); }

        /// <summary>(0.6.5, #111) What InstallNative found: null (installed or up to date), "missing" (no winhttp.dll next to
        /// MPFever.exe: the archive not wholly extracted), "other" (another mod's dll in the game folder), "busy" (the game's
        /// is an old one and the game is running).</summary>
        public static string NativeStatus;

        /// <summary>InstallNative with the folder of MPFever's own winhttp.dll given (the self-test); the status, see NativeStatus.</summary>
        public static string InstallNative(string gameDir, string srcDir)
        {
            var src = Path.Combine(srcDir, "winhttp.dll");
            var dst = Path.Combine(gameDir, "winhttp.dll");
            // a game started by Steam from an MPFever invitation starts MPFever.exe from this path
            try { File.WriteAllText(Path.Combine(gameDir, "mpfever_path.txt"), System.Reflection.Assembly.GetExecutingAssembly().Location, Encoding.Unicode); } catch (Exception e) { Log.W("mpfever_path.txt: " + e.Message); }
            if (!File.Exists(src)) { Log.Warn(L.T("winhttp.dll absent à côté de MPFever.exe : module natif non installé", "winhttp.dll missing next to MPFever.exe: native module not installed")); return "missing"; }
            if (File.Exists(dst))
            {
                var cur = File.ReadAllBytes(dst);
                if (cur.SequenceEqual(File.ReadAllBytes(src))) return null;
                if (Encoding.ASCII.GetString(cur).IndexOf("mpfever_native", StringComparison.Ordinal) < 0)
                {
                    Log.Warn(L.T("Un autre winhttp.dll (autre mod ?) est déjà dans le dossier du jeu : module natif non installé", "Another winhttp.dll (another mod?) is already in the game folder: native module not installed"));
                    return "other";
                }
            }
            try
            {
                File.Copy(src, dst, true);
                Log.Ok(L.T("Module natif installé : ", "Native module installed: ") + dst);
                return null;
            }
            catch (IOException) { Log.Warn(L.T("Module natif : fermez Transport Fever 3 puis relancez MPFever pour le mettre à jour", "Native module: close Transport Fever 3, then restart MPFever to update it")); return "busy"; }
        }

        /// <summary>The savegame folders the game itself gave (save_dirs.txt of the MPFever page, kept in the settings): a
        /// game not installed through Steam keeps its savegames elsewhere than Steam's userdata (issue #76).</summary>
        public static readonly List<string> GameSaveDirs = new List<string>();

        /// <summary>Adds the folders of a save_dirs.txt; true when one was new.</summary>
        public static bool AddGameSaveDirs(IEnumerable<string> lines)
        {
            bool added = false;
            lock (GameSaveDirs)
                foreach (var l in lines)
                {
                    var d = (l ?? "").Trim().Replace('/', Path.DirectorySeparatorChar);
                    try
                    {
                        if (d == "" || !Path.IsPathRooted(d) || !Directory.Exists(d)) continue;
                        d = Path.GetFullPath(d).TrimEnd(Path.DirectorySeparatorChar);
                    }
                    catch { continue; }
                    if (GameSaveDirs.Any(x => string.Equals(x, d, StringComparison.OrdinalIgnoreCase))) continue;
                    GameSaveDirs.Add(d);
                    added = true;
                }
            return added;
        }

        /// <summary>The savegame folders of every Steam user of this PC (created if missing), then those the game gave.</summary>
        public static List<string> SaveDirs()
        {
            var dirs = new List<string>();
            var steam = SteamPath();
            var userdata = steam == null ? null : Path.Combine(steam, "userdata");
            if (userdata != null && Directory.Exists(userdata))
                foreach (var u in Directory.GetDirectories(userdata))
                {
                    var local = Path.Combine(u, AppId, "local");
                    if (!Directory.Exists(local)) continue;
                    var save = Path.Combine(local, "save");
                    Directory.CreateDirectory(save);
                    dirs.Add(save);
                }
            lock (GameSaveDirs)
                foreach (var d in GameSaveDirs)
                    if (!dirs.Any(x => string.Equals(Path.GetFullPath(x).TrimEnd(Path.DirectorySeparatorChar), d, StringComparison.OrdinalIgnoreCase)))
                        dirs.Add(d);
            return dirs;
        }

        /// <summary>The most recent file of a savegame (name.sav), or null.</summary>
        public static string FindSave(string name)
        {
            return SaveDirs().Select(d => Path.Combine(d, name + ".sav")).Where(File.Exists)
                .OrderByDescending(File.GetLastWriteTimeUtc).FirstOrDefault();
        }

        /// <summary>(0.8.17) The last installation's error, or null.</summary>
        public static string InstallFailed;

        /// <summary>(0.8.17, #401: lgeru's disk was full: the launcher deleted the mod's copy, the new one stopped halfway ("not enough
        /// space on the disk"), and the game started with half a mod: "File was not cached in filesystem: mpfever_1::/mpfever_auto.lua",
        /// the game closed.) The mod is copied into a folder beside the game's mods folder first (not in it: the game would take it
        /// for a mod), then put in place of the old copy only once whole; a failed copy leaves the old one as it was. A mirror as
        /// before: files taken out of the mod go. MPFEVER_SAFEINSTALL=0: deleted, then copied, as before</summary>
        internal static void InstallCopy(string src, string dst, string tmp)
        {
            if (Environment.GetEnvironmentVariable("MPFEVER_SAFEINSTALL") == "0")
            {
                if (Directory.Exists(dst)) Directory.Delete(dst, true);
                CopyDir(src, dst);
                return;
            }
            try { if (Directory.Exists(tmp)) Directory.Delete(tmp, true); } catch { }
            try { CopyDir(src, tmp); }
            catch
            {
                try { if (Directory.Exists(tmp)) Directory.Delete(tmp, true); } catch { }
                throw;
            }
            // ((0.8.17, the review) a name of its own for the old copy (a leftover that cannot be deleted never blocks the next
            // installs), a few tries for a folder briefly locked (an antivirus, an indexer), and no half step left behind)
            var old = tmp + ".old" + DateTime.UtcNow.Ticks;
            try { foreach (var o in Directory.GetDirectories(Path.GetDirectoryName(tmp) ?? ".", Path.GetFileName(tmp) + ".old*")) try { Directory.Delete(o, true); } catch { } } catch { }
            void Retry(Action act)
            {
                for (int k = 0; ; k++)
                {
                    try { act(); return; }
                    catch { if (k >= 4) throw; System.Threading.Thread.Sleep(250); }
                }
            }
            try { if (Directory.Exists(dst)) Retry(() => Directory.Move(dst, old)); }
            catch { try { Directory.Delete(tmp, true); } catch { } throw; }
            // ((0.9.8, #538) the folder the copy goes into: an account's local folder without a mods folder yet (made for this account
            // a moment before, or a game never started there) failed with "Could not find a part of the path", and the player was told
            // to free some space. MPFEVER_MKMODSDIR=0: as before)
            if (Environment.GetEnvironmentVariable("MPFEVER_MKMODSDIR") != "0")
                try { var parent = Path.GetDirectoryName(dst); if (!string.IsNullOrEmpty(parent)) Directory.CreateDirectory(parent); }
                catch { try { Directory.Delete(tmp, true); } catch { } throw; }
            try { Retry(() => Directory.Move(tmp, dst)); }
            catch
            {
                // (the old copy back where it was)
                try { if (!Directory.Exists(dst) && Directory.Exists(old)) Directory.Move(old, dst); } catch { }
                try { if (Directory.Exists(tmp)) Directory.Delete(tmp, true); } catch { }
                throw;
            }
            try { if (Directory.Exists(old)) Directory.Delete(old, true); } catch { }
        }

        internal static void CopyDir(string src, string dst)
        {
            Directory.CreateDirectory(dst);
            foreach (var f in Directory.GetFiles(src)) File.Copy(f, Path.Combine(dst, Path.GetFileName(f)), true);
            foreach (var d in Directory.GetDirectories(src)) CopyDir(d, Path.Combine(dst, Path.GetFileName(d)));
        }
    }
}
