"""Offline test (0.9.20, #722): a build of a pause never goes to the engine without its turn.

Kevin's and cyrus's session, 2027-01-01: cyrus's bulldozer, made in the pause of the host's autosave, was announced 22 s late to the
host. cyrus's game released it alone after 10 s ("no turn from the host in 10 s, released now (desync risk)"), the host applied it 5
steps later: the vehicles went apart at that step (drift files of check 358: the same removal at step 1217132 and 1217137).
  - no turn: kept past 10 s, left out on every game after MPFEVER_TURNWAIT seconds (30), never released;
  - its turn comes meanwhile: released in its turn;
  - the host past its time when it hears of it: no turn, nothing held, "nat_late" to every game; each of them leaves it out;
  - a build left out waits for the builds held before it ("releaseid" lets every build up to its number go);
  - its turn, known or still to come, is not waited for by the next build's;
  - MPFEVER_TURNWAIT=0: released alone after 10 s and a turn given late, as before.
Needs lupa. Run: python tests/test_turnwait0920.py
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


def check(cond, name, got=""):
    print(("ok   " if cond else "FAIL ") + name + (f" ({got})" if got != "" and not cond else ""))
    if not cond:
        fails.append(name)


def cut(a, b):
    i = src.index(a)
    return src[i:src.index(b, i)]


turns = cut("G.pauseEdgeOn = os.getenv", "-- The players' announcements made in a pause")
pend = cut("H.nat_pending = function(from, p)", "-- While the build waits for its game time")
cancel = cut("H.nat_cancel = function(from, p)", "-- the held build goes to the engine;")
rel = re.search(r"^local function runNativeRelease\(\)\n.*?^end\n", src, re.S | re.M).group(0)


def game(me, role):
    L = lupa.LuaRuntime(unpack_returned_tuples=True)
    L.execute("""
ENV, CLOCK, NOW, SPEED, STEP = {}, 0, 1000, 0, 200
os = { getenv = function(k) return ENV[k] end, clock = function() return CLOCK end }
SENT, CTL, RELEASED, SAID, LOGS = {}, {}, {}, {}, {}
C = { ROLE = "%s", Tf = function(fr, en) return en end }
H, O = {}, { sendCommand = function() end, event = function() end }
G = { me = "%s", frames = 100, replayOut = 0, ptOn = true, ptAfterPause = true, session = {}, natRelease = {}, natWait = {},
  pt = { of = {}, next = 1, done = 0, skip = {}, seen = true } }
