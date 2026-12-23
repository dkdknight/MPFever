"""The autotest scenario `rmorder` (0.9.13, #658), without a game.

A game that replays a build removed its nodes in the engine's order (ascending ids), its builder's game in its tool's order;
0.9.13 puts the replay's in the tool's order (C.orderAsTool, MPFEVER_RMORDER=0: as before). No script holds a tool, so the
scenario makes a build of the tool's shape with its removed nodes in DESCENDING ids: a road of K pieces, then one build that
takes all but the last away and joins the dead end to the last node kept (replayed by the tool's own proposal on the other
games, G.trackMergeNative -> replayNativeStreet -> C.rebuildNativeWithConstruction).
Checked here: the handler exists and loads the module; the bridge logs both orders and the "removed in the tool's order" line
on the street way; and the scenario RUNS on a made-up game with the real C.orderAsTool: the pieces, the order sent (whatever
MPFEVER_RMORDER says on the builder's game), the maps, a refusal with maps tried again without, an engine removal that takes
other nodes, a proposal that keeps the engine's order, no place.
Needs lupa. Run: python tests/test_rmscen0913.py
"""
import os
import re
import sys

import lupa

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(HERE, "..")
failures = []


def read(*parts):
    with open(os.path.join(ROOT, *parts), encoding="utf-8") as f:
        return f.read().replace("\r\n", "\n")


def check(what, cond):
    print(("  ok    " if cond else "  FAIL  ") + what)
    if not cond:
        failures.append(what)


auto = read("mod", "mpfever_1", "content", "mpfever_autotest.lua")
bridge = read("mod", "mpfever_1", "content", "mpfever_bridge.script.lua")
common = read("mod", "mpfever_1", "content", "mpfever_common.lua")

m = re.search(r"^H\.rmorder = function\(from, p\)\n.*?^end\n", auto, re.S | re.M)
check("H.rmorder is there", m is not None)
SC = m.group(0) if m else ""
kinds = re.search(r"G\.AUTOTEST_KINDS = \{\}\nfor n in \((.*?)\):gmatch", bridge, re.S)
names = set(re.findall(r"[a-z_0-9]+", " ".join(re.findall(r'"([^"]*)"', kinds.group(1))))) if kinds else set()
check("'rmorder' loads the module (G.AUTOTEST_KINDS)", "rmorder" in names)
oat = re.search(r"^function C\.orderAsTool\(list, tool\)\n.*?^end\n", common, re.S | re.M)
check("C.orderAsTool is in the common file", oat is not None)

print("the replaying game's lines (replayNativeStreet)")
street = bridge[bridge.index("local function replayNativeStreet(a)"):bridge.index("G.replayStreetWithObjects = function(a)")] \
    if "G.replayStreetWithObjects = function(a)" in bridge else ""
street = bridge[bridge.index("local function replayNativeStreet(a)"):]
street = street[:street.index("\nend\n")]
check("both orders logged when several nodes go", 'native street: removal nodes tool {" .. table.concat(tl, ","):sub(1, 600) .. "} engine {"' in street
      and "if capNodes > 1 then" in street)
check("the tool's order said once the command is made", "native street: removed in the tool's order: \" .. C.rmOrder" in street
      and street.index('failed("native street command") return end') < street.index("native street: removed in the tool's order"))
check("the construction way still says it", "native construction: removed in the tool's order: \" .. C.rmOrder" in bridge)
check("the fix and its switch are where the scenario counts on them", 'if os.getenv("MPFEVER_RMORDER") ~= "0" then' in common
      and "local o = C.orderAsTool(rsp.removedNodes, st.removedNodes)" in common)
check("a removal the tool joined again goes the tool's proposal's way", "G.trackMergeNative = function(probe)" in bridge
      and 'if #added == 0 or #(st.removedSegments or {}) <= #added then return false end' in bridge)

print("the scenario's text")
check("descending ids, both lists", SC.count("table.sort(rm") == 2 and "function(a, b) return a > b end" in SC)
check("made as the replays make theirs", "C.rebuildNativeWithConstruction(m, nil, rm, { noMaps = not maps })" in SC)
check("the order forced whatever the switch says here", 'C.orderAsTool(sp[f[1]], f[2])' in SC and "P.proposal = sp" in SC)
check("the engine's objects kept until the build is applied", "AUTO.keep = { rm = rm, P = P, sp = sp }" in SC and "AUTO.keep = nil" in SC)
check("copies through C.marshal, never the component itself", "comp = C.marshal(api.engine.getComponent(s, CT.BASE_EDGE))" in SC
      and "comp = C.marshal(api.engine.getComponent(nd, CT.BASE_NODE))" in SC)

