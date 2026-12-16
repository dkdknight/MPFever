"""Offline test of #596 (0.9.10, mpfever_ai.lua RL.ecall, the bridge's G.aiResume; switch MPFEVER_AIECALL).

#596 (mda20, 0.9.9, 2026-12-11, the computer companies' passenger trains on): a proposal's dry run (makeProposalData) failed in
the bridge's coroutine; the game read its error from the main Lua state, where the coroutine stood, and raised « Value is not a
string, but a thread » past every pcall of the plan, every 4 s, the step never ending.
  - repro (MPFEVER_AIECALL=0): an engine call that fails in the coroutine comes out of the plan's pcall (the game's wrong error
    is played here by an error raised by the resumer's side);
  - fix: RL.ecall hands the call to the bridge (coroutine.yield("ai pcall", f)), G.aiResume makes it with pcall out of the
    coroutine and resumes the plan with pcall's answer, in the same frame; the plan sees (false, why) and goes on;
  - out of a coroutine, or slicing off: plain pcall, as before;
  - an error still coming out of resume is caught by G.aiResume: (false, why), G.aiEscAt set, the step waits G.AIESC_WAIT frames.
Needs lupa (pip install lupa). Run: python tests/test_aiecall0910.py
"""
import os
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


ai = open(os.path.join(CONTENT, "mpfever_ai.lua"), encoding="utf-8").read().replace("\r\n", "\n")
bridge = open(os.path.join(CONTENT, "mpfever_bridge.script.lua"), encoding="utf-8").read().replace("\r\n", "\n")
a = ai.index("RL.BUDGET = tonumber(")
b = ai.index("local function L(E, s)")
block = ai[a:b]
ha = bridge.index("G.AIESC_WAIT = 3600")
hb = bridge.index("\nend\n", bridge.index("G.aiResume = function", ha)) + 5
helper = bridge[ha:hb]


def runtime(env):
    L = lupa.LuaRuntime(unpack_returned_tuples=True)
    L.execute('''
ENVV = {}
os.getenv = function(k) return ENVV[k] end
G = { frames = 1000 }
RL = {}
''')
    for k, v in env.items():
        L.execute('ENVV["%s"] = "%s"' % (k, v))
    L.execute(block)
    L.execute(helper)
    # the game's engine call: fails when made inside a coroutine with a wrong error the plan cannot catch (played by a flag the
    # resumer's side raises), fails normally out of one
    L.execute('''
ENGINE_CALLS = 0
function makeProposalData()
  ENGINE_CALLS = ENGINE_CALLS + 1
  local co, main = coroutine.running()
  if co and not main then ESCAPE = true; coroutine.yield("escape") end
  error("Construction Not Possible")
end
-- a plan in the bridge's coroutine, as mpfever_ai.lua does it
function plan()
  RL.sliceOn = true
  local okd, why = RL.ecall(function() return makeProposalData() end)
  RL.sliceOn = false
  return okd == false and ("refused: " .. tostring(why)) or "?"
end
-- the game's resume: the wrong error comes out of it when the plan's call failed inside the coroutine
local realResume = coroutine.resume
coroutine.resume = function(co, ...)
  local r = table.pack(realResume(co, ...))
  if ESCAPE then ESCAPE = false; error("Value is not a string, but a thread") end
  return table.unpack(r, 1, r.n)
end
''')
    return L


# the fix
L = runtime({})
L.execute('CO = coroutine.create(plan); OK, R = G.aiResume(CO)')
check(L.eval("OK") is True and "Construction Not Possible" in str(L.eval("R")), "the failing engine call is made out of the coroutine, "
      "the plan sees pcall's (false, why) and ends", L.eval("R"))
check(L.eval("coroutine.status(CO)") == "dead" and L.eval("G.aiEscAt") is None, "  in the same frame, nothing came out of the step")
check(L.eval("ENGINE_CALLS") == 1, "  the engine called once", L.eval("ENGINE_CALLS"))

# a call that works: its answers come back to the plan
L.execute('''
CO2 = coroutine.create(function() RL.sliceOn = true; local ok, a, b = RL.ecall(function() return 7, "x" end); RL.sliceOn = false; return ok and (a .. b) end)
OK2, R2 = G.aiResume(CO2)''')
check(L.eval("OK2") is True and L.eval("R2") == "7x", "  a call that works gives its answers back to the plan", L.eval("R2"))

