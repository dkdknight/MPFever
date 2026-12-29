"""The station module editor's guard, three additions of 0.9.14 (#635, #679, #682; native/mb_guard2.h, the wiring in
native/mpfever_native.cpp, G.mbStale in the bridge), offline.

  - The latch (MPFEVER_MG2LATCH=0: off). Two held builds of one player released in one loop of AddDetour, the other tool's
    first: that build made the module editor's watch "passed", then the module editor's own release ended the watch before the
    tool had looked once, and the tool kept a station computed before the other build. Now a watch that ends passed and unseen
    is remembered for the tool's next look, once, for two seconds at most.
  - The line at the module's start that says whether the second guard is armed on this game build, and why not when it is not
    (switch, a build without a list of tool sites, none of the tool's reads checked). No switch: it only writes.
  - The own-build rule (#679, #682: the stop with the guard in place and no other build around, the player having clicked again
    soon after the module editor's own previous build). The module editor's own build, given to the engine less than a window
    before the next click, counts as a build that passes that click. OFF by default (MPFEVER_MG2OWN=1 or =<milliseconds>): the
    click of #679 came about 1.9 s after its previous build was given to the engine, and a quarter of the reports' clicks come
    less than a second after the previous one, so the measure is not known. What is ON is the line written at each click:
    how many milliseconds and iterations after its own previous build it comes.

Checked here:
  - the decisions (mb_guard2.h built with MSVC into a small DLL, as native/build.bat builds the module, driven through ctypes):
    the latch's cases, the own-build rule's, the switch's values, and both off = the decisions of 0.9.13;
  - the module's wiring: the own build leaves through Mg2Released, a dropped one does not, the tool's look takes the latch once,
    the switches, the click's line, the start-up line and where it is written;
  - the mod's half: "mbstale <id> own" read, its own text (French and English, every other language in lang.json), one line in
    20 s, the other games told with the reason;
  - the autotest scenario "modguard" drives the second and third clicks.
tests/test_modguard2_0912.py keeps the 0.9.12 decisions (its harness leaves both additions off).
Needs Visual Studio's C++ tools for the first part (skipped with a note without them) and lupa for the third.
Run: python tests/test_modguard2own0914.py
"""
import ctypes
import json
import os
import pathlib
import re
import subprocess
import sys
import tempfile

