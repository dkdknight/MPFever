"""Offline test (0.9.8, #562): a player joining a paused game no longer waits 30 s for each turn of the paused actions its savegame
has already (G.staleDrop and G.ptTicket in mpfever_bridge.script.lua, switch MPFEVER_STALETURNS).

Pascal joined Pierre's paused game: the savegame (t=3200800) had Pierre's paused actions 384-401 (a mod's events, stamped
3199600). Pascal's game left them out after its load, but their turns of the pause are keyed "a<oseq>@<time>" (G.actTurnId), not
by the action's id, and the host announced each turn only after its action (in.log: act Pierre:384, then nat_ticket a384@3199600
seq 382). The turns were never passed over: the next paused build waited 30 s for each of turns 382-386 ("paused build turn 382
never applied here in 30 s: skipped (desync risk)"), minutes of a frozen game.
The real functions are taken from the bridge and run through lupa:
  - MPFEVER_STALETURNS=0: after the stale actions and their turns, turn 387 is not free to go (the bug, reproduced);
  - now: it goes at once; each skipped turn is logged;
  - a turn announced BEFORE its action is left out is passed over too;
  - a turn of an action that was NOT left out still holds the next ones (the order of the pause kept).
Needs lupa. Run: python tests/test_staleturns098.py
"""
import os, re, sys

try:
    import lupa.lua52 as lupa
except ImportError:
    print("lupa is not installed (pip install lupa): test skipped")
    sys.exit(0)

HERE = os.path.dirname(os.path.abspath(__file__))
src = open(os.path.join(HERE, "..", "mod", "mpfever_1", "content", "mpfever_bridge.script.lua"), encoding="utf-8").read().replace("\r\n", "\n")
fails = []


def check(name, cond, got=""):
    print(f"{'ok  ' if cond else 'FAIL'} {name}" + (f": {got}" if got != "" and not cond else ""))
    if not cond:
        fails.append(name)


def grab(pat):
    m = re.search(pat, src, re.S | re.M)
    check("found: " + pat.split("=")[0].strip("^\\"), m is not None)
    if not m:
        sys.exit(1)
    return m.group(0)


parts = [
    grab(r"^G\.ptKey = function\(origin, id\).*?\n"),
    grab(r"^G\.staleTurnsOn = function\(\).*?\n"),
    grab(r"^G\.ptStrayOn = function\(\).*?\n"),
    grab(r"^G\.ptTicket = function\(origin, id, seq\)\n.*?^end\n"),
    grab(r"^G\.ptAdvance = function\(\)\n.*?^end\n"),
    grab(r"^G\.ptMayGo = function\(seq\)\n.*?^end\n"),
    grab(r"^G\.actTurnId = function\(a\).*?\n"),
    grab(r"^G\.staleDrop = function\(kind, p, before\)\n.*?^end\n"),
]
BEFORE, AT = 3200800, 3199600


def runtime(off=False):
    L = lupa.LuaRuntime(unpack_returned_tuples=True)
    L.execute("""
ENV = {}
os = { getenv = function(k) return ENV[k] end }
LOG = {}
log = function(s) LOG[#LOG + 1] = s end
send = function() end
G = { pt = { next = 1, done = 0, of = {}, skip = {}, seen = false }, frames = 100 }
""" + "".join(parts))
    run = L.eval("function(code) return assert(load(code))() end")
    if off:
        run("ENV.MPFEVER_STALETURNS = '0'")
    return run


def act(n):
    return "{ uid = 'Pierre:%d', id = %d, oseq = %d, origin = 'Pierre', at = %d, paused = true, fn = 'makeScriptingSendEventCmd' }" % (n, n, n, AT)


def pascal(run, ticket_first=False):
    # as in Pascal's in.log: each action, then the host's turn for it (seq = oseq - 2)
    for n in range(384, 389):
        if ticket_first:
            run("G.ptTicket('Pierre', 'a%d@%d', %d)" % (n, AT, n - 2))
            run("return G.staleDrop('act', %s, %d)" % (act(n), BEFORE))
        else:
            run("return G.staleDrop('act', %s, %d)" % (act(n), BEFORE))
            run("G.ptTicket('Pierre', 'a%d@%d', %d)" % (n, AT, n - 2))


run = runtime(off=True)
pascal(run)
check("MPFEVER_STALETURNS=0: turn 387 waits for the stale turns 382-386 (the bug)", run("return G.ptMayGo(387)") is False,
      run("return G.pt.done"))

run = runtime()
pascal(run)
check("now: turn 387 goes at once", run("return G.ptMayGo(387)") is True, run("return G.pt.done"))
check("  every stale turn passed over (done 386)", run("return G.pt.done") == 386, run("return G.pt.done"))
check("  logged", run("for _, l in ipairs(LOG) do if l:find('turn 384 of an action the savegame loaded has already', 1, true) then return true end end return false"))

run = runtime()
pascal(run, ticket_first=True)
check("a turn announced before its action is left out: passed over too", run("return G.ptMayGo(387)") is True, run("return G.pt.done"))

run = runtime()
pascal(run)
run("G.ptTicket('Pierre', 'a402@%d', 387)" % (BEFORE))
check("a turn of an action not left out (387) still holds the next one (388)", run("return G.ptMayGo(388)") is False)
check("  and that turn itself may go once the stale ones are passed over", run("return G.ptMayGo(387)") is True)

print(f"\n{len(fails)} failure(s)" if fails else "\nall passed")
sys.exit(1 if fails else 0)
