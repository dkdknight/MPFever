"""Offline test of a mod's flood of skipped commands (0.9.13, issue #657: MI2N pack, mi2n_girouette.script.lua).

CF and Domenik, 2026-12-22, 111 mods, two hours: the MI2N destination signs coloured every vehicle about 40 times a second, each
time with another colour. A vehicle's Color component is one the scripts cannot read, so every game skipped every command at its
step ("mod command on entity N, which is not something with a colour here"): 146907 commands written by the host's simulation,
128797 actions relayed, 125000 lines in each game's mod.log, a 58 MB launcher log, "refused 249576" in the report's header.
Nothing of it changed a game; it only cost.
  1. C.modSkipNote (simulation): a mod's skipped command is said 3 times per mod and command, then once in 500, and its result
     carries modSkip. A player's skipped command keeps its line and has no modSkip. MPFEVER_MODSKIPLOG=1: as before.
  2. G.reportResult (interface): results with modSkip are counted and told by the lot ("act_modskip": the first, then every
     200 or after a minute), not one "act_refused" each; anything else as before.
  3. G.modNoTarget (host): a colour on an entity that exists and has no readable colour is shipped once (the proof), then not
     for 10 minutes of game time; an entity with a colour, a missing entity, another command: shipped as before.
     MPFEVER_MODNOTARGET=0: every one shipped. Not with MPFEVER_MODANYTARGET=0.
  4. The launcher's wiring (the selftest runs RunModFlood0913 for the figures).
Needs lupa (pip install lupa). Run: python tests/test_modflood0913.py
"""
import os, re, sys

try:
    import lupa.lua52 as lupa
except ImportError:
    print("lupa is not installed (pip install lupa): test skipped")
    sys.exit(0)

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(HERE, "..")
fails = []


def check(cond, name):
    print(("ok   " if cond else "FAIL ") + name)
    if not cond:
        fails.append(name)


bridge = open(os.path.join(ROOT, "mod", "mpfever_1", "content", "mpfever_bridge.script.lua"), encoding="utf-8").read().replace("\r\n", "\n")


def cut(start, end="\nend\n"):
    i = bridge.find(start)
    check(i > 0, start.split("\n")[0][:60] + " found")
    return bridge[i:bridge.index(end, i) + len(end)]


note = cut("C.modSkipN = {}\nC.modSkipNote = function(a, result)")
notarget = cut("G.modNoT = {}\nG.modNoTarget = function(p, now, hasColour)")
report = cut("function G.reportResult(r)")

L = lupa.LuaRuntime(unpack_returned_tuples=True)
L.execute('''
C, G, ENV, LOG, SENT = {}, {}, {}, {}, {}
CLOCK = 0
os.getenv = function(k) return ENV[k] end
os.clock = function() return CLOCK end
function log(s) LOG[#LOG + 1] = s end
function send(kind, t) SENT[#SENT + 1] = { kind = kind, t = t } end
function replayFailed(r, why) FAILED = (FAILED or 0) + 1 end
G.gsAnswer = function() end
''' + note + notarget + report)

# 1. the simulation's note
L.execute('''
function skip(i, tok, mod)
  local a = { uid = "CF:" .. i, fn = "makeEntitySetColorCmd", tok = tok, mod = mod, args = { 386203 } }
  local r = { uid = a.uid, fn = a.fn, success = false, err = "mod command on entity 386203, which is not something with a colour here" }
  return C.modSkipNote(a, r), r
end
''')
for i in range(1, 1201):
    took, r = L.eval("skip")(i, "mod", "mi2n_girouette.script.lua")
    if i == 1:
        check(took is True and r.modSkip == "mi2n_girouette.script.lua", "a mod's skipped command: noted, its result carries modSkip (the mod's script)")