ROOT = pathlib.Path(__file__).resolve().parent.parent
NATIVE = ROOT / "native"
CONTENT = ROOT / "mod" / "mpfever_1" / "content"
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
extern "C" __declspec(dllexport) void mg_new(u64 ownMs, u64 latchMs)
{
    S.heldId = 0; S.world = 0; S.heldWorld = 0; S.toldId = 0; S.worldTick = 0;
    S.ownMs = ownMs; S.ownTick = 0; S.ownId = 0; S.why = 0; S.latchMs = latchMs; S.latchId = 0; S.latchTick = 0;
}
extern "C" __declspec(dllexport) void mg_build(u64 now) { Mg2Build(&S, now); }
extern "C" __declspec(dllexport) void mg_held(long id, u64 now) { Mg2Held(&S, id, now); }
extern "C" __declspec(dllexport) void mg_released(long id, u64 now) { Mg2Released(&S, id, now); }
extern "C" __declspec(dllexport) void mg_gone(long id) { Mg2Gone(&S, id); }
extern "C" __declspec(dllexport) void mg_reset() { Mg2Reset(&S); }
extern "C" __declspec(dllexport) long mg_stale() { return Mg2Stale(&S); }
extern "C" __declspec(dllexport) long mg_tell() { return Mg2Tell(&S) ? 1 : 0; }
extern "C" __declspec(dllexport) long mg_tellfor(long id) { return Mg2TellFor(&S, id) ? 1 : 0; }
extern "C" __declspec(dllexport) long mg_latched(u64 now) { return Mg2Latched(&S, now); }
extern "C" __declspec(dllexport) void mg_consume() { Mg2Consume(&S); }
extern "C" __declspec(dllexport) long mg_why() { return S.why; }
extern "C" __declspec(dllexport) long mg_ownid() { return S.ownId; }
extern "C" __declspec(dllexport) u64 mg_ownwindow(const char* v) { return Mg2OwnWindow(v); }
extern "C" __declspec(dllexport) u64 mg_window() { return MG2_WINDOW_MS; }
extern "C" __declspec(dllexport) u64 mg_latchms() { return MG2_LATCH_MS; }
extern "C" __declspec(dllexport) u64 mg_owndefault() { return MG2_OWN_DEFAULT_MS; }
// the tool's look, as Mg2LetGo of mpfever_native.cpp makes it: 0 nothing, 1 lets go, 2 lets go and the player is told
extern "C" __declspec(dllexport) long mg_look(u64 now)
{
    long id = Mg2Stale(&S);
    if (!id) {
        id = Mg2Latched(&S, now);
        if (S.latchId) Mg2Consume(&S);
        if (!id) return 0;
        return Mg2TellFor(&S, id) ? 2 : 1;
    }
    return Mg2Tell(&S) ? 2 : 1;
}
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
    u64, lng = ctypes.c_uint64, ctypes.c_long
    lib.mg_new.argtypes = [u64, u64]
    lib.mg_build.argtypes = [u64]
    lib.mg_held.argtypes = [lng, u64]
    lib.mg_released.argtypes = [lng, u64]
    lib.mg_gone.argtypes = [lng]
    lib.mg_tellfor.argtypes = [lng]
    lib.mg_latched.argtypes = [u64]
    lib.mg_look.argtypes = [u64]
    lib.mg_ownwindow.argtypes = [ctypes.c_char_p]
    for n in ("mg_stale", "mg_tell", "mg_tellfor", "mg_latched", "mg_why", "mg_ownid", "mg_look"):
        getattr(lib, n).restype = lng
    for n in ("mg_ownwindow", "mg_window", "mg_latchms", "mg_owndefault"):
        getattr(lib, n).restype = u64
    return lib


