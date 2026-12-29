"""Offline test (0.9.14, R3, #666 #667): the terrain tool against a scheduled pause (G.pauseStopOn, G.pauseLeadOn, G.pauseLead,
G.pauseKeepsHold and G.pauseSet, H.session, runPausedActions, pacing and otherLeads in
mod/mpfever_1/content/mpfever_bridge.script.lua, switch MPFEVER_PAUSELEAD).

laura's host with rafael and others, 0.9.13, 2026-12-24: 3 strokes of 473 of a terrain tool were applied late on the host, each
at a pause; "terrain" apart, every game reloaded.
 (1) Stroke 385 was received 12 steps before its time and the host held for it. The pause's step was then sent to the simulation
     as its own stop, in place of the stroke's: the simulation no longer stopped itself at the stroke's step, and in the frame
     the native stop point left it (see tests/test_terrainhold0914.py) a batch made its steps. Now a terrain edit waiting for a
     step before the pause's keeps the simulation's stop; the pause's step goes to the simulation once that hold is over. ON.
 (2) Strokes 387 and 388 were received 2 steps before their time: the lead (the others stay behind the game that holds a terrain
     tool) was dropped as soon as the pause was scheduled, the leader still making strokes on its way to the pause's step. With
     MPFEVER_PAUSELEAD=1 the lead of a terrain tool picked or used in the last seconds lasts until the leader's clock is at the
     pause's step. OFF by default: it changes when a game reaches a pause while another one has a terrain tool in hand, and has
     not been tried in a game.

The real code is run through lupa on the model of tests/pausemodel0914.py (with MPFEVER_TERRAINHOLD=0, so that this fix is the
only one at work):
  - (1) MPFEVER_PAUSELEAD=0 (as before): the cells land a batch late (the bug, reproduced); now: at the stroke's time, at 1x, 2x
    and 4x, in every phase of the handshake; the simulation gets the stroke's step, then the pause's step once, after the
    cells; the game reaches the pause's step and the simulation stops itself there;
  - (1) nothing else: with no terrain edit waiting before the pause's step (no hold, a build's hold, an edit of a pause, an edit
    past the pause's step) the pause's step goes to the simulation at once, and every command sent is the same as with
    MPFEVER_PAUSELEAD=0; a hold that moves to the pause's step, and a resume, leave nothing owed;
  - (2) off by default: pacing gives the same stop point and speed as with MPFEVER_PAUSELEAD=0 in every case tried, otherLeads
    is false with a pause;
  - (2) MPFEVER_PAUSELEAD=1: the follower stays behind a leader whose terrain tool was used in the last seconds until that
    leader's clock is at the pause's step, then comes up to it; the leader keeps its lead until it stands there; not for a tool
    picked a while ago, not for a construction tool (BUILDLEAD); nothing changes without a pause or without a lead;
  - (2) two games, the real pacing on both, the clocks 3 to 9 frames old: with it the follower is never closer than 7 steps
    (4x) behind the leader's clock before the leader stands at the pause's step, as before the pause was asked for (without it:
    closer), and both games stand at the pause's step in the end, at 1x, 2x and 4x.
Needs lupa (pip install lupa). Run: python tests/test_pauselead0914.py
"""
import os, random, sys

try:
    import lupa.lua52 as lupa  # noqa: F401
except ImportError:
    print("lupa is not installed (pip install lupa): test skipped")
    sys.exit(0)

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import pausemodel0914 as M  # noqa: E402

STEP = 200
fails = []


def check(name, cond, got=""):
    print(f"{'ok  ' if cond else 'FAIL'} {name}" + (f": {got}" if got != "" and not cond else ""))
    if not cond:
        fails.append(name)


def late(src, env, **kw):
    g, at, p_at = M.scenario(src, env, **kw)
    t = g.landed.get("maker#1:205")
    return None if t is None else (t - at) // STEP


def sent_log(src, env, **kw):
    """Every command the interface sent in the scenario, in order (name, value), and the game."""
    g = None
    out = []
    orig = M.Game.frame

    def frame(self, f, *a, **k):
        r = orig(self, f, *a, **k)
        s = self.L.eval("SENT")
        for i in range(1, len(s) + 1):
            out.append((s[i]["name"], s[i]["at"]))
        return r
    M.Game.frame = frame
    try:
        g, at, p_at = M.scenario(src, env, **kw)
    finally:
        M.Game.frame = orig
    return out, g, at, p_at


