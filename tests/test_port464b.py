"""Build 40464 (clang, 0.9.11): the native module's determinism fixes found again in 40464 (native/mpfever_native.cpp, group [B]:
fresh ids, the order fixes, the seeds from the step count, the animals in one piece, the account clear; the industries' demand
history is gone in 40464, the decision flags stay off). Offline:
  - the 40464 functions are called in Init's [B] slot, on clang only (the order fixes before the fresh ids: the applying state's
    thread slot); the 40425/40444 path still calls the old ones;
  - each feature keeps its switch and its Fx name (the fixes list the players compare);
  - the 40464 decisions read clang's registers: AddEntity's queue size in rax (its load before the hook, its test after it, see
    SpliceSplit), the caller's return 0x98 above rsp, the copy's engine at [rbp+0D0h] and its record in r12;
  - every stretch of the game's code a patch relies on (B464Is, B464Call, the order fixes' sites, the seeds' reads, B464Type) is
    compared byte for byte with the installed TransportFever3.exe when it is build 40464 (stamp 6b226566; another build or no
    game: said, not compared).
Run: python tests/test_port464b.py
"""
import pathlib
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


# ---- Init: the [B] slot (clang only), the old path untouched
slot = src[src.index("// [B] determinism"):src.index("// (end of B)")]
calls = re.findall(r"(\w+)\(\);", slot)
check("[B]: the 40464 functions called, the order fixes before the fresh ids",
      calls == ["FindEntityFns464", "InstallOrderFixes464", "InstallIndustryDemand464", "InstallDecisionSync464", "InstallFreshIds464",
                "InstallFamSync", "InstallClearSame464"])
init = src[src.index("    if (g_clang) {\n        { Buf c; c.str(\"40464 (clang)"):]
old = init[init.index("    else {\n"):init.index("    // (0.8.16) the list of the fixes in place")]
check("the 40425/40444 path still calls the old functions",
      all(f"{n}();" in old for n in ("InstallOrderFixes", "InstallIndustryDemand", "InstallDecisionSync", "InstallFreshIds", "InstallFamSync")))
check("the 40425/40444 path still finds ClearPositions from the pre-iteration jump", "if (g_clearPos) InstallClearSame();" in src)

# ---- fresh ids
fa = body("static void FreshAdd464(SavedRegs* r)")
check("FreshAdd464: the queue's size in rax (read as 0 for a command's entity, a vehicle bought, a copy's fresh one)",
      fa.count("r->rax = 0;") == 3 and "r->r8" not in fa)
check("FreshAdd464: the caller's return 0x98 above rsp (eight pushes and sub rsp,58h), the buy chain above it",
      fa.count("OrigRsp(r) + 0x98") == 1 and "*(u64*)(sp + 0x98)" in fa and "BuyChain(sp + 0xa0)" in fa)
check("FreshAdd464: on the applying state's engine only (rdi)", "*(u64*)(gs + 0x18) != r->rdi" in fa)
fr = body("static void FreshReplay464(SavedRegs* r)")
check("FreshReplay464: the copy's engine at [rbp+0D0h], the record's id at r12+4", "*(const u8**)(r->rbp + 0xd0)" in fr and "*(i32*)(r->r12 + 4)" in fr)
fi = body("static void InstallFreshIds464()")
check("fresh ids: MPFEVER_FRESHIDS=0 and MPFEVER_FRESHBUY=0 kept", 'GetEnvironmentVariableA("MPFEVER_FRESHIDS"' in fi and 'GetEnvironmentVariableA("MPFEVER_FRESHBUY"' in fi)
check("fresh ids: the replay hooked first, then AddEntity's test (load before, test after)",
      0 < fi.index("Splice(mem, REP, 11, FreshReplay464)") < fi.index("SpliceSplit(mem, AT, 10, 7, FreshAdd464)"))
check("fresh ids: the same Fx name", 'Fx("freshids");' in fi)
check("fresh ids: the commands' returns (CustomEntityCreate, LineCreate) and the buy chain's",
      "g_freshSite[0] = 0xec4049; g_freshSite[1] = 0xec9108;" in fi and "g_buySite[0] = 0x46e2cc1; g_buySite[1] = 0xecd66d; g_buySite[2] = 0xec314e;" in fi)
sp = body("static bool SpliceSplit(u8*& mem, u32 rva, int steal, int pre, SpliceFn fn)")
check("SpliceSplit: the first stolen bytes before the saved registers, the rest after them",
      sp.index("a.bn(site, pre);") < sp.index("a.b(0x9C);") < sp.index("a.bn(site + pre, steal - pre);"))

# ---- order fixes
of = body("static void InstallOrderFixes464()")
for env in ("MPFEVER_NOORDER", "MPFEVER_NOTICKEPOCH", "MPFEVER_NOFREEMIN", "MPFEVER_NOTOWNFIELD", "MPFEVER_NOANIMALSERIAL", "MPFEVER_FAILID"):
    check(f"order fixes: {env} kept", f'"{env}"' in of)
