"""The station module editor's kept preview (0.9.17, #709, umbrella #635; native/mb_guard3.h, PreviewGuard464 in
native/mpfever_native.cpp; switch MPFEVER_MG3=0), offline.

Seven crash reports (#655 #678 #679 #682 #686 #706 #709) stop at the same place, TransportFever3.exe+0x83ec3e under Step's call
(0x741abe): while a click of the module editor waits for its step, the tool draws the preview it kept at the click, whose lists
name the strips and links the click takes away; rebuilt meanwhile, they are gone. The guard of 0.9.12 guesses it from the order
of the builds and misses the player's own previous click (#679 #682 #709). Now the ids are looked at right before the drawing.

Checked here:
  - the decision (mb_guard3.h built with MSVC as the module is, on a made-up tool in memory): nothing without a preview, nothing
    while every id is there, a strip gone, a link gone (the two kinds told apart), the proposal's own negative ids passed over,
    lists that cannot be read or are no lists;
  - on the game's file, when it is build 40464: the two places, the call, the two lists, the way without a preview that reads
    the tool again, no jump into the replaced bytes;
  - the wiring: the bytes compared before anything is replaced, the switch, the first guard left as it is.
Run: python tests/test_modguard3_0917.py
"""
import ctypes
import os
import pathlib
import re
import struct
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


HARNESS = r'''
#include "win.h"
#include "mb_guard3.h"
static i32 g_gone[2]; static u64 g_no; static long g_asked;
static bool Rd(const void* p, u64 n) { return p && !(g_no && (u64)p <= g_no && g_no < (u64)p + n); }
static bool Has(u64 eng, i32 id, int kind) { g_asked++; return eng == 77 && id != g_gone[kind]; }
extern "C" __declspec(dllexport) void g3_set(i32 strip, i32 link, u64 unreadable) { g_gone[0] = strip; g_gone[1] = link; g_no = unreadable; g_asked = 0; }
extern "C" __declspec(dllexport) i32 g3_gone(u64 tool, u64 eng, int* kind) { return Mg3Gone(tool, eng, Rd, Has, kind); }
extern "C" __declspec(dllexport) long g3_asked() { return g_asked; }
'''


def build(tmp):
    vswhere = os.path.join(os.environ.get("ProgramFiles(x86)", r"C:\Program Files (x86)"), "Microsoft Visual Studio", "Installer", "vswhere.exe")
    vs = []
    if os.path.isfile(vswhere):
        p = subprocess.run([vswhere, "-latest", "-products", "*", "-requires", "Microsoft.VisualStudio.Component.VC.Tools.x86.x64",
                            "-property", "installationPath"], capture_output=True, text=True)
        vs = (p.stdout or "").strip().splitlines()
    if not vs:
        print("note Visual Studio's C++ tools not found (vswhere): the decision's part is skipped")
        return None
    ver = (pathlib.Path(vs[0]) / "VC" / "Auxiliary" / "Build" / "Microsoft.VCToolsVersion.default.txt").read_text().strip()
    vc = pathlib.Path(vs[0]) / "VC" / "Tools" / "MSVC" / ver
    b = vc / "bin" / "Hostx64" / "x64"
    env = dict(os.environ, PATH=str(b) + os.pathsep + os.environ.get("PATH", ""), INCLUDE=str(vc / "include"), LIB=str(vc / "lib" / "x64"))
    (tmp / "h.cpp").write_text(HARNESS, encoding="utf-8")
    for s in ([str(b / "lib.exe"), "/nologo", "/def:" + str(NATIVE / "kernel32.def"), "/out:" + str(tmp / "kernel32.lib"), "/machine:x64"],
              [str(b / "cl.exe"), "/nologo", "/c", "/WX", "/O2", "/GS-", "/Zl", "/EHs-c-", "/GR-", "/std:c++17", "/I", str(NATIVE),
               str(tmp / "h.cpp"), "/Fo:" + str(tmp / "h.obj")],
              [str(b / "link.exe"), "/nologo", "/WX", "/DLL", "/NODEFAULTLIB", "/NOENTRY", "/OUT:" + str(tmp / "h.dll"),
               str(tmp / "h.obj"), str(tmp / "kernel32.lib")]):
        p = subprocess.run(s, cwd=tmp, env=env, capture_output=True, text=True, errors="replace")
        if p.returncode != 0:
            check(False, "build: " + pathlib.Path(s[0]).name)
            print(p.stdout + p.stderr)
            return None
    check(True, "mb_guard3.h built (cl /WX, link)")
    lib = ctypes.CDLL(str(tmp / "h.dll"))
    lib.g3_set.argtypes = [ctypes.c_int32, ctypes.c_int32, ctypes.c_uint64]
    lib.g3_gone.argtypes = [ctypes.c_uint64, ctypes.c_uint64, ctypes.POINTER(ctypes.c_int)]
    lib.g3_gone.restype = ctypes.c_int32
    return lib


