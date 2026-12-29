"""Offline test of #668 (0.9.14, launcher/Mods.cs GameCopy / GameFolderInfo / GameFolderCompare, Describe, Compare, Scan;
mod/mpfever_1/content/mpfever_menu.lua).

#668 (2026-12-24, JumperGaming's host and oleks, 0.9.13, 137 mods): a resynchronisation every 3 to 4 minutes, 8 in 29 minutes of
play. "vehicles" differed at the first check after every load: a train carried 180 passengers on the host's game and 150 on
oleks's. 59 of the 137 mods lay in the game's own mods folder (<game>\\mods\\<folder>, where Transport Fever 2's mods went): the
game gives them the source "BuiltInMods", as its own mods of mods\\release. The two PCs did not hold the same files there: BR 189
was "rev. 2" on the host's game and "rev. 1" on oleks's, whose game hid 31 of its models at every load. MPFever compared none of
them: a mod of that source was "the game's own", sent without a fingerprint and skipped by the players' comparison.

Now the host sends the fingerprint of a mod its game runs from its mods folder (a folder with a mod.json directly in <game>\\mods;
the game's own mods are in mods\\release and stay uncompared), and a player's launcher compares the copy its own game runs with
it: the one of its game's mods folder when there is one (the game takes it before any other: "Multiple (2) mods with same id
found mw_br101, the one from mods/mw_br101/ has been selected", 16 lines in #668's two logs; #315: before the copy of
local\\mods too), else the installed one. Another version stops the join as for any other mod, and the menu says which copy to take
away. The same copy counts for a mod the host has from a Mod Hub. MPFEVER_BUILTINCHECK=0: not compared, as before.

Part 1 models the rule on #668's case and on the plan's cases (a copy on one side only, then on both sides with two contents);
part 2 checks the sources. The launcher's self-test (RunBuiltInCheck0914) runs the real code on mods made on the spot.
Run: python tests/test_builtincheck0914.py
"""
import json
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


# ---- part 1: the rule. One PC = found (the copy MPFever finds first of each mod: id -> its content) and game (the copies of
# its game's own mods folder). A mod's fingerprint is its content here.
class Pc:
    def __init__(self, found=None, game=None):
        self.found = dict(found or {})
        self.game = dict(game or {})


def built_in(source):
    return "builtin" in source.lower() or source.lower() == "dlc"


def game_folder_source(source):
    return "builtin" in source.lower()


def describe(mods, pc, on):
    """The host: [(id, source)] -> [(id, source, fingerprint)] (Mods.Describe with GameFolderInfo)."""
    out = []
    for mid, source in mods:
        fp = "" if built_in(source) else pc.found.get(mid, "")
        if on and game_folder_source(source) and mid in pc.game:
            fp = pc.game[mid]
        out.append((mid, source, fp))
    return out


def compare(sent, pc, on):
    """A player: {id: (here, fix)} and the ids that stop the join (Mods.Compare with GameFolderCompare)."""
    rows, differs = {}, []
    for mid, source, fp in sent:
        here, fix = "", ""
        if not built_in(source):
            # (as before 0.9.14: the copy found first)
            if mid not in pc.found:
                here = "notfound"
            elif fp != "" and pc.found[mid] != "":
                here = "ok" if pc.found[mid] == fp else "differs"
        if on and fp != "" and source.lower() != "dlc":
            gc = pc.game.get(mid)
            if game_folder_source(source):
                mine = gc if gc is not None else pc.found.get(mid, "")
                if mine != "":
                    here = "ok" if mine == fp else "differs"
                    if here == "differs":
                        fix = "game" if gc is not None else "hostgame"
            elif gc is not None and here in ("ok", "differs"):
                here = "ok" if gc == fp else "differs"
                if here == "differs":
                    fix = "game"
        if here == "differs":
            differs.append(mid)
        rows[mid] = (here, fix)
    return rows, differs


# #668: the host's game and oleks's ran these from their own mods folders; the campaign is the game's own (mods\release)
MODS = [("mw_br189", "BuiltInMods"), ("mw_br420", "BuiltInMods"), ("mw_xwagen", "BuiltInMods"), ("urbangames_campaign", "BuiltInMods")]
host = Pc(found={"mw_br189": "rev2", "mw_br420": "a", "mw_xwagen": "a", "urbangames_campaign": "game"},
          game={"mw_br189": "rev2", "mw_br420": "a", "mw_xwagen": "a"})
oleks = Pc(found={"mw_br189": "rev1", "mw_br420": "a", "mw_xwagen": "a", "urbangames_campaign": "game"},
           game={"mw_br189": "rev1", "mw_br420": "a", "mw_xwagen": "a"})

