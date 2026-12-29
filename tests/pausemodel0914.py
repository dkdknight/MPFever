"""A model of one game that receives another player's terrain edit, for tests/test_terrainhold0914.py and
tests/test_pauselead0914.py (0.9.14, T2 and R3; not a test itself: run_all.py only runs test_*.py).

The code under test is the real bridge's, taken from mod/mpfever_1/content/mpfever_bridge.script.lua and run through lupa:
nativeHoldAt, runPausedActions, pacing (with G.relHold, G.alignDown, G.speedNow), the switches and functions of the two fixes
(G.terrainHoldOn, G.pauseStopOn .. G.pauseSet, SIM.terrainLate) and the line of H.session that takes the session's pause.
What is modelled around it:
  - the engine: a handshake hands the simulation the commands the interface sent since the one before, and its next batch. The
    batch's number of steps is read first (the game's speed then, never past the native stop point as the interface wrote it
    last: StepsForBatch in native/mpfever_native.cpp), the commands are applied at the start of the batch, then its steps run;
    the simulation's own stop (the "pause_at" event: its script sets the speed to 0 once the clock is there) works for the next
    batch. The interface sees the simulation's clock and speed, and the answers to its commands, at the next handshake.
  - the handshakes: every `period` frames (200 ms: 12 frames at 60 frames a second), the first one at frame `phase`. A handshake
    reads the stop point as the frame before it wrote it. `hitch`: the frame that hands an edit's cells to the native module
    lasts as long as a handshake's interval (a slow frame: the cells' file, a large map, an autosave starting), so the next
    handshake comes before the frame after it. period=1: a game at 5 frames a second or less, every frame a handshake.
  - the replay of a terrain edit as runNativeReplays, replayTerrain and pumpTerrain do it: at its time a "nop" (the native module
    reads the cells), a frame after its answer the cells' command with the edit's note, G.terrainBusy and G.replayOut meanwhile.
"""
import os
import re

HERE = os.path.dirname(os.path.abspath(__file__))
BRIDGE = os.path.join(HERE, "..", "mod", "mpfever_1", "content", "mpfever_bridge.script.lua")
STEP = 200

MOCK = r'''
ENV = {}
os.getenv = function(k) return ENV[k] end
STEP = 200
NOW, SPEEDVIEW, TICK = 0, 4, 1
LOGS = {}
function log(s) LOGS[#LOGS + 1] = s end
function gameTime() return NOW end
function gameSpeed() return SPEEDVIEW end
LEVEL = 0
function leadLevel() return LEVEL end
function overshootReserve() return 2 * math.max(1, math.min(4, G.session.speed or 1)) + 1 end
function terrainLeadSteps() return 2 * (overshootReserve() + 1) end
SENT = {}                                   -- the commands this interface sent in the frame, in their order
function toSim(name, param) SENT[#SENT + 1] = { name = name, at = param and param.at, uid = param and param.uid } end
O = { steps = function() end }
SIM = {}
G = { frames = 1000, session = { started = true, speed = 4 }, peers = {}, window = 6,
  pstat = { frames = 0, barrier = 0, hold = 0 }, pendingPaused = {}, natShipIds = {}, natRelease = {}, natWait = {}, nativeQueue = {},
  nstopOk = function() return true end, simTick = function() return TICK end, simStill = function() return false end,
  ownHeldAt = function() return nil end, leadRoom = function(name, pc, limit) return limit end }
DLL = nil
-- the replay of the terrain edits, as runNativeReplays (a due edit: the cells to the native module, a "nop") and pumpTerrain
-- (its answer: the cells' command, with the edit's note) do it
function REPLAYS()
  local b = G.terrainBusy
  if b then
    if b.phase == "load" and DLL == "ready" then
      b.phase = "inject"
      toSim("replaying", {})
      toSim("terrain_note", { at = b.a.at, uid = G.terrainHoldOn() and tostring(b.a.uid) or nil })
      SENT[#SENT + 1] = { name = "carrier", uid = b.a.uid, at = b.a.at }
      G.replayOut = (G.replayOut or 0) + 1
      G.replaySince = G.frames
      DLL = "injected"
    elseif b.phase == "inject" and DLL == "injected" then
      G.terrainBusy = nil
    end
  end
  local now, keep = gameTime(), {}
  for _, a in ipairs(G.nativeQueue) do
    if a.fn == "terrainEdit" and a.at <= now and not G.terrainBusy then
      G.replayAt = a.at
      G.terrainBusy = { a = a, phase = "load", frame = G.frames }
      DLL = "load"
      SENT[#SENT + 1] = { name = "nop" }
    else
      keep[#keep + 1] = a
    end
  end
  G.nativeQueue = keep
end
function ANSWER() G.replayOut = math.max(0, (G.replayOut or 1) - 1); G.replayQuiet = G.frames + 3 end
-- one frame of the interface, in guiUpdate's order: the launcher's messages, the holds, the replays, the pacing, the stop point
function FRAME(pauseMsg, edit, peerT)
  G.frames = G.frames + 1
  SENT = {}
  if peerT then for _, pc in pairs(G.peers) do pc.t = peerT end end
  if pauseMsg ~= nil then SESSION({ pauseAt = pauseMsg ~= false and pauseMsg or nil }) end
  if edit then G.nativeQueue[#G.nativeQueue + 1] = edit end
  runPausedActions()
  REPLAYS()
  local sp = pacing()
  if SPEEDVIEW ~= sp then SENT[#SENT + 1] = { name = "speed", at = sp } end
  return G.lastStopAt
end
'''