G.failidOn = function() return true end
G.coSay = function(t) SAID[#SAID + 1] = t end
G.restale = function() return false end
G.noteOthers, G.sameSpotSay, G.pullBuildLog, G.preCancelled = function() end, function() end, function() end, function() end
function send(k, p) SENT[#SENT + 1] = { k = k, p = p } end
function nativeCtl(l) CTL[#CTL + 1] = l end
function expireShipIds() end
function logMargin() end
function gameTime() return NOW end
function gameSpeed() return SPEED end
function releaseOne(r, at) RELEASED[#RELEASED + 1] = r.id .. "@" .. at end
function log(t) LOGS[#LOGS + 1] = t end
""" % (role, me) + turns + pend + cancel + rel.replace("local function", "function"))
    return L


def hold(L, id, at=1000):
    L.execute("G.natRelease[#G.natRelease + 1] = { id = %d, at = %d, paused = true, frame0 = G.frames }" % (id, at))


def tick(L, clock):
    L.execute("CLOCK = %s; G.frames = 100 + math.floor(CLOCK * 60); runNativeRelease()" % clock)


lst = lambda L, n: list(L.globals()[n].values())
held = lambda L: L.eval("#G.natRelease")
ahead = lambda L, seq: bool(L.eval("G.ptMayGo(%d)" % seq))

# the builder
L = game("cyrus#1", "client")
hold(L, 142)
tick(L, 0); tick(L, 11)
check(lst(L, "RELEASED") == [] and held(L) == 1, "no turn after 11 s: still held (it was released alone: the drift of #722)", lst(L, "RELEASED"))
L.execute("H.nat_ticket('host', { origin = 'cyrus#1', id = 142, seq = 1 })")
tick(L, 22)
check(lst(L, "RELEASED") == ["142@1000"] and held(L) == 0, "its turn comes after 22 s: released in its turn", lst(L, "RELEASED"))

L = game("cyrus#1", "client")
hold(L, 142)
tick(L, 0); tick(L, 31); tick(L, 31.1)
check(lst(L, "RELEASED") == [] and held(L) == 0 and lst(L, "CTL") == ["failid 142", "releaseid 142"], "no turn in 30 s: refused by the engine, the tool gets its answer", lst(L, "CTL"))
check(L.eval("SENT[1].k == 'nat_cancel' and SENT[1].p.noturn == true and SENT[1].p.id == 142") and len(lst(L, "SAID")) == 1, "  the others are told, its player too")
L.execute("H.nat_ticket('host', { origin = 'cyrus#1', id = 142, seq = 1 })")
check(ahead(L, 2), "  a turn that comes after is not waited for by turn 2")

# the host is past its time
H = game("Kevin", "host")
H.execute("NOW = 2000; SPEED = 1; H.nat_pending('c', { origin = 'cyrus#1', id = 142, at = 1000, paused = true })")
check(H.eval("#SENT == 1 and SENT[1].k == 'nat_late' and SENT[1].p.id == 142") and H.eval("#G.natWait") == 0 and H.eval("G.pt.next") == 1,
      "the host hears of it 5 steps late: no turn, nothing held, every game told")
H.execute("NOW = 1000; SPEED = 0; H.nat_pending('c', { origin = 'cyrus#1', id = 143, at = 1000, paused = true })")
check(H.eval("SENT[2].k == 'nat_ticket' and SENT[2].p.seq == 1") and H.eval("#G.natWait") == 1, "  heard of in time: its turn, as before")
H.execute("NOW = 2000; H.nat_pending('c', { origin = 'cyrus#1', id = 144, at = 1000 })")
check(H.eval("#SENT") == 2 and H.eval("#G.natWait") == 2, "  a build that is not of a pause: as before")

# the builder is told, an older build still held
L = game("cyrus#1", "client")
hold(L, 141); hold(L, 142)
L.execute("H.nat_ticket('host', { origin = 'cyrus#1', id = 141, seq = 2 }); G.pt.done = 0")
L.execute("H.nat_late('host', { origin = 'cyrus#1', id = 142 })")
tick(L, 1)
check(lst(L, "CTL") == ["failid 142"] and held(L) == 2, "left out while an older build waits for its turn: nothing lets the older one go", lst(L, "CTL"))
L.execute("G.ptDone(1)")
tick(L, 1.1)
check(lst(L, "RELEASED") == ["141@1000"], "  the older one goes in its turn", lst(L, "RELEASED"))
check(lst(L, "CTL") == ["failid 142", "releaseid 142"] and held(L) == 0, "  and the one left out is answered after it", lst(L, "CTL"))

# a third game
T = game("Eier", "client")
T.execute("H.nat_pending('c', { origin = 'cyrus#1', id = 142, at = 1000, paused = true }); H.nat_late('h', { origin = 'cyrus#1', id = 142 })")
check(T.eval("#G.natWait") == 0 and T.eval("#SENT") == 0, "another player's game: no longer holding for it")
T.execute("H.nat_ticket('h', { origin = 'x', id = 9, seq = 1 }); H.nat_pending('c', { origin = 'cyrus#1', id = 150, at = 1000, paused = true }); H.nat_cancel('c', { origin = 'cyrus#1', id = 150, noturn = true }); H.nat_ticket('h', { origin = 'cyrus#1', id = 150, seq = 2 }); G.ptDone(1)")
check(T.eval("#G.natWait") == 0 and ahead(T, 3), "  a build its player gave up (nat_cancel, no turn): its turn is not waited for")

# the switch
L = game("cyrus#1", "client")
L.execute("ENV.MPFEVER_TURNWAIT = '0'")
hold(L, 142)
tick(L, 0); tick(L, 11)
check(lst(L, "RELEASED") == ["142@1000"], "MPFEVER_TURNWAIT=0: released alone after 10 s (the bug)", lst(L, "RELEASED"))
H = game("Kevin", "host")
H.execute("ENV.MPFEVER_TURNWAIT = '0'; NOW = 2000; H.nat_pending('c', { origin = 'cyrus#1', id = 142, at = 1000, paused = true })")
check(H.eval("SENT[1].k") == "nat_ticket", "  and a turn given late")

print()
print("all ok" if not fails else "FAILED: %d" % len(fails))
sys.exit(1 if fails else 0)
