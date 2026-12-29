"""Offline test (0.9.14, R2, #666 #667): two actions of one player at the same step are replayed in that player's order
(G.sameStepOrderOn, G.sameStepFirst and runNativeReplays in mod/mpfever_1/content/mpfever_bridge.script.lua, switch
MPFEVER_SAMESTEPORDER).

laura's host and rafael, 0.9.13, 2026-12-24: rafael placed an asset (rafael#4:150) and made a build (rafael#4:151), both applied
on his game at t=38685800, in that order. On the host the build went to the engine a step before its time, as the simulation
came to it ("REPLAY SEND rafael#4:151 at=38685800 now=38685600"; a native build may, since 0.8), and the asset, which only goes
at its step, after it ("NATIVE REPLAY rafael#4:150: due at t=38685800, the replay before it still under way"): what the two made
was numbered the other way round on the host, and the games drifted.

The real runNativeReplays, the queue's order (before) and G.sameStepFirst are run through lupa, frame after frame, the engine
answering each replay a few frames after it is handed over:
  - MPFEVER_SAMESTEPORDER=0 (as before): the build is handed to the engine before the asset (the bug, reproduced);
  - now: the asset first, then the build, both at their step; said once in the log; the same with a terrain edit before the build;
  - a build made BEFORE the asset still goes before its step, as before; so does a build of the next step, and a build of
    another player at the same step (their own rules: G.sameStepWait, G.terrainWaitsBuilds);
  - at its step nothing of this holds a build back (an asset kept there for another reason does not block it: as before).
Needs lupa (pip install lupa). Run: python tests/test_assetorder0914.py
"""
import os, re, sys

try:
    import lupa.lua52 as lupa
except ImportError:
    print("lupa is not installed (pip install lupa): test skipped")
    sys.exit(0)

HERE = os.path.dirname(os.path.abspath(__file__))
BRIDGE = os.path.join(HERE, "..", "mod", "mpfever_1", "content", "mpfever_bridge.script.lua")
fails = []


def check(name, cond, got=""):
    print(f"{'ok  ' if cond else 'FAIL'} {name}" + (f": {got}" if got != "" and not cond else ""))
    if not cond:
        fails.append(name)


MOCK = r'''
ENV = {}
os.getenv = function(k) return ENV[k] end
STEP = 200
NOW = 0
WILLSTAND = false                           -- the simulation is about to stand at the step asked (G.nstopWillStand)
LOGS = {}
function log(s) LOGS[#LOGS + 1] = s end
function gameTime() return NOW end
function gameSpeed() return 4 end
function pumpTerrain() end
function pumpCompanies() end
HANDED = {}                                 -- the replays handed to the engine: { name, the interface's clock then }
local function hand(a) HANDED[#HANDED + 1] = { uid = a.uid, now = NOW }; G.replayOut = (G.replayOut or 0) + 1; ANSWER_AT = G.frames + 4 end
function replayNative(a, i) hand(a) end
function replayAssets(a) hand(a) end
function replayTerrain(a) HANDED[#HANDED + 1] = { uid = a.uid, now = NOW }; G.terrainBusy = { a = a }; TERRAIN_AT = G.frames + 4 end
function withActor(who, f, ...) return f(...) end
function PL(a) return nil end
function nativeArrived(a) end
function replayFailed(a, why) error("replayFailed " .. tostring(a.uid) .. " " .. tostring(why)) end
function shortErr(e) return tostring(e) end
function toSim() end
STILL = {}                                  -- names kept by G.sendStillWait (the engine not proven still)
G = { frames = 100, nativeQueue = {}, session = {}, pt = { of = {} }, preUsed = {}, gateStats = { replays = 0 },
  joinTurn = function() return nil end, reallyPaused = function() return false end,
  nstopWillStand = function(at) return WILLSTAND end,
  replayQueueBusy = function() return (G.replayOut or 0) > 0 end,
  sameStepWait = function() return false end, sendStillWait = function(a) return STILL[a.uid] == true end,
  ownerWait = function() return false end, brokenWait = function() return false end,
  brokenSkip = function() return false end, lateSkip = function() return false end, ownerSkip = function() return false end,
  gateOn = function() return false end, ptStray = function() end, pauseNewNote = function() end,
  alreadyBuilt = function() return false end, costKind = function() return nil end, simStill = function() return true end,
  lagStart = function() end, ptKey = function(o, id) return tostring(o) .. ":" .. tostring(id) end }
function FRAME()
  G.frames = G.frames + 1
  if ANSWER_AT and G.frames >= ANSWER_AT then G.replayOut = 0; ANSWER_AT = nil end
  if TERRAIN_AT and G.frames >= TERRAIN_AT then G.terrainBusy = nil; TERRAIN_AT = nil end
  runNativeReplays()
end
'''