class Tool:
    """The tool's object and its proposal data, as far as the check reads them."""

    def __init__(self, strips, links, pending=1, data=True):
        self.strips = (ctypes.c_int32 * max(1, len(strips)))(*strips)
        self.links = (ctypes.c_int32 * max(1, len(links)))(*links)
        self.data = ctypes.create_string_buffer(0x5c0)
        self.tool = ctypes.create_string_buffer(0xb00)
        s, l = ctypes.addressof(self.strips), ctypes.addressof(self.links)
        struct.pack_into("<QQ", self.data, 0x1e8, s, s + 4 * len(strips))
        struct.pack_into("<QQ", self.data, 0x4a8, l, l + 4 * len(links))
        struct.pack_into("<Q", self.tool, 0x4a0, ctypes.addressof(self.data) if data else 0)
        self.tool[0xae8] = pending

    def at(self):
        return ctypes.addressof(self.tool)


with tempfile.TemporaryDirectory(ignore_cleanup_errors=True) as td:
    lib = build(pathlib.Path(td))
    if lib is not None:
        def gone(t, strip=0, link=0, no=0, eng=77):
            k = ctypes.c_int(-1)
            lib.g3_set(strip, link, no)
            return lib.g3_gone(t.at() if t else 0, eng, ctypes.byref(k)), k.value

        t = Tool([117870, 117873, 117880], [5001, 5002])
        check(gone(t) == (0, 0) and lib.g3_asked() == 5, "every strip and link is there: drawn as before", gone(t))
        check(gone(t, strip=117873) == (117873, 0), "#709: strip 117873 is gone: not drawn", gone(t, strip=117873))
        check(gone(t, link=5002) == (5002, 1), "a link is gone (the null pointer of 0x83ec3e): not drawn", gone(t, link=5002))
        check(gone(t, strip=5002) == (0, 0) and gone(t, link=117873) == (0, 0), "each list is looked up with its own component")
        check(gone(Tool([117873], [5002], pending=0), strip=117873) == (0, 0) and lib.g3_asked() == 0, "no preview kept: nothing is even looked up")
        n = Tool([-500000000, 12, -500000001], [-7, 0])
        check(gone(n, strip=-500000000, link=-7) == (0, 0) and lib.g3_asked() == 1, "the proposal's own new pieces (negative ids) are not the engine's")
        check(gone(Tool([], [])) == (0, 0) and gone(Tool([3], [4], data=False), strip=3) == (0, 0), "empty lists, no proposal data: nothing")
        check(gone(None) == (0, 0) and gone(t, strip=117873, eng=0) == (0, 0), "no tool, no engine: nothing")
        check(gone(t, strip=117873, no=ctypes.addressof(t.strips))[0] == 0, "a list that cannot be read says nothing")
        o = Tool([117873], [5001])
        s = ctypes.addressof(o.strips)
        for b, e, w in ((s + 1, s + 5, "not aligned"), (s, s + 3, "not whole"), (s + 4, s, "backwards"), (s, s + 4 * 300000, "too long")):
            struct.pack_into("<QQ", o.data, 0x1e8, b, e)
            check(gone(o, strip=117873)[0] == 0, "a strip list that is no list: " + w)

