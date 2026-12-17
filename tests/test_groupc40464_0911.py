"""Test: six native fixes found again on Transport Fever 3's build 40464 (clang, 2026-12-17), 0.9.11.

The bug: on 40464 the 40425/40444 signatures of these fixes match nothing (clang code), so they were off: the aircraft's and the
animals' cached figures (#150), every company's vehicles wearing (MPFEVER_ALLWEAR), the maintenance depots another company opened
(shared maintenance), the game's own autosave off in a session, a save leaving the world as it was (the tile clean-up left out).

The fix (each with its switch of before): on 40464 only (g_clang), every place is a fixed RVA of that build, its bytes compared
before anything is written:
  - AircraftMoveSystem / AnimalMoveSystem: their vtables by RTTI name, Update2 at slot 12 (0xfd8ff0 / 0xfebc20), EntityAdded and
    EntityToBeRemoved at slots 4 and 5: the slot calls AirUpdateWrap / AnimUpdateWrap, as on 40425;
  - the vehicles' wear: TransportVehicleSystem's maintenance update has the per-vehicle lambda inlined, "cmp [rax],ecx / sete sil"
    (the owner against the game state's player word) becomes "mov sil,1": every owned vehicle wears;
  - the shared maintenance: the per-depot lambda is inlined too, its PlayerOwned pointer in rbx (40425: r12), the depot in esi
    (40425: ebx); spliced where both paths join (vmovaps [rbp+190h],xmm6), MaintCandidates given them where it reads them;
  - the game's autosave: CGameUI's frame (slot 53) with AutoSave inlined, the counter at +0xe70, the UI in rcx (40425: rsi);
  - the save's tile clean-up: the GameSave handler's call of 0x1188340 at 0xec7465 replaced by a 5-byte nop.

Without the game: the code. With the game's 40464 executable next to MPFever (or MPFEVER_EXE), its bytes at every place, the
vtables' slots and their RTTI names.
Run: python tests/test_groupc40464_0911.py
"""
import os, re, struct, sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(HERE, "..")
fails = []


def check(cond, name):
    print(("ok   " if cond else "FAIL ") + name)
    if not cond:
        fails.append(name)


nat = open(os.path.join(ROOT, "native", "mpfever_native.cpp"), encoding="utf-8-sig").read().replace("\r\n", "\n")


def body(head):
    m = re.search(r"^" + re.escape(head) + r"\n\{\n.*?^\}\n", nat, re.S | re.M)
    return m.group(0) if m else ""


def arr(name):
    m = re.search(r"static const u8 " + name + r"\[\] = \{([^}]*)\}", nat)
    return bytes(int(x, 16) for x in re.findall(r"0x([0-9A-Fa-f]{2})", m.group(1))) if m else b""


def const(name):
    m = re.search(r"static const u32 " + name + r" = (0x[0-9a-f]+);", nat)
    return int(m.group(1), 16) if m else 0


def sysrow(name):
    m = re.search(r"static const C464Sys " + name + r' = \{ "([^"]+)", (0x[0-9a-f]+), (0x[0-9a-f]+), (0x[0-9a-f]+), (0x[0-9a-f]+), (\w+),', nat)
    return (m.group(1), int(m.group(2), 16), int(m.group(3), 16), int(m.group(4), 16), int(m.group(5), 16), m.group(6)) if m else None


slot = nat[nat.find("        // [C] "):nat.find("        // (end of C)")]
order = ["PatchSaveCleanup464();", "InstallNoGameAutosave464();", "InstallAirCache464();", "InstallAnimCache464();",
         "InstallVehicleWear464();", "InstallSharedMaint464();"]
check(all(c in slot for c in order) and [slot.find(c) for c in order] == sorted(slot.find(c) for c in order),
      "the six installs in group C's slot of the 40464 block, in 0.9.10's order")
check(nat.find("        // [C] ") > nat.find("    if (g_clang) {\n        { Buf c; c.str(\"40464 (clang)"), "  that slot is in the clang-only block")

air, anim = body("static void InstallAirCache464()"), body("static void InstallAnimCache464()")
check('GetEnvironmentVariableA("MPFEVER_AIRCACHE", v, 3) > 0 && v[0] == \'0\'' in air and 'GetEnvironmentVariableA("MPFEVER_AIRPOS0"' in air,
      "aircraft: MPFEVER_AIRCACHE=0 and MPFEVER_AIRPOS0=0 kept")
