"""GOG's build 40464 (0.9.20, found on #723; tools/gog464.py, native/gog464_map.txt, MPFEVER_GOG464=0), offline.

GOG's executable of the game's update of 2026-12-17 has another stamp (6b226695) than Steam's (6b226566) and its code lies elsewhere:
an unknown build to the native module of 0.9.11 to 0.9.19, every hook off and no Multiplayer card in the main menu. The module is now
compiled a second time with GOG's places and hands itself over to that copy.

Checked:
  - the map knows every place of the module as it is today (a place added without running gog464.py --make again: this fails);
  - the twin: only numbers, byte patterns and the lines at its head differ from the module; its stamps are GOG's; the names the
    linker shares are its own, its types and templates among them (else its functions would work on the first copy's variables);
  - the hand-over, the switch, the log and the relay that follow it;
  - with both executables of 40464 at hand (MPFEVER_GOGEXE, or the usual folders): each signature of the module found at GOG's place;
  - with the built objects at hand: no name in common but constants.
Run: python tests/test_gog464_0920.py
"""
import glob, os, pathlib, re, subprocess, sys, tempfile

ROOT = pathlib.Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "tools"))
import gog464 as g
fails = []


def check(cond, name, got=""):
    print(("ok   " if cond else "FAIL ") + name + (f" ({got})" if got != "" and not cond else ""), flush=True)
    if not cond:
        fails.append(name)


src = g.source()
places, none, by = g.load_map()
new = [hex(x) for x in g.numbers(src) if g.LOW <= x < g.HIGH and x not in places and x not in none]
check(not new, "every place of the module is in native/gog464_map.txt (if not: python tools/gog464.py --make, see its text)", new)
check(len(places) > 350 and sum(1 for a, b in places.items() if a != b) > 70, "a map of the whole module", len(places))
moved = sorted((a, b) for a, b in places.items() if 0x24d0000 < a < 0x5000000)
check(moved and all(b - a == -144 for a, b in moved), "the places of one part of the code moved by one distance")

with tempfile.TemporaryDirectory() as tmp:
    out = os.path.join(tmp, "twin.cpp")
    g.twin(out)
    t = open(out, encoding="utf-8").read()
head, body = t[:t.index("// MPFever native companion")], t[t.index("// MPFever native companion"):]
norm = lambda s: re.sub(r"\s+", "", re.sub(r"\b0x[0-9a-fA-F]+u?\b", "N", g.SIG.sub("SIG", s)))
check(norm(body) == norm(src), "the twin is the module, numbers and signatures apart")
check("0x6b226566" not in g.no_comments(body) and g.no_comments(body).count("0x6b226695") >= 4, "its build is GOG's, for every table chosen by the stamp")
for n in ("DllMain", "MpfLogText", "MpfSessionPath", "MpfProxyFailed", "Buf", "CreateFileWHide"):
    check("#define %s Gog464_%s\n" % (n, n) in head, "  its own " + n)
check("#define MPF_TWIN 1" in head and not re.search(r"#define (memcpy|memset|memcmp|MpfSteamEnter) ", head), "  not what the other parts give it")

n = (ROOT / "native" / "mpfever_native.cpp").read_text(encoding="utf-8").replace("\r\n", "\n")
m = n[n.index('extern "C" BOOL WINAPI DllMain(HMODULE inst, DWORD reason, void* reserved)\n{'):]
check(m.index("g_twin = IsGog464();") < m.index("return Gog464_DllMain(inst, reason, reserved);") < m.index("DisableThreadLibraryCalls"), "DllMain hands over before it does anything")
check('"MPFEVER_GOG464"' in n and n.count("if (g_twin) {") == 2 and "if (TwinProxyFailed(what, err)) return;" in n, "the switch; the log, the session folder and the relay's message follow")
b = (ROOT / "native" / "build.bat").read_text(encoding="utf-8")
check("gog464.py out\\mpfever_gog464.cpp ||" in b and "out\\mpfever_gog464.obj out\\winhttp_proxy.obj" in b, "build.bat makes, compiles and links the twin")

common = ROOT.parent.parent if ROOT.parent.name == "Transport Fever 3" else None
S = os.environ.get("MPFEVER_STEAMEXE") or str(ROOT.parent / "TransportFever3.exe")
G = os.environ.get("MPFEVER_GOGEXE") or r"H:\GOG\TPF3\Transport Fever 3\TransportFever3.exe"
s_, g_ = (g.PE(p) if os.path.isfile(p) else None for p in (S, G))
if s_ and g_ and s_.stamp == int(g.STEAM_STAMP, 16) and g_.stamp == int(g.GOG_STAMP, 16):
    fit = lambda pe, r, b: len(pe.at(r, len(b))) == len(b) and all(x is None or x == y for x, y in zip(b, pe.at(r, len(b))))
    seen = bad = 0
    for txt, pat in g.patterns(src).items():
        twin = by.get(txt, txt).split()
        tp = [None if x == "??" else int(x, 16) for x in twin]
        for a, c in places.items():
            for k in range(0, 65):
                if fit(s_, a + k, pat):
                    seen += 1
                    if not fit(g_, c + k, tp):
                        bad += 1
                        print("     %x+%x -> %x: %s" % (a, k, c, txt[:60]))
    check(seen > 150 and bad == 0, "both executables: each signature found at Steam's place is found at GOG's", "%d of %d not" % (bad, seen))
    print("     %d signatures compared" % seen)
else:
    print("note the two executables of build 40464 are not both here: their part is skipped")

objs = [ROOT / "native" / "out" / ("mpfever_%s.obj" % x) for x in ("native", "gog464")]
db = sorted(glob.glob(r"C:\Program Files*\Microsoft Visual Studio\*\*\VC\Tools\MSVC\*\bin\Hostx64\x64\dumpbin.exe"))
if db and all(o.exists() for o in objs):
    def names(o):
        r = subprocess.run([db[-1], "-symbols", str(o)], capture_output=True, text=True, errors="replace").stdout
        return {l.split("| ", 1)[1].split()[0] for l in r.splitlines() if " External " in l and "UNDEF" not in l}
    both = {x for x in names(objs[0]) & names(objs[1]) if not x.startswith(("??_C@", "__real@", "__xmm@", "__ymm@"))}
    check(not both, "the built objects share no function and no variable", sorted(both)[:5])
else:
    print("note no built objects or no dumpbin: the names' part is skipped")
print("all ok" if not fails else "FAILED: %d" % len(fails))
sys.exit(1 if fails else 0)
