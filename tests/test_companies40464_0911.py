"""Test: separate companies on Transport Fever 3's build 40464 (clang, 0.9.11): the game-state copy is hooked and the simulation's
readings of the local-player word (game state +0x20C) are redirected again, as on 40420 to 40444.

The bug: 0.9.11's first port of 40464 hooked Add, Apply and the iterations, but not GameState::Replicate nor one reading of the
word (sites20c.h and the site20c signatures are 40420's code, none matches clang's). The module still wrote this machine's
company into both game states' word (ApplyLocalPlayer runs at every iteration and command), so in a session of separate
companies every game's simulation read its own company there (DataLogger's statistics, the game state's save, getPlayer on the
simulation's thread, ...): games playing other companies simulate differently, and the interface's features of separate
companies (tools' company, HUD...) had no g_layout.

The fix: InstallCompanies464, in the [A1] slot of Init: Replicate (0x176b60, clang's prologue P_REPL_C) hooked, the loop's call
checked (return 0x11bdd2); a table of 40464's readings (native/sites20c_464.h, each one found again from 40444's, bytes read from
the executable by a script) given to HookWordReads; three readings clang compiled in forms its stub cannot redo (a cmp, a mov into
r10, getPlayer's inline lua_pushinteger "vcvtsi2sd xmm0,xmm0,[rax+20Ch]") hooked by HookWordSpecial464 with stubs of their own;
g_layout only when Replicate and every reading of the simulation are hooked. In ReplDetour, on 40464, the others' positions are
emptied before the copy only with the account clear of 0.8.6, and the families are compared only once InstallFamSync ran (both
ported apart). Switches: MPFEVER_WORD464=0 (no reading hooked), MPFEVER_WORDX464=0 (the three of other forms left alone).

Without the game: the code and the table. With the game's 40464 executable (MPFEVER_EXE, or next to MPFever): every place's bytes.
Run: python tests/test_companies40464_0911.py
"""
import os, re, struct, sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(HERE, "..")
fails = []


def check(cond, name):
    print(("ok   " if cond else "FAIL ") + name)
    if not cond:
        fails.append(name)


def read(*p):
    return open(os.path.join(ROOT, *p), encoding="utf-8-sig").read().replace("\r\n", "\n")


nat = read("native", "mpfever_native.cpp")
tab = read("native", "sites20c_464.h")

# the table
S20_CMP, S20_RX, S20_XMM = 0x10, 0x20, 0x30
names = {"S20_CMP": S20_CMP, "S20_RX": S20_RX, "S20_XMM": S20_XMM}
rows = []
for m in re.finditer(r"\{ (0x[0-9a-f]+), (\d), \{ ([^}]*) \}, ([^,]+), (\d+), (\d+), (\d) \}", tab):
    dst = m.group(4).strip()
    if "|" in dst:
        a, b = [x.strip() for x in dst.split("|")]
        dst = names[a] | int(b)
    else:
        dst = int(dst)
    rows.append((int(m.group(1), 16), int(m.group(2)), bytes(int(x, 16) for x in re.findall(r"0x([0-9a-f]{2})", m.group(3))),
                 dst, int(m.group(5)), int(m.group(6)), int(m.group(7))))
check(len(rows) == 47, "sites20c_464.h: 47 readings (%d)" % len(rows))
check(len(rows) <= 64, "  at most 64 (g_siteCount, g_siteRule)")
check(len({r[0] for r in rows}) == len(rows), "  each place once")
ok = True
for rva, ln, by, dst, base, rule, sim in rows:
    good = 6 <= ln <= 8 and len(by) == ln and by[-4:] == b"\x0c\x02\x00\x00" and rule in (0, 4, 20) and base < 16 and base != 4
    if dst < 16:
        good = good and dst not in (10, 11) and base not in (10, 11)        # (r10 and r11 are the stub's)
        good = good and (by[-6] in (0x8B, 0x63) or (ln == 8 and by[-7] == 0x8B and by[-5] == 0x24))
    if not good:
        ok = False
        print("   bad line", hex(rva))
check(ok, "  every line: a 32-bit reading of [base+20Ch], 6 to 8 bytes, a rule, no rsp, no r10/r11 for HookWordReads")
special = [r for r in rows if r[3] >= 16]
check(sorted((r[0], r[3]) for r in special) == [(0x5cd1c, S20_CMP | 2), (0x16e7fc, S20_RX | 10), (0x4488ab9, S20_XMM | 0)],
      "  three readings of other forms: DataLogger's cmp, the mov into r10, getPlayer's vcvtsi2sd")
by_rva = {r[0]: r for r in rows}
check(by_rva.get(0x177b83, (0,) * 7)[5] == 0, "  Replicate's own copy of the word only counted (rule 0)")
ui20 = sorted(r[0] for r in rows if r[5] == 20)
check(ui20 == [0x718e3d, 0x718f9b, 0x7330fa, 0x73544f, 0x8e42f2, 0x8f5ee3, 0x94618c, 0xa865c4, 0xc8686d, 0x4cc5409],
      "  the interface objects' readings of 40444 (rule 20): tools, CGameUI, HUD icons, asset manipulator, owner check, tools' factory")
sims = sorted(r[0] for r in rows if r[6])
check(sims == sorted([0x177b83, 0x18bea0, 0x1ea037, 0x404f58, 0x405348, 0x40567a, 0xc8af59, 0x44ac6f4, 0x44b3884, 0x5cd1c, 0x16e7fc, 0x4488ab9]),
      "  the twelve readings the simulation made in the players' 40425/40444 logs marked sim")
