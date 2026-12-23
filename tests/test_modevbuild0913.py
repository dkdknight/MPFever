"""Offline test: a build a mod's simulation script makes for an event every game applies is each game's own (0.9.13, #646;
SIM.modEvNote / modEvHit / modEvRun / modEvBuilt / modEvTake in the bridge, C.sigShape in mpfever_common.lua, MPFEVER_MODEVBUILD).

#646 (Bryvi and zombified, 2026-12-20 20:43:52). The host used Network Build Tools ("insert a node" in a road): its window sent
the event "network_build_tools.apply", shipped as Bryvi:84 and applied by both games at t=2403000; the mod's worker script (in the
simulation) built the new node on BOTH games from its handleEvent. Each game took that build for its own player's and shipped it
(Bryvi:85 and zombified#1:1: the same cost 4144, the same town statistics), and each refused the other's copy, its segment 89345
being replaced already ("unresolved edge#89345" 12 steps late, "native street refused {}"): resynchronisation #5 of two games
that were alike.
  - an event applied here as an action of this game time is noted; the mod's handler for it runs with its builds watched;
  - the build it sends is noted by its signature, and its capture (the engine's form, node configurations added) is taken for
    it once: not shipped; a second build alike at that time is the player's own;
  - a build of another shape at that time is not taken; another game time, another event: nothing noted;
  - the mod's api.cmd functions are back in place after the handler, also when it fails; its error is passed on;
  - a command made but never sent notes nothing;
  - the engine's build events (onPostBuildProposal: Auto Signals answers a player's build) never go that way;
  - MPFEVER_MODEVBUILD=0: as before.
Needs lupa. Run: python tests/test_modevbuild0913.py
"""
import os
import sys

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
CONTENT = os.path.join(ROOT, "mod", "mpfever_1", "content")
com = open(os.path.join(CONTENT, "mpfever_common.lua"), encoding="utf-8").read().replace("\r\n", "\n")
bridge = open(os.path.join(CONTENT, "mpfever_bridge.script.lua"), encoding="utf-8").read().replace("\r\n", "\n")
fails = []


def check(cond, name, got=""):
    print(("ok   " if cond else "FAIL ") + name + (f" ({got})" if got != "" and not cond else ""))
    if not cond:
        fails.append(name)


a = bridge.index("SIM.modEvNote = function(now, id, name)")
b = bridge.index("-- A build replayed here for another player is announced by the engine to every script as made by a player")
sim = bridge[a:b]
c0 = com.index("function C.buildSig(m)")
c1 = com.index("-- Whether replaying a command can reach onPreBuildProposal")
sigs = com[c0:c1]
check("function C.sigShape(sig)" in sigs, "C.sigShape is with the signatures")

# the wrapper of the mods' handlers, the capture, the two places that note an event
w = bridge[bridge.index("function DET.wrapModEvents()"):bridge.index("log(\"mod script events watched: \" .. k)")]
check('name ~= "onPostBuildProposal" and name ~= "onPreBuildProposal" and os.getenv("MPFEVER_MODEVBUILD") ~= "0"' in w,
      "the engine's build events never go that way; the switch MPFEVER_MODEVBUILD=0")
check("if okT and SIM.modEvHit(now, id, name) then return SIM.modEvRun(k, orig, u, st, src, id, name, param, ...) end" in w,
      "only an event noted for this game time runs watched")
check(w.index("p2[4] = false") < w.index("SIM.modEvHit"), "a replayed build is still announced as not made by a player first")
cap = bridge[bridge.index("local okg, sig = pcall(C.buildSig, compact)"):]
cap = cap[:cap.index("local ownerCo = nil")]
check(cap.index("SIM.modEvTake, now, sig") < cap.index("st.replaySigs and st.replaySigs.at == now"), "the capture asks before the replays' signatures")
check("each game builds it, not shipped" in cap and "state:set(st)\n\t\t\t\treturn" in cap, "the capture leaves it to each game")
check('if a.fn == "makeScriptingSendEventCmd" and type(a.args) == "table" then pcall(SIM.modEvNote, now, a.args[2], a.args[3]) end' in bridge,
      "the simulation notes an event it applies")
check('pcall(SIM.modEvNote, now, item.args[2], item.args[3])' in bridge, "and the events of a batch")
check('pcall(toSim, "mod_event", { id = a.args[2], name = a.args[3] })' in bridge and 'elseif name == "mod_event" then' in bridge,
      "a paused event is told to the simulation")

try:
    import lupa.lua52 as lupa
except ImportError:
    lupa = None
    print("lupa is not installed: the Lua part skipped")