# ---------------------------------------------------------------- the game's file
cpp = (NATIVE / "mpfever_native.cpp").read_text(encoding="utf-8", errors="replace")
i = cpp.index("static void InstallPreviewGuard464()")
inst = cpp[i:cpp.index("\n}", i)]
arr = {m[1]: bytes(int(x, 16) for x in m[2].split(",")) for m in re.finditer(r"static const u8 (\w+)\[\] = \{([^}]*)\}", inst)}
exe = ROOT.parent / "TransportFever3.exe"
try:
    import capstone
    import pefile
except ImportError:
    capstone = pefile = None
if exe.is_file() and pefile:
    pe = pefile.PE(str(exe), fast_load=True)
    if pe.get_data(0x73ebd0, 6) == bytes.fromhex("8b91b0040000"):
        for at, name in ((0x741a01, "q1"), (0x741b62, "q2"), (0x741b8f, "ag"), (0x741a82, "pd"), (0x741ab5, "pv"), (0x83c139, "l1"), (0x83ebbf, "l2")):
            check(pe.get_data(at, len(arr[name])) == arr[name], f"40464 at {at:#x}: the bytes the module compares ({name})")
        md = capstone.Cs(capstone.CS_ARCH_X86, capstone.CS_MODE_64)
        md.skipdata = True
        code = list(md.disasm(pe.get_data(0x73eb50, 0x743800 - 0x73eb50), 0x73eb50))
        into = [hex(k.address) for k in code if k.mnemonic.startswith("j") and k.op_str.startswith("0x")
                and any(a < int(k.op_str, 16) < a + 7 for a in (0x741a01, 0x741b62))]
        check(not into, "no jump of Step into the replaced bytes", into)
        way = [k for k in code if 0x741b6f <= k.address <= 0x741b8f]
        used = [k for k in way[:-1] if re.search(r"\brax\b|\beax\b", k.op_str)]
        check(way[-1].address == 0x741b8f and way[-1].mnemonic == "mov" and way[-1].op_str.startswith("rax, qword ptr [rbp") and not used,
              "the way without a preview reads the tool again before it uses it", [f"{k.mnemonic} {k.op_str}" for k in used])
        for at, nm in ((0x6f85c20, b".?AUBaseParallelStrip@component@ecs@@\0"), (0x6f7ac00, b".?AUTpNetLink@component@ecs@@\0")):
            check(pe.get_data(at + 16, len(nm)) == nm, "40464: the type_info of " + nm[4:-20].decode())
    else:
        print("note the game here is not build 40464: its bytes are not compared")
else:
    print("note no game file (or no pefile / capstone): its bytes are not compared")

# ---------------------------------------------------------------- the wiring
check("A2Bytes464(0x741a01, q1" in inst and "A2Bytes464(0x741b62, q2" in inst and "A2Calls464(0x741ab9, 0x838420)" in inst
      and inst.index("A2Bytes464(0x741a01") < inst.index("Splice("), "every place is compared before anything is replaced")
check(inst.count("Splice(mem, 0x741a01, 7, PreviewGuard464)") == 1 and inst.count("Splice(mem, 0x741b62, 7, PreviewGuard464)") == 1, "both questions are spliced, 7 bytes each")
check('"MPFEVER_MG3"' in inst and inst.index('"MPFEVER_MG3"') < inst.index("Splice("), "MPFEVER_MG3=0 leaves the game as it is")
check(cpp.index("InstallModuleBuilderGuard464();\n" if "InstallModuleBuilderGuard464();\n" in cpp else "InstallModuleBuilderGuard464();") < cpp.rindex("InstallPreviewGuard464();"), "installed after the first guard, whose functions it uses")
h = cpp[cpp.index("static void PreviewGuard464(SavedRegs* r)"):i]
check("r->rax = (u64)g_mg3None;" in h and "+ 0x4b0" not in h and "*(u8*)" not in h, "the tool itself is not changed (the station stays selected)")
check("g_mg3None[MG3_PENDING + 16]" in cpp, "the block of zeros is as long as the comparison reads")

print("\n" + ("ALL PASS" if not fails else f"{len(fails)} FAILED: " + "; ".join(fails)))
sys.exit(1 if fails else 0)