# a plan that still yields its slices: suspended, resumed later
L.execute('''
CO3 = coroutine.create(function() RL.sliceOn = true; local ok = RL.ecall(function() return 1 end); coroutine.yield("ai slice"); RL.sliceOn = false; return "done" end)
OK3, R3 = G.aiResume(CO3); S3 = coroutine.status(CO3); OK3b, R3b = G.aiResume(CO3)''')
check(L.eval("OK3") is True and L.eval("R3") == "ai slice" and L.eval("S3") == "suspended" and L.eval("R3b") == "done",
      "  a slice given back stays a slice (resumed at the next frame)")

# out of a coroutine: plain pcall
L.execute('RL.sliceOn = true; OUT_OK, OUT_W = RL.ecall(function() error("boom") end); RL.sliceOn = false')
check(L.eval("OUT_OK") is False and "boom" in str(L.eval("OUT_W")), "out of a coroutine: plain pcall")

# an error still coming out of resume: caught, the step waits
L.execute('''
CO4 = coroutine.create(function() ESCAPE = true; coroutine.yield("x") end)
OK4, R4 = G.aiResume(CO4)''')
check(L.eval("OK4") is False and "came out of the step" in str(L.eval("R4")) and L.eval("G.aiEscAt") == 1000,
      "an error out of resume is caught: (false, why), the step waits a minute", L.eval("R4"))

# repro: MPFEVER_AIECALL=0, the wrong error comes out of everything
L0 = runtime({"MPFEVER_AIECALL": "0"})
L0.execute('CO = coroutine.create(plan); P_OK, P_ERR = pcall(G.aiResume, CO)')
check(L0.eval("P_OK") is False and "but a thread" in str(L0.eval("P_ERR")), "repro (MPFEVER_AIECALL=0): the error comes out of the step",
      L0.eval("P_ERR"))

# #618: a build sent from the step's coroutine (E.deferredSend) is sent out of it
L.execute('''
SENT_IN = nil
function deferredSend(cmd) local co, main = coroutine.running(); SENT_IN = (co == nil or main) and "main" or "coroutine"; if cmd == "bad" then error("engine says no") end; return "sent " .. cmd end
DS = G.aiOut(deferredSend)
G.aiCo = coroutine.create(function() local a = DS("stop"); local okb, eb = pcall(DS, "bad"); return a .. "|" .. tostring(okb) .. "|" .. tostring(eb) end)
OK5, R5 = G.aiResume(G.aiCo)
OUT5 = SENT_IN
DIRECT = DS("x"); DIRECT_IN = SENT_IN''')
check(L.eval("OK5") is True and str(L.eval("R5")).startswith("sent stop|false|") and str(L.eval("R5")).endswith("engine says no") and L.eval("OUT5") == "main",
      "#618: a build sent from the step is sent out of its coroutine, its answer and its error given back", L.eval("R5"))
check(L.eval("DIRECT") == "sent x" and L.eval("DIRECT_IN") == "main", "  called out of the step: sent as before")
check("env.deferredSend, env.replaySend = G.aiOut(deferredSend), G.aiOut(replaySend)" in bridge, "  the companies' env sends through G.aiOut")

# the bridge's step uses G.aiResume and waits after an escape
r = bridge[bridge.index("if G.aiMod and G.aiMod.tick and"):]
r = r[:r.index("G.aiFrameMax = math.max")]
check("okt, errt = G.aiResume(G.aiCo)" in r and "okt, errt = G.aiResume(G.aiCo, G.aiEnv(), st)" in r, "the bridge resumes the step with G.aiResume")
check("G.frames or 0) - G.aiEscAt < G.AIESC_WAIT" in bridge, "  and waits G.AIESC_WAIT frames after an escape")
check(ai.count("RL.ecall(function() return api.engine.util.proposal.makeProposalData(") == 7
      and "pcall(function() return api.engine.util.proposal.makeProposalData(" not in ai, "every dry run of the companies through RL.ecall")

print()
print("FAILED: %d" % len(fails) if fails else "all passed")
sys.exit(1 if fails else 0)
