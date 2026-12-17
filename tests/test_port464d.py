"""Build 40464 (clang, 0.9.11): the native module's pacing, native stop point, steps' wrapper, drift diagnostic, bitmap span,
faster saves and timing probe, found again in 40464 (native/mpfever_native.cpp, "build 40464 (clang): pacing, native stop
point..."). Offline:
  - the 40464 functions are called in Init's [D] slot, on clang only; the 40425/40444 path still calls the old ones;
  - each feature keeps its switch (MPFEVER_STOPPOINT, MPFEVER_DRIFTDIAG, MPFEVER_FASTSPAN, MPFEVER_FASTSAVE, MPFEVER_TIMING) and
    logs whether it is on;
  - every stretch of the game's code a patch relies on (At464 and the prologue arrays) is compared byte for byte with the
    installed TransportFever3.exe when it is build 40464 (stamp 6b226566; another build or no game: said, not compared), with
    the calls and the RTTI names the code checks at run time;
  - the span fill's hand-made start (InstallFastSpan464) and 40464's own function answer alike (run here, Windows only).
Run: python tests/test_port464d.py
"""
import ctypes
import os
import pathlib
import random
import re
import struct
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
fails = []


def check(what, cond):
    print(("PASS " if cond else "FAIL ") + what, flush=True)
    if not cond:
        fails.append(what)
    return cond


src = (ROOT / "native" / "mpfever_native.cpp").read_text(encoding="utf-8").replace("\r\n", "\n")


def body(start, end="\n}\n"):
    b = src[src.index(start):]
    return b[:b.index(end)]


# ---- Init: the [D] slot (clang only), the old path untouched
slot = src[src.index("// [D] pacing, native stop"):src.index("// (end of D)")]
calls = re.findall(r"(Install\w+464)\(\);", slot)
check("[D]: the 40464 functions called in the order of the 40444 path",
      calls == ["InstallSmoothPacing464", "InstallNativeStop464", "InstallDriftDiag464", "InstallStepSnap464",
                "InstallFastSpan464", "InstallFastSave464", "InstallTiming464"])
init = src[src.index("    if (g_clang) {\n        { Buf c; c.str(\"40464 (clang)"):]
old = init[init.index("    else {\n"):init.index("    // (0.8.16) the list of the fixes in place")]
check("the 40425/40444 path still calls the old functions",
      all(f"{n}();" in old for n in ("InstallSmoothPacing", "InstallNativeStop", "InstallDriftDiag", "InstallStepSnap",
                                     "InstallFastSpan", "InstallFastSave")))
for n in ("InstallSmoothPacing464", "InstallNativeStop464", "InstallDriftDiag464", "InstallStepSnap464", "InstallFastSpan464",
          "InstallFastSave464", "InstallTiming464"):
    check(f"{n} defined", f"static void {n}()" in src)

# ---- switches and log lines
ns = body("static void InstallNativeStop464()")
check("stop point: MPFEVER_STOPPOINT=0 off, said", 'GetEnvironmentVariableA("MPFEVER_STOPPOINT"' in ns and "stop point: off (MPFEVER_STOPPOINT=0)" in ns)
check("stop point: off without GameTime's updateCount getter (the step's number)", "if (!Upd464())" in ns)
check("stop point: the same Fx names as 40425 (alignbatch, alignparity, loadstep)",
      'Fx("alignbatch")' in ns and 'Fx("alignparity")' in ns and 'Fx("loadstep")' in ns)
check("stop point: loadstep said to be in place only when the load is seen (Replicate hooked)", "if (g_loadStepOn && g_replOn) Fx(\"loadstep\");" in ns)
check("stop point: StepsForBatch decides the batch's steps (r15d), the stand path only when the still batch is as expected",
      "a.imm64((u64)&StepsForBatch);" in ns and "0x41, 0x89, 0xC7" in ns and "g_standSkipOn = true;" in ns and "if (stillOk)" in ns)
check("smooth pacing: m_data at CGame+0x1f8 on 40464, read through g_cgData",
      "g_cgData = 0x1f8;" in body("static void InstallSmoothPacing464()") and "Readable(cg + g_cgData, 8)" in src and "*(u8**)(cg + g_cgData)" in src)
dd = body("static void InstallDriftDiag464()")
check("drift diagnostic: MPFEVER_DRIFTDIAG=0 off; the system's slot in rbx; the entity hooks never twice",
      'GetEnvironmentVariableA("MPFEVER_DRIFTDIAG"' in dd and "Splice(mem, 0x4ffb9b3, 6, DiagSystemC)" in dd
      and "Splice(mem, 0x4ffb9d4, 5, DiagSystemsDone)" in dd and "bool mine = !g_entDetours;" in dd and "u64 slot = r->rbx;" in body("static void DiagSystemC("))