# (the loaded DLL cannot be deleted on Windows before this process ends: left to the system's clean-up)
with tempfile.TemporaryDirectory(ignore_cleanup_errors=True) as td:
    lib = build(pathlib.Path(td))
    if lib is not None:
        W, LATCH = lib.mg_window(), lib.mg_latchms()
        T = 1_000_000
        check(1000 <= LATCH <= 5000, "the latch is kept a few seconds at most", LATCH)

        # ---- the latch
        # the bulldozer's build (held first) and the module editor's click, both released in one loop: the tool never looked
        lib.mg_new(0, LATCH)
        lib.mg_held(254, T)
        lib.mg_build(T + 1000)              # ReleaseOne(253): the other build goes to the engine
        lib.mg_released(254, T + 1000)      # ReleaseOne(254) in the same loop: the watch ends
        check(lib.mg_stale() == 0, "both released in one loop: the watch is over before the tool looked")
        check(lib.mg_latched(T + 1016) == 254, "  but it is remembered: the tool's next look (a frame later) lets its station go", lib.mg_latched(T + 1016))
        check(lib.mg_look(T + 1016) == 2, "  that look lets go and tells the player")
        check(lib.mg_look(T + 1033) == 0 and lib.mg_latched(T + 1033) == 0, "  once: the look after it finds nothing")
        # as 0.9.13 did (MPFEVER_MG2LATCH=0)
        lib.mg_new(0, 0)
        lib.mg_held(254, T)
        lib.mg_build(T + 1000)
        lib.mg_released(254, T + 1000)
        check(lib.mg_look(T + 1016) == 0, "MPFEVER_MG2LATCH=0: forgotten, as in 0.9.13")
        # the tool looked while its click was passed: it let go already, nothing to remember
        lib.mg_new(0, LATCH)
        lib.mg_held(254, T)
        lib.mg_build(T + 1000)
        check(lib.mg_look(T + 1016) == 2 and lib.mg_look(T + 1033) == 1, "the tool looked while a build had passed its click: lets go at every look, told once")
        lib.mg_released(254, T + 2000)
        check(lib.mg_latched(T + 2016) == 0 and lib.mg_look(T + 2016) == 0, "  its build released after that: nothing remembered (the tool let go already)")
        # nothing passed the click: nothing to remember
        lib.mg_new(0, LATCH)
        ok = True
        for k in range(1, 6):
            lib.mg_held(k, T + k * 3000)
            ok = ok and lib.mg_look(T + k * 3000 + 16) == 0
            lib.mg_released(k, T + k * 3000 + 400)
            ok = ok and lib.mg_look(T + k * 3000 + 416) == 0 and lib.mg_latched(T + k * 3000 + 416) == 0
        check(ok, "nobody else builds: five clicks held and released, nothing remembered, the tool never lets go")
        # too old: a tool closed meanwhile must not drop the next station
        lib.mg_new(0, LATCH)
        lib.mg_held(9, T)
        lib.mg_build(T + 100)
        lib.mg_released(9, T + 100)
        check(lib.mg_latched(T + 100 + LATCH - 1) == 9 and lib.mg_latched(T + 100 + LATCH) == 0, "remembered for MG2_LATCH_MS, no longer")
        check(lib.mg_look(T + 100 + LATCH) == 0 and lib.mg_look(T + 150) == 0, "  a look after that time lets nothing go, and uses the latch up")
        # a held build dropped (never given to the engine), a game unloaded
        lib.mg_new(0, LATCH)
        lib.mg_held(9, T)
        lib.mg_build(T + 100)
        lib.mg_gone(9)
        check(lib.mg_latched(T + 116) == 0, "a click dropped (never given to the engine): nothing remembered")
        lib.mg_held(10, T + 200)
        lib.mg_build(T + 300)
        lib.mg_released(10, T + 300)
        lib.mg_reset()
        check(lib.mg_latched(T + 316) == 0 and lib.mg_look(T + 316) == 0, "a game unloaded: nothing remembered")
        # another id released is not the module editor's
        lib.mg_new(0, LATCH)
        lib.mg_held(10, T)
        lib.mg_build(T + 100)
        lib.mg_released(9, T + 100)
        check(lib.mg_stale() == 10 and lib.mg_latched(T + 116) == 0, "another id released: the watch goes on, nothing remembered")

        # ---- the own-build rule
        check(lib.mg_owndefault() == 0, "the own-build rule is OFF without MPFEVER_MG2OWN (its measure is not known: see the header)", lib.mg_owndefault())
        for txt, want, why in ((None, 0, "not set: off"), (b"", 0, "empty: off"), (b"0", 0, "0: off"), (b"1", W, "1: the window of the other builds"),
                               (b"2500", 2500, "milliseconds"), (b"100", 100, "the shortest"), (b"10000", 10000, "the longest"),
                               (b"50", 0, "too short: as not set"), (b"10001", 0, "too long: as not set"), (b"abc", 0, "not a number: as not set"),
                               (b"1000000000000", 0, "far too long: as not set"), (b"1s", 0, "a number and more: as not set")):
            check(lib.mg_ownwindow(txt) == want, "MPFEVER_MG2OWN " + why, lib.mg_ownwindow(txt))
        # on: the previous build given to the engine, the next click inside the window
        lib.mg_new(W, 0)
        lib.mg_held(107, T)
        lib.mg_released(107, T + 3000)
        check(lib.mg_stale() == 0, "its own build released: the watch is over")
        lib.mg_held(108, T + 3000 + W - 1)
        check(lib.mg_stale() == 108 and lib.mg_why() == 2 and lib.mg_ownid() == 107, "the next click inside the window: its own previous build passes it", (lib.mg_stale(), lib.mg_why()))
        check(lib.mg_look(T + 3000 + W + 15) == 2 and lib.mg_look(T + 3000 + W + 31) == 1, "  the tool lets go at every look, the player told once")
        lib.mg_released(108, T + 9000)
        lib.mg_held(109, T + 9000 + W)
        check(lib.mg_stale() == 0 and lib.mg_why() == 0, "a click a whole window after its previous build: held, nothing")
        # #682: the next click 100 ms after; #679: about 1.9 s after (the measure of its logs)
        lib.mg_new(W, 0)
        lib.mg_held(466, T)
        lib.mg_released(466, T + 2000)
        lib.mg_held(467, T + 2100)
        check(lib.mg_stale() == 467, "#682's order (the next click 0.1 s after): covered by a window of one second")
        lib.mg_new(W, 0)
        lib.mg_held(107, T)
        lib.mg_released(107, T + 3000)
        lib.mg_held(108, T + 4900)
        check(lib.mg_stale() == 0, "#679's order (the next click 1.9 s after): NOT covered by one second: why the rule is off by default")
        lib.mg_new(2500, 0)
        lib.mg_held(107, T)
        lib.mg_released(107, T + 3000)
        lib.mg_held(108, T + 4900)
        check(lib.mg_stale() == 108, "  covered by MPFEVER_MG2OWN=2500")
        # off: as 0.9.13
        lib.mg_new(0, 0)
        ok = True
        for k in range(1, 6):
            lib.mg_held(k, T + k * 300)
            ok = ok and lib.mg_stale() == 0 and lib.mg_why() == 0
            lib.mg_released(k, T + k * 300 + 100)
        check(ok, "off (the default): five quick clicks, the tool never lets go, as in 0.9.13")
        # with another build just before the click too: the other build's reason wins (the text of 0.9.12)
        lib.mg_new(W, 0)
        lib.mg_held(5, T)
        lib.mg_released(5, T + 100)
        lib.mg_build(T + 150)
        lib.mg_held(6, T + 300)
        check(lib.mg_stale() == 6 and lib.mg_why() == 1, "another build just before the click as well: told as another build", lib.mg_why())
        # a dropped click is no build given to the engine; a game unloaded forgets the previous build
        lib.mg_new(W, 0)
        lib.mg_held(5, T)
        lib.mg_gone(5)
        lib.mg_held(6, T + 100)
        check(lib.mg_stale() == 0, "a click dropped (never given to the engine) does not count for the next one")
        lib.mg_released(6, T + 200)
        lib.mg_reset()
        lib.mg_held(7, T + 300)
        check(lib.mg_stale() == 0, "a game unloaded: the previous game's build does not count")
        # the first click of all, and a time of 0
        lib.mg_new(W, 0)
        lib.mg_held(1, 5)
        check(lib.mg_stale() == 0, "no build of its own before the first click: not (no time 0 taken for a build)")
        # both on: its own build passes the click, and both leave before the tool looks
        lib.mg_new(W, LATCH)
        lib.mg_held(5, T)
        lib.mg_released(5, T + 100)
        lib.mg_held(6, T + 200)
        lib.mg_released(6, T + 200)
        check(lib.mg_stale() == 0 and lib.mg_look(T + 216) == 2 and lib.mg_look(T + 232) == 0, "both rules: a click passed by its own build and released unseen is remembered once")