check("order fixes: the same Fx names as 40425 (ORDER_FIXES)", "if (ok) Fx(ORDER_FIXES[k].name);" in of)
check("order fixes: the mod's native_state.txt written (tick epochs, failid)", 'WriteSessionFile("native_state.txt"' in of)
check("animals in one piece: the inline pool's 81h set to 7FFFFFFFh", "(u8*)(g_base + 0xfebda2)" in of and "*(u32*)imm = 0x7FFFFFFFu;" in of)
tf = body("static void FixTickEpoch464(SavedRegs* r)")
check("tick epochs: the record [rbp+1B8h] and the engine [rbp+1C0h] given to FixTickEpoch", "c.rdi = *(u64*)(r->rbp + 0x1b8);" in tf and "c.rsi = *(u64*)(r->rbp + 0x1c0);" in tf)
cs = body("static void InstallClearSame464()")
check("account clear: MPFEVER_CLEARSAME=0 kept, the same Fx name", '"MPFEVER_CLEARSAME"' in cs and 'Fx("clearsame")' in cs)
check("account clear: the component in rsi on 40464", "c.rax = r->rsi;" in body("static void ClearPosSeen464(SavedRegs* r)"))
check("industry demand: no Fx on 40464 (nothing patched)", "Fx(" not in body("static void InstallIndustryDemand464()"))
check("decision flags: no Fx on 40464 (not ported)", "Fx(" not in body("static void InstallDecisionSync464()"))


# ---- the expected bytes: each check evaluated with the constants of its function
def consts_of(fn_body):
    k = {}
    for m in re.finditer(r"const u32 ([A-Z]\w*) = ([^;]+);", fn_body):
        for part in m.group(0)[len("const u32 "):-1].split(","):
            n, e = part.split("=")
            k[n.strip()] = eval(re.sub(r"\b([A-Z]\w*)\b", lambda x: str(k.get(x.group(1), x.group(1))), e.strip()))
    return k


def ev(expr, k):
    expr = re.sub(r"\b([A-Z]\w*)\b", lambda x: str(k[x.group(1)]) if x.group(1) in k else x.group(1), expr.strip())
    return eval(expr) if re.fullmatch(r"[0-9a-fx +\-]+", expr) else None


expects = []          # (rva, tokens)
calls464 = []         # (rva, target)
types464 = []         # (lea rva, name)
known = {"RVA_APPLY": 0xec3010}
for m in re.finditer(r"\nstatic [^\n]*\b(\w+464\w*|B464\w+)\([^)]*\)\n\{\n", src):
    fn = src[m.start():]
    fn = fn[:fn.index("\n}\n")]
    k = dict(known)
    k.update(consts_of(fn))
    for c in re.finditer(r'B464Is\(([^,"]+),\s*"([0-9A-F? ]+)"\)', fn):
        a = ev(c.group(1), k)
        if a is not None:
            expects.append((a, c.group(2).split()))
    for c in re.finditer(r"B464Call\(([^,()]+),\s*([^()]+?)\)", fn):
        a, t = ev(c.group(1), k), ev(c.group(2), k)
        if a is not None and t is not None:
            calls464.append((a, t))
    for c in re.finditer(r'\{\s*\d+,\s*(0x[0-9a-f]+),\s*\d+,\s*\d+,\s*\w+,\s*"([0-9A-F? ]+)"\s*\}', fn):
        expects.append((int(c.group(1), 16), c.group(2).split()))
    for c in re.finditer(r"B464Type\((0x[0-9a-f]+),\s*GT\)", fn):
        types464.append((int(c.group(1), 16), b".?AUGameTime@component@ecs@@"))
seeds = re.findall(r"\{\s*(0x[0-9a-f]+),\s*(0x[0-9a-f]+),\s*(0x[0-9a-f]+)\s*\},\s*//", body("static void InstallOrderFixes464()"))
check("the bytes of 40464 the [B] code relies on are listed (B464Is, B464Call, the sites, the seeds)",
      len(expects) >= 45 and len(calls464) >= 15 and len(seeds) == 7)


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
    return bytes(img), struct.unpack_from("<I", raw, e + 8)[0]


exe = find_exe()
if exe is None:
    print("(TransportFever3.exe not found above the repository: the bytes are not compared here)")
else:
    img, stamp = map_image(exe.read_bytes())
    if stamp != 0x6b226566:
        print(f"(TransportFever3.exe is build {stamp:#x}, not 40464: the bytes are not compared here)")
    else:
        bad = [hex(a) for a, toks in expects if not all(t == "??" or img[a + i] == int(t, 16) for i, t in enumerate(toks))]
        check(f"TransportFever3.exe (40464): the {len(expects)} stretches of code expected ({', '.join(bad) or 'all alike'})", not bad)
        badc = [hex(a) for a, t in calls464 if img[a] not in (0xE8, 0xE9) or a + 5 + struct.unpack_from("<i", img, a + 1)[0] != t]
        check(f"TransportFever3.exe (40464): the {len(calls464)} calls expected ({', '.join(badc) or 'all alike'})", not badc)

        def lea_name(at):
            t = at + 7 + struct.unpack_from("<i", img, at + 3)[0]
            return img[t + 16:t + 80].split(b"\0")[0]
        check("GameTime's type at the updateCount getter's lea (0x344394)", all(lea_name(a) == n for a, n in types464))
        sb = []
        for lea, rd, modrm in seeds:
            lea, rd, modrm = int(lea, 16), int(rd, 16), int(modrm, 16)
            if lea_name(lea) != b".?AUGameTime@component@ecs@@" or img[rd] != 0x8B or img[rd + 1] != modrm or img[rd + 2] != 0x3C or not 0 < rd - lea < 0x100:
                sb.append(hex(rd))
        check(f"the 7 inline reads of GameTime.tickCount, each after its GameTime lookup ({', '.join(sb) or 'all alike'})", not sb)
        check("AddEntity (0x4ff0640): ecs::Engine::AddEntity's assert name in the image",
              b"ecs::Engine::AddEntity\0" in img)

print(f"\n{len(fails)} failure(s)" if fails else "\nall passed")
sys.exit(1 if fails else 0)
