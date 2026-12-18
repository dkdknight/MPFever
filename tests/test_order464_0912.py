"""Test: the two vehicle order fixes work on Transport Fever 3's build 40464 (0.9.12, #631).

The bug: 0.9.11 left two of the order fixes off on build 40464 (made with clang): the vehicles at a line stop (the vector the
boarding loop walks) and the road edges' entries (the persons and vehicles on each road edge, in the order they were appended).
Two different PCs then put vehicles in another order: the first two-PC session on 40464 (#631, separate companies) stayed in sync
23 minutes, then needed 3 resynchronisations in the next 23 minutes, all "simulation drift: vehicles".

The fix: both ported to 40464's code.
- vehicles at stop: SimEntityAtTerminalSystem::Update (0x1099580) has 40425's getter inlined; its vector, found or the static
  empty one, is kept at [rbp+188h] and every path joins at 0x109af81, where it is sorted (MPFEVER_NOSTOPORDER=1: off);
- road entries: EdgeUseManager::Add (0x4507c10) is detoured as on 40425; AddRange is static in 40464 (0x4508350: manager,
  entity, component, {back, front}, from, to), the path read from the vehicle's component record: a splice at 0x450840f keeps
  that record for the detour, which sorts path[from..to] after the call (MPFEVER_NOROADORDER=1: off).

Without the game: the code. With the game's 40464 executable next to MPFever (the user's PC; not on GitHub's CI), every byte
pattern the module compares before it patches matches the game.
Run: python tests/test_order464_0912.py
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

i464 = nat[nat.index("static void InstallOrderFixes464()"):]
i464 = i464[:i464.index("\n}\n")]
road = nat[nat.index("static bool InstallRoadOrder464(u8*& mem)"):]
road = road[:road.index("\n}\n")]

# vehicles at stop
check('{ 5, 0x109af81, 7, 0, FixVehiclesAtStop464, "48 8B B5 28 03 00 00 48 8B 85 18 01 00 00 8B 38" }' in i464,
      "vehicles at stop: a site at the join of the lookup's paths (0x109af81)")
check("SortEntityVector(*(u64*)(r->rbp + 0x188), 5);" in nat, "  it sorts the vector named at [rbp+188h] (counter 5)")
check("if (k == 5) layout = layout && stopOk && GetEnvironmentVariableA(\"MPFEVER_NOSTOPORDER\", 0, 0) == 0;" in i464,
      "  only when the lookup's bytes are 40464's, MPFEVER_NOSTOPORDER=1: off")
check("B464Is(0x109c211, " in i464, "  the boarding loop's read of [rbp+188h] checked")

# road entries
check('b.str(", road entries").str(InstallRoadOrder464(mem) ? " on" : " OFF");' in i464, "road entries: installed on 40464, said in the log")
check("road entries OFF (not ported)" not in nat, "  no « not ported » any more")
check('GetEnvironmentVariableA("MPFEVER_NOROADORDER", 0, 0) > 0) return false;' in road, "  MPFEVER_NOROADORDER=1: off")
check("SpliceSplit(mem, RNG + 0xbf, 8, 0, KeepRoadRecord464)" in road and "TlsSetValue(g_roadTls, (void*)r->r13);" in nat,
      "  AddRange's component record (r13) kept by a splice")
check("DetourWhole(mem, ADD, proAdd, (int)sizeof(proAdd), (void*)RoadAdd)" in road
      and "DetourWhole(mem, RNG, proRng, (int)sizeof(proRng), (void*)RoadAddRange464)" in road, "  Add and AddRange detoured whole")
check(road.index("SpliceSplit(mem, RNG + 0xbf") < road.index("DetourWhole(mem, ADD"), "  the splice before the detours")
rr = nat[nat.index("static u64 RoadAddRange464("):]
rr = rr[:rr.index("\n}\n")]
check("i32 from = (i32)(u32)a5, to = (i32)(u32)a6;" in rr and "(pe - pb) % 12" in rr and "RoadSortEdge(data, pb + (u64)i * 12);" in rr,
      "  path[from..to] (12-byte EdgeIds, from and to the 5th and 6th arguments) sorted after the call")
check("u64 data = *(u64*)(a1 + 0x18)" in rr, "  the manager's data read after the call (Add and AddRange copy it when it is shared)")
check("TlsSetValue(g_roadTls, 0);" in rr, "  the kept record cleared before and after the call")

# every byte pattern the two fixes compare
pats = []
for m in re.finditer(r'B464Is\((0x[0-9a-f]+|ADD|RNG)(?: \+ (0x[0-9a-f]+))?, "([0-9A-F? ]+)"\)', road + "\n" + i464):
    base = {"ADD": 0x4507c10, "RNG": 0x4508350}.get(m.group(1)) or int(m.group(1), 16)
    pats.append((base + (int(m.group(2), 16) if m.group(2) else 0), m.group(3)))
for m in re.finditer(r'\{ 5, (0x[0-9a-f]+), \d+, \d+, FixVehiclesAtStop464, "([0-9A-F? ]+)" \}', i464):
    pats.append((int(m.group(1), 16), m.group(2)))
calls = [(0x4508350 + 0x1d9, 0x450de10), (0x1021547, 0x4508350), (0x109aeee, 0xbe8190)]
check(len(pats) >= 18, "the patterns found in the code: %d" % len(pats))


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
        bad = []
        for rva, sig in pats:
            toks = sig.split()
            got = at(rva, len(toks))
            if len(got) != len(toks) or any(t != "??" and int(t, 16) != got[k] for k, t in enumerate(toks)):
                bad.append(hex(rva))
        check(not bad, "40464: every pattern matches the game (%d), differing: %s" % (len(pats), bad))
        cb = [hex(s) for s, t in calls if not (at(s, 1) == b"\xe8" and s + 5 + struct.unpack("<i", at(s + 1, 4))[0] == t)]
        check(not cb, "40464: the calls checked go where expected, differing: %s" % cb)
else:
    print("(no TransportFever3.exe next to MPFever: the game's bytes are not checked)")

print()
print("FAILED: %d" % len(fails) if fails else "ALL OK")
sys.exit(1 if fails else 0)