lua = lupa.LuaRuntime(unpack_returned_tuples=True)
lua.execute("C = {}")
lua.execute(oat.group(0) if oat else "")
lua.execute(r"""
ORDER = C.orderAsTool
function fresh(role, env)
	LINES, FINISHED, ENV = {}, 0, env or {}
	os.getenv = function(k) return ENV[k] end
	C = { ROLE = role, orderAsTool = ORDER, errors = {} }
	C.marshal = function(x) local t = {} for k, v in pairs(x) do t[k] = v end return t end
	C.ser = function(x) return "ser" end
	G = { waits = {}, frames = 0, wbp = function(sp) return sp end }
	AUTO = {}
	H = {}
	T = 1000
	-- the made-up map: dead end 5 with one old segment, ids given upwards
	EDGES = { [50] = { node0 = 4, node1 = 5 } }
	NODES = { [4] = true, [5] = true }
	NEXT = 100
	SENT, PLACES, REBUILDS = {}, {}, {}
	REFUSE_PIECE, REFUSE_MAPS, ENGINE_EXTRA, KEEP_ENGINE_ORDER = nil, false, false, false
	R = { allEdges = function() local l = {} for e in pairs(EDGES) do l[#l + 1] = e end table.sort(l) return l end }
	function log(s) LINES[#LINES + 1] = s end
	function shortErr(e) return tostring(e) end
	function gameTime() return T end
	function autoFinish() FINISHED = FINISHED + 1 end
	function groundZ(x, y, f) return f end
	function nodePosition(n) return NODES[n] and { x = n, y = 0, z = 0 } or nil end
	function playerContext() return {} end
	function matrixPlace(k) PLACES[#PLACES + 1] = k; return 5, { c = { roadTemplate = "t", roadStyle = "s", roadType = 0 } }, { x = 0, y = 0, z = 0 }, { x = 40, y = 0, z = 0 } end
	function buildMatrixProposal(o, n, pn, a)
		return { road = true, from = n, streetProposal = { edgesToAdd = { { entity = -2, type = 0, comp = { node0 = n, node1 = -1 } } } } }
	end
	api = { engine = { entityExists = function(e) return NODES[e] == true or EDGES[e] ~= nil end,
			getComponent = function(e, ct) return ct == "E" and EDGES[e] or (NODES[e] and { position = e } or nil) end,
			util = { getPlayer = function() return 1 end, proposal = { makeSegmentsRemoveProposal = function(list)
				-- the engine's own removal: ascending ids; the nodes whose every segment goes
				local segs, gone, nodes = {}, {}, {}
				for _, s in ipairs(list) do segs[#segs + 1] = { entity = s }; gone[s] = true end
				table.sort(segs, function(a, b) return a.entity < b.entity end)
				for n in pairs(NODES) do
					local all, any = true, false
					for e, c in pairs(EDGES) do if c.node0 == n or c.node1 == n then any = true; if not gone[e] then all = false end end end
					if any and all then nodes[#nodes + 1] = { entity = n } end
				end
				if ENGINE_EXTRA then nodes[#nodes + 1] = { entity = 5 } end
				table.sort(nodes, function(a, b) return a.entity < b.entity end)
				return { proposal = { removedSegments = segs, removedNodes = nodes } }
			end } } },
		type = { ComponentType = { BASE_EDGE = "E", BASE_NODE = "N" } } }
	-- the replays' own maker: the engine's lists, in the tool's order unless MPFEVER_RMORDER=0 (the real C.orderAsTool)
	C.rebuildNativeWithConstruction = function(m, conv, rm, opts)
		REBUILDS[#REBUILDS + 1] = { m = m, opts = opts }
		local sp = { addedSegments = m.proposal.addedSegments, removedSegments = rm.proposal.removedSegments, removedNodes = rm.proposal.removedNodes }
		if os.getenv("MPFEVER_RMORDER") ~= "0" then
			sp.removedNodes = C.orderAsTool(rm.proposal.removedNodes, m.proposal.removedNodes) or sp.removedNodes
			sp.removedSegments = C.orderAsTool(rm.proposal.removedSegments, m.proposal.removedSegments) or sp.removedSegments
		end
		if KEEP_ENGINE_ORDER then
			return setmetatable({}, { __index = function(_, k) if k == "proposal" then
				return setmetatable({}, { __index = function(_, f) return rm.proposal[f] end, __newindex = function() end }) end end, __newindex = function() end })
		end
		return { proposal = sp, maps = not opts.noMaps }
	end
	function deferredSend(cmd, cb, proposal)
		if cmd.road then
			local i = #SENT + 1
			SENT[i] = "road from " .. cmd.from
			if REFUSE_PIECE and REFUSE_PIECE(i) then return cb({}, false) end
			NEXT = NEXT + 1; local node = NEXT; NEXT = NEXT + 1; local seg = NEXT
			NODES[node] = true
			EDGES[seg] = { node0 = cmd.from, node1 = node }
			return cb({}, true)
		end
		local nodes, segs = {}, {}
		for i, x in ipairs(cmd.proposal.removedNodes) do nodes[i] = x.entity end
		for i, x in ipairs(cmd.proposal.removedSegments) do segs[i] = x.entity end
		SENT[#SENT + 1] = "merge nodes " .. table.concat(nodes, ",") .. " segs " .. table.concat(segs, ",") .. (cmd.maps and " maps" or " nomaps")
			.. " given " .. tostring(proposal == cmd)
		if REFUSE_MAPS and cmd.maps then return cb({ resultProposalData = { errorState = { messages = {} } } }, false) end
		if REFUSE_ALL then return cb(nil, false) end
		for _, n in ipairs(nodes) do NODES[n] = nil end
		for _, s in ipairs(segs) do EDGES[s] = nil end
		NEXT = NEXT + 1
		local ad = cmd.proposal.addedSegments[1].comp
		EDGES[NEXT] = { node0 = ad.node0, node1 = ad.node1 }
		return cb({}, true)
	end
	REFUSE_ALL = false
end
function run(frames)
	for _ = 1, frames do
		G.frames = G.frames + 1
		T = T + 3
		local due = {}
		for i = #G.waits, 1, -1 do if G.waits[i].at <= G.frames then due[#due + 1] = table.remove(G.waits, i) end end
		for i = #due, 1, -1 do due[i].fn() end
	end
end
function has(t, s) for _, l in ipairs(t) do if l:find(s, 1, true) then return true end end return false end
""")
lua.execute("H = {}")
lua.execute(SC)
lua.execute("RMORDER = H.rmorder")
ev = lua.eval