ss = body("static void InstallStepSnap464()")
check("steps' wrapper: installed for the drift diagnostic or MPFEVER_FREEQLOG; MPFEVER_STEPSNAP said not on 40464",
      "if (!freeq && !g_driftOn) return;" in ss and "TEST not on 40464" in ss and "WriteAbsJump(thunk, (uptr)&StepWithSnap);" in ss)
fs = body("static void InstallFastSpan464()")
check("bitmap span: MPFEVER_FASTSPAN=0 the game's own; the vtable slot and the class checked", 'GetEnvironmentVariableA("MPFEVER_FASTSPAN"' in fs
      and "vt[1] == g_base + at" in fs and '".?AVBitmapRasterizable@"' in fs and "g_spanOrig = (FsOrigF)t;" in fs)
check("faster saves: off on 40464, said when MPFEVER_FASTSAVE asks for them", "not on 40464" in body("static void InstallFastSave464()"))
tm = src[src.index('if (GetEnvironmentVariableA("MPFEVER_TIMING", v, 3) > 0) {'):]
tm = tm[:tm.index("timing probe on, gate")]
check("timing probe: 40464's prologues on clang, the old ones else",
      "if (RVA_SYNC) InstallDetour(RVA_SYNC, P_SYNC_C" in tm and "if (RVA_SWAP) InstallDetour(RVA_SWAP, P_SWAP_C" in tm
      and "InstallDetour(RVA_SYNC, P_SYNC, sizeof(P_SYNC)" in tm)

# ---- the expected bytes
blocks = {}
for m in re.finditer(r'At464\((0x[0-9a-fA-F]+|R464_UPD),\s*((?:"[0-9A-Fa-f ]*"\s*)+)\)', src):
    rva = 0x344370 if m.group(1) == "R464_UPD" else int(m.group(1), 16)
    hexs = "".join(re.findall(r'"([^"]*)"', m.group(2)))
    blocks.setdefault(rva, bytes.fromhex(hexs))
for name, rva in (("P_SYNC_C", 0x113aa0), ("P_SWAP_C", 0xec1590), ("P_ADDENTITY_C", 0x4ff0640), ("P_REMOVEENTITY_C", 0x4ff0bf0)):
    m = re.search(r"static const u8 " + name + r"\[\] = \{([^}]*)\};", src)
    if check(f"{name} in the source", m is not None):
        blocks.setdefault(rva, bytes(int(x, 16) for x in m.group(1).replace(",", " ").split()))
check("the stretches checked: getter, pacing, stop point (2), still call, steps' wrapper (2), system loop, span, prologues (4)",
      all(r in blocks for r in (0x344370, 0x116890, 0x156c27, 0x156e0e, 0x118b190, 0x156d5a, 0x118ada0, 0x4ffb9a0, 0xd9d510,
                                0x113aa0, 0xec1590, 0x4ff0640, 0x4ff0bf0)))


def find_exe():
    p = ROOT
    for _ in range(6):
        p = p.parent
        e = p / "TransportFever3.exe"
        if e.is_file():
            return e
    return None


def map_image(raw):
    e = struct.unpack_from("<I", raw, 0x3c)[0]
    nsec = struct.unpack_from("<H", raw, e + 6)[0]
    opt = struct.unpack_from("<H", raw, e + 20)[0]
    img = bytearray(struct.unpack_from("<I", raw, e + 24 + 56)[0])
    img[:0x400] = raw[:0x400]
    s = e + 24 + opt
    for i in range(nsec):
        vs, va, rs, rp = struct.unpack_from("<IIII", raw, s + 40 * i + 8)
        n = min(vs, rs)
        img[va:va + n] = raw[rp:rp + n]
    return bytes(img), struct.unpack_from("<I", raw, e + 8)[0], struct.unpack_from("<Q", raw, e + 24 + 24)[0]


exe = find_exe()
if exe is None:
    print("(TransportFever3.exe not found above the repository: the bytes are not compared here)")
