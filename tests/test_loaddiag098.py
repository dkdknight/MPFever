"""Offline test of #502 (0.9.8): the games' loads of the same savegame made other worlds, and nothing said so.

Report #502 (2026-11-25, 0.9.7, lulei's host and Niklas's game, a resynchronisation every 2 to 8 minutes the whole evening):
  - at the first step after every load the host's free-id queue held one id more than Niklas's (17 and 16 before step 3763),
    although both games had loaded byte-identical savegames (SHA-256 checked);
  - the native logs' counts of the entities made by each load ("entities of other engines ... other") give it at every load of
    the evening: 20930 on the host, 20931 on Niklas's game (20:06), then 20966/20967, 20998/20999, 21040/21041, 21052/21053;
  - Niklas's game was loaded with nine personal mods of his own added (load_mods.txt, "personal mods: the host's game loaded
    without none, with auto_signals_1, bobdike_achievements_unbound, ... added"), the host's without: the game with more mods made
    one entity more, took a queue id for it, and every new vehicle had another id there from then on (54126-54128 on Niklas's game,
    54125-54127 on lulei's): "vehicles" differed, the games were reloaded, and the same again;
  - the drift rings start again at the first step after a load: nothing in the reports showed what the loads made.
The changes:
  - native/load_diag.h: a ring of every entity operation that is not the simulation's engine's own step (another engine, the
    loading thread, or any operation between a load and its first step); at that first step the module writes load_diag_<n>.txt
    (the load's operations on the loaded engine counted by caller, the ones after it, the entity count and free-id queue at the
    load's copy and at the first step) and native_load.txt for the mod (MPFEVER_LOADDIAG=0: none);
  - the mod's checks carry "loadDigest" (that count and queue, from native_load.txt) and "loadMods" (the personal mods of the
    load), both diagnostic parts;
  - the launcher, at the first check where "loadDigest" differs, tells it (log and chat) with each game's personal mods, and the
    players' own personal mods are left out of their next loads in that session (MPFEVER_LOADSPLIT=0, MPFEVER_PLANADDSOFF=0).
Part 1 builds load_diag.h with MSVC and replays the two games of the report; part 2 runs the mod's two parts through lupa; part 3
reads the wiring. The launcher's part is MPFever.exe --selftest's RunLoadSplit098.
Run: python tests/test_loaddiag098.py
"""
import ctypes
import os
import pathlib
import re
import subprocess
import sys
import tempfile

try:
    import lupa.lua52 as lupa
except ImportError:
    print("lupa is not installed (pip install lupa): test skipped")
    sys.exit(0)

ROOT = pathlib.Path(__file__).resolve().parent.parent
NATIVE = ROOT / "native"
fails = []


def check(what, cond, detail=""):
    print(("PASS " if cond else "FAIL ") + what + (" -- " + str(detail) if detail != "" and not cond else ""), flush=True)
    if not cond:
        fails.append(what)
    return cond


HARNESS = r'''
#include "win.h"
#include "load_diag.h"
static LdOp g_ring[2][1 << 10];
static LoadDiag g_d[2];
extern "C" __declspec(dllexport) void ld_init(int g) { g_d[g] = LoadDiag(); g_d[g].ring = g_ring[g]; g_d[g].cap = 1 << 10; for (int i = 0; i < (1 << 10); i++) g_ring[g][i] = LdOp(); }
extern "C" __declspec(dllexport) int ld_keep(int g, int simEngine, int kind) { return LdKeep(&g_d[g], simEngine != 0, kind) ? 1 : 0; }
extern "C" __declspec(dllexport) void ld_rec(int g, unsigned long long eng, int id, int add, int kind, unsigned caller) { LdRecord(&g_d[g], (void*)eng, id, add != 0, (u8)kind, caller); }
extern "C" __declspec(dllexport) void ld_seen(int g, unsigned long long eng) { LdLoadSeen(&g_d[g], (void*)eng); }
extern "C" __declspec(dllexport) long ld_n(int g) { return g_d[g].n; }
extern "C" __declspec(dllexport) long ld_mark(int g) { return g_d[g].mark; }
extern "C" __declspec(dllexport) int ld_window(int g) { return g_d[g].window; }
extern "C" __declspec(dllexport) int ld_hist(int g, unsigned long long eng, long from, long to, unsigned* out, int cap) {
    static LdHist rows[256];
    int n = LdHistogram(&g_d[g], g_d[g].ring, (void*)eng, from, to, rows, cap < 256 ? cap : 256);
    for (int i = 0; i < n; i++) { out[i * 4] = rows[i].caller; out[i * 4 + 1] = rows[i].add; out[i * 4 + 2] = rows[i].kind; out[i * 4 + 3] = rows[i].n; }
    return n; }
extern "C" __declspec(dllexport) unsigned ld_digest(long long count, unsigned qsize, unsigned long long qsum, unsigned qhash) { return LdDigest(count, qsize, qsum, qhash); }
'''


