"""The station module editor's guard and a build the engine takes seconds to apply (0.9.16, #706; native/mb_guard2.h, the wiring in
native/mpfever_native.cpp; switch MPFEVER_MG2PEND=0), offline.

janni, 0.9.15, 2026-12-30 04:05:29, in a pause: the replay of a bulldozer build on the harbour was given to the engine at 04:05:25,
the click of the module editor was held 4 seconds later, the engine finished that build in the same second ("engine: post build") and
the game stopped in the module editor's Step (GetComponentDataIndex, component 47, as #635). The guard was armed (it had let the
station go 14 times in the session) but counted a build given before the click for one second only.

Now a build counts for the next click from the moment it is given to the engine until a second after the engine has finished it.

Checked here:
  - the decisions (mb_guard2.h built with MSVC into a small DLL and driven through ctypes): #706's order of events with the rule and
    without it (0.9.15's fault), a build applied at once (as 0.9.15 to the tenth of a second), one never seen applied (forgotten after
    a while; nothing at all until one build was seen applied), the module editor's own builds (never counted), many builds at once,
    a game unloaded;
  - the module's wiring: noted as the build is given, taken off after Apply returned, the switch, the log's lines.

Needs Visual Studio's C++ tools for the first part (skipped with a note without them).
Run: python tests/test_modguard2pend0916.py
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
extern "C" __declspec(dllexport) void mg_new(long on)
{
    S.heldId = 0; S.world = 0; S.heldWorld = 0; S.toldId = 0; S.worldTick = 0;
    S.ownMs = 0; S.ownTick = 0; S.ownId = 0; S.why = 0; S.latchMs = MG2_LATCH_MS; S.latchId = 0; S.latchTick = 0;
    S.pendOn = on != 0; S.appliedTick = 0; S.applied = 0;
    for (int i = 0; i < MG2_PEND_N; i++) S.pend[i].pay = 0;
}
// a build of another tool or player given to the engine: what Mg2NoteBuild does
extern "C" __declspec(dllexport) void mg_give(u64 pay, u64 now) { Mg2Build(&S, now); Mg2Pend(&S, (void*)pay, now, false); }
// the module editor's own held build released: what ReleaseOne does
extern "C" __declspec(dllexport) void mg_own(long id, u64 pay, u64 now) { if (S.heldId == id) Mg2Pend(&S, (void*)pay, now, true); Mg2Released(&S, id, now); }
extern "C" __declspec(dllexport) void mg_applied(u64 pay, u64 now) { Mg2Applied(&S, (void*)pay, now); }
extern "C" __declspec(dllexport) void mg_held(long id, u64 now) { Mg2Held(&S, id, now); }
extern "C" __declspec(dllexport) void mg_reset() { Mg2Reset(&S); }
extern "C" __declspec(dllexport) long mg_stale() { return Mg2Stale(&S); }
extern "C" __declspec(dllexport) long mg_tell() { return Mg2Tell(&S) ? 1 : 0; }
extern "C" __declspec(dllexport) long mg_why() { return S.why; }
extern "C" __declspec(dllexport) long mg_pending(u64 now, long own) { return Mg2Pending(&S, now, own != 0) ? 1 : 0; }
extern "C" __declspec(dllexport) u64 mg_window() { return MG2_WINDOW_MS; }
extern "C" __declspec(dllexport) u64 mg_pendms() { return MG2_PEND_MS; }
extern "C" __declspec(dllexport) long mg_pendn() { return MG2_PEND_N; }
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
    U, I = ctypes.c_uint64, ctypes.c_long
    for name, args, res in (("mg_new", [I], None), ("mg_give", [U, U], None), ("mg_own", [I, U, U], None), ("mg_applied", [U, U], None),
                            ("mg_held", [I, U], None), ("mg_reset", [], None), ("mg_stale", [], I), ("mg_tell", [], I), ("mg_why", [], I),
                            ("mg_pending", [U, I], I), ("mg_window", [], U), ("mg_pendms", [], U), ("mg_pendn", [], I)):
        getattr(lib, name).argtypes = args
        getattr(lib, name).restype = res
    return lib


with tempfile.TemporaryDirectory(ignore_cleanup_errors=True) as td:
    lib = build(pathlib.Path(td))
    if lib is not None:
        W, P, N = lib.mg_window(), lib.mg_pendms(), lib.mg_pendn()
        T = 1_000_000

        def fresh(on=1, seen=True):
            """a session; seen: one build was given and applied long before"""
            lib.mg_new(on)
            if seen:
                lib.mg_give(0x10, T - 100_000)
                lib.mg_applied(0x10, T - 99_900)

        # #706: given 4 s before the click, applied just after it
        fresh()
        lib.mg_give(0x62, T - 4000)
        lib.mg_held(468, T)
        check(lib.mg_stale() == 468 and lib.mg_why() == 3, "#706: a build given 4 s before the click and not applied yet: the tool lets its station go", (lib.mg_stale(), lib.mg_why()))
        check(lib.mg_tell() == 1 and lib.mg_tell() == 0, "  its player told once")
        lib.mg_applied(0x62, T + 300)
        check(lib.mg_stale() == 468, "  still so once it is applied, until the click's own build has left")
        lib.mg_own(468, 0x468, T + 2000)
        lib.mg_applied(0x468, T + 2100)
        lib.mg_held(469, T + 5000)
        check(lib.mg_stale() == 0, "  the next click, seconds after everything is applied: the station stays")
        fresh(on=0)
        lib.mg_give(0x62, T - 4000)
        lib.mg_held(468, T)
        lib.mg_applied(0x62, T + 300)
        check(lib.mg_stale() == 0, "MPFEVER_MG2PEND=0: missed, as in 0.9.15 (the fault)")

        # applied just before the click: the interface sees it some frames later
        fresh()
        lib.mg_give(0x62, T - 4000)
        lib.mg_applied(0x62, T - 200)
        lib.mg_held(1, T)
        check(lib.mg_stale() == 1 and lib.mg_why() == 3, "given 4 s before, applied 0.2 s before the click: counted")
        fresh()
        lib.mg_give(0x62, T - 4000)
        lib.mg_applied(0x62, T - W)
        lib.mg_held(1, T)
        check(lib.mg_stale() == 0, "  applied a whole window before: not")

        # the usual case: applied at once
        fresh()
        lib.mg_give(0x62, T - 1500)
        lib.mg_applied(0x62, T - 1400)
        lib.mg_held(218, T)
        check(lib.mg_stale() == 0, "#659's first replay, 1.5 s before the click and applied at once: not counted, as in 0.9.15")
        fresh()
        lib.mg_give(0x62, T - 300)
        lib.mg_applied(0x62, T - 200)
        lib.mg_held(1, T)
        check(lib.mg_stale() == 1 and lib.mg_why() == 1, "given 0.3 s before the click: counted by the rule of 0.9.12", lib.mg_why())
        fresh()
        lib.mg_held(1, T)
        check(lib.mg_stale() == 0, "nobody builds: nothing")

        # a build never seen applied
        fresh()
        lib.mg_give(0x62, T)
        lib.mg_held(1, T + P - 1)
        check(lib.mg_stale() == 1, "never applied: counts until MG2_PEND_MS")
        fresh()
        lib.mg_give(0x62, T)
        lib.mg_held(1, T + P)
        check(lib.mg_stale() == 0 and 10_000 <= P <= 60_000, "  then forgotten", P)
        fresh(seen=False)
        lib.mg_give(0x62, T - 4000)
        lib.mg_held(1, T)
        check(lib.mg_stale() == 0, "no build ever seen applied in this game: the rule says nothing (as 0.9.15)")
        lib.mg_applied(0x999, T + 10)
        check(lib.mg_pending(T + 10, 0) == 0, "  a preview or a script's build applied, never given through the list: nothing noted")

        # the module editor's own builds are noted apart
        fresh()
        lib.mg_held(1, T)
        lib.mg_own(1, 0x101, T + 1000)
        lib.mg_held(2, T + 3000)
        check(lib.mg_stale() == 0 and lib.mg_pending(T + 3000, 1) == 1 and lib.mg_pending(T + 3000, 0) == 0, "its own previous build not applied yet: known for the click's line, not counted (#679)")
        lib.mg_applied(0x101, T + 3100)
        check(lib.mg_pending(T + 3100, 1) == 0, "  applied: no more")
        lib.mg_own(2, 0x102, T + 3200)
        lib.mg_held(3, T + 3300)
        check(lib.mg_stale() == 0, "  its own build applied 0.2 s before the click: not counted either")

        # several builds; the memory of one used again; more than there are places
        fresh()
        lib.mg_give(0xA, T - 5000)
        lib.mg_give(0xB, T - 4900)
        lib.mg_applied(0xA, T - 4800)
        lib.mg_held(1, T)
        check(lib.mg_stale() == 1, "two builds given, the second not applied yet: counted")
        fresh()
        lib.mg_give(0xA, T - 15_000)
        lib.mg_give(0xA, T - 5000)
        lib.mg_applied(0xA, T - 4000)
        check(lib.mg_pending(T, 0) == 0, "the same memory given twice: one place, freed by one application")
        fresh()
        for k in range(N + 8):
            lib.mg_give(0x1000 + k, T + k)
        for k in range(N + 7):
            lib.mg_applied(0x1000 + k, T + 100 + k)
        check(lib.mg_pending(T + 5000, 0) == 1, "more builds than places: the oldest leave, the last one is still known")
        lib.mg_applied(0x1000 + N + 7, T + 5000)
        check(lib.mg_pending(T + 5000, 0) == 0, "  and applied: none left")

        # a game unloaded
        fresh()
        lib.mg_give(0x62, T - 4000)
        lib.mg_give(0x63, T - 4000)
        lib.mg_applied(0x63, T - 100)
        lib.mg_reset()
        lib.mg_held(1, T)
        check(lib.mg_stale() == 0, "a game unloaded (resynchronisation): its builds are forgotten")

# ---------------------------------------------------------------- 2. the module's wiring
nat = (NATIVE / "mpfever_native.cpp").read_text(encoding="utf-8").replace("\r\n", "\n")
hdr = (NATIVE / "mb_guard2.h").read_text(encoding="utf-8")


def body(head):
    m = re.search(re.escape(head) + r"\n\{.*?\n\}\n", nat, re.S)
    return m.group(0) if m else ""


cfg = body("static void Mg2Config()")
check('GetEnvironmentVariableA("MPFEVER_MG2PEND", p, 3) == 1 && p[0] == \'0\'' in cfg and "g_mg2.pendOn = !(" in cfg, "MPFEVER_MG2PEND=0: off (on without it)")
note = body("static void Mg2NoteBuild(void* cmd)")
check("!= g_kindBuild) return;" in note and note.index("Mg2Build(") < note.index("Mg2Pend(&g_mg2, pay, GetTickCount64(), false);"), "a build given to the engine is noted by its payload")
add = body('extern "C" void* AddDetour(void* list, void* out, void* cmd, void* done, void* progress)') or nat[nat.index('extern "C" void* AddDetour('):]
rest = add[add.rindex("// any other command"):]
check(rest.index("Mg2NoteBuild(cmd);") < rest.index("return g_addOrig("), "  before the engine has it (the simulation cannot apply it first)")
rel = body("static void ReleaseOne()")
check("if (Mg2On() && g_mg2.heldId == h->id) Mg2Pend(&g_mg2, *(void**)h->cmd, GetTickCount64(), true);" in rel
      and rel.index("Mg2Pend(") < rel.index("Mg2Released(&g_mg2") < rel.index("g_addOrig("), "the module editor's own build: noted as its own, before its watch ends")
app = body('extern "C" u64 ApplyDetour(void* a, void* b)')
check("if (mgPay && *((u8*)mgPay + 0x9b8) != g_kindBuild) mgPay = 0;" in app
      and app.index("void* mgPay = b ?") < app.index("u64 r = ApplyBody(a, b, inLoop);") < app.index("if (mgPay) Mg2NoteApplied(mgPay);") < app.rindex("return r;"),
      "taken off once Apply has returned (its payload read before), builds only")
noted = body("static void Mg2NoteApplied(void* pay)")
check("if (Mg2On()) Mg2Applied(&g_mg2, pay, GetTickCount64());" in noted, "  nothing with MPFEVER_NOMODGUARD2=1")
check("if (!told && g_mg2.applied) {" in noted and "told = true;" in noted, "  the first one said once in the native log (the reports tell whether the pointers match on that game build)")
ap = hdr[hdr.index("static void Mg2Applied("):]
check(ap.index("s->appliedTick = nowMs") < ap.index("s->pend[i].pay = 0;"), "  its time written before its place is freed (two threads)")
wt = hdr[hdr.index("static bool Mg2Waiting("):]
check(wt.index("Mg2Pending(s, nowMs, false)") < wt.index("s->appliedTick"), "  and read after the places")
check("if (g_mg2.why == 3) {" in add and "(#706)" in add, "the native log says when a click is saved by this rule")
check(', another build counted until it is applied)"' in nat and "(MPFEVER_MG2PEND=0))" in nat, "  and at its start whether the rule is on")

print()
if fails:
    print("FAILED: " + str(len(fails)))
    for f in fails:
        print("  " + f)
    sys.exit(1)
print("test_modguard2pend0916: all passed")