print("the builder's game, the fix on")
lua.execute("""
fresh("host")
RMORDER("launcher", { role = "host" })
run(3000)
""")
check("five pieces, one build each, each from the node before", ev('SENT[1] == "road from 5"') and ev('SENT[2] == "road from 101"')
      and ev('SENT[5] == "road from 107"') and ev("#SENT == 6"))
check("then ONE build: 3 nodes and 4 segments in descending ids, with maps, its proposal given with it",
      ev('SENT[6] == "merge nodes 105,103,101 segs 108,106,104,102 maps given true"'))
check("the build in a capture's form: the tool's order, the new piece to the last node kept", ev("REBUILDS[1].m.proposal.removedNodes[1].entity == 105")
      and ev("REBUILDS[1].m.proposal.removedSegments[4].entity == 102") and ev("REBUILDS[1].m.proposal.addedSegments[1].comp.node1 == 107")
      and ev("REBUILDS[1].m.proposal.addedSegments[1].comp.node0 == 5") and ev("REBUILDS[1].m.proposal.addedSegments[1].entity == -1"))
check("its maps: the new piece for the four old ones", ev("#REBUILDS[1].m.proposal.new2oldSegments[-1] == 4") and ev("REBUILDS[1].m.proposal.old2newSegments[104][1] == -1"))
check("both orders said", ev('has(AUTO.results, "removed nodes sent {105,103,101}, the engine\'s own order {101,103,105}")')
      and ev('has(AUTO.results, "removed segments sent {108,106,104,102}, the engine\'s {102,104,106,108}")'))
