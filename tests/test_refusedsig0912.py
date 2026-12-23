"""Offline test: a refused replay's signatures leave the list of its game time (0.9.12, #656, SIM.dropReplaySigs).

#656 (js and Marlin, 0.9.11, 2026-12-22): in a pause at t=65000 js tried six times a retaining wall of the "Railway Underpass"
mod (js:55 to js:60), each "rebuilt as 'bare' after 3 refused form(s)" then REFUSED on both games alike. Each try's signature
had gone to the simulation's list of the builds applied at this game time ("replaying"), and a refusal only took the count
back ("replay_unused"): the six stayed listed while the pause lasted, and every later build of the pause was logged as
"capture: build ... differs from the action(s) applied at this time (<the six>)", 40 lines on one game and 52 on the other;
a later build alike would have been taken for the engine's second application of a build never made, and not shipped.
  - SIM.dropReplaySigs(st, t, sigs) takes one of each signature off the list of that game time, and only of that time;
  - the paused action's refusal ("replay_unused") carries its signatures (its own and its rebuilt form's), the native replay's
    refusal (replaySend) carries the one its "replaying" event gave, the simulation's own refused action drops its own;
  - an action applied keeps its signature (the engine's second application is still recognised);
  - MPFEVER_KEEPREFUSED=1: kept, as before.
Needs lupa (pip install lupa). Run: python tests/test_refusedsig0912.py
"""
import os, re, sys

try:
    import lupa.lua52 as lupa
except ImportError:
    print("lupa is not installed (pip install lupa): test skipped")
    sys.exit(0)

HERE = os.path.dirname(os.path.abspath(__file__))
bridge = open(os.path.join(HERE, "..", "mod", "mpfever_1", "content", "mpfever_bridge.script.lua"), encoding="utf-8").read().replace("\r\n", "\n")
fails = []


def check(cond, name):
    print(("ok   " if cond else "FAIL ") + name)
    if not cond:
        fails.append(name)


m = re.search(r"^SIM\.addReplaySig = function\(.*?^end\n", bridge, re.S | re.M)
m2 = re.search(r"^SIM\.dropReplaySigs = function\(.*?^end\n", bridge, re.S | re.M)
check(m is not None and m2 is not None, "SIM.addReplaySig and SIM.dropReplaySigs found")
if not (m and m2):
    sys.exit(1)


def runtime(env=None):
    L = lupa.LuaRuntime(unpack_returned_tuples=True)
    L.execute('SIM = {}; LOG = {}; ENV = {}; os.getenv = function(k) return ENV[k] end; function log(s) LOG[#LOG + 1] = s end')
    for k, v in (env or {}).items():
        L.execute('ENV["%s"] = "%s"' % (k, v))
    L.execute(m.group(0) + m2.group(0))
    # the simulation's handling of the three events, as the bridge's handleEvent does
    L.execute('''
    NOW = 65000
    function gameTime() return NOW end
    function event(st, name, param)
      if name == "replay_unused" then
        if st.replay and st.replay.at == gameTime() and st.replay.n > 0 then st.replay.n = st.replay.n - 1 end
        if type(param) == "table" and type(param.sigs) == "table" then SIM.dropReplaySigs(st, gameTime(), param.sigs) end
      elseif name == "replaying" then
        st.replay = { at = gameTime(), n = ((st.replay and st.replay.at == gameTime()) and st.replay.n or 0) + 1 }
        if type(param) == "table" and type(param.sig) == "string" then
          if not (st.replaySigs and st.replaySigs.at == gameTime()) then st.replaySigs = { at = gameTime(), list = {} } end
          st.replaySigs.list[#st.replaySigs.list + 1] = param.sig
        end
      elseif name == "replay_sig" then
        if type(param) == "table" and type(param.sig) == "string" then SIM.addReplaySig(st, gameTime(), param.sig) end
      end
    end
    ''')
    return L


WALL = "1/0/0/0/0/0/0/0/0/0/retaining_wall_line.con@120,44"
BARE = "0/0/0/0/0/0/0/0/0/0/retaining_wall_line.con@120,44"
HOUSE = "0/0/0/0/0/0/0/0/0/1/|rm|b_res_l1_3x4_02.con@-5133,1813"

