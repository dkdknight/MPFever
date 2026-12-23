"""Offline test: the tutorial is ended for a session on every game (0.9.13, #633, #644, G.tutorialOff).

#633 (gorik and Sentinel, 0.9.11, a new game with the tutorial): four reloads for "script:mission" in the first ten minutes.
The only values apart in the two games' dumps were the tutorial script's own time and what is stamped with it:
  check 35: guiTimeSeconds 650.0000039 / 635.6000039, lastCompletedTime 586.2000029 / 571.8000029, tasks 33 to 36 guiSpawnTime
  check 36: guiTimeSeconds 680.6000039 / 655.6000039, lastCompletedTime 680.0000039 / 655.4000039, task 37 guiSpawnTime
mission_sim.script's postUpdate adds dt / the game's speed (0.2 s a call at speed 0) to guiTimeSeconds: each game of a session
has its own engine speed (the steps' pacing) and its own number of calls while it stands. #644 (Sven and Gregory): the same.
  - the host's game sends the game's own abort event (MissionWindow / abortMission, as the tutorial's button) as a window's
    command (an "act_req" of ui.log): every game applies it at the same step;
  - nothing is sent without a tutorial, nor with MPFEVER_TUTORIALKEEP=1 (the players are told, as before);
  - the check comes back 30 s later and sends it again, three times at most;
  - the launcher says it in the chat ("tutoff").
Needs lupa (pip install lupa). Run: python tests/test_tutorialoff0913.py
"""
import os, re, sys

try:
    import lupa.lua52 as lupa
except ImportError:
    print("lupa is not installed (pip install lupa): test skipped")
    sys.exit(0)

HERE = os.path.dirname(os.path.abspath(__file__))
bridge = open(os.path.join(HERE, "..", "mod", "mpfever_1", "content", "mpfever_bridge.script.lua"), encoding="utf-8").read().replace("\r\n", "\n")
main = open(os.path.join(HERE, "..", "launcher", "MainForm.cs"), encoding="utf-8-sig").read()
fails = []


def check(cond, name):
    print(("ok   " if cond else "FAIL ") + name)
    if not cond:
        fails.append(name)


m = re.search(r"^G\.tutorialOff = function\(.*?^end\n", bridge, re.S | re.M)
check(m is not None, "G.tutorialOff found")
if not m:
    sys.exit(1)


def runtime(env=None):
    L = lupa.LuaRuntime(unpack_returned_tuples=True)
    L.execute('''
    G = {}; LOG = {}; ENV = {}; FILES = {}; BS = "\\\\"
    os.getenv = function(k) return ENV[k] end
    function log(s) LOG[#LOG + 1] = s end
    C = { DIR = "dir" }
    C.appendFile = function(path, text) FILES[#FILES + 1] = { path = path, text = text } end
    C.line = function(kind, p) LINE = { kind = kind, p = p }; return kind end
    ''')
    for k, v in (env or {}).items():
        L.execute('ENV["%s"] = "%s"' % (k, v))
    L.execute(m.group(0))
    return L


L = runtime()
check(L.eval("G.tutorialOff(false)") is False and L.eval("#FILES") == 0, "no tutorial: nothing sent")
check(L.eval("G.tutorialOff(true)") is True, "a tutorial: ended")
check(L.eval("#FILES") == 1 and L.eval("FILES[1].path") == "dir\\ui.log", "one line appended to ui.log")
check(L.eval("LINE.kind") == "act_req" and L.eval("LINE.p.fn") == "makeScriptingSendEventCmd", "an act_req of makeScriptingSendEventCmd (stamped and applied by every game)")
check(L.eval("LINE.p.args.n") == 4 and L.eval("LINE.p.args[1]") == "" and L.eval("LINE.p.args[2]") == "MissionWindow"
      and L.eval("LINE.p.args[3]") == "abortMission" and L.eval("LINE.p.args[4]") is True,
      "the game's own abort event: ('', 'MissionWindow', 'abortMission', true)")
check(L.eval("LINE.p.tok") == "tutorial" and L.eval("LINE.p.id") == 1, "its own token, id 1")
L.eval("G.tutorialOff(true)")
check(L.eval("LINE.p.id") == 2 and L.eval("G.tutorialReq") == 2, "a second send has another id")
check(L.eval("#LOG") == 2 and "MPFEVER_TUTORIALKEEP" in L.eval("LOG[1]"), "logged, with the switch's name")

L = runtime({"MPFEVER_TUTORIALKEEP": "1"})
check(L.eval("G.tutorialOff(true)") is False and L.eval("#FILES") == 0, "MPFEVER_TUTORIALKEEP=1: nothing sent")

# the game's script: the event this relies on (checked on the game's own file when the game is there)
check('G.tutorialOff(found)' in bridge and 'what = "tutoff"' in bridge and 'what = "tutorial"' in bridge,
      "H.session: ended, 'tutoff' told; otherwise 'tutorial' as before")
check("(G.tutorialReq or 0) < 3" in bridge and "G.tutorialSentAt > 1800" in bridge, "looked at again after 1800 frames, three sends at most")
check(bridge.index("G.tutorialOff = function") < bridge.index("H.session = function(from, p)"), "defined before H.session")
check('m.Payload.Contains("tutoff")' in main and 'else if (m.Payload.Contains("tutorial"))' in main, "launcher: its own chat line for 'tutoff', the old one otherwise")
check(main.index('m.Payload.Contains("tutoff")') < main.index('else if (m.Payload.Contains("tutorial"))'), "'tutoff' is tested first")

print("\n%s" % ("ALL PASS" if not fails else "%d FAILED: %s" % (len(fails), ", ".join(fails))))
sys.exit(1 if fails else 0)
