"""Offline test (0.9.14, T2, #686 #691, #666 #667): another player's terrain edit holds the game from the frame it becomes due
in, and one applied after its time is said in the log (nativeHoldAt, G.terrainHoldOn and SIM.terrainLate in
mod/mpfever_1/content/mpfever_bridge.script.lua, switch MPFEVER_TERRAINHOLD).

#691 (Florian's host and Currywurst, 0.9.13, 2026-12-28): Currywurst's stroke 205 of t=13379200 reached the host 20 steps before
its time; the host held for it (hold 13379200), then the autosave's pause was scheduled for t=13384200 and its step took the
place of the stroke's as the simulation's own stop. In the frame the interface saw t=13379200 the stroke became due: nothing
held the game in that frame (the hold of a due replay starts the frame after, the cells' own hold later in the frame), the native
stop point went to the pause's step, the batch begun then made its 4 steps and the cells were applied at t=13380000 ("build stats
t=13380000"). The trees the stroke took away left a batch later than on Currywurst's game: other free numbers, "vehicles" apart
10 minutes later. The same in #686 (thoma's 297 on Christopher's game, 24 steps of margin) and #666/#667 (3 strokes of 473).

The real nativeHoldAt, runPausedActions and pacing are run through lupa on a model of the engine (tests/pausemodel0914.py):
  - MPFEVER_TERRAINHOLD=0 and MPFEVER_PAUSELEAD=0 (as before): with the pause scheduled while the stroke waits, the cells land a
    batch late when a handshake comes between the frame the stroke becomes due in and the next (the bug, reproduced); in time
    when no pause is scheduled, or when it was scheduled before the stroke came (the strokes 206 and 207 of #691): the
    simulation's own stop covers that frame, as in the field;
  - now (MPFEVER_PAUSELEAD=0 still: this fix alone): in time at 1x, 2x and 4x, in every phase of the handshake, with a margin of
    one batch to 24 steps, and the stop point never leaves the stroke's step from the frame it is due in until the cells are
    applied;
  - the game then goes on to the pause's step and stands there, as before;
  - nothing else is held: a build, an asset, a paused edit or an edit still to come give the same answer with and without it;
  - SIM.terrainLate: "LATE terrain edit" with the steps late, nothing for an edit in time or this game's own.
Needs lupa (pip install lupa). Run: python tests/test_terrainhold0914.py
"""
import os, re, sys

try:
    import lupa.lua52 as lupa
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