if lupa:
    # the mod's proposal (the game's own form) and what the engine captured of it: one node config more
    RAW = ('{ streetProposal = { nodesToAdd = { {} }, nodesToRemove = {}, edgesToAdd = { {}, {} }, edgesToRemove = { 89345 }, edgeObjectsToAdd = {}, '
           'edgeObjectsToRemove = {}, nodeConfigsToAdd = {}, nodeConfigsToRemove = {} }, constructionsToAdd = {}, constructionsToRemove = {} }')
    CAP = ('{ proposal = { addedNodes = { {} }, removedNodes = {}, addedSegments = { {}, {} }, removedSegments = { {} }, edgeObjectsToAdd = {}, '
           'edgeObjectsToRemove = {}, nodeConfigsToAdd = { { entity = { k = "node", id = 65154, p = { x = 4203, y = -2791 } }, comp = { doubleSlipSwitch = false } } }, '
           'nodeConfigsToRemove = {} }, toAdd = {}, toRemove = {} }')
    OTHER = ('{ proposal = { addedNodes = { {}, {} }, removedNodes = {}, addedSegments = { {} }, removedSegments = {}, edgeObjectsToAdd = {}, '
             'edgeObjectsToRemove = {}, nodeConfigsToAdd = {}, nodeConfigsToRemove = {} }, toAdd = {}, toRemove = {} }')

    def runtime():
        L = lupa.LuaRuntime(unpack_returned_tuples=True)
        L.execute('''
        ENV = {}
        os.getenv = function(k) return ENV[k] end
        LOG = {}
        function log(s) LOG[#LOG + 1] = s end
        NOW = 2403000
        function gameTime() return NOW end
        STATE = {}
        state = { get = function() return STATE end, set = function(_, s) STATE = s end }
        SENT = {}
        MK = function(p) return { proposal = p } end
        SC = function(cmd) SENT[#SENT + 1] = cmd end
        api = { type = { ComponentType = { BASE_NODE = 1, CONSTRUCTION = 2 } }, engine = { getComponent = function() return nil end },
          cmd = { makeWorldBuildProposalCmd = MK, sendCommand = SC } }
        C = { marshal = function(v) return v end }
        SIM = {}
        ''' + sigs + sim)
        return L

    L = runtime()
    check(L.eval('C.sigShape(C.buildSig(%s))' % RAW) == "1/0/2/1/0/0" and L.eval('C.sigShape(C.buildSig(%s)) == C.sigShape(C.buildSig(%s))' % (RAW, CAP)),
          "the mod's proposal and its capture have one shape (1 node, 2 segments for 1), whatever the engine added")
    check(L.eval('C.buildSig(%s) ~= C.buildSig(%s)' % (RAW, CAP)), "  (their full signatures differ: a node configuration)")
    check(L.eval('C.sigShape("0/0/0/0/0/0/0/0/1/1/a.con@1,2/|rm|b.con@3,4")') == "0/0/0/0/1/1" and L.eval('C.sigShape("1/2")') is None
          and L.eval("C.sigShape(nil)") is None, "C.sigShape: constructions counted, removals' names left out, a short text refused")
    check(L.eval('SIM.modEvHit(2403000, "network_build_tools", "network_build_tools.apply")') is False, "nothing noted: no event to watch")
    L.execute('SIM.modEvNote(2403000, "network_build_tools", "network_build_tools.apply")')
    check(L.eval('SIM.modEvHit(2403000, "network_build_tools", "network_build_tools.apply")') is True, "Bryvi:84 applied at t=2403000: its event is watched")
    check(L.eval('SIM.modEvHit(2403200, "network_build_tools", "network_build_tools.apply")') is False
          and L.eval('SIM.modEvHit(2403000, "network_build_tools", "network_build_tools.preview")') is False, "another game time, another event: not watched")
    # the worker's handler: builds from handleEvent, and returns a value
    L.execute('''
    HANDLER = function(u, st, src, id, name, param)
      api.cmd.sendCommand(api.cmd.makeWorldBuildProposalCmd(%s, {}, true), function() end)
      api.cmd.makeWorldBuildProposalCmd(%s)   -- (made, never sent)
      return "done", id
    end
    R1, R2 = SIM.modEvRun("network_build_tools::/network_build_tools/worker.script", HANDLER, nil, nil, "worker.script.lua", "network_build_tools", "network_build_tools.apply", {})
    ''' % (RAW, OTHER))
    check(L.eval("R1") == "done" and L.eval("R2") == "network_build_tools", "the handler's results come back")
    check(L.eval("#SENT") == 1, "its command went to the engine")
    check(L.eval("api.cmd.makeWorldBuildProposalCmd == MK and api.cmd.sendCommand == SC"), "the mod's api.cmd functions are back in place")
    check(L.eval("SIM.modEvSigs.at") == 2403000 and L.eval("#SIM.modEvSigs.list") == 1, "one build noted for t=2403000 (the one sent)")
    check(any("each game builds it" in str(s) for s in L.eval("LOG").values()), "said in mod.log")
    # the capture on this game
    check(L.eval('SIM.modEvTake(2403000, C.buildSig(%s))' % OTHER) is None, "a build of another shape at that time is not taken (the player's own)")
    check(L.eval('SIM.modEvTake(2403200, C.buildSig(%s))' % CAP) is None, "the same shape at another game time is not taken")
    by = L.eval('SIM.modEvTake(2403000, C.buildSig(%s))' % CAP)
    check(by == "network_build_tools::/network_build_tools/worker.script", "its capture is taken for it: not shipped (Bryvi:85 and zombified#1:1 never go)", by)
    check(L.eval('SIM.modEvTake(2403000, C.buildSig(%s))' % CAP) is None, "once: a second build alike at that time is shipped")
    # a handler that fails
    L.execute('''
    OKE, ERR = pcall(SIM.modEvRun, "m", function() api.cmd.makeWorldBuildProposalCmd({}); error("boom", 0) end)
    ''')
    check(L.eval("OKE") is False and L.eval("ERR") == "boom", "a failing handler's error is passed on")
    check(L.eval("api.cmd.makeWorldBuildProposalCmd == MK and api.cmd.sendCommand == SC"), "  and the functions are back in place")
    # other commands of the handler are sent untouched
    L.execute('''
    SENT = {}
    SIM.modEvSigs = nil
    SIM.modEvRun("m", function() api.cmd.sendCommand("an event", 7) end)
    ''')
    check(L.eval("#SENT") == 1 and L.eval("SENT[1]") == "an event" and L.eval("SIM.modEvSigs") is None, "another command of the handler: sent, nothing noted")
print(f"\n{len(fails)} failure(s)" if fails else "\nall passed")
sys.exit(1 if fails else 0)