for p in (0x4488ab9, 0x44ac6f4, 0x94618c, 0xc8686d, 0x44dd654):
    check(p in by_rva, "  PatchPlayerReads' reading %#x in the table" % p)

# the code
check('#include "sites20c_464.h"' in nat, "the table included")
check("static const u8 P_REPL_C[] = { 0x55, 0x41, 0x57, 0x41, 0x56, 0x41, 0x55, 0x41, 0x54, 0x56, 0x57, 0x53, 0x48, 0x81, 0xEC, 0xA8, 0x00, 0x00, 0x00 };" in nat,
      "Replicate's 40464 prologue (19 bytes, none RIP-relative)")
check("RVA_REPL_464 = 0x176b60, RVA_REPL_LOOP_464 = 0x11bdd2;" in nat, "  Replicate 0x176b60, the loop's call returns to 0x11bdd2")
slot = nat[nat.index("// [A1] separate companies"):nat.index("// (end of A1)")]
check("InstallCompanies464();" in slot, "InstallCompanies464 in the [A1] slot of Init")
inst = nat[nat.index("static void InstallCompanies464()"):]
inst = inst[:inst.index("\n}\n")]
check("call[0] == 0xE8" in inst and "InstallDetour(RVA_REPL_464, P_REPL_C" in inst, "  the loop's call checked before Replicate is hooked")
check('"MPFEVER_WORD464"' in inst and "if (!g_replOn)" in inst, "  MPFEVER_WORD464=0, and no reading without the copy")
check(inst.index("g_layout = true;") < inst.index("HookWordReads();") < inst.index("HookWordSpecial464();") < inst.index("g_layout = simDone == simAll;"),
      "  g_layout for HookWordReads, then only when every reading of the simulation is hooked")
hw = nat[nat.index("static void HookWordReads()"):]
hw = hw[:hw.index("\n}\n")]
check("if (s.dst >= 16) continue;" in hw, "HookWordReads leaves the other forms to HookWordSpecial464")
sp = nat[nat.index("static int HookWordSpecial464()"):]
sp = sp[:sp.index("\n}\n")]
check('"MPFEVER_WORDX464"' in sp and "!Word464Shape(s) || memcmp(site, s.bytes, s.len) != 0" in sp,
      "HookWordSpecial464: its switch, each line's shape and bytes checked before it patches")
check("0x9C, 0x41, 0x52, 0x41, 0x53, 0x48, 0x8D, 0x64, 0x24, 0xF8" in sp and "0x48, 0x8D, 0x64, 0x24, 0x20" in sp and "0x48, 0x8D, 0x64, 0x24, 0x18, 0x9D" in sp,
      "  its stub: pushfq, r10, r11 and the value's slot; the cmp drops them all, the others restore the flags")
rd = nat[nat.index('extern "C" u64 ReplDetour('):]
rd = rd[:rd.index("\n}\n")]
check("(!g_clang || g_clearSame == 1)" in rd, "ReplDetour on 40464: the positions emptied before the copy only with the account clear (#150)")
check("(!g_clang || g_famSync >= 0)" in rd, "ReplDetour on 40464: the families compared only once InstallFamSync ran")


def exe_bytes(path):
    data = open(path, "rb").read()
    pe = struct.unpack_from("<I", data, 0x3c)[0]
    stamp = struct.unpack_from("<I", data, pe + 8)[0]
    nsec = struct.unpack_from("<H", data, pe + 6)[0]
    opt = struct.unpack_from("<H", data, pe + 20)[0]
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
    return stamp, at


exe = os.environ.get("MPFEVER_EXE") or os.path.join(ROOT, "..", "TransportFever3.exe")
if os.path.isfile(exe):
    stamp, at = exe_bytes(exe)
    if stamp != 0x6b226566:
        print("(the game here is not build 40464, stamp %08x: its bytes are not checked)" % stamp)
    else:
        check(at(0x176b60, 19) == bytes.fromhex("554157415641554154565753" "4881eca8000000"), "40464: Replicate's prologue")
        for site in (0x11bdcd, 0x112693):
            check(at(site, 1) == b"\xe8" and site + 5 + struct.unpack("<i", at(site + 1, 4))[0] == 0x176b60,
                  "40464: a call of Replicate at %#x" % site)
        check(at(0x177b77, 24) == bytes.fromhex("8b8708020000" "898608020000" "8b870c020000" "89860c020000"),
              "40464: Replicate copies +0x208 and +0x20c (this = source in rdi, destination in rsi)")
        check(at(0x16ef48, 11) == bytes.fromhex("48c78608020000ffffffff"), "40464: the game state's constructor writes -1 at +0x208 and +0x20c")
        check(at(0x11bf30, 10) == bytes.fromhex("8b900c020000488b4818"), "40464: the iterations read +0x20c and the world at +0x18")
        bad = [hex(r[0]) for r in rows if at(r[0], r[1]) != r[2]]
        check(not bad, "40464: the bytes of every reading of the table %s" % (bad or ""))
else:
    print("(no TransportFever3.exe next to MPFever: the game's bytes are not checked)")

print()
print("FAILED: %d" % len(fails) if fails else "ALL OK")
sys.exit(1 if fails else 0)
