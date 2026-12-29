"""The sandbox mode's town tools in a session (0.9.14, #694 #664; native/sandbox_town.h, the wiring in native/mpfever_native.cpp,
G.sbTown in the bridge; switch MPFEVER_SANDBOXTOWN=0), offline.

The game's sandbox mode (the mod urbangames_sandbox_1) gives every game the map editor's town builder and its "remove a town".
They are tools of the game's own code: their TownCreate / TownDestroy command goes into the command list of the game of the player
who clicks, never through a script's api.cmd.sendCommand, so the mod sent nothing and the town existed on one game only.
  - #694 (Lang, the host, build 40464): his drift ring holds "61243 c34 loop -" and "61287 c35 loop -" (a town created, then
    one removed); the other game's ring has neither. His next street, laid where the removed town stood, collided on the other
    game with that town's streets, still there: that game's replay stopped on street_util::CreateShapes;
  - #664: a town removed with the same tool on the host's game only, whose game stopped.
Now the native module tells each TownCreate / TownDestroy its simulation loop applies from the command list ("sbtown create|destroy
<kind> <n>" in native_events.log), and the mod's script leaves out the ones it gave to the engine itself (an action of a pause),
tells the players and asks for a resynchronisation at once.

Checked here:
  - the table of kinds per game build and its check against the two kinds the module reads itself (sandbox_town.h built with
    MSVC into a small DLL, as native/build.bat builds the module, and driven through ctypes): 34/35 on 40464, 33/34 on the
    builds before, nothing on a build without a table or taken for another one;
  - with the game installed next to the repository: the order of the game's own list of commands (api/tealdef/api/cmd.d.tl)
    between ScriptingSendEvent, TownCreate, TownDestroy and WorldBuildProposal, the distances the table relies on;
  - the module's wiring: only the loop's commands, told before the command is applied, the command applied as before, the
    switch, the line of a build without a table, said once at the start;
  - the mod's half (the bridge's own functions run with lupa): a tool's command on the host's game and on a player's (the log,
    the chat in English and French, the other games told, the request with a name of its own each time, sent again until a
    resynchronisation starts), an action of a pause MPFever gave itself (never taken for a tool, once per command, not for
    long), no session, during a resynchronisation (the world before, the session's save loaded already), the switch;
  - the wiring in the bridge: the event read before the held builds' lines, the paused executor's mark, the running games'
    actions left to the simulation's script.
Needs Visual Studio's C++ tools for the first part (left out with a note without them) and lupa for the fourth.
Run: python tests/test_sandboxtown0914.py
"""
import ctypes
import os
import pathlib
import re
import subprocess
import sys
import tempfile

ROOT = pathlib.Path(__file__).resolve().parent.parent
NATIVE = ROOT / "native"
BRIDGE = ROOT / "mod" / "mpfever_1" / "content" / "mpfever_bridge.script.lua"
fails = []

S40408, S40420, S40425, S40444, S40464 = 0x6ab69fe5, 0x6ac50427, 0x6ad9ce10, 0x6af6fd97, 0x6b226566


def check(cond, name, got=""):
    print(("ok   " if cond else "FAIL ") + name + (f" ({got})" if got != "" and not cond else ""), flush=True)
    if not cond:
        fails.append(name)
    return cond