check("built: 6 segments before, 3 after, no removed node left", ev('has(AUTO.results, "BUILT at t=")') and ev('has(AUTO.results, "segments 6 -> 3, removed nodes still here 0")'))
check("the line to look for on the other game", ev('has(AUTO.results, "removed in the tool\'s order: 3 node(s) and 4 segment(s)")'))
check("finished once, nothing kept", ev("FINISHED == 1") and ev("AUTO.keep == nil"))
check("the map: dead end 5 joined to 107, the last piece stands", ev("EDGES[111].node0 == 5 and EDGES[111].node1 == 107") and ev("EDGES[110] ~= nil and EDGES[102] == nil")
      and ev("NODES[107] == true and NODES[109] == true and NODES[103] == nil"))

print("the builder's game with MPFEVER_RMORDER=0: its own order all the same")
lua.execute("""
fresh("host", { MPFEVER_RMORDER = "0" })
RMORDER("launcher", { role = "host" })
run(3000)
""")
check("descending ids sent (the switch is the replays')", ev('SENT[6] == "merge nodes 105,103,101 segs 108,106,104,102 maps given true"') and ev("FINISHED == 1"))

print("MPFEVER_RMORDER_K=4 and MPFEVER_RMORDER_MAPS=0")
lua.execute("""
fresh("client", { MPFEVER_RMORDER_K = "4", MPFEVER_RMORDER_MAPS = "0" })
RMORDER("launcher", { role = "client" })
run(3000)
""")
check("four pieces, two nodes, no maps", ev('SENT[5] == "merge nodes 103,101 segs 106,104,102 nomaps given true"') and ev("REBUILDS[1].m.proposal.new2oldSegments == nil"))
check("the client's place is not the host's", ev("PLACES[1] == 117"))
lua.execute("""
fresh("host")
RMORDER("launcher", { role = "host" })
""")
check("the host's place", ev("PLACES[1] == 217"))

print("refused with its maps: once more without")
lua.execute("""
fresh("host")
REFUSE_MAPS = true
RMORDER("launcher", { role = "host" })
run(3000)
""")
check("two tries, the second without maps, built", ev("#SENT == 7") and ev('SENT[7] == "merge nodes 105,103,101 segs 108,106,104,102 nomaps given true"')
      and ev('has(AUTO.results, "refused with its maps")') and ev('has(AUTO.results, "BUILT at t=")') and ev("FINISHED == 1"))
lua.execute("""
fresh("host", { MPFEVER_RMORDER_MAPS = "0" })
REFUSE_ALL = true
RMORDER("launcher", { role = "host" })
run(3000)
""")
check("refused without maps: said, nothing proven, finished", ev('has(AUTO.results, "REFUSED")') and ev('has(AUTO.results, "nothing proven")') and ev("FINISHED == 1"))

print("what proves nothing is said so")
lua.execute("""
fresh("host")
ENGINE_EXTRA = true
RMORDER("launcher", { role = "host" })
run(3000)
""")
check("the engine's removal takes another node: nothing built", ev("#SENT == 5") and ev('has(AUTO.results, "nothing built, nothing proven")') and ev("FINISHED == 1"))
lua.execute("""
fresh("host")
KEEP_ENGINE_ORDER = true
RMORDER("launcher", { role = "host" })
run(3000)
""")
check("a proposal that keeps the engine's order: nothing built", ev("#SENT == 5") and ev('has(AUTO.results, "could NOT be put in another order")') and ev("FINISHED == 1"))
lua.execute("""
fresh("host")
REFUSE_PIECE = function(i) return true end
RMORDER("launcher", { role = "host" })
run(3000)
""")
check("every piece refused: 8 dead ends tried, then finished", ev("#PLACES == 8") and ev('has(AUTO.results, "no place for a road of 5 pieces")') and ev("FINISHED == 1"))
lua.execute("""
fresh("host")
REFUSE_PIECE = function(i) return i == 3 end
RMORDER("launcher", { role = "host" })
run(3000)
""")
check("one piece refused: another dead end, the whole road again", ev("#PLACES == 2") and ev('has(AUTO.results, "spot 1, piece 3: refused: another dead end")')
      and ev('has(AUTO.results, "BUILT at t=")') and ev("FINISHED == 1"))

print("not this game's turn")
lua.execute("""
fresh("client")
RMORDER("launcher", { role = "host" })
run(100)
""")
check("nothing done", ev("#SENT == 0") and ev("FINISHED == 0") and ev("AUTO.running == nil"))

print()
if failures:
    print("FAILED: " + str(len(failures)))
    for f in failures:
        print("  - " + f)
    sys.exit(1)
print("all passed")
