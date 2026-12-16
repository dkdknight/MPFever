"""Offline test of #599 (0.9.10, mpfever_common.lua C.cfgSent / C.cfgAnswered / C.cfgFlying in C.cfgGuard, the bridge's
executeAction; switch MPFEVER_CFGFLIGHT).

#599 (Samu host, Holzi, 0.9.9, 2026-12-11 19:34): after a resynchronisation's save, ORDER pulled Samu:312 into the turn of
Samu:313: two double slip switch builds of the same junction (a node window, configurations only), rebuilt in the same frame.
Neither saw a configuration on the node (the engine applies the first at its next step), so the second added one again:
ecs::Engine::AddComponent assertion, the host crashed.
  - repro (MPFEVER_CFGFLIGHT=0): the second build's guard sees no configuration, nothing replaced;
  - fix: the configurations a build sends are in flight until the engine answers; the next build's guard replaces them
    (the node in its list of configurations removed, applied after the first in the same step);
  - forgotten at the engine's answer, at a failed send, or after C.CFGFLIGHT_S s (a load that never answers);
  - a node never sent: as before (the engine's component only).
Needs lupa (pip install lupa). Run: python tests/test_cfgflight0910.py
"""
import os
import re
import sys

try:
    import lupa.lua52 as lupa
except ImportError:
    print("lupa is not installed (pip install lupa): test skipped")
    sys.exit(0)

HERE = os.path.dirname(os.path.abspath(__file__))
CONTENT = os.path.join(HERE, "..", "mod", "mpfever_1", "content")
fails = []


def check(cond, name, got=""):
    print(("ok   " if cond else "FAIL ") + name + (f" ({got})" if got != "" and not cond else ""))
    if not cond:
        fails.append(name)


common = open(os.path.join(CONTENT, "mpfever_common.lua"), encoding="utf-8").read().replace("\r\n", "\n")
bridge = open(os.path.join(CONTENT, "mpfever_bridge.script.lua"), encoding="utf-8").read().replace("\r\n", "\n")
m = re.search(r"^C\.cfgInFlight = .*?^function C\.cfgGuard\(.*?^end\n", common, re.S | re.M)
check(m is not None, "C.cfgSent, C.cfgAnswered, C.cfgFlying and C.cfgGuard found")


def runtime(env):
    L = lupa.LuaRuntime(unpack_returned_tuples=True)
    L.execute('''
C = {}
ENVV = {}
NOW = 100
os.getenv = function(k) return ENVV[k] end
os.clock = function() return NOW end
HAS = { [900] = true }
api = { type = { ComponentType = { BASE_NODE_CONFIG = "cfg" } },
  engine = { getComponent = function(n, ct) if ct == "cfg" and HAS[n] then return {} end return nil end } }
function lst(t) local o = {} for i, v in ipairs(t) do o[i] = tostring(v) end return table.concat(o, ',') end
''')
    for k, v in env.items():
        L.execute('ENVV["%s"] = "%s"' % (k, v))
    L.execute(m.group(0) if m else "")
    return L


# the scenario of #599: two builds of node 4711's configuration in one step
L = runtime({})
r1, n1 = L.eval("(function() local rm, n = C.cfgGuard({ { entity = 4711 } }, {}) return lst(rm), n end)()")
check(r1 == "" and n1 == 0, "the first build: the node has no configuration yet, nothing replaced", (r1, n1))
L.execute("SENT = C.cfgSent({ { entity = 4711 }, { entity = -2 } })")
check(L.eval("lst(SENT)") == "4711", "  sent: its configuration in flight (new nodes not noted)", L.eval("lst(SENT)"))
r2, n2 = L.eval("(function() local rm, n = C.cfgGuard({ { entity = 4711 } }, {}) return lst(rm), n end)()")
check(r2 == "4711" and n2 == 1, "the second build in the same step replaces it (never AddComponent twice)", (r2, n2))
L.execute("C.cfgAnswered(SENT)")
check(L.eval("C.cfgFlying(4711)") is False, "  forgotten at the engine's answer")
r3, _ = L.eval("(function() local rm, n = C.cfgGuard({ { entity = 4711 } }, {}) return lst(rm), n end)()")
check(r3 == "", "  then the engine's component decides again (here none)", r3)

# two in flight: forgotten after both answers
L.execute("A1 = C.cfgSent({ { entity = 5 } }); A2 = C.cfgSent({ { entity = 5 } }); C.cfgAnswered(A1)")
check(L.eval("C.cfgFlying(5)") is True, "two builds in flight: still in flight after the first answer")
L.execute("C.cfgAnswered(A2)")
check(L.eval("C.cfgFlying(5)") is False, "  forgotten after the second")

# no answer (a load): forgotten after C.CFGFLIGHT_S s
L.execute("C.cfgSent({ { entity = 6 } }); NOW = NOW + C.CFGFLIGHT_S + 1")
check(L.eval("C.cfgFlying(6)") is False, "no answer: forgotten after C.CFGFLIGHT_S s")

# a node configured on this game: as before
r4, n4 = L.eval("(function() local rm, n = C.cfgGuard({ { entity = 900 } }, {}) return lst(rm), n end)()")
check(r4 == "900" and n4 == 1, "a node configured here: replaced, as before", (r4, n4))

# repro: MPFEVER_CFGFLIGHT=0
L0 = runtime({"MPFEVER_CFGFLIGHT": "0"})
L0.execute("C.cfgSent({ { entity = 4711 } })")
r0, n0 = L0.eval("(function() local rm, n = C.cfgGuard({ { entity = 4711 } }, {}) return lst(rm), n end)()")
check(r0 == "" and n0 == 0, "repro (MPFEVER_CFGFLIGHT=0): the second build adds the configuration again", (r0, n0))

# the bridge notes a build's configurations when it goes, forgets them at the answer and at a failed send
ex = bridge[bridge.index("local cfgNodes = nil"):]
ex = ex[:ex.index("(0.7.15, #174) what this build takes away")]
check("cfgNodes = (isBuild and type(rcfgs) == \"table\") and C.cfgSent(rcfgs.add) or nil" in ex, "the bridge notes the build's configurations when it goes")
check(ex.index("C.cfgSent(rcfgs.add)") < ex.index("pcall(sendCommand, cmd, function("), "  before the command is sent")
cb = ex[ex.index("pcall(sendCommand, cmd, function("):]
check(cb.index("C.cfgAnswered(cfgNodes)") < cb.index("result.success = ok"), "  forgotten in the engine's answer")
check("if cfgNodes then C.cfgAnswered(cfgNodes); cfgNodes = nil end\n\t\tresult.err = \"send: \"" in ex, "  and at a failed send")

print()
print("FAILED: %d" % len(fails) if fails else "all passed")
sys.exit(1 if fails else 0)
