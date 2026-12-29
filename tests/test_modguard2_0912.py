"""The station module editor's held click and another build (0.9.12, #635 #642 #655 #659; native/mb_guard2.h, the wiring in
native/mpfever_native.cpp, G.mbStale in the bridge; switch MPFEVER_NOMODGUARD2=1), offline.

Four crash reports of 0.9.11 on build 40464, two of them on games without any mod: "ecs::Engine::GetComponentDataIndex: Assertion
'it != components.end()' failed", component BaseParallelStrip, "entity is not known", then "EmergencyCleanupRC() for action class
action-modulebuilder". Each time the native module held a click of the module editor ("deferred build N from tool site 73e76a")
and another build went to the engine before that click's step:
  - #635 (ME): the player's own bulldozer, held before the click, released a second after it;
  - #642 (david): another player's rebuilds of the same station in a pause;
  - #659 (Samu): another player's signal, "NATIVE REPLAY Holzi#1:68 native stop BUILT" in the second of the click;
  - #655 (rblei): another player's street, "NATIVE REPLAY leone:994 native street BUILT".
The crash summaries of #655 and #659 hold a return address inside UI::ModuleBuilder::Step (0x741abe, Step = 0x73eb50..0x743800):
the tool's next look at its station, whose strips were replaced. The construction itself exists, so the 0.7.11 guard (#152) saw
nothing. Now the native module counts the builds given to the engine while a module editor's build is held and makes the tool let
its station go at its next read (its "no construction" state, as when the station is gone); the mod tells the player.

Checked here:
  - the decisions (mb_guard2.h built with MSVC into a small DLL, as native/build.bat builds the module, and driven through
    ctypes): the four reports' orders of events, a build given just before the click, nothing while nobody else builds, the
    player told once per click, the watch ended when the held build leaves or the game is unloaded;
  - the module's wiring: the module editor's Add site per build, every way a command reaches the engine counted, the held build's
    own release not counted, both guards (40464 and the older builds), the switch, the event for the mod;
  - the mod's half: the event read, the player told (every game says it, at most one line a second), the handler of the others;
  - the normal path of a held build is untouched (G.restaleBody's text, releaseOne's, the first guard's test).
Needs Visual Studio's C++ tools for the first part (skipped with a note without them) and lupa for the third.
Run: python tests/test_modguard2_0912.py
"""
import ctypes
import os
import pathlib
import re
import subprocess
import sys
import tempfile

ROOT = pathlib.Path(__file__).resolve().parent.parent
NATIVE = ROOT / "native"
BRIDGE = ROOT / "mod" / "mpfever_1" / "content" / "mpfever_bridge.script.lua"
fails = []


def check(cond, name, got=""):
    print(("ok   " if cond else "FAIL ") + name + (f" ({got})" if got != "" and not cond else ""), flush=True)
    if not cond:
        fails.append(name)
    return cond