# ---------------------------------------------------------------- 2. the module's wiring
nat = (NATIVE / "mpfever_native.cpp").read_text(encoding="utf-8")
hdr = (NATIVE / "mb_guard2.h").read_text(encoding="utf-8")
check("static const u64 MG2_OWN_DEFAULT_MS = 0;" in hdr, "the own-build rule's default is off in the header")
check("#679" in hdr and "#682" in hdr and "MPFEVER_MG2OWN=1" in hdr and "MPFEVER_MG2LATCH=0" in hdr, "the header names the reports and both switches")
rel = re.search(r"static void ReleaseOne\(\)\n\{.*?\n\}\n", nat, re.S)
rb = rel.group(0) if rel else ""
check("Mg2Released(&g_mg2, h->id, g_mg2OwnAt);" in rb and "g_mg2OwnIter = g_iter;" in rb and "else Mg2NoteBuild(h->cmd);" in rb
      and rb.index("Mg2Released") < rb.index("g_addOrig("),
      "a held build released: the module editor's own leaves through Mg2Released (when and at which iteration kept), before the engine gets it")
drop = re.search(r"static void DropOne\(\)\n\{.*?\n\}\n", nat, re.S)
check(drop is not None and "Mg2Gone(&g_mg2, h->id);" in drop.group(0) and "Mg2Released" not in drop.group(0), "a held build dropped: its watch ends, nothing remembered")
cfg = re.search(r"static void Mg2Config\(\)\n\{.*?\n\}\n", nat, re.S)
cb = cfg.group(0) if cfg else ""
check('GetEnvironmentVariableA("MPFEVER_MG2OWN"' in cb and "g_mg2.ownMs = Mg2OwnWindow(" in cb, "MPFEVER_MG2OWN read once, through Mg2OwnWindow")
check('GetEnvironmentVariableA("MPFEVER_MG2LATCH", l, 3) == 1 && l[0] == \'0\') ? 0 : MG2_LATCH_MS;' in cb, "MPFEVER_MG2LATCH=0: the latch off; anything else: on")
on = re.search(r"static bool Mg2On\(\)\n\{.*?\n\}\n", nat, re.S)
check(on is not None and "Mg2Config();" in on.group(0), "  both read when the guard's own switch is")
let = re.search(r"static bool Mg2LetGo\(\)\n\{.*?\n\}\n", nat, re.S)
lb = let.group(0) if let else ""
check("id = Mg2Latched(&g_mg2, GetTickCount64());" in lb and "if (g_mg2.latchId) Mg2Consume(&g_mg2);" in lb and "if (Mg2TellFor(&g_mg2, id))" in lb,
      "the tool's look: nothing passed now, then the latch, used up at that look")