def source():
    return open(BRIDGE, encoding="utf-8").read().replace("\r\n", "\n")


def pieces(src):
    """The real code, by name; None for a piece that is not there (the fixes' own pieces before they were written)."""
    def fn(name):
        m = re.search(r"^local function " + name + r"\(\)\n.*?^end\n", src, re.S | re.M)
        return m and m.group(0).replace("local function " + name, "function " + name, 1)

    def g(pat):
        m = re.search(pat, src, re.S | re.M)
        return m and m.group(0)

    return {
        "nativeHoldAt": fn("nativeHoldAt"),
        "runPausedActions": fn("runPausedActions"),
        "pacing": fn("pacing"),
        "relHold": g(r"^G\.relHoldOn = function.*?^G\.relHold = function\(now\)\n.*?^end\n"),
        "alignDown": g(r"^G\.alignDown = function\(t, k\)\n.*?^end\n"),
        "speedNow": g(r"^G\.speedNow = function\(now\)\n.*?^end\n"),
        "terrainHoldOn": g(r"^G\.terrainHoldOn = function\(\).*?\n"),
        "pause": g(r"^G\.pauseStopOn = function\(\).*?^G\.pauseSet = function\(pauseAt\)\n.*?^end\n"),
        "terrainLate": g(r"^SIM\.terrainLate = function\(p, now\)\n.*?^end\n"),
        "otherLeads": fn("otherLeads"),
        # (H.session's own lines for the session's pause: G.pauseSet since R3, the three lines before it)
        "session": g(r"^\tif p\.pauseAt ~= G\.session\.pauseAt then G\.pauseSet\(p\.pauseAt\) end\n(?=end\n)")
        or g(r"^\tif p\.pauseAt ~= G\.session\.pauseAt then\n\t\tG\.session\.pauseAt = p\.pauseAt\n\t\tif p\.pauseAt then toSim\(\"pause_at\", \{ at = p\.pauseAt \}\) else toSim\(\"resume\", \{\}\) end\n\tend\n(?=end\n)"),
    }


def runtime(src, env=None, speed=4):
    import lupa.lua52 as lupa
    P = pieces(src)
    L = lupa.LuaRuntime(unpack_returned_tuples=True)
    L.execute(MOCK)
    L.execute("G.session.speed = %d; SPEEDVIEW = %d; G.window = %d" % (speed, speed, speed + 2))
    for k, v in (env or {}).items():
        L.execute('ENV["%s"] = "%s"' % (k, v))
    # (the stop points' rounding to the speed, MPFEVER_ALIGNBATCH, is off here: this is about the holds, at their exact steps;
    # tests/test_alignbatch0818.py covers the rounding)
    L.execute("G.alignOn = false\n" + P["alignDown"] + P["speedNow"] + P["relHold"])
    for k in ("terrainHoldOn", "pause", "terrainLate"):
        if P[k]:
            L.execute(P[k])
    L.execute(P["nativeHoldAt"] + P["runPausedActions"] + P["pacing"])
    L.execute("SESSION = function(p)\n" + (P["session"] or "") + "end\n")
    if P["otherLeads"]:
        L.execute(P["otherLeads"])
    return L


