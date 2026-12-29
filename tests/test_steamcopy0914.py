"""Offline test of #688's Steam copy taken for another store's (0.9.14; launcher/Core.cs GameInstall.NotSteamCopy,
SteamManifestNear).

#688 (2026-12-28, two players on Linux with Proton, 0.9.13): for their game, Steam's library is a drive of its own, and the game's
folder is "S:\\common\\Transport Fever 3". NotSteamCopy looked for "\\steamapps\\common\\" in the path and found none: the copy
was taken for a GOG one ("experimental support. Joining through Steam is not possible there"), without steam_appid.txt, and their
reports said "NOT a Steam copy". A Steam library keeps a manifest of each game next to its "common" folder
(<library>\\steamapps\\appmanifest_<app id>.acf): a copy in a folder "common" with the game's manifest (appmanifest_3493540.acf)
next to that folder is Steam's, whatever the steamapps folder is called there. MPFEVER_STEAMPATHOLD=1: the path alone, as before.

Part 1 models the rule on folders made on the spot; part 2 checks the sources. The launcher's self-test (RunSteamManifest0914)
runs the real code.
Run: python tests/test_steamcopy0914.py
"""
import ntpath
import os
import sys
import tempfile

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
fails = []


def check(cond, name):
    print(("ok   " if cond else "FAIL ") + name)
    if not cond:
        fails.append(name)


def read(*p):
    return open(os.path.join(ROOT, *p), encoding="utf-8-sig").read().replace("\r\n", "\n")


# ---- part 1: the rule (paths as Windows writes them; `files` stands for the disk)
def manifest_near(game_dir, files):
    common = ntpath.dirname(game_dir.replace("/", "\\").rstrip("\\"))
    if ntpath.basename(common).lower() != "common":
        return False
    return ntpath.join(ntpath.dirname(common), "appmanifest_3493540.acf").lower() in files


def not_steam_copy(game_dir, files, path_old=False, gog_off=False):
    if not game_dir or gog_off:
        return False
    d = game_dir.replace("/", "\\").rstrip("\\") + "\\"
    if "\\steamapps\\common\\" in d.lower():
        return False
    return path_old or not manifest_near(game_dir, files)


PROTON = "S:\\common\\Transport Fever 3"
DISK = {"s:\\appmanifest_3493540.acf", "s:\\appmanifest_1066780.acf"}
check(not_steam_copy(PROTON, DISK, path_old=True), "repro #688: by its path alone, Proton's Steam copy (S:\\common\\...) is taken for another store's")
check(not not_steam_copy(PROTON, DISK), "fix: the game's manifest next to \"common\" makes it a Steam copy")
check(not not_steam_copy(PROTON + "\\", DISK) and not not_steam_copy("S:/common/Transport Fever 3", DISK), "  with a trailing separator or forward slashes too")
check(not_steam_copy(PROTON, {"s:\\appmanifest_1066780.acf"}), "  another game's manifest only: not a Steam copy")
check(not_steam_copy("D:\\GOG Games\\Transport Fever 3", {"d:\\appmanifest_3493540.acf"}), "  a copy outside a folder \"common\": not a Steam copy, whatever lies around")
check(not_steam_copy("D:\\Games\\common\\Transport Fever 3", set()), "  a folder \"common\" without a manifest: not a Steam copy")
check(not not_steam_copy("E:\\SteamLibrary\\steamapps\\common\\Transport Fever 3", set()) and not not_steam_copy("E:\\SteamLibrary\\steamapps\\common\\Transport Fever 3", set(), path_old=True),
      "a Steam library's usual path: Steam's, as before, with or without the switch")
check(not not_steam_copy("D:\\GOG Games\\Transport Fever 3", set(), gog_off=True) and not not_steam_copy("", set()), "MPFEVER_GOG=0 or no folder: taken for Steam's, as before")

# ---- part 2: the sources
core = read("launcher", "Core.cs")
st = read("launcher", "SelfTest.cs")
nb = core[core.index("public static bool NotSteamCopy(string gameDir)"):]
nb = nb[:nb.index("\n        }\n")]
check('if (d.IndexOf(@"\\steamapps\\common\\", StringComparison.OrdinalIgnoreCase) >= 0) return false;' in nb, "NotSteamCopy: a Steam library's path first, as before")
check('return Environment.GetEnvironmentVariable("MPFEVER_STEAMPATHOLD") == "1" || !SteamManifestNear(gameDir);' in nb, "  then the manifest, unless MPFEVER_STEAMPATHOLD=1")
check('Environment.GetEnvironmentVariable("MPFEVER_GOG") == "0") return false;' in nb, "  MPFEVER_GOG=0 as before")
mn = core[core.index("internal static bool SteamManifestNear(string gameDir)"):]
mn = mn[:mn.index("\n        }\n")]
check('Path.GetFileName(common).Equals("common", StringComparison.OrdinalIgnoreCase)' in mn and 'File.Exists(Path.Combine(apps, "appmanifest_" + AppId + ".acf"))' in mn,
      "SteamManifestNear: the folder is \"common\" and the game's manifest is next to it")
check('public const string AppId = "3493540";' in core, "  the game's app id")
check("catch { return false; }" in mn, "  a path that cannot be read: no manifest")
check("ok &= RunSteamManifest0914();" in st and "static bool RunSteamManifest0914()" in st, "launcher self-test RunSteamManifest0914 registered")

print(f"\n{len(fails)} failure(s)" if fails else "\nall passed")
sys.exit(1 if fails else 0)
