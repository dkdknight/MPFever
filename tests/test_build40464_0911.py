"""Test: MPFever's native module works on Transport Fever 3's build 40464 (the game update of 2026-12-17, Steam link timestamp
6b226566), the first build made with clang (0.9.11).

The bug: MPFever 0.9.10 found 1 of its 107 signatures on 40464 ("unknown game build, its places not all found by their
signatures: hooks off"): no build held until its step, no Lua hash seed, no game scripts' pool of one worker, no Multiplayer page
in the main menu, no MPFever card in the pause menu. Urban Games builds the game with clang now: other prologues (push rbp, r15...,
then sub rsp), much more inlining (the Command move constructor and the simulation's pre-iteration function exist no more), and
one more command kind before JournalBookAsset (a build is kind 53 instead of 52).

The fix (MPFEVER_CLANG464=0: hooks off on 40464, as in 0.9.10): a row of BUILDS for 6b226566 with the places found again by their
source files and the call graph, the 40464 prologues of Add and Apply, CmdMove (the move made by the module), the iterations hooked
at their call site in RunGameSimLoop (InstallPreIterSite), the Lua seed stored as a constant in lua_newstate, the scripts' pool
test of 40464, lua_load's 40464 prologue, the command kinds as variables (g_kindBuild, g_kindScript).

Without the game: the code. With the game's 40464 executable next to MPFever (the user's PC; not on GitHub's CI), its bytes at
every place are those the module checks before it patches.
Run: python tests/test_build40464_0911.py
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
rep = read("launcher", "Reporter.cs")

row = re.search(r"\{ 0x6b226566, (0x[0-9a-f]+|0), (0x[0-9a-f]+|0), (0x[0-9a-f]+|0), (0x[0-9a-f]+|0), (0x[0-9a-f]+|0), (0x[0-9a-f]+|0), "
                r"(0x[0-9a-f]+|0), (0x[0-9a-f]+|0), (0x[0-9a-f]+|0), (0x[0-9a-f]+|0), (0x[0-9a-f]+|0), UI_SITES_40464,", nat)
check(row is not None, "BUILDS: a row for 40464 (6b226566) with its tool sites")
vals = [int(x, 16) for x in row.groups()] if row else [0] * 11
add, move, dtor, hdtor, apply, swap, sync, preiter, lua, pool, loopret = vals
check(add == 0xebd7f0 and apply == 0xec3010 and loopret == 0x11bf8b, "  Add 0xebd7f0, Apply 0xec3010, Apply's return in the loop 0x11bf8b")
check(move == 0 and dtor == 0xebca70 and hdtor == 0x549edd0, "  no move constructor (CmdMove), Command destructor 0xebca70, handle destructor 0x549edd0")
check(preiter == 0x11bf2c and lua == 0x5431cd0 and pool == 0x1018a39, "  iterations' call site 0x11bf2c, lua_load 0x5431cd0, scripts' pool test 0x1018a39")
sites = re.search(r"static const u32 UI_SITES_40464\[\] = \{(.*?)\};", nat, re.S)
site_list = [int(x, 16) for x in re.findall(r"0x[0-9a-f]+", re.sub(r"//[^\n]*", "", sites.group(1)))] if sites else []
check(len(site_list) == 12, "  12 tool sites (as on 40444): %d" % len(site_list))

sel = nat[nat.index("static bool SelectBuild(u32 stamp)\n{"):]
sel = sel[:sel.index("\n}\n")]
check('GetEnvironmentVariableA("MPFEVER_CLANG464", v, 3) == 1 && v[0] == \'0\'' in sel and "g_clang = true;" in sel,
      "MPFEVER_CLANG464=0: hooks off on 40464")
check("g_kindBuild = 53; g_kindScript = 28;" in sel, "  the command kinds of 40464 (one more kind before JournalBookAsset)")
check("g_n20 = 0;" in sel and "g_playerRva[i] = 0;" in sel and "RVA_ADDENTITY = 0;" in sel,
      "  none of 40420's fixed places is used on 40464")
check(not re.search(r"0x9b8\) [=!]= 52|kind == 52", nat), "no command kind 52 written as a number any more")
check("static void* CmdMove(void* dst, void* src)" in nat and "CmdMove(h->cmd, cmd);" in nat and "RVA_CMD_MOVE))(h->cmd" not in nat,
      "a held command moved by CmdMove (the engine's constructor when it has one)")
check("g_preIterOn = InstallPreIterSite();" in nat, "the iterations hooked at their call site on 40464")
check('stamp == 0x6b226566 ? "40464"' in rep and 'case "6b226566":' in rep, "the report names 40464 (Steam)")
mf = read("launcher", "MainForm.cs")
check('"40444", "40464" };' in mf, "the launcher knows 40464 (no « not adapted » warning in the chat)")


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


def arr(name):
    m = re.search(r"static const u8 " + name + r"\[\] = \{([^}]*)\}", nat)
    return bytes(int(x, 16) for x in re.findall(r"0x([0-9A-Fa-f]{2})", m.group(1))) if m else None


exe = os.environ.get("MPFEVER_EXE") or os.path.join(ROOT, "..", "TransportFever3.exe")
if os.path.isfile(exe):
    stamp, at = exe_bytes(exe)
    if stamp != 0x6b226566:
        print("(the game here is not build 40464, stamp %08x: its bytes are not checked)" % stamp)
    else:
        check(at(add, len(arr("P_ADD_C"))) == arr("P_ADD_C"), "40464: Add's prologue")
        check(at(apply, len(arr("P_APPLY_C"))) == arr("P_APPLY_C"), "40464: Apply's prologue")
        check(at(preiter, 15) == bytes.fromhex("488b40088b900c020000488b4818e8"), "40464: the iterations' call site")
        call = preiter + 19 + struct.unpack("<i", at(preiter + 15, 4))[0]
        check(call == 0x143d070, "  its call goes to ClearPositions (0x143d070)")
        check(at(lua, 16) == bytes.fromhex("564883ec604889ce488b842490000000"), "40464: lua_load's prologue")
        check(at(pool, 17) == bytes.fromhex("83f8077f41c645f700c745e801000000e8"), "40464: the scripts' pool test")
        check(at(0x57406ff, 16) == bytes.fromhex("0fb6cf01d131c1898b200100004889d8"), "40464: the Lua seed's store in lua_newstate")
        check(at(dtor, 6) == bytes.fromhex("56574883ec38"), "40464: the Command destructor")
        check(all(at(s - 5, 1) == b"\xe8" and s - 5 + 5 + struct.unpack("<i", at(s - 4, 4))[0] == add for s in site_list),
              "40464: every tool site returns from a call of Add")
        check(at(loopret - 5, 1) == b"\xe8" and loopret + struct.unpack("<i", at(loopret - 4, 4))[0] == apply,
              "40464: the loop's call of Apply")
else:
    print("(no TransportFever3.exe next to MPFever: the game's bytes are not checked)")

print()
print("FAILED: %d" % len(fails) if fails else "ALL OK")
sys.exit(1 if fails else 0)