rows, differs = compare(describe(MODS, host, False), oleks, False)
check(differs == [] and rows["mw_br189"] == ("", ""), "repro #668: as before, BR 189 rev. 2 and rev. 1 are not compared, the join goes on")
sent = describe(MODS, host, True)
check(dict((m, f) for m, _, f in sent) == {"mw_br189": "rev2", "mw_br420": "a", "mw_xwagen": "a", "urbangames_campaign": ""},
      "fix: the host sends the fingerprint of each copy of its game's mods folder, none for the game's own mod")
rows, differs = compare(sent, oleks, True)
check(differs == ["mw_br189"] and rows["mw_br189"] == ("differs", "game"), "  oleks's rev. 1: other version than the host's, the copy of his game folder named")
check(rows["mw_br420"] == ("ok", "") and rows["mw_xwagen"] == ("ok", ""), "  the same files on both PCs: ok")
check(rows["urbangames_campaign"] == ("", ""), "  the game's own mod: not compared, as before")
rows, differs = compare(describe(MODS, host, True), oleks, False)
check(differs == [], "MPFEVER_BUILTINCHECK=0 on the player's PC: not compared")
rows, differs = compare(describe(MODS, host, False), oleks, True)
check(differs == [] and rows["mw_br189"] == ("", ""), "  a host that sends no fingerprint (the switch, or an older version): not compared")

# the plan's cases: one mod, a copy in the game's folder on one side only, then on both sides with two contents
ONE = [("mw_br189", "BuiltInMods")]
h = Pc(found={"mw_br189": "rev2"}, game={"mw_br189": "rev2"})
rows, differs = compare(describe(ONE, h, True), Pc(found={"mw_br189": "rev2"}), True)
check(rows["mw_br189"] == ("ok", ""), "copy on the host's side only, the player has the same version installed: ok")
rows, differs = compare(describe(ONE, h, True), Pc(found={"mw_br189": "rev1"}), True)
check(rows["mw_br189"] == ("differs", "hostgame") and differs == ["mw_br189"], "  the player has another version installed: other version, the host's copy named")
rows, differs = compare(describe(ONE, h, True), Pc(), True)
check(rows["mw_br189"] == ("", "") and differs == [], "  the player has none: left to the menu's own check (missing), as before")
rows, differs = compare(describe(ONE, h, True), Pc(found={"mw_br189": "rev2"}, game={"mw_br189": "rev1"}), True)
check(rows["mw_br189"] == ("differs", "game"), "copies on both sides with two contents: the player's game folder copy counts, even with the host's version installed")
rows, differs = compare(describe(ONE, h, True), Pc(found={"mw_br189": "rev1"}, game={"mw_br189": "rev2"}), True)
check(rows["mw_br189"] == ("ok", ""), "  ... and the other way round: ok")
HUB = [("mw_br189", "mod.io")]
h2 = Pc(found={"mw_br189": "rev2"})
rows, differs = compare(describe(HUB, h2, True), Pc(found={"mw_br189": "rev2"}, game={"mw_br189": "rev1"}), True)
check(rows["mw_br189"] == ("differs", "game") and differs == ["mw_br189"], "copy on the player's side only (the host has the Mod Hub's): the player's game folder copy compared")
rows, differs = compare(describe(HUB, h2, True), Pc(found={"mw_br189": "rev2"}, game={"mw_br189": "rev1"}), False)
check(rows["mw_br189"] == ("ok", "") and differs == [], "  MPFEVER_BUILTINCHECK=0: the Mod Hub's copy compared, as before")
rows, differs = compare(describe(HUB, h2, True), Pc(), True)
check(rows["mw_br189"] == ("notfound", ""), "  a Mod Hub mod not installed: missing, as before")

# ---- part 2: the sources
mods = read("launcher", "Mods.cs")
menu = read("mod", "mpfever_1", "content", "mpfever_menu.lua")
st = read("launcher", "SelfTest.cs")


def body(s, start, end="\n        }\n"):
    b = s[s.index(start):]
    return b[:b.index(end)]


check('public static bool BuiltInCheckOn() => Environment.GetEnvironmentVariable("MPFEVER_BUILTINCHECK") != "0";' in mods, "switch MPFEVER_BUILTINCHECK")
sc = body(mods, "static Dictionary<string, string> Scan()")
check('gameMods = Path.Combine(g, "mods"); roots.Add(gameMods); roots.Add(Path.Combine(g, "mods", "release"));' in sc,
      "Scan: the game's mods folder, then mods\\release (the game's own mods)")
check('if (gameMods != null && string.Equals(root, gameMods, StringComparison.OrdinalIgnoreCase) && !inGame.ContainsKey(id) && File.Exists(Path.Combine(d, "mod.json"))) inGame[id] = d;' in sc,
      "  a folder with a mod.json directly in <game>\\mods is a player's copy; mods\\release never is")