# ---------------------------------------------------------------- 1. the table of kinds
HARNESS = r'''
#include "win.h"
#include "sandbox_town.h"
extern "C" __declspec(dllexport) long sb_known(u32 stamp) { SbTownKinds k; return SbTownKindsOf(stamp, &k) ? 1 : 0; }
extern "C" __declspec(dllexport) long sb_create(u32 stamp) { SbTownKinds k; k.create = 77; k.destroy = 78; SbTownKindsOf(stamp, &k); return (long)k.create; }
extern "C" __declspec(dllexport) long sb_destroy(u32 stamp) { SbTownKinds k; k.create = 77; k.destroy = 78; SbTownKindsOf(stamp, &k); return (long)k.destroy; }
extern "C" __declspec(dllexport) long sb_fits(u32 stamp, u32 kindScript, u32 kindBuild) { SbTownKinds k; SbTownKindsOf(stamp, &k); return SbTownFits(&k, kindScript, kindBuild) ? 1 : 0; }
extern "C" __declspec(dllexport) long sb_what(u32 stamp, u32 kind) { SbTownKinds k; SbTownKindsOf(stamp, &k); return (long)SbTownWhat(&k, kind); }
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


def build(tmp):
    found = msvc_env()
    if found is None:
        print("note Visual Studio's C++ tools not found (vswhere): the table's part is left out")
        return None
    bin_, env = found
    (tmp / "harness.cpp").write_text(HARNESS, encoding="utf-8")
    steps = [
        [str(bin_ / "lib.exe"), "/nologo", "/def:" + str(NATIVE / "kernel32.def"), "/out:" + str(tmp / "kernel32.lib"), "/machine:x64"],
        [str(bin_ / "cl.exe"), "/nologo", "/c", "/WX", "/O2", "/GS-", "/Zl", "/EHs-c-", "/GR-", "/std:c++17", "/I", str(NATIVE),
         str(tmp / "harness.cpp"), "/Fo:" + str(tmp / "harness.obj")],
        [str(bin_ / "link.exe"), "/nologo", "/WX", "/DLL", "/NODEFAULTLIB", "/NOENTRY", "/OUT:" + str(tmp / "harness.dll"),
         str(tmp / "harness.obj"), str(tmp / "kernel32.lib")],
    ]
    for s in steps:
        p = subprocess.run(s, cwd=tmp, env=env, capture_output=True, text=True, errors="replace")
        if p.returncode != 0:
            check(False, "build: " + pathlib.Path(s[0]).name)
            print(p.stdout + p.stderr)
            return None
    check(True, "sandbox_town.h built (cl /WX, link)")
    lib = ctypes.CDLL(str(tmp / "harness.dll"))
    for n in ("sb_known", "sb_create", "sb_destroy"):
        getattr(lib, n).argtypes = [ctypes.c_uint32]
        getattr(lib, n).restype = ctypes.c_long
    lib.sb_fits.argtypes = [ctypes.c_uint32, ctypes.c_uint32, ctypes.c_uint32]
    lib.sb_fits.restype = ctypes.c_long
    lib.sb_what.argtypes = [ctypes.c_uint32, ctypes.c_uint32]
    lib.sb_what.restype = ctypes.c_long
    return lib


nat = (NATIVE / "mpfever_native.cpp").read_text(encoding="utf-8").replace("\r\n", "\n")
hdr = (NATIVE / "sandbox_town.h").read_text(encoding="utf-8").replace("\r\n", "\n")

# (the loaded DLL cannot be deleted on Windows before this process ends: left to the system's clean-up)
with tempfile.TemporaryDirectory(ignore_cleanup_errors=True) as td:
    lib = build(pathlib.Path(td))
    if lib is not None:
        check(lib.sb_known(S40464) == 1 and lib.sb_create(S40464) == 34 and lib.sb_destroy(S40464) == 35,
              "40464: TownCreate 34, TownDestroy 35 (the two kinds of #694's ring)", (lib.sb_create(S40464), lib.sb_destroy(S40464)))
        for name, st in (("40408", S40408), ("40420", S40420), ("40425", S40425), ("40444", S40444)):
            check(lib.sb_known(st) == 1 and lib.sb_create(st) == 33 and lib.sb_destroy(st) == 34,
                  name + ": 33 and 34 (every kind from 22 on is one lower before 40464)", (lib.sb_create(st), lib.sb_destroy(st)))
        for st in (0, 1, 0x6b226567, 0x6b300000, 0xffffffff):
            check(lib.sb_known(st) == 0 and lib.sb_create(st) == 0 and lib.sb_destroy(st) == 0,
                  "a build without a table (stamp %08x): unknown, no kind left in the answer" % st)
        # every build the module has addresses for has a table
        builds = re.search(r"static const BuildAddrs BUILDS\[\] = \{(.*?)\n\};", nat, re.S)
        stamps = [int(x, 16) for x in re.findall(r"^\s*\{ (0x[0-9a-f]{8}),", builds.group(1), re.M)] if builds else []
        check(len(stamps) >= 3 and all(lib.sb_known(s) == 1 for s in stamps), "every build of the module's own list has a table", [hex(s) for s in stamps])

        # the table against the two kinds the module reads itself
        check(lib.sb_fits(S40464, 28, 53) == 1, "40464 with the module's kinds there (script 28, build 53): fits")
        check(lib.sb_fits(S40464, 27, 52) == 0, "40464 taken for an older build (its places by signatures, kinds 27 and 52): does not fit, nothing watched")
        check(all(lib.sb_fits(st, 27, 52) == 1 for st in (S40408, S40420, S40425, S40444)), "the older builds with 27 and 52: fit")
        check(all(lib.sb_fits(st, 28, 53) == 0 for st in (S40408, S40420, S40425, S40444)), "  with 28 and 53: do not")
        check(lib.sb_fits(S40464, 28, 52) == 0 and lib.sb_fits(S40464, 28, 54) == 0, "a build kind that is not 25 after the script kind: does not fit")
        check(lib.sb_fits(0x12345678, 27, 52) == 0 and lib.sb_fits(0x12345678, 0, 0) == 0 and lib.sb_fits(0x12345678, 0xfffffffa, 19) == 0,
              "no table: never fits, whatever the kinds")

        # which commands are told
        check(lib.sb_what(S40464, 34) == 1 and lib.sb_what(S40464, 35) == 2, "40464: 34 is a town created, 35 a town removed")
        others = [k for k in range(0, 256) if k not in (34, 35) and lib.sb_what(S40464, k) != 0]
        check(others == [], "  no other kind is told (36 TownDevelopAt, 40 and 41 the towns' growth script's, 28 events, 53 builds...)", others)
        check(lib.sb_what(S40444, 33) == 1 and lib.sb_what(S40444, 34) == 2 and lib.sb_what(S40444, 35) == 0, "an older build: 33 and 34, not 35 (TownDevelopAt there)")
        check(all(lib.sb_what(0x12345678, k) == 0 for k in range(0, 256)), "no table: nothing is told, kind 0 neither")

check("MPFEVER_SANDBOXTOWN=0" in hdr and "#694" in hdr and "#664" in hdr, "the header names the reports and the switch")

# ---------------------------------------------------------------- 2. the game's own list of commands
# (the game's folder: MPFEVER_EXE's, as the other tests' checks of the installed game; else the folder the repository is in)
game_exe = pathlib.Path(os.environ.get("MPFEVER_EXE") or (ROOT.parent / "TransportFever3.exe"))
cmd_tl = game_exe.parent / "api" / "tealdef" / "api" / "cmd.d.tl"
if cmd_tl.is_file():
    tl = cmd_tl.read_text(encoding="utf-8", errors="replace")
    rec = tl[tl.index("global record Cmd"):] if "global record Cmd" in tl else ""
    order = []
    for n in re.findall(r"^\s*make(\w+?)Cmd\s*:", rec, re.M):
        if n not in order:      # (makeWorldBuildProposalCmd is declared twice, two signatures)
            order.append(n)
    need = ("ScriptingSendEvent", "TownCreate", "TownDestroy", "TownDevelopAt", "TownUpdateSize", "VehicleBuy", "WorldBuildProposal")
    if check(all(n in order for n in need), "the game's list of commands (cmd.d.tl) has the commands the table names", [n for n in need if n not in order]):
        at = {n: order.index(n) for n in need}
        s = at["ScriptingSendEvent"]
        check(at["TownCreate"] - s == 6 and at["TownDestroy"] - s == 7, "  TownCreate is the 6th after ScriptingSendEvent, TownDestroy the 7th",
              (at["TownCreate"] - s, at["TownDestroy"] - s))
        check(at["WorldBuildProposal"] - s == 25, "  WorldBuildProposal the 25th (the two kinds the module reads: 28 and 53 on 40464)", at["WorldBuildProposal"] - s)
        check(at["VehicleBuy"] - s == 15 and at["TownDevelopAt"] - s == 8 and at["TownUpdateSize"] - s == 13,
              "  VehicleBuy the 15th (43 on 40464, the module's 'fresh ids' visitor), TownDevelopAt the 8th, TownUpdateSize the 13th")
        if game_exe.is_file():
            import struct
            d = open(game_exe, "rb").read(4096)
            stamp = struct.unpack_from("<I", d, struct.unpack_from("<I", d, 0x3c)[0] + 8)[0]
            if stamp == S40464:
                check(s + 1 == 28 and at["TownCreate"] + 1 == 34 and at["TownDestroy"] + 1 == 35 and at["WorldBuildProposal"] + 1 == 53,
                      "  40464 installed here: their places in the list are the kinds themselves (28, 34, 35, 53)",
                      (s + 1, at["TownCreate"] + 1, at["TownDestroy"] + 1, at["WorldBuildProposal"] + 1))
            else:
                print("note the game here is not build 40464 (stamp %08x): the places in its list are not compared with the kinds" % stamp)
else:
    print("note the game is not installed next to the repository: its list of commands is not read")

# ---------------------------------------------------------------- 3. the module's wiring
check('#include "sandbox_town.h"' in nat, "the module includes sandbox_town.h")
check(nat.index('#include "sandbox_town.h"') < nat.index('extern "C" u64 ApplyDetour(void* a, void* b)'), "  before the detour of the engine's Apply")
det = re.search(r'extern "C" u64 ApplyDetour\(void\* a, void\* b\)\n\{.*?\n\}\n', nat, re.S)
db = det.group(0) if det else ""
HOOK = "if (g_sbTownOn && sim && inLoop) { u8* pay = b ? *(u8**)b : 0; if (pay) SbTownApplied(*(u8*)(pay + 0x9b8)); }"
check(HOOK in db, "the loop's commands on the simulation's thread are looked at, their kind read at +0x9b8 of the payload (as the drift ring's)")
check("bool inLoop = (u32)((uptr)_ReturnAddress() - g_base) == RVA_LOOP_RET;" in db and "bool sim = (long)GetCurrentThreadId() == g_simTid;" in db,
      "  'loop': applied by RunGameSimLoop from the command list; a script's own command (MPFever's actions while the games run) is not")
check(db.count("SbTownApplied(") == 1 and "script" not in HOOK, "  once, and never for the scripts' site")
if HOOK in db:
    check(db.index("DriftCmd(pay ? *(u8*)(pay + 0x9b8) : 255, inLoop);") < db.index(HOOK) < db.index("u64 r = ApplyBody(a, b, inLoop);"),
          "  told before the command is applied (the line is written if the engine stops on it, #664)")
check(db.count("ApplyBody(a, b, inLoop)") == 1 and re.search(r"\n    u64 r = ApplyBody\(a, b, inLoop\);\n", db) is not None,
      "the command is applied as before, whatever its kind (nothing refused)")
ap = re.search(r"static void SbTownApplied\(u32 kind\)\n\{.*?\n\}\n", nat, re.S)
apb = ap.group(0) if ap else ""
check("int what = SbTownWhat(&g_sbKinds, kind);\n    if (!what) return;" in apb, "SbTownApplied: any other kind returns at once")
check('e.str(what == 1 ? "sbtown create " : "sbtown destroy ").dec(kind).str(" ").dec(n); AppendEvent(e);' in apb, "  the event for the mod: 'sbtown create|destroy <kind> <n>'")
check("LogLine(l);" in apb and "sandbox town tools: a town " in apb and "(#694)" in apb, "  one line in native.log")
check("g_applyOrig" not in apb and "[0x30]" not in apb and "return 0" not in apb, "  it changes nothing of the command")
ins = re.search(r"static void InstallSandboxTown\(bool hooks\)\n\{.*?\n\}\n", nat, re.S)
ib = ins.group(0) if ins else ""
check('GetEnvironmentVariableA("MPFEVER_SANDBOXTOWN", v, 3) == 1 && v[0] == \'0\'' in ib, "MPFEVER_SANDBOXTOWN=0 is read")
on_at = ib.index("g_sbTownOn = true;") if "g_sbTownOn = true;" in ib else -1
check(on_at > 0 and ib.count("g_sbTownOn = true;") == 1 and nat.count("g_sbTownOn = true;") == 1, "the watch is turned on at one place")
sw = ib.index("MPFEVER_SANDBOXTOWN=0)") if "MPFEVER_SANDBOXTOWN=0)" in ib else -1
check(0 < sw < on_at and "return;" in ib[sw:on_at] and "not watched (MPFEVER_SANDBOXTOWN=0)" in ib, "  with the switch: said, and left before it")
check("if (!SbTownKindsOf(g_buildStamp, &k) || !SbTownFits(&k, g_kindScript, g_kindBuild) || !RVA_LOOP_RET) {" in ib
      and 0 < ib.index("no table of its command kinds") < on_at and "return;" in ib[ib.index("no table of its command kinds"):on_at],
      "  a build without a table, or whose kinds do not fit it: said, and left before it")
check(0 < ib.index("if (!hooks) {") < on_at and "the module's hooks are off" in ib, "  a build the module has no hooks on: said too")
check(ib.count("LogLine(b);") == 4 and "static bool g_sbTownOn = false;" in nat, "  one line each way, off until then")
check("Fx(" not in ib and "Fx(" not in apb, "not one of the fixes the host compares (native_fx.txt): it changes nothing of the simulation")
init_calls = [m.start() for m in re.finditer(r"InstallSandboxTown\((?:true|false)\);", nat)]
check(len(init_calls) == 2 and nat.count("InstallSandboxTown(true);") == 1 and nat.count("InstallSandboxTown(false);") == 1, "installed once at the start, each way")
check(nat.index("bool known = SelectBuild(fh->TimeDateStamp);") < nat.index("InstallSandboxTown(false);") < nat.index("InstallSandboxTown(true);"),
      "  once the build is known (its kinds chosen by SelectBuild)")
check(nat.index("g_buildStamp = fh->TimeDateStamp;") < nat.index("InstallSandboxTown(false);"), "  and its stamp read")
check(nat.index("// (the calls above stay at the indentation of 0.9.10: the tests read their order)") < nat.index("InstallSandboxTown(true);")
      < nat.index('WriteSessionFile("native_fx.txt"'), "  after the hooks, on every build (clang's or not)")

# ---------------------------------------------------------------- 4. the mod's half
src = BRIDGE.read_text(encoding="utf-8").replace("\r\n", "\n")
A0 = "G.SB_OWN_S, G.SB_RETRY_S, G.SB_TRIES, G.SB_SAY_S ="
A1 = "-- (0.9.12, #635 #642 #655 #659) The station module editor's click"
B0 = "H.sb_town = function(from, p)"
B1 = "-- (0.9.12, #635) another player's module editor let its station go"
have = all(x in src for x in (A0, A1, B0, B1))
check(have and src.index(A0) < src.index(A1) < src.index(B0) < src.index(B1), "the bridge has G.sbTown and H.sb_town")
# (the slice below is run with G, H, C, send and log of its own: in the file they are locals declared above it, see also
# test_localorder081.py)
for decl in ("\nlocal okC, C = pcall(ug_require,", "\nlocal log = C.logger(", "\nlocal G = {", "\nlocal function send(kind, payload)", "\nlocal H = {}"):
    check(decl in src and src.index(decl) < src.index(A0), "  '" + decl.strip()[:28] + "...' is declared above it")
PAT = 'local sbWhat, sbKind = line:match("^sbtown (%a+) (%d+)")'
poll = src[src.index("local function pollNativeEvents()"):src.index("G.restaleOn = os.getenv")]
check(PAT in poll and "local okSb, errSb = pcall(G.sbTown, sbWhat, tonumber(sbKind))" in poll, "the mod reads the module's event (pollNativeEvents)")
check(poll.index("^mbstale") < poll.index("^sbtown") < poll.index('local id = tonumber(line:match("^deferred (%d+)"))'), "  before the held builds' own lines, which it leaves alone")
check("if G.sbTownState and G.sbTownState.want then pcall(G.sbTownTick) end" in poll
      and poll.index("G.sbTownTick") < poll.index('for _, line in ipairs(readLines("native_events.log", "natOff")) do'),
      "  and asks again at every frame while a resynchronisation is wanted")
paused = "\t\t\t\tpcall(G.sbTownOwn, a)\n\t\t\t\twithActor(PL(a), executeAction, a, O.sendCommand, true, G.bind, function(r)"
check(paused in src, "an action of a pause: its town commands noted just before this game's interface gives it to the engine")
check(len(re.findall(r"executeAction, a, O\.sendCommand", src)) == 1 and len(re.findall(r"executeAction\(a, O\.sendCommand", src)) == 0,
      "  the only place an action goes to the engine through the interface's command list")
check(len(re.findall(r"pcall\(executeAction, a, api\.cmd\.sendCommand, false, st\.bind\)", src)) == 2,
      "  while the games run an action is applied by the simulation's script (its own site: the module tells nothing)")

try:
    import lupa.lua52 as lupa
except ImportError:
    lupa = None
    print("note lupa is not installed (pip install lupa): the mod's functions are not run")
if lupa is not None and have:
    piece = src[src.index(A0):src.index(A1)]
    hand = src[src.index(B0):src.index(B1)]
    L = None

    def new(role="host", me="Lang", peers=True, started=True):
        """A game's script, started anew (as after a load)."""
        global L
        L = lupa.LuaRuntime(unpack_returned_tuples=True)
        L.execute("""
            G = { session = { started = false }, peers = {} }; H = {}; C = {}; SENT = {}; LOGS = {}; SAID = {}; CLOCK = 100; ENV = {}
            C.Tf = function(fr, en, ...) return string.format(en, ...) end
            G.coSay = function(text) SAID[#SAID + 1] = text end
            function send(kind, p) SENT[#SENT + 1] = { kind = kind, p = p } end
            function log(s) LOGS[#LOGS + 1] = s end
            os = { clock = function() return CLOCK end, getenv = function(n) return ENV[n] end }
            function COUNT(kind) local n = 0; for _, s in ipairs(SENT) do if s.kind == kind then n = n + 1 end end; return n end
            function LAST(kind) local r = nil; for _, s in ipairs(SENT) do if s.kind == kind then r = s.p end end; return r end
            function UIDS() local t, seen, dup = {}, {}, false
                for _, s in ipairs(SENT) do if s.kind == "replay_failed" then t[#t + 1] = s.p.uid; if seen[s.p.uid] then dup = true end; seen[s.p.uid] = true end end
                return table.concat(t, "|"), dup end
            function HASLOG(t) for _, s in ipairs(LOGS) do if s:find(t, 1, true) then return true end end; return false end
        """)
        L.globals().C.ROLE = role
        L.globals().G.me = me
        L.globals().G.session.started = started
        if peers:
            L.execute("G.peers.Anwender = { t = 1, at = 0 }")
        L.execute(piece + "\n" + hand)

    def ev(x):
        return L.eval(x)

    def poll_line(line):
        """What pollNativeEvents does with one line of native_events.log (its own pattern and call)."""
        L.globals().LINE = line
        L.execute('local line = LINE; ' + PAT + '; if sbWhat then local okSb, errSb = pcall(G.sbTown, sbWhat, tonumber(sbKind)); POLLERR = (not okSb) and errSb or nil; TOOK = true else TOOK = false end')
        return ev("TOOK"), ev("POLLERR")

    # ---- the lines of native_events.log
    new()
    check(poll_line("mbstale 218") == (False, None) and poll_line("deferred 12 3") == (False, None) and poll_line("terrain 1 0 0 4 4 16 abcd 0") == (False, None)
          and poll_line("sbtown") == (False, None) and poll_line("sbtown create") == (False, None) and poll_line(" sbtown create 34 1") == (False, None),
          "the other events and a cut line are not a town's")
    check(ev("#SENT") == 0 and ev("#LOGS") == 0 and ev("G.sbTownState.seen") == 0, "  nothing done for them")
    check(ev('("sbtown create 34 1"):match("^deferred (%d+)")') is None and ev('("sbtown create 34 1"):match("^mbstale (%d+)")') is None,
          "a town's line is never taken for a held build's or the module editor's")

    # ---- #694: the host makes a town with the sandbox's tool, then removes it
    new(role="host", me="Lang")
    took, err = poll_line("sbtown create 34 1")
    check(took and err is None, "#694, the host's game: 'sbtown create 34 1' is taken", err)
    check(ev("G.sbTownState.seen") == 1 and ev("HASLOG('a town created on this game only, by a command that did not come through MPFever (kind 34')") and ev("HASLOG('#694')"),
          "  one line in the log says what and why", ev("LOGS[1]"))
    check(ev("COUNT('sb_town')") == 1 and ev("LAST('sb_town').origin") == "Lang" and ev("LAST('sb_town').host") is True and ev("LAST('sb_town').what") == "create",
          "  the other games are told (sb_town, from the host's game)")
    check(ev("#SAID") == 1 and "Lang used a town tool of the sandbox mode" in ev("SAID[1]") and "not synchronised" in ev("SAID[1]") and "resynchronised from the host's game" in ev("SAID[1]"),
          "  the chat says it: the tools are not synchronised, the game is resynchronised from the host's", ev("SAID[1]"))
    check(ev("COUNT('replay_failed')") == 1 and ev("type(LAST('replay_failed').uid)") == "string" and ":" not in ev("LAST('replay_failed').uid")
          and "sandbox town tool: a town created" in ev("LAST('replay_failed').why"),
          "  a resynchronisation is asked for at once (replay_failed, as a terrain edit that could not be copied)", ev("LAST('replay_failed').uid"))
    check(ev("LAST('replay_failed').at") is None, "  with no game time: the launcher waits for no other game's report longer than 5 s")
    check(ev("HASLOG('resynchronisation asked for (sandbox town 1 of Lang')"), "  and the log names the request")
    # the launcher starts the resynchronisation about 5 s later
    L.execute("CLOCK = 105; G.session.resync = true; G.sbTownTick()")
    check(ev("G.sbTownState.want") is None and ev("COUNT('replay_failed')") == 1 and ev("HASLOG('the resynchronisation is under way (1 request(s), 1 town command(s))')"),
          "  the resynchronisation starts: nothing more is asked")
    L.execute("CLOCK = 109")
    took, err = poll_line("sbtown destroy 35 2")
    check(took and err is None and ev("COUNT('replay_failed')") == 1 and ev("COUNT('sb_town')") == 1 and ev("#SAID") == 1
          and ev("HASLOG('a town removed on this game only')") and ev("HASLOG('during the resynchronisation: the coming load carries it or takes it away')"),
          "  the town removed 9 s after, the load not there yet: the coming load carries it or takes it away, nothing asked", err)
    L.execute("CLOCK = 140; G.sbTownTick()")
    check(ev("COUNT('replay_failed')") == 1, "  nothing later")

    # ---- the request is sent again until a resynchronisation starts
    new(role="host", me="Lang")
    poll_line("sbtown create 34 1")
    L.execute("CLOCK = 101")
    poll_line("sbtown destroy 35 2")
    check(ev("COUNT('replay_failed')") == 1 and ev("G.sbTownState.want.n") == 2 and ev("HASLOG('the resynchronisation asked for a moment ago covers it')"),
          "a second town command a second later: the request made covers it (its save is taken after both)")
    check(ev("#SAID") == 1 and ev("COUNT('sb_town')") == 1, "  the chat is told once (a line every 20 s at most)")
    L.execute("for i = 1, 8 do CLOCK = 101 + i; G.sbTownTick() end")
    check(ev("COUNT('replay_failed')") == 1, "no resynchronisation yet, 9 s after: not asked twice")
    L.execute("CLOCK = 110; G.sbTownTick(); G.sbTownTick()")
    check(ev("COUNT('replay_failed')") == 2, "10 s after: asked again (the launcher starts none in the 15 s after one, and says nothing)")
    L.execute("CLOCK = 120; G.sbTownTick(); CLOCK = 130; G.sbTownTick(); CLOCK = 135; G.sbTownTick()")
    check(ev("COUNT('replay_failed')") == 4, "20 s and 30 s after: again, four requests in all", ev("COUNT('replay_failed')"))
    uids, dup = L.eval("UIDS()")
    check(not dup and len(uids.split("|")) == 4 and ":" not in uids, "  each with a name of its own (the launcher takes each name once), none with a ':' (a player's build there)", uids)
    L.execute("CLOCK = 140; G.sbTownTick(); CLOCK = 150; G.sbTownTick(); CLOCK = 900; G.sbTownTick()")
    check(ev("COUNT('replay_failed')") == 4 and ev("G.sbTownState.want") is None and ev("HASLOG('no more asked')"), "then no more, and the log says so")
    L.execute("CLOCK = 901")
    poll_line("sbtown create 34 3")
    check(ev("COUNT('replay_failed')") == 5 and ev("#SAID") == 2 and ev("G.sbTownState.seen") == 3, "a town tool used later: asked and said again")
    uids, dup = L.eval("UIDS()")
    check(not dup, "  under another name still", uids)

    # ---- the host alone in its session
    new(role="host", me="Lang", peers=False)
    poll_line("sbtown create 34 1")
    check(ev("COUNT('replay_failed')") == 1 and ev("#SAID") == 1, "no other player known: asked once (the launcher reloads nothing without players)")
    L.execute("CLOCK = 110; G.sbTownTick(); CLOCK = 120; G.sbTownTick()")
    check(ev("COUNT('replay_failed')") == 1 and ev("G.sbTownState.want") is None and ev("HASLOG('no more asked')"), "  and not again")

    # ---- a player's game (not the host's)
    new(role="client", me="Anwender")
    L.execute("G.peers = { Lang = { t = 1 } }")
    took, err = poll_line("sbtown create 34 1")
    check(took and err is None and ev("COUNT('replay_failed')") == 1 and ev("LAST('sb_town').host") is False and ev("LAST('sb_town').origin") == "Anwender",
          "a player's game: the same request, the others told it was not the host's", err)
    check(ev("#SAID") == 1 and "Anwender used a town tool of the sandbox mode" in ev("SAID[1]") and "on their own game only" in ev("SAID[1]")
          and "a resynchronisation undoes it" in ev("SAID[1]") and "only the host's game can use the sandbox's town tools" in ev("SAID[1]"),
          "  the message says the reload undoes it and that only the host's game can use these tools in a session", ev("SAID[1]"))
    check(ev("HASLOG('it takes the town change away again: only the host')"), "  the log too")

    # ---- the other games' half
    new(role="host", me="Lang")
    L.execute("H.sb_town('Anwender', { origin = 'Anwender', host = false, what = 'create' })")
    check(ev("#SAID") == 1 and "Anwender used a town tool" in ev("SAID[1]") and "only the host's game can use" in ev("SAID[1]") and ev("#SENT") == 0,
          "the host's game is told of a player's: it says it (its line is the one that reaches the chat), asks nothing itself")
    check(ev("HASLOG(\"Anwender's game (a player's) had a town created by the sandbox mode's tool\")"), "  one line in its log")
    L.execute("SAID = {}; H.sb_town('Lang', { origin = 'Lang', host = true, what = 'destroy' })")
    check(ev("#SAID") == 0, "  its own message back: not said twice")
    new(role="client", me="Anwender")
    L.execute("H.sb_town('Lang', { origin = 'Lang', host = true, what = 'destroy' })")
    check(ev("#SAID") == 1 and "Lang used a town tool" in ev("SAID[1]") and "resynchronised from the host's game" in ev("SAID[1]")
          and ev("HASLOG(\"Lang's game (the host's) had a town removed\")"), "a player's game told of the host's: the host's wording")
    L.execute("SAID = {}; H.sb_town('x', nil); H.sb_town('x', 5)")
    check(ev("#SAID") == 0, "  a message without its table: nothing")

    # ---- French
    new(role="host", me="Lang")
    L.execute("C.Tf = function(fr, en, ...) return string.format(fr, ...) end; G.sbTownSay('Lang', true); G.sbTownSay('Anwender', false)")
    check("Lang a utilisé un outil de ville du mode bac à sable" in ev("SAID[1]") and "resynchronisée depuis le jeu de l'hôte" in ev("SAID[1]"), "in French too: the host's", ev("SAID[1]"))
    check("Anwender a utilisé un outil de ville du mode bac à sable" in ev("SAID[2]") and "seul le jeu de l'hôte peut utiliser les outils de ville du bac à sable" in ev("SAID[2]"),
          "  and a player's", ev("SAID[2]"))

    # ---- MPFever's own town commands (an action of a pause, given to the engine by every game's interface)
    new(role="client", me="Anwender")
    L.execute("G.sbTownOwn({ uid = 'Lang:7', fn = 'makeTownCreateCmd', args = { n = 1, {} } })")
    took, err = poll_line("sbtown create 34 1")
    check(took and err is None and ev("#SENT") == 0 and ev("#SAID") == 0 and ev("G.sbTownState.seen") == 0 and ev("G.sbTownState.mine") == 1
          and ev("HASLOG('a command MPFever gave to the engine itself')"), "a town created by an action of the pause: MPFever's own, nothing asked, nothing said", err)
    L.execute("CLOCK = 101")
    poll_line("sbtown create 34 2")
    check(ev("COUNT('replay_failed')") == 1 and ev("G.sbTownState.seen") == 1, "  the mark is used once: the next town created is a tool's")
    new(role="host", me="Lang")
    L.execute("G.sbTownOwn({ fn = 'makeTownCreateCmd', args = { n = 1, {} } })")
    poll_line("sbtown destroy 35 1")
    check(ev("COUNT('replay_failed')") == 1 and ev("#G.sbTownState.own") == 1, "  a created town's mark does not cover a removed one")
    new(role="host", me="Lang")
    L.execute("G.sbTownOwn({ fn = 'mpfBatch', args = { n = 1, { { fn = 'makeTownDestroyCmd' }, { fn = 'makeEntitySetNameCmd' }, { fn = 'makeTownDestroyCmd' }, 7 } } })")
    check(ev("#G.sbTownState.own") == 2, "a burst of a game script's commands (mpfBatch): each town command of it noted", ev("#G.sbTownState.own"))
    poll_line("sbtown destroy 35 1")
    poll_line("sbtown destroy 35 2")
    check(ev("#SENT") == 0 and ev("G.sbTownState.mine") == 2, "  both are MPFever's own")
    poll_line("sbtown destroy 35 3")
    check(ev("COUNT('replay_failed')") == 1, "  a third is not")
    new(role="host", me="Lang")
    L.execute("G.sbTownOwn({ fn = 'makeWorldBuildProposalCmd' }); G.sbTownOwn({ fn = 'makeTownDevelopAtCmd' }); G.sbTownOwn({ fn = 'makeTownUpdateSizeCmd' }); G.sbTownOwn(nil); G.sbTownOwn('x'); G.sbTownOwn({ fn = 'mpfBatch' })")
    check(ev("#G.sbTownState.own") == 0, "the other actions leave no mark (a build, the towns' other commands, a broken action)")
    L.execute("G.sbTownOwn({ fn = 'makeTownDestroyCmd' }); CLOCK = CLOCK + G.SB_OWN_S + 1")
    poll_line("sbtown destroy 35 1")
    check(ev("COUNT('replay_failed')") == 1, "a mark the engine never answered (an action refused before it): forgotten after G.SB_OWN_S seconds")
    L.execute("for i = 1, 100 do G.sbTownOwn({ fn = 'makeTownCreateCmd' }) end")
    check(ev("#G.sbTownState.own") <= 64, "  and the list stays short", ev("#G.sbTownState.own"))
    check(20 <= ev("G.SB_OWN_S") <= 120 and 5 <= ev("G.SB_RETRY_S") <= 15 and ev("G.SB_RETRY_S") * (ev("G.SB_TRIES") - 1) > 15,
          "the times: the requests span more than the launcher's 15 s after a resynchronisation")

    # ---- no session
    new(role="host", me="Lang", started=False)
    poll_line("sbtown create 34 1")
    check(ev("#SENT") == 0 and ev("#SAID") == 0 and ev("HASLOG('no session started here, nothing to do')"), "the lobby, the session not started: one line, nothing else")
    new(role="solo", me="Lang")
    poll_line("sbtown create 34 1")
    check(ev("#SENT") == 0 and ev("#SAID") == 0 and ev("HASLOG('no session started here, nothing to do')"), "a game alone (no session): the same")

    # ---- during a resynchronisation
    new(role="client", me="Anwender")
    L.execute("G.session.resync = true")
    poll_line("sbtown create 34 1")
    check(ev("#SENT") == 0 and ev("#SAID") == 0 and ev("G.sbTownState.want") is None and ev("HASLOG('the coming load carries it or takes it away')"),
          "during a resynchronisation, this game still in the world before: the coming load deals with it")
    new(role="client", me="Anwender")
    L.execute("G.session.resync = true; G.resyncNewWorld = true")
    poll_line("sbtown create 34 1")
    check(ev("COUNT('replay_failed')") == 0 and ev("G.sbTownState.want.during") is True and ev("#SAID") == 1 and ev("COUNT('sb_town')") == 1
          and ev("HASLOG('a resynchronisation is asked for once this one is over')"),
          "  this game has loaded the session's save already: said, asked for once the resynchronisation is over")
    L.execute("CLOCK = 130; G.sbTownTick(); CLOCK = 160; G.sbTownTick()")
    check(ev("COUNT('replay_failed')") == 0 and ev("G.sbTownState.want") is not None, "  not asked while it lasts, however long")
    L.execute("G.session.resync = false; G.resyncNewWorld = nil; CLOCK = 161; G.sbTownTick()")
    check(ev("COUNT('replay_failed')") == 1 and ev("G.sbTownState.want.during") is None, "  over: asked at once")
    L.execute("CLOCK = 166; G.session.resync = true; G.sbTownTick()")
    check(ev("G.sbTownState.want") is None and ev("COUNT('replay_failed')") == 1, "  the next one starts: done")

    # ---- the switch
    new(role="host", me="Lang")
    L.execute("ENV.MPFEVER_SANDBOXTOWN = '0'")
    poll_line("sbtown create 34 1")
    poll_line("sbtown destroy 35 2")
    check(ev("#SENT") == 0 and ev("#SAID") == 0 and ev("G.sbTownState.want") is None and ev("G.sbTownState.seen") == 0, "MPFEVER_SANDBOXTOWN=0: nothing sent, nothing said, as in 0.9.13")
    check(ev("#LOGS") == 1 and ev("HASLOG('nothing done (MPFEVER_SANDBOXTOWN=0)')"), "  one line, once")
    L.execute("H.sb_town('Anwender', { origin = 'Anwender', host = false, what = 'create' })")
    check(ev("#SAID") == 0, "  another game's message: not said either")
    L.execute("ENV.MPFEVER_SANDBOXTOWN = '1'")
    poll_line("sbtown create 34 3")
    check(ev("COUNT('replay_failed')") == 1, "  any other value: on")

    # ---- odd input
    new(role="host", me="Gast:in#2")
    check(poll_line("sbtown rename 34 1")[0] is True and ev("#SENT") == 0 and ev("#LOGS") == 0, "a word the mod does not know after 'sbtown': left alone")
    poll_line("sbtown destroy 35 1")
    check(ev("COUNT('replay_failed')") == 1 and ":" not in ev("LAST('replay_failed').uid") and "Gast_in#2" in ev("LAST('replay_failed').uid"),
          "a player's name with a ':': none in the request's name", ev("LAST('replay_failed').uid"))
    new(role="host", me="Lang")
    L.execute("G.coSay = function() error('no chat') end")
    took, err = poll_line("sbtown create 34 1")
    check(took and err is not None and ev("G.sbTownState.want") is not None, "the chat failing: the error stays in the event's own pcall")
    L.execute("G.sbTownTick()")
    check(ev("COUNT('replay_failed')") == 1, "  and the next frame's look still asks for the resynchronisation")

# ---------------------------------------------------------------- 5. the autotest scenario
# H.sandboxtown (mpfever_autotest.lua) sends TownCreate commands with no town in them: one while the games run and one in a pause
# through MPFever, one in the pause to this game's engine alone. Run here on a made-up game (frames counted by hand) with the
# bridge's own G.sbTown: what it says when everything works, with the switch, and for each thing that can go wrong.
auto = (ROOT / "mod" / "mpfever_1" / "content" / "mpfever_autotest.lua").read_text(encoding="utf-8").replace("\r\n", "\n")
scen = re.search(r"^H\.sandboxtown = function\(from, p\)\n.*?^end\n", auto, re.S | re.M)
check(scen is not None, "the autotest scenario sandboxtown exists")
kinds = re.search(r"G\.AUTOTEST_KINDS = \{\}\nfor n in \((.*?)\):gmatch", src, re.S)
names = set(re.findall(r"[a-z_0-9]+", " ".join(re.findall(r'"([^"]*)"', kinds.group(1))))) if kinds else set()
check("sandboxtown" in names, "  'sandboxtown' loads the module (G.AUTOTEST_KINDS)")
if lupa is not None and have and scen is not None:
    A = lupa.LuaRuntime(unpack_returned_tuples=True)
    A.globals().PIECE_SRC = src[src.index(A0):src.index(A1)] + "\n" + src[src.index(B0):src.index(B1)]
    A.globals().SCEN_SRC = scen.group(0)
    A.execute(r"""
    PIECE, SCEN = assert(load(PIECE_SRC)), assert(load(SCEN_SRC))
    -- a game: MODE.native (the native module tells the loop's town commands), MODE.mark (the paused executor notes MPFever's own),
    -- MODE.runloop (a running game's action applied by the loop, which it is not), MODE.nopause (the pause never comes)
    function fresh(role, env, mode)
        LINES, SENT, SAID, UILOG, EVENTS, REQS, FINISHED, ENV, CLOCK = {}, {}, {}, {}, {}, {}, 0, env or {}, 100
        MODE = mode or { native = true, mark = true }
        os = { getenv = function(k) return ENV[k] end, clock = function() return CLOCK end }
        BS = "\\"
        SPEED, T, PAUSEIN = 2, 1000, nil
        C = { ROLE = role, DIR = "dir", Tf = function(fr, en, ...) return string.format(en, ...) end, line = function(kind, p) return { kind = kind, p = p } end }
        C.appendFile = function(path, l)
            UILOG[#UILOG + 1] = l
            if l.kind == "speed_req" then
                if l.p.speed == 0 then if not MODE.nopause then PAUSEIN = 30 end else SPEED = l.p.speed; G.session.pauseAt = nil end
            end
            return true
        end
        G = { me = role == "host" and "Lang" or "Anwender", waits = {}, frames = 0, session = { started = true, speed = 2 }, peers = { other = { t = 1 } } }
        G.coSay = function(text) SAID[#SAID + 1] = text end
        AUTO, H, O = {}, {}, {}
        function log(s) LINES[#LINES + 1] = s end
        function send(kind, p) SENT[#SENT + 1] = { kind = kind, p = p } end
        function gameTime() return T end
        function gameSpeed() return SPEED end
        function autoFinish() FINISHED = FINISHED + 1; AUTO.running = nil end
        api = { cmd = { makeTownCreateCmd = function(towns) return { kind = 34, towns = #towns } end } }
        -- an interface command through MPFever: every game applies it; running, in the simulation's script (no event); paused,
        -- this game's interface gives it to the engine (the paused executor's mark, then the loop: an event)
        function uiRequest(fn, margs)
            REQS[#REQS + 1] = { fn = fn, n = margs.n, towns = type(margs[1]) == "table" and #margs[1] or -1, paused = SPEED == 0 }
            if SPEED == 0 then
                if MODE.mark then G.sbTownOwn({ fn = fn, args = margs }) end
                if MODE.native then EVENTS[#EVENTS + 1] = "sbtown create 34 1" end
            elseif MODE.runloop and MODE.native then
                EVENTS[#EVENTS + 1] = "sbtown create 34 1"
            end
        end
        -- a command given to this game's engine alone: the loop applies it
        O.sendCommand = function(cmd) LONE = (LONE or 0) + 1; if MODE.native and cmd.kind == 34 then EVENTS[#EVENTS + 1] = "sbtown create 34 2" end end
        LONE = 0
        PIECE()
        SCEN()
    end
    function run(frames)
        for _ = 1, frames do
            G.frames = G.frames + 1
            CLOCK = CLOCK + 1 / 60
            if SPEED > 0 then T = T + 3 end
            if PAUSEIN then
                PAUSEIN = PAUSEIN - 1
                if PAUSEIN == 20 then G.session.pauseAt = T + 30 end
                if PAUSEIN <= 0 and T >= G.session.pauseAt then SPEED = 0; PAUSEIN = nil end
            end
            -- (pollNativeEvents: the request asked again, then the new lines)
            if G.sbTownState.want then G.sbTownTick() end
            local evs = EVENTS
            EVENTS = {}
            for _, line in ipairs(evs) do
                local sbWhat, sbKind = line:match("^sbtown (%a+) (%d+)")
                if sbWhat then G.sbTown(sbWhat, tonumber(sbKind)) end
            end
            local due = {}
            for i = #G.waits, 1, -1 do if G.waits[i].at <= G.frames then due[#due + 1] = table.remove(G.waits, i) end end
            for i = #due, 1, -1 do due[i].fn() end
        end
    end
    function has(t, s) for _, l in ipairs(t) do if l:find(s, 1, true) then return true end end return false end
    function count(kind) local n = 0; for _, s in ipairs(SENT) do if s.kind == kind then n = n + 1 end end; return n end
    """)
    av = A.eval

    A.execute("fresh('host'); H.sandboxtown('launcher', { role = 'host' }); run(3000)")
    check(av("#REQS") == 2 and av("REQS[1].fn") == "makeTownCreateCmd" and av("REQS[1].n") == 1 and av("REQS[1].towns") == 0 and av("REQS[1].paused") is False
          and av("REQS[2].paused") is True and av("LONE") == 1,
          "the scenario: an empty TownCreate through MPFever while the games run, one in the pause, one to this game's engine alone")
    check(av("has(AUTO.results, 'host: running, an empty TownCreate through MPFever: 0 event(s) of the native module (as it must')"),
          "  running: no event is the expected result", list(A.globals().AUTO.results.values()))
    check(av("has(AUTO.results, 'through MPFever: 1 taken for MPFever\\'s own, 0 for a tool\\'s -> MPFever\\'s own, nothing asked (as it must)')"),
          "  paused, through MPFever: taken for MPFever's own")
    check(av("has(AUTO.results, 'engine alone: 1 taken for a tool\\'s, 0 for MPFever\\'s own, 1 line(s) on the chat, 1 request(s) for a resynchronisation -> a tool\\'s: said and asked (as it must)')"),
          "  paused, to this game alone: taken for a tool's, said and asked")
    check(av("count('sb_town')") == 1 and av("count('replay_failed')") >= 1 and av("#SAID") == 1, "  the bridge's own functions did it (sb_town, replay_failed, the chat)")
    check(av("FINISHED") == 1 and av("UILOG[#UILOG].kind") == "speed_req" and av("UILOG[#UILOG].p.speed") == 2 and av("SPEED") == 2, "  the session runs again at its speed, finished once")
    check(av("has(LINES, 'SANDBOXTOWN host: paused')") and not av("has(LINES, 'error')"), "  lines 'SANDBOXTOWN ...' in the log, no error")

    A.execute("fresh('host', { MPFEVER_SANDBOXTOWN = '0' }, { native = false, mark = true }); H.sandboxtown('launcher', { role = 'host' }); run(4000)")
    check(av("has(AUTO.results, 'through MPFever: 0 taken for MPFever\\'s own, 0 for a tool\\'s -> nothing, as asked (MPFEVER_SANDBOXTOWN=0)')")
          and av("has(AUTO.results, '0 request(s) for a resynchronisation -> nothing, as asked (MPFEVER_SANDBOXTOWN=0)')") and av("FINISHED") == 1 and av("#SENT") == 0,
          "MPFEVER_SANDBOXTOWN=0: no event is the expected result")
    A.execute("fresh('host', { MPFEVER_SANDBOXTOWN = '0' }, { native = true, mark = true }); H.sandboxtown('launcher', { role = 'host' }); run(4000)")
    check(av("has(AUTO.results, '-> nothing, as asked (MPFEVER_SANDBOXTOWN=0)')") and av("#SENT") == 0 and av("#SAID") == 0,
          "  and the mod's script does nothing of an event that came all the same")
    A.execute("fresh('host', {}, { native = false, mark = true }); H.sandboxtown('launcher', { role = 'host' }); run(4000)")
    check(av("has(AUTO.results, 'through MPFever: 0 taken for MPFever\\'s own, 0 for a tool\\'s -> NO event: the native module did not see the command')")
          and av("has(AUTO.results, '0 request(s) for a resynchronisation -> NO event: the native module did not see the command')") and av("FINISHED") == 1,
          "the native module blind (a wrong kind, the module off): said as a failure, twice")
    A.execute("fresh('host', {}, { native = true, mark = false }); H.sandboxtown('launcher', { role = 'host' }); run(4000)")
    check(av("has(AUTO.results, 'through MPFever: 0 taken for MPFever\\'s own, 1 for a tool\\'s -> TAKEN FOR A TOOL\\'S')"),
          "the pause's action without its mark: said as a failure (a resynchronisation for nothing)")
    A.execute("fresh('host', {}, { native = true, mark = true, runloop = true }); H.sandboxtown('launcher', { role = 'host' }); run(4000)")
    check(av("has(AUTO.results, 'running, an empty TownCreate through MPFever: 1 event(s) of the native module (NONE expected: 1 taken for a tool\\'s)')"),
          "a running game's action applied by the loop: said as a failure")
    A.execute("fresh('host', {}, { native = true, mark = true, nopause = true }); H.sandboxtown('launcher', { role = 'host' }); run(4000)")
    check(av("has(AUTO.results, 'the game did not stop at a pause point in 40 s')") and av("FINISHED") == 1 and av("UILOG[#UILOG].p.speed") == 2 and av("#REQS") == 1,
          "no pause: said, the speed asked back, finished")
    A.execute("fresh('host'); G.session.pauseAt = 5; H.sandboxtown('launcher', { role = 'host' }); run(10)")
    check(av("has(AUTO.results, 'the session is paused already: inconclusive')") and av("FINISHED") == 1 and av("#REQS") == 0, "the session paused already: inconclusive, nothing sent")
    A.execute("fresh('host'); api.cmd.makeTownCreateCmd = function() error('no such town list') end; H.sandboxtown('launcher', { role = 'host' }); run(4000)")
    check(av("has(AUTO.results, 'the lone TownCreate could not be sent')") and av("has(AUTO.results, 'NO event: the native module did not see the command')") and av("FINISHED") == 1,
          "the engine refusing the empty list: said, finished")

    # the other game
    A.execute("""
        fresh('client'); H.sandboxtown('launcher', { role = 'host' }); H.sandboxtown('launcher', { role = 'host' }); run(600)
        SPEED = 0; uiRequest('makeTownCreateCmd', { n = 1, [1] = {} }); SPEED = 2      -- the host's action of the pause, applied here too
        run(60); H.sb_town('Lang', { origin = 'Lang', host = true, what = 'create' }); run(3600)
    """)
    check(av("has(LINES, 'SANDBOXTOWN client (other game): 1 town command(s) taken for MPFever\\'s own here, 0 for a tool\\'s')"),
          "the other game: it counts what its own native module told (the pause's action, not the lone command)")
    check(av("FINISHED") == 0 and av("AUTO.running") is None and av("G.sbTownOther") is None and av("LONE") == 0 and av("#SAID") == 1 and av("count('replay_failed')") == 0,
          "  it sends nothing, finishes nothing, says the host's line (H.sb_town)")

# ---------------------------------------------------------------- 6. the papers
changelog = (ROOT / "docs" / "CHANGELOG.txt").read_text(encoding="utf-8").replace("\r\n", "\n")
top = changelog[changelog.index("0.9.14 - "):changelog.index("\n0.9.13 - ")] if "0.9.14 - " in changelog and "\n0.9.13 - " in changelog else ""
check("MPFEVER_SANDBOXTOWN=0" in top and "#694" in top and "#664" in top, "the change log of 0.9.14 names it, with its switch")
regr = (ROOT / "docs" / "REGRESSIONS.md").read_text(encoding="utf-8")
check("test_sandboxtown0914.py" in regr and "MPFEVER_SANDBOXTOWN=0" in regr, "docs/REGRESSIONS.md has its row")

print()
if fails:
    print("FAILED: " + str(len(fails)))
    for f in fails:
        print("  " + f)
    sys.exit(1)
print("test_sandboxtown0914: all passed")