def msvc_env():
    vswhere = os.path.join(os.environ.get("ProgramFiles(x86)", r"C:\Program Files (x86)"), "Microsoft Visual Studio", "Installer", "vswhere.exe")
    if not os.path.isfile(vswhere):
        return None
    p = subprocess.run([vswhere, "-latest", "-products", "*", "-requires", "Microsoft.VisualStudio.Component.VC.Tools.x86.x64",
                        "-property", "installationPath"], capture_output=True, text=True)
    vs = (p.stdout or "").strip().splitlines()
    if not vs:
        return None
    ver = (pathlib.Path(vs[0]) / "VC" / "Auxiliary" / "Build" / "Microsoft.VCToolsVersion.default.txt").read_text().strip()
    vc = pathlib.Path(vs[0]) / "VC" / "Tools" / "MSVC" / ver
    bin_ = vc / "bin" / "Hostx64" / "x64"
    return bin_, dict(os.environ, PATH=str(bin_) + os.pathsep + os.environ.get("PATH", ""),
                      INCLUDE=str(vc / "include"), LIB=str(vc / "lib" / "x64"))


def build(tmp):
    found = msvc_env()
    if not check("Visual Studio's C++ tools found (vswhere)", found is not None):
        return None
    bin_, env = found
    (tmp / "harness.cpp").write_text(HARNESS, encoding="utf-8")
    steps = [
        [str(bin_ / "lib.exe"), "/nologo", "/def:" + str(NATIVE / "kernel32.def"), "/out:" + str(tmp / "kernel32.lib"), "/machine:x64"],
        [str(bin_ / "cl.exe"), "/nologo", "/c", "/WX", "/O2", "/GS-", "/Zl", "/EHs-c-", "/GR-", "/std:c++17", "/I", str(NATIVE),
         str(tmp / "harness.cpp"), "/Fo:" + str(tmp / "harness.obj")],
        [str(bin_ / "link.exe"), "/nologo", "/WX", "/DLL", "/NODEFAULTLIB", "/NOENTRY", "/OUT:" + str(tmp / "harness.dll"),
         str(tmp / "harness.obj"), str(tmp / "kernel32.lib")],
    ]
    for s in steps:
        p = subprocess.run(s, cwd=tmp, env=env, capture_output=True, text=True, errors="replace")
        if p.returncode != 0:
            check("build: " + pathlib.Path(s[0]).name, False)
            print(p.stdout + p.stderr)
            return None
    check("load_diag.h built (cl /WX, link)", True)
    lib = ctypes.CDLL(str(tmp / "harness.dll"))
    lib.ld_rec.argtypes = [ctypes.c_int, ctypes.c_ulonglong, ctypes.c_int, ctypes.c_int, ctypes.c_int, ctypes.c_uint]
    lib.ld_seen.argtypes = [ctypes.c_int, ctypes.c_ulonglong]
    lib.ld_n.restype = ctypes.c_long
    lib.ld_mark.restype = ctypes.c_long
    lib.ld_hist.argtypes = [ctypes.c_int, ctypes.c_ulonglong, ctypes.c_long, ctypes.c_long, ctypes.POINTER(ctypes.c_uint), ctypes.c_int]
    lib.ld_digest.argtypes = [ctypes.c_longlong, ctypes.c_uint, ctypes.c_ulonglong, ctypes.c_uint]
    lib.ld_digest.restype = ctypes.c_uint
    return lib


ENG_OLD, ENG_LOADED, ENG_UI = 0x1000, 0x2000, 0x3000
DESER, MODINIT = 0x9e0298, 0xa01d5d   # (the load's own creations; the one only the game with more mods makes)