check("lock (copiesGate) gameCopies = inGame;" in sc, "  kept by the scan")
gcp = body(mods, "public static string GameCopy(string id)")
check("lock (copiesGate) return gameCopies.TryGetValue(id, out var d) ? d : null;" in gcp, "GameCopy: that copy, or null")
check("i = GameFolderInfo(e, i);" in body(mods, "public static string Describe(string list)"), "Describe: the host's fingerprint of such a mod")
gi = body(mods, "static Tuple<string, string, string> GameFolderInfo(")
check("if (!GameFolderSource(e) || !BuiltInCheckOn()) return i;" in gi and "return gc == null ? i : Tuple.Create(FingerprintOf(gc), i.Item2, i.Item3);" in gi,
      "  only for a mod of the game's mods folder with a player's copy, and with the switch on")
check('static bool GameFolderSource(Entry e) => e.Source.IndexOf("BuiltIn", StringComparison.OrdinalIgnoreCase) >= 0;' in mods, "  a DLC is not such a mod")
cmp = body(mods, "public static Check Compare(string hostList, bool isHost)", "c.View = string.Join")
check("string gameFix = isHost ? null : GameFolderCompare(e, c, ref here, ref personal, ref leaveOut);" in cmp
      and cmp.index("if (kind == \"\") kind = mine.Item2;") < cmp.index("GameFolderCompare(") < cmp.index("var v = Judge("),
      "Compare: a player looks at the game folder's copy after its own comparison")
check("if (gameFix != null) fix = gameFix;" in cmp and cmp.index("if (gameFix != null) fix = gameFix;") < cmp.index("rows.Add(string.Join("), "  the menu told which copy (11th field)")
gf = body(mods, "static string GameFolderCompare(")
check('if (!BuiltInCheckOn() || e.Fp == "" || e.Source.Equals("DLC", StringComparison.OrdinalIgnoreCase)) return null;' in gf,
      "GameFolderCompare: nothing without the host's fingerprint, for a DLC, or with the switch off")
check("var d = gc ?? Dir(e.Id);" in gf and 'here = "differs"; personal = ""; leaveOut = false;' in gf,
      "  the host's game folder mod: this game's copy first, else the installed one; another version is needed (no 'play without it')")
check('return gc != null ? "game" : "hostgame";' in gf and "c.Differs.Add(gc != null ? DiffersGameCopy(e.Name, gc) : e.Name);" in gf, "  it stops the join, the copy named")
check('if (gc == null || (here != "ok" && here != "differs")) return null;' in gf and "c.Differs.Remove(DiffersName(e.Name, DuplicateLocal(e.Id)));" in gf,
      "  a mod of another source: only the outcome of a comparison of two versions is replaced")
check('"mods\\\\" + Path.GetFileName(' in body(mods, "internal static string DiffersGameCopy(", ";\n"), "the message names the folder under mods, never a full path")

texts = [
    "copy in the game's mods folder: {0}",
    "The game takes the copy put into its own mods folder, which is not the host's version: take it out of that folder, or replace it with the host's, then restart the game.",
    "The host's game takes a copy put into its own mods folder, which is not your version: ask the host for its files, or the host takes it out of that folder.",
]
check(texts[0] in mods and texts[1] in menu and texts[2] in menu, "the three texts, in the launcher and in the menu")
check('m.state == "differs" and m.fix == "game" then why = T(' in menu and 'm.state == "differs" and m.fix == "hostgame" then why = T(' in menu,
      "menu: the reason shown under the mod's line")
check(menu.index('m.fix == "hostgame" then why') < menu.index('elseif m.state == "differs" then why = T("Mettez-le à jour'), "  before the general 'update it'")
check('if m.state == "differs" and m.fix ~= "" and not isHost and m.fix ~= "game" and m.fix ~= "hostgame" then' in menu,
      "  no 'Move the old copy out' button: MPFever moves nothing in the game's folder")
lang = json.load(open(os.path.join(ROOT, "launcher", "lang.json"), encoding="utf-8-sig"))["texts"]
codes = ["de", "es", "it", "nl", "pl", "pt-BR", "ru", "ja", "ko", "zh-CN", "zh-TW"]
check(all(t in lang and all(lang[t].get(c, "") != "" for c in codes) for t in texts), "the texts in every language")
check(all("{0}" in lang[texts[0]].get(c, "") for c in codes), "  the folder's place kept")
check("ok &= RunBuiltInCheck0914();" in st and "static bool RunBuiltInCheck0914()" in st, "launcher self-test RunBuiltInCheck0914 registered")

print(f"\n{len(fails)} failure(s)" if fails else "\nall passed")
sys.exit(1 if fails else 0)