T = 38685800


def main():
    src = open(BRIDGE, encoding="utf-8").read().replace("\r\n", "\n")
    m_b = re.search(r"^local function before\(x, y\)\n.*?^end\n", src, re.S | re.M)
    m_f = re.search(r"^G\.sameStepOrderOn = function\(\).*?^G\.sameStepFirst = function\(a, kept\)\n.*?^end\n", src, re.S | re.M)
    m_r = re.search(r"^local function runNativeReplays\(\)\n.*?^end\n", src, re.S | re.M)
    check("the queue's order, G.sameStepFirst and runNativeReplays found in the bridge", bool(m_b and m_f and m_r))
    if not (m_b and m_f and m_r):
        return 1
    rn = m_r.group(0)
    i_due = rn.find("local due = a.at <= now or (a.native and not G.reallyPaused(a, seq) and")
    i_rule = rn.find("if due and a.at > now and G.sameStepFirst ~= nil and G.sameStepFirst(a, kept) then due = false end")
    i_keep = rn.find("if #keep > nKept then kept = a end")
    check("runNativeReplays: the rule right after the early send is decided, only before the build's step; the entry kept last noted at the loop's end",
          0 < i_due < i_rule < i_keep and "local nKept = #keep" in rn[:i_due] and rn.find("G.nativeQueue = keep") > i_keep)

    def runtime(env=None):
        L = lupa.LuaRuntime(unpack_returned_tuples=True)
        L.execute(MOCK)
        for k, v in (env or {}).items():
            L.execute('ENV["%s"] = "%s"' % (k, v))
        L.execute(m_b.group(0).replace("local function before", "function before", 1))
        L.execute(m_f.group(0))
        L.execute(rn.replace("local function runNativeReplays", "function runNativeReplays", 1))
        return L, L.eval("function(code) return assert(load(code))() end")

    def play(env, queue, still=None, frames_before=3, frames_at=30):
        """The entries are in the queue a step before T; the interface sees T - 200 for some frames (the simulation coming to
        T), then T. Returns the replays handed to the engine [(name, steps before T)], and the Lua state."""
        L, run = runtime(env)
        run("NOW = %d; WILLSTAND = true; G.nativeQueue = { %s }" % (T - 200, queue))
        if still:
            run('STILL["%s"] = true' % still)
        for _ in range(frames_before):
            run("FRAME()")
        run("NOW = %d" % T)
        for _ in range(frames_at):
            run("FRAME()")
        h = L.eval("HANDED")
        return [(h[i]["uid"], (T - h[i]["now"]) // 200) for i in range(1, len(h) + 1)], L

    ASSET = '{ fn = "assetBuild", native = true, uid = "rafael#4:150", origin = "rafael#4", oseq = 150, at = %d, args = {} }' % T
    BUILD = '{ fn = "proposal", native = true, uid = "rafael#4:151", origin = "rafael#4", oseq = 151, at = %d, args = {} }' % T

    got, L = play({"MPFEVER_SAMESTEPORDER": "0"}, BUILD + ", " + ASSET)
    check("MPFEVER_SAMESTEPORDER=0: the build goes a step before its time and the asset after it (the bug, as on laura's host)",
          got == [("rafael#4:151", 1), ("rafael#4:150", 0)], got)
    got, L = play({}, BUILD + ", " + ASSET)
    check("now: the asset first, then the build, both at their step, as on rafael's game", got == [("rafael#4:150", 0), ("rafael#4:151", 0)], got)
    logs = [L.eval("LOGS[%d]" % i) for i in range(1, int(L.eval("#LOGS")) + 1)]
    said = [l for l in logs if l.startswith("NATIVE REPLAY rafael#4:151: not sent before its step t=%d: rafael#4:150 (assetBuild)" % T)]
    check("  said once in the log, with both names", len(said) == 1, [l for l in logs if "not sent" in l])
    check("  the queue is empty in the end", L.eval("#G.nativeQueue") == 0)

    EDIT = '{ fn = "terrainEdit", native = true, uid = "rafael#4:150", origin = "rafael#4", oseq = 150, at = %d, args = {} }' % T
    got, L = play({}, BUILD + ", " + EDIT)
    check("a terrain edit of the same player made before the build: the edit first, then the build", [g[0] for g in got] == ["rafael#4:150", "rafael#4:151"] and got[0][1] == 0, got)

    # as before wherever the player's order does not ask for it
    B0 = '{ fn = "proposal", native = true, uid = "rafael#4:149", origin = "rafael#4", oseq = 149, at = %d, args = {} }' % T
    for name, env in (("now", {}), ("as before", {"MPFEVER_SAMESTEPORDER": "0"})):
        got, L = play(env, ASSET + ", " + B0)
        check(f"{name}: a build made before the asset goes a step before its time, the asset at its step", got == [("rafael#4:149", 1), ("rafael#4:150", 0)], got)
    NEXT = '{ fn = "proposal", native = true, uid = "rafael#4:152", origin = "rafael#4", oseq = 152, at = %d, args = {} }' % (T + 200)
    a, _ = play({}, ASSET + ", " + NEXT, frames_at=0)
    b, _ = play({"MPFEVER_SAMESTEPORDER": "0"}, ASSET + ", " + NEXT, frames_at=0)
    # (handed over while the interface shows T - 200, the simulation said to come to its step)
    check("a build of the next step: as before (not held back by an asset of the step before)", a == b and a == [("rafael#4:152", 1)], (a, b))
    OTHER = '{ fn = "proposal", native = true, uid = "zoe:7", origin = "zoe", oseq = 7, at = %d, args = {} }' % T
    a, _ = play({}, ASSET + ", " + OTHER)
    b, _ = play({"MPFEVER_SAMESTEPORDER": "0"}, ASSET + ", " + OTHER)
    check("another player's build of the same step: as before (the players' own rules)", a == b and a[0] == ("zoe:7", 1), (a, b))
    ONLY = play({}, BUILD)[0]
    check("a build alone: a step before its time, as before", ONLY == [("rafael#4:151", 1)], ONLY)

    # at its step the rule holds nothing back
    a, La = play({}, BUILD + ", " + ASSET, still="rafael#4:150")
    b, Lb = play({"MPFEVER_SAMESTEPORDER": "0"}, BUILD + ", " + ASSET, still="rafael#4:150", frames_before=0)
    check("at its step a build is never held by this (an asset kept there for another reason: the build goes, as before)",
          a == [("rafael#4:151", 0)] and b == [("rafael#4:151", 0)] and La.eval("#G.nativeQueue") == 1, (a, b))

    # the function by itself
    L, run = runtime()
    run('A = { uid = "p:2", origin = "p", at = 1000 }')
    check("nothing kept before it: goes", run("return G.sameStepFirst(A, nil)") is False)
    check("an entry of the same player and step kept before it: waits", run('return G.sameStepFirst(A, { uid = "p:1", origin = "p", at = 1000, fn = "assetBuild" })') is True)
    check("  of another step: goes", run('return G.sameStepFirst(A, { uid = "p:1", origin = "p", at = 800, fn = "assetBuild" })') is False)
    check("  of another player: goes", run('return G.sameStepFirst(A, { uid = "q:1", origin = "q", at = 1000, fn = "assetBuild" })') is False)
    run("G.sameStepFirst(A, { uid = 'p:1', origin = 'p', at = 1000, fn = 'assetBuild' })")
    check("  logged once for a build, counted", L.eval("#LOGS") == 1 and L.eval("G.sameStepHeld") == 1, L.eval("#LOGS"))
    L, run = runtime({"MPFEVER_SAMESTEPORDER": "0"})
    check("MPFEVER_SAMESTEPORDER=0: goes, nothing logged",
          run('return G.sameStepFirst({ uid = "p:2", origin = "p", at = 1000 }, { uid = "p:1", origin = "p", at = 1000 })') is False and L.eval("#LOGS") == 0)

    print(f"\n{len(fails)} failure(s)" if fails else "\nall passed")
    return 1 if fails else 0


if __name__ == "__main__":
    sys.exit(main())