check(lb.index("long id = Mg2Stale(&g_mg2);") < lb.index("Mg2Latched(") < lb.index("if (Mg2Tell(&g_mg2))"), "  the watch of a click held now first")
check('bool own = g_mg2.why == 2 && g_mg2.world - g_mg2.heldWorld == 1;' in lb and 'e.str("mbstale ").dec(id).str(own ? " own" : ""); AppendEvent(e);' in lb,
      "the event says 'own' when its own previous build is the only one that passes the click")
add = re.search(r'extern "C" void\* AddDetour\(.*?\n\}\n', nat, re.S)
ab = add.group(0) if add else ""
check('.str(" iteration(s) after its own previous build was given to the engine")' in ab and "nowM - g_mg2OwnAt < 30000" in ab
      and ab.index("Mg2Held(&g_mg2, h->id, GetTickCount64());") < ab.index("iteration(s) after its own previous build"),
      "each click of the module editor: how many ms and iterations after its own previous build (whatever the switch)")
poll = re.search(r"static void Mg2TestPoll\(long want\)\n\{.*?\n\}\n", nat, re.S)
check(poll is not None and "if (was > 0) Mg2Released(&g_mg2, 900000 + was, GetTickCount64());" in poll.group(0),
      "the autotest's click ends as a released build does (the scenario's second click)")