n = len(L.eval("LOG"))
check(n == 5, "1200 skips of one mod and command: 5 lines (3, then at 500 and 1000), got %d" % n)
check("[3 of mi2n_girouette.script.lua skipped so far: from now on one line every 500]" in L.eval("LOG[3]"), "the third line says the rest is thinned out")
check("SKIPPED, mod command on entity 386203" in L.eval("LOG[1]") and "action CF:1 makeEntitySetColorCmd" in L.eval("LOG[1]"), "the line keeps the action, command and reason")
took, r = L.eval("skip")(1, "mod", "another.script.lua")
check(took is True and len(L.eval("LOG")) == n + 1, "another mod has its own count (its first line)")
took, r = L.eval("skip")(1, "t17", None)
check(took is False and r.modSkip is None, "a player's command (not a mod command): not taken, no modSkip (its own line as before)")
L.execute('ENV.MPFEVER_MODSKIPLOG = "1"')
took, r = L.eval("skip")(2000, "mod", "mi2n_girouette.script.lua")
check(took is False and r.modSkip is None, "MPFEVER_MODSKIPLOG=1: not taken (one line and one refusal each, as before)")
L.execute('ENV.MPFEVER_MODSKIPLOG = nil')

# 2. the interface's report
L.execute('''
function rep(i, modSkip, err, success)
  G.reportResult({ uid = "CF:" .. i, fn = "makeEntitySetColorCmd", success = success or false, err = err or "mod command on entity 1, which is not something with a colour here", modSkip = modSkip })
end
''')
for i in range(1, 1001):
    L.eval("rep")(i, "mi2n_girouette.script.lua")
kinds = [L.eval("SENT[%d].kind" % (i + 1)) for i in range(len(L.eval("SENT")))]
check(kinds.count("act_refused") == 0, "1000 skipped mod commands: no act_refused")
check(kinds.count("act_modskip") == 5, "told by the lot: the first, then every 200 (5 messages), got %d" % kinds.count("act_modskip"))
tot = sum(L.eval("SENT[%d].t.n" % (i + 1)) for i in range(len(kinds)))
check(tot == 801 and L.eval("SENT[#SENT].t.total") == 801, "the lots add up (801 told, 199 kept for the next lot)")
check(L.eval("SENT[1].t.mod") == "mi2n_girouette.script.lua" and L.eval("SENT[1].t.fn") == "makeEntitySetColorCmd", "with the mod and the command")
L.eval("rep")(1001, "mi2n_girouette.script.lua")
check(len(L.eval("SENT")) == 6 and L.eval("SENT[6].t.n") == 200 and L.eval("SENT[6].t.total") == 1001, "the 200th of the lot: told")
L.eval("rep")(1002, "mi2n_girouette.script.lua")
check(len(L.eval("SENT")) == 6, "one more: kept for the next lot")
L.execute("CLOCK = 61")
L.eval("rep")(1003, "mi2n_girouette.script.lua")
check(len(L.eval("SENT")) == 7 and L.eval("SENT[7].t.n") == 2, "a minute later: the lot goes with what it has")
L.eval("rep")(1, None, "not enough money")
check(L.eval("SENT[#SENT].kind") == "act_refused", "a result without modSkip: act_refused as before")
L.eval("rep")(2, None, "DESYNC unresolved: x")
check(L.eval("FAILED") == 1, "a DESYNC result still asks for the reload")
L.eval("rep")(3, "m", None, True)
check(L.eval("SENT[#SENT].kind") == "act_refused" and len(L.eval("SENT")) == 9, "a successful result: nothing sent")
L.execute('ENV.MPFEVER_MODSKIPLOG = "1"')
L.eval("rep")(4, "mi2n_girouette.script.lua")
check(L.eval("SENT[#SENT].kind") == "act_refused" and len(L.eval("SENT")) == 10, "MPFEVER_MODSKIPLOG=1: act_refused each, as before")
L.execute('ENV.MPFEVER_MODSKIPLOG = nil; LOG = {}')

