"""The same path (a track's or a walkway's) twice in one build (0.9.20, #724 #563; InstallDupEdgeGuard464 in native/mpfever_native.cpp; MPFEVER_DUPEDGE=0), offline.

OwenWessel's game of 2027-01-01 and CalvinPigeon's of 2026-12-03, both in the module editor: "Duplicate edge detected" in the game's
log, the build applied, then the assertion "Duplicate edges found" (TransportNetworkSystem.cpp:308) on every game. The build is now
made impossible, as for any place where a station cannot go.

Checked:
  - the two functions, compiled as the module's are and run: an answer is made critical once after a duplicate, on the same thread
    only, and no other byte of it is touched;
  - on the game's file (build 40464, Steam's, GOG's and Epic's): the two places, the answer's byte and the instruction that reads it, no jump
    into the replaced bytes, the message's place reached only by a duplicate;
  - the wiring: bytes compared first, the switch, one message to the player in 30 s (run, with lupa).
Run: python tests/test_dupedge0920.py
"""
import ctypes, os, pathlib, re, subprocess, sys, tempfile, threading

ROOT = pathlib.Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "tools"))
import gog464 as g
fails = []


def check(cond, name, got=""):
    print(("ok   " if cond else "FAIL ") + name + (f" ({got})" if got != "" and not cond else ""), flush=True)
    if not cond:
        fails.append(name)


n = (ROOT / "native" / "mpfever_native.cpp").read_text(encoding="utf-8").replace("\r\n", "\n")
i = n.index("static u32 g_dupTls = ")
decide = n[i:n.index("// (the interface's thread, with the mod's control file", i)]
inst = n[n.index("static void InstallDupEdgeGuard464()\n{"):]
inst = inst[:inst.index("\n}\n")]

HARNESS = '#include "win.h"\n' + re.search(r"^struct SavedRegs \{.*?\};\n", n, re.M).group(0) + decide + r'''
extern "C" __declspec(dllexport) void d_init() { g_dupTls = TlsAlloc(); }
extern "C" __declspec(dllexport) void d_seen() { SavedRegs r = {}; DupEdgeSeen464(&r); }
extern "C" __declspec(dllexport) long d_answer(u8* frameEnd) { SavedRegs r = {}; r.rbp = (u64)frameEnd; DupEdgeRefuse464(&r); return g_dupRefused; }
extern "C" int __stdcall DllMain(void*, unsigned, void*) { return 1; }
'''


def build(tmp):
    vswhere = os.path.join(os.environ.get("ProgramFiles(x86)", r"C:\Program Files (x86)"), "Microsoft Visual Studio", "Installer", "vswhere.exe")
    if not os.path.isfile(vswhere):
        return None
    vs = subprocess.run([vswhere, "-latest", "-products", "*", "-requires", "Microsoft.VisualStudio.Component.VC.Tools.x86.x64",
                         "-property", "installationPath"], capture_output=True, text=True).stdout.strip().splitlines()
    if not vs:
        return None
    vc = os.path.join(vs[0], "VC", "Tools", "MSVC", open(os.path.join(vs[0], "VC", "Auxiliary", "Build", "Microsoft.VCToolsVersion.default.txt")).read().strip())
    b = os.path.join(vc, "bin", "Hostx64", "x64")
    open(os.path.join(tmp, "h.cpp"), "w", encoding="utf-8").write(HARNESS)
    run = lambda *a: subprocess.run(a, cwd=tmp, capture_output=True, text=True, errors="replace")
    r = run(os.path.join(b, "lib.exe"), "/nologo", "/def:" + str(ROOT / "native" / "kernel32.def"), "/out:k.lib", "/machine:x64")
    r = run(os.path.join(b, "cl.exe"), "/nologo", "/c", "/WX", "/O2", "/GS-", "/Zl", "/EHs-c-", "/GR-", "/std:c++17", "/I" + str(ROOT / "native"), "h.cpp")
    if r.returncode:
        check(False, "the two functions compile", r.stdout[-400:]); return None
    r = run(os.path.join(b, "link.exe"), "/nologo", "/DLL", "/NODEFAULTLIB", "/ENTRY:DllMain", "/OUT:h.dll", "h.obj", "k.lib")
    if r.returncode:
        check(False, "the two functions link", r.stdout[-400:]); return None
    return ctypes.CDLL(os.path.join(tmp, "h.dll"))


tmp = tempfile.mkdtemp()
dll = build(tmp)
if dll:
    dll.d_answer.argtypes = [ctypes.c_void_p]
    dll.d_init()
    frame = (ctypes.c_ubyte * 0x80)()
    end = ctypes.addressof(frame) + 0x60
    ask = lambda: (dll.d_answer(end), bytes(frame))
    c, f = ask()
    check(c == 0 and not any(f), "no duplicate: the answer is left as it is")
    dll.d_seen(); dll.d_seen()
    c, f = ask()
    check(c == 1 and f[0x30] == 1 and sum(f) == 1, "a duplicate (said twice by one build): critical, nothing else touched", f.hex())
    frame[0x30] = 0
    c, f = ask()
    check(c == 1 and not any(f), "the next build of that thread: as it is")
    dll.d_seen()
    got = []
    th = threading.Thread(target=lambda: got.append(ask())); th.start(); th.join()
    check(got[0][0] == 1 and not any(got[0][1]), "another thread's build, computed meanwhile: as it is")
    check(ask()[0] == 2, "  the thread that saw it still refuses its own")
    ctypes.windll.kernel32.FreeLibrary.argtypes = [ctypes.c_void_p]
    ctypes.windll.kernel32.FreeLibrary(dll._handle)