st = re.search(r"static void Mg2StatusLine\(\)\n\{.*?\n\}\n", nat, re.S)
sb = st.group(0) if st else ""
check('b.str("module builder guard 2 (the held click, #635): ");' in sb and 'b.str("armed (' in sb, "the start-up line: armed")
check('if (!Mg2On()) b.str("OFF (MPFEVER_NOMODGUARD2=1)");' in sb, "  OFF: the switch")
check("else if (!site) b.str(\"OFF (the module editor's build site is not known on this game build)\");" in sb, "  OFF: a game build without a list of tool sites (found by its signatures)")
check("else if (g_mbReads <= 0) b.str(\"OFF (none of the tool's reads of its construction is checked" in sb, "  OFF: the tool's reads not spliced")
check("for (int i = 0; i < 3; i++) if (IsModuleBuilderSite(known[i])) site = known[i];" in sb and "{ 0x73e76a, 0x542eba, 0x543b2a }" in sb,
      "  the site asked from IsModuleBuilderSite, for the three builds it knows")
check("LogLine(b);" in sb and "g_mg2.ownMs" in sb and "g_mg2.latchMs" in sb and "*(i32*)" not in sb and "Splice(" not in sb, "  it writes one line (both rules' state in it) and changes nothing")
check(len(re.findall(r"if \(Splice\(mem, [^\n]*ModuleBuilderGuard(?:464)?\)\) done\+\+;\n    g_mbReads = done;", nat)) == 2, "both builds' guards say how many reads they check")
init = nat[nat.index("InstallModuleBuilderGuard464();"):]
blk = init.index("// (the calls above stay at the indentation of 0.9.10: the tests read their order)")
check(0 < init.index("Mg2StatusLine();") - blk < 400 and init.index("InstallModuleBuilderGuard();") < blk, "written once both builds' guards are in, after the block the other tests read")
check(nat.count("Mg2StatusLine();") == 1, "  once")

# ---------------------------------------------------------------- 3. the mod's half
src = (CONTENT / "mpfever_bridge.script.lua").read_text(encoding="utf-8").replace("\r\n", "\n")
a = src.index('local mbId = tonumber(line:match("^mbstale (%d+)"))')
b = src.index('local id = tonumber(line:match("^deferred (%d+)"))', a)
lines = src[a:b]
check('if mbId and line:match("^mbstale %d+ own") then pcall(G.mbStale, mbId, "own"); mbId = nil end' in lines and "if mbId then pcall(G.mbStale, mbId) end" in lines,
      "the mod reads the reason of the module's event")
try:
    import lupa.lua52 as lupa
except ImportError:
    lupa = None
    print("note lupa is not installed (pip install lupa): the mod's functions are not run")