def main():
    src = M.source()
    P = M.pieces(src)
    need = ("nativeHoldAt", "runPausedActions", "pacing", "pause", "session", "otherLeads")
    check("the pause's functions, H.session's line, runPausedActions, pacing and otherLeads found in the bridge", all(P[k] for k in need))
    if not all(P[k] for k in need):
        return 1
    check("H.session hands the session's pause to G.pauseSet", "G.pauseSet(p.pauseAt)" in P["session"])
    rp = P["runPausedActions"]
    check("runPausedActions sends the pause's step when the hold before it is over, and owes nothing once a hold is at that step",
          'elseif G.simStopKept ~= nil and G.simStopKept == G.session.pauseAt then' in rp and "if G.simStopKept ~= nil and minAt >= G.simStopKept then G.simStopKept = nil end" in rp)
    pc = P["pacing"]
    check("pacing: both sides of a lead ask G.pauseLead with a pause scheduled",
          "if (s.pauseAt == nil or (G.pauseLead ~= nil and G.pauseLead(theirs, pc.t))) and theirs > mine then" in pc
          and "elseif (s.pauseAt == nil or (G.pauseLead ~= nil and G.pauseLead(mine, now))) and mine > theirs then" in pc)

    T2OFF = {"MPFEVER_TERRAINHOLD": "0"}                       # (this fix alone)
    OLD = dict(T2OFF, MPFEVER_PAUSELEAD="0")
    NEW = dict(T2OFF)
    LEAD = dict(T2OFF, MPFEVER_PAUSELEAD="1")

    # ---- (1) the simulation's stop kept
    before = [late(src, OLD, hitch=True, phase=ph) for ph in range(12)]
    check("(1) MPFEVER_PAUSELEAD=0: the pause scheduled while the stroke waits, the cells land a batch late (the bug)", all(x == 4 for x in before), before)
    bad = []
    for env in (NEW, LEAD):
        for speed in (1, 2, 4):
            for margin in (speed, 12, 24):
                for pause in ("after", "before"):
                    for kw in ([dict(hitch=True, phase=ph) for ph in (0, 3, 6, 9)] + [dict(period=1)]):
                        x = late(src, env, speed=speed, margin=margin, pause=pause, **kw)
                        if x != 0:
                            bad.append((env.get("MPFEVER_PAUSELEAD"), speed, margin, pause, kw, x))
    check("(1) now (and with =1): the cells land at the stroke's time at 1x, 2x and 4x, in every phase of the handshake", not bad, bad[:6])

    # (with both fixes, as shipped: without MPFEVER_TERRAINHOLD the frame the stroke becomes due in is taken for the hold's end,
    # the pause's step goes to the simulation there and the stroke's step again the frame after; in time all the same, above)
    sent, g, at, p_at = sent_log(src, {}, hitch=True)
    stops = [(n, v) for n, v in sent if n in ("pause_at", "resume")]
    i_car = next(i for i, c in enumerate(sent) if c[0] == "carrier")
    i_pause = [i for i, c in enumerate(sent) if c == ("pause_at", p_at)]
    check("(1) the simulation gets the stroke's step, then the pause's step once, after the cells",
          stops == [("pause_at", at), ("pause_at", p_at)] and len(i_pause) == 1 and i_pause[0] > i_car and g.landed["maker#1:205"] == at, stops)
    check("(1) said once in the log", sum(1 for l in g.logs() if l.startswith("pause at t=%d: a terrain edit waits here for t=%d" % (p_at, at))) == 1,
          [l for l in g.logs() if "pause" in l])
    check("(1) the game reaches the pause's step, the simulation stops itself there, nothing is owed",
          g.sim_t == p_at and g.sim_speed == 0 and g.st_pause == p_at and g.st_paused == p_at and g.L.eval("G.simStopKept") is None and g.L.eval("G.holdAt") is None,
          (g.sim_t - p_at, g.sim_speed, g.st_pause, g.st_paused))
    sent0, g0, at0, p0 = sent_log(src, OLD, hitch=True)
    stops0 = [(n, v) for n, v in sent0 if n in ("pause_at", "resume")]
    check("    (as before: the pause's step took the stroke's place at once)", stops0[:2] == [("pause_at", at0), ("pause_at", p0)], stops0[:4])
    ends = []
    for env in (NEW, LEAD, OLD, {}):
        # (at 1x a step every 12 frames: more frames to get to the pause's step)
        for kw in (dict(hitch=True), dict(), dict(period=1), dict(speed=1, hitch=True, frames=1200), dict(speed=2)):
            gg, a2, p2 = M.scenario(src, env, **kw)
            ends.append((gg.sim_t - p2, gg.sim_speed, gg.L.eval("G.holdAt"), gg.L.eval("G.simStopKept")))
    check("(1) with every setting the game ends at the pause's step, stopped, no hold left, nothing owed", all(e == (0, 0, None, None) for e in ends), ends)

    # nothing else changes
    same = []
    for pause in ("before", None):
        for kw in (dict(hitch=True), dict(), dict(period=1), dict(speed=1), dict(speed=2, hitch=True)):
            a, ga, _, _ = sent_log(src, NEW, pause=pause, **kw)
            b, gb, _, _ = sent_log(src, OLD, pause=pause, **kw)
            same.append(a == b and ga.stops == gb.stops and ga.sim_t == gb.sim_t)
    check("(1) no pause, or the pause scheduled before the stroke came: every command and every stop point as with MPFEVER_PAUSELEAD=0", all(same), same)

    def keeps(env, setup):
        L = M.runtime(src, env)
        run = L.eval("function(code) return assert(load(code))() end")
        run("NOW = 5000000; SENT = {}; " + setup)
        run("SESSION({ pauseAt = 5010000 })")
        s = L.eval("SENT")
        return L.eval("G.simStopKept"), [(s[i]["name"], s[i]["at"]) for i in range(1, len(s) + 1)], L.eval("G.session.pauseAt")
    E = '{ fn = "terrainEdit", native = true, uid = "m:1", at = 5004000 }'
    check("(1) a terrain edit waits for a step before the pause's: the simulation's stop is kept, the session's pause is set",
          keeps(NEW, "G.holdAt = 5004000; G.nativeQueue = { %s }" % E) == (5010000, [], 5010000))
    check("(1)   also when this game holds for an earlier step", keeps(NEW, "G.holdAt = 5002000; G.nativeQueue = { %s }" % E)[0] == 5010000)
    sent_pause = (None, [("pause_at", 5010000)], 5010000)
    check("(1) no hold: the pause's step goes to the simulation at once", keeps(NEW, "G.nativeQueue = {}") == sent_pause)
    check("(1) a build's hold (no terrain edit): at once, as before",
          keeps(NEW, 'G.holdAt = 5004000; G.nativeQueue = { { fn = "proposal", native = true, uid = "m:2", at = 5004000 } }; G.natWait = { { at = 5004000, origin = "m" } }') == sent_pause)
    check("(1) an edit of a pause (its turns): at once",
          keeps(NEW, 'G.holdAt = 5004000; G.nativeQueue = { { fn = "terrainEdit", native = true, uid = "m:3", at = 5004000, paused = true } }') == sent_pause)
    check("(1) an edit for the pause's step or past it: at once",
          keeps(NEW, 'G.holdAt = 5004000; G.nativeQueue = { { fn = "terrainEdit", native = true, uid = "m:4", at = 5010000 } }') == sent_pause)
    check("(1) MPFEVER_PAUSELEAD=0: at once, as before", keeps(OLD, "G.holdAt = 5004000; G.nativeQueue = { %s }" % E) == sent_pause)

    # a hold that moves to the pause's step, and a resume
    L = M.runtime(src, NEW)
    run = L.eval("function(code) return assert(load(code))() end")
    run("NOW = 5000000; G.holdAt = 5004000; G.nativeQueue = { %s }; SESSION({ pauseAt = 5010000 })" % E)
    run('G.nativeQueue = { { fn = "terrainEdit", native = true, uid = "m:5", at = 5010000, paused = true } }; SENT = {}; G.frames = G.frames + 1; runPausedActions()')
    s = L.eval("SENT")
    check("(1) the hold moves to the pause's step: the simulation has it, nothing is owed",
          [(s[i]["name"], s[i]["at"]) for i in range(1, len(s) + 1)] == [("pause_at", 5010000)] and L.eval("G.simStopKept") is None)
    run("G.nativeQueue = {}; SENT = {}; G.frames = G.frames + 1; runPausedActions()")
    check("(1)   and its end sends nothing more (as before)", L.eval("#SENT") == 0 and L.eval("G.holdAt") is None)
    L = M.runtime(src, NEW)
    run = L.eval("function(code) return assert(load(code))() end")
    run("NOW = 5000000; G.holdAt = 5004000; G.nativeQueue = { %s }; SESSION({ pauseAt = 5010000 }); SENT = {}; SESSION({})" % E)
    check("(1) the session resumed meanwhile: 'resume' to the simulation, nothing owed",
          L.eval("SENT[1].name") == "resume" and L.eval("#SENT") == 1 and L.eval("G.simStopKept") is None and L.eval("G.session.pauseAt") is None)

    # ---- (2) the lead up to the pause: pacing
    rts = {}

    def pace(env, setup, speed=4):
        # (one Lua state for each setting and speed, put back to the same start before every case)
        key = (tuple(sorted(env.items())), speed)
        if key not in rts:
            L = M.runtime(src, env, speed)
            rts[key] = (L, L.eval("function(code) return assert(load(code))() end"))
        L, run = rts[key]
        run("NOW = 5000000; LEVEL = 0; G.session.pauseAt = nil; G.holdAt = nil; G.buildLead = nil; G.buildLeadPeers = nil; G.peers = {}; " + setup)
        sp = run("return pacing()")
        return L.eval("G.lastStopAt"), sp, bool(run("return otherLeads()"))

    T, PA = 5000000, 5008000                                 # (the pause's step 40 steps on)
    foll = "G.session.pauseAt = %d; G.peers = { maker = { t = %d, tl = %%d, ah = 16 } }" % (PA, T + 15 * STEP)
    lead = "LEVEL = %%d; G.session.pauseAt = %d; G.peers = { f = { t = %d, tl = 0, ah = 36 } }" % (PA, T - 15 * STEP)
    # follower at 4x: window 6, overshoot 9, lead 20
    check("(2) off by default: with a pause the follower's stop point is the usual barrier's (the leader's clock + window + overshoot)",
          pace(NEW, foll % 2) == (T + (15 + 6 + 9) * STEP, 4, False) and pace(OLD, foll % 2) == pace(NEW, foll % 2), pace(NEW, foll % 2))
    check("(2) =1: the follower stays the lead's steps behind the leader's clock until that clock is at the pause's step",
          pace(LEAD, foll % 2) == (T + (15 - 20 + 9) * STEP, 4, True), pace(LEAD, foll % 2))
    at_pause = "G.session.pauseAt = %d; G.peers = { maker = { t = %d, tl = 2, ah = 16 } }" % (PA, PA)
    check("(2) =1: the leader's clock at the pause's step: the follower comes up to it, as before",
          pace(LEAD, at_pause) == (PA, 4, False) and pace(OLD, at_pause) == (PA, 4, False), pace(LEAD, at_pause))
    check("(2) =1: a tool picked a while ago (level 1): as before", pace(LEAD, foll % 1) == pace(OLD, foll % 1))
    bl = "G.buildLead = true; G.buildLeadPeers = function() return true end; "
    check("(2) =1, every game in BUILDLEAD: a construction tool's level (2) as before, a terrain tool's (4) kept",
          pace(LEAD, bl + foll % 2) == pace(OLD, bl + foll % 2) and pace(LEAD, bl + foll % 4) == (T + (15 - 20 + 9) * STEP, 4, True), pace(LEAD, bl + foll % 4))
    check("(2) off by default: the leader's stop point is the usual barrier's", pace(NEW, lead % 2) == (T + (-15 + 6 + 9) * STEP, 4, False) and pace(OLD, lead % 2) == pace(NEW, lead % 2), pace(NEW, lead % 2))
    check("(2) =1: the leader keeps its lead until it is at the pause's step", pace(LEAD, lead % 2) == (T + (-15 + 6 + 20 + 9) * STEP, 4, False), pace(LEAD, lead % 2))
    lead_at = "NOW = %d; LEVEL = 2; G.session.pauseAt = %d; G.peers = { f = { t = %d, tl = 0, ah = 36 } }" % (PA, PA, PA - 15 * STEP)
    check("(2) =1: the leader at the pause's step: paused, as before", pace(LEAD, lead_at) == pace(OLD, lead_at) and pace(LEAD, lead_at)[1] == 0, pace(LEAD, lead_at))

    # the same stop point and speed as before wherever no pause meets a lead (and everywhere by default)
    rnd = random.Random(914)
    diff_default, diff_lead_nolead, n = [], [], 0
    for _ in range(600):
        speed = rnd.choice((1, 2, 4))
        pa = rnd.choice((None, None, T + rnd.randint(-5, 60) * STEP))
        tl, mine = rnd.choice((0, 0, 1, 2, 3, 4)), rnd.choice((0, 0, 1, 2, 4))
        hold = rnd.choice((None, None, T + rnd.randint(0, 40) * STEP))
        setup = "LEVEL = %d; G.session.pauseAt = %s; G.holdAt = %s; G.peers = { p = { t = %d, tl = %d, ah = %d } }; %s" % (
            mine, pa or "nil", hold or "nil", T + rnd.randint(-30, 30) * STEP, tl, rnd.choice((7, 16, 36)), rnd.choice(("", bl)))
        a, b, c = pace(OLD, setup, speed), pace(NEW, setup, speed), pace(LEAD, setup, speed)
        n += 1
        if a != b:
            diff_default.append(setup)
        if (pa is None or (tl == 0 and mine == 0)) and a != c:
            diff_lead_nolead.append(setup)
    check("(2) off by default: pacing and otherLeads as with MPFEVER_PAUSELEAD=0 in %d random cases" % n, not diff_default, diff_default[:2])
    check("(2) =1: no pause, or no tool in hand anywhere: as before in every one of them", not diff_lead_nolead, diff_lead_nolead[:2])

    # ---- (2) two games, the real pacing on both
    def two(env, speed, seed):
        rnd = random.Random(seed)
        A = M.Game(src, env, speed, 12)                       # the leader: a terrain tool used in the last seconds
        B = M.Game(src, env, speed, 12)                       # the follower
        A.next_due, B.next_due = rnd.randint(0, 11), rnd.randint(0, 11)
        A.run("LEVEL = 2; G.peers = { f = { t = NOW, tl = 0, ah = 36 } }")
        B.run("G.peers = { maker = { t = NOW, tl = 2, ah = 16 } }")
        delay = rnd.randint(3, 9)
        histA, histB = [], []
        f_pause = rnd.randint(150, 260)
        p_at, closest, a_at_pause = None, None, None
        for f in range(600):
            histA.append(int(A.L.eval("NOW")))
            histB.append(int(B.L.eval("NOW")))
            ca, cb = histA[max(0, f - delay)], histB[max(0, f - delay)]
            msg = None
            if f == f_pause:
                # (the launcher's stamp: ahead of the fastest clock by 4 steps and two batches)
                p_at = max(ca, cb, histA[-1], histB[-1]) + (4 + 2 * speed) * STEP
                p_at = -(-p_at // STEP) * STEP
                msg = p_at
            A.frame(f, pause_msg=msg, peer=cb)
            B.frame(f, pause_msg=msg, peer=ca)
            if p_at is not None and a_at_pause is None:
                if ca >= p_at:
                    a_at_pause = f
                else:
                    # the room a stroke made now on the leader would have on the follower when it gets there
                    d = (A.sim_t - B.sim_t) // STEP
                    closest = d if closest is None else min(closest, d)
        return A, B, p_at, closest

    res = {}
    for name, env in (("off", NEW), ("on", LEAD)):
        for speed in (1, 2, 4):
            rows = [two(env, speed, s) for s in range(6)]
            res[(name, speed)] = rows
    ok_end = all(A.sim_t == p and B.sim_t == p and A.sim_speed == 0 and B.sim_speed == 0 for rows in res.values() for (A, B, p, c) in rows)
    check("(2) two games: both stand at the pause's step in the end, with and without it, at 1x, 2x and 4x (6 runs each)", ok_end,
          [(k, [(A.sim_t - p, B.sim_t - p, A.sim_speed, B.sim_speed) for (A, B, p, c) in rows][:3]) for k, rows in res.items()])
    mins = {k: min(c for (A, B, p, c) in rows if c is not None) for k, rows in res.items()}
    # (behind the leader's clock by the lead less the overshoot: 20 - 9 at 4x, 12 - 5 at 2x, 8 - 3 at 1x; the clocks a few frames old)
    check("(2) =1: before the leader stands at the pause's step the follower stays behind it as before the pause was asked for",
          mins[("on", 4)] >= 7 and mins[("on", 2)] >= 5 and mins[("on", 1)] >= 3, mins)
    check("(2)   closer without it (the strokes received 2 steps before their time)",
          all(mins[("off", s)] < mins[("on", s)] for s in (1, 2, 4)), mins)

    print(f"\n{len(fails)} failure(s)" if fails else "\nall passed")
    return 1 if fails else 0


if __name__ == "__main__":
    sys.exit(main())