def main():
    src = M.source()
    P = M.pieces(src)
    check("nativeHoldAt, runPausedActions, pacing and the switch found in the bridge",
          all(P[k] for k in ("nativeHoldAt", "runPausedActions", "pacing", "terrainHoldOn", "terrainLate", "session")))
    if not all(P[k] for k in ("nativeHoldAt", "runPausedActions", "pacing", "terrainHoldOn", "terrainLate", "session")):
        return 1
    hold = P["nativeHoldAt"]
    i_new, i_due = hold.find("G.terrainHoldOn ~= nil and G.terrainHoldOn()"), hold.find('os.getenv("MPFEVER_DUEHOLD") ~= "0"')
    check("nativeHoldAt: the terrain edit's hold comes before the hold of the due replays, whose frames after it are as before",
          0 < i_new < i_due and "a.dueF = G.frames" in hold[i_new:i_due])
    check("the cells' note carries the edit's name for the simulation",
          'toSim("terrain_note", { v = tonumber(tostring(t.fnv):sub(-8), 16) or 0, at = a.at, uid = (G.terrainHoldOn() or G.terrainNoteAll) and tostring(a.uid) or nil })' in src)
    check("the simulation looks at it when the note has a name (another player's edit)",
          "if param.uid ~= nil then pcall(SIM.terrainLate, param, gameTime()) end" in src)

    OLD = {"MPFEVER_TERRAINHOLD": "0", "MPFEVER_PAUSELEAD": "0"}
    NEW = {"MPFEVER_PAUSELEAD": "0"}                      # (this fix alone, without R3's)

    # ---- as before: the bug, and where it does not show
    b_hitch = [late(src, OLD, hitch=True, phase=ph) for ph in range(12)]
    check("as before, the pause scheduled while the stroke waits, a slow frame as it becomes due: the cells land a batch late (#691)",
          all(x == 4 for x in b_hitch), b_hitch)
    b_slow = late(src, OLD, period=1)
    check("  and on a game with a handshake at every frame", b_slow is not None and b_slow > 0, b_slow)
    g, at, p_at = M.scenario(src, OLD, hitch=True)
    check("  the log says so (LATE terrain edit ... 4 step(s) late): nothing, as before (the simulation is not told the edit's name)",
          not any("LATE terrain edit" in l for l in g.logs()))
    b_smooth = [late(src, OLD, phase=ph) for ph in range(12)]
    check("as before, handshakes 12 frames apart and no slow frame: in time (most strokes at a pause were)", all(x == 0 for x in b_smooth), b_smooth)
    b_nopause = [late(src, OLD, hitch=True, phase=ph, pause=None) for ph in range(12)] + [late(src, OLD, period=1, pause=None)]
    check("as before, no pause scheduled: in time, the simulation's own stop covers the frame", all(x == 0 for x in b_nopause), b_nopause)
    b_before = [late(src, OLD, hitch=True, phase=ph, pause="before") for ph in range(12)] + [late(src, OLD, period=1, pause="before")]
    check("as before, the pause scheduled before the stroke came (206 and 207 of #691): in time", all(x == 0 for x in b_before), b_before)

    # ---- now
    bad = []
    for speed in (1, 2, 4):
        for margin in (m for m in (1, 2, 4, 8, 12, 20, 24) if m >= speed):
            for pause in ("after", "before", None):
                for kw in ([dict(hitch=True, phase=ph) for ph in range(12)] + [dict(phase=ph) for ph in (0, 5, 11)] + [dict(period=1), dict(period=2, hitch=True), dict(period=3)]):
                    x = late(src, NEW, speed=speed, margin=margin, pause=pause, **kw)
                    if x != 0:
                        bad.append((speed, margin, pause, kw, x))
    check("now: the cells land at the stroke's time at 1x, 2x and 4x, with a margin of one batch to 24 steps, in every phase of the handshake, a pause or not",
          not bad, bad[:6])

    # the stop point from the frame the stroke is due in until its cells are applied
    def stood(env):
        g, at, p_at = M.scenario(src, env, hitch=True)
        landed_f = None
        # (frames: the stop point each frame wrote; the frame the interface first sees the stroke's time; the handshake that
        # applied the cells)
        first = next(i for i, s in enumerate(g.stops) if s == at)
        # the frames from the first one the stop stood at the stroke's time to the one before the cells' handshake
        return g, at, p_at, first
    g, at, p_at, first = stood(NEW)
    t_land = g.landed["maker#1:205"]
    # (the handshake that applied the cells is the first one after the "carrier" was sent: the stops up to it)
    seq = g.stops[first:]
    upto = next(i for i, s in enumerate(seq) if s != at)
    g0, at0, p0, first0 = stood(OLD)
    seq0 = g0.stops[first0:]
    upto0 = next(i for i, s in enumerate(seq0) if s != at0)
    check("now: the stop point stays at the stroke's step, frame after frame, until its cells are applied (as before it left it for one frame)",
          t_land == at and upto > upto0 and seq[upto] == p_at and seq0[upto0] == p0, (upto, upto0, seq[:upto + 2], seq0[:upto0 + 3]))
    check("now: one line in the log for the first edit held that way",
          sum(1 for l in g.logs() if l.startswith("TERRAIN HOLD maker#1:205: due at t=%d" % at)) == 1, [l for l in g.logs() if "TERRAIN" in l])

    # the pause after it: reached, and the game stands there, with every setting
    for name, env in (("as before", OLD), ("now", NEW)):
        ends = []
        for kw in (dict(hitch=True), dict(), dict(period=1)):
            g, at, p_at = M.scenario(src, env, **kw)
            ends.append((g.sim_t - p_at, g.sim_speed, g.L.eval("G.holdAt")))
        check(f"{name}: the game then goes on to the pause's step and stands there, no hold left", all(e == (0, 0, None) for e in ends), ends)
    g, at, p_at = M.scenario(src, NEW, hitch=True, pause=None)
    check("now, no pause: the game runs on after the edit, no hold left", g.sim_t > at + 100 * STEP and g.L.eval("G.holdAt") is None, (g.sim_t - at) // STEP)

    # ---- nothing else is held: nativeHoldAt's answer with and without the fix
    def answers(env):
        L = M.runtime(src, env)
        run = L.eval("function(code) return assert(load(code))() end")
        run("K = nil; NOW = 5000000")
        out = []
        cases = [
            'G.nativeQueue = { { fn = "proposal", native = true, uid = "a:1", at = NOW } }',                     # a build due now
            'G.nativeQueue = { { fn = "assetBuild", native = true, uid = "a:2", at = NOW } }',                   # an asset due now
            'G.nativeQueue = { { fn = "terrainEdit", native = true, uid = "a:3", at = NOW, paused = true } }',   # an edit of a pause
            'G.nativeQueue = { { fn = "terrainEdit", native = true, uid = "a:4", at = NOW + 2000 } }',           # an edit still to come
            'G.nativeQueue = {}',
        ]
        for c in cases:
            run(c)
            row = []
            for _ in range(3):
                run("G.frames = G.frames + 1")
                row.append(run("return tostring(nativeHoldAt())"))
            out.append(row)
        return out
    a_new, a_old = answers(NEW), answers(OLD)
    check("a build, an asset, an edit of a pause, an edit still to come, nothing: the same holds with and without it", a_new == a_old, (a_new, a_old))
    check("  (a due build: no hold in its first frame, then held, as since 0.8.3; an edit to come: held at its time)",
          a_old[0] == ["nil", "5000000", "5000000"] and a_old[3] == ["5002000"] * 3 and a_old[4] == ["nil"] * 3, a_old)

    def edit_answers(env):
        L = M.runtime(src, env)
        run = L.eval("function(code) return assert(load(code))() end")
        run('NOW = 5000000; G.nativeQueue = { { fn = "terrainEdit", native = true, uid = "a:5", at = NOW } }')
        row = []
        for _ in range(3):
            run("G.frames = G.frames + 1")
            row.append(run("return tostring(nativeHoldAt())"))
        return row
    check("a terrain edit due now: held from its first frame (as before from the second)",
          edit_answers(NEW) == ["5000000"] * 3 and edit_answers(OLD) == ["nil", "5000000", "5000000"], (edit_answers(NEW), edit_answers(OLD)))

    # ---- SIM.terrainLate
    L = lupa.LuaRuntime(unpack_returned_tuples=True)
    L.execute("SIM = {}; STEP = 200; LOGS = {}; function log(s) LOGS[#LOGS + 1] = s end\n" + P["terrainLate"])
    check("an edit applied at its time: nothing", L.eval('SIM.terrainLate({ uid = "Currywurst#1:205", at = 13379200 }, 13379200)') is None and L.eval("#LOGS") == 0)
    check("an edit applied 4 steps after its time: 4", L.eval('SIM.terrainLate({ uid = "Currywurst#1:205", at = 13379200 }, 13380000)') == 4)
    check("  said in the log, with both times",
          L.eval("#LOGS") == 1 and L.eval("LOGS[1]").startswith("LATE terrain edit Currywurst#1:205 for t=13379200 applied at 13380000 (4 step(s) late)"), L.eval("LOGS[1]"))
    check("this game's own stroke (a note without a name) and a broken note: nothing",
          L.eval("SIM.terrainLate({ at = 13379200 }, 13380000)") is None and L.eval("SIM.terrainLate(nil, 1)") is None
          and L.eval('SIM.terrainLate({ uid = "x" }, 1)') is None and L.eval("#LOGS") == 1)
    g, at, p_at = M.scenario(src, {"MPFEVER_PAUSELEAD": "0"}, hitch=True)
    check("now, in the model: no LATE terrain edit line", not any("LATE terrain edit" in l for l in g.logs()))

    print(f"\n{len(fails)} failure(s)" if fails else "\nall passed")
    return 1 if fails else 0


if __name__ == "__main__":
    sys.exit(main())
