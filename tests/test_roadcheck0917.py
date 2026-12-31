"""Offline test of the road edges' order, its memory check asked for the first edges only (0.9.17, #710, RoadTrusted, RoadSortEdge).

CF's savegame, 2026-12-31: 2900 edges a step, six questions to Windows each: 12 ms of every step and as much of the copy for the
interface. The functions are taken from native/mpfever_native.cpp and run on lists made in Python: the same order with and without
the check, every bound still refused, one refusal among the first edges keeps the check for good.
Needs Visual Studio's C++ tools (as build.bat). Run: python tests/test_roadcheck0917.py
"""
import ctypes
import os
import pathlib
import random
import struct
import subprocess
import sys
import tempfile

ROOT = pathlib.Path(__file__).resolve().parent.parent
NATIVE = ROOT / "native"
fails = []


def check(what, cond):
    print(("PASS " if cond else "FAIL ") + what, flush=True)
    if not cond:
        fails.append(what)
    return cond


SRC = (NATIVE / "mpfever_native.cpp").read_text(encoding="utf-8").replace("\r\n", "\n")
PART = SRC[SRC.index("static const long ROAD_TRUST"):SRC.index("// Add(this = the manager, &edgeId")]
HARNESS = r'''
#include "win.h"
static volatile long g_orderSorts[16], g_orderReorders[16], g_orderRefused[16];
static const int ROAD_W = 13;
static long g_asked = 0;
static bool Readable(const void* p, u64 n) { g_asked++; return p != 0; }
static bool Writable(const void* p, u64 n) { g_asked++; return p != 0; }
extern "C" void* memcpy(void* d, const void* s, size_t n);
#pragma function(memcpy)
extern "C" void* memcpy(void* d, const void* s, size_t n) { u8* a = (u8*)d; const u8* b = (const u8*)s; while (n--) *a++ = *b++; return d; }
''' + PART + r'''
extern "C" __declspec(dllexport) void rd_sort(u64 data, u64 edge) { RoadSortEdge(data, edge); }
extern "C" __declspec(dllexport) long rd_asked() { return g_asked; }
extern "C" __declspec(dllexport) long rd_refused() { return g_orderRefused[ROAD_W]; }
extern "C" __declspec(dllexport) long rd_trust() { return ROAD_TRUST; }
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


def build(tmp, name):
    found = msvc_env()
    if not found:
        return None
    bin_, env = found
    (tmp / "h.cpp").write_text(HARNESS, encoding="utf-8")
    dll = tmp / (name + ".dll")
    for s in [
        [str(bin_ / "lib.exe"), "/nologo", "/def:" + str(NATIVE / "kernel32.def"), "/out:" + str(tmp / "kernel32.lib"), "/machine:x64"],
        [str(bin_ / "cl.exe"), "/nologo", "/c", "/O2", "/GS-", "/Zl", "/EHs-c-", "/GR-", "/std:c++17", "/I", str(NATIVE), str(tmp / "h.cpp"), "/Fo:" + str(tmp / "h.obj")],
        [str(bin_ / "link.exe"), "/nologo", "/DLL", "/NODEFAULTLIB", "/NOENTRY", "/OUT:" + str(dll), str(tmp / "h.obj"), str(tmp / "kernel32.lib")],
    ]:
        p = subprocess.run(s, cwd=tmp, env=env, capture_output=True, text=True, errors="replace")
        if p.returncode != 0:
            print(p.stdout + p.stderr)
            return None
    lib = ctypes.CDLL(str(dll))
    lib.rd_sort.argtypes = [ctypes.c_uint64, ctypes.c_uint64]
    return lib


class World:
    """the manager's data: entity -> slot, slots of 72 bytes, edges of 32, entries of 20 (entity, component, back, front, forward)"""

    def __init__(self, edges):
        self.keep = []
        self.entries = [self.buf(b"".join(struct.pack("<iiffi", *e) for e in ed)) for ed in edges]
        eb = b""
        for ed, m in zip(edges, self.entries):
            a = ctypes.addressof(m)
            eb += struct.pack("<QQQQ", 0, a, a + 20 * len(ed), a + 20 * len(ed))
        self.edges = self.buf(eb)
        e0 = ctypes.addressof(self.edges)
        self.slots = self.buf(struct.pack("<QQ", e0, e0 + len(eb)) + bytes(56))
        self.idx = self.buf(struct.pack("<ii", -1, 0))
        s0, i0 = ctypes.addressof(self.slots), ctypes.addressof(self.idx)
        self.data = self.buf(struct.pack("<QQQQQ", i0, i0 + 8, 0, s0, s0 + 72))
        self.n = [len(e) for e in edges]

    def buf(self, b):
        m = ctypes.create_string_buffer(b, max(1, len(b)))
        self.keep.append(m)
        return m

    def sort(self, lib, ent, idx):
        lib.rd_sort(ctypes.addressof(self.data), ctypes.addressof(self.buf(struct.pack("<iii", ent, idx, 0))))

    def read(self, i):
        return [struct.unpack_from("<iiffi", self.entries[i].raw, 20 * k) for k in range(self.n[i])]


def main():
    tmp = pathlib.Path(tempfile.mkdtemp(prefix="mpf_road_"))
    os.environ.pop("MPFEVER_ROADCHECK", None)
    lib = build(tmp, "a")
    if not check("the functions of mpfever_native.cpp built", lib is not None):
        return
    rnd = random.Random(710)

    def world():
        return World([[(rnd.randrange(40), k, k / 2, k + 0.5, k % 2) for k in range(rnd.randrange(0, 9))] for _ in range(4)])

    def same_order(lib, times):
        for _ in range(times):
            w = world()
            before = [w.read(i) for i in range(4)]
            for i in range(4):
                w.sort(lib, 1, i)
            if any(w.read(i) != sorted(before[i], key=lambda e: e[0]) for i in range(4)):
                return False
        return True

    check("the first edges: in entity order, equals kept in their place, the memory asked", same_order(lib, 100) and lib.rd_asked() > 1000)
    w = world()
    while True:
        a = lib.rd_asked()
        w.sort(lib, 1, 0)
        if lib.rd_asked() == a:
            break
    check("after the first ROAD_TRUST edges Windows is no longer asked", lib.rd_trust() == 20000)
    a = lib.rd_asked()
    check("  the same order then", same_order(lib, 1500) and lib.rd_asked() == a)
    r = lib.rd_refused()
    for ent, idx in ((-1, 0), (2, 0), (0, 0), (1, 4), (1, -1)):
        w.sort(lib, ent, idx)
    check("  a place outside the lists still refused", lib.rd_refused() == r + 5)

    lib = build(tmp, "b")
    w = world()
    w.sort(lib, 0, 0)
    for _ in range(21000):
        w.sort(lib, 1, 1)
    a = lib.rd_asked()
    w.sort(lib, 1, 1)
    check("one refused among the first edges: always asked", lib.rd_asked() > a and lib.rd_refused() == 1)
    ctypes.windll.kernel32.SetEnvironmentVariableA(b"MPFEVER_ROADCHECK", b"1")
    lib = build(tmp, "c")
    for _ in range(21000):
        w.sort(lib, 1, 1)
    a = lib.rd_asked()
    w.sort(lib, 1, 1)
    check("MPFEVER_ROADCHECK=1: always asked, as before", lib.rd_asked() > a)


main()
print("ALL PASS" if not fails else f"{len(fails)} FAILED")
sys.exit(1 if fails else 0)