def load(lib, g, extra):
    """One game's load of the savegame of report #502: the interface's copy keeps changing, the load makes its entities on the
    loading thread (kind 2) on the new engine, the game with Niklas's personal mods one more; then the load's copy."""
    lib.ld_init(g)
    for i in range(40):
        lib.ld_rec(g, ENG_UI, 50000 + i, 1, 1, 0x2be1289)        # the interface's copy, on the simulation's thread
    for i in range(300):
        lib.ld_rec(g, ENG_LOADED, i, 1, 2, DESER)
    if extra:
        lib.ld_rec(g, ENG_LOADED, 57932, 1, 2, MODINIT)
    lib.ld_seen(g, ENG_LOADED)


def hist(lib, g, eng, frm, to):
    buf = (ctypes.c_uint * 1024)()
    n = lib.ld_hist(g, eng, frm, to, buf, 256)
    return [(buf[i * 4], buf[i * 4 + 1], buf[i * 4 + 2], buf[i * 4 + 3]) for i in range(n)]


def native_tests(lib):
    lib.ld_init(0)
    check("kept: another engine's operation", lib.ld_keep(0, 0, 1) == 1)
    check("kept: the simulation's engine on the loading thread", lib.ld_keep(0, 1, 2) == 1)
    check("left: the simulation's engine's own step (the drift rings have it)", lib.ld_keep(0, 1, 1) == 0)
    lib.ld_seen(0, ENG_LOADED)
    check("kept: any operation between a load and its first step", lib.ld_keep(0, 1, 1) == 1 and lib.ld_window(0) == 1)

    load(lib, 0, False)     # lulei, the host: the savegame's mods
    load(lib, 1, True)      # Niklas: nine personal mods of his own added
    h0 = hist(lib, 0, ENG_LOADED, 0, lib.ld_mark(0))
    h1 = hist(lib, 1, ENG_LOADED, 0, lib.ld_mark(1))
    check("the host's load: 300 entities by the loader, nothing else", h0 == [(DESER, 1, 2, 300)], h0)
    check("Niklas's load: the same 300 and one more by another caller: the file names that caller",
          h1 == [(DESER, 1, 2, 300), (MODINIT, 1, 2, 1)], h1)
    check("  the interface's copy left out of the loaded engine's count", all(r[0] != 0x2be1289 for r in h1))
    # a ring smaller than the load: only its last cap operations are counted, never an index before 0 or past n
    lib.ld_init(0)
    for i in range(3000):
        lib.ld_rec(0, ENG_LOADED, i, 1, 2, DESER)
    h = hist(lib, 0, ENG_LOADED, 0, lib.ld_n(0))
    check("a load longer than the ring: its last 1024 operations counted", h == [(DESER, 1, 2, 1024)], h)
    # the digest: the report's first step (host 17 ids, Niklas 16, one entity more on Niklas's game)
    a = lib.ld_digest(57940, 17, 1186657 - 57932 + 50000, 188922854)
    b = lib.ld_digest(57941, 16, 1128635 - 57932 + 50000, 3187562106)
    check("loadDigest differs for the two games of the report", a != b)
    check("  and is the same for the same world", a == lib.ld_digest(57940, 17, 1186657 - 57932 + 50000, 188922854))


# ---------------------------------------------------------------- the mod's parts
BRIDGE = (ROOT / "mod" / "mpfever_1" / "content" / "mpfever_bridge.script.lua").read_text(encoding="utf-8").replace("\r\n", "\n")


def lua_fn(name):
    m = re.search(r"^K\." + name + r" = function\([^)]*\)\n.*?^end\n", BRIDGE, re.S | re.M)
    if not check("K." + name + " found in the bridge", m is not None):
        sys.exit(1)
    return m.group(0)


