"""Offline test: under Wine/Proton the Steam core takes the connections' states through Steam's own callback 1221, never through a
function given per connection (0.9.8, issues #551 #552 #553; native/mpf_steamnet.cpp, StatusCallback).

Three Linux players' games closed as they joined a friend by a Steam invitation: an access violation in kernelbase called by
Proton's lsteamclient.dll, on the Steam core's own thread, the return address right after its ISteamNetworkingSockets::RunCallbacks
call (the last line of native.log: "c288-1 connecting to steam-..."). That call runs the status function MPFever gave per
connection (option 201, Callback_ConnectionStatusChanged); Proton's bridge crashed calling it. Steam's ordinary callbacks work there
(the invitations' 337 logged "steam: join requested by a friend" just before). Now, under Wine (ntdll's wine_get_version):
  - an object laid out as Steam's CCallbackBase is registered for 1221 (SteamNetConnectionStatusChangedCallback_t), run by the
    game's SteamAPI_RunCallbacks, into the same ring as before;
  - no connection or listen socket gets option 201, and the loop no longer calls RunCallbacks; the 250 ms poll stays;
  - MPFEVER_WINESTEAMCB=0: as before; MPFEVER_FORCEWINE=1: the Wine way on Windows (tests). Windows: unchanged.
native/steamnet_test.py mock runs the whole mock suite a second time with MPFEVER_FORCEWINE=1 (the stand-in for Steam runs the
registered object from a thread of its own, as the game's main thread would): host, joins, IP mode, self-tests, closes all pass,
no option 201 was seen, RunCallbacks never called. This test checks the code and that the mock case is there (the mock needs the
C++ build: native/steamnet_test_build.bat).
Run: python tests/test_proton551.py
"""
import os, sys

HERE = os.path.dirname(os.path.abspath(__file__))
N = os.path.join(HERE, "..", "native")
core = open(os.path.join(N, "mpf_steamnet.cpp"), encoding="utf-8").read().replace("\r\n", "\n")
mock = open(os.path.join(N, "steamnet_mock.cpp"), encoding="utf-8").read().replace("\r\n", "\n")
mt = open(os.path.join(N, "steamnet_test.py"), encoding="utf-8").read().replace("\r\n", "\n")
fails = []


def check(cond, name):
    print(("ok   " if cond else "FAIL ") + name)
    if not cond:
        fails.append(name)


# the object Steam runs: CCallbackBase's virtual layout (Run, Run with the call, GetCallbackSizeBytes; flags; id), as JoinCallback
cls = core[core.index("class StatusCallback {"):]
cls = cls[:cls.index("static bool g_viaSteamCb")]
check(cls.index("virtual void Run(void* param);") < cls.index("virtual void Run(void* param, bool ioFailure, u64 call);")
      < cls.index("virtual int GetCallbackSizeBytes();") < cls.index("u8 flags;") < cls.index("int id;"),
      "the callback object has CCallbackBase's layout")
check("void StatusCallback::Run(void* param) { if (param) OnStatusChanged((SnStatusChanged*)param); }" in cls,
      "  it puts the state into the same ring as the function per connection")
check("int StatusCallback::GetCallbackSizeBytes() { return (int)sizeof(SnStatusChanged); }" in cls, "  of the struct's size (712)")
check('GetProcAddress(n, "wine_get_version") != 0' in core and 'GetEnvironmentVariableA("MPFEVER_FORCEWINE", v, 3) > 0' in core,
      "Wine is told by ntdll's wine_get_version (MPFEVER_FORCEWINE=1 for tests)")
start = core[core.index('extern "C" bool MpfSteamNetStart('):]
check("if (UnderWine()) {" in start and 'GetProcAddress(sa, "SteamAPI_RegisterCallback")' in start
      and "if (!off && reg) { reg(&g_statusCb, 1221); g_viaSteamCb = true; }" in start, "under Wine: registered for 1221 at the start")
check('GetEnvironmentVariableA("MPFEVER_WINESTEAMCB", dv, 3) > 0 && dv[0] == \'0\'' in start, "  MPFEVER_WINESTEAMCB=0: as before")
check("if (!g_viaSteamCb) put(201, 5).v.p = (void*)&OnStatusChanged;" in core, "no option 201 when the states come from Steam's callback")
check(core.count("put(201,") == 1, "  option 201 is given nowhere else")
loop = core[core.index("static DWORD WINAPI SteamNetThread(void*)"):]
loop = loop[:loop.index("\n}\n")]
check("if (!g_viaSteamCb) F.runCallbacks(g_sockets);" in loop and loop.count("runCallbacks") == 1,
      "the loop calls RunCallbacks only without Steam's callback")
check("PollInfo();" in loop, "the poll of every tracked connection stays")
check("EXP void SteamAPI_RegisterCallback(void* cb, int id)" in mock and "g_reg1221->Run(&s);" in mock
      and "static DWORD WINAPI GameThread(void*)" in mock, "the stand-in for Steam runs a registered 1221 from the game's thread")
check('env=dict(os.environ, MPFEVER_FORCEWINE="1")' in mt and '"mock", "wine"' in mt, "steamnet_test.py mock runs the suite the Wine way too")
for what in ("Wine: no connection was given a status function", "Wine: the loop never called RunCallbacks",
             "Wine: the states came through the game's callbacks", "not Wine: option 201 and RunCallbacks, as before"):
    check(what in mt, "steamnet_test.py mock: " + what)

print(f"\n{len(fails)} failure(s)" if fails else "\nall passed")
sys.exit(1 if fails else 0)
