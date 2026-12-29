"""A mod's window that sends the same event at every frame (0.9.15, mpfever_ui.script.lua U.evRepeat), offline.

CF's session (2026-12-29): the window of "Passages a Niveau SNCF" sent "SncfPnPersoSurveiller" about 50 times a second while it was
open, 776 actions in a minute, and the crossing the player chose there came 13 s after the click.
Run: python tests/test_evrepeat0915.py
"""
import os
import sys

import lupa.lua52 as lupa

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
src = open(os.path.join(ROOT, "mod", "mpfever_1", "content", "mpfever_ui.script.lua"), encoding="utf-8").read().replace("\r\n", "\n")
fails = []


def check(cond, name):
    print(("ok   " if cond else "FAIL ") + name)
    if not cond:
        fails.append(name)


a = src.index("\tU.evRepeat = function(key, now)")
b = src.index("\tapi.cmd.sendCommand = function(cmd, cb, progress)", a)


def new(env=None):
    L = lupa.LuaRuntime()
    L.execute("U = {} ENVV = {} os.getenv = function(k) return ENVV[k] end\n" + src[a:b])
    if env:
        L.globals().ENVV[env[0]] = env[1]
    f = L.eval("function(k, t) return U.evRepeat(k, t) end")
    return lambda k, ts: sum(1 for t in ts if not f(k, t))


s = new()
sent = s("watch 1", [i * 0.02 for i in range(600)])
check(20 <= sent <= 24, "50 a second for 12 s: 10 at first, then one a second (%d sent of 600)" % sent)
check(s("watch 1", [20.0]) == 1, "  after a pause it goes at once")
check(s("other", [20.1]) == 1, "  another event is not held")
s = new()
check(s("plus", [i * 0.12 for i in range(60)]) == 60, "a player who clicks 8 times a second: every click goes")
s = new()
check(s("a", [1.0] * 10) == 10 and s("b", [1.0] * 10) == 10, "ten at once: all go")
s = new()
check(sum(s("k%d" % i, [i * 0.001]) for i in range(900)) == 900, "900 different events: all go")
s = new(("MPFEVER_EVREPEAT", "0"))
check(s("watch 1", [i * 0.02 for i in range(600)]) == 600, "MPFEVER_EVREPEAT=0: all of them")
c = src[b:]
i, j = c.index("pcall(U.evRepeat, C.ser(margs), os.clock())"), c.index('sendLine("act_req", { tok = U.tok, id = U.seq, fn = tag.name')
check(i < j and 'tag.args[1]:find("::", 1, true)' in c[i - 260:i], "only a mod's events, before they are sent")
check("if cb then pcall(cb, nil, true, {}) end" in c[i:j], "  the window gets its answer all the same")

print("\n%d failure(s)" % len(fails) if fails else "\nall passed")
sys.exit(1 if fails else 0)