def lua_tests():
    src = lua_fn("loadDigestAt") + lua_fn("loadModsText")
    L = lupa.LuaRuntime(unpack_returned_tuples=True)
    L.execute("ENVV = {} os.getenv = function(k) return ENVV[k] end STEP = 200 K = {} C = {} PLAN = nil "
              "C.loadPlan = function() return PLAN end\n" + src)
    f = L.eval("function(at, text) return K.loadDigestAt(at, text) end")
    # lulei's game reloaded at step 3763 (t = 752600), its first check a few steps later
    NOW = "3763 57940 17 1186657 188922854 123456789\r\n"
    OLD = "1965 54000 14 900000 1111 987654321\r\n"
    got = f(3770 * 200, OLD)
    check("the first check after a load, the file still the load's before: absent", got == "absent", got)
    got = f(3790 * 200, NOW)
    check("then this load's file: its step and digest", got == "3763/123456789", got)
    L2 = lupa.LuaRuntime(unpack_returned_tuples=True)
    L2.execute("ENVV = {} os.getenv = function(k) return ENVV[k] end STEP = 200 K = {} C = {}\n" + src)
    f2 = L2.eval("function(at, text) return K.loadDigestAt(at, text) end")
    check("the file of a load long before this one: absent", f2(9000 * 200, NOW) == "absent")
    L2.execute("ENVV.MPFEVER_LOADDIAG = '0'")
    check("MPFEVER_LOADDIAG=0: off", f2(3790 * 200, NOW) == "off")
    check("no file content: absent", L.eval("K.loadDigestAt(3790 * 200, '')") == "absent")
    mods = L.eval("function() return K.loadModsText() end")
    check("no plan: none", mods() == "none")
    L.execute("PLAN = { drop = { auto_line_namer_1 = true }, add = { 'zhenya_doubleclick_to_edit', 'auto_signals_1' }, n = 3 }")
    got = mods()
    check("Niklas-like plan: the mods added and left out, sorted", got == "+auto_signals_1,+zhenya_doubleclick_to_edit,-auto_line_namer_1", got)


# ---------------------------------------------------------------- the wiring
def wiring_tests():
    nat = (NATIVE / "mpfever_native.cpp").read_text(encoding="utf-8").replace("\r\n", "\n")
    check("the module includes load_diag.h", '#include "load_diag.h"' in nat)
    check("a load's copy (ReplDetour) notes the loaded engine", re.search(r"LoadStepSeen\(&g_loadStep\);\n.*\n\s*LoadDiagSeen\(src\);", nat) is not None)
    check("both entity detours keep the operations", nat.count("LdKeep(&g_ld, e == 0, k)) LdRecord(&g_ld, engine,") == 2)
    m = re.search(r"static void DriftStep\(void\* engine\)\n\{(.*?)\n    // \(0\.8\.4\) a game loaded since the last step", nat, re.S)
    check("DriftStep writes the load's file at the first step, before its rings start again",
          m is not None and "if (g_ld.window) LoadDiagFirstStep((u8*)engine, step);" in m.group(1))
    check("native_load.txt written for the mod", 'WriteSessionFile("native_load.txt"' in nat)
    check("MPFEVER_LOADDIAG=0 turns it off", '"MPFEVER_LOADDIAG"' in nat)
    check("the checks carry loadDigest and loadMods", "parts.loadDigest = K.loadDigestAt(tonumber(at))" in BRIDGE and "parts.loadMods = K.loadModsText()" in BRIDGE)
    mf = (ROOT / "launcher" / "MainForm.cs").read_text(encoding="utf-8-sig").replace("\r\n", "\n")
    check("the launcher: both parts diagnostic (never a reason to reload)",
          '"industriesDigest", "loadDigest", "loadMods" };' in mf and mf.count('"loadDigest", "loadMods"') >= 2)
    check("the launcher tells the split (OnLoadSplit) unless MPFEVER_LOADSPLIT=0",
          'DiffKey(d) == "loadDigest") && Environment.GetEnvironmentVariable("MPFEVER_LOADSPLIT") != "0"' in mf)
    check("a player's plan without its own mods once told (planaddsoff)",
          'm.Kind == "planaddsoff"' in mf and "if (planAddsOff) { var pa = PlanWithoutAdds(plan);" in mf)
    rep = (ROOT / "launcher" / "Reporter.cs").read_text(encoding="utf-8-sig")
    check("the reports keep load_diag_<n>.txt (earlier sessions too, never cut first)", rep.count('n.StartsWith("load_diag_")') == 2)


def main():
    wiring_tests()
    lua_tests()
    with tempfile.TemporaryDirectory(ignore_cleanup_errors=True) as td:
        lib = build(pathlib.Path(td))
        if lib is not None:
            native_tests(lib)
    print("FAILED: " + ", ".join(fails) if fails else "all passed")
    return 1 if fails else 0


if __name__ == "__main__":
    sys.exit(main())