if lupa is not None:
    piece = src[src.index("G.mbStaleSay = function(origin, why)"):src.index("G.restaleBody = function(r, at)")]
    hand = src[src.index("H.mb_stale = function(from, p)"):src.index("H.nat_cancel = function(from, p)")]
    L = lupa.LuaRuntime(unpack_returned_tuples=True)
    L.execute("""
        G = { me = "beule" }; H = {}; C = {}; SENT = {}; LOGS = {}; SAID = {}; CLOCK = 100
        C.Tf = function(fr, en, ...) return string.format(en, ...) end
        G.coSay = function(text) SAID[#SAID + 1] = text end
        function send(kind, p) SENT[#SENT + 1] = { kind = kind, p = p } end
        function log(s) LOGS[#LOGS + 1] = s end
        os = { clock = function() return CLOCK end }
    """)
    L.execute(piece + "\n" + hand)
    # the event's line, through the real lines of pollNativeEvents
    L.execute("GOT = {}; local real = G.mbStale; function readLine(line)\n" + lines + "\nend")
    L.execute("local real = G.mbStale; G.mbStale = function(id, why) GOT[#GOT + 1] = { id = id, why = why }; return real(id, why) end")
    L.execute("readLine('mbstale 108 own')")
    check(L.eval("#GOT") == 1 and L.eval("GOT[1].id") == 108 and L.eval("GOT[1].why") == "own", "'mbstale 108 own': taken once, with its reason")
    check(L.eval("#SAID") == 1 and "beule's module editor: clicked too soon after the previous module" in L.eval("SAID[1]") and "wait a moment between two clicks" in L.eval("SAID[1]"),
          "  the player's game says what happened and what to do", L.eval("SAID[1]"))
    check(L.eval("SENT[1].kind") == "mb_stale" and L.eval("SENT[1].p.why") == "own" and L.eval("SENT[1].p.id") == 108, "  the other games are told with the reason")
    check("its own previous build went to the engine just before its click" in L.eval("LOGS[1]") and L.eval("G.mbStaledOwn") == 1, "  one line in the log, counted apart")
    L.execute("CLOCK = 105; readLine('mbstale 109 own')")
    check(L.eval("#SAID") == 1 and L.eval("#SENT") == 1 and L.eval("#LOGS") == 2 and L.eval("G.mbStaledOwn") == 2, "a second one 5 s later: logged, not said again (one line in 20 s)")
    L.execute("CLOCK = 107; readLine('mbstale 110')")
    check(L.eval("#GOT") == 3 and L.eval("GOT[3].why") == None and L.eval("#SAID") == 2 and "another build arrived during the click" in L.eval("SAID[2]"),
          "another player's build meanwhile: said at once, with the text of 0.9.12", L.eval("SAID[2]"))
    check(L.eval("SENT[2].p.why") == None, "  no reason sent for it")
    L.execute("CLOCK = 121; readLine('mbstale 111 own')")
    check(L.eval("#SAID") == 3 and "clicked too soon" in L.eval("SAID[3]"), "21 s after the first one: said again")
    L.execute("SAID = {}; H.mb_stale('Erik', { origin = 'Erik', id = 5, why = 'own' })")
    check(L.eval("#SAID") == 1 and "Erik's module editor: clicked too soon" in L.eval("SAID[1]"), "another player's: every game says it with that text")
    L.execute("SAID = {}; H.mb_stale('Erik', { origin = 'Erik', id = 5 })")
    check(L.eval("#SAID") == 1 and "another build arrived during the click" in L.eval("SAID[1]"), "  an older version's message (no reason): the text of 0.9.12")
    L.execute("SAID = {}; H.mb_stale('beule', { origin = 'beule', id = 5, why = 'own' })")
    check(L.eval("#SAID") == 0, "  one's own message back: not said twice")
    L.execute("C.Tf = function(fr, en, ...) return string.format(fr, ...) end; SAID = {}; G.mbStaleSay('beule', 'own')")
    check("Éditeur de modules de beule : clic trop tôt après le module précédent" in L.eval("SAID[1]") and "attendez un instant entre deux clics" in L.eval("SAID[1]"), "in French too")

EN = "%s's module editor: clicked too soon after the previous module. The station was deselected to avoid a crash: please select it again, check the module and wait a moment between two clicks."
check(('"' + EN + '"') in src, "the English text of the code is the one the other languages are keyed by")
lang = json.loads((ROOT / "launcher" / "lang.json").read_text(encoding="utf-8-sig"))["texts"].get(EN) or {}
check(len(lang) == 11 and all(v.count("%s") == 1 for v in lang.values()), "the 11 other languages have it, each with the player's name", sorted(lang))

# ---------------------------------------------------------------- 4. the autotest scenario
auto = (CONTENT / "mpfever_autotest.lua").read_text(encoding="utf-8").replace("\r\n", "\n")
sc = auto[auto.index("H.modguard = function(from, p)"):]
sc = sc[:sc.index("\nend\n") + 5]
check(sc.count('nativeCtl("mg2test " .. G.mg2TestN)') == 2 and 'os.getenv("MPFEVER_MG2OWN")' in sc and "G.mbStaledOwn" in sc,
      "'modguard': a second click as the first one ends and a third one well after, read against MPFEVER_MG2OWN")
check("G.mbStaleSay = function(origin, why)" in sc and "return say0(origin, why)" in sc, "  the other game's count passes the reason on")

print()
if fails:
    print("FAILED: " + str(len(fails)))
    for f in fails:
        print("  " + f)
    sys.exit(1)
print("test_modguard2own0914: all passed")