else:
    raw = exe.read_bytes()
    img, stamp, base = map_image(raw)
    if stamp != 0x6b226566:
        print(f"(TransportFever3.exe is build {stamp:#x}, not 40464: the bytes are not compared here)")
    else:
        for rva, b in sorted(blocks.items()):
            check(f"TransportFever3.exe (40464) at {rva:#x}: the {len(b)} bytes expected", img[rva:rva + len(b)] == b)

        def call_target(at):
            return at + 5 + struct.unpack_from("<i", img, at + 1)[0] if img[at] == 0xE8 else None

        def rip_name(lea_end, disp_at, n=64):
            t = lea_end + struct.unpack_from("<i", img, disp_at)[0]
            return img[t + 16:t + 16 + n].split(b"\0")[0]

        check("CGame::Step's call at 0x1168ec: CGame::Sync (0x113aa0)", call_target(0x1168ec) == 0x113aa0)
        check("GameSim::Step's step call at 0x156d7d: 0x118ada0", call_target(0x156d7d) == 0x118ada0)
        check("the still batch's call at 0x156e1f: 0x118b190", call_target(0x156e1f) == 0x118b190)
        check("the updateCount getter reads GameTime's component", rip_name(0x344370 + 0x2b, 0x344370 + 0x27) == b".?AUGameTime@component@ecs@@")
        check("the speed read inline is GameSpeed's", rip_name(0x156c66, 0x156c62) == b".?AUGameSpeed@component@ecs@@")
        vt = 0x5edb628
        check("BitmapRasterizable's vtable slot 1 is the span fill (0xd9d510)", struct.unpack_from("<Q", img, vt + 8)[0] == base + 0xd9d510)
        col = struct.unpack_from("<Q", img, vt - 8)[0] - base
        td = struct.unpack_from("<I", img, col + 12)[0]
        check("its locator names BitmapRasterizable", img[td + 16:td + 16 + 23] == b".?AVBitmapRasterizable@")
        for at, name in ((0x113aa0, b"CGame::Sync"), (0xec1590, b"CommandList::Swap")):
            # (the function's own assert texts: a lea of the name within it)
            found = False
            for k in range(at, at + 0x3000):
                if img[k] in (0x48, 0x4C) and img[k + 1] == 0x8D and (img[k + 2] & 0xC7) == 0x05:
                    t = k + 7 + struct.unpack_from("<i", img, k + 3)[0]
                    if 0 <= t < len(img) - 32 and img[t:t + len(name) + 1] == name + b"\0":
                        found = True
                        break
            check(f"{name.decode()} at {at:#x}: its own name in its assert texts", found)

# ---- the span fill's hand-made start: the same as 40464's own function (Windows only: machine code run here)
SPAN = blocks.get(0xd9d510)
if os.name == "nt" and SPAN and len(SPAN) == 66:
    k32 = ctypes.windll.kernel32
    k32.VirtualAlloc.restype = ctypes.c_void_p
    k32.VirtualAlloc.argtypes = [ctypes.c_void_p, ctypes.c_size_t, ctypes.c_uint32, ctypes.c_uint32]
    mem = k32.VirtualAlloc(None, 4096, 0x3000, 0x40)
    ctypes.memmove(mem, SPAN, len(SPAN))
    # as InstallFastSpan464 makes it: test / jle +19h / imul / add / add / jmp [rip] (the function at +16) / xor eax,eax / ret
    tramp = SPAN[:3] + bytes([0x7E, 0x19]) + SPAN[5:16] + bytes([0xFF, 0x25, 0, 0, 0, 0]) + struct.pack("<Q", mem + 16) + bytes([0x31, 0xC0, 0xC3])
    ctypes.memmove(mem + 256, tramp, len(tramp))
    FN = ctypes.CFUNCTYPE(ctypes.c_uint8, ctypes.c_uint64, ctypes.c_int32, ctypes.c_int32, ctypes.c_int32)
    whole, start = FN(mem), FN(mem + 256)
    rnd = random.Random(464)
    same = True
    for _ in range(3000):
        w = rnd.choice([1, 7, 32, 33, 64, 100])
        x, y = rnd.randint(0, w - 1), rnd.randint(0, 20)
        c = rnd.choice([rnd.randint(-4, 3), rnd.randint(0, 300)])
        nwords = (y * w + x + max(c, 0)) // 32 + 4
        bufs = []
        for f in (whole, start):
            words = (ctypes.c_uint32 * nwords)()
            vec = (ctypes.c_uint64 * 3)(ctypes.addressof(words), 0, 0)
            obj = (ctypes.c_uint64 * 4)(0, ctypes.addressof(vec), w, 0)
            r = f(ctypes.addressof(obj), x, y, c)
            bufs.append((r, bytes(words)))
        if bufs[0] != bufs[1]:
            same = False
            print("  differs:", w, x, y, c)
            break
    check("the span fill's copied start (for a span below bit 0) does what the game's function does", same)

print(f"\n{len(fails)} failure(s)" if fails else "\nall passed")
sys.exit(1 if fails else 0)