check("g_airOrig = (AirUpdateF)(g_base + C464_AIR.update);" in air and "C464PutSlot(slot, (u64)&AirUpdateWrap)" in air
      and air.index("g_airOrig = ") < air.index("C464PutSlot("), "  the slot calls AirUpdateWrap (the game's update noted first)")
check('if (ok) Fx("aircache");' in air and 'if (ok) Fx("animalcache");' in anim, "  the same fixes' names as on 40425")
check('GetEnvironmentVariableA("MPFEVER_ANIMALCACHE", v, 3) > 0' in anim and "C464PutSlot(slot, (u64)&AnimUpdateWrap)" in anim,
      "animals: MPFEVER_ANIMALCACHE kept, the slot calls AnimUpdateWrap")
ss = body("static u64 C464SysSlot(const C464Sys& s, const char** why)")
check("memcmp(nm, s.name, (size_t)n + 1) != 0" in ss and "*(u64*)(vt + 12 * 8) != g_base + s.update" in ss
      and "*(u64*)(vt + 4 * 8) != g_base + s.added" in ss and "*(u64*)(vt + 5 * 8) != g_base + s.removed" in ss
      and "C464Bytes(s.update, s.head, s.headN)" in ss, "  the vtable checked: its RTTI name, slots 4, 5 and 12, the update's first bytes")

wear = body("static void InstallVehicleWear464()")
check('GetEnvironmentVariableA("MPFEVER_ALLWEAR", v, 3) > 0 && v[0] == \'0\'' in wear and 'if (ok) Fx("wear");' in wear,
      "vehicle wear: MPFEVER_ALLWEAR=0 kept, named wear")
wb = arr("C464_WEAR_BYTES")
check(wb[15:21] == bytes.fromhex("39 08 40 0F 94 C6") and "{ 0x40, 0xB6, 0x01, 0x0F, 0x1F, 0x00 }" in wear
      and "C464Write(C464_WEAR + 15, own, (int)sizeof(own))" in wear, "  cmp [rax],ecx / sete sil becomes mov sil,1 / nop dword [rax]")
check(wb[9:15] == bytes.fromhex("8B 8D A8 03 00 00") and wb[21:23] == bytes.fromhex("EB 32"),
      "  after the owner word's read ([rbp+3A8h]), before the jump (no flag read after it)")

mt = body("static void InstallSharedMaint464()")
cand = body("static void MaintCandidates464(SavedRegs* r)")
check("Splice(mem, C464_MAINT + 0x20, 8, MaintCandidates464)" in mt and "(found && g_preIterOn) ? AllocNear(0x200) : 0" in mt,
      "shared maintenance: spliced at the join (8 bytes), only with the iterations hooked")
mb = arr("C464_MAINT_BYTES")
check(mb[0x20:0x28] == bytes.fromhex("C5 F8 29 B5 90 01 00 00") and mb[:2] == bytes.fromhex("31 DB"),
      "  the stolen instruction vmovaps [rbp+190h],xmm6; xor ebx,ebx (no owner) before it")
check(mb[-25:] == bytes.fromhex("48 85 DB 74 0B 8B 47 04 85 C0 78 E7 3B 03 75 E3 8B 47 0C 41 85 45 00 74 DA"),
      "  the loop's owner check on rbx (test rbx,rbx / ... / cmp eax,[rbx] / jne)")
check("v.rbx = (u64)(u32)r->rsi;" in cand and "v.r12 = r->rbx;" in cand and "MaintCandidates(&v);" in cand and "r->rbx = v.r12;" in cand,
      "  MaintCandidates given the depot (esi) and its owner (rbx) where 40425 has them (rbx, r12); an open depot gets rbx 0")
check('PatchImport(g_base, "api-ms-win-crt-environment-l1-1-0.dll", "getenv", (void*)&GetenvHook)' in mt and 'Fx("sharedmaint")' in mt
      and "if (g_replOn) Fx(\"maintload\");" in mt, "  the script's table through getenv; maintload named only with the copy hooked")

gas = body("static void InstallNoGameAutosave464()")
gate = body("static void GameAutosaveGate464(SavedRegs* r)")
gb = arr("C464_GAS_BYTES")
check('GetEnvironmentVariableA("MPFEVER_GAMEAUTOSAVE", v, 3) > 0 && v[0] == \'1\'' in gas and "Splice(mem, at, 7, GameAutosaveGate464)" in gas,
      "game autosave: MPFEVER_GAMEAUTOSAVE=1 kept; the 7-byte test stolen")