# ---------------------------------------------------------------- 1. the decisions
HARNESS = r'''
#include "win.h"
#include "mb_guard2.h"
static Mg2State S;
extern "C" __declspec(dllexport) void mg_new() { S.heldId = 0; S.world = 0; S.heldWorld = 0; S.toldId = 0; S.worldTick = 0; }
extern "C" __declspec(dllexport) void mg_build(u64 now) { Mg2Build(&S, now); }
extern "C" __declspec(dllexport) void mg_held(long id, u64 now) { Mg2Held(&S, id, now); }
extern "C" __declspec(dllexport) void mg_gone(long id) { Mg2Gone(&S, id); }
extern "C" __declspec(dllexport) void mg_reset() { Mg2Reset(&S); }
extern "C" __declspec(dllexport) long mg_stale() { return Mg2Stale(&S); }
extern "C" __declspec(dllexport) long mg_tell() { return Mg2Tell(&S) ? 1 : 0; }
extern "C" __declspec(dllexport) u64 mg_window() { return MG2_WINDOW_MS; }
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
    if found is None:
        print("note Visual Studio's C++ tools not found (vswhere): the decisions' part is skipped")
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
            check(False, "build: " + pathlib.Path(s[0]).name)
            print(p.stdout + p.stderr)
            return None
    check(True, "mb_guard2.h built (cl /WX, link)")
    lib = ctypes.CDLL(str(tmp / "harness.dll"))
    for n in ("mg_build",):
        getattr(lib, n).argtypes = [ctypes.c_uint64]
    lib.mg_held.argtypes = [ctypes.c_long, ctypes.c_uint64]
    lib.mg_gone.argtypes = [ctypes.c_long]
    lib.mg_stale.restype = ctypes.c_long
    lib.mg_tell.restype = ctypes.c_long
    lib.mg_window.restype = ctypes.c_uint64
    return lib


# (the loaded DLL cannot be deleted on Windows before this process ends: left to the system's clean-up)
with tempfile.TemporaryDirectory(ignore_cleanup_errors=True) as td:
    lib = build(pathlib.Path(td))
    if lib is not None:
        W = lib.mg_window()
        check(500 <= W <= 3000, "the window before the click: about a second", W)
        T = 1_000_000

        # nobody else builds: the tool keeps its station, click after click
        lib.mg_new()
        for k in range(1, 6):
            lib.mg_held(k, T + k * 3000)
            ok = lib.mg_stale() == 0 and lib.mg_tell() == 0
            lib.mg_gone(k)      # its own release: not a build that passes it
            ok = ok and lib.mg_stale() == 0
        check(ok, "nobody else builds: five clicks held and released, the tool never lets go")

        # #635: the bulldozer (253) held 3 s before the click (254), released a second after it
        lib.mg_new()
        lib.mg_held(254, T)
        check(lib.mg_stale() == 0, "#635: the click is held, the bulldozer's build still held too: nothing yet")
        lib.mg_build(T + 1000)          # ReleaseOne(253): another build goes to the engine
        check(lib.mg_stale() == 254, "#635: the bulldozer's build released while the click waits: the tool lets its station go", lib.mg_stale())
        check(lib.mg_tell() == 1 and lib.mg_tell() == 0 and lib.mg_stale() == 254, "  the player told once, the tool lets go at every read until its build has left")
        lib.mg_gone(254)
        check(lib.mg_stale() == 0, "  its own build released: the watch is over")
        lib.mg_held(255, T + 5000)
        check(lib.mg_stale() == 0, "  the next click, 4 s after that build: held, nothing")
        lib.mg_build(T + 5200)
        check(lib.mg_tell() == 1, "  and told again for another click that a build passes")

        # #659: another player's signal, its command given in the second of the click (after it)
        lib.mg_new()
        lib.mg_build(T - 1500)          # Holzi#1:67, a second and a half before
        lib.mg_held(218, T)
        check(lib.mg_stale() == 0, "#659: a replay 1.5 s before the click: not counted (applied and seen by the tool already)")
        lib.mg_build(T + 300)           # Holzi#1:68
        check(lib.mg_stale() == 218, "#659: the next replay's command 0.3 s after the click: the tool lets go")

        # a build given just before the click: the click was computed on the world before it
        lib.mg_new()
        lib.mg_build(T - 200)
        lib.mg_held(7, T)
        check(lib.mg_stale() == 7, "a build given 0.2 s before the click: counts as one that passes it")
        lib.mg_new()
        lib.mg_build(T - W)
        lib.mg_held(7, T)
        check(lib.mg_stale() == 0, "  one given a whole window before: not")
        lib.mg_new()
        lib.mg_held(7, T)
        check(lib.mg_stale() == 0, "  no build at all before the first click: not (no time 0 taken for a build)")

        # #642: a pause, the click held for long, nine rebuilds of the station by the other player
        lib.mg_new()
        lib.mg_held(125, T)
        told = 0
        for k in range(9):
            lib.mg_build(T + 2000 + k * 800)
            told += lib.mg_tell()
        check(lib.mg_stale() == 125 and told == 1, "#642: nine builds while one click waits in a pause: lets go, told once", told)

        # another held build of this player dropped or released is not the module editor's
        lib.mg_new()
        lib.mg_held(10, T)
        lib.mg_gone(9)
        lib.mg_build(T + 100)
        check(lib.mg_stale() == 10, "another build's id leaving does not end the watch")
        lib.mg_reset()
        check(lib.mg_stale() == 0, "a game unloaded (the held builds of the previous game dropped): nothing watched")
        lib.mg_held(0, T)
        lib.mg_build(T + 1)
        check(lib.mg_stale() == 0, "no id, no watch")

# ---------------------------------------------------------------- 2. the module's wiring
nat = (NATIVE / "mpfever_native.cpp").read_text(encoding="utf-8")
hdr = (NATIVE / "mb_guard2.h").read_text(encoding="utf-8")
check('#include "mb_guard2.h"' in nat, "the module includes mb_guard2.h")
check(nat.index('#include "mb_guard2.h"') < nat.index("static void ReleaseOne()"), "  before the held builds' release")
m = re.search(r"static bool Mg2On\(\)\n\{.*?\n\}\n", nat, re.S)
check(m is not None and 'GetEnvironmentVariableA("MPFEVER_NOMODGUARD2"' in m.group(0) and "v[0] == '1') ? 0 : 1" in m.group(0),
      "MPFEVER_NOMODGUARD2=1: off (on without it)")
m = re.search(r"static bool IsModuleBuilderSite\(u32 rva\)\n\{.*?\n\}\n", nat, re.S)
sb = m.group(0) if m else ""
check("UI_ADD_SITES == UI_SITES_40464) return rva == 0x73e76a" in sb and "return false;" in sb, "the module editor's Add site on 40464: 0x73e76a (a build found by signatures: none)")
for lst, site in (("UI_SITES_40464", "0x73e76a"), ("UI_SITES_40420", "0x542eba"), ("UI_SITES_40408", "0x543b2a")):
    body = re.search(r"static const u32 " + lst + r"\[\] = \{(.*?)\};", nat, re.S)
    check(body is not None and re.search(site + r",\s*// UI::ModuleBuilder::MousePressed", body.group(1)) is not None and site in sb,
          "  " + lst + ": " + site + " is UI::ModuleBuilder::MousePressed's in the list of sites")
add = re.search(r'extern "C" void\* AddDetour\(.*?\n\}\n', nat, re.S)
ab = add.group(0) if add else ""
check("if (Mg2On() && IsModuleBuilderSite(caller))" in ab and "Mg2Held(&g_mg2, h->id, GetTickCount64());" in ab, "a held build of the module editor starts the watch")
check(ab.index("g_heldTail++;") < ab.index("Mg2Held(&g_mg2") < ab.index('b.str("deferred build ")'), "  once it is in the list of held builds")
tail = ab[ab.rindex("// any other command"):]
check("Mg2NoteBuild(cmd);\n    return g_addOrig(list, out, cmd, done, progress);\n}" in tail.replace("\r\n", "\n"), "a script's build (a replay, a mod's window) is counted as it goes to the engine")
check(ab.count("Mg2NoteBuild(cmd);") == 2, "  and a tool's build that is not held", ab.count("Mg2NoteBuild(cmd);"))
rel = re.search(r"static void ReleaseOne\(\)\n\{.*?\n\}\n", nat, re.S)
rb = rel.group(0) if rel else ""
# (0.9.14) its own build leaves through Mg2Released (the latch, the own-build rule: tests/test_modguard2own0914.py)
check("if (g_mg2.heldId == h->id) { g_mg2OwnAt = GetTickCount64(); g_mg2OwnIter = g_iter; Mg2Released(&g_mg2, h->id, g_mg2OwnAt); } else Mg2NoteBuild(h->cmd);" in rb
      and rb.index("Mg2Released") < rb.index("g_addOrig("),
      "a held build released: the module editor's own ends its watch, any other one is counted (FailOne releases through it)")
check("ReleaseOne();" in (re.search(r"static void FailOne\(\)\n\{.*?\n\}\n", nat, re.S) or [""])[0], "  FailOne ends with ReleaseOne")
drop = re.search(r"static void DropOne\(\)\n\{.*?\n\}\n", nat, re.S)
check(drop is not None and "Mg2Gone(&g_mg2, h->id);" in drop.group(0), "a held build dropped: its watch ends")
check(len(re.findall(r"g_dropHeld = 0;\n\s+Mg2Reset\(&g_mg2\);", nat)) == 2,
      "the held builds of a game unloaded: the watch reset at both places")
note = re.search(r"static void Mg2NoteBuild\(void\* cmd\)\n\{.*?\n\}\n", nat, re.S)
check(note is not None and "*(u8*)(pay + 0x9b8) != g_kindBuild) return;" in note.group(0), "only world builds are counted (not the mod's own events, the speed, the lines...)")
let = re.search(r"static bool Mg2LetGo\(\)\n\{.*?\n\}\n", nat, re.S)
lb = let.group(0) if let else ""
check("if (!Mg2On()) return false;" in lb and "Mg2Stale(&g_mg2)" in lb and 'e.str("mbstale ").dec(id); AppendEvent(e);' in lb and "if (Mg2Tell(&g_mg2))" in lb,
      "the tool's guard: lets go while a build has passed the held click; the event for the mod once per click")
g4 = re.search(r"static void ModuleBuilderGuard464\(SavedRegs\* r\)\n\{.*?\n\}\n", nat, re.S)
g4b = g4.group(0) if g4 else ""
check("if (g_mbExists(eng, id) && MbHasConstruction464(eng, id)) {" in g4b and "if (Mg2LetGo()) *(i32*)(self + 0x4b0) = -1;" in g4b,
      "40464: a construction that exists is let go (-1 at +0x4b0) only then")
check("if (id < 0) return;" in g4b and g4b.index("if (id < 0) return;") < g4b.index("Mg2LetGo()"), "  a tool without a construction: nothing asked, nothing told")
check(g4b.rstrip().endswith("}") and "is gone (another player's build removed or replaced it)" in g4b, "  the 0.7.11 guard (a construction that is gone) unchanged after it")
g0 = re.search(r"static void ModuleBuilderGuard\(SavedRegs\* r\)\n\{.*?\n\}\n", nat, re.S)
check(g0 is not None and "if (Mg2LetGo()) *(i32*)(self + 0x118) = -1;" in g0.group(0), "the older builds' guard: the same (+0x118)")
inst = re.search(r"static void InstallModuleBuilderGuard464\(\)\n\{.*?\n\}\n", nat, re.S)
check(inst is not None and "{ 0x73ebd0, s2, (int)sizeof(s2) }" in inst.group(0), "Step's read of its construction (0x73ebd0, in 0x73eb50) is one of the guard's four places")
check("0x741abe" in hdr and "MPFEVER_NOMODGUARD2=1" in hdr, "the header says where the game stopped and names the switch")

# with the game installed (build 40464): Step holds the crash's return address, and its guarded read
exe = os.environ.get("MPFEVER_EXE") or str(ROOT.parent / "TransportFever3.exe")
if os.path.isfile(exe):
    import bisect
    import struct
    d = open(exe, "rb").read()
    pe = struct.unpack_from("<I", d, 0x3c)[0]
    stamp = struct.unpack_from("<I", d, pe + 8)[0]
    if stamp != 0x6b226566:
        print("note the game here is not build 40464 (stamp %08x): its checks are skipped" % stamp)
    else:
        nsec = struct.unpack_from("<H", d, pe + 6)[0]
        opt = pe + 24
        szopt = struct.unpack_from("<H", d, pe + 20)[0]
        exc_rva, exc_sz = struct.unpack_from("<II", d, opt + 112 + 3 * 8)
        secs = [struct.unpack_from("<IIII", d, opt + szopt + i * 40 + 8) for i in range(nsec)]

        def off(rva):
            for vs, va, rs, ro in secs:
                if va <= rva < va + max(vs, rs):
                    return ro + rva - va
            return None

        o = off(exc_rva)
        fs = sorted(struct.unpack_from("<II", d, o + i * 12) for i in range(exc_sz // 12))
        starts = [f[0] for f in fs]

        def fn(rva):
            f = fs[bisect.bisect_right(starts, rva) - 1]
            return f if f[0] <= rva < f[1] else None

        step = fn(0x73ebd0)
        check(step is not None and step[0] == 0x73eb50, "40464: the guarded read 0x73ebd0 is in the function at 0x73eb50 (Step)", step)
        check(fn(0x741abe) == step, "  and the crash reports' return address 0x741abe is in that same function", fn(0x741abe))
        press = fn(0x73e76a)
        check(press is not None and fn(0x73e322) == press, "  the module editor's Add site 0x73e76a and its guarded read 0x73e322 are in one function (MousePressed)", press)
        check(d[off(0x73ebd0):off(0x73ebd0) + 6] == bytes([0x8B, 0x91, 0xB0, 0x04, 0x00, 0x00]), "  Step's read is 'mov edx,[rcx+4B0h]' (the tool's construction)")
else:
    print("note the game is not installed next to the repository: its checks are skipped")

# ---------------------------------------------------------------- 3. the mod's half
src = BRIDGE.read_text(encoding="utf-8").replace("\r\n", "\n")
check('local mbId = tonumber(line:match("^mbstale (%d+)"))' in src and "if mbId then pcall(G.mbStale, mbId) end" in src, "the mod reads the module's event (pollNativeEvents)")
poll = src[src.index("local function pollNativeEvents()"):src.index("G.restaleOn = os.getenv")]
check(poll.index("^mbstale") < poll.index('local id = tonumber(line:match("^deferred (%d+)"))'), "  before the held builds' own lines, which it leaves alone")
check('"^deferred (%d+)"' in poll and "mbstale" not in poll[poll.index('local id = tonumber(line:match("^deferred (%d+)"))'):],
      "  an 'mbstale' line is never taken for a held build ('deferred' does not match it)")
try:
    import lupa.lua52 as lupa
except ImportError:
    lupa = None
    print("note lupa is not installed (pip install lupa): the mod's functions are not run")
if lupa is not None:
    piece = src[src.index("G.mbStaleSay = function(origin, why)"):src.index("G.restaleBody = function(r, at)")]   # (0.9.14: its reason)
    hand = src[src.index("H.mb_stale = function(from, p)"):src.index("H.nat_cancel = function(from, p)")]
    L = lupa.LuaRuntime(unpack_returned_tuples=True)
    L.execute("""
        G = { me = "Samu" }; H = {}; C = {}; SENT = {}; LOGS = {}; SAID = {}; CLOCK = 100
        C.Tf = function(fr, en, ...) return string.format(en, ...) end
        G.coSay = function(text) SAID[#SAID + 1] = text end
        function send(kind, p) SENT[#SENT + 1] = { kind = kind, p = p } end
        function log(s) LOGS[#LOGS + 1] = s end
        os = { clock = function() return CLOCK end }
    """)
    L.execute(piece + "\n" + hand)
    L.execute("G.mbStale(218)")
    check(L.eval("#SAID") == 1 and "Samu's module editor" in L.eval("SAID[1]") and "select it again" in L.eval("SAID[1]"), "the player's game says it on the chat", L.eval("SAID[1]"))
    check(L.eval("SENT[1].kind") == "mb_stale" and L.eval("SENT[1].p.origin") == "Samu" and L.eval("SENT[1].p.id") == 218, "  and tells the other games (the host's reaches the chat)")
    check(L.eval("#LOGS") == 1 and "native build 218 (module editor)" in L.eval("LOGS[1]") and "#635" in L.eval("LOGS[1]"), "  one line in the log")
    L.execute("G.mbStale(219)")
    check(L.eval("#SAID") == 1 and L.eval("#SENT") == 1 and L.eval("#LOGS") == 2 and L.eval("G.mbStaled") == 2, "a second one in the same second: logged, not said again")
    L.execute("CLOCK = 102; G.mbStale(220)")
    check(L.eval("#SAID") == 2 and L.eval("#SENT") == 2, "two seconds later: said")
    L.execute("SAID = {}; H.mb_stale('Holzi', { origin = 'Holzi', id = 5 })")
    check(L.eval("#SAID") == 1 and "Holzi's module editor" in L.eval("SAID[1]"), "another player's: every game says it")
    L.execute("SAID = {}; H.mb_stale('Samu', { origin = 'Samu', id = 5 })")
    check(L.eval("#SAID") == 0, "  one's own message back: not said twice")
    L.execute("C.Tf = function(fr, en, ...) return string.format(fr, ...) end; SAID = {}; G.mbStaleSay('Samu')")
    check("Éditeur de modules de Samu" in L.eval("SAID[1]") and "sélectionnez-la de nouveau" in L.eval("SAID[1]"), "in French too")

# ---------------------------------------------------------------- 4. the normal path of a held build
check("mbStale" not in src[src.index("G.restaleBody = function(r, at)"):src.index("-- (0.9.12, #635) another player's module editor let its station go")],
      "a held build's release is not changed by it (G.restaleBody, releaseOne: applied at its step, or RESTALE as before)")
check("G.natRelease[#G.natRelease + 1] = { id = id, at = at, paused = pt, frame0 = G.frames, t0 = now, copy = G.takeToolCopy() }" in src,
      "the module editor's build is held and announced like every tool's build")

print()
if fails:
    print("FAILED: " + str(len(fails)))
    for f in fails:
        print("  " + f)
    sys.exit(1)
print("test_modguard2_0912: all passed")