class Game:
    """One game: the real interface code in `L`, the engine around it."""

    def __init__(self, src, env=None, speed=4, period=12, hitch=False, t0=1000000, peer_ahead=40):
        self.L = runtime(src, env, speed)
        self.run = self.L.eval("function(code) return assert(load(code))() end")
        self.frame_fn = self.L.eval("FRAME")
        self.speed0, self.period, self.hitch = speed, period, hitch
        self.sim_t, self.sim_speed = t0, speed
        self.st_pause, self.st_paused = None, None
        self.pending, self.stop, self.answers = [], None, 0
        self.next_due = 0
        self.landed, self.stops, self.handshakes = {}, [], []
        self.peer_ahead = peer_ahead
        self.pause_at = None
        self.run("NOW = %d; G.peers = { maker = { t = %d, ah = 16 } }" % (t0, t0 + peer_ahead * STEP))

    def _script(self):
        # the simulation half's own stop (update in the bridge): once, at the step of the last "pause_at"
        if self.st_pause is not None and self.sim_t >= self.st_pause and self.st_paused is None:
            self.st_paused = self.sim_t
            self.sim_speed = 0

    def handshake(self, f):
        self.handshakes.append(f)
        self.run("NOW = %d; SPEEDVIEW = %d; TICK = TICK + 1" % (self.sim_t, self.sim_speed))
        for _ in range(self.answers):
            self.run("ANSWER()")
        self.answers = 0
        inbox, self.pending = self.pending, []
        n = 0
        if self.sim_speed > 0:
            n = self.sim_speed if self.stop is None else max(0, min(self.sim_speed, (self.stop - self.sim_t) // STEP))
        for c in inbox:
            name, at, uid = c
            if name == "pause_at":
                self.st_pause, self.st_paused = at, None
            elif name == "resume":
                self.st_pause, self.st_paused = None, None
            elif name == "speed":
                self.sim_speed = at
            elif name == "nop":
                self.run('DLL = "ready"')
            elif name == "terrain_note" and uid is not None:
                self.run('SIM.terrainLate({ at = %d, uid = "%s" }, %d)' % (at, uid, self.sim_t))
            elif name == "carrier":
                self.landed[uid] = self.sim_t
                self.answers += 1
        if n == 0:
            self._script()
        for _ in range(n):
            self.sim_t += STEP
            self._script()
        self.next_due = f + self.period

    def frame(self, f, pause_msg=None, edit=None, peer=None):
        """One frame. edit: (name, steps): another player's terrain edit comes in this frame, for that many steps after the
        clock this interface shows then; its time is returned. peer: the other game's clock as it reaches this one now (none:
        a game well ahead, that stands at the pause's step)."""
        if f >= self.next_due:
            self.handshake(f)
        if pause_msg is not None:
            self.pause_at = pause_msg or None
        if peer is None:
            peer = self.sim_t + self.peer_ahead * STEP
            if self.pause_at is not None:
                peer = min(peer, self.pause_at)
        ed, at = None, None
        if edit is not None:
            at = int(self.L.eval("NOW")) + edit[1] * STEP
            ed = self.L.eval('function(uid, at) return { fn = "terrainEdit", native = true, uid = uid, at = at, origin = "maker", args = {} } end')(edit[0], at)
        stop = self.frame_fn(pause_msg, ed, peer)
        self.stop = stop
        self.stops.append(stop)
        sent = self.L.eval("SENT")
        for i in range(1, len(sent) + 1):
            c = sent[i]
            self.pending.append((c["name"], c["at"], c["uid"]))
            if c["name"] == "nop" and self.hitch:
                self.next_due = f + 1
        return at

    def logs(self):
        t = self.L.eval("LOGS")
        return [t[i] for i in range(1, len(t) + 1)]


def scenario(src, env, speed=4, period=12, hitch=False, phase=0, margin=20, pause="after", frames=400):
    """An edit of another player received `margin` steps before its time (counted from the clock the interface shows: the
    simulation is a batch further, so a margin under one batch is late whatever holds the game; the lead's work); pause: "after"
    (the session's pause is scheduled while the edit waits for its time, its step 25 steps past the edit's), "before" (scheduled
    before the edit comes) or None. Returns the game, the edit's time, the pause's step."""
    g = Game(src, env, speed, period, hitch)
    g.next_due = phase
    t0 = g.sim_t
    for f in range(0, 30):                       # the game runs
        g.frame(f)
    f0 = 30
    if pause == "before":
        p_at = int(g.L.eval("NOW")) + (margin + 40) * STEP
        g.frame(f0, pause_msg=p_at)
        at = g.frame(f0 + 1, edit=("maker#1:205", margin))
        f1 = f0 + 2
    else:
        at = g.frame(f0, edit=("maker#1:205", margin))
        p_at = at + 25 * STEP
        g.frame(f0 + 1, pause_msg=(p_at if pause == "after" else None))
        f1 = f0 + 2
    for f in range(f1, f1 + frames):
        g.frame(f)
    assert t0 < at
    return g, at, (p_at if pause else None)