check(gb[0x1f:0x26] == bytes.fromhex("48 3B 81 70 0E 00 00") and "u32 at = C464_GAS + 0x1f;" in gas
      and "g_gasCountedOff = *(u32*)(g_base + at + 3);" in gas, "  cmp rax,[rcx+0E70h]: the counter's offset read from it")
check(gb[24:31] == bytes.fromhex("48 69 C0 00 87 93 03"), "  right after the interval in microseconds (imul rax,rax,60000000)")
check("v.rsi = r->rcx;" in gate and "GameAutosaveGate(&v);" in gate, "  the gate given the UI from rcx (rsi on 40425)")

sv = body("static void PatchSaveCleanup464()")
sb = arr("C464_SAVE_BYTES")
check('GetEnvironmentVariableA("MPFEVER_SAVECLEANUP", 0, 0) > 0' in sv and "C464Write(C464_SAVE + 12, nop5, 5)" in sv and sb[12] == 0xE8,
      "save clean-up: MPFEVER_SAVECLEANUP kept; the call (E8) replaced by a 5-byte nop")


def exe_bytes(path):
    data = open(path, "rb").read()
    pe = struct.unpack_from("<I", data, 0x3c)[0]
    stamp = struct.unpack_from("<I", data, pe + 8)[0]
    nsec = struct.unpack_from("<H", data, pe + 6)[0]
    opt = struct.unpack_from("<H", data, pe + 20)[0]
    base = struct.unpack_from("<Q", data, pe + 24 + 24)[0]
    secs = []
    for i in range(nsec):
        o = pe + 24 + opt + 40 * i
        vs, va, rs, ro = struct.unpack_from("<IIII", data, o + 8)
        secs.append((va, max(vs, rs), ro))

    def at(rva, n):
        for va, size, ro in secs:
            if va <= rva < va + size:
                return data[ro + rva - va: ro + rva - va + n]
        return b""
    return stamp, base, at


exe = os.environ.get("MPFEVER_EXE") or os.path.join(ROOT, "..", "TransportFever3.exe")
if os.path.isfile(exe):
    stamp, base, at = exe_bytes(exe)
    if stamp != 0x6b226566:
        print("(the game here is not build 40464, stamp %08x: its bytes are not checked)" % stamp)
    else:
        for c, a in (("C464_GAS", "C464_GAS_BYTES"), ("C464_SAVE", "C464_SAVE_BYTES"), ("C464_WEAR", "C464_WEAR_BYTES"), ("C464_MAINT", "C464_MAINT_BYTES")):
            b = arr(a)
            check(len(b) > 0 and at(const(c), len(b)) == b, "40464: %s's bytes at %#x" % (a, const(c)))
        call = const("C464_SAVE") + 12
        check(call + 5 + struct.unpack("<i", at(call + 1, 4))[0] == 0x1188340, "  the save's call goes to the clean-up (0x1188340)")
        for row in ("C464_AIR", "C464_ANIM"):
            r = sysrow(row)
            check(r is not None, "40464: %s's row" % row)
            if not r:
                continue
            name, vt, upd, added, removed, head = r
            q = lambda k: struct.unpack("<Q", at(vt + 8 * k, 8))[0] - base
            check(q(12) == upd and q(4) == added and q(5) == removed, "  %s: slots 4, 5, 12 hold %#x, %#x, %#x" % (row, added, removed, upd))
            col = struct.unpack("<Q", at(vt - 8, 8))[0] - base
            td = struct.unpack("<I", at(col + 12, 4))[0]
            check(at(td + 16, len(name) + 1) == name.encode() + b"\0", "  %s: its vtable's RTTI name %s" % (row, name))
            check(at(upd, len(arr(head))) == arr(head), "  %s: its update's first bytes" % row)
            raw = struct.pack("<Q", base + upd)
            data = open(exe, "rb").read()
            check(data.count(raw) == 1, "  %s: the update's address once in the file (its vtable's slot)" % row)
else:
    print("(no TransportFever3.exe next to MPFever: the game's bytes are not checked)")

print()
print("FAILED: %d" % len(fails) if fails else "ALL OK")
sys.exit(1 if fails else 0)