# js's six refused tries in a pause, then nothing listed
L = runtime()
L.execute("ST = {}")
ev = L.eval("function(name, sig, sigs) local p = {} p.sig = sig if sigs then p.sigs = {} for s in sigs:gmatch('[^;]+') do p.sigs[#p.sigs + 1] = s end end event(ST, name, p) end")
for k in range(6):
    ev("replaying", WALL, None)
    ev("replay_sig", BARE, None)
    ev("replay_unused", None, WALL + ";" + BARE)
check(L.eval("#ST.replaySigs.list") == 0 and L.eval("ST.replay.n") == 0, "six refused tries in a pause: nothing left listed for this time, none expected")

# a build applied keeps its signature; a refused one beside it leaves alone
L = runtime()
L.execute("ST = {}")
ev = L.eval("function(name, sig, sigs) local p = {} p.sig = sig if sigs then p.sigs = {} for s in sigs:gmatch('[^;]+') do p.sigs[#p.sigs + 1] = s end end event(ST, name, p) end")
ev("replaying", HOUSE, None)
ev("replaying", WALL, None)
ev("replay_unused", None, WALL)
check(L.eval("#ST.replaySigs.list") == 1 and L.eval("ST.replaySigs.list[1]") == HOUSE, "an applied build's signature stays, the refused one's goes")
check("1 signature(s) taken off this time's list (1 left)" in L.eval("LOG[#LOG]"), "said in the log: " + L.eval("LOG[#LOG]"))
# twice the same signature listed (two tries, one refused): one of them only
ev("replaying", WALL, None)
ev("replaying", WALL, None)
ev("replay_unused", None, WALL)
check(L.eval("#ST.replaySigs.list") == 2, "the same build tried twice, refused once: one signature taken off only")
# a refusal without signatures (an older game's message, a dry run): the count only, as before
n0 = L.eval("ST.replay.n")
L.execute('event(ST, "replay_unused", {})')
check(L.eval("#ST.replaySigs.list") == 2 and L.eval("ST.replay.n") == n0 - 1, "a refusal without signatures: the count only, as before")
# another game time: its list is not touched
check(L.eval('SIM.dropReplaySigs(ST, 65200, { "%s" })' % WALL) == 0 and L.eval("#ST.replaySigs.list") == 2, "a refusal of another game time: this time's list is not touched")
check(L.eval('SIM.dropReplaySigs(ST, 65000, nil)') == 0 and L.eval('SIM.dropReplaySigs({}, 65000, { "x" })') == 0, "no signatures, no list: nothing")

L = runtime({"MPFEVER_KEEPREFUSED": "1"})
L.execute("ST = {}")
ev = L.eval("function(name, sig, sigs) local p = {} p.sig = sig if sigs then p.sigs = { sigs } end event(ST, name, p) end")
ev("replaying", WALL, None)
ev("replay_unused", None, WALL)
check(L.eval("#ST.replaySigs.list") == 1, "MPFEVER_KEEPREFUSED=1: kept, as before")

# the bridge's three refusal paths carry the signatures
check('if type(param) == "table" and type(param.sigs) == "table" then SIM.dropReplaySigs(st, gameTime(), param.sigs) end' in bridge,
      'the simulation\'s "replay_unused" drops the signatures it is given')
check('if not r.success then pcall(toSim, "replay_unused", { sigs = sigsSent }) end' in bridge
      and "C.rebuiltSigSeen = sigsSent" in bridge and "C.rebuiltSigHook = nil; C.rebuiltSigSeen = nil" in bridge
      and 'if type(C.rebuiltSigSeen) == "table" and type(rs) == "string" then C.rebuiltSigSeen[#C.rebuiltSigSeen + 1] = rs end' in bridge,
      "a paused action refused: its own and its rebuilt form's signatures go with the refusal")
check('pcall(toSim, "replay_unused", { sigs = sigOut and { sigOut } or nil })' in bridge
      and 'G.replaySigOut = (okg and type(sig) == "string") and sig or nil' in bridge,
      "a native replay refused (replaySend): the signature of its \"replaying\" event goes with the refusal")
i = bridge.find("local sigsHere = { SIM.sigListed, r.rebuiltSig }")
check(i > 0 and "if SIM.dropReplaySigs(st, now, sg) > 0 then changed = true end" in bridge[i:i + 900]
      and "if C.actionMakesProposal(a) and not r.success then" in bridge[i:i + 700],
      "the simulation's own refused action drops its signatures")

print(f"\n{len(fails)} failure(s)" if fails else "\nall passed")
sys.exit(1 if fails else 0)