else:
    print("note Visual Studio's C++ tools not found: the functions' part is skipped")

places, epic = g.load_map("gog")[0], g.load_map("epic")[0]
for store, path, conv, stamp in (("Steam", os.environ.get("MPFEVER_STEAMEXE") or str(ROOT.parent / "TransportFever3.exe"), lambda r: r, g.STEAM_STAMP),
                                 ("GOG", os.environ.get("MPFEVER_GOGEXE") or r"H:\GOG\TPF3\Transport Fever 3\TransportFever3.exe", lambda r: places[r], g.STORES["gog"][0]),
                                 ("Epic", os.environ.get("MPFEVER_EPICEXE") or r"H:\EpicGame\TPF3\TransportFever3\TransportFever3.exe", lambda r: epic[r], g.STORES["epic"][0])):
    pe = g.PE(path) if os.path.isfile(path) else None
    if not pe or pe.stamp != int(stamp, 16):
        print("note %s's executable of 40464 is not here: skipped" % store); continue
    import capstone
    md = capstone.Cs(capstone.CS_ARCH_X86, capstone.CS_MODE_64)
    fn = lambda r: next((a, b) for a, b in pe.f if a <= r < b)
    dis = lambda r: list(md.disasm(pe.at(fn(r)[0], fn(r)[1] - fn(r)[0]), fn(r)[0]))
    seen, step, call, make = conv(0x45f0339), conv(0xf4f72c), conv(0xf4f727), conv(0xf13e10)
    a, b = dis(seen), dis(step)
    at = lambda l, r: next((x for x in l if x.address == r), None)
    x, y = at(a, seen), at(b, step)
    check(x and x.size == 7 and "rip" not in x.op_str and x.op_str == "qword ptr [rbp + 0x208], rdx", store + ": the message's place, 7 bytes that can be moved", x and x.op_str)
    k = b.index(y) if y else 0
    check(y and y.mnemonic + " " + y.op_str == "movzx eax, byte ptr [rbp - 0x30]" and y.size + b[k + 1].size == 8 and "rip" not in b[k + 1].op_str,
          store + ": the step reads its answer's first byte there, 8 bytes that can be moved")
    check(at(b, call) and at(b, call).op_str == hex(make), "  right after the network was made")
    for l, r, z in ((a, seen, 7), (b, step, 8)):
        into = [q for q in l if q.mnemonic[0] == "j" and q.op_str.startswith("0x") and r < int(q.op_str, 16) < r + z]
        check(not into, "  no jump into the replaced bytes at %x" % r, into)
    pre = a[a.index(x) - 1]
    s = re.search(r"\[rip \+ (0x[0-9a-f]+)\]", pre.op_str)
    txt = pe.at(pre.address + pre.size + int(s.group(1), 16), 64).split(b"\0")[0] if s else b""
    back = a[max(0, a.index(x) - 8):a.index(x)]
    check(b"construction_util_connector.cpp" in txt or any(
        b"construction_util_connector.cpp" in pe.at(q.address + q.size + int(re.search(r"\[rip \+ (0x[0-9a-f]+)\]", q.op_str).group(1), 16), 200).split(b"\0")[0]
        for q in a[a.index(x) - 8:a.index(x) + 8] if "[rip + 0x" in q.op_str), "  it is the message of construction_util_connector.cpp", txt)

check(inst.index("B464Is(0x45f032c") < inst.index("TlsAlloc()") < inst.index("Splice(m1, 0xf4f72c, 8, DupEdgeRefuse464)") < inst.index("Splice(m1, 0x45f0339, 7, DupEdgeSeen464)"),
      "the bytes are compared first; the refusal is in place before the watch")
check('"MPFEVER_DUPEDGE"' in inst and "InstallPreviewGuard464();\n        InstallDupEdgeGuard464();" in n, "the switch; installed for every player of 40464, companies or not")
check("static void ReadControl()\n{\n    DupEdgeTell();" in n and "AppendEvent" not in decide, "the event is written by the interface's thread, never by the computation's")

lua = (ROOT / "mod" / "mpfever_1" / "content" / "mpfever_bridge.script.lua").read_text(encoding="utf-8").replace("\r\n", "\n")
check('if line:match("^dupedge %d+") then pcall(G.dupEdgeSay) end' in lua, "the mod hears of it")
try:
    import lupa.lua52 as lupa
    L = lupa.LuaRuntime()
    L.execute("CLOCK, SAID = 0, {}; os = { clock = function() return CLOCK end }; C = { Tf = function(a, b) return b end }; G = { coSay = function(t) SAID[#SAID + 1] = t end }; function log() end")
    k = lua.index("G.dupEdgeSay = function()")
    L.execute(lua[k:lua.index("\nend\n", k) + 5])
    L.execute("for i = 1, 200 do CLOCK = i * 0.1; G.dupEdgeSay() end")
    check(L.eval("#SAID") == 1, "200 previews in 20 s: one line for the player", L.eval("#SAID"))
    L.execute("CLOCK = 31; G.dupEdgeSay()")
    check(L.eval("#SAID") == 2, "  one more after 30 s")
except ImportError:
    print("note lupa is not installed: the message's part is skipped")
print("all ok" if not fails else "FAILED: %d" % len(fails))
sys.exit(1 if fails else 0)