# 3. the host's shipping
L.execute('''
COLOUR = {}   -- entity -> true (a readable colour), false (none), nil (not there)
function has(e) return COLOUR[e] end
function col(e, now, fn) return G.modNoTarget({ fn = fn or "makeEntitySetColorCmd", args = { e, { 1, 0, 0 } }, mod = "mi2n_girouette.script.lua" }, now, has) end
COLOUR[386203] = false; COLOUR[500] = true
''')
col = L.eval("col")
check(col(386203, 1000) is False, "a vehicle's first colour: shipped (its skip at the step is the proof)")
check(col(386203, 1025) is True and col(386203, 300000) is True and col(386203, 600999) is True, "the next ones within 10 minutes of game time: not shipped")
check(col(386203, 601000) is False, "10 minutes later: one more is shipped")
check(col(386203, 601025) is True, "then quiet again")
check(col(500, 1000) is False and col(500, 1025) is False, "an entity with a readable colour (a line): always shipped")
check(col(777, 1000) is False and col(777, 1025) is False, "an entity that is not there: shipped as before (the step decides)")
check(col(386203, 601050, "makeEntitySetNameCmd") is False, "a name: not this rule")
L.execute("COLOUR[386203] = true")
check(col(386203, 601075) is False, "the entity has a colour now: shipped")
L.execute("COLOUR[386203] = false")
check(col(386203, 601100) is False and col(386203, 601125) is True, "none again: the proof first, then quiet")
check(col(386203, 500) is False, "the game time went back (a reload): shipped again")
check(L.eval("G.modNoTarget({ fn = 'makeEntitySetColorCmd', args = { 386203 } }, 700, nil)") is False, "no reader given: shipped")
check(L.eval("G.modNoTarget({ fn = 'makeEntitySetColorCmd', args = { 386203 } }, 700, function() error('x') end)") is False, "a reader that fails: shipped")
# the #657 load: 333 vehicles, 40 commands a second for 2 hours of game time
L.execute('''
G.modNoT = {}; G.modNoTargets = 0; LOG = {}
shipped, total = 0, 0
for v = 1, 333 do COLOUR[1000 + v] = false end
for tick = 0, 7200 * 40 - 1 do
  total = total + 1
  if not col(1000 + (tick % 333) + 1, tick * 25) then shipped = shipped + 1 end
end
''')
shipped, total = L.eval("shipped"), L.eval("total")
check(total == 288000 and shipped == 333 * 12, "333 vehicles, 40 colours a second, 2 hours: %d of %d shipped (one per vehicle per 10 minutes)" % (shipped, total))
check(len(L.eval("LOG")) <= 3 + total // 1000, "and at most one log line per 1000 left out (%d lines)" % len(L.eval("LOG")))
L.execute('ENV.MPFEVER_MODNOTARGET = "0"')
check(col(1001, 99999999) is False and col(1001, 99999999 + 25) is False, "MPFEVER_MODNOTARGET=0: every one shipped, as before")
L.execute('ENV.MPFEVER_MODNOTARGET = nil; ENV.MPFEVER_MODANYTARGET = "0"')
check(col(1001, 99999999 + 50) is False, "MPFEVER_MODANYTARGET=0 (the step asks for a line): not this rule")

# 4. the wiring
check("if not C.modSkipNote(a, result) then log(" in bridge, "executeActionOnce: the mod path's skip goes through C.modSkipNote")
i = bridge.find("local function executeActionOnce(")
check(0 < bridge.find("C.modSkipNote = function") < i, "C.modSkipNote is defined before executeActionOnce")
check("or G.modNoTarget(p, gameTime(), function(x)" in bridge and "api.type.ComponentType.COLOR) ~= nil" in bridge, "the host's shipping loop asks G.modNoTarget with the Color component, as the step does")
j = bridge.find("or G.modNoTarget(p, gameTime()")
check(bridge.rfind("G.modSkip(p, gameTime()", 0, j) > 0 and bridge.rfind("G.modPingPong(p, gameTime())", 0, j) > 0, "after G.modSkip and G.modPingPong")
main = open(os.path.join(ROOT, "launcher", "MainForm.cs"), encoding="utf-8-sig").read()
check('case "act_modskip":' in main and "actModSkipped += n;" in main, "the launcher counts act_modskip apart")
check("ModActLogged(modAct, modActs)" in main, "the launcher thins out the mod actions' lines")
check("actModSkipped = modActs = 0;" in main, "the counts start again with the session")
share = open(os.path.join(ROOT, "launcher", "ReportShare.cs"), encoding="utf-8-sig").read()
check('", refused " + actRefused + ModSkippedText(actModSkipped)' in share, "the report's header has the count apart from \"refused\"")
st = open(os.path.join(ROOT, "launcher", "SelfTest.cs"), encoding="utf-8-sig").read()
check("ok &= RunModFlood0913();" in st, "the selftest runs RunModFlood0913")

print()
if fails:
    print("FAILED: " + ", ".join(fails))
    sys.exit(1)
print("ALL PASS")
