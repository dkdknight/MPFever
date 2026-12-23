"""Offline test: a batch of a game script's commands is not counted as a build to replay (0.9.13, #644; C.actionMakesProposal in
mpfever_common.lua, MPFEVER_BATCHCOUNT).

#644 (Sven and Gregory, 2026-12-20 19:13:46, the mod Movable Switch Blades: 936 bursts of 48 makeCustomEntityCreateCmd in the
session). A burst goes as one action, "mpfBatch" (0.8.11). C.makesProposal("mpfBatch") is true, so every burst left one replay
expected at its game time (st.replay.n), which nothing ever used: a custom entity command builds nothing (0.7.11, #156). Sven's
own track (Sven:129, shipped at the click for t=1371800) was released at the step where two of Gregory's bursts were applied:
"build at t=1371800 taken as a replay (1 more expected at this time)". Never acknowledged as built, it was judged "built nowhere
here" 151 frames later, although the host had built it (build ids t=1371800: 11 segments), and Gregory's game, which had built
its copy, was resynchronised ("built here from its copy, refused by its builder's engine").
  - a batch of custom entity commands (or of events, names...) is no build to replay;
  - a batch holding a command that can build still counts; an action alone is judged as before;
  - MPFEVER_BATCHCOUNT=1: a batch always counts, as before;
  - the six places of the bridge that count, take back or announce a replay ask C.actionMakesProposal.
Needs lupa. Run: python tests/test_batchcount0913.py
"""
import os
import sys

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
CONTENT = os.path.join(ROOT, "mod", "mpfever_1", "content")
com = open(os.path.join(CONTENT, "mpfever_common.lua"), encoding="utf-8").read().replace("\r\n", "\n")
bridge = open(os.path.join(CONTENT, "mpfever_bridge.script.lua"), encoding="utf-8").read().replace("\r\n", "\n")
fails = []


def check(cond, name):
    print(("ok   " if cond else "FAIL ") + name)
    if not cond:
        fails.append(name)


i = com.index("local NO_PROPOSAL_PREFIXES = {")
j = com.index("function C.actionMakesProposal(a)")
blk = com[i:com.index("\treturn false\nend\n", j) + len("\treturn false\nend\n")]
check('os.getenv("MPFEVER_BATCHCOUNT") == "1"' in blk, "the switch MPFEVER_BATCHCOUNT=1 (as before)")
for needle, what in (
        ("if C.actionMakesProposal(a) then\n\t\t\t\t\t\tst.replay = { at = now", "the simulation's count of a replay"),
        ("if C.actionMakesProposal(a) and not r.success then", "the refused action's signatures"),
        ("if C.actionMakesProposal(a) and not r.success and st.replay and st.replay.at == now and st.replay.n > 0 then", "the count taken back"),
        ("a.fn == nil or not C.actionMakesProposal(a) then return end", "the lead's due times"),
        ("if C.actionMakesProposal(a) then\n\t\t\t\t\tlocal okg, sig = pcall(C.buildSig", "the paused action's announcement"),
        ('if C.actionMakesProposal(a) and os.getenv("MPFEVER_PAUSEDUNUSED") ~= "0" then', "the paused action's count")):
    check(bridge.count(needle) == 1, "bridge: " + what + " asks C.actionMakesProposal")
check("C.makesProposal(a.fn)" not in bridge, "bridge: no place left that judges an action by its name alone")
try:
    import lupa.lua52 as lupa
except ImportError:
    lupa = None
    print("lupa is not installed: the Lua part skipped")
if lupa:
    BURST = ('{ fn = "mpfBatch", args = { n = 1, { ' + ", ".join(
        '{ fn = "makeCustomEntityCreateCmd", id = %d, args = { n = 1, 45728 } }' % k for k in range(1, 49)) + ' } } }')
    for env, counted in ((None, False), ("1", True)):
        L = lupa.LuaRuntime(unpack_returned_tuples=True)
        L.execute("ENV = {}; os.getenv = function(k) return ENV[k] end; C = {}")
        if env:
            L.execute('ENV.MPFEVER_BATCHCOUNT = "1"')
        L.execute(blk)
        tag = "MPFEVER_BATCHCOUNT=1: " if env else ""
        check(L.eval("C.actionMakesProposal(%s)" % BURST) is counted, tag + "Gregory's burst of 48 custom entity commands "
              + ("counted, as before" if counted else "is no build to replay"))
        check(L.eval('C.actionMakesProposal({ fn = "mpfBatch", args = { n = 1, { { fn = "makeScriptingSendEventCmd", args = {} }, '
                     '{ fn = "makeEntitySetNameCmd", args = {} } } } })') is counted, tag + "a batch of events and names alike")
        check(L.eval('C.actionMakesProposal({ fn = "mpfBatch", args = { n = 1, { { fn = "makeCustomEntityCreateCmd", args = {} }, '
                     '{ fn = "makeCustomVehicleCreateOrUpdateCmd", args = {} } } } })') is True, tag + "a batch with a command that can build counts")
        check(L.eval('C.actionMakesProposal({ fn = "mpfBatch" })') is counted, tag + "a batch without a list")
        check(L.eval('C.actionMakesProposal({ fn = "makeWorldBuildProposalCmd", args = {} })') is True, tag + "a build counts")
        check(L.eval('C.actionMakesProposal({ fn = "makeVehicleBuyCmd" })') is False and L.eval('C.actionMakesProposal({ fn = "makeCustomEntityCreateCmd" })') is False,
              tag + "a purchase, a custom entity alone: not counted, as before")
        check(L.eval("C.actionMakesProposal(nil)") is False, tag + "no action: no build")
        # the session's sequence at t=1371800: two bursts applied, then the player's own build captured
        n = L.eval("""(function()
            local n = 0
            for _ = 1, 2 do if C.actionMakesProposal(%s) then n = n + 1 end end
            return n end)()""" % BURST)
        check(n == (2 if counted else 0), tag + "after Gregory#3:112 and :113, %d replay(s) expected at t=1371800: Sven's own build is %s"
              % (n, "taken as a replay" if counted else "captured as his"))
print(f"\n{len(fails)} failure(s)" if fails else "\nall passed")
sys.exit(1 if fails else 0)
