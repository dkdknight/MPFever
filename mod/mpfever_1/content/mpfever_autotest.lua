-- MPFever: the autotest scenarios and the diagnostic probes of the bridge (mpfever_bridge.script.lua), moved out of it (0.9.8):
-- a player's game never parses them. The bridge loads this file at the first message it has no handler for (G.loadAutotest)
-- and calls the function it returns with the bridge's own locals this code uses, by name.
local function scenarios(E)
local AUTO, BS, C, CO, DET, G, H, K, NL, O = E.AUTO, E.BS, E.C, E.CO, E.DET, E.G, E.H, E.K, E.NL, E.O
local R, STEP, TAB, assetConName, autoFinish, buildMatrixProposal, deadEnds, deferredSend, gameSpeed, gameTime = E.R, E.STEP, E.TAB, E.assetConName, E.autoFinish, E.buildMatrixProposal, E.deadEnds, E.deferredSend, E.gameSpeed, E.gameTime
local groundZ, log, matrixPlace, nativeCtl, nodePosition, otherLeads, overshootReserve, playerContext, replayNative, replaySend = E.groundZ, E.log, E.matrixPlace, E.nativeCtl, E.nodePosition, E.otherLeads, E.overshootReserve, E.playerContext, E.replayNative, E.replaySend
local replayStop, send, shortErr, stampFor, terrainLead, terrainLeadSteps, toSim, uiRequest, vec = E.replayStop, E.send, E.shortErr, E.stampFor, E.terrainLead, E.terrainLeadSteps, E.toSim, E.uiRequest, E.vec
K.STOP_MODEL = "stations/street/small_stops/small_old.con"

local function roadProposal(fromNode, fromPos, toPos, tmpl)
	local sp = api.type.SimpleProposal.new()
	local n = api.type.NodeAndEntity.new()
	n.entity = -1
	n.comp.position = vec(toPos)
	sp.streetProposal.nodesToAdd[1] = n
	local e = api.type.SegmentAndEntity.new()
	e.entity = -1
	e.comp.node0 = fromNode
	e.comp.node1 = -1
	local t = { x = toPos.x - fromPos.x, y = toPos.y - fromPos.y, z = toPos.z - fromPos.z }
	e.comp.tangent0 = vec(t)
	e.comp.tangent1 = vec(t)
	e.comp.type = 0
	e.comp.typeIndex = -1
	e.type = 0
	e.streetEdge = api.type.BaseEdgeStreet.new()
	e.comp.roadTemplate = tmpl.roadTemplate
	e.comp.roadStyle = tmpl.roadStyle
	e.comp.roadType = tmpl.roadType
	local po = C.newOf("PlayerOwned")
	po.player = api.engine.util.getPlayer()
	e.playerOwned = po
	sp.streetProposal.edgesToAdd[1] = e
	return sp
end

local function stopProposal(edge)
	local c = api.engine.getComponent(edge, api.type.ComponentType.BASE_EDGE)
	local sp = api.type.SimpleProposal.new()
	sp.streetProposal.edgesToRemove[1] = edge
	local e = api.type.SegmentAndEntity.new()
	e.entity = -1
	e.comp.node0 = c.node0
	e.comp.node1 = c.node1
	e.comp.tangent0 = vec(c.tangent0)
	e.comp.tangent1 = vec(c.tangent1)
	e.comp.type = 0
	e.comp.typeIndex = -1
	e.type = 0
	e.streetEdge = api.type.BaseEdgeStreet.new()
	e.comp.roadTemplate = c.roadTemplate
	e.comp.roadStyle = c.roadStyle
	e.comp.roadType = c.roadType
	local po = C.newOf("PlayerOwned")
	po.player = api.engine.util.getPlayer()
	e.playerOwned = po
	sp.streetProposal.edgesToAdd[1] = e
	local eo = api.type.SimpleStreetProposal.EdgeObject.new()
	eo.edgeEntity = -1
	eo.param = 0.5
	eo.oneWay = false
	eo.left = true
	eo.model = K.STOP_MODEL
	eo.playerEntity = api.engine.util.getPlayer()
	eo.name = "MPF " .. C.ROLE
	sp.streetProposal.edgeObjectsToAdd[1] = eo
	return sp
end

local function autoStep(name, makeProposal, after)
	local okp, sp = pcall(makeProposal)
	if not okp or not sp then
		AUTO.results[#AUTO.results + 1] = name .. ": proposal error " .. tostring(sp)
		log("AUTOTEST " .. name .. ": proposal error " .. tostring(sp))
		return after(false)
	end
	local okc, err = pcall(function()
		deferredSend(G.wbp(sp, nil, false, true), function(res, success)
			AUTO.results[#AUTO.results + 1] = name .. ": " .. (success and "built" or "refused by the engine")
			log("AUTOTEST " .. name .. ": " .. (success and "built" or "refused by the engine"))
			G.waits[#G.waits + 1] = { at = G.frames + 40, fn = function() after(success) end }
		end)
	end)
	if not okc then
		AUTO.results[#AUTO.results + 1] = name .. ": command error " .. tostring(err)
		log("AUTOTEST " .. name .. ": command error " .. tostring(err))
		after(false)
	end
end

-- Two players building at the same place within the build margin (MPFEVER_SCENARIO=restale with MPFEVER_TOGETHER=1): two town
-- street segments meet at one junction; both games upgrade one of them at once (the engine's own upgrade proposal, as the
-- street upgrade tool makes it), the host the first and the client the second, each held the usual two seconds. Both change
-- the junction: the one released second was computed before the other was there (MPFEVER_RESTALETEST=1: it is made again at
-- its release, see G.restale, with MPFEVER_RESTALE=1 since 0.5.12; without it: as before 0.5.7).
H.restale = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	local ok, err = pcall(function()
		-- the junctions of exactly two plain town street segments, in a fixed order (the same on both games)
		local nodes = {}
		for n, segs in pairs(api.engine.system.streetSystem.getNode2SegmentMap() or {}) do
			local list = {}
			pcall(function() for i = 1, #segs do list[#list + 1] = segs[i] end end)
			if #list == 2 then
				local good = true
				for _, e in ipairs(list) do
					local c = api.engine.getComponent(e, api.type.ComponentType.BASE_EDGE)
					if not (c and c.type == 0 and #c.objects == 0 and tostring(c.roadTemplate):find("town", 1, true)) then good = false end
				end
				table.sort(list)
				if good then nodes[#nodes + 1] = { n = n, segs = list } end
			end
		end
		table.sort(nodes, function(x, y) return x.n < y.n end)
		if #nodes == 0 then error("no junction of two town streets") end
		local k = tonumber(os.getenv("MPFEVER_RESTALE_NODE") or "7") or 7
		local pick = nodes[(k * 37) % #nodes + 1]
		local E = pick.segs[(C.ROLE == "host") and 1 or 2]
		local cur = tostring(api.engine.getComponent(E, api.type.ComponentType.BASE_EDGE).roadTemplate)
		-- (another town template: the first one of the save's town streets that is not this one)
		local target = nil
		for _, e in ipairs(R.allEdges()) do
			local c = api.engine.getComponent(e, api.type.ComponentType.BASE_EDGE)
			local t = c and tostring(c.roadTemplate) or ""
			if t ~= cur and t:find("town", 1, true) and not t:find("entrance", 1, true) and (target == nil or t < target) then target = t end
		end
		if not target then error("no other town template") end
		log("RESTALE " .. C.ROLE .. ": segment " .. E .. " at junction " .. pick.n .. " upgraded from " .. cur .. " to " .. target)
		AUTO.points[#AUTO.points + 1] = nodePosition(pick.n)
		local P = api.engine.util.proposal.replaceSegment(E, target)
		local ctx = api.type.Context.new()
		ctx.checkTerrainAlignment = false
		ctx.cleanupStreetGraph = false
		ctx.gatherBuildings = false
		ctx.gatherFields = true
		ctx.player = api.engine.util.getPlayer()
		deferredSend(G.wbp(P, ctx, false, true), function(res, success)
			local why = ""
			if not success and res then pcall(function() why = C.ser(C.marshal(res.resultProposalData.errorState.messages)) end) end
			local line = "upgrade of segment " .. E .. " at junction " .. pick.n .. ": " .. (success and "built" or ("refused " .. why))
			log("RESTALE " .. line)
			AUTO.results[#AUTO.results + 1] = line
			G.waits[#G.waits + 1] = { at = G.frames + 150, fn = function()
				-- (the segments of the junction now, on this game: ids, templates and emission emitters)
				pcall(function()
					local list = {}
					for node, segs in pairs(api.engine.system.streetSystem.getNode2SegmentMap() or {}) do
						if node == pick.n then for i = 1, #segs do list[#list + 1] = segs[i] end end
					end
					table.sort(list)
					for _, s in ipairs(list) do
						local c = api.engine.getComponent(s, api.type.ComponentType.BASE_EDGE)
						local em = api.engine.getComponent(s, api.type.ComponentType.EMISSION_EMITTER)
						local l2 = "segment " .. s .. " at the junction: " .. tostring(c and c.roadTemplate) .. ", emission emitter " .. (em and "yes" or "NONE")
						log("RESTALE " .. l2)
						AUTO.results[#AUTO.results + 1] = l2
					end
				end)
				autoFinish()
			end }
		end, P)
	end)
	if not ok then
		log("RESTALE error " .. tostring(err))
		AUTO.results[#AUTO.results + 1] = "restale error " .. tostring(err)
		autoFinish()
	end
end

local function runScenario(p)
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	local ends, edgeOf = deadEnds()
	log("AUTOTEST start (" .. C.ROLE .. "): " .. #ends .. " dead ends")
	local candidate = (p.offset or 0)
	local function tryCandidate(attempt)
		if attempt > 12 then
			AUTO.results[#AUTO.results + 1] = "no free place for a road"
			return autoFinish()
		end
		candidate = candidate + 1
		local n = ends[(candidate * 37) % #ends + 1]
		local info = edgeOf[n]
		local pn, po = nodePosition(n), nodePosition(info.other)
		local dx, dy = pn.x - po.x, pn.y - po.y
		local len = math.sqrt(dx * dx + dy * dy)
		if len < 1 then return tryCandidate(attempt + 1) end
		dx, dy = dx / len, dy / len
		local a = { x = pn.x + dx * 60, y = pn.y + dy * 60 }
		a.z = groundZ(a.x, a.y, pn.z)
		local b = { x = a.x + dx * 60, y = a.y + dy * 60 }
		b.z = groundZ(b.x, b.y, a.z)
		local tmpl = { roadTemplate = info.c.roadTemplate, roadStyle = info.c.roadStyle, roadType = info.c.roadType }
		autoStep("road 1 from dead end " .. n, function() return roadProposal(n, pn, a, tmpl) end, function(ok)
			if not ok then return tryCandidate(attempt + 1) end
			AUTO.points[#AUTO.points + 1] = pn
			local na = R.resolve({ k = "node", id = -1, p = a }, {})
			if not na then
				AUTO.results[#AUTO.results + 1] = "new node A not found"
				return autoFinish()
			end
			local pa = nodePosition(na)
			autoStep("road 2 from the new node", function() return roadProposal(na, pa, b, tmpl) end, function(ok2)
				if not ok2 then return autoFinish() end
				local edge = R.resolve({ k = "edge", id = -1, p0 = pa, p1 = b }, {})
				if not edge then
					AUTO.results[#AUTO.results + 1] = "new edge A-B not found"
					return autoFinish()
				end
				autoStep("bus stop on road 2", function() return stopProposal(edge) end, function() autoFinish() end)
			end)
		end)
	end
	tryCandidate(1)
end

-- Street proposal matrix: every sub-object is read, changed and written back (properties return COPIES), the result is
-- read back to check what the proposal really holds, the factory is tried, and the first accepted form is really built
-- to see whether a road appears.
local function edgeCount() return #R.allEdges() end

local function readBack(sp)
	local out = {}
	pcall(function()
		local ssp = sp.streetProposal
		out[#out + 1] = "nodes=" .. #ssp.nodesToAdd .. " edges=" .. #ssp.edgesToAdd
		if #ssp.edgesToAdd > 0 then
			local e = ssp.edgesToAdd[1]
			out[#out + 1] = "edge id=" .. tostring(e.entity) .. " n0=" .. tostring(e.comp.node0) .. " n1=" .. tostring(e.comp.node1)
				.. " tmpl=" .. tostring(e.comp.roadTemplate) .. " type=" .. tostring(e.type)
		end
	end)
	return table.concat(out, " ")
end

local MATRIX = {
	{ name = "tlShared", tlanes = true, template = true, roadType = true, street = true, owner = true, sharedIds = true },
	{ name = "tlPosShared", tlanes = true, template = true, roadType = true, street = true, owner = true, positions = true, sharedIds = true },
}

local function runMatrix(done)
	local n, info, pn, a = matrixPlace(3)
	local tmpl = { roadTemplate = info.c.roadTemplate, roadStyle = info.c.roadStyle, roadType = info.c.roadType }
	local accepted = {}
	pcall(function()
		local forms = {
			zeroBased = function() local t = {}; for j = 0, 15 do t[j] = (j == 1 or j == 2) end; return t end,
			oneBased = function() local t = {}; for j = 1, 16 do t[j] = (j == 2 or j == 3) end; return t end,
		}
		for name, mk in pairs(forms) do
			local lc = api.type.LaneConfig.new()
			local okA, errA = pcall(function() lc.transportModes = mk() end)
			local okE = pcall(function() local tm = lc.transportModes; tm[1] = true; tm[2] = true; lc.transportModes = tm end)
			log("MATRIX transportModes " .. name .. ": assign=" .. tostring(okA) .. " readback=" .. C.ser(C.marshal(lc.transportModes)) .. " " .. tostring(errA))
		end
		local lc = api.type.LaneConfig.new()
		log("MATRIX fresh LaneConfig transportModes=" .. C.ser(C.marshal(lc.transportModes)) .. " raw type=" .. type(lc.transportModes))
	end)
	pcall(function()
		local src = api.engine.getComponent(info.e, api.type.ComponentType.BASE_EDGE)
		log("MATRIX source edge: lanes=" .. tostring(#src.laneConfigs) .. " wire=" .. C.ser(C.marshal(src.laneConfigs)):sub(1, 300))
	end)
	for _, o in ipairs(MATRIX) do
		o.tmpl = tmpl
		o.cloneOf = info.e
		local okb, sp = pcall(buildMatrixProposal, o, n, pn, a)
		if not okb then
			log("MATRIX " .. o.name .. ": build error " .. shortErr(sp))
		else
			local okf, cmd = pcall(function() return api.cmd.makeWorldBuildProposalCmd(sp, nil, true, true) end)
			log("MATRIX " .. o.name .. ": " .. readBack(sp):gsub("edge id=.*tmpl=[^ ]* ", "") .. " -> factory " .. (okf and (cmd and "OK" or "nil") or shortErr(cmd)))
			if okf and cmd and not o.noEdge then accepted[#accepted + 1] = o end
		end
	end
	-- real builds
	local trials = {}
	for i, o in ipairs(accepted) do
		trials[#trials + 1] = { o = o, ie = false, pi = true }
	end
	local k = 10
	local function nextTrial(i)
		if i > #trials then return done() end
		local tr = trials[i]
		k = k + 1
		local n2, info2, pn2, a2 = matrixPlace(k)
		local o = tr.o
		o.tmpl = { roadTemplate = info2.c.roadTemplate, roadStyle = info2.c.roadStyle, roadType = info2.c.roadType }
		o.cloneOf = info2.e
		local okb, sp = pcall(buildMatrixProposal, o, n2, pn2, a2)
		if not okb then return nextTrial(i + 1) end
		local before = edgeCount()
		local answered = false
		G.waits[#G.waits + 1] = { at = G.frames + 600, fn = function()
			if not answered then
				answered = true
				log("MATRIX real build '" .. o.name .. "': no answer from the engine")
				nextTrial(i + 1)
			end
		end }
		local okc, errc = pcall(function()
			local ctx = nil
			if tr.ctx then
				ctx = api.type.Context.new()
				ctx.checkTerrainAlignment = true
				ctx.cleanupStreetGraph = true
				ctx.gatherBuildings = true
				ctx.gatherFields = true
				ctx.player = api.engine.util.getPlayer()
			end
			O.sendCommand(api.cmd.makeWorldBuildProposalCmd(sp, ctx, tr.ie, tr.pi), function(res, success)
				if answered then return end
				answered = true
				local info = ""
				pcall(function()
					local m = C.marshal(res)
					C.appendFile(C.DIR .. BS .. "build_results.txt", "==== " .. o.name .. " ie=" .. tostring(tr.ie) .. " pi=" .. tostring(tr.pi) .. NL .. C.dump(res):sub(1, 20000) .. NL)
					local keys = {}
					for kk, _ in pairs(m or {}) do keys[#keys + 1] = tostring(kk) end
					info = "keys " .. table.concat(keys, ",")
					local rpd = m and (m.resultProposalData or m.proposalData)
					if rpd then info = info .. " errorState=" .. C.ser(rpd.errorState):sub(1, 600) end
				end)
				G.waits[#G.waits + 1] = { at = G.frames + 20, fn = function()
					local after = edgeCount()
					local line = "real build '" .. o.name .. "' ctx=" .. tostring(tr.ctx) .. " pi=" .. tostring(tr.pi) .. ": success=" .. tostring(success) .. " edges " .. before .. " -> " .. after
					log("MATRIX " .. line .. " data=" .. info)
					AUTO.results[#AUTO.results + 1] = line
					if after > before then AUTO.points[#AUTO.points + 1] = pn2 end
					nextTrial(i + 1)
				end }
			end)
		end)
		if not okc then log("MATRIX send failed " .. shortErr(errc)); nextTrial(i + 1) end
	end
	nextTrial(1)
end

H.matrix = function(from, p)
	if p.role ~= C.ROLE then return end
	AUTO.results = {}
	AUTO.points = {}
	local ok, err = pcall(runMatrix, function() send("autotest_done", { role = C.ROLE .. "_matrix", results = AUTO.results, points = AUTO.points }) end)
	if not ok then
		log("MATRIX failed: " .. tostring(err))
		send("autotest_done", { role = C.ROLE .. "_matrix", results = { "error " .. tostring(err) } })
	end
end

local function runUpgrade(p)
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	local edges = R.allEdges()
	local templates, list = {}, {}
	for _, e in ipairs(edges) do
		local c = api.engine.getComponent(e, api.type.ComponentType.BASE_EDGE)
		if c and c.type == 0 and c.roadTemplate and c.roadTemplate ~= "" and #c.objects == 0 then
			templates[c.roadTemplate] = true
			list[#list + 1] = { e = e, c = c }
		end
	end
	local names = {}
	for t, _ in pairs(templates) do names[#names + 1] = t end
	table.sort(names)
	log("AUTOTEST upgrade (" .. C.ROLE .. "): " .. #list .. " street segments, templates: " .. table.concat(names, ", "))
	local tries = 0
	local function attempt(i)
		tries = tries + 1
		if tries > 6 then return autoFinish() end
		local pick = list[((p.offset or 0) * 53 + i * 97) % #list + 1]
		local target = nil
		for _, t in ipairs(names) do
			if t ~= pick.c.roadTemplate and t:find("town", 1, true) and not t:find("entrance", 1, true) then target = t; break end
		end
		local okp, P = pcall(function() return api.engine.util.proposal.replaceSegment(pick.e, target) end)
		if not okp or not P then
			log("AUTOTEST replaceSegment(" .. pick.e .. ") failed: " .. tostring(P))
			return attempt(i + 1)
		end
		local a = nodePosition(pick.c.node0)
		if false and p.ab and not AUTO.bisectDone then
			AUTO.bisectDone = true
			local compact = C.compactProposal(P)
			local ctx = playerContext()
			local function f(name, fn)
				local ok, res = pcall(function()
					local P2 = fn()
					return api.cmd.makeWorldBuildProposalCmd(P2, ctx, false, true)
				end)
				log("BISECT " .. name .. ": " .. (ok and (res and "OK" or "nil") or shortErr(res)))
			end
			local nat = P.proposal
			local natAdd, natRem = nat.addedSegments[1], nat.removedSegments[1]
			f("original", function() return P end)
			f("emptyNew", function() return api.type.Proposal.new() end)
			f("engineObjects", function()
				local P2 = api.type.Proposal.new(); local sp = P2.proposal
				sp.addedSegments = { natAdd }; sp.removedSegments = { natRem }; P2.proposal = sp; return P2
			end)
			f("engineObjectsMaps", function()
				local P2 = api.type.Proposal.new(); local sp = P2.proposal
				sp.addedSegments = { natAdd }; sp.removedSegments = { natRem }
				sp.new2oldSegments = nat.new2oldSegments; sp.old2newSegments = nat.old2newSegments
				P2.proposal = sp; return P2
			end)
			f("ourAdded", function()
				local P2 = api.type.Proposal.new(); local sp = P2.proposal
				local e = C.rebuild("SegmentAndEntity", compact.proposal.addedSegments[1], "a")
				local c = e.comp; c.laneConfigs = C.templateLanes(compact.proposal.addedSegments[1].comp.roadTemplate); e.comp = c
				sp.addedSegments = { e }; sp.removedSegments = { natRem }
				sp.new2oldSegments = nat.new2oldSegments; sp.old2newSegments = nat.old2newSegments
				P2.proposal = sp; return P2
			end)
			f("ourAddedNatLanes", function()
				local P2 = api.type.Proposal.new(); local sp = P2.proposal
				local e = C.rebuild("SegmentAndEntity", compact.proposal.addedSegments[1], "a")
				local c = e.comp; c.laneConfigs = natAdd.comp.laneConfigs; e.comp = c
				sp.addedSegments = { e }; sp.removedSegments = { natRem }
				sp.new2oldSegments = nat.new2oldSegments; sp.old2newSegments = nat.old2newSegments
				P2.proposal = sp; return P2
			end)
			f("ourRemoved", function()
				local P2 = api.type.Proposal.new(); local sp = P2.proposal
				local r = C.rebuild("SegmentAndEntity", compact.proposal.removedSegments[1], "r")
				local c = r.comp; c.laneConfigs = natRem.comp.laneConfigs; r.comp = c
				sp.addedSegments = { natAdd }; sp.removedSegments = { r }
				sp.new2oldSegments = nat.new2oldSegments; sp.old2newSegments = nat.old2newSegments
				P2.proposal = sp; return P2
			end)
			f("ourBoth", function()
				local P2 = api.type.Proposal.new(); local sp = P2.proposal
				local e = C.rebuild("SegmentAndEntity", compact.proposal.addedSegments[1], "a")
				local c = e.comp; c.laneConfigs = natAdd.comp.laneConfigs; e.comp = c
				local r = C.rebuild("SegmentAndEntity", compact.proposal.removedSegments[1], "r")
				local c2 = r.comp; c2.laneConfigs = natRem.comp.laneConfigs; r.comp = c2
				sp.addedSegments = { e }; sp.removedSegments = { r }
				sp.new2oldSegments = nat.new2oldSegments; sp.old2newSegments = nat.old2newSegments
				P2.proposal = sp; return P2
			end)
			f("copyNewSegment", function()
				local P2 = api.type.Proposal.new(); local sp = P2.proposal
				local e = api.type.SegmentAndEntity.new()
				e.entity = natAdd.entity; e.type = natAdd.type; e.comp = natAdd.comp; e.streetEdge = natAdd.streetEdge
				sp.addedSegments = { e }; sp.removedSegments = { natRem }
				sp.new2oldSegments = nat.new2oldSegments; sp.old2newSegments = nat.old2newSegments
				P2.proposal = sp; return P2
			end)
			f("copyNewSegmentNoStreet", function()
				local P2 = api.type.Proposal.new(); local sp = P2.proposal
				local e = api.type.SegmentAndEntity.new()
				e.entity = natAdd.entity; e.type = natAdd.type; e.comp = natAdd.comp
				sp.addedSegments = { e }; sp.removedSegments = { natRem }
				sp.new2oldSegments = nat.new2oldSegments; sp.old2newSegments = nat.old2newSegments
				P2.proposal = sp; return P2
			end)
			local members = {}
			pcall(function() for _, k in ipairs(C.members(natAdd) or {}) do members[#members + 1] = k end end)
			log("BISECT SegmentAndEntity members: " .. table.concat(members, ","))
			local cm = {}
			pcall(function() for _, k in ipairs(C.members(natAdd.comp) or {}) do cm[#cm + 1] = k end end)
			log("BISECT BaseEdge members: " .. table.concat(cm, ","))
		end
		-- A/B: our rebuild of this very proposal first (same world, same game), engine answers dumped for comparison
		if false and p.ab and not AUTO.abDone then
			AUTO.abDone = true
			local okr, errr = pcall(function()
				local compact = C.compactProposal(P)
				local margs = { n = 4, [1] = compact, [2] = { __player = true }, [3] = false, [4] = true }
				R.translateOut("makeWorldBuildProposalCmd", margs, {})
				margs = C.copy(margs)
				R.translateIn(margs, {})
				local args, n = C.rebuildArgs("makeWorldBuildProposalCmd", margs, { seed = 7919, variant = "native" })
				C.appendFile(C.DIR .. BS .. "ab_simple_in.txt", C.dump(args[1]):sub(1, 60000) .. NL)
				C.appendFile(C.DIR .. BS .. "ab_native_in.txt", C.dump(P):sub(1, 60000) .. NL)
				deferredSend(G.wbp(table.unpack(args, 1, n)), function(res, success)
					C.appendFile(C.DIR .. BS .. "ab_simple.txt", "success=" .. tostring(success) .. NL .. C.dump(res):sub(1, 60000) .. NL)
					log("AUTOTEST A/B rebuilt proposal on the originator: " .. tostring(success))
					G.waits[#G.waits + 1] = { at = G.frames + 5, fn = function() attempt(i) end }
				end)
			end)
			if not okr then log("AUTOTEST A/B failed: " .. tostring(errr)) else return end
		end
		local before = C.ser(C.marshal(api.engine.getComponent(pick.e, api.type.ComponentType.BASE_EDGE).roadTemplate))
		log("AUTOTEST sending the engine's upgrade proposal")
		local okc, errc = pcall(function()
			deferredSend(G.wbp(P, playerContext(), false, true), function(res, success)

				local why = ""
				pcall(function() why = C.ser(C.marshal(res.resultProposalData.errorState.messages)) end)
				local line = "upgrade of segment " .. pick.e .. " to " .. tostring(target) .. ": " .. (success and "built" or ("refused " .. why))
				log("AUTOTEST " .. line)
				AUTO.results[#AUTO.results + 1] = line
				if success then
					AUTO.points[#AUTO.points + 1] = a
					G.waits[#G.waits + 1] = { at = G.frames + 60, fn = autoFinish }
				else
					G.waits[#G.waits + 1] = { at = G.frames + 5, fn = function() attempt(i + 1) end }
				end
			end)
		end)
		if not okc then
			log("AUTOTEST upgrade command failed: " .. shortErr(errc))
			attempt(i + 1)
		end
	end
	attempt(1)
end

-- New road scenario: a road from a dead end, in the form the engine accepted (shared numbering, positions, lanes)
local function runNewRoad(p)
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	local tries = 0
	local function attempt(k)
		tries = tries + 1
		if tries > 6 then return autoFinish() end
		local n, info, pn, a = matrixPlace(k)
		if p.attach then
			-- (scenario attach) from the end of the newest road built in the game (an edge a company owns)
			local ends, edgeOf = deadEnds()
			local owned = {}
			for _, e in ipairs(ends) do
				local po = nil
				pcall(function() po = api.engine.getComponent(edgeOf[e].e, api.type.ComponentType.PLAYER_OWNED) end)
				if po and po.player and po.player >= 0 then owned[#owned + 1] = { n = e, owner = po.player } end
			end
			-- this game's company's roads first (MPFEVER_ATTACH=other: the other companies' first), the newest first
			local me = api.engine.util.getPlayer()
			local mineFirst = os.getenv("MPFEVER_ATTACH") ~= "other"
			table.sort(owned, function(x, y)
				local xm, ym = (x.owner == me) == mineFirst, (y.owner == me) == mineFirst
				if xm ~= ym then return xm end
				return x.n > y.n
			end)
			local pick = owned[tries]
			-- (MPFEVER_ATTACH_NODE=n: that dead end, whoever owns it)
			local forced = tonumber(os.getenv("MPFEVER_ATTACH_NODE") or "")
			if forced and tries == 1 and edgeOf[forced] then pick = { n = forced, owner = -1 } end
			if not pick then log("AUTOTEST attach: no road built in the game to attach to"); return autoFinish() end
			n, info = pick.n, edgeOf[pick.n]
			pn = nodePosition(n)
			local po = nodePosition(info.other)
			local dx, dy = pn.x - po.x, pn.y - po.y
			local len = math.sqrt(dx * dx + dy * dy)
			-- (sideways, so that the new piece makes a junction rather than continuing the road)
			a = { x = pn.x - dy / len * 40, y = pn.y + dx / len * 40 }
			if os.getenv("MPFEVER_ATTACH_DIR") == "straight" then a = { x = pn.x + dx / len * 40, y = pn.y + dy / len * 40 } end
			a.z = groundZ(a.x, a.y, pn.z)
			log("AUTOTEST attach to node " .. n .. " of edge " .. info.e .. " owned by " .. pick.owner .. " (this game plays " .. tostring(api.engine.util.getPlayer()) .. ")")
		end
		local o = { tlanes = true, template = true, roadType = true, street = true, owner = true, positions = true, sharedIds = true,
			tmpl = { roadTemplate = info.c.roadTemplate, roadStyle = info.c.roadStyle, roadType = info.c.roadType } }
		if p.stop then
			o.stop = "stations/street/small_stops/small_old.con"
			o.stopEdge = (C.ROLE == "host") and -2 or -1   -- host: the segment's entity id; client: its index
			o.stopLeft = false
			o.tmpl = { roadTemplate = "::/infrastructure/street/town/town_old_small.street_template",
				roadStyle = "::/infrastructure/street/town/town_old_small.street", roadType = info.c.roadType }
			log("AUTOTEST new road with a stop, edgeEntity " .. o.stopEdge)
		end
		local okb, sp = pcall(buildMatrixProposal, o, n, pn, a)
		if not okb then log("AUTOTEST new road proposal error " .. shortErr(sp)); return attempt(k + 1) end
		local before = edgeCount()
		log("AUTOTEST new road from node " .. n)
		local okc, errc = pcall(function()
			local ctx = api.type.Context.new()
			ctx.checkTerrainAlignment = true
			-- (the street tool's proposals are cleaned up before they are applied: a scripted one cleaned at apply time gets node
			-- configurations no replay knows of; MPFEVER_CLEANUP=1 to see that)
			ctx.cleanupStreetGraph = os.getenv("MPFEVER_CLEANUP") == "1"
			ctx.gatherBuildings = true
			ctx.gatherFields = true
			ctx.player = api.engine.util.getPlayer()
			if p.attach then
				-- what the engine says of it before building (what a tool shows while the player aims)
				pcall(function()
					local pd = api.engine.util.proposal.makeProposalData(sp, ctx)
					log("AUTOTEST attach preview: critical " .. tostring(pd.errorState.critical) .. " messages " .. C.ser(C.marshal(pd.errorState.messages))
						.. " warnings " .. C.ser(C.marshal(pd.errorState.warnings)))
				end)
			end
			deferredSend(G.wbp(sp, ctx, false, true), function(res, success)
				local why = ""
				if not success then pcall(function() why = C.ser(C.marshal(res.resultProposalData.errorState.messages)) end) end
				G.waits[#G.waits + 1] = { at = G.frames + 20, fn = function()
					local stops = 0
					pcall(function() for _ in pairs(api.engine.system.streetSystem.getEdgeObject2EdgeMap()) do stops = stops + 1 end end)
					local line = "new road from node " .. n .. ": " .. (success and "built" or ("refused " .. why)) .. ", edges " .. before .. " -> " .. edgeCount() .. ", edge objects " .. stops
					log("AUTOTEST " .. line)
					AUTO.results[#AUTO.results + 1] = line
					if success then
						AUTO.points[#AUTO.points + 1] = pn
						G.waits[#G.waits + 1] = { at = G.frames + 60, fn = autoFinish }
					else
						attempt(k + 1)
					end
				end }
			end)
		end)
		if not okc then log("AUTOTEST new road command failed: " .. shortErr(errc)); attempt(k + 1) end
	end
	attempt((p.offset or 0) + 20)
end

-- Exploration for separate companies: can a second player be created, and do builds / purchases honour it?
local runCompanyBuild
local function runCompany(p)
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	local function say(t) log("AUTOTEST company " .. t); AUTO.results[#AUTO.results + 1] = t end
	local P1 = api.engine.util.getPlayer()
	local function bal(P)
		local ok, v = pcall(function() local a = api.engine.getComponent(P, api.type.ComponentType.ACCOUNT); return a.balance end)
		return ok and v or ("err " .. tostring(v))
	end
	say("player 1 = " .. tostring(P1) .. ", balance " .. tostring(bal(P1)))
	local function comps(P)
		local out = {}
		for _, n in ipairs({ "PLAYER", "ACCOUNT", "NAME", "PLAYER_OWNED" }) do
			local ok, c = pcall(api.engine.getComponent, P, api.type.ComponentType[n])
			out[#out + 1] = n .. "=" .. ((ok and c) and "yes" or "no")
		end
		return table.concat(out, " ")
	end
	say("player 1 components: " .. comps(P1))
	local cmd = api.cmd.makeGameAddPlayerCmd("MPF Company 2", api.type.Vec3f.new(0.9, 0.2, 0.2))
	O.sendCommand(cmd, function(res, success)
		local P2 = nil
		pcall(function() P2 = res.resultEntity end)
		if not P2 then pcall(function() P2 = res.data and res.data.resultEntity end) end
		say("add player: success=" .. tostring(success) .. ", new entity " .. tostring(P2))
		if not success or not P2 then return autoFinish() end
		G.waits[#G.waits + 1] = { at = G.frames + 60, fn = function()
			say("player 2 exists=" .. tostring(api.engine.entityExists(P2)) .. " balance " .. tostring(bal(P2)) .. " components: " .. comps(P2))
			local acc = nil
			pcall(function() acc = api.engine.getComponent(P2, api.type.ComponentType.ACCOUNT) end)
			if acc then say("player 2 account balance " .. tostring(acc.balance) .. " loan " .. tostring(acc.loan)) end
			nativeCtl("setplayer " .. P2)
			G.waits[#G.waits + 1] = { at = G.frames + 120, fn = function()
				local now = api.engine.util.getPlayer()
				say("after writing the game's local-player field: getPlayer() = " .. tostring(now) .. " (player 2 is " .. tostring(P2) .. ")")
				if now == P2 then say("balance seen through getPlayer: " .. tostring(bal(api.engine.util.getPlayer()))) end
				G.waits[#G.waits + 1] = { at = G.frames + 30, fn = function() runCompanyBuild(P1, P2, say, bal) end }
			end }
		end }
	end)
end

runCompanyBuild = function(P1, P2, say, bal)
	do
		do
			local p = {}
			local entry = api.type.JournalEntry.new()
			entry.amount = 5000000
			entry.time = -1
			entry.category.type = api.type.JournalEntry.Type.OTHER
			O.sendCommand(api.cmd.makeJournalBookAssetCmd(P2, entry), function() end)
			local n, info, pn, a = matrixPlace((p.offset or 0) + 20)
			local o = { tlanes = true, template = true, roadType = true, street = true, owner = true, positions = true, sharedIds = true,
				tmpl = { roadTemplate = info.c.roadTemplate, roadStyle = info.c.roadStyle, roadType = info.c.roadType } }
			local realGet = api.engine.util.getPlayer
			local swapped = pcall(function() api.engine.util.getPlayer = function() return P2 end end)
			local okb, sp = pcall(buildMatrixProposal, o, n, pn, a)
			if swapped then pcall(function() api.engine.util.getPlayer = realGet end) end
			say("owner override " .. tostring(swapped))
			if not okb then say("road proposal error " .. shortErr(sp)); return autoFinish() end
			local known = {}
			for _, e in ipairs(R.allEdges()) do known[e] = true end
			local b1, b2 = bal(P1), bal(P2)
			local ctx = api.type.Context.new()
			ctx.checkTerrainAlignment = true
			ctx.cleanupStreetGraph = true
			ctx.gatherBuildings = true
			ctx.gatherFields = true
			ctx.player = P2
			O.sendCommand(api.cmd.makeWorldBuildProposalCmd(sp, ctx, false, true), function(res2, ok2)
				G.waits[#G.waits + 1] = { at = G.frames + 40, fn = function()
					local owners = {}
					for _, e in ipairs(R.allEdges()) do
						if not known[e] then
							local po = nil
							pcall(function() po = api.engine.getComponent(e, api.type.ComponentType.PLAYER_OWNED) end)
							owners[#owners + 1] = e .. ":" .. (po and tostring(po.player) or "none")
						end
					end
					say("road built with player 2 context: " .. tostring(ok2) .. "; new edges (owner) " .. table.concat(owners, ",")
						.. "; balance P1 " .. tostring(b1) .. " -> " .. tostring(bal(P1)) .. ", P2 " .. tostring(b2) .. " -> " .. tostring(bal(P2)))
					-- a vehicle bought for player 2
					local vehicles = R.entitiesWith("TRANSPORT_VEHICLE")
					local pick = nil
					for _, v in ipairs(vehicles) do
						local tv = api.engine.getComponent(v, api.type.ComponentType.TRANSPORT_VEHICLE)
						if tv and type(tv.depot) == "number" and tv.depot >= 0 and api.engine.entityExists(tv.depot) then pick = tv; break end
					end
					if not pick then say("no vehicle to copy"); return autoFinish() end
					local c1, c2, nv = bal(P1), bal(P2), #vehicles
					O.sendCommand(api.cmd.makeVehicleBuyCmd(P2, pick.depot, pick.transportVehicleConfig), function(res3, ok3)
						G.waits[#G.waits + 1] = { at = G.frames + 40, fn = function()
							local newOwner = "?"
							for _, v in ipairs(R.entitiesWith("TRANSPORT_VEHICLE")) do
								if v > 0 then
									local po = nil
									pcall(function() po = api.engine.getComponent(v, api.type.ComponentType.PLAYER_OWNED) end)
									if po and po.player == P2 then newOwner = tostring(v) end
								end
							end
							say("vehicle bought for player 2: " .. tostring(ok3) .. ", vehicles " .. nv .. " -> " .. #R.entitiesWith("TRANSPORT_VEHICLE")
								.. ", vehicle owned by P2: " .. newOwner .. "; balance P1 " .. tostring(c1) .. " -> " .. tostring(bal(P1)) .. ", P2 " .. tostring(c2) .. " -> " .. tostring(bal(P2)))
							autoFinish()
						end }
					end)
				end }
			end)
		end
	end
end

H.company = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	local ok, err = pcall(runCompany, p)
	if not ok then
		log("AUTOTEST company failed: " .. tostring(err))
		AUTO.results[#AUTO.results + 1] = "company error " .. tostring(err)
		autoFinish()
	end
end

-- Exploration: which word of memory is read by getPlayer()? Candidates (words equal to player 1's id, found by the DLL) are
-- patched one at a time to player 2's id; the candidate that changes getPlayer() is the local-player field.
H.pprobe = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	local P1 = api.engine.util.getPlayer()
	local function say(t) log("AUTOTEST pprobe " .. t); AUTO.results[#AUTO.results + 1] = t end
	O.sendCommand(api.cmd.makeGameAddPlayerCmd("MPF probe", api.type.Vec3f.new(0.2, 0.6, 0.9)), function(res, success)
		local P2 = res.resultEntity
		say("player 2 = " .. tostring(P2) .. " (player 1 = " .. tostring(P1) .. ")")
		nativeCtl("setplayer " .. P2)
		local i = 0
		local function nextCandidate()
			i = i + 1
			if i > (tonumber(p.max) or 160) then
				nativeCtl("probe 0")
				say("no candidate changed getPlayer()")
				return autoFinish()
			end
			nativeCtl("probe " .. i)
			O.sendCommand(O.event("mpfever", "mpfever", "nop", {}))
			G.waits[#G.waits + 1] = { at = G.frames + 24, fn = function()
				local now = api.engine.util.getPlayer()
				if now ~= P1 then
					say("candidate " .. i .. " is the local-player field: getPlayer() became " .. tostring(now))
					G.waits[#G.waits + 1] = { at = G.frames + 30, fn = function()
						nativeCtl("probe 0")
						O.sendCommand(O.event("mpfever", "mpfever", "nop", {}))
						G.waits[#G.waits + 1] = { at = G.frames + 30, fn = autoFinish }
					end }
				else
					nextCandidate()
				end
			end }
		end
		G.waits[#G.waits + 1] = { at = G.frames + 30, fn = nextCandidate }
	end)
end

-- Exploration: how the DLL's iteration counter relates to the game time (paused, stepped, and running)
H.iterclock = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	local seq = 0
	local function mark(tag)
		seq = seq + 1
		nativeCtl("iterlog " .. seq)
		O.sendCommand(O.event("mpfever", "mpfever", "nop", {}))
		local t = gameTime()
		local line = "mark " .. seq .. " (" .. tag .. ") game time " .. t .. " speed " .. tostring(gameSpeed())
		log("AUTOTEST iterclock " .. line)
		AUTO.results[#AUTO.results + 1] = line
	end
	local plan = { 1, 3, 5, 2, 8 }
	local k = 0
	local function nextStep()
		k = k + 1
		if k > #plan then
			O.sendCommand(O.setSpeed(1))
			G.waits[#G.waits + 1] = { at = G.frames + 420, fn = function()
				O.sendCommand(O.setSpeed(0))
				G.waits[#G.waits + 1] = { at = G.frames + 90, fn = function() mark("after ~7 s at x1"); autoFinish() end }
			end }
			return
		end
		O.sendCommand(O.steps(plan[k]))
		G.waits[#G.waits + 1] = { at = G.frames + 150, fn = function() mark(plan[k] .. " steps"); nextStep() end }
	end
	O.sendCommand(O.setSpeed(0))
	G.waits[#G.waits + 1] = { at = G.frames + 120, fn = function() mark("paused"); nextStep() end }
end

-- Terrain edit (a patch of ground raised, 4 m cells): the DLL copies the cells, the other game must make the same ground
-- (with MPFEVER_TERRAIN_PATTERN=1 the DLL gives the cells an uneven pattern, so that the copy is checked cell by cell)
H.terrain = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	local ok, err = pcall(function()
		local n = tonumber(os.getenv("MPFEVER_TERRAIN_SIZE") or "12") or 12
		local burst = tonumber(os.getenv("MPFEVER_TERRAIN_BURST") or "1") or 1       -- edits sent in the same frame
		local bx, by = -640, -756
		if C.ROLE ~= "host" then bx, by = 300, -200 end
		local patches = {}
		for i = 1, burst do
			patches[i] = { x0 = bx + (i - 1) * (n + 6), y0 = by, w = n + (i - 1), h = n + (i - 1) }
			local pt = patches[i]
			pt.cx, pt.cy = (pt.x0 + pt.w / 2) * 4, (pt.y0 + pt.h / 2) * 4
			pt.h0 = nil
			pcall(function() pt.h0 = api.engine.terrain.getBaseHeightAt(api.type.Vec2f.new(pt.cx, pt.cy)) end)
			pt.sum0 = G.terrainSum(pt.x0, pt.y0, pt.w, pt.h)
		end
		local pending = burst
		for i, pt in ipairs(patches) do
			local prop = api.type.Proposal.new()
			local zero = os.getenv("MPFEVER_TERRAIN_ZERO")      -- test: an edit whose cells are all {0, 0} (what an empty carrier would be)
			prop.terrain.baseHeightMod = api.type.GridVec2f.new(pt.x0, pt.y0, pt.w, pt.h, zero and api.type.Vec2f.new(0, 0) or api.type.Vec2f.new((pt.h0 or 0) + 3, pt.h0 or 0))
			local ctx = api.type.Context.new()
			ctx.player = api.engine.util.getPlayer()
			-- (MPFEVER_TERRAIN_CANON=1, #298: named for the savegame's company, as the terrain tools' own command is)
			if os.getenv("MPFEVER_TERRAIN_CANON") == "1" and G.co and G.co.canon then
				ctx.player = G.co.canon
				log("AUTOTEST terrain edit " .. i .. ": its command names the savegame's company " .. tostring(G.co.canon) .. " (this game plays " .. tostring(G.myEnt) .. ")")
			end
			log("AUTOTEST terrain edit " .. i .. "/" .. burst .. ": " .. pt.w .. "x" .. pt.h .. " at " .. pt.x0 .. "," .. pt.y0 .. ": height " .. tostring(pt.h0) .. ", sum " .. pt.sum0)
			O.sendCommand(api.cmd.makeWorldBuildProposalCmd(prop, ctx, false, true), function(res, success)
				local line = "terrain edit " .. i .. ": " .. (success and "built" or "refused")
				log("AUTOTEST " .. line)
				AUTO.results[#AUTO.results + 1] = line
				pending = pending - 1
				if pending == 0 then
					G.waits[#G.waits + 1] = { at = G.frames + 600, fn = function()
						for j, q in ipairs(patches) do
							local h1 = nil
							pcall(function() h1 = api.engine.terrain.getBaseHeightAt(api.type.Vec2f.new(q.cx, q.cy)) end)
							local line2 = "ground after " .. j .. ": centre " .. tostring(q.h0) .. " -> " .. tostring(h1) .. ", sum " .. G.terrainSum(q.x0, q.y0, q.w, q.h)
							log("AUTOTEST " .. line2)
							AUTO.results[#AUTO.results + 1] = line2
						end
						autoFinish()
					end }
				end
			end)
		end
	end)
	if not ok then
		AUTO.results[#AUTO.results + 1] = "terrain error " .. tostring(err)
		autoFinish()
	end
end

-- A series of terrain edits one after the other (MPFEVER_TERRAIN_COUNT, MPFEVER_TERRAIN_SIZE, MPFEVER_TERRAIN_GAP frames between them)
H.terrainsoak = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	local count = tonumber(os.getenv("MPFEVER_TERRAIN_COUNT") or "10") or 10
	local n = tonumber(os.getenv("MPFEVER_TERRAIN_SIZE") or "20") or 20
	local gap = tonumber(os.getenv("MPFEVER_TERRAIN_GAP") or "90") or 90
	local bx, by = -640, -756
	if C.ROLE ~= "host" then bx, by = 300, -200 end
	local patches, k = {}, 0
	local function finish()
		G.waits[#G.waits + 1] = { at = G.frames + 600, fn = function()
			local bad = 0
			for j, q in ipairs(patches) do
				local line = "ground after " .. j .. ": sum " .. G.terrainSum(q.x0, q.y0, q.w, q.h)
				log("AUTOTEST " .. line)
				AUTO.results[#AUTO.results + 1] = line
			end
			autoFinish()
		end }
	end
	local function nextEdit()
		k = k + 1
		if k > count then return finish() end
		local pt = { x0 = bx + ((k - 1) % 6) * (n + 4), y0 = by + math.floor((k - 1) / 6) * (n + 4), w = n, h = n }
		patches[#patches + 1] = pt
		local ok, err = pcall(function()
			local cx, cy = (pt.x0 + pt.w / 2) * 4, (pt.y0 + pt.h / 2) * 4
			local h0 = nil
			pcall(function() h0 = api.engine.terrain.getBaseHeightAt(api.type.Vec2f.new(cx, cy)) end)
			local prop = api.type.Proposal.new()
			prop.terrain.baseHeightMod = api.type.GridVec2f.new(pt.x0, pt.y0, pt.w, pt.h, api.type.Vec2f.new((h0 or 0) + 1 + (k % 4), h0 or 0))
			local ctx = api.type.Context.new()
			ctx.player = api.engine.util.getPlayer()
			O.sendCommand(api.cmd.makeWorldBuildProposalCmd(prop, ctx, false, true), function(res, success)
				if not success then AUTO.results[#AUTO.results + 1] = "terrain edit " .. k .. ": refused" end
				G.waits[#G.waits + 1] = { at = G.frames + gap, fn = nextEdit }
			end)
		end)
		if not ok then
			AUTO.results[#AUTO.results + 1] = "terrain edit " .. k .. " error " .. tostring(err)
			G.waits[#G.waits + 1] = { at = G.frames + gap, fn = nextEdit }
		end
	end
	-- as a player picking a terrain tool in the menu (MPFEVER_TERRAIN_LEAD=0: not, the first edits may then come late elsewhere)
	if os.getenv("MPFEVER_TERRAIN_LEAD") ~= "0" then
		terrainLead("autotest")
		G.waits[#G.waits + 1] = { at = G.frames + 300, fn = nextEdit }
	else
		nextEdit()
	end
end

-- Diagnostic (with MPFEVER_PAYLOAD_DUMP=1 in the DLL): empty world-build commands that differ by one flag of the Context, so
-- that the bytes of the flags can be found in the command (then read from the real tools' commands)
H.ctxprobe = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	local variants = {
		{ "none", {}, false, true },
		{ "align", { checkTerrainAlignment = true }, false, true },
		{ "cleanup", { cleanupStreetGraph = true }, false, true },
		{ "buildings", { gatherBuildings = true }, false, true },
		{ "fields", { gatherFields = true }, false, true },
		{ "all", { checkTerrainAlignment = true, cleanupStreetGraph = true, gatherBuildings = true, gatherFields = true }, false, true },
		{ "ignore", {}, true, true },
		{ "notplayer", {}, false, false },
	}
	local i = 0
	local function nextOne()
		i = i + 1
		local v = variants[i]
		if not v then return autoFinish() end
		local ok, err = pcall(function()
			local ctx = api.type.Context.new()
			for k, x in pairs(v[2]) do ctx[k] = x end
			ctx.player = api.engine.util.getPlayer()
			log("AUTOTEST ctxprobe " .. i .. " " .. v[1])
			AUTO.results[#AUTO.results + 1] = "ctxprobe " .. i .. " " .. v[1]
			O.sendCommand(api.cmd.makeWorldBuildProposalCmd(api.type.Proposal.new(), ctx, v[3], v[4]), function() end)
		end)
		if not ok then AUTO.results[#AUTO.results + 1] = "ctxprobe error " .. tostring(err) end
		G.waits[#G.waits + 1] = { at = G.frames + 60, fn = nextOne }
	end
	nextOne()
end

H.deferroad = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	AUTO.deferCount = (AUTO.deferCount or 0) + 1
	nativeCtl("defernext " .. AUTO.deferCount)
	log("AUTOTEST next road command held by the DLL (test mode)")
	local ok, err = pcall(runNewRoad, p)
	if not ok then
		log("AUTOTEST deferred road failed: " .. tostring(err))
		AUTO.results[#AUTO.results + 1] = "error " .. tostring(err)
		autoFinish()
	end
end

H.newroadstop = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	p.stop = true
	local ok, err = pcall(runNewRoad, p)
	if not ok then
		log("AUTOTEST new road with stop failed: " .. tostring(err))
		AUTO.results[#AUTO.results + 1] = "error " .. tostring(err)
		autoFinish()
	end
end

-- a road built from the end of a road built in the game (separate companies: one's own, then another company's)
H.attach = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	p.attach = true
	local ok, err = pcall(runNewRoad, p)
	if not ok then
		log("AUTOTEST attach failed: " .. tostring(err))
		AUTO.results[#AUTO.results + 1] = "attach error " .. tostring(err)
		autoFinish()
	end
end

-- an existing construction against a street rebuilt in place, as the construction tool does when a module is added
-- (toRemove = the old one, old2new = its stations kept; issue #14). MPFEVER_CONEDIT_FILE=part of a file name picks it.
H.conedit = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	local ok, err = pcall(function()
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	-- candidates against a street, a refused one makes way for the next. Modular stations only when asked by file name: a scripted
	-- rebuild of one crashes the builder's game ("Construction impossible", then a crash), and real station edits are not replayed
	local want = os.getenv("MPFEVER_CONEDIT_FILE")
	-- (0.9.15) this player's own buildings only, as the game's tool: a player's edit of another company's depot, which no tool lets
	-- through, gave the depot's own piece of street to the player on the other game (two PCs, 2026-12-29, "owners").
	-- MPFEVER_CONEDIT_ANY=1: every owner's, as before
	local mine = api.engine.util.getPlayer()
	local any, others = os.getenv("MPFEVER_CONEDIT_ANY") == "1", 0
	local cands = {}
	for _, e in ipairs(R.entitiesWith("CONSTRUCTION")) do
		local okc, c = pcall(function() return api.engine.getComponent(e, api.type.ComponentType.CONSTRUCTION) end)
		if okc and c then
			local f = tostring(c.fileName)
			local street = f:find("street", 1, true) or f:find("modular_terminal", 1, true) or f:find("depot", 1, true)
			if street and not any then
				local okO, owner = pcall(R.ownerOf, e)
				if not okO or owner ~= mine then street = nil; others = others + 1 end
			end
			if not want and f:find("modular_station", 1, true) then street = nil end
			local has = false
			pcall(function() has = #c.stations > 0 or #c.depots > 0 end)
			if has and street and (not want or f:find(want, 1, true)) then cands[#cands + 1] = { e = e, c = c } end
		end
	end
	table.sort(cands, function(x, y) return x.e < y.e end)
	log("AUTOTEST conedit: " .. #cands .. " building(s) of player " .. tostring(mine) .. " to try, " .. others .. " of other owners left alone")
	if #cands == 0 then log("AUTOTEST conedit: no construction against a street"); AUTO.results[#AUTO.results + 1] = "conedit: none"; return autoFinish() end
	local tries = 0
	local tryOne
	tryOne = function()
	tries = tries + 1
	if tries > math.min(#cands, 4) then G.waits[#G.waits + 1] = { at = G.frames + 60, fn = autoFinish }; return end
	local pick, pc = cands[tries].e, cands[tries].c
	-- (0.9.13) the name is read NOW: pc is the engine's own component, gone with its construction once the edit is applied; reading
	-- pc.fileName after the build read freed memory (an empty name on one game, the game closed on the other: conedit by both)
	local pcName = tostring(pc.fileName)
	-- what C.rebuildNativeWithConstruction writes on a native proposal for an edit (read back, nothing sent)
	pcall(function()
		local P = api.type.Proposal.new()
		local okw, ew = pcall(function() P.toRemove = { pick }; P.old2new = { [pick] = 0 } end)
		local line = "conedit native fields: " .. (okw and ("toRemove " .. #P.toRemove .. " {" .. tostring(P.toRemove[1]) .. "} old2new[" .. pick .. "]=" .. tostring(P.old2new[pick])) or ("write failed " .. shortErr(ew)))
		log("AUTOTEST " .. line)
		AUTO.results[#AUTO.results + 1] = line
	end)
	local params = C.marshal(pc.params) or {}
	params.upgrade = true
	-- (0.9.15) for the owner of what it replaces, as the game's tool: with this player as the owner, another company's depot changed
	-- hands on the builder's game only (a replay gives it back to its owner) and the games parted for "money,owners" (2026-12-29)
	local okO, owner = pcall(R.ownerOf, pick)
	if not okO or type(owner) ~= "number" or owner < 0 then owner = api.engine.util.getPlayer() end
	local m = { toAdd = { { fileName = pc.fileName, params = params, transf = C.marshal(pc.transf), playerEntity = owner } },
		toRemove = { pick }, old2newByRank = { [1] = 0 } }
	local okp, sp = pcall(C.rebuildProposal, m, { noStreet = true, seed = 7919 })
	if not okp then log("AUTOTEST conedit proposal error " .. shortErr(sp)); AUTO.results[#AUTO.results + 1] = "conedit: no proposal"; return tryOne() end
	local cons0 = #R.entitiesWith("CONSTRUCTION")
	log("AUTOTEST conedit: rebuilding construction " .. pick .. " " .. tostring(pc.fileName))
	local ctx = api.type.Context.new()
	ctx.checkTerrainAlignment = true
	ctx.cleanupStreetGraph = false
	ctx.gatherBuildings = true
	ctx.gatherFields = true
	ctx.player = api.engine.util.getPlayer()
	deferredSend(G.wbp(sp, ctx, false, true), function(res, success)
		local why = ""
		if not success then pcall(function() why = C.ser(C.marshal(res.resultProposalData.errorState.messages)) end) end
		G.waits[#G.waits + 1] = { at = G.frames + 20, fn = function()
			local line = "conedit " .. pcName .. ": " .. (success and "built" or ("refused " .. why)) .. ", constructions " .. cons0 .. " -> " .. #R.entitiesWith("CONSTRUCTION")
			log("AUTOTEST " .. line)
			AUTO.results[#AUTO.results + 1] = line
			if success then G.waits[#G.waits + 1] = { at = G.frames + 60, fn = autoFinish } else tryOne() end
		end }
	end)
	end
	tryOne()
	end)
	if not ok then
		log("AUTOTEST conedit failed: " .. tostring(err))
		AUTO.results[#AUTO.results + 1] = "conedit error " .. tostring(err)
		autoFinish()
	end
end

H.newroad = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	local ok, err = pcall(runNewRoad, p)
	if not ok then
		log("AUTOTEST new road failed: " .. tostring(err))
		AUTO.results[#AUTO.results + 1] = "new road error " .. tostring(err)
		autoFinish()
	end
end

-- Builder lead scenario (MPFEVER_BUILDLEAD=1 on every game, MPFEVER_SCENARIO=buildlead; MPFEVER_SPEED=n runs it at that speed;
-- without the switch the same roads are held the usual way, to compare the answers):
-- this game is the builder with a construction tool in hand and lays MPFEVER_BUILDLEAD_COUNT (4) roads one after the other,
-- MPFEVER_BUILDLEAD_GAP (40) frames after the answer to the previous one, each sent like a tool's build. Once the other games stay
-- behind this one (at most 30 s), they are released at once: the log shows "BUILDLEAD ... released at once" and the step each
-- landed at ("landed at"), the other games "released at once ... holding there" and the replay at that step. The launcher's checks
-- at the end of the autotest tell whether the games ended identical. The answer of each build (frames from sending it to the
-- engine's verdict) is in the results: a tool places its next piece after that answer.
-- MPFEVER_BUILDLEAD_BOTH=1: the other game lays roads too at the same time (the usual held way, it does not lead), so that this
-- game has the other's builds announced and replayed while it leads (buildLeadState must then hold its own the usual way).
H.buildlead = function(from, p)
	local count = tonumber(os.getenv("MPFEVER_BUILDLEAD_COUNT") or "4") or 4
	local gap = tonumber(os.getenv("MPFEVER_BUILDLEAD_GAP") or "40") or 40
	-- one road from matrix place k, sent like a tool's build; done(success, why, frames to the answer)
	local function road(k, done)
		local n, info, pn, a = matrixPlace(k)
		local o = { tlanes = true, template = true, roadType = true, street = true, owner = true, positions = true, sharedIds = true,
			tmpl = { roadTemplate = info.c.roadTemplate, roadStyle = info.c.roadStyle, roadType = info.c.roadType } }
		local sp = buildMatrixProposal(o, n, pn, a)
		local ctx = api.type.Context.new()
		ctx.checkTerrainAlignment = true
		ctx.cleanupStreetGraph = os.getenv("MPFEVER_CLEANUP") == "1"
		ctx.gatherBuildings = true
		ctx.gatherFields = true
		ctx.player = api.engine.util.getPlayer()
		local edges0, frame0 = edgeCount(), G.frames
		deferredSend(G.wbp(sp, ctx, false, true), function(res, success)
			local why = ""
			if not success then pcall(function() why = C.ser(C.marshal(res.resultProposalData.errorState.messages)) end) end
			done(success, "from node " .. n .. ": " .. (success and "built" or ("refused " .. why)) .. ", edges " .. edges0 .. " -> " .. edgeCount(),
				G.frames - frame0, pn)
		end)
	end
	if p.role ~= C.ROLE then
		-- (BOTH=2: and it has the street tool in hand as well: both lead at the same level, nobody leads)
		local both = os.getenv("MPFEVER_BUILDLEAD_BOTH")
		if (both ~= "1" and both ~= "2") or G.coBuilding then return end
		G.coBuilding = true
		local i = 0
		local function coNext()
			if i >= count then G.coBuilding = nil; log("AUTOTEST buildlead (other game) done: " .. i .. " roads"); return end
			i = i + 1
			if both == "2" then G.buildToolSeen("streetBuilder") end
			local okc, errc = pcall(road, (p.offset or 0) + 100 + i * 5, function(success, what, frames)
				log("AUTOTEST buildlead (other game) road " .. i .. " " .. what .. ", answer after " .. frames .. " frames")
				G.waits[#G.waits + 1] = { at = G.frames + gap, fn = coNext }
			end)
			if not okc then
				log("AUTOTEST buildlead (other game) road " .. i .. " failed: " .. shortErr(errc))
				G.waits[#G.waits + 1] = { at = G.frames + gap, fn = coNext }
			end
		end
		G.waits[#G.waits + 1] = { at = G.frames + 60, fn = coNext }
		return
	end
	if AUTO.running then return end
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	local function say(t) log("AUTOTEST buildlead " .. t); AUTO.results[#AUTO.results + 1] = t end
	local startFrame = G.frames
	local stats0 = { atOnce = G.leadStats.atOnce, held = G.leadStats.held, shipped = G.leadStats.shipped,
		refused = G.leadStats.refused or 0, capped = G.leadStats.capped or 0 }
	local built, answers = 0, {}
	local nextBuild
	-- a player aiming with the street tool: its events keep the lead up
	local function aim() G.buildToolSeen("streetBuilder") end
	local function finish()
		say("done: " .. built .. " builds, " .. (G.leadStats.atOnce - stats0.atOnce) .. " released at once, " .. (G.leadStats.held - stats0.held)
			.. " held the usual way, " .. (G.leadStats.shipped - stats0.shipped) .. " shipped from a lead, "
			.. ((G.leadStats.refused or 0) - stats0.refused) .. " refused at once, " .. ((G.leadStats.capped or 0) - stats0.capped)
			.. " stops at the cap; answers after " .. table.concat(answers, "/") .. " frames")
		G.waits[#G.waits + 1] = { at = G.frames + 90, fn = autoFinish }
	end
	local function waitLead()
		aim()
		local ok, why = G.buildLeadState()
		if ok or G.frames - startFrame > 1800 then
			say(ok and ("the lead is established after " .. (G.frames - startFrame) .. " frames")
				or ("no lead after " .. (G.frames - startFrame) .. " frames: " .. tostring(why) .. " (the builds go the usual way)"))
			return nextBuild()
		end
		G.waits[#G.waits + 1] = { at = G.frames + 5, fn = waitLead }
	end
	nextBuild = function()
		aim()
		if built >= count then return finish() end
		built = built + 1
		local i = built
		local okp, err = pcall(road, (p.offset or 0) + 20 + i * 5, function(success, what, frames, pn)
			answers[#answers + 1] = frames
			say("road " .. i .. " " .. what .. ", answer after " .. frames .. " frames")
			if success then AUTO.points[#AUTO.points + 1] = pn end
			G.waits[#G.waits + 1] = { at = G.frames + gap, fn = nextBuild }
		end)
		if not okp then
			say("road " .. i .. " failed: " .. shortErr(err))
			G.waits[#G.waits + 1] = { at = G.frames + gap, fn = nextBuild }
		end
	end
	-- (without the switch the same builds are held the usual way: the baseline to compare the answers with)
	if G.buildLead then
		waitLead()
	else
		say("MPFEVER_BUILDLEAD is off: the builds are held the usual way (baseline)")
		nextBuild()
	end
end

-- Town streets scenario (MPFEVER_SCENARIO=towncross), as in a real session that went out of sync: a street that splits a town
-- street and runs 3 pieces of 30 m through the houses beside it (the engine takes them away), and a few frames after it is
-- answered (a tool's next click comes a frame after the answer at the earliest) a second one that splits its middle piece and
-- runs 2 pieces of 25 m through the houses on one side (the other side if the engine refuses it). Only where no other street
-- comes closer than 18 m (a street across another one is refused). Both sent like a tool's
-- build, with the tool's settings (buildings gathered, terrain aligned): held the usual way, or with MPFEVER_BUILDLEAD=1 released
-- at once, so that the second lands a few steps after the first. MPFEVER_TOWNCROSS_COUNT pairs (3). The replaying game logs
-- "edges here" and the build ids of both; the hash checks show whether the games stayed the same.
H.towncross = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	local count = tonumber(os.getenv("MPFEVER_TOWNCROSS_COUNT") or "3") or 3
	local function say(t) log("AUTOTEST towncross " .. t); AUTO.results[#AUTO.results + 1] = t end
	local function aim() if G.buildLead then G.buildToolSeen("streetBuilder") end end
	-- the houses of the towns (constructions with town buildings) and their places
	local houses = {}
	for _, e in ipairs(R.entitiesWith("CONSTRUCTION")) do
		pcall(function()
			local c = api.engine.getComponent(e, api.type.ComponentType.CONSTRUCTION)
			if c and #c.townBuildings > 0 then
				local q = R.matPos(c.transf)
				if q then houses[#houses + 1] = q end
			end
		end)
	end
	local function near(q, r)
		local k = 0
		for _, h in ipairs(houses) do if (h.x - q.x) ^ 2 + (h.y - q.y) ^ 2 < r * r then k = k + 1 end end
		return k
	end
	-- houses along a street from q in direction d (unit), n pieces of len
	local function along(q, d, n, len)
		local k = 0
		for j = 1, n * 2 do k = k + near({ x = q.x + d.x * len * j / 2, y = q.y + d.y * len * j / 2 }, 12) end
		return k
	end
	local function ctx()
		local c = api.type.Context.new()
		c.gatherBuildings = true
		c.checkTerrainAlignment = true
		c.cleanupStreetGraph = false
		c.gatherFields = true
		c.player = api.engine.util.getPlayer()
		return c
	end
	local function seg(id, n0, n1, p0, p1, src, owner)
		local e = api.type.SegmentAndEntity.new()
		e.entity = id
		e.type = 0
		local cc = e.comp
		cc.node0 = n0; cc.node1 = n1
		local t = { x = p1.x - p0.x, y = p1.y - p0.y, z = p1.z - p0.z }
		cc.tangent0 = vec(t); cc.tangent1 = vec(t)
		cc.position0 = vec(p0); cc.position1 = vec(p1)
		cc.type = 0; cc.typeIndex = -1
		cc.roadTemplate = src.roadTemplate; cc.roadStyle = src.roadStyle; cc.roadType = src.roadType
		cc.laneConfigs = C.templateLanes(src.roadTemplate)
		e.comp = cc
		local se = e.streetEdge; se.precedenceNode0 = 2; se.precedenceNode1 = 2; e.streetEdge = se
		if owner then local po = C.newOf("PlayerOwned"); po.player = api.engine.util.getPlayer(); e.playerOwned = po end
		return e
	end
	local function node(id, q)
		local n = api.type.NodeAndEntity.new()
		n.entity = id
		local bn = n.comp; bn.position = vec(q); n.comp = bn
		return n
	end
	local function ground(q) return { x = q.x, y = q.y, z = groundZ(q.x, q.y, q.z or 0) } end
	-- split segment E at its middle and run a street of n pieces of len from there in direction d
	local function splitAndBranch(E, d, n, len)
		local c = api.engine.getComponent(E, api.type.ComponentType.BASE_EDGE)
		local A, B = nodePosition(c.node0), nodePosition(c.node1)
		local M = ground({ x = (A.x + B.x) / 2, y = (A.y + B.y) / 2, z = (A.z + B.z) / 2 })
		local sp = api.type.SimpleProposal.new()
		local ssp = sp.streetProposal
		local nodes, edges = { node(-1, M) }, { seg(-20, c.node0, -1, A, M, c, false), seg(-21, -1, c.node1, M, B, c, false) }
		local prev, prevPos = -1, M
		local pts = { M }
		for j = 1, n do
			local q = ground({ x = M.x + d.x * len * j, y = M.y + d.y * len * j, z = M.z })
			nodes[#nodes + 1] = node(-1 - j, q)
			edges[#edges + 1] = seg(-21 - j, prev, -1 - j, prevPos, q, c, true)
			prev, prevPos = -1 - j, q
			pts[#pts + 1] = q
		end
		ssp.nodesToAdd = nodes
		ssp.edgesToAdd = edges
		ssp.edgesToRemove = { E }
		local ncr = {}
		for _, nn in ipairs({ c.node0, c.node1 }) do
			local okn, nc = pcall(function() return api.engine.getComponent(nn, api.type.ComponentType.BASE_NODE_CONFIG) end)
			if okn and nc then ncr[#ncr + 1] = nn end
		end
		ssp.nodeConfigsToRemove = ncr
		sp.streetProposal = ssp
		return sp, pts
	end
	local function edgeBetween(a, b)
		for _, e in ipairs(R.allEdges()) do
			local c = api.engine.getComponent(e, api.type.ComponentType.BASE_EDGE)
			if c then
				local p0, p1 = nodePosition(c.node0), nodePosition(c.node1)
				local function at(x, q) return x and math.abs(x.x - q.x) < 1 and math.abs(x.y - q.y) < 1 end
				if (at(p0, a) and at(p1, b)) or (at(p0, b) and at(p1, a)) then return e end
			end
		end
		return nil
	end
	-- room for a street from q in direction d, n pieces of len: no other street (straight between its nodes) closer than 18 m to
	-- its points from 20 m on (the street it starts from, and its continuation, are nearer before), but the segments in `skip`
	local function clear(q, d, n, len, skip)
		local lines = {}
		for _, e in ipairs(R.allEdges()) do
			if not skip[e] then
				local c = api.engine.getComponent(e, api.type.ComponentType.BASE_EDGE)
				local a, b = c and nodePosition(c.node0), c and nodePosition(c.node1)
				if a and b then lines[#lines + 1] = { a, b } end
			end
		end
		for k = 20, n * len, 5 do
			local x, y = q.x + d.x * k, q.y + d.y * k
			for _, l in ipairs(lines) do
				local a, b = l[1], l[2]
				local vx, vy = b.x - a.x, b.y - a.y
				local t = ((x - a.x) * vx + (y - a.y) * vy) / math.max(1e-6, vx * vx + vy * vy)
				t = math.max(0, math.min(1, t))
				local px, py = a.x + vx * t - x, a.y + vy * t - y
				if px * px + py * py < 18 * 18 then return false end
			end
		end
		return true
	end
	-- town street segments, in a deterministic order (same save = same ids)
	local cands = {}
	for _, e in ipairs(R.allEdges()) do
		local c = api.engine.getComponent(e, api.type.ComponentType.BASE_EDGE)
		if c and c.type == 0 and c.roadTemplate and c.roadTemplate:find("/town/", 1, true) and #c.objects == 0 then
			local a, b = nodePosition(c.node0), nodePosition(c.node1)
			if a and b and math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2) > 50 then cands[#cands + 1] = e end
		end
	end
	table.sort(cands)
	say(#cands .. " town street segments, " .. #houses .. " houses; " .. (G.buildLead and "BUILDLEAD on" or "BUILDLEAD off (held the usual way)"))
	local used, done, tries, k0 = {}, 0, 0, (p.offset or 0) * 31
	local nextPair
	local function send2(name, sp, after)
		aim()
		local f0 = G.frames
		local okc, err = pcall(function()
			deferredSend(G.wbp(sp, ctx(), false, true), function(res, success)
				local why = ""
				if not success then pcall(function() why = C.ser(C.marshal(res.resultProposalData.errorState.messages)) end) end
				say(name .. ": " .. (success and "built" or ("refused " .. why)) .. ", answer after " .. (G.frames - f0) .. " frames, edges " .. #R.allEdges())
				after(success)
			end)
		end)
		if not okc then say(name .. ": command error " .. shortErr(err)); after(false) end
	end
	nextPair = function()
		if done >= count or tries >= count * 3 or #cands == 0 then
			say("done: " .. done .. " pairs built in " .. tries .. " tries")
			G.waits[#G.waits + 1] = { at = G.frames + 120, fn = autoFinish }
			return
		end
		tries = tries + 1
		-- a town street with houses beside it
		local E, d, best = nil, nil, 0
		for j = 1, #cands do
			local e = cands[(k0 + tries * 53 + j * 7) % #cands + 1]
			if not used[e] then
				-- (a candidate split by an earlier street is gone)
				local okc, c = pcall(api.engine.getComponent, e, api.type.ComponentType.BASE_EDGE)
				if not okc then c = nil end
				local a, b = c and nodePosition(c.node0), c and nodePosition(c.node1)
				if a and b then
					local L = math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2)
					local M = { x = (a.x + b.x) / 2, y = (a.y + b.y) / 2 }
					for _, s in ipairs({ 1, -1 }) do
						local dd = { x = -(b.y - a.y) / L * s, y = (b.x - a.x) / L * s }
						local h = along(M, dd, 3, 30)
						if h > best and clear(M, dd, 3, 30, { [e] = true }) then E, d, best = e, dd, h end
					end
				end
				if best >= 3 then break end
			end
		end
		if not E then say("no town street with houses beside it and room for a street left"); tries = count * 3; return nextPair() end
		used[E] = true
		local okp, sp1, pts = pcall(splitAndBranch, E, d, 3, 30)
		if not okp then say("pair " .. tries .. ": proposal error " .. shortErr(sp1)); return nextPair() end
		AUTO.points[#AUTO.points + 1] = pts[1]
		send2("pair " .. tries .. " street 1 (segment " .. E .. ", " .. best .. " houses on its way)", sp1, function(ok1)
			if not ok1 then G.waits[#G.waits + 1] = { at = G.frames + 60, fn = nextPair }; return end
			local pair = tries
			-- street 2: the first street's middle piece split, and a street through the houses on one side of it
			local function street2(side, last)
				local E2 = edgeBetween(pts[2], pts[3])
				if not E2 then say("pair " .. pair .. ": the first street's middle piece not found"); G.waits[#G.waits + 1] = { at = G.frames + 60, fn = nextPair }; return end
				local c2 = api.engine.getComponent(E2, api.type.ComponentType.BASE_EDGE)
				local a, b = nodePosition(c2.node0), nodePosition(c2.node1)
				local L = math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2)
				local Q = { x = (a.x + b.x) / 2, y = (a.y + b.y) / 2 }
				local sides = {}
				for _, s in ipairs({ 1, -1 }) do
					local dd = { x = -(b.y - a.y) / L * s, y = (b.x - a.x) / L * s }
					sides[#sides + 1] = { d = dd, h = along(Q, dd, 2, 25), room = clear(Q, dd, 2, 25, { [E2] = true }) }
				end
				table.sort(sides, function(x, y) if x.room ~= y.room then return x.room end return x.h > y.h end)
				local pick = sides[side]
				local okq, sp2 = pcall(splitAndBranch, E2, pick.d, 2, 25)
				if not okq then say("pair " .. pair .. ": second proposal error " .. shortErr(sp2)); G.waits[#G.waits + 1] = { at = G.frames + 60, fn = nextPair }; return end
				send2("pair " .. pair .. " street 2" .. (side == 2 and " (other side)" or "") .. " (splits " .. E2 .. ", " .. pick.h .. " houses on its way)", sp2, function(ok2)
					if ok2 then done = done + 1 end
					if not ok2 and not last then G.waits[#G.waits + 1] = { at = G.frames + 3, fn = function() street2(2, true) end }; return end
					G.waits[#G.waits + 1] = { at = G.frames + 200, fn = nextPair }
				end)
			end
			-- (a few frames after the answer, as a tool's next click: in the frame of the answer, the interface has not yet seen the
			-- first street's capture. MPFEVER_TOWNCROSS_DELAY=0: in that very frame, to test the refusal check)
			local delay = tonumber(os.getenv("MPFEVER_TOWNCROSS_DELAY") or "3") or 3
			if delay <= 0 then street2(1, false) else G.waits[#G.waits + 1] = { at = G.frames + delay, fn = function() street2(1, false) end } end
		end)
	end
	if G.buildLead then
		-- (the lead first, as for a player who has the street tool in hand)
		local start = G.frames
		local function waitLead()
			aim()
			local ok, why = G.buildLeadState()
			if ok or G.frames - start > 1800 then
				say(ok and ("the lead is established after " .. (G.frames - start) .. " frames") or ("no lead: " .. tostring(why)))
				return nextPair()
			end
			G.waits[#G.waits + 1] = { at = G.frames + 5, fn = waitLead }
		end
		waitLead()
	else
		nextPair()
	end
end

-- Terrain lead scenario (MPFEVER_SCENARIO=terrainlead): the other game has a terrain tool in hand, as when a player shapes the
-- ground (it leads; no edit is made), and this game lays MPFEVER_TERRAINLEAD_COUNT (3) roads the usual held way, each one 40
-- frames after the answer to the previous one. A held build of this game is stamped ahead of the leader's clock, and the leader
-- stops there for it. The results give the frames from sending each road to the engine's answer; the logs show whether the
-- leader had to give up waiting ("never arrived", then "LATE native build" on the leader).
H.terrainlead = function(from, p)
	if p.role ~= C.ROLE then
		-- the leader: the terrain tool stays in hand until the builder is done (terrainlead_stop), at most 14400 frames, and
		-- it shapes the ground every 120 frames (8x8 cells next to each other, as the terrain scenario does) while the builder
		-- waits for its builds (MPFEVER_TERRAINLEAD_EDITS=0: no edit)
		local last = G.frames + 14400
		local edits = os.getenv("MPFEVER_TERRAINLEAD_EDITS") ~= "0"
		local bx, by = -640, -756
		if C.ROLE ~= "host" then bx, by = 300, -200 end
		local calls, k = 0, 0
		-- (a player shapes the ground a moment after picking the tool: the edits start once the other games have fallen as far
		-- behind as the lead keeps them; an edit made before lands late on a game that was still ahead, as in 0.3.10)
		local function behind()
			local okT, now = pcall(gameTime)
			if not okT then return false end
			for _, pc in pairs(G.peers) do
				if type(pc.t) ~= "number" or pc.t > now - (terrainLeadSteps() - overshootReserve()) * STEP then return false end
			end
			return true
		end
		G.tlHold = true
		-- (0.8.6, #272: MPFEVER_TERRAINLEAD_ATHOLD=1) the edits made only while this game stands at the step of the other game's
		-- announced build, before its replay: yoyo's build and Bence's edit at t=19676400, applied in another order on each game
		local atHold = os.getenv("MPFEVER_TERRAINLEAD_ATHOLD") == "1"
		local lastHoldT = nil
		local function standingAtBuild()
			local okT, now = pcall(gameTime)
			if not okT then return false end
			for _, w in ipairs(G.natWait or {}) do
				if w.at == now and w.origin ~= G.me and lastHoldT ~= now then lastHoldT = now; return true end
			end
			return false
		end
		local function keep()
			if not G.tlHold or G.frames > last then G.tlHold = nil; log("AUTOTEST terrainlead: terrain tool put away after " .. k .. " edits"); return end
			terrainLead("autotest terrainlead")
			calls = calls + 1
			if edits and ((atHold and standingAtBuild()) or (not atHold and calls % 2 == 0 and behind())) then
				if atHold then log("AUTOTEST terrainlead: edit while standing at the other game's build of t=" .. tostring(lastHoldT)) end
				k = k + 1
				local i, x0 = k, bx + ((k - 1) % 4) * 10
				local okE, errE = pcall(function()
					local h0 = api.engine.terrain.getBaseHeightAt(api.type.Vec2f.new((x0 + 4) * 4, (by + 4) * 4))
					local prop = api.type.Proposal.new()
					prop.terrain.baseHeightMod = api.type.GridVec2f.new(x0, by, 8, 8, api.type.Vec2f.new(h0 + 1 + i % 3, h0))
					local ctx = api.type.Context.new()
					ctx.player = api.engine.util.getPlayer()
					O.sendCommand(api.cmd.makeWorldBuildProposalCmd(prop, ctx, false, true), function(res, success)
						log("AUTOTEST terrainlead: edit " .. i .. " " .. (success and "made" or "refused") .. " at t=" .. tostring(gameTime()))
					end)
				end)
				if not okE then log("AUTOTEST terrainlead: edit " .. i .. " failed: " .. shortErr(errE)) end
			end
			G.waits[#G.waits + 1] = { at = G.frames + (atHold and 1 or 60), fn = keep }
		end
		keep()
		return
	end
	if AUTO.running then return end
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	local function say(t) log("AUTOTEST terrainlead " .. t); AUTO.results[#AUTO.results + 1] = t end
	local count = tonumber(os.getenv("MPFEVER_TERRAINLEAD_COUNT") or "3") or 3
	local startFrame, built, answers = G.frames, 0, {}
	local nextRoad
	local function finish()
		say("done: " .. built .. " roads, answers after " .. table.concat(answers, "/") .. " frames")
		send("terrainlead_stop", {})
		G.waits[#G.waits + 1] = { at = G.frames + 90, fn = autoFinish }
	end
	-- (MPFEVER_TERRAINLEAD_AIM=1 with BUILDLEAD: this game also has a construction tool in hand, as a player who builds while the
	-- other shapes the ground; the terrain tool's lead must still cover the other game's edits)
	local function aim() if os.getenv("MPFEVER_TERRAINLEAD_AIM") == "1" and G.buildLead then G.buildToolSeen("streetBuilder") end end
	local function waitLead()
		aim()
		local leads = otherLeads()
		if leads or G.frames - startFrame > 1800 then
			say(leads and ("the other game leads after " .. (G.frames - startFrame) .. " frames") or "no lead of the other game seen in 1800 frames")
			return nextRoad()
		end
		G.waits[#G.waits + 1] = { at = G.frames + 5, fn = waitLead }
	end
	nextRoad = function()
		aim()
		if built >= count then return finish() end
		built = built + 1
		local i = built
		local okp, err = pcall(function()
			local n, info, pn, a = matrixPlace((p.offset or 0) + 40 + i * 5)
			local o = { tlanes = true, template = true, roadType = true, street = true, owner = true, positions = true, sharedIds = true,
				tmpl = { roadTemplate = info.c.roadTemplate, roadStyle = info.c.roadStyle, roadType = info.c.roadType } }
			local sp = buildMatrixProposal(o, n, pn, a)
			local ctx = api.type.Context.new()
			ctx.checkTerrainAlignment = true
			ctx.cleanupStreetGraph = os.getenv("MPFEVER_CLEANUP") == "1"
			ctx.gatherBuildings = true
			ctx.gatherFields = true
			ctx.player = api.engine.util.getPlayer()
			local edges0, frame0 = edgeCount(), G.frames
			deferredSend(G.wbp(sp, ctx, false, true), function(res, success)
				local why = ""
				if not success then pcall(function() why = C.ser(C.marshal(res.resultProposalData.errorState.messages)) end) end
				answers[#answers + 1] = G.frames - frame0
				say("road " .. i .. " from node " .. n .. ": " .. (success and "built" or ("refused " .. why)) .. ", answer after " .. (G.frames - frame0)
					.. " frames, edges " .. edges0 .. " -> " .. edgeCount())
				if success then AUTO.points[#AUTO.points + 1] = pn end
				G.waits[#G.waits + 1] = { at = G.frames + 40, fn = nextRoad }
			end)
		end)
		if not okp then
			say("road " .. i .. " failed: " .. shortErr(err))
			G.waits[#G.waits + 1] = { at = G.frames + 40, fn = nextRoad }
		end
	end
	waitLead()
end

-- (the builder of the terrain lead scenario is done: the leader puts the terrain tool away)
H.terrainlead_stop = function(from, p) G.tlHold = nil end

-- Terrain strokes around a pause (MPFEVER_SCENARIO=terrainpause; 0.9.14, T2 and R3, #666 #667 #686 #691): this game has a terrain
-- tool in hand and shapes the ground as terrainlead's leader does (8x8 cells next to each other). MPFEVER_TERRAINPAUSE_COUNT (6)
-- times: a stroke once the other game is as far behind as the lead keeps it, a pause asked MPFEVER_TERRAINPAUSE_DELAY (20) frames
-- after it, 10 more at each of the next three (20, 30, 40, 50, 20...: the case of the three reports is a pause scheduled after
-- the stroke came to the other game and before its step, a window of about a second), a stroke more every
-- MPFEVER_TERRAINPAUSE_EVERY (6; 600: none) frames on the way to the pause's step (strokes 387 and 388 of #666), then, standing
-- there, the speed asked again. The other game only replays the strokes.
-- Check in the OTHER game's mod.log (the scenario is run by the host, then by the client):
--   - "LATE terrain edit <name> for t=... applied at ..." : a stroke applied after its time. As before (MPFEVER_TERRAINHOLD=0 and
--     MPFEVER_PAUSELEAD=0 on both games): some, 1 to 4 steps late, mostly with a low frame rate; now: none;
--   - "TERRAIN HOLD <name>: due at t=..." (the first stroke held from the frame it became due in), "pause at t=...: a terrain
--     edit waits here for t=..." (the simulation's stop kept: the pause came while a stroke waited, the case is met; never
--     there: another MPFEVER_TERRAINPAUSE_DELAY); none of both as before;
--   - by default a stroke made AFTER the pause was asked ("stroke i made at t=..., pause at t=...") may still be late: the other
--     game comes up to this one as soon as a pause is scheduled (the second part of R3, off);
--   - with MPFEVER_PAUSELEAD=1 on both games (the lead kept up to the pause, off by default): "terrain edit shipped" on this game
--     and the stroke's arrival on the other one at least the lead's steps apart on the way to a pause; both games must still
--     stand at every pause's step ("AUTOTEST terrainpause: pause k reached") and the scenario must end ("done").
-- The games must be in sync at the end, with no resynchronisation.
H.terrainpause = function(from, p)
	if p.role ~= C.ROLE then
		-- the other game (test only): the strokes' names go with their notes also with MPFEVER_TERRAINHOLD=0, so that a stroke
		-- applied late is said in its log ("LATE terrain edit") in the run "as before" too
		G.terrainNoteAll = true
		return
	end
	if AUTO.running then return end
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	local function say(t) log("AUTOTEST terrainpause: " .. t); AUTO.results[#AUTO.results + 1] = "terrainpause: " .. t end
	local function num(name, def, lo, hi) return math.max(lo, math.min(hi, math.floor(tonumber(os.getenv(name) or "") or def))) end
	local count = num("MPFEVER_TERRAINPAUSE_COUNT", 6, 1, 50)
	local delay = num("MPFEVER_TERRAINPAUSE_DELAY", 20, 0, 600)
	local every = num("MPFEVER_TERRAINPAUSE_EVERY", 6, 1, 600)
	local speed = math.max(1, math.min(4, tonumber(G.session.speed) or 1))
	local bx, by = -640, -756
	if C.ROLE ~= "host" then bx, by = 300, -200 end
	local last = G.frames + 14400
	local strokes, made, refused, pauses, reached = 0, 0, 0, 0, 0
	local phase, mark, lastStroke, lastLead = "lead", G.frames, 0, -1000
	local function speedReq(s) pcall(function() C.appendFile(C.DIR .. BS .. "ui.log", C.line("speed_req", { speed = s })) end) end
	-- (as terrainlead's leader: a stroke made before the other games have fallen behind lands late on a game still ahead)
	local function behind()
		local okT, now = pcall(gameTime)
		if not okT then return false end
		for _, pc in pairs(G.peers) do
			if type(pc.t) ~= "number" or pc.t > now - (terrainLeadSteps() - overshootReserve()) * STEP then return false end
		end
		return true
	end
	local function stroke()
		strokes = strokes + 1
		lastStroke = G.frames
		local i, x0 = strokes, bx + ((strokes - 1) % 4) * 10
		local okE, errE = pcall(function()
			local h0 = api.engine.terrain.getBaseHeightAt(api.type.Vec2f.new((x0 + 4) * 4, (by + 4) * 4))
			local prop = api.type.Proposal.new()
			prop.terrain.baseHeightMod = api.type.GridVec2f.new(x0, by, 8, 8, api.type.Vec2f.new(h0 + 1 + i % 3, h0))
			local ctx = api.type.Context.new()
			ctx.player = api.engine.util.getPlayer()
			O.sendCommand(api.cmd.makeWorldBuildProposalCmd(prop, ctx, false, true), function(res, success)
				if success then made = made + 1 else refused = refused + 1 end
				log("AUTOTEST terrainpause: stroke " .. i .. " " .. (success and "made" or "refused") .. " at t=" .. tostring(gameTime())
					.. (G.session.pauseAt and (", pause at t=" .. tostring(G.session.pauseAt)) or ""))
			end)
		end)
		if not okE then refused = refused + 1; log("AUTOTEST terrainpause: stroke " .. i .. " failed: " .. shortErr(errE)) end
	end
	local function finish()
		say("done: " .. pauses .. " pause(s) asked, " .. reached .. " reached, " .. strokes .. " stroke(s) sent, " .. made .. " made, " .. refused
			.. " refused (the other game's mod.log: no 'LATE terrain edit' expected)")
		-- (the last strokes replayed on the other game before the check)
		G.waits[#G.waits + 1] = { at = G.frames + 300, fn = autoFinish }
	end
	local function body()
		if G.frames > last then say("not done in 14400 frames (phase " .. phase .. ")"); finish(); return true end
		-- the terrain tool stays in hand (its lead), as a player who shapes the ground
		if G.frames - lastLead >= 60 then lastLead = G.frames; terrainLead("autotest terrainpause") end
		local pa = G.session.pauseAt
		if phase == "lead" then
			if pa == nil and (behind() or G.frames - mark > 1800) then
				if pauses >= count then finish(); return true end
				stroke()
				phase, mark = "stroke", G.frames
			end
		elseif phase == "stroke" then
			-- the pause asked while the other game waits for that stroke's step
			if G.frames - mark >= delay + (pauses % 4) * 10 then
				pauses = pauses + 1
				speedReq(0)
				log("AUTOTEST terrainpause: pause " .. pauses .. " asked at t=" .. tostring(gameTime()) .. ", " .. (G.frames - mark) .. " frame(s) after stroke " .. strokes)
				phase, mark = "topause", G.frames
			end
		elseif phase == "topause" then
			local okT, now = pcall(gameTime)
			if pa ~= nil and okT and now >= pa then
				-- (standing at the pause's step: no stroke in the pause; the session goes on after a moment)
				if gameSpeed() == 0 then
					reached = reached + 1
					log("AUTOTEST terrainpause: pause " .. pauses .. " reached at t=" .. tostring(now) .. " after " .. (G.frames - mark) .. " frames, " .. strokes .. " stroke(s) so far")
					phase, mark = "paused", G.frames
				end
			elseif pa == nil and G.frames - mark > 600 then
				say("pause " .. pauses .. ": no pause came in 10 s")
				phase, mark = "lead", G.frames
			elseif G.frames - mark > 3600 then
				say("pause " .. pauses .. ": the game did not stand at the pause's step t=" .. tostring(pa) .. " in 60 s (now " .. tostring(now) .. ", speed " .. tostring(gameSpeed()) .. ")")
				speedReq(speed)
				phase, mark = "resume", G.frames
			elseif G.frames - lastStroke >= every then
				-- (on its way to the pause's step the player goes on shaping the ground)
				stroke()
			end
		elseif phase == "paused" then
			if G.frames - mark >= 90 then
				speedReq(speed)
				phase, mark = "resume", G.frames
			end
		elseif phase == "resume" then
			if pa == nil then
				phase, mark = "lead", G.frames
			elseif G.frames - mark > 600 then
				speedReq(speed)
				mark = G.frames
			end
		end
		return false
	end
	local tick
	tick = function()
		local okB, r = pcall(body)
		if not okB then say("error " .. shortErr(r)); return autoFinish() end
		if r ~= true then G.waits[#G.waits + 1] = { at = G.frames + 1, fn = tick } end
	end
	if G.session.pauseAt ~= nil then say("the session is paused already: inconclusive (run it with the session running)"); return autoFinish() end
	tick()
end

-- (0.8.9 research, #261) Tree scan (MPFEVER_SCENARIO=treescan, host only, nothing built): for each town street segment without
-- objects, the proposal data of a stop's replay as replayStop makes it (the segment replaced by its copy with a stop, the replay's
-- context) and the trees and rocks the towns would see taken away (getAutoRemovalEntityImpact): the segments where a replayed
-- stop would take trees away, the case left of #261 (#194, #288). MPFEVER_TREESCAN_MAX (3000) segments at most
H.treescan = function(from, p)
	if p.role ~= C.ROLE or C.ROLE ~= "host" or AUTO.running then return end
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	local function say(t)
		log("TREESCAN " .. t)
		AUTO.results[#AUTO.results + 1] = t
		pcall(C.appendFile, C.DIR .. BS .. "treescan.txt", os.date("%H:%M:%S") .. " " .. t .. NL)
	end
	local maxN = tonumber(os.getenv("MPFEVER_TREESCAN_MAX") or "3000") or 3000
	local all = R.allEdges()
	local idx, n, hits = 0, 0, {}
	local function report()
		table.sort(hits, function(x, y) return x.tr > y.tr end)
		say(n .. " town street segments looked at, " .. #hits .. " would take trees or rocks away")
		for i = 1, math.min(15, #hits) do
			local h = hits[i]
			say(string.format("segment %d: trees %.3f rocks %.3f at %.1f,%.1f", h.E, h.tr, h.rk, h.x, h.y))
		end
		G.waits[#G.waits + 1] = { at = G.frames + 30, fn = autoFinish }
	end
	-- (20 segments a frame: a dry run takes milliseconds; all at once the game stood two minutes. Also in treescan.txt: the bridge's log
	-- is trimmed)
	local step
	step = function()
		local done = 0
		while done < 20 and idx < #all and n < maxN do
			idx = idx + 1
			local E = all[idx]
			local c = api.engine.getComponent(E, api.type.ComponentType.BASE_EDGE)
			if c and c.type == 0 and #c.objects == 0 and api.engine.getComponent(E, api.type.ComponentType.BASE_EDGE_STREET)
				and tostring(c.roadTemplate):find("/town/", 1, true) then
				n = n + 1
				pcall(function()
					local sp = api.type.SimpleProposal.new()
					local ssp = sp.streetProposal
					local e = api.type.SegmentAndEntity.new()
					e.entity = -1
					e.type = 0
					local cc = e.comp
					cc.node0 = c.node0; cc.node1 = c.node1
					cc.tangent0 = vec(c.tangent0); cc.tangent1 = vec(c.tangent1)
					cc.position0, cc.position1 = G.autoSegEnds(c)
					cc.type = c.type; cc.typeIndex = c.typeIndex
					cc.roadTemplate = c.roadTemplate; cc.roadStyle = c.roadStyle; cc.roadType = c.roadType
					cc.laneConfigs = c.laneConfigs
					C.keepSegmentLook(cc, c, false)
					cc.objects = { { -400000000, 1 } }
					e.comp = cc
					local eo = api.type.SimpleStreetProposal.EdgeObject.new()
					eo.edgeEntity = -1
					eo.param = 0.5
					eo.oneWay = false
					eo.left = false
					eo.model = K.STOP_MODEL
					eo.playerEntity = api.engine.util.getPlayer()
					eo.name = "MPF scan"
					ssp.edgesToRemove = { E }
					ssp.edgesToAdd = { e }
					ssp.edgeObjectsToAdd = { eo }
					sp.streetProposal = ssp
					local ctx = api.type.Context.new()
					ctx.checkTerrainAlignment = false
					ctx.cleanupStreetGraph = false
					ctx.gatherBuildings = false
					ctx.gatherFields = true
					ctx.player = api.engine.util.getPlayer()
					local pd = api.engine.util.proposal.makeProposalData(sp, ctx)
					local tr, rk = 0, 0
					local r = api.engine.util.town.getAutoRemovalEntityImpact(pd)
					for _, v in pairs(r) do tr = tr + (tonumber(v[1]) or 0); rk = rk + (tonumber(v[2]) or 0) end
					if tr > 0 or rk > 0 then
						local a0, a1 = nodePosition(c.node0), nodePosition(c.node1)
						hits[#hits + 1] = { E = E, tr = tr, rk = rk, x = (a0.x + a1.x) / 2, y = (a0.y + a1.y) / 2 }
					end
				end)
				done = done + 1
			end
		end
		if idx >= #all or n >= maxN then return report() end
		if n > 0 and n % 500 < 20 and done > 0 then pcall(C.appendFile, C.DIR .. BS .. "treescan.txt", n .. " looked at, " .. #hits .. " hits so far" .. NL) end
		G.waits[#G.waits + 1] = { at = G.frames + 1, fn = step }
	end
	step()
end

-- (0.8.9) Lead hold (MPFEVER_SCENARIO=leadhold, run by the host first): the game that runs it keeps a terrain tool in hand, without
-- any edit, for MPFEVER_LEADHOLD_SECONDS (600): it leads, and a build made meanwhile on the other game with a real tool is a held
-- build of the game that does not lead (the stands of #296 and #297; a stop of it is shipped at the click since 0.8.9)
H.leadhold = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	local secs = tonumber(os.getenv("MPFEVER_LEADHOLD_SECONDS") or "600") or 600
	local t0 = os.clock()
	G.tlHold = true
	log("AUTOTEST leadhold: a terrain tool in hand for " .. secs .. " s")
	local function keep()
		if os.clock() - t0 > secs then
			G.tlHold = nil
			AUTO.results[#AUTO.results + 1] = "held the lead " .. secs .. " s"
			return autoFinish()
		end
		terrainLead("autotest leadhold")
		G.waits[#G.waits + 1] = { at = G.frames + 60, fn = keep }
	end
	keep()
end

-- (0.8.11, #331) A game script's burst (MPFEVER_SCENARIO=gsburst): MPFEVER_GSBURST_N (300) renames of one line (else station, else
-- town) of the savegame in one frame, written as a game script's commands are ("gsmod-" token, see G.installGsMods): they go as
-- "mpfBatch" actions (G.gsBatchable), every game applies them in order and ends with the last name; the checks' "names" must stay
-- alike. With MPFEVER_GSBATCH=0 the same burst goes as 300 actions, as before. (0.8.16, #369) MPFEVER_GSBURST_CB=1: each command
-- waits for its answer, as Industry Brands' (a callback in the game scripts' hook, its token): they go in batches all the same and
-- every one is answered; with MPFEVER_GSBATCHCB=0, one action each as in 0.8.11 to 0.8.15.
H.gsburst = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	local function say(t) log("AUTOTEST gsburst " .. t); AUTO.results[#AUTO.results + 1] = t end
	local ok, err = pcall(function()
		local target, kind = nil, nil
		for _, k in ipairs({ "LINE", "STATION_GROUP", "TOWN" }) do
			for _, e in ipairs(R.entitiesWith(k)) do
				if api.engine.getComponent(e, api.type.ComponentType.NAME) then target, kind = e, k; break end
			end
			if target then break end
		end
		if not target then say("no named entity"); return autoFinish() end
		local n = tonumber(os.getenv("MPFEVER_GSBURST_N") or "300") or 300
		local tok, base = "gsmod-auto-" .. C.ROLE, 0
		local h = package.loaded["mpfever_gs_hook"]
		local withCb = os.getenv("MPFEVER_GSBURST_CB") == "1" and type(h) == "table" and type(h.tok) == "string" and type(h.pending) == "table"
		local answered, applied = 0, 0
		if withCb then tok = h.tok; base = h.seq or 0; h.seq = base + n end
		local lines = {}
		for k = 1, n do
			if withCb then
				h.pending[base + k] = { cb = function(_, success) answered = answered + 1; if success then applied = applied + 1 end end, at = os.clock(), name = "makeEntitySetNameCmd" }
			end
			lines[#lines + 1] = C.line("act_req", { tok = tok, id = base + k, fn = "makeEntitySetNameCmd", args = { n = 2, target, "MPF burst " .. C.ROLE .. " " .. k } })
		end
		C.appendFile(C.DIR .. BS .. "ui.log", table.concat(lines))
		say(n .. " renames of " .. kind .. " " .. target .. " written in one frame" .. (withCb and ", each waiting for its answer" or ""))
		G.waits[#G.waits + 1] = { at = G.frames + 600, fn = function()
			local nm = api.engine.getComponent(target, api.type.ComponentType.NAME)
			say("name now: " .. tostring(nm and nm.name) .. (withCb and (", answers " .. answered .. " of " .. n .. " (" .. applied .. " applied)") or ""))
			autoFinish()
		end }
	end)
	if not ok then say("error " .. tostring(err)); autoFinish() end
end

-- (0.9.12, #638 #641) A game script's construction build (MPFEVER_SCENARIO=gscon): MPFEVER_GSCON_N (2) copies of a construction of
-- the savegame (MPFEVER_GSCON_FILE; a depot by default, else a farm) next to it (MPFEVER_GSCON_STEP metres apart, 150), each written as a mod's game script sends a build: a
-- makeWorldBuildProposalCmd in the game's own form (streetProposal, constructionsToAdd) with a "gsmod-" token, as Real Track
-- Cant's devers_render.con pieces. Every game applies the action; the engine's second application of it must be taken for the
-- same build (C.buildSig, MPFEVER_SIGRAW): mod.log "the same as the action just applied here ... not shipped" and ONE construction
-- at each place on every game. With MPFEVER_SIGRAW=0 each game ships it again ("capture: build ... differs from the action(s)
-- applied at this time (0/0/0/0/0/0/0/0/0/0)", "native build shipped"), the others build it a second time or, having built
-- since, leave it out and the host's game reloads. With MPFEVER_TOGETHER=1 both games send at once, as two players' mods do.
H.gscon = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	local function say(t) log("AUTOTEST gscon " .. t); AUTO.results[#AUTO.results + 1] = t end
	local ok, err = pcall(function()
		-- (first run, 2026-12-23 07:12: the farm's copies went the game scripts' way and were applied by both games at the same step
		-- ("action Host:1 ... -> OK", "taken as a replay"), but the engine made NO second application of them, so C.buildSig's
		-- comparison never ran; and a farm fills its own fields, otherwise per game (conParams apart), the client's second one built
		-- on neither game. A depot first, the farm only when the savegame has no depot; the last line now says, from this game's
		-- own mod.log, whether the engine applied the builds a second time and what became of it)
		local n = tonumber(os.getenv("MPFEVER_GSCON_N") or "2") or 2
		local CT = api.type.ComponentType
		local src, file = {}, nil
		local wanted = os.getenv("MPFEVER_GSCON_FILE")
		for _, f in ipairs(wanted and { wanted } or { "depots/", "depot", "industries/farm/farm.con" }) do
			for _, e in ipairs(R.entitiesWith("CONSTRUCTION")) do
				local c = api.engine.getComponent(e, CT.CONSTRUCTION)
				if c and tostring(c.fileName):find(f, 1, true) then src[#src + 1] = { e = e, c = c } end
			end
			if #src > 0 then file = f; break end
		end
		table.sort(src, function(a, b) return a.e < b.e end)
		if #src == 0 then say("no " .. tostring(wanted or "depot or farm") .. " on this map"); return autoFinish() end
		-- (this game's mod.log from here on, for the last line)
		local logAt = 0
		pcall(function() local fh = io.open(C.DIR .. BS .. "mod.log", "rb"); if fh then logAt = fh:seek("end") or 0; fh:close() end end)
		local function logCounts()
			local txt = ""
			pcall(function() local fh = io.open(C.DIR .. BS .. "mod.log", "rb"); if fh then fh:seek("set", logAt); txt = fh:read("*a") or ""; fh:close() end end)
			local function count(pat) local c = 0; for _ in txt:gmatch(pat) do c = c + 1 end; return c end
			return { applied = count("makeWorldBuildProposalCmd at t=%d+ %-> OK"), replay = count("taken as a replay"),
				same = count("the same as the action just applied here"), differs = count("differs from the action%(s%) applied at this time"),
				shipped = count("native build shipped"), late = count("LATE native build") }
		end
		-- (the host's copies east of the first one, the client's west of the last: never the same place)
		local s = C.ROLE == "host" and src[1] or src[#src]
		local sign = C.ROLE == "host" and 1 or -1
		local places = {}
		local function countAt(x, y)
			local c = 0
			for _, e in ipairs(R.entitiesWith("CONSTRUCTION")) do
				local cc = api.engine.getComponent(e, CT.CONSTRUCTION)
				if cc and tostring(cc.fileName):find(file, 1, true) then
					local m = R.matPos(cc.transf)
					if math.abs(m.x - x) + math.abs(m.y - y) < 5 then c = c + 1 end
				end
			end
			return c
		end
		local k = 0
		local step
		step = function()
			k = k + 1
			if k > n then
				G.waits[#G.waits + 1] = { at = G.frames + 600, fn = function()
					local parts, bad = {}, 0
					for i, pl in ipairs(places) do
						local c = countAt(pl[1], pl[2])
						if c ~= 1 then bad = bad + 1 end
						parts[#parts + 1] = string.format("place %d (%.0f,%.0f): %d", i, pl[1], pl[2], c)
					end
					say("constructions at the places: " .. table.concat(parts, ", ") .. (bad == 0 and " (one each: OK)" or " (NOT one each: " .. bad .. ")"))
					local c = logCounts()
					local second = c.same + c.differs
					say("this game's log: " .. c.applied .. " script build(s) applied, " .. c.replay .. " taken as a replay; the engine's second application: "
						.. second .. " (" .. c.same .. " recognised and not shipped, " .. c.differs .. " not recognised), " .. c.shipped
						.. " build(s) shipped again as this game's own, " .. c.late .. " late copy(ies)"
						.. (second == 0 and ": NO second application of these builds, C.buildSig's comparison did not run (nothing proven; try another MPFEVER_GSCON_FILE)"
							or ((c.differs == 0 and c.shipped == 0) and ": recognised, OK" or ": SHIPPED AGAIN")))
					autoFinish()
				end }
				return
			end
			local sp = C.newOf("SimpleProposal")
			local ce = C.newOf("ConstructionEntity")
			ce.fileName = s.c.fileName
			local params = C.plain(C.marshal(s.c.params))
			params.seed = 7000 + k
			if tostring(s.c.fileName):find("farm", 1, true) then params.modules = nil end
			ce.params = params
			local t = C.plain(C.marshal(s.c.transf))
			local far = tostring(s.c.fileName):find("farm", 1, true) and 700 or (tonumber(os.getenv("MPFEVER_GSCON_STEP") or "150") or 150)
			-- (2026-12-23 08:12 run: C.plain alone gives back the component's own matrix (a userdata, not a table), so writing
			-- the new place into it MOVED THE SOURCE construction in this game's state only: "place 2: 2", conParams and
			-- constructions apart for good on both games, with or without the engine's second application. A copy through
			-- C.marshal is this script's own, here and in farmnew / the station probes)
			t[13], t[14] = t[13] + sign * far * k, t[14] + sign * far / 2
			ce.transf = t
			ce.playerEntity = api.engine.util.getPlayer()
			sp.constructionsToAdd = { ce }
			places[#places + 1] = { t[13], t[14] }
			AUTO.points[#AUTO.points + 1] = { x = t[13], y = t[14], z = t[15] or 0 }
			C.appendFile(C.DIR .. BS .. "ui.log", C.line("act_req", { tok = "gsmod-auto-" .. C.ROLE, id = 7000 + k, fn = "makeWorldBuildProposalCmd",
				args = { n = 4, [1] = C.marshal(sp), [3] = true, [4] = true } }))
			say("build " .. k .. " of " .. n .. " written as a game script's (" .. tostring(s.c.fileName):match("[^/]*$") .. string.format(" at %.0f,%.0f)", t[13], t[14]))
			G.waits[#G.waits + 1] = { at = G.frames + 180, fn = step }
		end
		step()
	end)
	if not ok then say("error " .. tostring(err)); autoFinish() end
end

-- (0.9.14, #665 #674 #675) A mod's street build with new nodes (MPFEVER_SCENARIO=modstreet): MPFEVER_MODSTREET_N (2) times, two
-- street segments from a dead end of the savegame over two new nodes, written as a mod's game script sends a build: a
-- makeWorldBuildProposalCmd in the game's own form (streetProposal) with a "gsmod-" token, numbered as the mods number theirs,
-- without overlap. As Parallel Tracks (#674): the nodes -1001 and -1002, the segments -1 and -2, the player's own, the player's
-- context with the terrain aligned, playerInitiated true. MPFEVER_MODSTREET_NUM=track: its track of #674 beside the network,
-- three new nodes. MPFEVER_MODSTREET_NUM=ot, as Organic Towns (#665, with its node configurations): the segments -2 and
-- -1 first, the nodes -3 and -4 after, nobody's, a context with player -1, playerInitiated false. The form is first given to this
-- game's own factory, as the mod does before it sends (refused there: the scenario's form is wrong, nothing is shipped, nothing
-- is proven). What it must show:
--   - as it is: each game says "rebuilt as 'full/raw'" for each build, the street is built on every game with the same nodes and
--     segments (the last line: "2 of 2 built"), NO "Assertion" line (pr.second, street_util::CreateShapes) in any game's
--     stdout.txt, the games stay in sync (seen on 2026-12-29 with both numberings);
--   - MPFEVER_GSRAWFIRST=0: "refused on every game: a script's build that adds nodes (2)", no street on any game, no "Assertion";
--   - MPFEVER_GSNORENUM=0 (as before; test games only: it raises the assertions on purpose and can end the game): three
--     "pr.second" lines per build in each game's stdout.txt, "rebuilt as 'bare' after 3 refused form(s)", no street.
-- With MPFEVER_TOGETHER=1 both games send at once, as two players' mods do (each game's log then counts both games' builds).
H.modstreet = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	local function say(t) log("AUTOTEST modstreet " .. t); AUTO.results[#AUTO.results + 1] = t end
	local ok, err = pcall(function()
		local n = tonumber(os.getenv("MPFEVER_MODSTREET_N") or "2") or 2
		local ot = os.getenv("MPFEVER_MODSTREET_NUM") == "ot"
		local track = os.getenv("MPFEVER_MODSTREET_NUM") == "track"
		local ends, edgeOf = deadEnds()
		if #ends == 0 then say("no dead end on this map"); return autoFinish() end
		-- (every node's place, once: a dead end is taken only with nothing of the network where its two new nodes go)
		local all = {}
		for _, e in ipairs(R.allNodes()) do local q = nodePosition(e); if q then all[#all + 1] = q end end
		local function free(q)
			for _, o in ipairs(all) do
				local dx, dy = o.x - q.x, o.y - q.y
				if dx * dx + dy * dy < 30 * 30 then return false end
			end
			return true
		end
		-- (this game's mod.log from here on, for the last line)
		local logAt = 0
		pcall(function() local fh = C.IO.open(C.DIR .. BS .. "mod.log", "rb"); if fh then logAt = fh:seek("end") or 0; fh:close() end end)
		local function logCounts()
			local txt = ""
			pcall(function() local fh = C.IO.open(C.DIR .. BS .. "mod.log", "rb"); if fh then fh:seek("set", logAt); txt = fh:read("*a") or ""; fh:close() end end)
			local function count(pat) local c = 0; for _ in txt:gmatch(pat) do c = c + 1 end; return c end
			return { refused = count("refused on every game: a script's build that adds nodes"), raw = count("rebuilt as 'full/raw'"),
				bare = count("rebuilt as 'bare'"), lost = count("BUILD NOT REPLAYABLE") }
		end
		-- (the game scripts' hook of this state, when it is there: the builds go with its token and their answers come back to
		-- the callbacks below, as a mod's; else a token of the scenario's own, without answers)
		local h = package.loaded["mpfever_gs_hook"]
		local withCb = type(h) == "table" and type(h.tok) == "string" and type(h.pending) == "table"
		local answered, applied = 0, 0
		local places = {}
		-- (the host's dead ends from the start of the list, the client's further on: never the same place)
		local candidate = (p.offset or 0) + (C.ROLE == "host" and 0 or 7)
		local k = 0
		local step
		step = function()
			k = k + 1
			if k > n then
				G.waits[#G.waits + 1] = { at = G.frames + 600, fn = function()
					-- (a node within 2 m of each place, whatever its height: the terrain may have been aligned)
					local now = {}
					for _, e in ipairs(R.allNodes()) do local q = nodePosition(e); if q then now[#now + 1] = q end end
					local function nodeAt(q)
						for _, o in ipairs(now) do
							local dx, dy = o.x - q.x, o.y - q.y
							if dx * dx + dy * dy < 4 then return true end
						end
						return false
					end
					local built = 0
					for _, pl in ipairs(places) do
						if nodeAt(pl.a) and nodeAt(pl.b) then built = built + 1 end
					end
					local c = logCounts()
					local mode, good = "as it is: the mod's own form", built == #places and c.raw >= #places and c.bare == 0
					if os.getenv("MPFEVER_GSNORENUM") == "0" then
						mode, good = "MPFEVER_GSNORENUM=0: the ten forms of before", c.bare >= #places
					elseif os.getenv("MPFEVER_GSRAWFIRST") == "0" then
						mode, good = "MPFEVER_GSRAWFIRST=0: refused before any form is made", built == 0 and c.refused >= #places and c.bare == 0 and c.raw == 0
					end
					say(built .. " of " .. #places .. " built (both new nodes here); this game's log: " .. c.refused .. " refused before any form, " .. c.raw
						.. " rebuilt as 'full/raw', " .. c.bare .. " as 'bare', " .. c.lost .. " not replayable"
						.. (withCb and ("; answers " .. answered .. " of " .. #places .. " (" .. applied .. " said built)") or "")
						.. " (" .. mode .. ": " .. ((#places > 0 and good) and "OK" or "NOT AS EXPECTED") .. "; look for \"Assertion\" in each game's stdout.txt)")
					autoFinish()
				end }
				return
			end
			-- the next dead end with room for two new nodes, 40 m and 80 m straight on
			local nd, info, pn, a, b = nil, nil, nil, nil, nil
			for _ = 1, #ends do
				candidate = candidate + 1
				local e = ends[(candidate * 37) % #ends + 1]
				local i2 = edgeOf[e]
				local q, qo = nodePosition(e), i2 and nodePosition(i2.other) or nil
				if q and qo then
					local dx, dy = q.x - qo.x, q.y - qo.y
					local len = math.sqrt(dx * dx + dy * dy)
					if len >= 1 then
						dx, dy = dx / len, dy / len
						local qa = { x = q.x + dx * 40, y = q.y + dy * 40 }
						qa.z = groundZ(qa.x, qa.y, q.z)
						local qb = { x = qa.x + dx * 40, y = qa.y + dy * 40 }
						qb.z = groundZ(qb.x, qb.y, qa.z)
						if free(qa) and free(qb) then nd, info, pn, a, b = e, i2, q, qa, qb; break end
					end
				end
			end
			if not nd then say("build " .. k .. ": no dead end with room for two new nodes"); return step() end
			all[#all + 1] = a
			all[#all + 1] = b
			local idS1, idS2, idA, idB = -1, -2, -1001, -1002
			-- (its segments out of the list's order, as in three builds out of four)
			if ot then idS1, idS2, idA, idB = -2, -1, -3, -4 end
			local function node(id, at)
				local ne = api.type.NodeAndEntity.new()
				ne.entity = id
				local bn = ne.comp
				bn.position = vec(at)
				ne.comp = bn
				return ne
			end
			local TRACK = "::/infrastructure/track/simple/simple.street"
			local template = track and (TRACK .. "_template") or info.c.roadTemplate
			local lanes = C.templateLanes(template)
			if not lanes then error("no template lanes for " .. tostring(template)) end
			local function seg(id, n0, n1, q0, q1)
				local e = api.type.SegmentAndEntity.new()
				e.entity = id
				e.type = track and 1 or 0
				local c = e.comp
				c.node0 = n0
				c.node1 = n1
				local t = { x = q1.x - q0.x, y = q1.y - q0.y, z = q1.z - q0.z }
				c.tangent0 = vec(t)
				c.tangent1 = vec(t)
				c.type = 0
				c.typeIndex = -1
				-- (the lanes and both ends' places, as the mods' builds of the reports hold them: without the lanes the factory raises
				-- an "Unknown exception" and nothing is shipped, run of 2026-12-29)
				c.laneConfigs = lanes
				c.position0 = vec(q0)
				c.position1 = vec(q1)
				c.roadTemplate = template
				c.roadStyle = track and TRACK or info.c.roadStyle
				c.roadType = track and 0 or info.c.roadType
				if track then c.distance = 5 end
				e.comp = c
				local se = api.type.BaseEdgeStreet.new()
				se.precedenceNode0 = 2
				se.precedenceNode1 = 2
				e.streetEdge = se
				if not ot then
					local po = C.newOf("PlayerOwned")
					po.player = api.engine.util.getPlayer()
					e.playerOwned = po
				end
				return e
			end
			local sp = api.type.SimpleProposal.new()
			local ssp = sp.streetProposal
			if track then
				-- (Parallel Tracks' build of #674: a track of its own beside the network, three new nodes and no old one)
				local dx, dy = (b.x - a.x) / 40, (b.y - a.y) / 40
				local m = { x = a.x + dx * 20, y = a.y + dy * 20 }
				m.z = (a.z + b.z) / 2
				ssp.nodesToAdd = { node(-1003, b), node(-1001, a), node(-1002, m) }
				ssp.edgesToAdd = { seg(idS1, -1001, -1002, a, m), seg(idS2, -1002, -1003, m, b) }
			else
				ssp.nodesToAdd = { node(idA, a), node(idB, b) }
				ssp.edgesToAdd = { seg(idS1, nd, idA, pn, a), seg(idS2, idA, idB, a, b) }
			end
			-- (Organic Towns' builds, 377 of the 408 kept builds with new nodes: a configuration for each new node and for the
			-- old one the street leaves from, whose own is taken away. The lanes 1 and 2 meet as in theirs, on a street of 4 lanes)
			if ot then
				local four = #lanes == 4
				local function cfg(entity, s0, s1, walk)
					local lc = {}
					if four and s1 then
						lc[1] = { segment0 = s0, lane0 = 1, segment1 = s1, lane1 = 2, withRoad = true }
						lc[2] = { segment0 = s1, lane0 = 1, segment1 = s0, lane1 = 2, withRoad = true }
					end
					return { entity = entity, comp = { laneConnections = lc, crosswalks = walk and { walk } or {}, trafficLightPreference = 2 } }
				end
				local okN, had = pcall(function() return api.engine.getComponent(nd, api.type.ComponentType.BASE_NODE_CONFIG) end)
				if okN and had then ssp.nodeConfigsToRemove = { nd } end
				ssp.nodeConfigsToAdd = C.nodeConfigs({ cfg(nd, info.e, idS1, info.e), cfg(idA, idS1, idS2), cfg(idB, idS2, nil) })
				say("build " .. k .. ": 3 node configurations (" .. (four and "lanes joined" or (#lanes .. " lanes: none joined")) .. "), the old node's own " .. ((okN and had) and "taken away" or "none"))
			end
			sp.streetProposal = ssp
			local ctx = nil
			if ot then
				ctx = api.type.Context.new()
				ctx.player = -1
				ctx.checkTerrainAlignment = true
				ctx.gatherBuildings = true
				ctx.gatherFields = true
			else
				ctx = playerContext()
				ctx.checkTerrainAlignment = true
			end
			-- (the mod's own factory call, on its own game, with its own numbers)
			local okF, made = pcall(function() return api.cmd.makeWorldBuildProposalCmd(sp, ctx, false, not ot) end)
			if not okF or not made then
				say("build " .. k .. " from dead end " .. nd .. ": this game's factory refuses the scenario's own form (" .. shortErr(made) .. "): not shipped, nothing proven")
				G.waits[#G.waits + 1] = { at = G.frames + 30, fn = step }
				return
			end
			local margs = { n = 4, [1] = C.marshal(sp), [2] = C.marshal(ctx), [3] = false, [4] = not ot }
			pcall(R.translateOut, "makeWorldBuildProposalCmd", margs, G.rev or {})
			local tok, id = "gsmod-auto-" .. C.ROLE, 7100 + k
			if withCb then
				tok = h.tok
				h.seq = (h.seq or 0) + 1
				id = h.seq
				h.pending[id] = { cb = function(_, success) answered = answered + 1; if success then applied = applied + 1 end end, at = os.clock(), name = "makeWorldBuildProposalCmd" }
			end
			places[#places + 1] = { a = a, b = b }
			AUTO.points[#AUTO.points + 1] = a
			C.appendFile(C.DIR .. BS .. "ui.log", C.line("act_req", { tok = tok, id = id, fn = "makeWorldBuildProposalCmd", args = margs }))
			say("build " .. k .. " of " .. n .. " written as a game script's: 2 segments (" .. idS1 .. ", " .. idS2 .. ") and 2 new nodes (" .. idA .. ", " .. idB
				.. ") from dead end " .. nd .. string.format(" to %.0f,%.0f", b.x, b.y) .. (withCb and ", its answer waited for" or ""))
			G.waits[#G.waits + 1] = { at = G.frames + 180, fn = step }
		end
		step()
	end)
	if not ok then say("error " .. tostring(err)); autoFinish() end
end

-- (0.9.18, #712) A demolished stop still in a line (MPFEVER_SCENARIO=deadstop): a street stop of a line of the savegame is given a
-- second line (a copy), demolished, taken out of the first line, and watched: how long its station group lives, and what the
-- second line still holds. The game's line window asks for the carriers of each stop's group (getCarriers) and stops when the
-- group is gone. Then an order for the second line that still names the stop (R.dropDeadStops). MPFEVER_DEADSTOP_CALL=1: the
-- interface asks for the carriers too once the group is gone (with MPFEVER_LINEGUARD=0: the game stops there, #712).
H.deadstop = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	local function say(t) log("AUTOTEST deadstop: " .. t); AUTO.results[#AUTO.results + 1] = "deadstop: " .. t end
	local function lineC(l) return api.engine.entityExists(l) and api.engine.getComponent(l, api.type.ComponentType.LINE) or nil end
	local ok, err = pcall(function()
		-- a stop of a line, alone in its group, on a street segment that is no construction's
		local pick = nil
		for _, l in ipairs(R.entitiesWith("LINE")) do
			local lc = not pick and lineC(l) or nil
			for i = 1, lc and #lc.stops or 0 do
				local sg = lc.stops[i].stationGroup
				local sc = api.engine.getComponent(sg, api.type.ComponentType.STATION_GROUP)
				if sc and #sc.stations == 1 and #lc.stops >= 3 then
					local st = sc.stations[1]
					local oke, e = pcall(function() return api.engine.system.streetSystem.getEdgeForEdgeObject(st) end)
					if oke and type(e) == "number" and e >= 0 and api.engine.getComponent(e, api.type.ComponentType.BASE_EDGE_STREET) then
						pick = { line = l, sg = sg, st = st, e = e, i = i }
						break
					end
				end
			end
		end
		if not pick then say("no line with a street stop of its own in this savegame"); return autoFinish() end
		local known = {}
		for _, l in ipairs(R.entitiesWith("LINE")) do known[l] = true end
		local function holders()
			local out, txt = {}, {}
			for _, l in ipairs(R.entitiesWith("LINE")) do
				local lc = lineC(l)
				for k = 1, lc and #lc.stops or 0 do
					if lc.stops[k].stationGroup == pick.sg then out[#out + 1] = l; txt[#txt + 1] = l .. "[" .. k .. "] station " .. tostring(lc.stops[k].station); break end
				end
			end
			return out, table.concat(txt, ", ")
		end
		local function groupState()
			if not api.engine.entityExists(pick.sg) then return "GONE" end
			local sc = api.engine.getComponent(pick.sg, api.type.ComponentType.STATION_GROUP)
			local pr = "?"
			if sc and #sc.stations == 0 then pcall(function() pr = tostring(api.engine.system.stationGroupSystem.getExpiryProgress(pick.sg, gameTime())) end) end
			return sc and (#sc.stations .. " station(s), expiry " .. pr) or "no group any more"
		end
		say("group " .. pick.sg .. " (stop " .. pick.st .. " on segment " .. pick.e .. ") of line " .. pick.line)
		uiRequest("makeLineCreateCmd", { n = 4, [1] = "MPF deadstop", [2] = C.marshal(api.type.Vec3f.new(0.9, 0.2, 0.1)), [3] = api.engine.util.getPlayer(),
			[4] = C.marshal(lineC(pick.line)) })
		local second, last, gone, t0, stale = nil, "", nil, nil, nil
		local function watch(untilFn, secs, nextFn)
			local start = os.clock()
			local function look()
				local _, h = holders()
				local s = groupState()
				local key = s:gsub("expiry .*", "") .. " | " .. h
				if key ~= last then last = key; say(string.format("t=%s (+%.0f s): group %s; held by %s", tostring(gameTime()), t0 and os.clock() - t0 or 0, s, h ~= "" and h or "no line")) end
				if untilFn() or os.clock() - start > secs then return nextFn(os.clock() - start <= secs) end
				G.waits[#G.waits + 1] = { at = G.frames + 10, fn = look }
			end
			look()
		end
		local function finish()
			local hs = holders()
			if gone and #hs == 0 and second and lineC(second) then
				-- the order the player's window sends a moment after: the line as it was, with the stop, and another waiting time
				local lc = stale
				lc.stops[#lc.stops].minWaitingTime = 23
				uiRequest("makeLineUpdateCmd", { n = 2, [1] = second, [2] = lc })
				G.waits[#G.waits + 1] = { at = G.frames + 240, fn = function()
					local now = lineC(second)
					say("the order that still names the stop: line of " .. #lc.stops .. " stops -> " .. #now.stops .. ", waiting time " .. tostring(now.stops[#now.stops].minWaitingTime)
						.. (now.stops[#now.stops].minWaitingTime == 23 and " (APPLIED)" or " (NOT applied)"))
				end }
			end
			if gone and os.getenv("MPFEVER_DEADSTOP_CALL") == "1" then
				-- (the interface's half reads this file and asks, see U.deadStopTest)
				local f = C.IO.open(C.DIR .. BS .. "deadstop.txt", "wb")
				if f then f:write(tostring(pick.sg)); f:close() end
			end
			G.waits[#G.waits + 1] = { at = G.frames + 900, fn = function() say("done"); autoFinish() end }
		end
		-- (its number may already be another thing's: seen on Test Leawood)
		local function isGone() gone = not (api.engine.entityExists(pick.sg) and api.engine.getComponent(pick.sg, api.type.ComponentType.STATION_GROUP)); return gone end
		watch(function()
			for _, l in ipairs(R.entitiesWith("LINE")) do if not known[l] then second = l end end
			return second ~= nil
		end, 20, function()
			if not second then say("the second line was not made"); return autoFinish() end
			-- the stop taken away from its segment, as the bulldozer does (the segment's copy without it)
			local c = api.engine.getComponent(pick.e, api.type.ComponentType.BASE_EDGE)
			local sp = api.type.SimpleProposal.new()
			local ssp = sp.streetProposal
			local e = api.type.SegmentAndEntity.new()
			e.entity = -1
			e.type = 0
			local cc = e.comp
			cc.node0 = c.node0; cc.node1 = c.node1
			cc.tangent0 = vec(c.tangent0); cc.tangent1 = vec(c.tangent1)
			cc.position0, cc.position1 = G.autoSegEnds(c)
			cc.type = c.type; cc.typeIndex = c.typeIndex
			cc.roadTemplate = c.roadTemplate; cc.roadStyle = c.roadStyle; cc.roadType = c.roadType
			cc.laneConfigs = c.laneConfigs
			C.keepSegmentLook(cc, c)
			local keep = {}
			for k = 1, #c.objects do if c.objects[k][1] ~= pick.st then keep[#keep + 1] = { c.objects[k][1], c.objects[k][2] } end end
			cc.objects = keep
			e.comp = cc
			local se = e.streetEdge; se.precedenceNode0 = 2; se.precedenceNode1 = 2; e.streetEdge = se
			local owner = R.ownerOf(pick.e)
			if type(owner) == "number" and owner >= 0 then pcall(function() local po = C.newOf("PlayerOwned"); po.player = owner; e.playerOwned = po end) end
			ssp.edgesToRemove = { pick.e }
			ssp.edgesToAdd = { e }
			ssp.edgeObjectsToRemove = { pick.st }
			local ncr = {}
			for _, nd in ipairs({ c.node0, c.node1 }) do
				local okn, nc = pcall(function() return api.engine.getComponent(nd, api.type.ComponentType.BASE_NODE_CONFIG) end)
				if okn and nc then ncr[#ncr + 1] = nd end
			end
			if #ncr > 0 then ssp.nodeConfigsToRemove = ncr end
			sp.streetProposal = ssp
			local ctx = playerContext()
			local function make(q) return api.cmd.makeWorldBuildProposalCmd(q, ctx, false, true) end
			local cmd = nil
			if #ncr > 0 then cmd = C.stopWithNodeConfigs(sp, ssp, ncr, pick.e, make) end
			deferredSend(cmd or make(sp), function(res, success)
				local why = ""
				if not success then pcall(function() why = C.ser(C.marshal(res.resultProposalData.errorState.messages)) end) end
				say("the stop is " .. (success and "demolished" or ("NOT demolished: " .. why)))
				if not success then return autoFinish() end
				t0 = os.clock()
				watch(isGone, 15, function()
					local hs = holders()
					for _, l in ipairs(hs) do
						if l == second then
							stale = C.marshal(lineC(l))
						else
							local lc = C.marshal(lineC(l))
							local stops = {}
							for k = 1, #lc.stops do if lc.stops[k].stationGroup ~= pick.sg then stops[#stops + 1] = lc.stops[k] end end
							lc.stops = stops
							uiRequest("makeLineUpdateCmd", { n = 2, [1] = l, [2] = lc })
							say("taken out of line " .. l)
						end
					end
					watch(isGone, tonumber(os.getenv("MPFEVER_DEADSTOP_SECONDS") or "") or 180, finish)
				end)
			end)
		end)
	end)
	if not ok then say("error " .. tostring(err)); autoFinish() end
end

-- (0.9.19, #719) A stop sent while its group is empty, applied once the group has a station (MPFEVER_SCENARIO=emptystop): a street
-- stop of a line is demolished (the game writes station -1, terminal -1 in the lines that hold it), built again at the same place
-- (it takes the empty group over), then a line is created, and changed, with the stop as it was while the group was empty. The game
-- stops there without R.fillEmptyStops ("Some stop has not empty stations and no terminal index"). MPFEVER_EMPTYSTOP_FULL=1: first
-- the other way round, a line whose stop names a station, applied while the group is empty. MPFEVER_EMPTYSTOP_NOLINE=1: the stop
-- demolished and built again, no line made.
H.emptystop = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	local function say(t) log("AUTOTEST emptystop: " .. t); AUTO.results[#AUTO.results + 1] = "emptystop: " .. t end
	local CT = api.type.ComponentType
	local function lineC(l) return api.engine.entityExists(l) and api.engine.getComponent(l, CT.LINE) or nil end
	local ok, err = pcall(function()
		local pick = nil
		for _, l in ipairs(R.entitiesWith("LINE")) do
			local lc = not pick and lineC(l) or nil
			for i = 1, lc and #lc.stops or 0 do
				local sg = lc.stops[i].stationGroup
				local sc = api.engine.getComponent(sg, CT.STATION_GROUP)
				if sc and #sc.stations == 1 and #lc.stops >= 2 then
					local st = sc.stations[1]
					local oke, e = pcall(function() return api.engine.system.streetSystem.getEdgeForEdgeObject(st) end)
					if oke and type(e) == "number" and e >= 0 and api.engine.getComponent(e, CT.BASE_EDGE_STREET) then
						pick = { line = l, sg = sg, st = st, e = e, i = i }
						break
					end
				end
			end
		end
		if not pick then say("no line with a street stop of its own in this savegame"); return autoFinish() end
		local function stopOf(l)
			local lc = lineC(l)
			for k = 1, lc and #lc.stops or 0 do
				if lc.stops[k].stationGroup == pick.sg then return "station " .. tostring(lc.stops[k].station) .. ", terminal " .. tostring(lc.stops[k].terminal), lc.stops[k] end
			end
			return lc and "the stop is not in it" or "no line"
		end
		local function stations()
			local sc = api.engine.entityExists(pick.sg) and api.engine.getComponent(pick.sg, CT.STATION_GROUP) or nil
			return sc and #sc.stations or -1
		end
		local function waitFor(untilFn, secs, nextFn)
			local start = os.clock()
			local function look()
				if untilFn() or os.clock() - start > secs then return nextFn(os.clock() - start <= secs) end
				G.waits[#G.waits + 1] = { at = G.frames + 5, fn = look }
			end
			look()
		end
		local b0 = api.engine.getComponent(pick.e, CT.BASE_EDGE)
		local n0, n1, side = b0.node0, b0.node1, 1
		for k = 1, #b0.objects do if b0.objects[k][1] == pick.st then side = b0.objects[k][2] end end
		-- the segment's copy without the stop, or with a new one
		local function build(e0, add, done)
			local c = api.engine.getComponent(e0, CT.BASE_EDGE)
			local sp = api.type.SimpleProposal.new()
			local ssp = sp.streetProposal
			local e = api.type.SegmentAndEntity.new()
			e.entity = -1
			e.type = 0
			local cc = e.comp
			cc.node0 = c.node0; cc.node1 = c.node1
			cc.tangent0 = vec(c.tangent0); cc.tangent1 = vec(c.tangent1)
			cc.position0, cc.position1 = G.autoSegEnds(c)
			cc.type = c.type; cc.typeIndex = c.typeIndex
			cc.roadTemplate = c.roadTemplate; cc.roadStyle = c.roadStyle; cc.roadType = c.roadType
			cc.laneConfigs = c.laneConfigs
			C.keepSegmentLook(cc, c)
			local keep = {}
			for k = 1, #c.objects do if c.objects[k][1] ~= pick.st then keep[#keep + 1] = { c.objects[k][1], c.objects[k][2] } end end
			if add then
				keep[#keep + 1] = { -400000000, side }
				local eo = api.type.SimpleStreetProposal.EdgeObject.new()
				eo.edgeEntity = -1
				eo.param = 0.5
				eo.oneWay = false
				eo.left = side == 2
				eo.model = K.STOP_MODEL
				eo.playerEntity = api.engine.util.getPlayer()
				eo.name = "MPF emptystop"
				ssp.edgeObjectsToAdd = { eo }
			else
				ssp.edgeObjectsToRemove = { pick.st }
			end
			cc.objects = keep
			e.comp = cc
			local se = e.streetEdge; se.precedenceNode0 = 2; se.precedenceNode1 = 2; e.streetEdge = se
			local owner = R.ownerOf(e0)
			if type(owner) == "number" and owner >= 0 then pcall(function() local po = C.newOf("PlayerOwned"); po.player = owner; e.playerOwned = po end) end
			ssp.edgesToRemove = { e0 }
			ssp.edgesToAdd = { e }
			local ncr = {}
			for _, nd in ipairs({ c.node0, c.node1 }) do
				local okn, nc = pcall(function() return api.engine.getComponent(nd, CT.BASE_NODE_CONFIG) end)
				if okn and nc then ncr[#ncr + 1] = nd end
			end
			if #ncr > 0 then ssp.nodeConfigsToRemove = ncr end
			sp.streetProposal = ssp
			local ctx = playerContext()
			local function make(q) return api.cmd.makeWorldBuildProposalCmd(q, ctx, false, true) end
			local cmd = nil
			if #ncr > 0 then cmd = C.stopWithNodeConfigs(sp, ssp, ncr, e0, make) end
			deferredSend(cmd or make(sp), function(res, success)
				if not success then
					local why = ""
					pcall(function() why = C.ser(C.marshal(res.resultProposalData.errorState.messages)) end)
					say((add and "the new stop is NOT built: " or "the stop is NOT demolished: ") .. why)
					return autoFinish()
				end
				done()
			end)
		end
		-- a line created with the given content: its number, once it is there
		local function create(name, data, nextFn)
			local known = {}
			for _, l in ipairs(R.entitiesWith("LINE")) do known[l] = true end
			uiRequest("makeLineCreateCmd", { n = 4, [1] = name, [2] = C.marshal(api.type.Vec3f.new(0.9, 0.2, 0.1)), [3] = api.engine.util.getPlayer(), [4] = data })
			local got = nil
			waitFor(function()
				for _, l in ipairs(R.entitiesWith("LINE")) do if not known[l] then got = l end end
				return got ~= nil
			end, 20, function() nextFn(got) end)
		end
		local full = C.marshal(lineC(pick.line))
		say("group " .. pick.sg .. " (stop " .. pick.st .. " on segment " .. pick.e .. ", side " .. side .. ") of line " .. pick.line .. ": " .. stopOf(pick.line))
		local function rebuild()
			local e1 = nil
			for _, x in ipairs(R.allEdges()) do
				local c = api.engine.getComponent(x, CT.BASE_EDGE)
				if c and c.type == 0 and ((c.node0 == n0 and c.node1 == n1) or (c.node0 == n1 and c.node1 == n0)) then e1 = x end
			end
			if not e1 then say("the segment is not found again"); return autoFinish() end
			local empty = C.marshal(lineC(pick.line))
			say("t=" .. tostring(gameTime()) .. ": group of " .. stations() .. " station(s), the line: " .. stopOf(pick.line))
			build(e1, true, function()
				waitFor(function() return stations() > 0 end, 10, function(okW)
					say("t=" .. tostring(gameTime()) .. ": the new stop is built, group of " .. stations() .. " station(s), the line: " .. stopOf(pick.line))
					if not okW then say("the new stop did not take the group over: nothing to try"); return autoFinish() end
					-- (the control: everything but the line, to tell what the line brings from what the rebuilt stop does)
					if os.getenv("MPFEVER_EMPTYSTOP_NOLINE") == "1" then
						G.waits[#G.waits + 1] = { at = G.frames + 300, fn = function() say("done, without a line"); autoFinish() end }
						return
					end
					create("MPF emptystop", empty, function(l)
						if not l then say("the line is NOT created"); return autoFinish() end
						say("the line sent while the group was empty is created (" .. l .. "): " .. stopOf(l))
						local again = C.copy(empty)
						again.stops[#again.stops].minWaitingTime = 23
						uiRequest("makeLineUpdateCmd", { n = 2, [1] = l, [2] = again })
						G.waits[#G.waits + 1] = { at = G.frames + 240, fn = function()
							local lc = lineC(l)
							say("the line changed the same way: " .. stopOf(l) .. ", waiting time " .. tostring(lc and lc.stops[#lc.stops].minWaitingTime))
							say("done")
							autoFinish()
						end }
					end)
				end)
			end)
		end
		build(pick.e, false, function()
			waitFor(function() return stations() == 0 end, 10, function(okW)
				if not okW then say("the group is not empty (" .. stations() .. ")"); return autoFinish() end
				if os.getenv("MPFEVER_EMPTYSTOP_FULL") ~= "1" then return rebuild() end
				say("the other way round: a line whose stop names a station, the group being empty")
				create("MPF fullstop", full, function(l)
					say("that line: " .. (l and (l .. ", " .. stopOf(l)) or "NOT created"))
					local lc = C.copy(full)
					lc.stops[#lc.stops].minWaitingTime = 23
					uiRequest("makeLineUpdateCmd", { n = 2, [1] = pick.line, [2] = lc })
					G.waits[#G.waits + 1] = { at = G.frames + 120, fn = function()
						local now = lineC(pick.line)
						say("the line itself changed the same way: " .. stopOf(pick.line) .. ", waiting time " .. tostring(now and now.stops[#now.stops].minWaitingTime))
						rebuild()
					end }
				end)
			end)
		end)
	end)
	if not ok then say("error " .. tostring(err)); autoFinish() end
end

-- (0.9.18, #670) A mod's script replaces a piece of track that belongs to a station (MPFEVER_SCENARIO=ownseg): Advanced Station
-- Builder's signal builds did it once and the game stopped right after. A track piece of a station of the savegame is replaced by
-- its copy with a signal, sent as a mod's game script sends a build (by the game scripts' hook, G.gsHook). Then: does the station
-- still name pieces that exist, and MPFEVER_OWNSEG_DOZE=1: the station is demolished.
H.ownseg = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	local function say(t) log("AUTOTEST ownseg: " .. t); AUTO.results[#AUTO.results + 1] = "ownseg: " .. t end
	local ok, err = pcall(function()
		local E, con, best, isStation = nil, nil, 5, false
		local seen = {}
		for _, e in ipairs(R.allEdges()) do
			local okC, c = pcall(function() return api.engine.system.streetConnectorSystem.getConstructionEntityForEdge(e) end)
			if okC and type(c) == "number" and c >= 0 and not api.engine.getComponent(e, api.type.ComponentType.BASE_EDGE_STREET) then
				-- (a modular station: the piece belongs to one of its modules, the station is the construction above it)
				local okT, top = pcall(function() return api.engine.system.streetConnectorSystem.getConstructionEntityForSubconstruction(c) end)
				top = okT and type(top) == "number" and top >= 0 and top or c
				local be, cc = api.engine.getComponent(e, api.type.ComponentType.BASE_EDGE), api.engine.getComponent(top, api.type.ComponentType.CONSTRUCTION)
				local file = cc and tostring(cc.fileName) or "?"
				local a, b = nodePosition(be.node0), nodePosition(be.node1)
				local len = a and b and math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2) or 0
				local k = file .. " type " .. tostring(be.type) .. " objects " .. #be.objects
				seen[k] = (seen[k] or 0) + 1
				-- (a station first; a savegame without one: the tracks of an industry, held the same way)
				local st = file:find("stations/", 1, true) ~= nil
				if be.type == 0 and #be.objects == 0 and ((st and not isStation and len > 5) or (st == isStation and len > best)) then E, con, best, isStation = e, top, len, st end
			end
		end
		if not E then
			for k, n in pairs(seen) do say("  track pieces of " .. k .. ": " .. n) end
			say("no station with a free piece of track in this savegame")
			return autoFinish()
		end
		local function frozen()
			local cc = api.engine.entityExists(con) and api.engine.getComponent(con, api.type.ComponentType.CONSTRUCTION) or nil
			if not cc then return "the station is gone" end
			local dead = {}
			for k = 1, #cc.frozenEdges do local x = cc.frozenEdges[k]; if not (api.engine.entityExists(x) and api.engine.getComponent(x, api.type.ComponentType.BASE_EDGE)) then dead[#dead + 1] = x end end
			return #cc.frozenEdges .. " pieces, " .. #dead .. " that are no piece any more {" .. table.concat(dead, ",") .. "}"
		end
		-- would the engine demolish it? Its proposal data made, nothing built
		local function canGo()
			local okD, r = pcall(function()
				local sq = api.type.SimpleProposal.new()
				sq.constructionsToRemove = { con }
				local cx = api.type.Context.new()
				cx.player = api.engine.util.getPlayer()
				return api.engine.util.proposal.makeProposalData(sq, cx).errorState.critical == true and "refused" or "possible"
			end)
			return okD and r or ("FAILS: " .. shortErr(r))
		end
		say("before: the demolition of " .. con .. " is " .. canGo())
		say("piece " .. E .. " of station " .. con .. " (" .. tostring(api.engine.getComponent(con, api.type.ComponentType.CONSTRUCTION).fileName) .. "): " .. frozen())
		local c = api.engine.getComponent(E, api.type.ComponentType.BASE_EDGE)
		local sp = api.type.SimpleProposal.new()
		local ssp = sp.streetProposal
		local e = api.type.SegmentAndEntity.new()
		e.entity = -1
		e.type = 1
		local cc = e.comp
		cc.node0 = c.node0; cc.node1 = c.node1
		cc.tangent0 = vec(c.tangent0); cc.tangent1 = vec(c.tangent1)
		cc.position0, cc.position1 = G.autoSegEnds(c)
		cc.type = c.type; cc.typeIndex = c.typeIndex
		pcall(function() if c.distance ~= 0 then cc.distance = c.distance end end)
		cc.roadTemplate = c.roadTemplate; cc.roadStyle = c.roadStyle; cc.roadType = c.roadType
		cc.laneConfigs = c.laneConfigs
		cc.objects = { { -400000000, 2 } }
		e.comp = cc
		local se = e.streetEdge; se.precedenceNode0 = 2; se.precedenceNode1 = 2; e.streetEdge = se
		local po = C.newOf("PlayerOwned"); po.player = api.engine.util.getPlayer(); e.playerOwned = po
		local eo = api.type.SimpleStreetProposal.EdgeObject.new()
		eo.edgeEntity = -1
		eo.param = 0.5
		eo.oneWay = false
		eo.left = true
		eo.model = "infrastructure/signal/signal_path_a.con"
		eo.playerEntity = api.engine.util.getPlayer()
		eo.name = "MPF signal"
		ssp.edgesToRemove = { E }
		ssp.edgesToAdd = { e }
		ssp.edgeObjectsToAdd = { eo }
		sp.streetProposal = ssp
		local ctx = api.type.Context.new()
		ctx.checkTerrainAlignment = false
		ctx.cleanupStreetGraph = false
		ctx.gatherBuildings = false
		ctx.gatherFields = true
		ctx.player = api.engine.util.getPlayer()
		-- (the refusal of a mod's build is asked as the hook asks it, before the build is shipped)
		local why = G.gsOwnSegs and G.gsOwnSegs("makeWorldBuildProposalCmd", { sp, ctx }) or nil
		if why then
			say("REFUSED before it is shipped: " .. tostring(why) .. "; " .. frozen())
			return autoFinish()
		end
		local function after(success)
			say("the mod's build is " .. (success and "BUILT" or "refused"))
			G.waits[#G.waits + 1] = { at = G.frames + 60, fn = function()
				say("piece " .. E .. ((api.engine.entityExists(E) and api.engine.getComponent(E, api.type.ComponentType.BASE_EDGE)) and " is still there" or (api.engine.entityExists(E) and " is something else now" or " no longer exists")) .. "; the station: " .. frozen())
				say("after: the demolition of " .. con .. " is " .. canGo())
				if os.getenv("MPFEVER_OWNSEG_DOZE") ~= "1" then return autoFinish() end
				local sq = api.type.SimpleProposal.new()
				sq.constructionsToRemove = { con }
				say("the station is demolished now")
				local okW, cmdW = pcall(G.wbp, sq, nil, false, true)
				if not okW then say("the station's demolition FAILS: " .. shortErr(cmdW)); return autoFinish() end
				deferredSend(cmdW, function(_, s2)
					say("the station's demolition: " .. (s2 and "done" or "refused"))
					G.waits[#G.waits + 1] = { at = G.frames + 120, fn = autoFinish }
				end)
			end }
		end
		local margs = { n = 4, [1] = C.marshal(sp), [2] = C.marshal(ctx), [3] = false, [4] = true }
		pcall(R.translateOut, "makeWorldBuildProposalCmd", margs, G.rev or {})
		local h = package.loaded["mpfever_gs_hook"]
		if type(h) ~= "table" or type(h.tok) ~= "string" or type(h.pending) ~= "table" then say("the game scripts' hook is not there"); return autoFinish() end
		h.seq = (h.seq or 0) + 1
		h.pending[h.seq] = { cb = function(_, success) after(success) end, at = os.clock(), name = "makeWorldBuildProposalCmd" }
		C.appendFile(C.DIR .. BS .. "ui.log", C.line("act_req", { tok = h.tok, id = h.seq, fn = "makeWorldBuildProposalCmd", args = margs }))
		say("written as a game script's build")
	end)
	if not ok then say("error " .. tostring(err)); autoFinish() end
end

-- Build and demolish scenario (MPFEVER_SCENARIO=dozenew): this game lays a road and demolishes its new segments a second after
-- the engine's answer, three times, each sent like a tool's build (with MPFEVER_BUILDLEAD=1 once it leads, with the street tool
-- in hand). The game gives money back for something just built; the costs of both are logged on every game ("build stats"),
-- so the logs show whether the replaying game pays the same as the builder.
H.dozenew = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	local function say(t) log("AUTOTEST dozenew " .. t); AUTO.results[#AUTO.results + 1] = t end
	-- three roads built and demolished; a refused or failed spot makes way for another dead end (at most 12 spots)
	local i, built, startFrame = 0, 0, G.frames
	local function aim() if G.buildLead then G.buildToolSeen("streetBuilder") end end
	local nextOne
	local function edgeSet() local s = {} for _, e in ipairs(R.allEdges()) do s[e] = true end return s end
	nextOne = function()
		aim()
		if built >= 3 or i >= 12 then G.waits[#G.waits + 1] = { at = G.frames + 120, fn = autoFinish }; return end
		i = i + 1
		local n0 = i
		local okp, err = pcall(function()
			local n, info, pn, a = matrixPlace((p.offset or 0) + (p.role == "host" and 160 or 60) + n0 * 5)
			local o = { tlanes = true, template = true, roadType = true, street = true, owner = true, positions = true, sharedIds = true,
				tmpl = { roadTemplate = info.c.roadTemplate, roadStyle = info.c.roadStyle, roadType = info.c.roadType } }
			local sp = buildMatrixProposal(o, n, pn, a)
			local before = edgeSet()
			deferredSend(G.wbp(sp, playerContext(), false, true), function(res, success)
				local new = {}
				for _, e in ipairs(R.allEdges()) do if not before[e] then new[#new + 1] = e end end
				local why = ""
				if not success then pcall(function() why = " " .. C.ser(C.marshal(res.resultProposalData.errorState.messages)) end) end
				say("road " .. n0 .. ": " .. (success and "built" or ("refused" .. why)) .. ", new segments " .. table.concat(new, ","))
				if success and #new > 0 then built = built + 1 end
				if not success or #new == 0 then G.waits[#G.waits + 1] = { at = G.frames + 40, fn = nextOne }; return end
				G.waits[#G.waits + 1] = { at = G.frames + 60, fn = function()
					aim()
					local okr, P = pcall(function() return api.engine.util.proposal.makeSegmentsRemoveProposal(new) end)
					if not okr or not P then say("road " .. n0 .. ": no removal proposal " .. tostring(P)); return nextOne() end
					deferredSend(G.wbp(P, playerContext(), false, true), function(res2, success2)
						say("road " .. n0 .. ": " .. (success2 and "demolished" or "demolition refused"))
						G.waits[#G.waits + 1] = { at = G.frames + 40, fn = nextOne }
					end)
				end }
			end)
		end)
		if not okp then say("road " .. n0 .. " failed: " .. shortErr(err)); G.waits[#G.waits + 1] = { at = G.frames + 40, fn = nextOne } end
	end
	local function waitLead()
		aim()
		if not G.buildLead or G.buildLeadState() or G.frames - startFrame > 1800 then return nextOne() end
		G.waits[#G.waits + 1] = { at = G.frames + 5, fn = waitLead }
	end
	waitLead()
end

-- Refund probe (MPFEVER_SCENARIO=refundprobe): what the interface's list of refundable entities holds after a road is marked as just
-- built, and what a removal costs with that list in its Context (the tool's way) and without it (the replays' way so far)
H.refundprobe = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	local function say(t) log("AUTOTEST refundprobe " .. t); AUTO.results[#AUTO.results + 1] = t end
	local function edgeSet() local s = {} for _, e in ipairs(R.allEdges()) do s[e] = true end return s end
	local function dumpRefund(tag)
		local ok, r = pcall(function() return api.gui.construction.getRefundableEntities() end)
		say(tag .. ": getRefundableEntities " .. (ok and (type(r) .. " " .. C.dump(r):sub(1, 400)) or ("error " .. tostring(r))))
		return ok and r or nil
	end
	dumpRefund("start")
	pcall(function() local c = api.type.Context.new(); say("new Context.refundableEntities " .. type(c.refundableEntities) .. " " .. C.dump(c.refundableEntities):sub(1, 200)) end)
	local i = 0
	local nextOne
	nextOne = function()
		if i >= 6 or (p.done or 0) >= 2 then G.waits[#G.waits + 1] = { at = G.frames + 120, fn = autoFinish }; return end
		i = i + 1
		local n0 = i
		local okp, err = pcall(function()
			local n, info, pn, a = matrixPlace((p.offset or 0) + 60 + n0 * 5)
			local o = { tlanes = true, template = true, roadType = true, street = true, owner = true, positions = true, sharedIds = true,
				tmpl = { roadTemplate = info.c.roadTemplate, roadStyle = info.c.roadStyle, roadType = info.c.roadType } }
			local sp = buildMatrixProposal(o, n, pn, a)
			local before = edgeSet()
			deferredSend(G.wbp(sp, playerContext(), false, true), function(res, success)
				local new = {}
				for _, e in ipairs(R.allEdges()) do if not before[e] then new[#new + 1] = e end end
				say("road " .. n0 .. ": " .. (success and "built" or "refused") .. ", new segments " .. table.concat(new, ","))
				if not success or #new == 0 then G.waits[#G.waits + 1] = { at = G.frames + 40, fn = nextOne }; return end
				local oku, erru = pcall(function() api.gui.construction.updateRefundableEntities(res.resultEntities, res.proposal.proposal) end)
				if not oku then say("updateRefundableEntities(resultEntities, proposal.proposal) " .. shortErr(erru)) end
				dumpRefund("road " .. n0 .. " after update")
				local withRefund = (p.done or 0) == 0
				p.done = (p.done or 0) + 1
				local okl, rf = pcall(function() return C.refundList(api.gui.construction.getRefundableEntities()) end)
				say("road " .. n0 .. ": shipped form " .. (okl and C.ser(rf) or ("error " .. tostring(rf))))
				if not okl then rf = nil end
				G.waits[#G.waits + 1] = { at = G.frames + 60, fn = function()
					local okr, P = pcall(function() return api.engine.util.proposal.makeSegmentsRemoveProposal(new) end)
					if not okr or not P then say("road " .. n0 .. ": no removal proposal " .. tostring(P)); return nextOne() end
					local ctx = playerContext()
					if withRefund and rf then
						local okc, errc = pcall(function() ctx.refundableEntities = C.toRefund(rf) end)
						say("road " .. n0 .. ": Context.refundableEntities written " .. tostring(okc) .. (okc and "" or (" " .. shortErr(errc)))
							.. ", reads back " .. C.dump(ctx.refundableEntities):sub(1, 300))
					end
					deferredSend(G.wbp(P, ctx, false, true), function(res2, success2)
						local cost = "?"
						pcall(function() cost = tostring(res2.resultProposalData.costs) end)
						say("road " .. n0 .. ": " .. (success2 and "demolished" or "demolition refused") .. (withRefund and " WITH" or " without")
							.. " the refundable list, costs " .. cost)
						G.waits[#G.waits + 1] = { at = G.frames + 40, fn = nextOne }
					end)
				end }
			end)
		end)
		if not okp then say("road " .. n0 .. " failed: " .. shortErr(err)); G.waits[#G.waits + 1] = { at = G.frames + 40, fn = nextOne } end
	end
	nextOne()
end

-- (autotest notiftest: the interface does the work, see N.test in mpfever_ui.script.lua; this game answers once it had the time)
H.notiftest = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	AUTO.running = true
	AUTO.results = { "see ui_mod.log (NOTIFTEST lines)" }
	AUTO.points = {}
	G.waits[#G.waits + 1] = { at = G.frames + 180, fn = autoFinish }
end

-- Stop scenario: which proposal form can put a bus stop on an existing street segment?
local function stopForms(E)
	local c = api.engine.getComponent(E, api.type.ComponentType.BASE_EDGE)
	local function eo(edgeEntity)
		local o = api.type.SimpleStreetProposal.EdgeObject.new()
		o.edgeEntity = edgeEntity
		o.param = 0.5
		o.oneWay = false
		o.left = true
		o.model = K.STOP_MODEL
		o.playerEntity = api.engine.util.getPlayer()
		o.name = "MPF stop"
		return o
	end
	local function copySeg(id, withPos)
		local e = api.type.SegmentAndEntity.new()
		e.entity = id
		e.type = 0
		local cc = e.comp
		cc.node0 = c.node0; cc.node1 = c.node1
		cc.tangent0 = vec(c.tangent0); cc.tangent1 = vec(c.tangent1)
		if withPos then cc.position0 = vec(c.position0); cc.position1 = vec(c.position1) end
		cc.type = 0; cc.typeIndex = -1
		cc.roadTemplate = c.roadTemplate; cc.roadStyle = c.roadStyle; cc.roadType = c.roadType
		cc.laneConfigs = c.laneConfigs   -- the segment's own lanes (engine objects)
		e.comp = cc
		local se = e.streetEdge; se.precedenceNode0 = 2; se.precedenceNode1 = 2; e.streetEdge = se
		return e
	end
	pcall(function()
		local function tm(l) local t = {} for i = 1, #l do t[#t + 1] = C.ser(C.marshal(l[i].transportModes)) end return table.concat(t, " ") end
		log("STOPS lanes segment: " .. tm(c.laneConfigs))
		log("STOPS lanes template: " .. tm(C.templateLanes(c.roadTemplate)))
	end)
	local function cfgNodes()
		local list = {}
		for _, n in ipairs({ c.node0, c.node1 }) do
			local okn, nc = pcall(function() return api.engine.getComponent(n, api.type.ComponentType.BASE_NODE_CONFIG) end)
			if okn and nc then list[#list + 1] = n end
		end
		return list
	end
	return {
		{ name = "replacePosCfgObj", make = function()
			local sp = api.type.SimpleProposal.new(); local ssp = sp.streetProposal
			local sg = copySeg(-1, true)
			local sc = sg.comp; sc.objects = { { -400000000, 0 } }; sg.comp = sc
			ssp.edgesToRemove = { E }; ssp.edgesToAdd = { sg }; ssp.edgeObjectsToAdd = { eo(-1) }
			ssp.nodeConfigsToRemove = cfgNodes()
			sp.streetProposal = ssp; return sp end },
		{ name = "replaceNoPosCfg", make = function()
			local sp = api.type.SimpleProposal.new(); local ssp = sp.streetProposal
			ssp.edgesToRemove = { E }; ssp.edgesToAdd = { copySeg(-1, false) }; ssp.edgeObjectsToAdd = { eo(-1) }
			ssp.nodeConfigsToRemove = cfgNodes()
			sp.streetProposal = ssp; return sp end },
		{ name = "replaceGather", gather = true, make = function()
			local sp = api.type.SimpleProposal.new(); local ssp = sp.streetProposal
			ssp.edgesToRemove = { E }; ssp.edgesToAdd = { copySeg(-1, false) }; ssp.edgeObjectsToAdd = { eo(-1) }
			sp.streetProposal = ssp; return sp end },
		{ name = "replaceGatherNoCleanup", gather = true, nocleanup = true, make = function()
			local sp = api.type.SimpleProposal.new(); local ssp = sp.streetProposal
			ssp.edgesToRemove = { E }; ssp.edgesToAdd = { copySeg(-1, false) }; ssp.edgeObjectsToAdd = { eo(-1) }
			sp.streetProposal = ssp; return sp end },
		{ name = "replaceGatherIgnore", gather = true, ie = true, make = function()
			local sp = api.type.SimpleProposal.new(); local ssp = sp.streetProposal
			ssp.edgesToRemove = { E }; ssp.edgesToAdd = { copySeg(-1, false) }; ssp.edgeObjectsToAdd = { eo(-1) }
			sp.streetProposal = ssp; return sp end },
		{ name = "objectOnExisting", make = function()
			local sp = api.type.SimpleProposal.new(); local ssp = sp.streetProposal
			ssp.edgeObjectsToAdd = { eo(E) }; sp.streetProposal = ssp; return sp end },
		{ name = "replaceNoPos", make = function()
			local sp = api.type.SimpleProposal.new(); local ssp = sp.streetProposal
			ssp.edgesToRemove = { E }; ssp.edgesToAdd = { copySeg(-1, false) }; ssp.edgeObjectsToAdd = { eo(-1) }
			sp.streetProposal = ssp; return sp end },
		{ name = "replacePos", make = function()
			local sp = api.type.SimpleProposal.new(); local ssp = sp.streetProposal
			ssp.edgesToRemove = { E }; ssp.edgesToAdd = { copySeg(-1, true) }; ssp.edgeObjectsToAdd = { eo(-1) }
			sp.streetProposal = ssp; return sp end },
		{ name = "replaceId2", make = function()
			local sp = api.type.SimpleProposal.new(); local ssp = sp.streetProposal
			ssp.edgesToRemove = { E }; ssp.edgesToAdd = { copySeg(-2, false) }; ssp.edgeObjectsToAdd = { eo(-2) }
			sp.streetProposal = ssp; return sp end },
	}
end

local c0node = nil
local function runStopMatrix(p)
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	local list = {}
	-- (not a segment at a junction with traffic lights: the replacePosCfgObj form takes the configuration of its nodes away
	-- and adds none, and the engine needs one for traffic lights: the client's game closed on its own test build, k8sp
	-- 2026-11-17 "it != components.end()" BaseNodeConfig of node 48531. MPFEVER_STOPLIGHTS=1: such segments too, as before)
	local lightsToo = os.getenv("MPFEVER_STOPLIGHTS") == "1"
	local function lights(c)
		if lightsToo then return false end
		for _, nd in ipairs({ c.node0, c.node1 }) do
			local okT, has = pcall(function() return api.engine.getComponent(nd, api.type.ComponentType.BASE_NODE_TRAFFIC_LIGHT) ~= nil end)
			if okT and has then return true end
		end
		return false
	end
	for _, e in ipairs(R.allEdges()) do
		local c = api.engine.getComponent(e, api.type.ComponentType.BASE_EDGE)
		if c and c.type == 0 and c.roadTemplate and c.roadTemplate:find("town", 1, true) and #c.objects == 0 and not lights(c) then list[#list + 1] = e end
	end
	local forms = nil
	local i = 0
	local function nextForm()
		i = i + 1
		if forms and i > #forms then return autoFinish() end
		local E = list[((p.offset or 0) * 31 + i * 67) % #list + 1]
		c0node = api.engine.getComponent(E, api.type.ComponentType.BASE_EDGE).node0
		forms = forms or stopForms(E)
		local f = stopForms(E)[i]
		local okb, sp = pcall(f.make)
		if not okb then log("STOPS " .. f.name .. ": build error " .. shortErr(sp)); return nextForm() end
		local ctx = playerContext()
		if f.gather then ctx.gatherBuildings = true; ctx.checkTerrainAlignment = true end
		if f.nocleanup then ctx.cleanupStreetGraph = false end
		local okf, cmd = pcall(function() return api.cmd.makeWorldBuildProposalCmd(sp, ctx, f.ie == true, true) end)
		if not okf or not cmd then log("STOPS " .. f.name .. ": factory " .. shortErr(cmd)); return nextForm() end
		-- (held until its announced step, as a player's tool build: sent at once, the other games applied it a few steps
		-- late and the simulation drifted apart)
		deferredSend(cmd, function(res, success)
			local why = ""
			if not success then pcall(function() why = C.ser(C.marshal(res.resultProposalData.errorState.messages)) end) end
			local n = 0
			pcall(function() n = #api.engine.getComponent(E, api.type.ComponentType.BASE_EDGE).objects end)
			local line = "stop form " .. f.name .. " on segment " .. E .. ": " .. (success and "BUILT" or ("refused " .. why))
			log("STOPS " .. line)
			AUTO.results[#AUTO.results + 1] = line
			if success then
				AUTO.points[#AUTO.points + 1] = nodePosition(c0node or 0) or { x = 0, y = 0, z = 0 }
				G.waits[#G.waits + 1] = { at = G.frames + 90, fn = autoFinish }
			else
				G.waits[#G.waits + 1] = { at = G.frames + 30, fn = nextForm }
			end
		end)
	end
	nextForm()
end

H.stops = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	local ok, err = pcall(runStopMatrix, p)
	if not ok then
		log("STOPS failed: " .. tostring(err))
		AUTO.results[#AUTO.results + 1] = "stops error " .. tostring(err)
		autoFinish()
	end
end

-- How far the ends of segment c (its BASE_EDGE) lie off its nodes, in metres (nil, nil if not readable): for the autotests' logs
G.autoEndsOff = function(c)
	local ok, d0, d1 = pcall(function()
		local a, b = nodePosition(c.node0), nodePosition(c.node1)
		local function d(p, q) return math.sqrt((p.x - q.x) ^ 2 + (p.y - q.y) ^ 2 + (p.z - q.z) ^ 2) end
		return d(c.position0, a), d(c.position1, b)
	end)
	if ok then return d0, d1 end
	return nil, nil
end

-- Stop on a street without sidewalks (what the stop tool does there: it adds two platform lanes to the segment)
local function runTramStop(p)
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	local function hasPersonLane(c)
		for i = 1, #c.laneConfigs do if c.laneConfigs[i].transportModes[0] then return true end end
		return false
	end
	local list = {}
	local function scan()
		list = {}
		for _, e in ipairs(R.allEdges()) do
			local c = api.engine.getComponent(e, api.type.ComponentType.BASE_EDGE)
			if c and c.type == 0 and #c.objects == 0 and #c.laneConfigs > 0 and not hasPersonLane(c) then list[#list + 1] = e end
		end
		log("TRAMSTOP " .. #list .. " street segments without sidewalks")
	end
	scan()
	if #list == 0 and not p.built then
		-- none in the save: build a tram road (no sidewalks) from a dead end first, then retry
		local tries = 0
		local function build(k)
			tries = tries + 1
			if tries > 6 then
				AUTO.results[#AUTO.results + 1] = "could not build a tram road"
				return autoFinish()
			end
			local n, info, pn, a = matrixPlace(k)
			local o = { tlanes = true, template = true, roadType = true, street = true, owner = true, positions = true, sharedIds = true,
				tmpl = { roadTemplate = "::/infrastructure/street/tram/tram_old.street_template",
					roadStyle = "::/infrastructure/street/tram/tram_old.street", roadType = info.c.roadType } }
			local okb, sp = pcall(buildMatrixProposal, o, n, pn, a)
			if not okb then log("TRAMSTOP road proposal error " .. shortErr(sp)); return build(k + 1) end
			deferredSend(G.wbp(sp, playerContext(), false, true), function(res, success)
				log("TRAMSTOP tram road from node " .. n .. ": " .. tostring(success))
				if success then
					G.waits[#G.waits + 1] = { at = G.frames + 60, fn = function()
						AUTO.running = false
						p.built = true
						local ok, err = pcall(runTramStop, p)
						if not ok then log("TRAMSTOP failed: " .. tostring(err)); autoFinish() end
					end }
				else
					G.waits[#G.waits + 1] = { at = G.frames + 5, fn = function() build(k + 1) end }
				end
			end)
		end
		return build((p.offset or 0) * 5 + 20)
	end
	if #list == 0 then
		AUTO.results[#AUTO.results + 1] = "no street segment without sidewalks"
		return autoFinish()
	end
	local function stopCount()
		local n = 0
		pcall(function() for _ in pairs(api.engine.system.streetSystem.getEdgeObject2EdgeMap()) do n = n + 1 end end)
		return n
	end
	local variants = { "platformLanes" }
	log("TRAMSTOP transportModes write shift " .. tostring(C.transportModesWriteShift()))
	local i = 0
	local convertedEO = nil
	local function platformLanes(c)
		local platform = { speed = 10, width = 5, height = 0.1, forward = true, offset = 0, transportModes = { [0] = true } }
		local m = { platform }
		for _, l in ipairs(C.marshal(c.laneConfigs)) do m[#m + 1] = l end
		m[#m + 1] = platform
		return C.rebuildLanes(m)
	end
	local nextVariant
	-- the engine's own replacement of the segment, with the stop grafted (as the stop tool builds it)
	local function nativeVariant(v, E, c)
		local P = api.engine.util.proposal.replaceSegment(E, c.roadTemplate)
		local st = P.proposal
		local segs = st.addedSegments
		local seg = segs[1]
		local sc = seg.comp
		sc.objects = { { -400000000, 0 } }
		sc.laneConfigs = platformLanes(c)
		seg.comp = sc
		segs[1] = seg
		st.addedSegments = segs
		local eo
		if v == "nativeConverted" then
			eo = convertedEO
		else
			eo = api.type.StreetProposal.EdgeObject.new()
			eo.resultEntity = -1; eo.category = 0; eo.oneWay = false; eo.left = true
			eo.name = "MPF stop"; eo.playerEntity = api.engine.util.getPlayer()
		end
		eo.segmentEntity = seg.entity
		st.edgeObjectsToAdd = { eo }
		P.proposal = st
		log("TRAMSTOP " .. v .. ": segment id " .. tostring(seg.entity) .. ", node configs +" .. #st.nodeConfigsToAdd .. " -" .. #st.nodeConfigsToRemove)
		return P
	end
	nextVariant = function()
		i = i + 1
		local v = variants[i]
		if not v then return autoFinish() end
		scan()
		if #list == 0 then return autoFinish() end
		local E = list[((p.offset or 0) * 7 + i * 13) % #list + 1]
		local c = api.engine.getComponent(E, api.type.ComponentType.BASE_EDGE)
		if v == "nativeConverted" and not convertedEO then
			-- get the engine's converted stop object: a stop on a town street in the form the engine refuses (parcels)
			local T = nil
			for _, e in ipairs(R.allEdges()) do
				local tc = api.engine.getComponent(e, api.type.ComponentType.BASE_EDGE)
				if tc and tc.type == 0 and tc.roadTemplate and tc.roadTemplate:find("town", 1, true) and #tc.objects == 0 then T = e; break end
			end
			local tc = api.engine.getComponent(T, api.type.ComponentType.BASE_EDGE)
			local sp = api.type.SimpleProposal.new()
			local ssp = sp.streetProposal
			local e = api.type.SegmentAndEntity.new()
			e.entity = -1; e.type = 0
			local cc = e.comp
			cc.node0 = tc.node0; cc.node1 = tc.node1
			cc.tangent0 = vec(tc.tangent0); cc.tangent1 = vec(tc.tangent1)
			cc.type = 0; cc.typeIndex = -1
			cc.roadTemplate = tc.roadTemplate; cc.roadStyle = tc.roadStyle; cc.roadType = tc.roadType
			cc.laneConfigs = C.templateLanes(tc.roadTemplate)
			e.comp = cc
			local se = e.streetEdge; se.precedenceNode0 = 2; se.precedenceNode1 = 2; e.streetEdge = se
			local o = api.type.SimpleStreetProposal.EdgeObject.new()
			o.edgeEntity = -1; o.param = 0.5; o.oneWay = false; o.left = true
			o.model = K.STOP_MODEL
			o.playerEntity = api.engine.util.getPlayer(); o.name = "MPF stop"
			ssp.edgesToRemove = { T }; ssp.edgesToAdd = { e }; ssp.edgeObjectsToAdd = { o }
			sp.streetProposal = ssp
			deferredSend(G.wbp(sp, playerContext(), false, true), function(res, success)
				log("TRAMSTOP conversion probe on town segment " .. T .. ": success " .. tostring(success))
				pcall(function()
					local list2 = res.proposal.proposal.edgeObjectsToAdd
					log("TRAMSTOP converted stops " .. #list2)
					if #list2 > 0 then convertedEO = list2[1] end
				end)
				i = i - 1
				if not convertedEO then
					AUTO.results[#AUTO.results + 1] = "no converted stop object"
					i = i + 1
				end
				G.waits[#G.waits + 1] = { at = G.frames + 30, fn = nextVariant }
			end)
			return
		end
		if v:sub(1, 6) == "native" then
			local before = stopCount()
			local okp, P = pcall(nativeVariant, v, E, c)
			if not okp then
				AUTO.results[#AUTO.results + 1] = "tram stop " .. v .. ": proposal " .. shortErr(P)
				return nextVariant()
			end
			local okf, cmd = pcall(function() return api.cmd.makeWorldBuildProposalCmd(P, playerContext(), false, true) end)
			if not okf or not cmd then
				AUTO.results[#AUTO.results + 1] = "tram stop " .. v .. ": factory " .. shortErr(cmd)
				return nextVariant()
			end
			deferredSend(cmd, function(res, success)
				local why = ""
				if not success then pcall(function() why = C.ser(C.marshal(res.resultProposalData.errorState.messages)) end) end
				G.waits[#G.waits + 1] = { at = G.frames + 20, fn = function()
					local after = stopCount()
					local model = ""
					pcall(function()
						for eoE, _ in pairs(api.engine.system.streetSystem.getEdgeObject2EdgeMap()) do
							local x = api.engine.getComponent(eoE, api.type.ComponentType.EDGE_OBJECT)
							if x and x.edgeObjectConstruction then model = model .. " " .. tostring(x.edgeObjectConstruction) end
						end
					end)
					local line = "tram stop " .. v .. " on segment " .. E .. ": " .. (success and "BUILT" or ("refused " .. why)) .. ", stops " .. before .. " -> " .. after
					log("TRAMSTOP " .. line .. " models:" .. model)
					AUTO.results[#AUTO.results + 1] = line
					if success then AUTO.points[#AUTO.points + 1] = nodePosition(c.node0) end
					G.waits[#G.waits + 1] = { at = G.frames + 60, fn = nextVariant }
				end }
			end)
			return
		end
		local sp = api.type.SimpleProposal.new()
		local ssp = sp.streetProposal
		local e = api.type.SegmentAndEntity.new()
		e.entity = -1
		e.type = 0
		local cc = e.comp
		cc.node0 = c.node0; cc.node1 = c.node1
		cc.tangent0 = vec(c.tangent0); cc.tangent1 = vec(c.tangent1)
		-- (the segment's own ends, as the stop tool copies them, see G.autoSegEnds)
		cc.position0, cc.position1 = G.autoSegEnds(c)
		cc.type = 0; cc.typeIndex = -1
		cc.roadTemplate = c.roadTemplate; cc.roadStyle = c.roadStyle; cc.roadType = c.roadType
		if v == "platformLanes" then
			local platform = { speed = 10, width = 5, height = 0.1, forward = true, offset = 0, transportModes = { [0] = true } }
			local m = { platform }
			for _, l in ipairs(C.marshal(c.laneConfigs)) do m[#m + 1] = l end
			m[#m + 1] = platform
			cc.laneConfigs = C.rebuildLanes(m)
		else
			cc.laneConfigs = c.laneConfigs
		end
		cc.objects = { { -400000000, 0 } }
		e.comp = cc
		local se = e.streetEdge; se.precedenceNode0 = 2; se.precedenceNode1 = 2; e.streetEdge = se
		local eo = api.type.SimpleStreetProposal.EdgeObject.new()
		eo.edgeEntity = -1; eo.param = 0.5; eo.oneWay = false; eo.left = true
		eo.model = K.STOP_MODEL
		eo.playerEntity = api.engine.util.getPlayer()
		eo.name = "MPF stop"
		local ncr = {}
		for _, n in ipairs({ c.node0, c.node1 }) do
			local okn, nc = pcall(function() return api.engine.getComponent(n, api.type.ComponentType.BASE_NODE_CONFIG) end)
			if okn and nc then ncr[#ncr + 1] = n end
		end
		ssp.edgesToRemove = { E }; ssp.edgesToAdd = { e }; ssp.edgeObjectsToAdd = { eo }
		if #ncr > 0 then ssp.nodeConfigsToRemove = ncr end
		sp.streetProposal = ssp
		local before = stopCount()
		local okf, cmd = pcall(function() return api.cmd.makeWorldBuildProposalCmd(sp, playerContext(), false, true) end)
		if not okf or not cmd then
			AUTO.results[#AUTO.results + 1] = "tram stop " .. v .. ": factory " .. shortErr(cmd)
			return nextVariant()
		end
		deferredSend(cmd, function(res, success)
			local why = ""
			if not success then pcall(function() why = C.ser(C.marshal(res.resultProposalData.errorState.messages)) end) end
			G.waits[#G.waits + 1] = { at = G.frames + 20, fn = function()
				local line = "tram stop " .. v .. " on segment " .. E .. " (" .. tostring(c.roadTemplate) .. "): "
					.. (success and "BUILT" or ("refused " .. why)) .. ", stops " .. before .. " -> " .. stopCount()
				log("TRAMSTOP " .. line)
				AUTO.results[#AUTO.results + 1] = line
				if success then AUTO.points[#AUTO.points + 1] = nodePosition(c.node0) end
				G.waits[#G.waits + 1] = { at = G.frames + 60, fn = nextVariant }
			end }
		end)
	end
	nextVariant()
end

H.tramstop = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	local ok, err = pcall(runTramStop, p)
	if not ok then
		log("TRAMSTOP failed: " .. tostring(err))
		AUTO.results[#AUTO.results + 1] = "tramstop error " .. tostring(err)
		autoFinish()
	end
end

-- Replays native builds captured in a real game (one compact proposal per line in <temp>\mpfever\replay_case.txt),
-- through the same path as a peer: checks the segment count against the originator's
local function runReplayFile(p)
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	local path = C.DIR:gsub("[^" .. BS .. "]+$", "") .. "replay_case.txt"
	-- replay_acts.txt: acts exactly as a peer received them (third column of in.log)
	local actsPath = C.DIR:gsub("[^" .. BS .. "]+$", "") .. "replay_acts.txt"
	local fa = C.IO.open(actsPath, "rb")
	if fa then
		local acts = {}
		for l in fa:lines() do if #l > 2 then acts[#acts + 1] = l end end
		fa:close()
		local k = 0
		local function nextAct()
			k = k + 1
			if not acts[k] then return autoFinish() end
			local a = C.deser(acts[k])
			a.uid = "act:" .. k .. ":" .. tostring(a.uid)
			-- a build from another map (a player's log): shift = {x, y} moves it there, at the height of the ground there
			if type(a.shift) == "table" then
				local m, dx, dy, dz = a.args[1], nil, nil, 0
				local n1 = m.proposal.addedNodes[1].comp.position
				dx, dy = a.shift[1] - n1.x, a.shift[2] - n1.y
				pcall(function() dz = api.engine.terrain.getHeightAt(api.type.Vec2f.new(a.shift[1], a.shift[2])) - n1.z end)
				local function mv(v) if type(v) == "table" and v.x then v.x, v.y, v.z = v.x + dx, v.y + dy, v.z + dz end end
				for _, nd in ipairs(m.proposal.addedNodes or {}) do mv(nd.comp.position) end
				for _, sg in ipairs(m.proposal.addedSegments or {}) do mv(sg.comp.position0); mv(sg.comp.position1) end
				for _, ce in ipairs(m.toAdd or {}) do local t = ce.transf; if t then t[13], t[14], t[15] = t[13] + dx, t[14] + dy, t[15] + dz end end
				log(string.format("REPLAYFILE act %d shifted by %.1f %.1f %.1f", k, dx, dy, dz))
			end
			local st = a.args[1].proposal
			local line = "act " .. k .. ": originator +" .. #st.addedSegments .. " -" .. #st.removedSegments .. ", edges before " .. #R.allEdges()
			if k == 2 then
				pcall(function()
					local d = {}
					for _, e in ipairs(R.allEdges()) do
						local c = api.engine.getComponent(e, api.type.ComponentType.BASE_EDGE)
						local p0, p1 = nodePosition(c.node0), nodePosition(c.node1)
						local function near(q) return q and math.abs(q.x - 1416) < 60 and math.abs(q.y + 346.6) < 60 end
						if near(p0) or near(p1) then
							d[#d + 1] = string.format("%d %d(%.1f %.1f)-%d(%.1f %.1f) t0(%.1f %.1f) t1(%.1f %.1f) %s", e, c.node0, p0.x, p0.y, c.node1, p1.x, p1.y,
								c.tangent0.x, c.tangent0.y, c.tangent1.x, c.tangent1.y, tostring(c.roadTemplate):match("[^/]+$"))
						end
					end
					log("REPLAYFILE near: " .. table.concat(d, " | "))
				end)
			end
			-- (0.7.16) its builder's town statistics announced as for a peer's act, so that this game compares its replay's with them
			-- ("TOWN STATS DIFFER" or "as the builder's"; in a pause, where the replay lands at the announcement's game time)
			a.tsTok = nil
			if type(a.ts) == "table" and os.getenv("MPFEVER_ALIGNCHECK") ~= "0" then pcall(G.townExpect, a) end
			local ok, err = pcall(replayNative, a, 1)
			if not ok then line = line .. ", replay error " .. tostring(err) end
			G.waits[#G.waits + 1] = { at = G.frames + (os.getenv("MPFEVER_EXP") and 900 or 120), fn = function()
				line = line .. ", after " .. #R.allEdges()
				local deco, tram, dist5, track0, tunnels = 0, 0, 0, 0, 0
				pcall(function()
					for _, e in ipairs(R.allEdges()) do
						local c = api.engine.getComponent(e, api.type.ComponentType.BASE_EDGE)
						if c and #c.edgeDecorations > 0 then deco = deco + 1 end
						local hasTram = false
						pcall(function() for k = 1, #c.laneConfigs do if c.laneConfigs[k].transportModes[5] then hasTram = true end end end)
						if hasTram then tram = tram + 1 end
						if c and c.distance and c.distance > 0 then dist5 = dist5 + 1 end
						if c and c.type == 1 and c.distance == 0 then track0 = track0 + 1 end
					if c and c.type == 2 then tunnels = tunnels + 1 end
					end
				end)
				local objs = 0
			pcall(function() for _ in pairs(api.engine.system.streetSystem.getEdgeObject2EdgeMap()) do objs = objs + 1 end end)
			line = line .. ", edges with decorations " .. deco .. ", with tram lanes " .. tram .. ", with distance " .. dist5 .. ", tracks with distance 0: " .. track0
				.. ", tunnel segments " .. tunnels .. ", edge objects " .. objs .. ", constructions " .. #R.entitiesWith("CONSTRUCTION")
				log("REPLAYFILE " .. line)
				AUTO.results[#AUTO.results + 1] = line
				nextAct()
			end }
		end
		return nextAct()
	end
	local f = C.IO.open(path, "rb")
	if not f then AUTO.results[#AUTO.results + 1] = "no " .. path; return autoFinish() end
	local lines = {}
	for l in f:lines() do if #l > 2 then lines[#lines + 1] = l end end
	f:close()
	local i = 0
	local function nextOne()
		i = i + 1
		if not lines[i] then return end
		local compact = C.deser(lines[i])
		local margs = { n = 4, [1] = compact, [2] = { __player = true }, [3] = false, [4] = true }
		R.translateOut("makeWorldBuildProposalCmd", margs, {})
		local a = { uid = "file:" .. i, origin = "file", fn = "makeWorldBuildProposalCmd", args = C.copy(margs), native = true }
		local st = compact.proposal
		local line = "case " .. i .. ": originator +" .. #st.addedSegments .. " -" .. #st.removedSegments .. ", edges before " .. #R.allEdges()
		local ok, err = pcall(replayNative, a, 1)
		if not ok then line = line .. ", replay error " .. tostring(err) end
		G.waits[#G.waits + 1] = { at = G.frames + 120, fn = function()
			line = line .. ", after " .. #R.allEdges()
			log("REPLAYFILE " .. line)
			AUTO.results[#AUTO.results + 1] = line
			nextOne()
		end }
	end
	nextOne()
	G.waits[#G.waits + 1] = { at = G.frames + 120 * (#lines + 1), fn = autoFinish }
end

-- (autotest recplay: one game saves, where its autosave did in the session replayed)
H.test_save = function(from, p)
	if p.role ~= C.ROLE and p.role ~= "both" then return end
	log("test save '" .. tostring(p.name) .. "' at t=" .. tostring(gameTime()))
	pcall(app.saveGame, tostring(p.name), function() log("test save '" .. tostring(p.name) .. "' done") end, false, true)
end

H.replayfile = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	-- (MPFEVER_REPLAYBOTH=1: every game replays the file, the checks then compare what each made of it)
	if C.ROLE ~= "host" and os.getenv("MPFEVER_REPLAYBOTH") ~= "1" then AUTO.results = { "host only" }; return autoFinish() end
	local ok, err = pcall(runReplayFile, p)
	if not ok then
		log("REPLAYFILE failed: " .. tostring(err))
		AUTO.results[#AUTO.results + 1] = "replayfile error " .. tostring(err)
		autoFinish()
	end
end

-- Bulldozer scenario: the engine's own removal proposal for a dead-end segment
local function runBulldoze(p)
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	-- what the API offers to build stops inside an engine proposal
	local av = {}
	for _, path in ipairs({ "api.type.EdgeObject", "api.type.Proposal.EdgeObject", "api.type.ProposalEdgeObject", "api.type.ModelInstance",
		"api.type.Proposal.StreetProposal", "api.type.StreetProposal" }) do
		local cur = _G
		for part in path:gmatch("[^.]+") do if cur ~= nil then local ok, v = pcall(function() return cur[part] end); cur = ok and v or nil end end
		local canNew = false
		if cur ~= nil then canNew = pcall(function() return cur.new() end) end
		av[#av + 1] = path .. "=" .. type(cur) .. (canNew and "(new ok)" or "")
	end
	log("BULLDOZE api: " .. table.concat(av, ", "))
	local ends, edgeOf = deadEnds()
	local tries = 0
	local function attempt(k)
		tries = tries + 1
		if tries > 6 then return autoFinish() end
		local n = ends[(k * 41) % #ends + 1]
		local info = edgeOf[n]
		local okp, P = pcall(function() return api.engine.util.proposal.makeSegmentsRemoveProposal({ info.e }) end)
		if not okp or not P then log("BULLDOZE no proposal " .. tostring(P)); return attempt(k + 1) end
		local before = edgeCount()
		local pn = nodePosition(n)
		deferredSend(G.wbp(P, playerContext(), false, true), function(res, success)
			local why = ""
			if not success then pcall(function() why = C.ser(C.marshal(res.resultProposalData.errorState.messages)) end) end
			G.waits[#G.waits + 1] = { at = G.frames + 20, fn = function()
				local line = "bulldoze segment " .. info.e .. ": " .. (success and "removed" or ("refused " .. why)) .. ", edges " .. before .. " -> " .. edgeCount()
				log("AUTOTEST " .. line)
				AUTO.results[#AUTO.results + 1] = line
				if success then
					AUTO.points[#AUTO.points + 1] = pn
					G.waits[#G.waits + 1] = { at = G.frames + 60, fn = autoFinish }
				else
					attempt(k + 1)
				end
			end }
		end)
	end
	attempt((p.offset or 0) + 3)
end

H.bulldoze = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	local ok, err = pcall(runBulldoze, p)
	if not ok then
		log("BULLDOZE failed: " .. tostring(err))
		AUTO.results[#AUTO.results + 1] = "bulldoze error " .. tostring(err)
		autoFinish()
	end
end

-- (0.8.4, issue #221, a test with the real bulldozer) The host's camera is put over one track of a junction of three (no station's,
-- no depot's), whose middle is at the screen's centre; a person (or a click harness) bulldozes it by hand within 300 s. The
-- client's replay shows which path it took (MPFEVER_TRACKMERGENATIVE=1: "a removal of tracks the tool joined again"); the sync
-- check says whether both games have the same tracks and ground.
H.trackmergeui = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	if C.ROLE ~= "host" then
		AUTO.results[#AUTO.results + 1] = "trackmergeui: the host bulldozes"
		return autoFinish()
	end
	local ok, err = pcall(function()
		local pick = nil
		-- (the bulldozer takes only this player's own tracks: another company's are not even shown under the tool)
		local me = api.engine.util.getPlayer()
		for n, segs in pairs(api.engine.system.streetSystem.getNode2SegmentMap() or {}) do
			local k = 0
			pcall(function() k = #segs end)
			if k == 3 and not pick then
				local good = true
				for i = 1, 3 do
					local okS, street = pcall(api.engine.getComponent, segs[i], api.type.ComponentType.BASE_EDGE_STREET)
					local okC, con = pcall(api.engine.system.streetConnectorSystem.getConstructionEntityForEdge, segs[i])
					if not okS or street ~= nil or (okC and type(con) == "number" and con >= 0) then good = false end
					if good and R.ownerOf(segs[i]) ~= me then good = false end
				end
				if good then pick = { n = n, e = segs[1] } end
			end
		end
		-- (MPFEVER_TMUI_SIGNAL=1: this player's newest track segment carrying a signal instead, e.g. the one dsignal just put: the
		-- bulldozer then takes a piece of it with its signal, #221's shape: signals removed, pieces of track joined again)
		if os.getenv("MPFEVER_TMUI_SIGNAL") == "1" then
			pick = nil
			for _, e in ipairs(R.allEdges()) do
				local okc2, c2 = pcall(api.engine.getComponent, e, api.type.ComponentType.BASE_EDGE)
				local okS, street = pcall(api.engine.getComponent, e, api.type.ComponentType.BASE_EDGE_STREET)
				if okc2 and c2 and #c2.objects > 0 and okS and street == nil and R.ownerOf(e) == me and (not pick or e > pick.e) then
					pick = { n = c2.node0, e = e }
				end
			end
		end
		if not pick then
			AUTO.results[#AUTO.results + 1] = "trackmergeui: no junction of three plain tracks (or no signal of this player)"
			return autoFinish()
		end
		local c = api.engine.getComponent(pick.e, api.type.ComponentType.BASE_EDGE)
		local mid = {
			x = 0.5 * c.position0.x + 0.5 * c.position1.x + 0.125 * c.tangent0.x - 0.125 * c.tangent1.x,
			y = 0.5 * c.position0.y + 0.5 * c.position1.y + 0.125 * c.tangent0.y - 0.125 * c.tangent1.y,
			z = 0.5 * c.position0.z + 0.5 * c.position1.z }
		local cam = api.gui.camera
		local okc, why = pcall(function()
			local d = cam.getCameraData()
			if d.x ~= nil then d.x, d.y = mid.x, mid.y else d[1], d[2], d[3] = mid.x, mid.y, 90 end
			cam.setCameraData(d)
		end)
		log(string.format("AUTOTEST trackmergeui: segment %d at junction %d, its middle %.1f, %.1f, %.1f; camera %s", pick.e, pick.n, mid.x, mid.y, mid.z,
			okc and "set" or tostring(why)))
		C.appendFile(C.DIR .. BS .. "trackmergeui.txt", string.format("%d %.1f %.1f\n", pick.e, mid.x, mid.y))
		local edgesBefore = edgeCount()
		local waited = 0
		local function watch()
			waited = waited + 1
			if not api.engine.entityExists(pick.e) then
				local line = "trackmergeui: segment " .. pick.e .. " bulldozed by hand, edges " .. edgesBefore .. " -> " .. edgeCount()
				log("AUTOTEST " .. line)
				AUTO.results[#AUTO.results + 1] = line
				AUTO.points[#AUTO.points + 1] = mid
				G.waits[#G.waits + 1] = { at = G.frames + 300, fn = autoFinish }
				return
			end
			if waited > 300 then
				AUTO.results[#AUTO.results + 1] = "trackmergeui: segment " .. pick.e .. " not bulldozed within 300 s"
				return autoFinish()
			end
			G.waits[#G.waits + 1] = { at = G.frames + 60, fn = watch }
		end
		watch()
	end)
	if not ok then
		log("TRACKMERGEUI failed: " .. tostring(err))
		AUTO.results[#AUTO.results + 1] = "trackmergeui error " .. tostring(err)
		autoFinish()
	end
end

-- (0.9.17, issue #709, a test with the real module editor) The host's camera is put over this player's rail station with the most
-- modules, which is then at the screen's centre; a person (or a click harness) opens its module editor and clicks twice in a row,
-- within MPFEVER_MODEDUI_SECONDS (300). Before 0.9.17, or with MPFEVER_MG3=0, the second click could stop the game
-- (native/mb_guard3.h); with MPFEVER_MG3TEST=1 every kept preview counts as one that names a piece that is gone.
H.modedui = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	local function say(t) log("AUTOTEST modedui: " .. t); AUTO.results[#AUTO.results + 1] = "modedui: " .. t end
	if C.ROLE ~= "host" then say("the host clicks"); return autoFinish() end
	local ok, err = pcall(function()
		local mine = api.engine.util.getPlayer()
		local pick, most, at, name = nil, 0, nil, nil
		for _, e in ipairs(R.entitiesWith("CONSTRUCTION")) do
			local okc, c = pcall(function() return api.engine.getComponent(e, api.type.ComponentType.CONSTRUCTION) end)
			local f = okc and c and tostring(c.fileName) or ""
			local okO, owner = pcall(R.ownerOf, e)
			if f:find("rail", 1, true) and not f:find("depot", 1, true) and okO and owner == mine then
				local n = 0
				pcall(function() for _ in pairs(C.plain(C.marshal(c.params)).modules or {}) do n = n + 1 end end)
				local q = R.matPos(c.transf)
				if n > most and q then pick, most, at, name = e, n, q, f end
			end
		end
		if not pick then say("no rail station of this player"); return autoFinish() end
		local cam = api.gui.camera
		local okc, why = pcall(function()
			local d = cam.getCameraData()
			if d.x ~= nil then d.x, d.y = at.x, at.y else d[1], d[2], d[3] = at.x, at.y, 250 end
			cam.setCameraData(d)
		end)
		say(string.format("station %d (%s), %d modules, at %.1f, %.1f; camera %s", pick, name, most, at.x, at.y, okc and "set" or tostring(why)))
		-- (MPFEVER_MODEDUI_REBUILD=1: this game also rebuilds the station by script, as it is, every 6 s from the 20th on. A click
		-- made while such a build waits for its step is still held when that build is applied: the pieces its preview names are
		-- gone, #709's case. With MPFEVER_NOMODGUARD2=1 only native/mb_guard3.h looks at it)
		if os.getenv("MPFEVER_MODEDUI_REBUILD") == "1" then
			local n = 0
			local function rebuild()
				n = n + 1
				local k = n
				local okb, errb = pcall(function()
					local c = api.engine.getComponent(pick, api.type.ComponentType.CONSTRUCTION)
					if not c then error("the station is gone", 0) end
					local params = C.marshal(c.params) or {}
					params.upgrade = true
					local sp = C.rebuildProposal({ toAdd = { { fileName = c.fileName, params = params, transf = C.marshal(c.transf), playerEntity = mine } },
						toRemove = { pick }, old2newByRank = { [1] = 0 } }, { noStreet = true, seed = 7919 })
					local ctx = api.type.Context.new()
					ctx.checkTerrainAlignment = true
					ctx.cleanupStreetGraph = false
					ctx.gatherBuildings = true
					ctx.gatherFields = true
					ctx.player = mine
					log("AUTOTEST modedui: rebuild " .. k .. " given at t=" .. tostring(gameTime()))
					deferredSend(G.wbp(sp, ctx, false, true), function(res, success)
						log("AUTOTEST modedui: rebuild " .. k .. " " .. (success and "applied" or "refused") .. " at t=" .. tostring(gameTime()))
					end)
				end)
				if not okb then log("AUTOTEST modedui: rebuild " .. k .. " failed: " .. tostring(errb)) end
				if AUTO.running then G.waits[#G.waits + 1] = { at = G.frames + 180, fn = rebuild } end
			end
			G.waits[#G.waits + 1] = { at = G.frames + 600, fn = rebuild }
		end
		G.waits[#G.waits + 1] = { at = G.frames + 60 * (tonumber(os.getenv("MPFEVER_MODEDUI_SECONDS") or "") or 300), fn = function()
			say("over, the station " .. (api.engine.entityExists(pick) and "is still there" or "is gone"))
			autoFinish()
		end }
	end)
	if not ok then say("error " .. tostring(err)); autoFinish() end
end

-- (0.8.4, issue #221) A track removed at a junction of three tracks: the engine joins the two left into one (the tool's shape of
-- #221, segments removed and a joined one added), built here as a held native build; the other games replay it as the tool's
-- native proposal (G.trackMergeNative). The sync check says whether every game has the same tracks and ground.
H.trackmerge = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	local ok, err = pcall(function()
		local cands = {}
		for n, segs in pairs(api.engine.system.streetSystem.getNode2SegmentMap() or {}) do
			local k, tracks = 0, 0
			pcall(function() k = #segs end)
			if k == 3 then
				for i = 1, 3 do
					local okS, street = pcall(api.engine.getComponent, segs[i], api.type.ComponentType.BASE_EDGE_STREET)
					if okS and street == nil then tracks = tracks + 1 end
				end
				if tracks == 3 then cands[#cands + 1] = { n = n, segs = { segs[1], segs[2], segs[3] } } end
			end
		end
		table.sort(cands, function(x, y) return x.n < y.n end)
		log("AUTOTEST trackmerge: " .. #cands .. " junction(s) of three tracks")
		local tries = 0
		local function attempt(k)
			tries = tries + 1
			if tries > 12 or #cands == 0 then
				AUTO.results[#AUTO.results + 1] = "trackmerge: the engine's removal joined nothing at " .. #cands .. " junction(s) (only the bulldozer joins)"
				return autoFinish()
			end
			local c = cands[(k - 1) % #cands + 1]
			local e = c.segs[(k - 1) % 3 + 1]
			local okp, P = pcall(function() return api.engine.util.proposal.makeSegmentsRemoveProposal({ e }) end)
			local nAdd, nRm = 0, 0
			if okp and P then
				pcall(function() nAdd = #P.proposal.addedSegments end)
				pcall(function() nRm = #P.proposal.removedSegments end)
			end
			if not okp or not P or nAdd == 0 or nRm <= nAdd then return attempt(k + 1) end
			local before = edgeCount()
			local pn = nodePosition(c.n)
			deferredSend(G.wbp(P, playerContext(), false, true), function(res, success)
				G.waits[#G.waits + 1] = { at = G.frames + 20, fn = function()
					local line = "trackmerge segment " .. e .. " at junction " .. c.n .. " (-" .. nRm .. " +" .. nAdd .. "): "
						.. (success and "removed" or "refused") .. ", edges " .. before .. " -> " .. edgeCount()
					log("AUTOTEST " .. line)
					AUTO.results[#AUTO.results + 1] = line
					if success then
						AUTO.points[#AUTO.points + 1] = pn
						G.waits[#G.waits + 1] = { at = G.frames + 120, fn = autoFinish }
					else
						attempt(k + 1)
					end
				end }
			end)
		end
		attempt(1)
	end)
	if not ok then
		log("TRACKMERGE failed: " .. tostring(err))
		AUTO.results[#AUTO.results + 1] = "trackmerge error " .. tostring(err)
		autoFinish()
	end
end

-- Stops inside an engine-made proposal
local function runStops2(p)
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	local function mem(o)
		local t = {}
		pcall(function() for _, k in ipairs(C.members(o) or {}) do t[#t + 1] = k end end)
		return table.concat(t, ",")
	end
	pcall(function() log("STOPS2 EdgeObject members: " .. mem(api.type.EdgeObject.new())) end)
	pcall(function() log("STOPS2 ModelInstance members: " .. mem(api.type.ModelInstance.new())) end)
	pcall(function() log("STOPS2 StreetProposal members: " .. mem(api.type.StreetProposal.new())) end)
	for _, path in ipairs({ "api.type.StreetProposal.EdgeObject", "api.type.StreetProposalEdgeObject", "api.type.Proposal.StreetProposal",
		"api.type.ProposalEdgeObject", "api.type.StreetProposal.NodeAndEntity" }) do
		local cur = _G
		for part in path:gmatch("[^.]+") do if cur ~= nil then local ok, v = pcall(function() return cur[part] end); cur = ok and v or nil end end
		local ok, obj = false, nil
		if cur ~= nil then ok, obj = pcall(function() return cur.new() end) end
		log("STOPS2 type " .. path .. " = " .. type(cur) .. (ok and obj and (" new ok, members: " .. mem(obj)) or ""))
	end
	pcall(function()
		local keys = {}
		for k, _ in pairs(api.type) do keys[#keys + 1] = tostring(k) end
		table.sort(keys)
		log("STOPS2 api.type: " .. table.concat(keys, ","))
	end)
	local list = {}
	for _, e in ipairs(R.allEdges()) do
		local c = api.engine.getComponent(e, api.type.ComponentType.BASE_EDGE)
		if c and c.type == 0 and c.roadTemplate and c.roadTemplate:find("town", 1, true) and #c.objects == 0 then list[#list + 1] = e end
	end
	local E = list[((p.offset or 0) * 31 + 67) % #list + 1]
	local ctx = playerContext()
	local function try(name, mk)
		local ok, res = pcall(function() return api.cmd.makeWorldBuildProposalCmd(mk(), ctx, false, true) end)
		log("STOPS2 " .. name .. ": factory " .. (ok and (res and "OK" or "nil") or shortErr(res)))
		return ok and res or nil
	end
	try("replaceSegment as is", function() return api.engine.util.proposal.replaceSegment(E) end)
	try("replaceSegment reassigned", function()
		local P = api.engine.util.proposal.replaceSegment(E)
		local sp = P.proposal
		P.proposal = sp
		return P
	end)
	try("replaceSegment segments reassigned", function()
		local P = api.engine.util.proposal.replaceSegment(E)
		local sp = P.proposal
		local segs = sp.addedSegments
		sp.addedSegments = segs
		P.proposal = sp
		return P
	end)
	local withStop
	withStop = function()
		local P = api.engine.util.proposal.replaceSegment(E)
		local sp = P.proposal
		local segs = sp.addedSegments
		local seg = segs[1]
		local c = seg.comp
		c.objects = { { -400000000, 1 } }
		seg.comp = c
		segs[1] = seg
		sp.addedSegments = segs
		local EOT = nil
		pcall(function() EOT = api.type.StreetProposal.EdgeObject end)
		local eo = EOT and EOT.new() or api.type.EdgeObject.new()
		pcall(function() eo.resultEntity = -1 end)
		pcall(function() eo.category = 0 end)
		pcall(function() eo.segmentEntity = seg.entity end)
		pcall(function() eo.left = true end)
		pcall(function() eo.oneWay = false end)
		pcall(function() eo.name = "MPF stop" end)
		pcall(function() eo.playerEntity = api.engine.util.getPlayer() end)
		pcall(function() eo.param = 0.5 end)
		pcall(function() eo.edgeObjectConstruction = K.STOP_MODEL end)
		pcall(function() eo.model = K.STOP_MODEL end)
		sp.edgeObjectsToAdd = { eo }
		P.proposal = sp
		log("STOPS2 stop object: " .. C.ser(C.marshal(eo)):sub(1, 400))
		return P
	end
	-- a template stop object: the engine re-adds the stops of a segment it replaces
	local T = nil
	for _, e in ipairs(R.allEdges()) do
		local c = api.engine.getComponent(e, api.type.ComponentType.BASE_EDGE)
		if c and c.type == 0 and #c.objects > 0 then T = e; break end
	end
	local template = nil
	if T then
		local okt, errt = pcall(function()
			local P0 = api.engine.util.proposal.replaceSegment(T)
			local sp0 = P0.proposal
			local list = sp0.edgeObjectsToAdd
			log("STOPS2 template segment " .. T .. ": objects to add " .. #list .. ", segment objects " .. C.ser(C.marshal(sp0.addedSegments[1].comp.objects)))
			if #list > 0 then
				template = list[1]
				log("STOPS2 template members: " .. mem(template) .. " = " .. C.ser(C.marshal(template)):sub(1, 600))
				pcall(function() log("STOPS2 template modelInstance: " .. mem(template.modelInstance) .. " modelId=" .. tostring(template.modelInstance.modelId)) end)
			end
		end)
		if not okt then log("STOPS2 template failed: " .. tostring(errt)) end
	end
	-- template from the engine's own conversion of a stop on a road outside the map (refused, nothing is built)
	local function afterTemplate()
		if not template then AUTO.results[#AUTO.results + 1] = "no stop template"; return autoFinish() end
		withStop = function()
			local P = api.engine.util.proposal.replaceSegment(E)
			local sp = P.proposal
			local segs = sp.addedSegments
			local seg = segs[1]
			local c = seg.comp
			c.objects = { { -400000000, 1 } }
			seg.comp = c
			segs[1] = seg
			sp.addedSegments = segs
			local eo = template
			pcall(function() eo.resultEntity = -1 end)
			pcall(function() eo.segmentEntity = seg.entity end)
			pcall(function() eo.left = false end)
			pcall(function() eo.name = "MPF stop" end)
			pcall(function() eo.playerEntity = api.engine.util.getPlayer() end)
			pcall(function()
				local mi = eo.modelInstance
				local tr = mi.transf
				local a, b = c.position0, c.position1
				local V = api.type.Vec4f.new
				mi.transf = api.type.Mat4f.new(V(tr[1], tr[2], tr[3], tr[4]), V(tr[5], tr[6], tr[7], tr[8]), V(tr[9], tr[10], tr[11], tr[12]),
					V((a.x + b.x) / 2, (a.y + b.y) / 2, (a.z + b.z) / 2, 1))
				eo.modelInstance = mi
			end)
			sp.edgeObjectsToAdd = { eo }
			P.proposal = sp
			return P
		end
		local cmd = try("replaceSegment + stop (engine template)", withStop)
		if not cmd then AUTO.results[#AUTO.results + 1] = "stop: factory refused"; return autoFinish() end
		O.sendCommand(cmd, function(res, success)
			local why = ""
			if not success then pcall(function() why = C.ser(C.marshal(res.resultProposalData.errorState.messages)) end) end
			local n = 0
			pcall(function() n = #api.engine.getComponent(E, api.type.ComponentType.BASE_EDGE).objects end)
			local line = "stop on town segment " .. E .. ": " .. (success and "BUILT" or ("refused " .. why))
			log("STOPS2 " .. line)
			AUTO.results[#AUTO.results + 1] = line
			G.waits[#G.waits + 1] = { at = G.frames + 30, fn = autoFinish }
		end)
	end
	if not template then
		local cE = api.engine.getComponent(E, api.type.ComponentType.BASE_EDGE)
		local sp = api.type.SimpleProposal.new()
		local ssp = sp.streetProposal
		-- right on top of the target street: refused for collision, the conversion still comes back
		local q, q2 = nodePosition(cE.node0), nodePosition(cE.node1)
		local px, py, pz = q.x + 1, q.y + 1, q.z
		local pz2 = q2.z
		local n1 = api.type.NodeAndEntity.new(); n1.entity = -1
		local b1 = n1.comp; b1.position = api.type.Vec3f.new(px, py, pz); n1.comp = b1
		local n2 = api.type.NodeAndEntity.new(); n2.entity = -2
		local b2 = n2.comp; b2.position = api.type.Vec3f.new(q2.x + 1, q2.y + 1, pz2); n2.comp = b2
		local e = api.type.SegmentAndEntity.new(); e.entity = -3; e.type = 0
		local ec = e.comp
		ec.node0 = -1; ec.node1 = -2
		local tx, ty, tz = q2.x - q.x, q2.y - q.y, pz2 - pz
		ec.tangent0 = api.type.Vec3f.new(tx, ty, tz); ec.tangent1 = api.type.Vec3f.new(tx, ty, tz)
		ec.position0 = api.type.Vec3f.new(px, py, pz); ec.position1 = api.type.Vec3f.new(q2.x + 1, q2.y + 1, pz2)
		ec.type = 0; ec.typeIndex = -1
		ec.roadTemplate = cE.roadTemplate; ec.roadStyle = cE.roadStyle; ec.roadType = cE.roadType
		ec.laneConfigs = C.templateLanes(cE.roadTemplate)
		e.comp = ec
		local o = api.type.SimpleStreetProposal.EdgeObject.new()
		local modelName = (C.ROLE == "host") and "stations/street/small_stops/small_old.con" or "::/stations/street/small_stops/small_old.con"
		log("STOPS2 template probe with model " .. modelName)
		o.edgeEntity = -1; o.param = 0.5; o.oneWay = false; o.left = false; o.model = modelName
		o.playerEntity = api.engine.util.getPlayer(); o.name = "MPF template"
		ssp.nodesToAdd = { n1, n2 }
		ssp.edgesToAdd = { e }
		ssp.edgeObjectsToAdd = { o }
		sp.streetProposal = ssp
		local okc, cmdT = pcall(function() return api.cmd.makeWorldBuildProposalCmd(sp, ctx, false, true) end)
		log("STOPS2 template probe factory: " .. (okc and "OK" or shortErr(cmdT)))
		if not okc then return afterTemplate() end
		O.sendCommand(cmdT, function(res, success)
			local okx, errx = pcall(function()
				local list = res.proposal.proposal.edgeObjectsToAdd
				log("STOPS2 template probe: success=" .. tostring(success) .. ", converted stops " .. #list)
				if #list > 0 then
					template = list[1]
					log("STOPS2 template members: " .. mem(template))
					pcall(function() log("STOPS2 template modelId=" .. tostring(template.modelInstance.modelId) .. " category=" .. tostring(template.category)) end)
				end
			end)
			if not okx then log("STOPS2 template read failed: " .. tostring(errx)) end
			G.waits[#G.waits + 1] = { at = G.frames + 5, fn = afterTemplate }
		end)
		return
	end
	if template then
		withStop = function()
			local P = api.engine.util.proposal.replaceSegment(E)
			local sp = P.proposal
			local segs = sp.addedSegments
			local seg = segs[1]
			local c = seg.comp
			c.objects = { { -400000000, 1 } }
			seg.comp = c
			segs[1] = seg
			sp.addedSegments = segs
			local eo = template
			pcall(function() eo.resultEntity = -1 end)
			pcall(function() eo.segmentEntity = seg.entity end)
			pcall(function() eo.left = false end)
			pcall(function() eo.name = "MPF stop" end)
			pcall(function() eo.playerEntity = api.engine.util.getPlayer() end)
			pcall(function()
				local mi = eo.modelInstance
				local tr = mi.transf
				local a, b = c.position0, c.position1
				local V = api.type.Vec4f.new
				mi.transf = api.type.Mat4f.new(V(tr[1], tr[2], tr[3], tr[4]), V(tr[5], tr[6], tr[7], tr[8]), V(tr[9], tr[10], tr[11], tr[12]),
					V((a.x + b.x) / 2, (a.y + b.y) / 2, (a.z + b.z) / 2, 1))
				eo.modelInstance = mi
			end)
			sp.edgeObjectsToAdd = { eo }
			P.proposal = sp
			return P
		end
	end
	local cmd = try("replaceSegment + stop", withStop)
	if not cmd then AUTO.results[#AUTO.results + 1] = "stop: factory refused"; return autoFinish() end
	O.sendCommand(cmd, function(res, success)
		local why = ""
		if not success then pcall(function() why = C.ser(C.marshal(res.resultProposalData.errorState.messages)) end) end
		local n = 0
		pcall(function() n = #api.engine.getComponent(E, api.type.ComponentType.BASE_EDGE).objects end)
		local line = "stop on town segment " .. E .. ": " .. (success and "BUILT" or ("refused " .. why))
		log("STOPS2 " .. line)
		AUTO.results[#AUTO.results + 1] = line
		G.waits[#G.waits + 1] = { at = G.frames + 30, fn = autoFinish }
	end)
end

H.stops2 = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	local ok, err = pcall(runStops2, p)
	if not ok then
		log("STOPS2 failed: " .. tostring(err))
		AUTO.results[#AUTO.results + 1] = "stops2 error " .. tostring(err)
		autoFinish()
	end
end

-- Vehicle purchase scenario: the same request the depot window sends (through the UI hook file)
local function runBuy(p)
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	local vehicles = R.entitiesWith("TRANSPORT_VEHICLE")
	local pick = nil
	for _, v in ipairs(vehicles) do
		local tv = api.engine.getComponent(v, api.type.ComponentType.TRANSPORT_VEHICLE)
		if tv and type(tv.depot) == "number" and tv.depot >= 0 and api.engine.entityExists(tv.depot) then pick = { v = v, tv = tv }; break end
	end
	if not pick then
		AUTO.results[#AUTO.results + 1] = "no vehicle with a depot (" .. #vehicles .. " vehicles)"
		return autoFinish()
	end
	local before = #vehicles
	local margs = { n = 3, [1] = api.engine.util.getPlayer(), [2] = pick.tv.depot, [3] = C.marshal(pick.tv.transportVehicleConfig) }
	R.translateOut("makeVehicleBuyCmd", margs, G.rev)
	C.appendFile(C.DIR .. BS .. "ui.log", C.line("act_req", { tok = "auto-" .. C.ROLE, id = 1, fn = "makeVehicleBuyCmd", args = margs }))
	log("AUTOTEST buy a copy of vehicle " .. pick.v .. " in depot " .. pick.tv.depot .. " (" .. before .. " vehicles)")
	G.waits[#G.waits + 1] = { at = G.frames + 400, fn = function()
		local after = #R.entitiesWith("TRANSPORT_VEHICLE")
		local line = "purchase: vehicles " .. before .. " -> " .. after
		log("AUTOTEST " .. line)
		AUTO.results[#AUTO.results + 1] = line
		autoFinish()
	end }
end

H.buy = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	local ok, err = pcall(runBuy, p)
	if not ok then
		log("AUTOTEST buy failed: " .. tostring(err))
		AUTO.results[#AUTO.results + 1] = "buy error " .. tostring(err)
		autoFinish()
	end
end

-- (0.7.13, #172) The calendar's clouds slider (MPFEVER_SCENARIO=skysync): this game's sky set as the slider sets it
-- (api.gui.rendering.setEnvironment), then its event, as a player's action. Then game_time's target and the world's cloud coverage
-- on this game; the sync checks compare script:gametime (MPFEVER_SKYSYNC=0 on both games: the 0.7.12 difference)
H.skysync = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	local function say(t) log("AUTOTEST skysync: " .. t); AUTO.results[#AUTO.results + 1] = "skysync " .. tostring(C.ROLE) .. ": " .. t end
	local function world()
		local okw, w = pcall(function() return api.engine.getComponent(api.engine.util.getWorld(), api.type.ComponentType.WORLD).cloudCoverage end)
		return okw and w or nil
	end
	local function target()
		local okt, t, mode = pcall(function()
			local e = api.engine.system.gameScriptSystem.getEntityForGameScript("::/game_mechanics/game_time/game_time.gs")
			local gs = api.engine.getComponent(e, api.type.ComponentType.GAME_SCRIPT)
			return gs.state.cloudCoverageTarget, gs.state.weatherMode .. ", its automatic sky again at t=" .. tostring(gs.state.nextChange)
		end)
		if okt then return t, mode end
		return nil, nil
	end
	local w0 = world()
	local v = C.ROLE == "host" and 0.83 or 0.17
	local okE, errE = pcall(function()
		local e = api.gui.rendering.getEnvironment()
		e.atmosphere.cloudCoverage = v
		api.gui.rendering.setEnvironment(e)
	end)
	say("world cloud coverage " .. tostring(w0) .. ", after this game's sky set to " .. v .. ": " .. tostring(world()) .. " ("
		.. (okE and "sky set" or ("sky not set: " .. tostring(errE))) .. ")")
	uiRequest("makeScriptingSendEventCmd", { n = 4, [1] = "", [2] = "CloudCoverage", [3] = "OnManualCloudCoverageChanged", [4] = v })
	G.waits[#G.waits + 1] = { at = G.frames + 600, fn = function()
		local t, mode = target()
		say("game_time's cloud target " .. tostring(t) .. " (weather " .. tostring(mode) .. "), world " .. tostring(world()) .. ", engine speed "
			.. tostring(gameSpeed()))
		autoFinish()
	end }
end

-- (0.9.2, build 40444) The railroad crossing's and the signal's windows (MPFEVER_SCENARIO=rcsig, a world with a level crossing
-- and a signal): in 40425 they were the engine's own components; in 40444 they are game scripts that send a world build with
-- makeWorldBuildProposalCmd, held and shipped by MPFever as any player's build. The host's part: the world's first crossing (by
-- id) given another type, then its first signal made one-way or not, through the interface's own code of those windows
-- (ui_win_req.txt, see U.pollWinReq); then both games say what they have: the crossing's type and the signal's kind, which must
-- be the same on both and the asked ones.
H.rcsig = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	local function say(t) log("AUTOTEST rcsig: " .. t); AUTO.results[#AUTO.results + 1] = "rcsig " .. tostring(C.ROLE) .. ": " .. t end
	local CT = api.type.ComponentType
	-- (the engine refuses to loop over RAILROAD_CROSSING and SIGNAL_LIST: "Cannot loop over this component type". The segments
	-- are looped over instead: a segment's crossing from the crossings' system, its signals among its edge objects)
	-- (0.9.4) the middle of a segment: a window's build replaces the segment, its crossing or its signal (new entities, the first
	-- ones by id are then others): they are found again at their place
	local function mid(e)
		local be = api.engine.getComponent(e, CT.BASE_EDGE)
		local a = api.engine.getComponent(be.node0, CT.BASE_NODE).position
		local b = api.engine.getComponent(be.node1, CT.BASE_NODE).position
		return (a.x + b.x) / 2, (a.y + b.y) / 2
	end
	local function firsts()
		local rc, sig, n = nil, nil, 0
		local ok, err = pcall(function()
			for _, e in ipairs(R.allEdges()) do
				n = n + 1
				pcall(function()
					local c = api.engine.system.railRoadCrossingSystem.getRailroadCrossingForEdge(e)
					if type(c) == "number" and c >= 0 and (not rc or c < rc) then rc = c; AUTO.rcsigRcAt = { mid(e) } end
				end)
				pcall(function()
					for _, o in ipairs(api.engine.getComponent(e, CT.BASE_EDGE).objects or {}) do
						local oe = o[1]
						if (not sig or oe < sig) and api.engine.getComponent(oe, CT.SIGNAL_LIST) then sig = oe; AUTO.rcsigSgAt = { mid(e) } end
					end
				end)
			end
		end)
		if not ok then say("segments not read: " .. tostring(err):sub(1, 160)) end
		AUTO.rcsigN = tostring(n) .. " segment(s)"
		return rc, sig
	end
	-- (0.9.4) the whole map's crossings by type and signals by kind (the same on every game), and the crossing and the signal
	-- found at the places noted by firsts()
	local function census()
		local rcT, sgK, seenRc, seenSg = {}, {}, {}, {}
		local at = { rc = nil, sg = nil }
		local function near(e, p)
			if not p then return false end
			local okM, x, y = pcall(mid, e)
			return okM and math.abs(x - p[1]) < 2 and math.abs(y - p[2]) < 2
		end
		pcall(function()
			for _, e in ipairs(R.allEdges()) do
				pcall(function()
					local c = api.engine.system.railRoadCrossingSystem.getRailroadCrossingForEdge(e)
					if type(c) == "number" and c >= 0 then
						local t = api.engine.getComponent(c, CT.RAILROAD_CROSSING).typeIndex
						if not seenRc[c] then seenRc[c] = true; rcT[t] = (rcT[t] or 0) + 1 end
						if near(e, AUTO.rcsigRcAt) then at.rc = c .. " type " .. tostring(t) end
					end
				end)
				pcall(function()
					for _, o in ipairs(api.engine.getComponent(e, CT.BASE_EDGE).objects or {}) do
						local sl = api.engine.getComponent(o[1], CT.SIGNAL_LIST)
						if sl then
							local k = sl.signals[1].type
							if not seenSg[o[1]] then seenSg[o[1]] = true; sgK[k] = (sgK[k] or 0) + 1 end
							if near(e, AUTO.rcsigSgAt) then at.sg = o[1] .. " kind " .. tostring(k) end
						end
					end
				end)
			end
		end)
		local function list(t)
			local keys, out = {}, {}
			for k in pairs(t) do keys[#keys + 1] = k end
			table.sort(keys)
			for _, k in ipairs(keys) do out[#out + 1] = tostring(k) .. ":" .. t[k] end
			return table.concat(out, ",")
		end
		return "crossings by type {" .. list(rcT) .. "}, signals by kind {" .. list(sgK) .. "}; at the noted places: crossing "
			.. tostring(at.rc) .. ", signal " .. tostring(at.sg)
	end
	local function state()
		local rc, sig = firsts()
		local t, kind = nil, nil
		pcall(function() t = api.engine.getComponent(rc, CT.RAILROAD_CROSSING).typeIndex end)
		pcall(function() kind = api.engine.getComponent(sig, CT.SIGNAL_LIST).signals[1].type end)
		return rc, t, sig, kind
	end
	local rc, t0, sig, k0 = state()
	local oneWay = nil
	pcall(function() oneWay = (k0 == api.type.Signal.Type.ONE_WAY_SIGNAL) end)
	say("before: crossing " .. tostring(rc) .. " type " .. tostring(t0) .. ", signal " .. tostring(sig) .. " kind " .. tostring(k0) .. " (one-way " .. tostring(oneWay) .. "; entities seen: " .. tostring(AUTO.rcsigN) .. ")")
	-- (the client's part runs after the host's: its census is the map after the host's changes, to compare with the host's)
	say("census: " .. census())
	if C.ROLE ~= "host" then autoFinish(); return end
	local nTypes = 0
	pcall(function() nTypes = #api.res.railroadCrossingTypeRep.getAll() end)
	-- (the repository's size may not be readable: then type 0 <-> 1)
	local want = nil
	if type(t0) == "number" then want = nTypes > 1 and ((t0 + 1) % nTypes) or (t0 == 0 and 1 or 0) end
	local function ask(line)
		local f = C.IO.open(C.DIR .. BS .. "ui_win_req.txt", "wb")
		if f then f:write(line); f:close() end
	end
	if rc and want then ask("rc" .. C.TAB .. rc .. C.TAB .. want .. C.TAB .. "1") else say("no crossing to change (" .. tostring(nTypes) .. " type(s))") end
	G.waits[#G.waits + 1] = { at = G.frames + 300, fn = function()
		if sig and oneWay ~= nil then ask("sig" .. C.TAB .. sig .. C.TAB .. (oneWay and 0 or 1) .. C.TAB .. "2") else say("no signal to change") end
		G.waits[#G.waits + 1] = { at = G.frames + 600, fn = function()
			local _, t1, _, k1 = state()
			say("asked: crossing type " .. tostring(want) .. ", signal one-way " .. tostring(oneWay == false) .. "; after: crossing type " .. tostring(t1) .. ", signal kind " .. tostring(k1))
			say("census after: " .. census())
			autoFinish()
		end }
	end }
end

-- (0.9.16, #705) A new level crossing of a chosen type (MPFEVER_SCENARIO=rctype, a world with a track and roads in the open, "Test
-- Rcsig 40444"): each game in turn lays a track across a road, the crossing of a type that is not the one the game takes by itself,
-- as the track tool's toolbar does. The type is put in the native proposal as a replay puts it (G.eoDryRun, C.rcStart): the maker's
-- own crossing then tells whether that works in this build of the game, and the "build ids" line of the OTHER game's log ("level
-- crossings <node> <type>") must name the same type. Before 0.9.16 the other game's was its own choice.
H.rctype = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	local CT = api.type.ComponentType
	local function say(t) log("AUTOTEST rctype: " .. t); AUTO.results[#AUTO.results + 1] = "rctype " .. tostring(C.ROLE) .. ": " .. t end
	-- (BASE_EDGE's own type is ground, bridge or tunnel, not street or track)
	local function isTrack(e) return not api.engine.getComponent(e, CT.BASE_EDGE_STREET) end
	-- (every crossing of the map by type's name: the same on every game)
	local function census()
		local n, seen, keys, out = {}, {}, {}, {}
		-- (by the nodes: just after its build, a new crossing was not found by its segments, PC2, 2026-12-30)
		for _, e in ipairs(R.allEdges()) do
			pcall(function()
				local b = api.engine.getComponent(e, CT.BASE_EDGE)
				if not isTrack(e) then return end
				for _, nd in ipairs({ b.node0, b.node1 }) do
					local c = api.engine.system.railRoadCrossingSystem.getRailroadCrossingForNode(nd)
					if type(c) == "number" and c >= 0 and not seen[c] then
						seen[c] = true
						local t = tostring(C.rcName(api.engine.getComponent(c, CT.RAILROAD_CROSSING).typeIndex))
						n[t] = (n[t] or 0) + 1
					end
				end
			end)
		end
		for k in pairs(n) do keys[#keys + 1] = k end
		table.sort(keys)
		for _, k in ipairs(keys) do out[#out + 1] = k .. " " .. n[k] end
		return "{" .. table.concat(out, ", ") .. "}"
	end
	local function typeAt(q)
		local _, ni = R.idsAt({}, { q })
		local ok, t = pcall(function()
			local c = api.engine.system.railRoadCrossingSystem.getRailroadCrossingForNode(ni[1])
			return C.rcName(api.engine.getComponent(c, CT.RAILROAD_CROSSING).typeIndex)
		end)
		return ok and t or "no crossing"
	end
	local ok, err = pcall(function()
		say("census before: " .. census())
		local best = C.rcBest(api.engine.util.getCalendarDate(gameTime()).year)
		local ids = {}
		for i in pairs(api.res.railroadCrossingTypeRep.getAll()) do if i ~= best then ids[#ids + 1] = i end end
		table.sort(ids)
		local want = ids[1]
		if not want then say("no other type of crossing"); return autoFinish() end
		-- a track to copy, and the straight, level roads in the open, their middle far from anything else
		local roads, mids, track = {}, {}, nil
		for _, e in ipairs(R.allEdges()) do
			local c = api.engine.getComponent(e, CT.BASE_EDGE)
			local a, b = c and nodePosition(c.node0), c and nodePosition(c.node1)
			if a and b then
				mids[#mids + 1] = { e = e, x = (a.x + b.x) / 2, y = (a.y + b.y) / 2 }
				local rail = isTrack(e)
				if rail and c.type == 0 and #c.objects == 0 and not track then track = e end
				local len = math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2)
				if not rail and c.type == 0 and #c.objects == 0 and len > 60 and len < 160 and math.abs(a.z - b.z) < 1.5 then
					local t = c.tangent0
					local tl = math.sqrt(t.x ^ 2 + t.y ^ 2)
					-- (not one that already meets tracks at an end)
					local ends = C.rcMaybe(c.node0, { [0] = true }) or C.rcMaybe(c.node1, { [0] = true })
					if tl > 0 and not ends and (t.x * (b.x - a.x) + t.y * (b.y - a.y)) / (tl * len) > 0.9998 then roads[#roads + 1] = { e = e, a = a, b = b, len = len } end
				end
			end
		end
		if not track then say("no track on this map to copy"); return autoFinish() end
		local T = api.engine.getComponent(track, CT.BASE_EDGE)
		local spots = {}
		table.sort(roads, function(u, v) return u.e < v.e end)
		for _, r in ipairs(roads) do
			local m = { x = (r.a.x + r.b.x) / 2, y = (r.a.y + r.b.y) / 2, z = (r.a.z + r.b.z) / 2 }
			local ux, uy = -(r.b.y - r.a.y) / r.len * 40, (r.b.x - r.a.x) / r.len * 40
			local q1, q2 = { x = m.x + ux, y = m.y + uy, z = m.z }, { x = m.x - ux, y = m.y - uy, z = m.z }
			local free = math.abs(groundZ(q1.x, q1.y, m.z) - m.z) < 2 and math.abs(groundZ(q2.x, q2.y, m.z) - m.z) < 2
			for _, x in ipairs(mids) do
				if not free then break end
				if x.e ~= r.e and (x.x - m.x) ^ 2 + (x.y - m.y) ^ 2 < 90 ^ 2 then free = false end
			end
			if free then spots[#spots + 1] = { r = r, m = m, q1 = q1, q2 = q2 } end
		end
		say(#spots .. " place(s) of " .. #roads .. " straight road(s); type asked " .. want .. " " .. tostring(C.rcName(want)) .. ", the game's own choice "
			.. tostring(best) .. " " .. tostring(best and C.rcName(best)))
		local function proposal(s)
			local E = s.r.e
			local c = api.engine.getComponent(E, CT.BASE_EDGE)
			local function node(id, q)
				local n = api.type.NodeAndEntity.new()
				n.entity = id
				local bn = n.comp; bn.position = vec(q); n.comp = bn
				return n
			end
			local function seg(id, k, from, n0, n1, p0, p1)
				local g = api.type.SegmentAndEntity.new()
				local t = { x = p1.x - p0.x, y = p1.y - p0.y, z = p1.z - p0.z }
				g.entity = id; g.type = k
				local cc = g.comp
				cc.node0 = n0; cc.node1 = n1
				cc.tangent0 = vec(t); cc.tangent1 = vec(t)
				cc.position0 = vec(p0); cc.position1 = vec(p1)
				cc.type = 0; cc.typeIndex = -1
				cc.roadTemplate = from.roadTemplate; cc.roadStyle = from.roadStyle; cc.roadType = from.roadType
				cc.laneConfigs = from.laneConfigs
				g.comp = cc
				local se = g.streetEdge; se.precedenceNode0 = 2; se.precedenceNode1 = 2; g.streetEdge = se
				local po = C.newOf("PlayerOwned"); po.player = api.engine.util.getPlayer(); g.playerOwned = po
				return g
			end
			local nodes = { node(-1, s.m), node(-2, s.q1), node(-3, s.q2) }
			local segs = { seg(-4, 0, c, c.node0, -1, s.r.a, s.m), seg(-5, 0, c, -1, c.node1, s.m, s.r.b),
				seg(-6, 1, T, -2, -1, s.q1, s.m), seg(-7, 1, T, -1, -3, s.m, s.q2) }
			return nodes, segs, api.engine.util.proposal.makeSegmentsRemoveProposal({ E })
		end
		local k = 0
		local nextSpot
		local function lay(s, base)
			local nodes, segs, rm = proposal(s)
			local P = api.type.Proposal.new()
			local st = C.rcStart(P, base)
			st.addedNodes = nodes
			st.addedSegments = segs
			st.removedSegments = rm.proposal.removedSegments
			st.removedNodes = rm.proposal.removedNodes
			local ncr = {}
			local c = api.engine.getComponent(s.r.e, CT.BASE_EDGE)
			for _, n in ipairs({ c.node0, c.node1 }) do
				local okn, nc = pcall(function() return api.engine.getComponent(n, CT.BASE_NODE_CONFIG) end)
				if okn and nc then ncr[#ncr + 1] = n end
			end
			if #ncr > 0 then st.nodeConfigsToRemove = ncr end
			P.proposal = st
			deferredSend(G.wbp(P, playerContext(), false, true), function(res, success)
				if not success then
					local why = ""
					pcall(function() why = C.ser(C.marshal(res.resultProposalData.errorState.messages)) end)
					log("AUTOTEST rctype: place " .. k .. " refused " .. why)
					return nextSpot()
				end
				AUTO.points[#AUTO.points + 1] = s.m
				G.waits[#G.waits + 1] = { at = G.frames + 120, fn = function()
					local got = typeAt(s.m)
					say("place " .. k .. ": crossing made of type " .. tostring(got) .. ": " .. (got == C.rcName(want) and "OK" or "NOT THE TYPE ASKED"))
					say("census after: " .. census())
					autoFinish()
				end }
			end)
		end
		nextSpot = function()
			k = k + 1
			local s = spots[k]
			if not s or k > 8 then say("no place where the track could be laid (" .. (k - 1) .. " tried)"); return autoFinish() end
			local okk, e2 = pcall(function()
				local nodes, segs = proposal(s)
				local cn, cs = {}, {}
				for i, n in ipairs(nodes) do cn[i] = C.marshal(n) end
				for i, g in ipairs(segs) do cs[i] = C.marshal(g) end
				local dry = G.eoDryRun({ proposal = { addedNodes = cn, addedSegments = cs, rcOf = { [-1] = want } } })
				O.sendCommand(dry, function(res, success)
					if success then say("the dry run was built"); return autoFinish() end
					local okl, e3 = pcall(function() lay(s, res.proposal.proposal) end)
					if not okl then say("not made: " .. tostring(e3):sub(1, 200)); autoFinish() end
				end)
			end)
			if not okk then say("dry run not made: " .. tostring(e2):sub(1, 200)); autoFinish() end
		end
		nextSpot()
	end)
	if not ok then
		say("error " .. tostring(err):sub(1, 200))
		autoFinish()
	end
end

-- (0.9.7, #482, MPFEVER_SCENARIO=conparams) The parameters of their own that G.preshipObjects reads (constructionRep.get(id).params):
-- the base game's street stops and signals must have none (else every stop would go the usual way), a station several
H.conparams = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	local function say(t) log("AUTOTEST conparams: " .. t); AUTO.results[#AUTO.results + 1] = "conparams " .. tostring(C.ROLE) .. ": " .. t end
	for _, name in ipairs({ "::/stations/street/small_stops/small_old.con", "::/stations/street/small_stops/small_new_twosided.con",
		"::/infrastructure/signal/signal_path_c.con", "::/stations/street/modular_street_station/modular_terminal.con" }) do
		local out
		local okF, rid = pcall(api.res.constructionRep.find, name)
		if not okF or type(rid) ~= "number" or rid < 0 then out = "not found"
		else
			local okP, np, how = pcall(function()
				local ps = api.res.constructionRep.get(rid).params
				local okN, n = pcall(function() return #ps end)
				if okN and type(n) == "number" then return n, "#" end
				return ps:size(), "size()"
			end)
			out = okP and (tostring(np) .. " parameter(s) (" .. tostring(how) .. ")") or ("not read: " .. tostring(np):sub(1, 80))
		end
		say(name:match("[^/]+$") .. ": " .. out)
	end
	autoFinish()
end

-- (0.9.7, #487) A build a mod sends from the interface (MPFEVER_SCENARIO=modwait, on a map with a signal: Test Rcsig 40444): the
-- host's interface sends a signal's one-way toggle from a mod's file and notes, in its callback, whether the build already stands
-- on its game. Since 0.9.7 the answer comes once every game has applied it ("applied"); MPFEVER_MODBUILDWAIT=0: at once, before
-- ("not applied yet", the Town Transit Planner's refused pieces)
H.modwait = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	local function say(t) log("AUTOTEST modwait: " .. t); AUTO.results[#AUTO.results + 1] = "modwait " .. tostring(C.ROLE) .. ": " .. t end
	if C.ROLE ~= "host" then say("the host's interface sends the build"); autoFinish(); return end
	local CT = api.type.ComponentType
	local sig, kind = nil, nil
	pcall(function()
		for _, e in ipairs(R.allEdges()) do
			pcall(function()
				for _, o in ipairs(api.engine.getComponent(e, CT.BASE_EDGE).objects or {}) do
					local sl = api.engine.getComponent(o[1], CT.SIGNAL_LIST)
					if sl and (not sig or o[1] < sig) then sig = o[1]; kind = sl.signals[1].type end
				end
			end)
		end
	end)
	if not sig then say("no signal on this map"); autoFinish(); return end
	local oneWay = false
	pcall(function() oneWay = (kind == api.type.Signal.Type.ONE_WAY_SIGNAL) end)
	pcall(os.remove, C.DIR .. BS .. "ui_mod_ans.txt")
	local f = C.IO.open(C.DIR .. BS .. "ui_win_req.txt", "wb")
	if f then f:write("modsig" .. C.TAB .. sig .. C.TAB .. (oneWay and 0 or 1) .. C.TAB .. "7"); f:close() end
	say("signal " .. sig .. " kind " .. tostring(kind) .. ": its one-way toggle asked from a mod's file (MPFEVER_MODBUILDWAIT=" .. tostring(os.getenv("MPFEVER_MODBUILDWAIT") or "on") .. ")")
	local t0 = G.frames
	local function poll()
		local g = C.IO.open(C.DIR .. BS .. "ui_mod_ans.txt", "rb")
		local s = g and g:read("*a") or nil
		if g then g:close() end
		local seq, applied, success = (s or ""):match("^(%d+)" .. C.TAB .. "(%a+)" .. C.TAB .. "(%a+)")
		if seq == "7" then
			say("answered (success " .. tostring(success) .. ") " .. (applied == "applied" and "once the build stood on this game" or "BEFORE the build stood on this game"))
			autoFinish()
			return
		end
		if G.frames - t0 > 1500 then say("no answer within 1500 frames"); autoFinish(); return end
		G.waits[#G.waits + 1] = { at = G.frames + 15, fn = poll }
	end
	G.waits[#G.waits + 1] = { at = G.frames + 15, fn = poll }
end

-- Builds from windows that no game can replay (MPFEVER_SCENARIO=badui, with MPFEVER_PAUSED=1 and a build after it, e.g.
-- "badui,newroad"): in a pause they left their replay counted, and the player's next build at the same time was taken as a
-- replay and never shipped (a station on one game only, a session of the friends)
H.badui = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	for k = 1, 2 do uiRequest("makeWorldBuildProposalCmd", { n = 4, "not a proposal " .. k, false, false, true }) end
	AUTO.results[1] = "2 builds no game can replay sent at t=" .. tostring(gameTime())
	G.waits[#G.waits + 1] = { at = G.frames + 300, fn = autoFinish }
end

-- (0.8.6, #190, research) The logbooks the game keeps (MPFEVER_SCENARIO=logprobe, no build): the world's logs (the finances'
-- « Goodwill » chart reads "companyBalance" and "companyTotalValue" there, for the savegame's company only) and those of every
-- company's player entity, with their number of entries and their last value, in the results.
H.logprobe = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	local function say(t) log("AUTOTEST logprobe " .. t); AUTO.results[#AUTO.results + 1] = t end
	local CT = api.type.ComponentType
	local function logsOf(e, tag)
		local ok, err = pcall(function()
			local lb = api.engine.getComponent(e, CT.LOG_BOOK)
			if not lb then say(tag .. ": no LOG_BOOK"); return end
			local names = {}
			pcall(function() for k in pairs(lb.name2log) do names[#names + 1] = tostring(k) end end)
			table.sort(names)
			local parts = {}
			for _, k in ipairs(names) do
				local lg = lb.name2log[k]
				local n, last = 0, "?"
				pcall(function() n = #lg.values; last = tostring(lg.values[n]) end)
				parts[#parts + 1] = k .. "(" .. n .. ":" .. last .. ")"
			end
			say(tag .. ": " .. #names .. " log(s) " .. table.concat(parts, " "):sub(1, 1500))
		end)
		if not ok then say(tag .. ": " .. shortErr(err)) end
	end
	logsOf(api.engine.util.getWorld(), "world")
	pcall(function()
		local seen = {}
		api.engine.forEachEntityWithComponent(function(pl) if not seen[pl] then seen[pl] = true; logsOf(pl, "player " .. pl) end end, CT.PLAYER)
	end)
	say("this game's player: " .. tostring(api.engine.util.getPlayer()))
	G.waits[#G.waits + 1] = { at = G.frames + 60, fn = autoFinish }
end

-- (0.8.6, #279) A new farm built as the industry tool builds one (MPFEVER_SCENARIO=farmnew; with MPFEVER_PAUSED=1 as in #279:
-- ErikHoffmann's farm in the autosave's pause had 12 fields on his game and 20 on the host's, "TOWN STATS DIFFER", a
-- resynchronisation). The farm next to an existing one (MPFEVER_FARMNEW_FILE: another industry), with its parameters and a seed
-- of its own (MPFEVER_FARMNEW_MODULES=0: without its modules), sent as the tool sends a build. Results: the new farm's modules on
-- this game, read from the world; the other game's are in its log ("native construction: modules tool ... converted ...") and in
-- the checks (conParams).
H.farmnew = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	local function say(t) log("AUTOTEST farmnew " .. t); AUTO.results[#AUTO.results + 1] = t end
	local file = os.getenv("MPFEVER_FARMNEW_FILE") or "industries/farm/farm.con"
	local CT = api.type.ComponentType
	local src = {}
	for _, e in ipairs(R.entitiesWith("CONSTRUCTION")) do
		local c = api.engine.getComponent(e, CT.CONSTRUCTION)
		if c and tostring(c.fileName):find(file, 1, true) then src[#src + 1] = { e = e, c = c } end
	end
	table.sort(src, function(a, b) return a.e < b.e end)
	if #src == 0 then say("no " .. file .. " on this map"); G.waits[#G.waits + 1] = { at = G.frames + 60, fn = autoFinish }; return end
	local offsets = { { 700, 0 }, { -700, 0 }, { 0, 700 }, { 0, -700 }, { 900, 900 }, { -900, -900 }, { 900, -900 }, { -900, 900 } }
	local k = 0
	local function modulesNear(x, y)
		local best, bd = nil, 60
		for _, e in ipairs(R.entitiesWith("CONSTRUCTION")) do
			local c = api.engine.getComponent(e, CT.CONSTRUCTION)
			if c and tostring(c.fileName):find(file, 1, true) then
				local m = R.matPos(c.transf)
				local d = math.abs(m.x - x) + math.abs(m.y - y)
				if d < bd then best, bd = c, d end
			end
		end
		if not best then return nil end
		local mods = {}
		pcall(function() for key in pairs(best.params.modules) do mods[#mods + 1] = tostring(key) end end)
		table.sort(mods, function(a, b) return tonumber(a) < tonumber(b) end)
		return mods
	end
	local try
	try = function()
		k = k + 1
		if k > #offsets * math.min(#src, 3) then say("no free place found"); G.waits[#G.waits + 1] = { at = G.frames + 60, fn = autoFinish }; return end
		local s = src[math.floor((k - 1) / #offsets) % #src + 1]
		local off = offsets[(k - 1) % #offsets + 1]
		local okp, err = pcall(function()
			local sp = C.newOf("SimpleProposal")
			local ce = C.newOf("ConstructionEntity")
			ce.fileName = s.c.fileName
			local params = C.plain(C.marshal(s.c.params))
			params.seed = 4000 + k
			if os.getenv("MPFEVER_FARMNEW_MODULES") == "0" then params.modules = nil end
			ce.params = params
			local t = C.plain(C.marshal(s.c.transf))
			t[13], t[14] = t[13] + off[1], t[14] + off[2]
			ce.transf = t
			ce.playerEntity = api.engine.util.getPlayer()
			pcall(function() ce.name = "MPFever farm " .. k end)
			sp.constructionsToAdd = { ce }
			deferredSend(G.wbp(sp, playerContext(), false, true), function(res, success)
				if not success then say("place " .. k .. " refused"); G.waits[#G.waits + 1] = { at = G.frames + 20, fn = try }; return end
				G.waits[#G.waits + 1] = { at = G.frames + 120, fn = function()
					local mods = modulesNear(t[13], t[14])
					say("farm built at place " .. k .. " (" .. string.format("%.0f,%.0f", t[13], t[14]) .. "), parameters' modules "
						.. tostring(type(params.modules) == "table" and #(function() local l = {} for q in pairs(params.modules) do l[#l + 1] = q end return l end)() or "none")
						.. ", built here with " .. (mods and (#mods .. " {" .. table.concat(mods, ",") .. "}") or "?"))
					G.waits[#G.waits + 1] = { at = G.frames + 600, fn = autoFinish }
				end }
			end)
		end)
		if not okp then say("place " .. k .. " failed: " .. shortErr(err)); G.waits[#G.waits + 1] = { at = G.frames + 20, fn = try } end
	end
	try()
end

-- (0.9.4, #150 research) autotest flockspawn, on the host only: MPFEVER_FLOCKSPAWN_N salmon schools (5 by default) in the water
-- 60 m around the map's first fishing ground, sent as a player's command (makeAnimalSpawnAtCmd, applied by every game at the same
-- step): each game's engine draws the school's shape itself, with the base game's flock function (animal/animal.script.lua) in a
-- Lua state of its own. Found 2026-11-21 (B4, a research kit drawing 3 numbers more on the client before its first school): the
-- engine seeds that state's math.random before every school from the simulation (schools 2 to 6 the same on both games, only
-- the first one, drawn after the extra numbers, apart), and the games stayed in sync 10 minutes at x4 even so: the schools are
-- no cause of #150's animal drift. (A fishing ground built by a player is no way to make them: its replay's parameters differ,
-- the #279 kind, B3.)
H.flockspawn = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	local function say(t) log("AUTOTEST flockspawn " .. t); AUTO.results[#AUTO.results + 1] = t end
	if C.ROLE ~= "host" then say("host only"); G.waits[#G.waits + 1] = { at = G.frames + 10, fn = autoFinish }; return end
	local CT = api.type.ComponentType
	local at = nil
	for _, e in ipairs(R.entitiesWith("CONSTRUCTION")) do
		local c = api.engine.getComponent(e, CT.CONSTRUCTION)
		if c and tostring(c.fileName):find("fishing_grounds", 1, true) and (at == nil or e < at.e) then
			local m = R.matPos(c.transf)
			at = { e = e, x = m.x, y = m.y }
		end
	end
	if not at then say("no fishing ground on this map"); G.waits[#G.waits + 1] = { at = G.frames + 10, fn = autoFinish }; return end
	local n = tonumber(os.getenv("MPFEVER_FLOCKSPAWN_N") or "") or 5
	local pts = { { 1, 0 }, { 0, 1 }, { -1, 0 }, { 0, -1 }, { 0.7, 0.7 }, { -0.7, 0.7 }, { -0.7, -0.7 }, { 0.7, -0.7 } }
	for k = 1, n do
		local d = pts[(k - 1) % #pts + 1]
		local r = 60 + 20 * math.floor((k - 1) / #pts)
		uiRequest("makeAnimalSpawnAtCmd", { n = 3, "animal/fish_salmon/fish_salmon.mdl", { __vec = true, x = at.x + r * d[1], y = at.y + r * d[2] },
			{ __vec = true, x = 1, y = 0 } })
	end
	say(n .. " salmon school(s) asked around the fishing ground " .. at.e .. " (" .. string.format("%.0f,%.0f", at.x, at.y) .. ")")
	G.waits[#G.waits + 1] = { at = G.frames + 600, fn = function()
		local okA, info = pcall(function()
			local schools, members = 0, 0
			for _, e in ipairs(R.entitiesWith("ANIMAL")) do
				local a = api.engine.getComponent(e, CT.ANIMAL)
				local f = a and a.flock
				if f and #f > 0 then schools = schools + 1; members = members + #f end
			end
			return schools .. " school(s) of " .. members .. " animal(s) on the map"
		end)
		say(okA and info or ("animals not read: " .. shortErr(info)))
		autoFinish()
	end }
end

-- (0.8.6, #279 research) autotest farmdraw, on the host only: how many fields does the engine's conversion of a farm give (what a
-- replay builds), by seed, with this script's deterministic math.random and with the game's own? The same farm twice (a collision:
-- nothing is built). #279: the builder's tool made 12 fields with seed 5, every other game's replay 20.
H.farmdraw = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	local function say(t) log("AUTOTEST farmdraw " .. t); AUTO.results[#AUTO.results + 1] = t end
	local file = os.getenv("MPFEVER_FARMNEW_FILE") or "industries/farm/farm.con"
	local CT = api.type.ComponentType
	local tpl = nil
	for _, e in ipairs(R.entitiesWith("CONSTRUCTION")) do
		local c = api.engine.getComponent(e, CT.CONSTRUCTION)
		if c and tostring(c.fileName):find(file, 1, true) and not tpl then tpl = { e = e, c = c } end
	end
	if not tpl then say("no " .. file .. " on this map"); G.waits[#G.waits + 1] = { at = G.frames + 60, fn = autoFinish }; return end
	local jobs = {}
	local replayMode = os.getenv("MPFEVER_FARMDRAW_MODE") == "replay"
	for s = 0, 9 do
		for _, rng in ipairs({ "mpfever", "native" }) do
			for _, mods in ipairs({ "template", "none" }) do
				if not replayMode or (rng == "mpfever" and mods == "none") then jobs[#jobs + 1] = { s = s, rng = rng, mods = mods } end
			end
		end
	end
	local function twin()
		local ce = C.newOf("ConstructionEntity")
		ce.fileName = tpl.c.fileName
		ce.params = C.plain(C.marshal(tpl.c.params))
		ce.transf = C.plain(C.marshal(tpl.c.transf))
		ce.playerEntity = api.engine.util.getPlayer()
		return ce
	end
	local function count(t)
		local n = 0
		pcall(function() for _ in pairs(t) do n = n + 1 end end)
		return n
	end
	local function keys(t)
		local l = {}
		pcall(function() for q in pairs(t) do l[#l + 1] = tostring(q) end end)
		table.sort(l)
		return table.concat(l, ",")
	end
	-- (MPFEVER_FARMDRAW_MODE=replay: the "tool's" farm of each seed (converted without modules) converted again as a replay
	-- converts it, C.rebuildProposal with its fields as modules, without them ("freshFields"), or with them and gatherFields off: the
	-- fields it gives. 2026-11-13: without them the count is the tool's but the engine's autofill picks other slots; with them it
	-- adds that many again; gatherFields changes nothing; createProposalReplaceConstruction keeps the given fields exactly)
	local function asReplay(j, toolParams, toolKeys, k)
		local variants = { "keep", false }
		local v = 0
		local step
		step = function()
			v = v + 1
			local fresh = variants[v]
			if fresh == nil then k(); return end
			local keep = fresh == "keep"
			local nogather = false
			if keep then fresh = false end
			local okp, err = pcall(function()
				local t = C.plain(C.marshal(tpl.c.transf))
				t[13] = t[13] + 1500
				local tp = C.plain(toolParams)
				if fresh then tp.modules = nil end
				local m = { toAdd = { { fileName = tpl.c.fileName, params = tp, transf = t, playerEntity = api.engine.util.getPlayer() } } }
				local sp = C.rebuildProposal(m, { noStreet = true, seed = 7919, keepFields = keep })
				sp.constructionsToAdd = { sp.constructionsToAdd[1], twin() }
				local ctx = api.type.Context.new()
				ctx.checkTerrainAlignment = false
				ctx.cleanupStreetGraph = false
				ctx.gatherBuildings = true
				ctx.gatherFields = not nogather
				ctx.player = api.engine.util.getPlayer()
				local cmd = api.cmd.makeWorldBuildProposalCmd(sp, ctx, false, true)
				api.cmd.sendCommand(cmd, function(res, success)
					local ks = "?"
					pcall(function() ks = keys(res.proposal.toAdd[1].params.modules) end)
					say("seed " .. j.s .. " replay " .. (keep and "tool's fields, autofill off (0.8.6 fix)" or fresh and "freshFields" or "as before") .. ": " .. count((function() local o = {} for q in ks:gmatch("[^,]+") do o[#o + 1] = q end return o end)())
						.. " field(s), " .. (ks == toolKeys and "THE TOOL'S" or ("NOT the tool's {" .. tostring(toolKeys) .. "}")) .. " {" .. ks .. "}")
					G.waits[#G.waits + 1] = { at = G.frames + 5, fn = step }
				end)
			end)
			if not okp then say("seed " .. j.s .. " replay failed: " .. shortErr(err)); G.waits[#G.waits + 1] = { at = G.frames + 5, fn = step } end
		end
		step()
	end
	local i = 0
	local nextJob
	nextJob = function()
		i = i + 1
		local j = jobs[i]
		if not j then G.waits[#G.waits + 1] = { at = G.frames + 60, fn = autoFinish }; return end
		local okp, err = pcall(function()
			local function one()
				local ce = C.newOf("ConstructionEntity")
				ce.fileName = tpl.c.fileName
				local params = C.plain(C.marshal(tpl.c.params))
				params.seed = j.s
				params.industrySize = 0
				if j.mods == "none" then params.modules = nil end
				ce.params = params
				local t = C.plain(C.marshal(tpl.c.transf))
				t[13] = t[13] + 1500
				ce.transf = t
				ce.playerEntity = api.engine.util.getPlayer()
				return ce
			end
			local sp = C.newOf("SimpleProposal")
			sp.constructionsToAdd = { one(), twin() }
			local ctx = api.type.Context.new()
			ctx.checkTerrainAlignment = false
			ctx.cleanupStreetGraph = false
			ctx.gatherBuildings = true
			ctx.gatherFields = true
			ctx.player = api.engine.util.getPlayer()
			local saved = math.random
			if j.rng == "native" and DET.origRandom then math.random = DET.origRandom end
			local okc, cmd = pcall(function() return api.cmd.makeWorldBuildProposalCmd(sp, ctx, false, true) end)
			math.random = saved
			if not okc or not cmd then say("seed " .. j.s .. " " .. j.rng .. " " .. j.mods .. ": no command " .. shortErr(cmd)); G.waits[#G.waits + 1] = { at = G.frames + 5, fn = nextJob }; return end
			api.cmd.sendCommand(cmd, function(res, success)
				local n, lvl = "?", "?"
				pcall(function() n = count(res.proposal.toAdd[1].params.modules) end)
				say("seed " .. j.s .. " " .. j.rng .. " modules " .. j.mods .. ": converted " .. tostring(n) .. " module(s), built " .. tostring(success))
				local toolParams, toolKeys = nil, nil
				pcall(function() toolParams = C.plain(res.proposal.toAdd[1].params); toolKeys = keys(res.proposal.toAdd[1].params.modules) end)
				if replayMode and toolParams then
					asReplay(j, toolParams, toolKeys, function() G.waits[#G.waits + 1] = { at = G.frames + 5, fn = nextJob } end)
					return
				end
				-- (MPFEVER_FARMDRAW_MODE=replace, first seed only: the template farm replaced, as an industry edit is replayed,
				-- by one with the "tool's" fields: does the engine keep them as they are, adding none?)
				if os.getenv("MPFEVER_FARMDRAW_MODE") == "replace" and toolParams and not G.farmReplaced then
					G.farmReplaced = true
					local okr, errr = pcall(function()
						local P = api.engine.util.proposal.createProposalReplaceConstruction(tpl.e, toolParams)
						local ctx = api.type.Context.new()
						ctx.checkTerrainAlignment = false
						ctx.cleanupStreetGraph = true
						ctx.gatherBuildings = false
						ctx.gatherFields = true
						ctx.player = api.engine.util.getPlayer()
						api.cmd.sendCommand(api.cmd.makeWorldBuildProposalCmd(P, ctx, false, true), function(res2, ok2)
							local ks = "?"
							pcall(function() ks = keys(res2.proposal.toAdd[1].params.modules) end)
							say("replace with the tool's " .. tostring(n) .. " field(s): built " .. tostring(ok2) .. ", " .. (ks == toolKeys and "THE TOOL'S FIELDS" or ("OTHER fields {" .. ks .. "}")) .. " {" .. tostring(toolKeys) .. "}")
							G.waits[#G.waits + 1] = { at = G.frames + 60, fn = function()
								local c = api.engine.getComponent(tpl.e, CT.CONSTRUCTION)
								local built = "gone"
								for _, e in ipairs(R.entitiesWith("CONSTRUCTION")) do
									local cc = api.engine.getComponent(e, CT.CONSTRUCTION)
									if cc and tostring(cc.fileName):find(file, 1, true) then
										local mm = R.matPos(cc.transf)
										local tt = R.matPos(tpl.c.transf)
										if math.abs(mm.x - tt.x) + math.abs(mm.y - tt.y) < 5 then built = keys(cc.params.modules) end
									end
								end
								say("the farm there now has {" .. built .. "}: " .. (built == toolKeys and "THE TOOL'S FIELDS" or "other fields"))
								autoFinish()
							end }
						end)
					end)
					if not okr then say("replace failed: " .. shortErr(errr)); G.waits[#G.waits + 1] = { at = G.frames + 30, fn = autoFinish } end
					return
				end
				G.waits[#G.waits + 1] = { at = G.frames + 5, fn = nextJob }
			end)
		end)
		if not okp then say("seed " .. j.s .. " failed: " .. shortErr(err)); G.waits[#G.waits + 1] = { at = G.frames + 5, fn = nextJob } end
	end
	say("template " .. tostring(tpl.c.fileName) .. " with " .. count(tpl.c.params.modules) .. " module(s), seed " .. tostring(tpl.c.params.seed) .. ", size " .. tostring(tpl.c.params.industrySize))
	nextJob()
end

-- Industry extends (MPFEVER_SCENARIO=extend with MPFEVER_PAUSED=1 and a build after it, "extend,newroad"; the friends' 0.5.12
-- resyncs of 2026-10-28): MPFEVER_EXTEND_N (4) extends sent as the industry window sends them. Counted as builds to come (0.5.12,
-- MPFEVER_EXTENDCOUNT=1 on a game), the next road built at that time there was taken as a replay and never shipped: the games
-- then differ (edges) at the test's last check
H.extend = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	local cons, had = {}, {}
	for _, e in ipairs(R.entitiesWith("INDUSTRY")) do
		pcall(function()
			local c = api.engine.getComponent(e, api.type.ComponentType.INDUSTRY).construction
			pcall(function()
				local top = api.engine.system.streetConnectorSystem.getConstructionEntityForSubconstruction(c)
				if type(top) == "number" and top >= 0 then c = top end
			end)
			if type(c) == "number" and c >= 0 and not had[c] then had[c] = true; cons[#cons + 1] = c end
		end)
	end
	table.sort(cons)
	local want = #cons > 0 and (tonumber(os.getenv("MPFEVER_EXTEND_N") or "") or 4) or 0
	for k = 1, want do uiRequest("makeCreateIndustryExtendProposalCmd", { n = 3, cons[(k - 1) % #cons + 1], 0, 1 }) end
	AUTO.results[1] = want .. " industry extends sent at t=" .. tostring(gameTime()) .. (G.session.pauseAt and " (paused)" or " (not paused)")
		.. ", EXTENDCOUNT=" .. tostring(os.getenv("MPFEVER_EXTENDCOUNT"))
	log("AUTOTEST extend: " .. AUTO.results[1])
	G.waits[#G.waits + 1] = { at = G.frames + 300, fn = autoFinish }
end

-- A street segment beside a junction with traffic lights replaced as the game's windows replace one (MPFEVER_SCENARIO=cfgjunction
-- with MPFEVER_PAUSED=1, host; issue #131: the tunnel window's build in a pause, rebuilt in a script form that removed the
-- junction's configuration and gave none back, crashed the host): the game's own proposal (api.engine.util.proposal.replaceSegment,
-- whose list removes the configurations of the segment's nodes and gives them again, as createBridgeOrTunnelProposal does), sent
-- as a window sends it. MPFEVER_CFGJ_N (1) segments, each beside another junction. The log shows "node configs given again" and
-- no game stops (MPFEVER_CFGREADD=0 on every game: the crash of #131)
H.cfgjunction = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	local want = tonumber(os.getenv("MPFEVER_CFGJ_N") or "") or 1
	local segmap = api.engine.system.streetSystem.getNode2SegmentMap()
	local CT = api.type.ComponentType
	local function plainStreet(s)
		local be = api.engine.getComponent(s, CT.BASE_EDGE)
		local st = api.engine.getComponent(s, CT.BASE_EDGE_STREET)
		return be and st and be.type == 0 and #be.objects == 0
	end
	local function lightsOf()
		local l = R.entitiesWith("BASE_NODE_TRAFFIC_LIGHT")
		if #l == 0 then
			for _, nd in ipairs(R.allNodes()) do
				pcall(function() if api.engine.getComponent(nd, CT.BASE_NODE_TRAFFIC_LIGHT) then l[#l + 1] = nd end end)
			end
		end
		table.sort(l)
		return l
	end
	-- the segment replaced beside each junction with traffic lights
	local function replaceBeside(lights)
		local sent = 0
		for _, nd in ipairs(lights) do
			if sent >= want then break end
			local segs = {}
			pcall(function() for _, s in ipairs(segmap[nd] or {}) do segs[#segs + 1] = s end end)
			table.sort(segs)
			for _, s in ipairs(segs) do
				local ok, why = pcall(function()
					if not plainStreet(s) then error("not a plain street") end
					local prop = api.engine.util.proposal.replaceSegment(s)
					local sp = prop.proposal
					local add, rm = #sp.nodeConfigsToAdd, #sp.nodeConfigsToRemove
					if add == 0 or rm == 0 then error("no node configuration in its proposal (" .. add .. "/" .. rm .. ")") end
					local ctx = api.type.Context.new()
					ctx.player = api.engine.util.getPlayer()
					uiRequest("makeWorldBuildProposalCmd", { n = 4, C.marshal(prop), C.marshal(ctx), false, true })
					return "segment " .. s .. " beside junction " .. nd .. " replaced (configurations " .. rm .. " removed, " .. add .. " given)"
				end)
				if ok then
					sent = sent + 1
					AUTO.results[#AUTO.results + 1] = why
					log("AUTOTEST cfgjunction: " .. why .. " at t=" .. tostring(gameTime()) .. (G.session.pauseAt and " (paused)" or " (not paused)"))
					break
				end
			end
		end
		if sent == 0 then AUTO.results[#AUTO.results + 1] = "no street segment beside a junction with traffic lights (" .. #lights .. " junctions)" end
		log("AUTOTEST cfgjunction: " .. sent .. " sent, CFGREADD=" .. tostring(os.getenv("MPFEVER_CFGREADD")))
		G.waits[#G.waits + 1] = { at = G.frames + 600, fn = autoFinish }
	end
	local lights = lightsOf()
	if #lights > 0 then replaceBeside(lights) return end
	-- none in this world: traffic lights put on a street junction first (the game's own proposal, as the node window does), then
	-- the segment replaced beside it once they are there
	local nodes = {}
	for nd, segs in pairs(segmap) do
		pcall(function()
			if #segs >= 3 and api.engine.getComponent(nd, CT.BASE_NODE_CONFIG) then
				local all = true
				for _, s in ipairs(segs) do if not plainStreet(s) then all = false end end
				if all then nodes[#nodes + 1] = nd end
			end
		end)
	end
	table.sort(nodes)
	local put = {}
	for _, nd in ipairs(nodes) do
		if #put >= want then break end
		local ok, err = pcall(function()
			local cfg = api.engine.getComponent(nd, CT.BASE_NODE_CONFIG)
			local tl = cfg.trafficLightConfig:clone()
			local prop = api.engine.util.proposal.createTrafficLightProposal(nd, tl, api.type.enum.TrafficLightPreference.YES)
			uiRequest("makeWorldBuildProposalCmd", { n = 4, C.marshal(prop), nil, false, true })
		end)
		if ok then put[#put + 1] = nd else log("AUTOTEST cfgjunction: traffic lights on " .. nd .. " refused: " .. shortErr(err)) end
	end
	AUTO.results[#AUTO.results + 1] = "no junction with traffic lights: lights asked on " .. #put .. " of " .. #nodes .. " street junctions (" .. table.concat(put, ",") .. ")"
	log("AUTOTEST cfgjunction: " .. AUTO.results[#AUTO.results])
	local tries = 0
	local function later()
		tries = tries + 1
		local have = {}
		for _, nd in ipairs(put) do pcall(function() if api.engine.getComponent(nd, CT.BASE_NODE_TRAFFIC_LIGHT) then have[#have + 1] = nd end end) end
		if #have > 0 or tries >= 20 then
			AUTO.results[#AUTO.results + 1] = "traffic lights there on " .. #have .. " junction(s) after " .. tries .. " look(s)"
			replaceBeside(have)
		else
			G.waits[#G.waits + 1] = { at = G.frames + 60, fn = later }
		end
	end
	G.waits[#G.waits + 1] = { at = G.frames + 120, fn = later }
end

-- (0.8.16, Discord: yöyö "can't change any traffic lights phase") A junction's traffic light phases changed as its window does
-- (MPFEVER_SCENARIO=tlphase): the host takes the first junction with traffic lights (lights put on a street junction first when
-- there is none), sets its first phase's duration to MPFEVER_TLPHASE_DURATION (37) with the game's own proposal
-- (createTrafficLightProposal, userModifiedTrafficLightStates), and reads it back; the client reads the same junction's first
-- phase. Both games must read the new duration (the session's checks then compare the rest).
H.tlphase = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	local CT = api.type.ComponentType
	local want = tonumber(os.getenv("MPFEVER_TLPHASE_DURATION") or "") or 37
	local function say(t) log("AUTOTEST tlphase: " .. t); AUTO.results[#AUTO.results + 1] = "tlphase " .. C.ROLE .. ": " .. t end
	local function lights()
		local l = R.entitiesWith("BASE_NODE_TRAFFIC_LIGHT")
		if #l == 0 then
			for _, nd in ipairs(R.allNodes()) do
				pcall(function() if api.engine.getComponent(nd, CT.BASE_NODE_TRAFFIC_LIGHT) then l[#l + 1] = nd end end)
			end
		end
		table.sort(l)
		return l
	end
	local function phaseOf(nd)
		local d, n = nil, 0
		pcall(function()
			local cfg = api.engine.getComponent(nd, CT.BASE_NODE_CONFIG)
			n = #cfg.trafficLightConfig.states
			d = cfg.trafficLightConfig.states[1].duration
		end)
		return d, n
	end
	local ok, err = pcall(function()
		local l = lights()
		if C.ROLE ~= "host" then
			if #l == 0 then say("no junction with traffic lights here"); return autoFinish() end
			local d, n = phaseOf(l[1])
			say("junction " .. l[1] .. ": " .. n .. " phase(s), the first lasts " .. tostring(d))
			return autoFinish()
		end
		local function edit(nd)
			local cfg = api.engine.getComponent(nd, CT.BASE_NODE_CONFIG)
			local tl = cfg.trafficLightConfig:clone()
			local states = tl.states
			if #states == 0 then error("no phase") end
			local s1 = states[1]
			local before = s1.duration
			s1.duration = want
			states[1] = s1
			tl.states = states
			local prop = api.engine.util.proposal.createTrafficLightProposal(nd, tl, api.type.enum.TrafficLightPreference.YES)
			uiRequest("makeWorldBuildProposalCmd", { n = 4, C.marshal(prop), nil, false, true })
			say("junction " .. nd .. ": first phase " .. tostring(before) .. " -> " .. want .. " asked (" .. #states .. " phases)")
			G.waits[#G.waits + 1] = { at = G.frames + 600, fn = function()
				local d, n = phaseOf(nd)
				say("junction " .. nd .. ": " .. n .. " phase(s), the first lasts " .. tostring(d))
				autoFinish()
			end }
		end
		if #l > 0 then return edit(l[1]) end
		-- (none: lights put on a street junction of three plain streets first, as the node window does)
		local segmap = api.engine.system.streetSystem.getNode2SegmentMap()
		local nodes = {}
		for nd, segs in pairs(segmap) do if #segs >= 3 then nodes[#nodes + 1] = nd end end
		table.sort(nodes)
		for _, nd in ipairs(nodes) do
			local okL = pcall(function()
				local cfg = api.engine.getComponent(nd, CT.BASE_NODE_CONFIG)
				local prop = api.engine.util.proposal.createTrafficLightProposal(nd, cfg.trafficLightConfig:clone(), api.type.enum.TrafficLightPreference.YES)
				uiRequest("makeWorldBuildProposalCmd", { n = 4, C.marshal(prop), nil, false, true })
			end)
			if okL then
				say("no junction with traffic lights: lights asked on " .. nd)
				local tries = 0
				local function later()
					tries = tries + 1
					local okT, has = pcall(function() return api.engine.getComponent(nd, CT.BASE_NODE_TRAFFIC_LIGHT) ~= nil end)
					if okT and has then return edit(nd) end
					if tries >= 20 then say("the lights never came on " .. nd); return autoFinish() end
					G.waits[#G.waits + 1] = { at = G.frames + 60, fn = later }
				end
				G.waits[#G.waits + 1] = { at = G.frames + 120, fn = later }
				return
			end
		end
		say("no street junction for traffic lights")
		autoFinish()
	end)
	if not ok then say("error " .. tostring(err)); autoFinish() end
end

-- (0.7.15, issue #174) Two pieces of one street junction replaced at once, both from the world before either (MPFEVER_SCENARIO=
-- stalecfg, host), as Town Transit Planner puts its stops on town streets: each made by the game's replaceSegment, with its node
-- configurations, in a SimpleProposal, both sent in the same frame. The second's configuration of the junction names the piece the
-- first replaces: refused on every game (mod.log "refused on every game: its node configuration"), no game stops.
-- MPFEVER_STALECFG=0 on every game: the engine is given it, as in #174
H.stalecfg = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	local CT = api.type.ComponentType
	local segmap = api.engine.system.streetSystem.getNode2SegmentMap()
	local function plainStreet(s)
		local be = api.engine.getComponent(s, CT.BASE_EDGE)
		local st = api.engine.getComponent(s, CT.BASE_EDGE_STREET)
		return be and st and be.type == 0 and #be.objects == 0
	end
	local function piece(s)
		local v = api.engine.util.proposal.replaceSegment(s).proposal
		local sp = api.type.SimpleProposal.new()
		sp.streetProposal.edgesToRemove = { s }
		sp.streetProposal.edgesToAdd = { v.addedSegments[1] }
		local add, rm = {}, {}
		for i = 1, #v.nodeConfigsToAdd do add[#add + 1] = v.nodeConfigsToAdd[i] end
		for i = 1, #v.nodeConfigsToRemove do rm[#rm + 1] = v.nodeConfigsToRemove[i] end
		if #add > 0 then sp.streetProposal.nodeConfigsToAdd = add end
		if #rm > 0 then sp.streetProposal.nodeConfigsToRemove = rm end
		return sp, #add
	end
	local nodes = {}
	for nd, segs in pairs(segmap) do
		pcall(function()
			if #segs >= 3 and api.engine.getComponent(nd, CT.BASE_NODE_CONFIG) then
				local n = 0
				for _, s in ipairs(segs) do if plainStreet(s) then n = n + 1 end end
				if n >= 2 then nodes[#nodes + 1] = nd end
			end
		end)
	end
	table.sort(nodes)
	local sent = nil
	for _, nd in ipairs(nodes) do
		local ok, why = pcall(function()
			local segs = {}
			for _, s in ipairs(segmap[nd]) do if plainStreet(s) then segs[#segs + 1] = s end end
			table.sort(segs)
			local a, na = piece(segs[1])
			local b, nb = piece(segs[2])
			if na == 0 or nb == 0 then error("no node configuration") end
			local mb = C.marshal(b)
			local s = C.staleNodeConfig(mb, { [segs[1]] = true }, function() return true end)
			if not (s and s.seg == segs[1]) then error("the second's configurations do not name the first piece") end
			local ctx = api.type.Context.new()
			ctx.player = api.engine.util.getPlayer()
			uiRequest("makeWorldBuildProposalCmd", { n = 4, C.marshal(a), C.marshal(ctx), false, false })
			uiRequest("makeWorldBuildProposalCmd", { n = 4, mb, C.marshal(ctx), false, false })
			return "pieces " .. segs[1] .. " and " .. segs[2] .. " of junction " .. nd .. " replaced at once (the second's configuration of node "
				.. tostring(s.node) .. " names " .. segs[1] .. ")"
		end)
		if ok then sent = why break end
	end
	AUTO.results[#AUTO.results + 1] = sent or ("no street junction with two plain pieces whose proposals name each other (" .. #nodes .. " junctions)")
	log("AUTOTEST stalecfg: " .. AUTO.results[#AUTO.results] .. " at t=" .. tostring(gameTime()) .. ", STALECFG=" .. tostring(os.getenv("MPFEVER_STALECFG")))
	G.waits[#G.waits + 1] = { at = G.frames + 600, fn = autoFinish }
end

-- A train station edited again and again, as the module tool does (MPFEVER_SCENARIO=stationedit, host; issue #82: the frame
-- rate fell with every module added to a train station): the station with the most modules replaced by itself
-- MPFEVER_STATIONEDIT_N times (6), 10 s apart. Each round tells the interface's frame rate, the simulation state's size and what
-- reading it costs. MPFEVER_KEEPOUT=1: the captures keep their proposals, as before 0.5.3 and without a lobby before 0.5.4.
H.stationedit = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	local function say(t) log("AUTOTEST stationedit " .. t); AUTO.results[#AUTO.results + 1] = t end
	if C.ROLE ~= "host" then say("host only"); return autoFinish() end
	local function pickStation()
		local pick, pc, best = nil, nil, -1
		for _, e in ipairs(R.entitiesWith("CONSTRUCTION")) do
			local okc, c = pcall(function() return api.engine.getComponent(e, api.type.ComponentType.CONSTRUCTION) end)
			if okc and c and tostring(c.fileName):find("stations/rail/", 1, true) then
				local n = 0
				pcall(function() for _ in pairs(c.params.modules) do n = n + 1 end end)
				if n > best then pick, pc, best = e, c, n end
			end
		end
		return pick, pc, best
	end
	local function measure()
		local state = G.stateObj
		local st = state:get() or {}
		local withArgs = 0
		for _, o in ipairs(st.out or {}) do if o.args then withArgs = withArgs + 1 end end
		local c0 = os.clock()
		for _ = 1, 5 do state:get() end
		return #C.ser(st), (os.clock() - c0) / 5 * 1000, #(st.out or {}), withArgs
	end
	-- (MPFEVER_STATIONEDIT_SOLO=1: the simulation told « no lobby » as H.solo does; its captures must stop)
	if os.getenv("MPFEVER_STATIONEDIT_SOLO") == "1" then toSim("solo", { on = true }) end
	local rounds = tonumber(os.getenv("MPFEVER_STATIONEDIT_N") or "") or 6
	local k = 0
	local f0, t0 = G.frames, os.clock()
	local function round()
		local fps = (G.frames - f0) / math.max(0.001, os.clock() - t0)
		local size, getMs, nOut, withArgs = measure()
		say(string.format("round %d: interface %.1f fps, state %d bytes, state:get() %.2f ms, captures %d (%d with their proposal)", k, fps, size, getMs, nOut, withArgs))
		if k >= rounds then return autoFinish() end
		k = k + 1
		local pick, pc, nmod = pickStation()
		if not pick then say("no train station"); return autoFinish() end
		local okp, errp = pcall(function()
			local params = C.plain(C.marshal(pc.params))
			local P = api.engine.util.proposal.createProposalReplaceConstruction(pick, params)
			deferredSend(G.wbp(P, playerContext(), false, true), function(res, success)
				log("AUTOTEST stationedit build " .. k .. ": " .. tostring(success))
			end)
		end)
		if k == 1 then say("station " .. pick .. " '" .. tostring(pc.fileName) .. "', " .. nmod .. " modules") end
		if not okp then say("edit failed " .. shortErr(errp)) end
		f0, t0 = G.frames, os.clock()
		G.waits[#G.waits + 1] = { at = G.frames + 600, fn = round }
	end
	G.waits[#G.waits + 1] = { at = G.frames + 300, fn = function() f0, t0 = G.frames, os.clock(); G.waits[#G.waits + 1] = { at = G.frames + 300, fn = round } end }
end

-- (0.8.14) A train station's edit that carries a signal on one of the station's own new tracks, as the module tool's build of a
-- station whose tracks have signals (From-Hellscream:235, 2026-11-15) and the rail depot laid over a signalled track (Holzi#1:137)
-- (MPFEVER_SCENARIO=conedgeobj; MPFEVER_CONEO_ROLE=client: the client builds and the host replays, else the host builds;
-- MPFEVER_CONEO_N rounds, 2, 10 s apart, the second on the station the first left). The station's replacement is the engine's own
-- (createProposalReplaceConstruction, as H.stationedit); the signal is the engine's conversion of a script's signal on a copy of
-- that track (a script cannot write a native object's model), put on the track by the tool's placeholder. Every game must build it
-- with the signal ("edge objects here 1, originator 1" on the replaying game) and stay in sync.
H.conedgeobj = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	local function say(t) log("AUTOTEST conedgeobj " .. t); AUTO.results[#AUTO.results + 1] = t end
	local role = os.getenv("MPFEVER_CONEO_ROLE") or "host"
	if C.ROLE ~= role then say("not this game's turn (" .. role .. " builds)"); return autoFinish() end
	local rounds = tonumber(os.getenv("MPFEVER_CONEO_N") or "") or 2
	local k = 0
	local function round()
		if k >= rounds then return autoFinish() end
		k = k + 1
		local ok, err = pcall(function()
			local pick, pc, best = nil, nil, -1
			for _, e in ipairs(R.entitiesWith("CONSTRUCTION")) do
				local okc, c = pcall(function() return api.engine.getComponent(e, api.type.ComponentType.CONSTRUCTION) end)
				if okc and c and tostring(c.fileName):find("stations/rail/", 1, true) then
					local n = 0
					pcall(function() for _ in pairs(c.params.modules) do n = n + 1 end end)
					if n > best then pick, pc, best = e, c, n end
				end
			end
			if not pick then error("no train station") end
			local params = C.plain(C.marshal(pc.params))
			local P = api.engine.util.proposal.createProposalReplaceConstruction(pick, params)
			local st = P.proposal
			local segs, bi, blen = {}, nil, -1
			for i = 1, #st.addedSegments do
				segs[i] = st.addedSegments[i]
				local s = segs[i]
				local t = s.comp.tangent0
				local len = math.sqrt(t.x * t.x + t.y * t.y + t.z * t.z)
				if s.type == 1 and #s.comp.objects == 0 and len > blen then bi, blen = i, len end
			end
			if not bi then error("no track among the station's " .. #st.addedSegments .. " new segments") end
			local sid = segs[bi].entity
			-- (the station's own tracks as the module tool's build names them, Holzi#1:137 and From-Hellscream:235: the template
			-- infrastructure/track/simple/simple.street_template, which makes them the construction's own segments; the engine's
			-- replacement names them otherwise. MPFEVER_CONEO_KEEPTPL=1: its own template)
			local tpl0 = tostring(segs[bi].comp.roadTemplate)
			if os.getenv("MPFEVER_CONEO_KEEPTPL") ~= "1" then
				local s0 = segs[bi]
				local c0 = s0.comp
				c0.roadTemplate = "::/infrastructure/track/simple/simple.street_template"
				s0.comp = c0
				segs[bi] = s0
			end
			say("round " .. k .. ": the track's template " .. tpl0 .. " -> " .. tostring(segs[bi].comp.roadTemplate))
			-- the engine's own signal: a script's signal on a copy of that track, converted by a dry run the engine refuses
			-- (G.eoDryRun, as the replays do), the track and its nodes as plain tables
			local mst = { addedSegments = { C.marshal(segs[bi]) }, addedNodes = {} }
			for i = 1, #st.addedNodes do mst.addedNodes[i] = C.marshal(st.addedNodes[i]) end
			mst.edgeObjectsToAdd = { { model = "infrastructure/signal/signal_path_a.con", segmentEntity = sid, param = 0.5, left = true, oneWay = false } }
			local okD, dry = pcall(G.eoDryRun, { proposal = mst })
			if not (okD and dry) then
				local keys = {}
				pcall(function() for kk in pairs(mst.addedSegments[1]) do keys[#keys + 1] = tostring(kk) end end)
				error("dry run not made (" .. shortErr(dry) .. "; the track's fields: " .. table.concat(keys, ",") .. ")")
			end
			local kk = k
			G.gateDryNext = true
			replaySend(dry, function(res, success)
				if success then say("round " .. kk .. ": the dry run was built instead of refused"); return end
				local okB, errB = pcall(function()
					local conv = res.proposal.proposal
					if #conv.edgeObjectsToAdd < 1 then error("the engine converted no signal") end
					local eo = conv.edgeObjectsToAdd[1]
					local side = 2
					pcall(function() side = conv.addedSegments[1].comp.objects[1][2] end)
					eo.segmentEntity = sid
					pcall(function() eo.resultEntity = -400000000 end)
					pcall(function() eo.playerEntity = api.engine.util.getPlayer() end)
					local s = segs[bi]
					local c = s.comp
					c.objects = { { -400000000, side } }
					s.comp = c
					segs[bi] = s
					st.addedSegments = segs
					st.edgeObjectsToAdd = { eo }
					P.proposal = st
					say("round " .. kk .. ": station " .. pick .. " '" .. tostring(pc.fileName) .. "' (" .. best .. " modules) edited with a signal on its new track " .. sid .. " of " .. #segs)
					local keep = res   -- (the converted signal lives in that result until the build is made)
					deferredSend(G.wbp(P, playerContext(), false, true), function(res2, success2)
						local why = ""
						if not success2 then pcall(function() why = C.ser(C.marshal(res2.resultProposalData.errorState.messages)) end) end
						say("round " .. kk .. " build: " .. (success2 and "BUILT" or ("refused " .. why)) .. (keep and "" or ""))
					end)
				end)
				if not okB then say("round " .. kk .. " failed after the dry run: " .. shortErr(errB)) end
			end)
		end)
		if not ok then say("round " .. k .. " failed: " .. shortErr(err)) end
		G.waits[#G.waits + 1] = { at = G.frames + 600, fn = round }
	end
	G.waits[#G.waits + 1] = { at = G.frames + 300, fn = round }
end

-- The edit of a construction sent by a window, as the Drive-in Warehouses mod sends a warehouse's goods (MPFEVER_SCENARIO=uiedit,
-- host): the engine's replacement of a warehouse (else of a station or a depot of a player) with its settings, captured as the
-- interface hook captures it. Every game must replay it (G.uiEdit) and stay in sync. MPFEVER_UIEDIT_FILE: part of the file name.
H.uiedit = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	local function say(t) log("AUTOTEST uiedit " .. t); AUTO.results[#AUTO.results + 1] = t end
	if C.ROLE ~= "host" then say("host only"); return autoFinish() end
	local want = os.getenv("MPFEVER_UIEDIT_FILE")
	local pick, pc, rank = nil, nil, 99
	for _, e in ipairs(R.entitiesWith("CONSTRUCTION")) do
		local okc, c = pcall(function() return api.engine.getComponent(e, api.type.ComponentType.CONSTRUCTION) end)
		if okc and c then
			local f = tostring(c.fileName)
			local r = (want and f:find(want, 1, true)) and 0 or (f:find("warehouses/", 1, true) and 1) or ((f:find("station", 1, true) or f:find("depot", 1, true)) and R.ownerOf(e) and 2) or 99
			if r < rank then pick, pc, rank = e, c, r end
		end
	end
	if not pick then say("no construction to edit"); return autoFinish() end
	local ok, err = pcall(function()
		local params = C.plain(C.marshal(pc.params))
		params.upgrade = true
		local P = api.engine.util.proposal.createProposalReplaceConstruction(pick, params)
		local ctx = api.type.Context.new()
		ctx.checkTerrainAlignment = true
		ctx.cleanupStreetGraph = true
		ctx.gatherBuildings = true
		ctx.gatherFields = true
		ctx.player = api.engine.util.getPlayer()
		local margs = { n = 4, C.marshal(P), C.marshal(ctx), false, true }
		say("edit of " .. tostring(pc.fileName) .. " (construction " .. pick .. "): " .. #P.toAdd .. " added, " .. #P.toRemove .. " removed, sent as a window's command")
		local cons0 = #R.entitiesWith("CONSTRUCTION")
		uiRequest("makeWorldBuildProposalCmd", margs)
		G.waits[#G.waits + 1] = { at = G.frames + 600, fn = function()
			say("constructions " .. cons0 .. " -> " .. #R.entitiesWith("CONSTRUCTION"))
			autoFinish()
		end }
	end)
	if not ok then say("failed " .. shortErr(err)); autoFinish() end
end

-- Several purchases at once (issue #35): four copies of a vehicle requested in the same frame, so stamped at the same step;
-- MPFEVER_BUYBUILD=1: with a held road build at the same time, so that the games stand still around the purchases' step.
-- Every game must create them at the same steps (one per step) and with the same ids
-- Purchases all the time (MPFEVER_SCENARIO=buystorm, tests of #109, best with MPFEVER_TOGETHER=1 and x4): a copy of a vehicle
-- with a depot bought every MPFEVER_STORM_FRAMES frames (90) for MPFEVER_STORM_SECONDS (600), the oldest of this game's purchases
-- sold when more than MPFEVER_STORM_KEEP (6) wait. Every purchase's result ("action ... result after ...: entity E") must be
-- the same entity on every game (compare with idcmp.py)
H.buystorm = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	local ok, err = pcall(function()
		local me = api.engine.util.getPlayer()
		local pick = nil
		for _, v in ipairs(R.entitiesWith("TRANSPORT_VEHICLE")) do
			local tv = api.engine.getComponent(v, api.type.ComponentType.TRANSPORT_VEHICLE)
			if not pick and tv and type(tv.depot) == "number" and tv.depot >= 0 and api.engine.entityExists(tv.depot)
				and (G.cmode ~= "separate" or R.ownerOf(v) == me) then pick = { v = v, tv = tv } end
		end
		if not pick then AUTO.results[#AUTO.results + 1] = "buystorm: no vehicle with a depot"; return autoFinish() end
		local had = {}
		for _, v in ipairs(R.entitiesWith("TRANSPORT_VEHICLE")) do had[v] = true end
		local every = tonumber(os.getenv("MPFEVER_STORM_FRAMES") or "") or 90
		local keep = tonumber(os.getenv("MPFEVER_STORM_KEEP") or "") or 6
		local stop = G.frames + 60 * (tonumber(os.getenv("MPFEVER_STORM_SECONDS") or "") or 600)
		local st = { bought = 0, sold = 0, mine = {} }
		-- (the vehicle's configuration marshalled once: the component read at the start is not to be read again later, a copy
		-- of a stale one was a vehicle without carriers, "Invalid number of carriers", and the notifications' script stopped)
		local cfg, depot = C.marshal(pick.tv.transportVehicleConfig), pick.tv.depot
		log("AUTOTEST buystorm: a copy of vehicle " .. pick.v .. " every " .. every .. " frames")
		local function tick()
			if G.frames >= stop then
				local line = "buystorm: " .. st.bought .. " purchases, " .. st.sold .. " sales"
				log("AUTOTEST " .. line)
				AUTO.results[#AUTO.results + 1] = line
				return autoFinish()
			end
			pcall(function()
				-- (this game's purchases so far, oldest first: new vehicles of this company, in id order of their arrival)
				for _, v in ipairs(R.entitiesWith("TRANSPORT_VEHICLE")) do
					if not had[v] then
						had[v] = true
						if G.cmode ~= "separate" or R.ownerOf(v) == me then st.mine[#st.mine + 1] = v end
					end
				end
				-- (one company for everybody: the host alone sells, the oldest new vehicles of anyone)
				if #st.mine > keep and (G.cmode == "separate" or C.ROLE == "host") then
					local v = table.remove(st.mine, 1)
					if api.engine.entityExists(v) then uiRequest("makeVehicleSellCmd", { n = 1, [1] = { v } }); st.sold = st.sold + 1 end
				else
					uiRequest("makeVehicleBuyCmd", { n = 3, [1] = me, [2] = depot, [3] = cfg })
					st.bought = st.bought + 1
				end
			end)
			G.waits[#G.waits + 1] = { at = G.frames + every, fn = tick }
		end
		tick()
	end)
	if not ok then
		log("AUTOTEST buystorm failed: " .. tostring(err))
		AUTO.results[#AUTO.results + 1] = "buystorm error " .. tostring(err)
		autoFinish()
	end
end

H.buymany = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	local ok, err = pcall(function()
		local me = api.engine.util.getPlayer()
		local pick = nil
		for _, v in ipairs(R.entitiesWith("TRANSPORT_VEHICLE")) do
			local tv = api.engine.getComponent(v, api.type.ComponentType.TRANSPORT_VEHICLE)
			if not pick and tv and type(tv.depot) == "number" and tv.depot >= 0 and api.engine.entityExists(tv.depot)
				and (G.cmode ~= "separate" or R.ownerOf(v) == me) then pick = { v = v, tv = tv } end
		end
		if not pick then AUTO.results[#AUTO.results + 1] = "buymany: no vehicle with a depot"; return autoFinish() end
		local before = #R.entitiesWith("TRANSPORT_VEHICLE")
		for _ = 1, 4 do
			uiRequest("makeVehicleBuyCmd", { n = 3, [1] = me, [2] = pick.tv.depot, [3] = C.marshal(pick.tv.transportVehicleConfig) })
		end
		log("AUTOTEST buymany: 4 copies of vehicle " .. pick.v .. " requested at once (" .. before .. " vehicles)")
		-- (an empty build held like a tool's: every game stops around its step, which is right after the purchases')
		if os.getenv("MPFEVER_BUYBUILD") == "1" then
			pcall(function() deferredSend(G.wbp(api.type.SimpleProposal.new(), playerContext(), false, true), function() end) end)
		end
		G.waits[#G.waits + 1] = { at = G.frames + 600, fn = function()
			local line = "buymany: vehicles " .. before .. " -> " .. #R.entitiesWith("TRANSPORT_VEHICLE")
			log("AUTOTEST " .. line)
			AUTO.results[#AUTO.results + 1] = line
			autoFinish()
		end }
	end)
	if not ok then
		log("AUTOTEST buymany failed: " .. tostring(err))
		AUTO.results[#AUTO.results + 1] = "buymany error " .. tostring(err)
		autoFinish()
	end
end

-- (0.7.13, #148) Purchases the company cannot pay (MPFEVER_SCENARIO=buypoor, companies mode, MPFEVER_COMPANIES=separate; last of
-- a run: it leaves the host poor). The host gives all its money but 2.5 prices of one of its vehicles to another company, then
-- asks for 4 copies of that vehicle in one frame, as the line manager's clone does. The engine makes 2 and refuses 2, on every
-- game alike (no resync, no id taken). Each refusal's line in mod.log ends with "(not enough money: price P, company money B)"
-- and the notice is shown ("purchase refused shown" in ui_mod.log); MPFEVER_BUYMONEY=0: "nothing created", no notice, as in
-- 0.7.12. The money booked must be 2 prices: the price read (getPartPrice) is the engine's
H.buypoor = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	local function note(t) AUTO.results[#AUTO.results + 1] = t; log("AUTOTEST " .. t) end
	if C.ROLE ~= "host" then note("buypoor: host only"); return autoFinish() end
	local reg = G.co
	if not (G.cmode == "separate" and reg and G.myCo) then note("buypoor: needs MPFEVER_COMPANIES=separate"); return autoFinish() end
	local ok, err = pcall(function()
		local me = api.engine.util.getPlayer()
		local other = nil
		for _, c in ipairs(reg.list) do if c.id ~= G.myCo and c.ent and not other then other = c end end
		if not other then note("buypoor: no other company"); return autoFinish() end
		local pick = nil
		for _, v in ipairs(R.entitiesWith("TRANSPORT_VEHICLE")) do
			local tv = api.engine.getComponent(v, api.type.ComponentType.TRANSPORT_VEHICLE)
			if not pick and tv and type(tv.depot) == "number" and tv.depot >= 0 and api.engine.entityExists(tv.depot) and R.ownerOf(v) == me then
				-- (its price and its configuration read at once: the component points into the engine's storage, which a purchase
				-- moves)
				local price = 0
				local okP = pcall(function()
					local parts = tv.transportVehicleConfig.vehicles
					for i = 1, #parts do price = price + (tonumber(api.engine.util.vehicle.getPartPrice(parts[i])) or 0) end
				end)
				pick = { v = v, depot = tv.depot, cfg = C.marshal(tv.transportVehicleConfig), price = okP and math.floor(price + 0.5) or 0 }
			end
		end
		if not pick then note("buypoor: no vehicle of this company with a depot"); return autoFinish() end
		if pick.price <= 0 then note("buypoor: no price for vehicle " .. pick.v .. " (getPartPrice)"); return autoFinish() end
		local function balance() local okb, b = pcall(api.engine.util.finance.getPlayersBalance, me) return okb and b or nil end
		local function mineCount()
			local n = 0
			for _, v in ipairs(R.entitiesWith("TRANSPORT_VEHICLE")) do if R.ownerOf(v) == me then n = n + 1 end end
			return n
		end
		local function resultsSize()
			local f = C.IO.open(C.DIR .. BS .. "results.log", "rb")
			if not f then return 0 end
			local n = f:seek("end") or 0
			f:close()
			return n
		end
		local P, B0 = pick.price, balance()
		if type(B0) ~= "number" then note("buypoor: unlimited money (no balance)"); return autoFinish() end
		local gift = math.floor(B0 - 2.5 * P)
		if gift > 0 then
			uiRequest("makeScriptingSendEventCmd", { n = 4, [1] = "mpfever", [2] = "mpfever", [3] = "give", [4] = { to = other.id, amount = gift } })
		end
		log("AUTOTEST buypoor: vehicle " .. pick.v .. " costs " .. P .. ", money " .. math.floor(B0) .. ", " .. math.max(gift, 0) .. " given to company " .. other.id)
		G.waits[#G.waits + 1] = { at = G.frames + 300, fn = function()
			local B1, n0, off = balance(), mineCount(), resultsSize()
			for _ = 1, 4 do
				uiRequest("makeVehicleBuyCmd", { n = 3, [1] = me, [2] = pick.depot, [3] = C.copy(pick.cfg) })
			end
			log("AUTOTEST buypoor: 4 copies of vehicle " .. pick.v .. " requested at once, money " .. tostring(B1 and math.floor(B1)))
			G.waits[#G.waits + 1] = { at = G.frames + 600, fn = function()
				local B2, n1 = balance(), mineCount()
				-- (this game's purchases' results since the request, from results.log)
				local made, refused, money = 0, 0, 0
				pcall(function()
					local f = C.IO.open(C.DIR .. BS .. "results.log", "rb")
					if not f then return end
					f:seek("set", off)
					local s = f:read("*a") or ""
					f:close()
					for line in s:gmatch("[^" .. NL .. "]+") do
						local payload = line:match("^result" .. TAB .. "[^" .. TAB .. "]*" .. TAB .. "(.*)$")
						local r = payload and C.deser(payload)
						if type(r) == "table" and r.tok == "auto-" .. C.ROLE and r.fn == "makeVehicleBuyCmd" then
							if r.success then made = made + 1 else refused = refused + 1 end
							if r.why == "money" then money = money + 1 end
						end
					end
				end)
				local booked = (type(B1) == "number" and type(B2) == "number") and string.format("%.2f", (B1 - B2) / P) or "?"
				note("buypoor: price " .. P .. ", money " .. tostring(B1 and math.floor(B1)) .. " -> " .. tostring(B2 and math.floor(B2))
					.. " (booked " .. booked .. " prices), vehicles " .. n0 .. " -> " .. n1 .. ", made " .. made .. ", refused " .. refused
					.. " (not enough money " .. money .. ")")
				autoFinish()
			end }
		end }
	end)
	if not ok then
		note("buypoor error " .. tostring(err))
		autoFinish()
	end
end

-- Paused builds and actions of two players at once (MPFEVER_SCENARIO=pmix with MPFEVER_TOGETHER=1 and MPFEVER_PAUSED=1): the host
-- buys a vehicle every half second while the client puts stops on streets (H.dstop). Each game applied its own paused actions at
-- once and the others' when they came, the builds in their turns, so purchases and builds went in another order on each game and
-- took other entity ids (the friends' session of 2026-10-25, see G.actTurn). Every game must give the vehicles the same ids.
H.pmix = function(from, p)
	if p.role ~= C.ROLE then return end
	if C.ROLE ~= "host" then return H.dstop(from, p) end
	if AUTO.running then return end
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	local me = api.engine.util.getPlayer()
	local pick = nil
	for _, v in ipairs(R.entitiesWith("TRANSPORT_VEHICLE")) do
		local tv = api.engine.getComponent(v, api.type.ComponentType.TRANSPORT_VEHICLE)
		if not pick and tv and type(tv.depot) == "number" and tv.depot >= 0 and api.engine.entityExists(tv.depot)
			and (G.cmode ~= "separate" or R.ownerOf(v) == me) then pick = { v = v, tv = tv } end
	end
	if not pick then AUTO.results[#AUTO.results + 1] = "pmix: no vehicle with a depot"; return autoFinish() end
	local before = #R.entitiesWith("TRANSPORT_VEHICLE")
	-- (read once: a component read from the engine points into its storage, which the next vehicle bought moves; read again a
	-- second later it crashed the game)
	local depot, cfg = pick.tv.depot, C.marshal(pick.tv.transportVehicleConfig)
	local n = 0
	local function buyOne()
		n = n + 1
		uiRequest("makeVehicleBuyCmd", { n = 3, [1] = me, [2] = depot, [3] = C.copy(cfg) })
		if n < 8 then G.waits[#G.waits + 1] = { at = G.frames + 30, fn = buyOne } end
	end
	buyOne()
	log("AUTOTEST pmix: 8 copies of vehicle " .. pick.v .. ", one every 30 frames (" .. before .. " vehicles)")
	G.waits[#G.waits + 1] = { at = G.frames + 30 * 8 + 600, fn = function()
		local line = "pmix: vehicles " .. before .. " -> " .. #R.entitiesWith("TRANSPORT_VEHICLE")
		log("AUTOTEST " .. line)
		AUTO.results[#AUTO.results + 1] = line
		autoFinish()
	end }
end

-- Purchases then line assignments (issue #36, run with MPFEVER_PAUSED=1): three copies of a vehicle on a line requested at
-- once, and each new vehicle assigned to that line as soon as this game knows it, as the depot window does from the
-- purchase's callback. Every game must assign them all (an assignment that arrived before its purchase was registered on the
-- other game was skipped there, and every game reloaded)
H.buyline = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	local ok, err = pcall(function()
		local me = api.engine.util.getPlayer()
		local pick = nil
		for _, v in ipairs(R.entitiesWith("TRANSPORT_VEHICLE")) do
			local tv = api.engine.getComponent(v, api.type.ComponentType.TRANSPORT_VEHICLE)
			if not pick and tv and type(tv.depot) == "number" and tv.depot >= 0 and api.engine.entityExists(tv.depot)
				and type(tv.line) == "number" and tv.line >= 0 and (G.cmode ~= "separate" or R.ownerOf(v) == me) then
				pick = { v = v, depot = tv.depot, line = tv.line, cfg = C.marshal(tv.transportVehicleConfig) }
			end
		end
		if not pick then AUTO.results[#AUTO.results + 1] = "buyline: no vehicle with a depot on a line"; return autoFinish() end
		local known = {}
		for _, v in ipairs(R.entitiesWith("TRANSPORT_VEHICLE")) do known[v] = true end
		for _ = 1, 2 do
			uiRequest("makeVehicleBuyCmd", { n = 3, [1] = me, [2] = pick.depot, [3] = pick.cfg })
		end
		log("AUTOTEST buyline: 2 copies of vehicle " .. pick.v .. " requested, each assigned to line " .. pick.line .. " once known")
		local assigned, frames, mine = 0, 0, {}
		local function poll()
			frames = frames + 1
			for _, v in ipairs(R.entitiesWith("TRANSPORT_VEHICLE")) do
				if not known[v] and G.rev[v] then
					known[v] = true
					assigned = assigned + 1
					mine[#mine + 1] = v
					uiRequest("makeVehicleSetLineCmd", { n = 3, [1] = v, [2] = pick.line, [3] = 0 })
					log("AUTOTEST buyline: vehicle " .. v .. " (" .. tostring(G.rev[v]) .. ") assigned at frame " .. frames)
				end
			end
			if assigned >= 2 or frames > 900 then
				G.waits[#G.waits + 1] = { at = G.frames + 400, fn = function()
					local onLine = 0
					for _, v in ipairs(mine) do
						local tv = api.engine.getComponent(v, api.type.ComponentType.TRANSPORT_VEHICLE)
						if tv and tv.line == pick.line then onLine = onLine + 1 end
					end
					local line = "buyline: " .. assigned .. " bought and assigned here, " .. onLine .. " on the line"
					log("AUTOTEST " .. line)
					AUTO.results[#AUTO.results + 1] = line
					autoFinish()
				end }
			else
				G.waits[#G.waits + 1] = { at = G.frames + 1, fn = poll }
			end
		end
		G.waits[#G.waits + 1] = { at = G.frames + 1, fn = poll }
	end)
	if not ok then
		log("AUTOTEST buyline failed: " .. tostring(err))
		AUTO.results[#AUTO.results + 1] = "buyline error " .. tostring(err)
		autoFinish()
	end
end

-- A player's actions stamped for after the pause point, then that player's paused action (0.7.13, issue #168; MPFEVER_SCENARIO=
-- pauseorder, each game in its turn, the session running, best at x2): three copies of a vehicle with a depot are bought; once this
-- game knows them, the three are coloured and a pause is asked in the same frame (the colours are stamped 10 steps ahead at x2, the
-- pause comes 8 steps ahead: they wait in the queue while the game stands). In the pause two of the three are sold and a road is
-- built (it may take their ids); the third shows when its colour came. With PTPULL the colours go first, in the sale's turn ("colour
-- in the pause: applied"); MPFEVER_PTPULL=0: the sale first, the colours after the pause ("NOT applied"). The session goes on at
-- its speed at the end
H.pauseorder = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	local function say(t) log("AUTOTEST pauseorder: " .. t); AUTO.results[#AUTO.results + 1] = "pauseorder: " .. t end
	local function guard(fn)
		return function(...)
			local okg, errg = pcall(fn, ...)
			if not okg then AUTO.chain = nil; say("error " .. tostring(errg)); autoFinish() end
		end
	end
	local function waitFor(cond, frames, fn)
		local n = 0
		local poll
		poll = guard(function()
			n = n + 1
			local okc, r = pcall(cond)
			if (okc and r) or n > frames then return fn((okc and r) and true or false) end
			G.waits[#G.waits + 1] = { at = G.frames + 1, fn = poll }
		end)
		G.waits[#G.waits + 1] = { at = G.frames + 1, fn = poll }
	end
	local RED = { x = 0.95, y = 0.05, z = 0.6 }
	local function red(v)
		local okc, c = pcall(function()
			local cc = api.engine.getComponent(v, api.type.ComponentType.COLOR)
			return cc and cc.color and { x = cc.color.x, y = cc.color.y, z = cc.color.z } or nil
		end)
		return okc and c ~= nil and math.abs(c.x - RED.x) < 0.01 and math.abs(c.y - RED.y) < 0.01 and math.abs(c.z - RED.z) < 0.01
	end
	local function what(e)
		local okw, w = pcall(function()
			if not api.engine.entityExists(e) then return "gone" end
			if api.engine.getComponent(e, api.type.ComponentType.TRANSPORT_VEHICLE) then return "a vehicle" .. (red(e) and " with the colour" or "") end
			if api.engine.getComponent(e, api.type.ComponentType.BASE_EDGE) then return "a segment" end
			if api.engine.getComponent(e, api.type.ComponentType.BASE_NODE) then return "a node" end
			return "another entity"
		end)
		return okw and w or "?"
	end
	guard(function()
		if G.session.pauseAt ~= nil then say("the session is paused already: inconclusive (run it with the session running)"); return autoFinish() end
		local speed = math.max(1, math.min(4, tonumber(G.session.speed) or 1))
		local me = api.engine.util.getPlayer()
		local pick = nil
		for _, v in ipairs(R.entitiesWith("TRANSPORT_VEHICLE")) do
			local tv = api.engine.getComponent(v, api.type.ComponentType.TRANSPORT_VEHICLE)
			if not pick and tv and type(tv.depot) == "number" and tv.depot >= 0 and api.engine.entityExists(tv.depot)
				and (G.cmode ~= "separate" or R.ownerOf(v) == me) then
				pick = { v = v, depot = tv.depot, cfg = C.marshal(tv.transportVehicleConfig) }
			end
		end
		if not pick then say("no vehicle with a depot"); return autoFinish() end
		local known = {}
		for _, v in ipairs(R.entitiesWith("TRANSPORT_VEHICLE")) do known[v] = true end
		for _ = 1, 3 do uiRequest("makeVehicleBuyCmd", { n = 3, [1] = me, [2] = pick.depot, [3] = C.copy(pick.cfg) }) end
		log("AUTOTEST pauseorder: 3 copies of vehicle " .. pick.v .. " requested (x" .. speed .. ")")
		local mine = {}
		waitFor(function()
			for _, v in ipairs(R.entitiesWith("TRANSPORT_VEHICLE")) do
				if not known[v] and G.rev[v] then known[v] = true; mine[#mine + 1] = v end
			end
			return #mine >= 3
		end, 900, function(got)
			if not got then say("only " .. #mine .. " of the 3 vehicles bought"); return autoFinish() end
			table.sort(mine)
			-- (the three colours and the pause in one frame. The colours are stamped beyond the pause point as in #168, where the other
			-- game's tool lead had raised this game's stamp floor 22 steps ahead: here the floor is raised the same way, test only)
			G.stampFloor = math.max(G.stampFloor or 0, gameTime() + 40 * STEP)
			for i = 1, 3 do uiRequest("makeEntitySetColorCmd", { n = 2, [1] = mine[i], [2] = C.marshal(api.type.Vec3f.new(RED.x, RED.y, RED.z)) }) end
			C.appendFile(C.DIR .. BS .. "ui.log", C.line("speed_req", { speed = 0 }))
			local S = stampFor(gameTime())
			log("AUTOTEST pauseorder: vehicles " .. mine[1] .. ", " .. mine[2] .. ", " .. mine[3] .. " coloured, pause asked")
			waitFor(function() return G.session.pauseAt ~= nil end, 600, function(got2)
				if not got2 then say("no pause came in 10 s"); return autoFinish() end
				local T = G.session.pauseAt
				say("colours stamped for t=" .. tostring(S) .. ", pause point t=" .. tostring(T) .. (S > T and " (in flight: S>T)" or " (NOT in flight: S<=T, inconclusive)"))
				waitFor(function() return gameSpeed() == 0 and gameTime() >= T end, 1800, function(got3)
					if not got3 then say("the game did not stop at the pause point"); return autoFinish() end
					uiRequest("makeVehicleSellCmd", { n = 1, [1] = { mine[1], mine[2] } })
					log("AUTOTEST pauseorder: vehicles " .. mine[1] .. " and " .. mine[2] .. " sold in the pause, " .. mine[3] .. " kept")
					waitFor(function() return not api.engine.entityExists(mine[1]) end, 900, function(got4)
						if not got4 then say("the sale was not applied in 15 s") end
						say("kept vehicle's colour in the pause: " .. (red(mine[3]) and "applied" or "NOT applied"))
						-- (a road in the pause, see runNewRoad: it may take the sold vehicles' ids; then the session goes on)
						local saved = AUTO.results
						AUTO.chain = guard(function()
							local road = AUTO.results
							AUTO.results = saved
							for _, l in ipairs(road) do AUTO.results[#AUTO.results + 1] = l end
							AUTO.running = true
							C.appendFile(C.DIR .. BS .. "ui.log", C.line("speed_req", { speed = speed }))
							G.waits[#G.waits + 1] = { at = G.frames + 600, fn = guard(function()
								say("kept vehicle's colour after the pause: " .. (red(mine[3]) and "applied" or "NOT applied")
									.. "; the sold vehicles' ids: " .. mine[1] .. " " .. what(mine[1]) .. ", " .. mine[2] .. " " .. what(mine[2]))
								autoFinish()
							end) }
						end)
						local okR, errR = pcall(runNewRoad, p)
						if not okR then
							say("road error " .. tostring(errR))
							local f = AUTO.chain
							AUTO.chain = nil
							if f then f() end
						end
					end)
				end)
			end)
		end)
	end)()
end

-- Double slip scenario (issue #26): the node window's build, which holds nothing but a node configuration, sent through the
-- same request path; then every game must have the switch
H.dslip = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	local ok, err = pcall(function()
		AUTO.running = true
		AUTO.results = {}
		AUTO.points = {}
		-- a track node with 4 track segments (a crossing), the host and the client each take another one
		local map = api.engine.system.streetSystem.getNode2SegmentMap()
		-- (else a track switch: the flag is a field of the node's configuration either way)
		local cands, switches = {}, {}
		for n, segs in pairs(map) do
			local k, tracks = 0, 0
			pcall(function() k = #segs end)
			if k >= 3 then
				for i = 1, k do
					-- (a track segment: no street component)
					if not api.engine.getComponent(segs[i], api.type.ComponentType.BASE_EDGE_STREET) then tracks = tracks + 1 end
				end
				if tracks == 4 and k == 4 then cands[#cands + 1] = n elseif tracks == k then switches[#switches + 1] = n end
			end
		end
		if #cands == 0 then cands = switches end
		table.sort(cands)
		local node = cands[(C.ROLE == "host") and 1 or 2] or cands[1]
		if not node then AUTO.results[#AUTO.results + 1] = "dslip: no track crossing"; return autoFinish() end
		local function flag()
			local v = "none"
			pcall(function()
				local nc = api.engine.getComponent(node, api.type.ComponentType.BASE_NODE_CONFIG)
				if nc then v = tostring(nc.doubleSlipSwitch) end
			end)
			return v
		end
		local before = flag()
		local cfg = { entity = node, comp = { doubleSlipSwitch = true, laneConnections = {}, crosswalks = {}, trafficLightPreference = 1,
			trafficLightConfig = { trafficLightType = -1, states = {} }, userModifiedTrafficLightStates = false } }
		local proposal = { streetProposal = { nodeConfigsToAdd = { cfg }, nodeConfigsToRemove = (before ~= "none") and { node } or nil } }
		uiRequest("makeWorldBuildProposalCmd", { n = 4, [1] = proposal, [3] = false, [4] = true })
		log("AUTOTEST dslip on node " .. node .. " (" .. #cands .. " crossings), switch before " .. before)
		G.waits[#G.waits + 1] = { at = G.frames + 400, fn = function()
			local line = "dslip node " .. node .. ": switch " .. before .. " -> " .. flag()
			log("AUTOTEST " .. line)
			AUTO.results[#AUTO.results + 1] = line
			autoFinish()
		end }
	end)
	if not ok then
		log("AUTOTEST dslip failed: " .. tostring(err))
		AUTO.results[#AUTO.results + 1] = "dslip error " .. tostring(err)
		autoFinish()
	end
end

-- Loan scenario: the player takes the first loan on offer, through the same request path as the loan window
local runLoan
runLoan = function(p)
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	local availed = nil
	if G.myCo and G.myCo ~= 1 and (G.loanFile or "") == "" and (AUTO.loanWait or 0) < 20 then
		-- (the company's loans are created by the first simulation step that sees the company)
		AUTO.loanWait = (AUTO.loanWait or 0) + 1
		G.waits[#G.waits + 1] = { at = G.frames + 60, fn = function() runLoan(p) end }
		return
	end
	if G.myCo and G.myCo ~= 1 and G.loanFile and G.loanFile ~= "" then
		local view = C.deser(G.loanFile)
		availed = view and view.availableLoans and view.availableLoans[1]
	else
		local ok, tbl = pcall(function()
			local e = api.engine.system.gameScriptSystem.getEntityForGameScript("::/game_mechanics/finance/loan.gs")
			return C.marshal(api.engine.getComponent(e, api.type.ComponentType.GAME_SCRIPT).state.availableLoans)
		end)
		availed = ok and tbl and tbl[1] or nil
	end
	if not availed then AUTO.results[#AUTO.results + 1] = "no loan on offer"; return autoFinish() end
	local me = api.engine.util.getPlayer()
	local before = api.engine.util.finance.getPlayersBalance(me)
	uiRequest("makeScriptingSendEventCmd", { n = 4, [1] = "", [2] = "Loan", [3] = "Obtain", [4] = { availed, availed } })
	log("AUTOTEST loan " .. C.ser(availed):sub(1, 200) .. " asked by company " .. tostring(G.myCo) .. " (balance " .. tostring(before) .. ")")
	G.waits[#G.waits + 1] = { at = G.frames + 400, fn = function()
		local after = api.engine.util.finance.getPlayersBalance(me)
		local line = "loan: balance " .. tostring(before) .. " -> " .. tostring(after)
		log("AUTOTEST " .. line)
		AUTO.results[#AUTO.results + 1] = line
		autoFinish()
	end }
end

-- Contract scenario: a contract offer is made to appear (the game's debug event), the player accepts the first one on offer
local runContract
runContract = function(p)
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	local function sstate()
		local e = api.engine.system.gameScriptSystem.getEntityForGameScript("::/game_mechanics/subventions/subventions.gs")
		return C.marshal(api.engine.getComponent(e, api.type.ComponentType.GAME_SCRIPT).state)
	end
	local function count(s) return #(s.proposedSubventions or {}) .. " offered, " .. #(s.activeSubventions or {}) .. " active, " .. #(s.completedSubventions or {}) .. " completed" end
	local s0 = sstate()
	log("AUTOTEST contract: before " .. count(s0))
	if #(s0.proposedSubventions or {}) == 0 then
		uiRequest("makeScriptingSendEventCmd", { n = 4, [1] = "", [2] = "Subvention", [3] = "_debugSpawn", [4] = {} })
	end
	G.waits[#G.waits + 1] = { at = G.frames + 300, fn = function()
		local s1 = sstate()
		local offer = (s1.proposedSubventions or {})[1]
		log("AUTOTEST contract: after the spawn " .. count(s1) .. (offer and (", accepting " .. tostring(offer.id) .. " uid " .. tostring(offer.uid)) or ""))
		if not offer then AUTO.results[#AUTO.results + 1] = "no contract on offer"; return autoFinish() end
		uiRequest("makeScriptingSendEventCmd", { n = 4, [1] = "", [2] = "Subvention", [3] = "onAccept", [4] = { uid = offer.uid } })
		G.waits[#G.waits + 1] = { at = G.frames + 300, fn = function()
			local s2 = sstate()
			local owners, mineAt = {}, nil
			for i, v in ipairs(s2.activeSubventions or {}) do
				owners[#owners + 1] = tostring(v.uid) .. "->" .. tostring(v.mpfOwner)
				if v.uid == offer.uid then mineAt = i end
			end
			local line = "contract: " .. count(s2) .. ", owners {" .. table.concat(owners, " ") .. "}"
			log("AUTOTEST " .. line)
			AUTO.results[#AUTO.results + 1] = line
			-- the contract completed at once (the game's debug event): its reward must go to this company only
			local function money()
				local t = {}
				for _, c in ipairs((G.co and G.co.list) or {}) do
					local okb, b = pcall(api.engine.util.finance.getPlayersBalance, c.ent)
					t[#t + 1] = c.id .. ":" .. tostring(okb and b)
				end
				return table.concat(t, " ")
			end
			local before = money()
			if mineAt then uiRequest("makeScriptingSendEventCmd", { n = 4, [1] = "", [2] = "Subvention", [3] = "_debugComplete", [4] = { index = mineAt } }) end
			G.waits[#G.waits + 1] = { at = G.frames + 300, fn = function()
				-- the contract cards this game shows (notifications)
				local cards = {}
				pcall(function()
					local e = api.engine.system.gameScriptSystem.getEntityForGameScript("::/game_mechanics/notifications/notifications.gs")
					local ns = api.engine.getComponent(e, api.type.ComponentType.GAME_SCRIPT).state
					for id, n in pairs(ns.notifications or {}) do
						local nn = type(n) == "table" and n.notification or nil
						if type(nn) == "table" and tostring(nn.type):find("subvention", 1, true) and not n.expired then
							local p = nn.params or {}
							cards[#cards + 1] = tostring(nn.type):match("types/([%w_]+)") .. ":" .. tostring(p.uid) .. (n.dismissed and "(dismissed)" or "")
						end
					end
				end)
				table.sort(cards)
				local line2 = "contract completed: money " .. before .. " -> " .. money() .. "; cards here {" .. table.concat(cards, " ") .. "}"
				log("AUTOTEST " .. line2)
				AUTO.results[#AUTO.results + 1] = line2
				autoFinish()
			end }
		end }
	end }
end

-- Wait scenario: nothing for MPFEVER_WAIT seconds (default 60), host only: what drifts after the previous actions
-- Build previews (MPFEVER_SCENARIO=pvtest): this game sends the preview of three existing street segments as the street tool
-- would (G.previewOut); the other one draws it (its log: "build preview of ... circle(s) shown"), and takes it away 1.5 s later
H.pvtest = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	local segs = {}
	for _, e in ipairs(R.allEdges()) do
		local be = api.engine.getComponent(e, api.type.ComponentType.BASE_EDGE)
		if be and #segs < 3 and (#segs == 0 or be.node0 == segs[#segs].node1) then segs[#segs + 1] = be end
		if #segs >= 3 then break end
	end
	-- the event as the street tool gives it: { Proposal, ProposalData } by position, here the engine's own proposal that
	-- replaces the first of those segments (a real Proposal, as the tool's)
	local edge = nil
	for _, e in ipairs(R.allEdges()) do
		local be = api.engine.getComponent(e, api.type.ComponentType.BASE_EDGE)
		if be and segs[1] and be.node0 == segs[1].node0 and be.node1 == segs[1].node1 then edge = e break end
	end
	local okP, P = pcall(function() return api.engine.util.proposal.replaceSegment(edge) end)
	if not okP or not P then
		AUTO.results[#AUTO.results + 1] = "no engine proposal for segment " .. tostring(edge) .. ": " .. tostring(P)
		return autoFinish()
	end
	local param = { P, nil }
	local pts = G.pvPoints(param)
	-- (the others look at it: MPFEVER_PVCAM=1 moves their camera there, for a screenshot)
	if pts[1] then send("pvcam", { x = pts[1][1], y = pts[1][2] }) end
	local sent = 0
	local function again()
		G.pv.sentAt = -1000
		G.previewOut("streetBuilder", param)
		sent = sent + 1
		if sent < 30 then G.waits[#G.waits + 1] = { at = G.frames + 20, fn = again } end
	end
	again()
	AUTO.results[#AUTO.results + 1] = "preview of an engine proposal on segment " .. tostring(edge) .. ": " .. #pts .. " point(s) sent"
	G.waits[#G.waits + 1] = { at = G.frames + 20 * 30 + 240, fn = function()
		AUTO.results[#AUTO.results + 1] = "preview " .. (G.pv.sending and "still shown" or "taken away after the tool's silence")
		autoFinish()
	end }
end

-- Finance lines (MPFEVER_SCENARIO=fincat): books three entries on this game's company (a road construction, station upkeep
-- and road revenue, as the refunds and the shared stations' fees are now booked) and reads the finance window's table before
-- and after: each must land in its own line ("Roads", "Upkeep Stations" of Road, "Revenue" of Road), none in « Other »
H.fincat = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	local player = api.engine.util.getPlayer()
	local function table_()
		local t = {}
		local cfg = api.type.ChartConfig.new()
		cfg.count = 1
		local fd = api.engine.util.finance.computeFinanceTable(player, cfg)
		fd:foreach_investment(function(key, values)
			local k = fd:unfoldKey(key)
			t["investment " .. tostring(k[1]) .. "/" .. tostring(k[3])] = values[#values]
		end)
		fd:foreach_carrier(function(carrier)
			fd:foreach_transport(function(key, values)
				local k = fd:unfoldKey(key)
				t["transport " .. tostring(carrier) .. " " .. tostring(k[1]) .. "/" .. tostring(k[2]) .. "/" .. tostring(k[3])] = values[#values]
			end, carrier)
		end)
		fd:foreach_other(function(key, values) t["other " .. tostring(key)] = values[#values] end)
		return t
	end
	local okB, before = pcall(table_)
	local JE = api.type.JournalEntry
	local function book(amount, fill)
		local e = JE.new()
		e.amount = amount
		e.time = -1
		local okF, err = pcall(fill, e)
		if not okF then AUTO.results[#AUTO.results + 1] = "category not writable: " .. tostring(err) end
		api.cmd.sendCommand(api.cmd.makeJournalBookAssetCmd(player, e, api.type.Vec3f.new(0, 0, 0)))
	end
	book(-12345, function(e) e.category.type = JE.Type.CONSTRUCTION; e.category.construction = JE.Construction.STREET end)
	book(-111, function(e) e.category.type = JE.Type.MAINTENANCE; e.category.maintenance = JE.Maintenance.INFRASTRUCTURE; e.category.construction = JE.Construction.STATION; e.category.carrier = JE.Carrier.ROAD end)
	book(222, function(e) e.category.type = JE.Type.INCOME; e.category.carrier = JE.Carrier.ROAD end)
	G.waits[#G.waits + 1] = { at = G.frames + 180, fn = function()
		local okA, after = pcall(table_)
		if not (okB and okA) then
			AUTO.results[#AUTO.results + 1] = "finance table not read: " .. tostring(okB and after or before)
			return autoFinish()
		end
		local keys = {}
		for k in pairs(after) do keys[k] = true end
		for k in pairs(before) do keys[k] = true end
		for k in pairs(keys) do
			local d = (after[k] or 0) - (before[k] or 0)
			if d ~= 0 then AUTO.results[#AUTO.results + 1] = k .. ": " .. d end
		end
		AUTO.results[#AUTO.results + 1] = "keys: CONSTRUCTION=" .. tostring(JE.Type.CONSTRUCTION) .. " STREET=" .. tostring(JE.Construction.STREET)
			.. " MAINTENANCE=" .. tostring(JE.Type.MAINTENANCE) .. " INCOME=" .. tostring(JE.Type.INCOME) .. " ROAD=" .. tostring(JE.Carrier.ROAD)
		autoFinish()
	end }
end

H.pvcam = function(from, p)
	if from == G.me or os.getenv("MPFEVER_PVCAM") ~= "1" then return end
	pcall(function() api.gui.camera.setManualCamera(api.type.Vec2f.new(p.x, p.y), 250) end)
	log("preview test: camera moved to " .. tostring(p.x) .. "," .. tostring(p.y))
end

H.wait = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	if C.ROLE ~= "host" then AUTO.results = { "host only" } return autoFinish() end
	local secs = tonumber(os.getenv("MPFEVER_WAIT") or "") or 60
	G.waits[#G.waits + 1] = { at = G.frames + secs * 60, fn = function()
		AUTO.results[#AUTO.results + 1] = "waited " .. secs .. " s"
		autoFinish()
	end }
end

-- Window scenario (MPFEVER_SCENARIO=wintabs, each game in its turn): MPFever's window shows each of its tabs in turn, Session,
-- Chat, Company, Rules, Settings, MPFEVER_WINTABSECONDS each (10 by default), asked to the interface through ui_tab_req.txt
-- (the interface opens the window on that tab, see U.pollTabReq); the interface says which tab it drew and whether the tab
-- failed (ui_tab_shown.txt). For the screenshots of the test campaign ("AUTOTEST wintabs: <tab> drawn" in mod.log, the
-- tab on screen from then until the next one is asked) and to check that no tab fails to draw. With one company for everybody
-- the interface shows Session for Company and Rules (those tabs do not exist there): the results say so.
-- (0.6) Then the Hub (unless MPFEVER_HUB=0): "hub:" opens it on its first page and its answer lists the session's pages, each then
-- asked in its turn ("hub:<page>"; "AUTOTEST hub: <page> drawn, N rows" in mod.log, the page on screen until the next one). With the
-- Hub, the tabs the small window no longer has (Company, Rules, Game, Settings) are drawn by the Hub: the results say "drawn as".
H.wintabs = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	-- (the Game tab of 0.5.14 too: the game's rules, one company per player only, else Session is drawn in its place)
	-- ((0.6) p.tabs: the tabs of another scenario, see H.pubtest)
	local tabs = type(p.tabs) == "table" and p.tabs or { "session", "chat", "company", "rules", "game", "settings" }
	if type(p.tabs) ~= "table" and os.getenv("MPFEVER_HUB") ~= "0" then tabs[#tabs + 1] = "hub:" end
	local frames = math.max(3, tonumber(os.getenv("MPFEVER_WINTABSECONDS") or "") or 10) * 60
	local function ask(i)
		if i > #tabs then return autoFinish() end
		local f = C.IO.open(C.DIR .. BS .. "ui_tab_req.txt", "wb")
		if f then f:write(tabs[i] .. TAB .. i .. NL); f:close() end
		log("AUTOTEST wintabs: " .. tabs[i] .. " asked")
		G.waits[#G.waits + 1] = { at = G.frames + math.floor(frames / 3), fn = function()
			local s = ""
			local fr = C.IO.open(C.DIR .. BS .. "ui_tab_shown.txt", "rb")
			if fr then s = fr:read("*a") or ""; fr:close() end
			local seq, asked, shown, result, rows = s:match("^(%d+)" .. TAB .. "([^" .. TAB .. "]*)" .. TAB .. "([^" .. TAB .. "]*)" .. TAB .. "([^" .. TAB .. "]*)" .. TAB .. "(%d+)")
			local line
			local hubPage = tabs[i]:match("^hub:(.*)$")
			if hubPage == "" then
				-- (the Hub's first answer: its pages, after the rows; each one asked next)
				local pages = s:match("^%d+" .. TAB .. "[^" .. TAB .. "]*" .. TAB .. "[^" .. TAB .. "]*" .. TAB .. "[^" .. TAB .. "]*" .. TAB .. "%d+" .. TAB .. "([%w_,]+)")
				if tonumber(seq) ~= i then line = "hub: NOT OPENED (no answer from the interface)"
				else
					local n = 0
					for pg in (pages or ""):gmatch("[%w_]+") do n = n + 1; table.insert(tabs, i + n, "hub:" .. pg) end
					line = "hub: opened on " .. tostring(shown) .. ", " .. n .. " page(s): " .. tostring(pages or "none")
				end
			elseif hubPage then
				if tonumber(seq) ~= i then line = "hub: " .. hubPage .. " NOT DRAWN (no answer from the interface)"
				else line = "hub: " .. hubPage .. " drawn" .. (shown ~= hubPage and (" as " .. tostring(shown)) or "") .. ", " .. tostring(rows) .. " rows"
					.. (result ~= "ok" and (" (" .. tostring(result) .. ")") or "") end
			elseif tonumber(seq) ~= i then line = "wintabs: " .. tabs[i] .. " NOT DRAWN (no answer from the interface)"
			else line = "wintabs: " .. tabs[i] .. " drawn as " .. tostring(shown) .. ", " .. tostring(result) .. ", " .. tostring(rows) .. " rows" end
			AUTO.results[#AUTO.results + 1] = line
			log("AUTOTEST " .. line)
			G.waits[#G.waits + 1] = { at = G.frames + frames - math.floor(frames / 3), fn = function() ask(i + 1) end }
		end }
	end
	ask(1)
end
-- (0.6) Public games scenario (MPFEVER_SCENARIO=pubtest, both games at once: MPFever.exe's RunPubTest has switched the options
-- public, join_bans and join_approve on, and a stranger waits for the host's answer): each game says which options its game has
-- (f_opts: "public=1" expected on both), then shows its MPFever window's "Public game" tab and its Session tab as the window
-- scenario does (the host's offer Accept and Refuse for the stranger). "AUTOTEST pubtest: ..." in mod.log.
H.pubtest = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	local have = type(G.featSt) == "table" and type(G.featSt.optsText) == "string" and G.featSt.optsText or ""
	local line = "pubtest: the game's options " .. (have ~= "" and have or "none") .. (have:find("public=1", 1, true) and " (public on)" or " (PUBLIC NOT ON)")
	log("AUTOTEST " .. line)
	H.wintabs(from, { role = p.role, tabs = { "f_public", "session" } })
	table.insert(AUTO.results, 1, line)
end

-- (0.6) Statistics scenario (MPFEVER_SCENARIO=featstats, companies mode, best with MPFEVER_SPEED=4): the host's game switches the
-- options goal, stats and yearly on (MPFEVER_STATSOPTS: other options, "id=1;id.param=v;..."), as its lobby would, and every game
-- waits for game months measured by the host (two on the host, one more on the client, MPFEVER_STATSSECONDS at most, 170 by
-- default) and tells what it holds: the options, the months, the last figures, the goal, the window's file, whether this game sent
-- figures (the host only). The games' results must show the same figures; the launcher's checks say whether they stayed alike.
H.featstats = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	if not K.FEAT then AUTO.results[1] = "featstats: the game options are off here (MPFEVER_FEAT=0)"; return autoFinish() end
	if C.ROLE == "host" then
		G.featOpts = os.getenv("MPFEVER_STATSOPTS") or "goal=1;goal.target=10;goal.years=5;stats=1;yearly=1"
		-- ((0.7.17) kept against the launcher's session message, which set the session's options (all off) 6 s later and the
		-- figures were ignored: "the options of stats are off". As H.journaltest and H.permstest)
		G.featTestOpts = G.featOpts
		G.featOptsAt = nil
		log("AUTOTEST featstats: the host asks for the options " .. G.featOpts)
	end
	local want = C.ROLE == "host" and 2 or 1
	local secs = tonumber(os.getenv("MPFEVER_STATSSECONDS") or "") or 170
	local untilFrame = G.frames + secs * 60
	local seen, first = 0, nil
	local function stats()
		local st = G.featSt
		return st, type(st) == "table" and type(st.feat) == "table" and st.feat.stats or nil
	end
	local function report()
		local st, s = stats()
		local R1 = AUTO.results
		R1[#R1 + 1] = "featstats: options " .. tostring(st and st.optsText) .. " (" .. tostring(st and st.optsMode) .. ")"
		if type(s) ~= "table" then R1[#R1 + 1] = "featstats: NO STATE"; return autoFinish() end
		R1[#R1 + 1] = "featstats: months measured " .. seen .. " here (last " .. tostring(s.last) .. ", due " .. tostring(s.due) .. ", " .. #(s.m or {}) .. " kept, " .. #(s.y or {}) .. " year(s))"
		R1[#R1 + 1] = "featstats: last figures " .. tostring(s.m and s.m[#s.m])
		local g = s.goal
		R1[#R1 + 1] = "featstats: goal " .. (type(g) == "table" and (tostring(g.seq) .. " " .. tostring(g.state) .. " " .. tostring(g.crit) .. " target " .. tostring(g.target)
			.. " months " .. tostring(g.startM) .. "-" .. tostring(g.endM) .. " calendar end " .. tostring(g.endYM) .. " winner " .. tostring(g.winner)) or "none")
		local f = C.IO.open(C.DIR .. BS .. "feat_stats_main.txt", "rb")
		local text = f and f:read("*a") or nil
		if f then f:close() end
		R1[#R1 + 1] = "featstats: window file " .. (text and (#text .. " bytes") or "MISSING")
		local F = C.feat()
		local SM = F and F.byId and F.byId.stats
		R1[#R1 + 1] = "featstats: this game sent figures: " .. ((SM and SM.g and SM.g.sentFor) and ("yes, last month " .. SM.g.sentFor) or "no")
		for _, l in ipairs(R1) do log("AUTOTEST " .. l) end
		autoFinish()
	end
	local function poll()
		local _, s = stats()
		local last = type(s) == "table" and s.last or nil
		if last and last ~= first then
			if first ~= nil or C.ROLE == "host" then seen = seen + 1 end
			first = last
			log("AUTOTEST featstats: month " .. last .. " measured here (" .. seen .. " of " .. want .. ")")
		end
		if seen >= want or G.frames >= untilFrame then return report() end
		G.waits[#G.waits + 1] = { at = G.frames + 120, fn = poll }
	end
	poll()
end

H.contract = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	local ok, err = pcall(runContract, p)
	if not ok then
		log("AUTOTEST contract failed: " .. tostring(err))
		AUTO.results[#AUTO.results + 1] = "contract error " .. tostring(err)
		autoFinish()
	end
end

H.loan = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	local ok, err = pcall(runLoan, p)
	if not ok then
		log("AUTOTEST loan failed: " .. tostring(err))
		AUTO.results[#AUTO.results + 1] = "loan error " .. tostring(err)
		autoFinish()
	end
end

-- (0.9.6, #470: ChristianHansen's loans of a pause, Obtain, Repay and Obtain at one game time, and the loans' state differed)
-- MPFEVER_SCENARIO=loanseq (with MPFEVER_PAUSED=1, then soak): this player obtains a loan on offer, repays it, then obtains one of
-- another kind, 2 s apart, through the loan window's own events ({new offer, card} / {nil, obtained loan}). One company for
-- everybody (the game's loan script); the checks after the pause compare script:loan.
H.loanseq = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	local function say(t) log("AUTOTEST loanseq " .. t); AUTO.results[#AUTO.results + 1] = t end
	local ok, err = pcall(function()
		local function lstate()
			local e = api.engine.system.gameScriptSystem.getEntityForGameScript("::/game_mechanics/finance/loan.gs")
			return C.marshal(api.engine.getComponent(e, api.type.ComponentType.GAME_SCRIPT).state) or {}
		end
		local function offers(s, notType)
			local out = {}
			for _, l in ipairs(s.availableLoans or {}) do
				if type(l) == "table" and tonumber(l.amount) and not l.cooldownUntil and l.type ~= notType then out[#out + 1] = l end
			end
			return out
		end
		local s0 = lstate()
		local first = offers(s0)[1]
		if not first then say("no loan on offer (" .. #(s0.availableLoans or {}) .. " cards, " .. #(s0.obtainedLoans or {}) .. " obtained)"); return autoFinish() end
		uiRequest("makeScriptingSendEventCmd", { n = 4, [1] = "", [2] = "Loan", [3] = "Obtain", [4] = { first, first } })
		say("obtain " .. tostring(first.type) .. " " .. tostring(first.amount) .. " at t=" .. tostring(gameTime()))
		G.waits[#G.waits + 1] = { at = G.frames + 120, fn = function()
			local s1 = lstate()
			local got = nil
			for _, l in ipairs(s1.obtainedLoans or {}) do if type(l) == "table" and l.type == first.type and (not got or (tonumber(l.id) or 0) > (tonumber(got.id) or 0)) then got = l end end
			if not got then say("the loan was not obtained (" .. #(s1.obtainedLoans or {}) .. " obtained)"); return autoFinish() end
			uiRequest("makeScriptingSendEventCmd", { n = 4, [1] = "", [2] = "Loan", [3] = "Repay", [4] = { [2] = got } })
			say("repay loan " .. tostring(got.id))
			G.waits[#G.waits + 1] = { at = G.frames + 120, fn = function()
				local s2 = lstate()
				local second = offers(s2, first.type)[1]
				if not second then say("no second loan on offer"); return autoFinish() end
				uiRequest("makeScriptingSendEventCmd", { n = 4, [1] = "", [2] = "Loan", [3] = "Obtain", [4] = { second, second } })
				say("obtain " .. tostring(second.type) .. " " .. tostring(second.amount))
				G.waits[#G.waits + 1] = { at = G.frames + 240, fn = function()
					local s3 = lstate()
					local cds = {}
					for _, l in ipairs(s3.availableLoans or {}) do cds[#cds + 1] = tostring(l.type) .. "=" .. tostring(l.cooldownUntil or "-") end
					say("after: " .. #(s3.obtainedLoans or {}) .. " obtained, freeId " .. tostring(s3.freeId) .. ", cooldowns {" .. table.concat(cds, " ") .. "}")
					autoFinish()
				end }
			end }
		end }
	end)
	if not ok then say("error " .. tostring(err)); autoFinish() end
end

local function runLine(p)
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	local lines = R.entitiesWith("LINE")
	if #lines == 0 then AUTO.results[#AUTO.results + 1] = "no line in the save"; return autoFinish() end
	local src = api.engine.getComponent(lines[1], api.type.ComponentType.LINE)
	local before = #lines
	local known = {}
	for _, l in ipairs(lines) do known[l] = true end
	uiRequest("makeLineCreateCmd", { n = 4, [1] = "MPF " .. C.ROLE, [2] = C.marshal(api.type.Vec3f.new(0.9, 0.2, 0.1)),
		[3] = api.engine.util.getPlayer(), [4] = C.marshal(src) })
	log("AUTOTEST line with the " .. #src.stops .. " stops of line " .. lines[1])
	G.waits[#G.waits + 1] = { at = G.frames + 300, fn = function()
		local now = R.entitiesWith("LINE")
		local newLine = nil
		for _, l in ipairs(now) do if not known[l] then newLine = l end end
		local line = "line create: lines " .. before .. " -> " .. #now
		log("AUTOTEST " .. line)
		AUTO.results[#AUTO.results + 1] = line
		-- assign a vehicle of the save to the new line (companies mode: one of this company's)
		local veh = nil
		local me = api.engine.util.getPlayer()
		for _, v in ipairs(R.entitiesWith("TRANSPORT_VEHICLE")) do
			if not veh and (G.cmode ~= "separate" or R.ownerOf(v) == me) then veh = v end
		end
		if veh and newLine and #now > before then
			uiRequest("makeVehicleSetLineCmd", { n = 3, [1] = veh, [2] = newLine, [3] = 0 })
			G.waits[#G.waits + 1] = { at = G.frames + 300, fn = function()
				local tv = api.engine.getComponent(veh, api.type.ComponentType.TRANSPORT_VEHICLE)
				local l2 = "vehicle " .. veh .. " on line " .. tostring(tv and tv.line)
				log("AUTOTEST " .. l2)
				AUTO.results[#AUTO.results + 1] = l2
				autoFinish()
			end }
		else
			autoFinish()
		end
	end }
end

-- Companies scenario (companies mode): this company gives 12345 to another company, takes another free colour, and greens an
-- industry from the company window (a "Companies" event, refused for the other companies before 0.4.4)
H.cofeat = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	local reg = G.co
	if not (reg and G.myCo) then AUTO.results = { "cofeat: not in the companies mode" }; return autoFinish() end
	local other = nil
	for _, c in ipairs(reg.list) do if c.id ~= G.myCo and c.ent and not other then other = c end end
	local mine = CO.find(reg, G.myCo)
	if not (other and mine and mine.ent) then AUTO.results = { "cofeat: no other company" }; return autoFinish() end
	local function bal(e) local ok, b = pcall(api.engine.util.finance.getPlayersBalance, e) return ok and b or nil end
	local b0, o0 = bal(mine.ent), bal(other.ent)
	uiRequest("makeScriptingSendEventCmd", { n = 4, [1] = "mpfever", [2] = "mpfever", [3] = "give", [4] = { to = other.id, amount = 12345 } })
	local free = nil
	for ix = #CO.PALETTE, 1, -1 do if not free and CO.colorFree(reg, ix, mine.id) and ix ~= mine.color then free = ix end end
	if free then uiRequest("makeScriptingSendEventCmd", { n = 4, [1] = "mpfever", [2] = "mpfever", [3] = "recolor", [4] = { color = free } }) end
	local ind = R.entitiesWith("INDUSTRY")[1 + (C.ROLE == "host" and 0 or 1)]
	if ind then
		uiRequest("makeScriptingSendEventCmd", { n = 4, [1] = "", [2] = "Companies", [3] = "MakeGreen", [4] = { companyEntity = mine.ent, constructionEntity = ind } })
	end
	G.waits[#G.waits + 1] = { at = G.frames + 400, fn = function()
		local b1, o1 = bal(mine.ent), bal(other.ent)
		AUTO.results[#AUTO.results + 1] = "gift: company " .. mine.id .. " " .. tostring(b0) .. " -> " .. tostring(b1) .. ", company " .. other.id .. " " .. tostring(o0) .. " -> " .. tostring(o1)
		local m2 = G.co and CO.find(G.co, G.myCo)
		AUTO.results[#AUTO.results + 1] = "colour: asked " .. tostring(free) .. ", now " .. tostring(m2 and m2.color)
		local eco = nil
		pcall(function()
			local e = api.engine.system.gameScriptSystem.getEntityForGameScript("::/game_mechanics/emission/emissions.gs")
			local stt = api.engine.getComponent(e, api.type.ComponentType.GAME_SCRIPT).state
			eco = stt and stt.ecoLevels and stt.ecoLevels[ind] ~= nil
		end)
		AUTO.results[#AUTO.results + 1] = "green industry " .. tostring(ind) .. ": " .. tostring(eco)
		for _, r in ipairs(AUTO.results) do log("AUTOTEST " .. r) end
		autoFinish()
	end }
end

-- Mixed modes scenario (MPFEVER_SCENARIO=coeco, companies mode, the host with MPFEVER_COAUTO=1 and MPFEVER_LOTSECONDS=8): the
-- host opens its tracks for a toll; the client asks to join company 1 (the host's chief accepts), leaves it (a new company),
-- offers to merge it into company 1 (accepted), leaves again; then company 1 goes bankrupt (its first two lots at auction): the
-- client bids on the first, nobody on the second. The checks then say whether every game did the same.
-- (0.8.15) autotest maintshare (one company per player, Test Gameplay: the host's company has the save's lines, depots and
-- vehicles). The host: its depots' rule a toll (MPFEVER_MAINTSHARE_TOLL, 777 per vehicle and month). The client: a line of its
-- own with the stops of a line of the host's, MPFEVER_MAINTSHARE_N (3) copies of one of that line's vehicles bought in the host's
-- depot of that vehicle and put on the new line; MPFEVER_MAINTSHARE_WAIT frames later (3000), where each of them is maintained:
-- at the host's depots with the shared maintenance, at none without it (MPFEVER_SHAREDMAINT=0 on both games). The session's
-- checks say whether both games did the same; the months' tolls are in the logs ("companies: maintenance: company ...").
H.maintshare = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	local function say(t) log("AUTOTEST maintshare: " .. t); AUTO.results[#AUTO.results + 1] = "maintshare " .. tostring(C.ROLE) .. ": " .. t end
	local ok, err = pcall(function()
		if not (G.co and G.myCo) then say("not in the companies mode"); return autoFinish() end
		if C.ROLE == "host" then
			local toll = tonumber(os.getenv("MPFEVER_MAINTSHARE_TOLL") or "") or 777
			-- ((0.8.16) MPFEVER_MAINTSHARE_DEPOT=<depot>: the host's company private, that one depot open by its own setting: the
			-- client's vehicles may be maintained there only, the depot's entities found from its setting, see E.maintTable)
			local only = tonumber(os.getenv("MPFEVER_MAINTSHARE_DEPOT") or "")
			if only then
				uiRequest("makeScriptingSendEventCmd", { n = 4, [1] = "mpfever", [2] = "mpfever", [3] = "co_depot_default", [4] = { rule = "private", toll = 0 } })
				local eco = C.eco()
				local key = eco and eco.depotKey(eco.depotCon(only)) or nil
				uiRequest("makeScriptingSendEventCmd", { n = 4, [1] = "mpfever", [2] = "mpfever", [3] = "co_depot_rule", [4] = { key = key, rule = "open", toll = 0 } })
				say("the host's company private, its depot " .. only .. " (" .. tostring(key) .. ") open by its own setting")
				G.waits[#G.waits + 1] = { at = G.frames + 200, fn = autoFinish }
				return
			end
			uiRequest("makeScriptingSendEventCmd", { n = 4, [1] = "mpfever", [2] = "mpfever", [3] = "co_depot_default", [4] = { rule = "toll", toll = toll } })
			say("the host's depots: a toll of " .. toll)
			G.waits[#G.waits + 1] = { at = G.frames + 200, fn = autoFinish }
			return
		end
		local me = api.engine.util.getPlayer()
		local CT = api.type.ComponentType
		local pick = nil
		-- (a road vehicle first: a train costs more than the client's company has, one bought out of three in the first run)
		local road = nil
		pcall(function() road = api.type.enum.Carrier.ROAD end)
		local onlyDepot = tonumber(os.getenv("MPFEVER_MAINTSHARE_DEPOT") or "")
		for pass = 1, 2 do
			for _, v in ipairs(R.entitiesWith("TRANSPORT_VEHICLE")) do
				local tv = api.engine.getComponent(v, CT.TRANSPORT_VEHICLE)
				local o = R.ownerOf(v)
				if not pick and tv and o and o ~= me and type(tv.line) == "number" and tv.line >= 0 and type(tv.depot) == "number" and tv.depot >= 0
					and api.engine.entityExists(tv.depot) and R.ownerOf(tv.depot) == o and (pass == 2 or road == nil or tostring(tv.carrier) == tostring(road))
					and (onlyDepot == nil or tv.depot == onlyDepot) then
					local lc = api.engine.getComponent(tv.line, CT.LINE)
					if lc and #lc.stops >= 2 then pick = { v = v, tv = tv, line = tv.line, lc = lc } end
				end
			end
		end
		if not pick then say("no vehicle of another company on a line with a depot of its company"); return autoFinish() end
		local known = {}
		for _, l in ipairs(R.entitiesWith("LINE")) do known[l] = true end
		uiRequest("makeLineCreateCmd", { n = 4, [1] = "MPF maint", [2] = C.marshal(api.type.Vec3f.new(0.2, 0.7, 0.3)), [3] = me, [4] = C.marshal(pick.lc) })
		say("a line with the " .. #pick.lc.stops .. " stops of line " .. pick.line .. ", vehicles of " .. pick.v .. " bought in depot " .. pick.tv.depot)
		local n = tonumber(os.getenv("MPFEVER_MAINTSHARE_N") or "") or 3
		-- (the line looked for every 120 frames, 20 times at most: a game drawing many frames came to it before its step, run g15frx)
		local lineTries = 0
		local function afterLine()
			lineTries = lineTries + 1
			local newLine = nil
			for _, l in ipairs(R.entitiesWith("LINE")) do if not known[l] and R.ownerOf(l) == me then newLine = l end end
			if not newLine and lineTries < 20 then G.waits[#G.waits + 1] = { at = G.frames + 120, fn = afterLine } return end
			if not newLine then say("the line was not made"); return autoFinish() end
			local mine0 = {}
			for _, v in ipairs(R.entitiesWith("TRANSPORT_VEHICLE")) do if R.ownerOf(v) == me then mine0[v] = true end end
			for _ = 1, n do uiRequest("makeVehicleBuyCmd", { n = 3, [1] = me, [2] = pick.tv.depot, [3] = C.marshal(pick.tv.transportVehicleConfig) }) end
			-- (the purchases looked for every 120 frames until one is there, 20 times at most, then 120 frames more for the others)
			local buyTries, seenOne = 0, false
			local function afterBuy()
				buyTries = buyTries + 1
				local bought = {}
				for _, v in ipairs(R.entitiesWith("TRANSPORT_VEHICLE")) do if R.ownerOf(v) == me and not mine0[v] then bought[#bought + 1] = v end end
				if (#bought == 0 or not seenOne) and buyTries < 20 then
					seenOne = #bought > 0
					G.waits[#G.waits + 1] = { at = G.frames + 120, fn = afterBuy }
					return
				end
				table.sort(bought)
				say(#bought .. " vehicle(s) bought, put on line " .. newLine)
				for _, v in ipairs(bought) do uiRequest("makeVehicleSetLineCmd", { n = 3, [1] = v, [2] = newLine, [3] = 0 }) end
				-- (looked at every MPFEVER_MAINTSHARE_WAIT frames, MPFEVER_MAINTSHARE_TRIES times at most, until every one is maintained
				-- at another company's depot: the engine's maintenance runs every 20 steps, a vehicle must first leave the depot)
				local wait = tonumber(os.getenv("MPFEVER_MAINTSHARE_WAIT") or "") or 1200
				local tries = tonumber(os.getenv("MPFEVER_MAINTSHARE_TRIES") or "") or 6
				local k = 0
				local function look()
					k = k + 1
					local atOthers, atNone, list = 0, 0, {}
					for _, v in ipairs(bought) do
						local st = -1
						pcall(function() st = api.engine.getComponent(v, CT.TRANSPORT_VEHICLE).maintenanceStation end)
						local o = (type(st) == "number" and st >= 0) and R.ownerOf(st) or nil
						if o and o ~= me then atOthers = atOthers + 1 elseif not o then atNone = atNone + 1 end
						local okS, ms = pcall(api.engine.util.vehicle.getVehicleMaintenanceState, v)
						list[#list + 1] = v .. "@" .. tostring(st) .. (okS and string.format(" %.3f", tonumber(ms) or -1) or "")
					end
					if (atOthers < #bought or #bought == 0) and k < tries then G.waits[#G.waits + 1] = { at = G.frames + wait, fn = look } return end
					say(atOthers .. " of " .. #bought .. " maintained at another company's depot, " .. atNone .. " at none, look " .. k .. " (" .. table.concat(list, ", ") .. ")")
					autoFinish()
				end
				G.waits[#G.waits + 1] = { at = G.frames + wait, fn = look }
			end
			G.waits[#G.waits + 1] = { at = G.frames + 120, fn = afterBuy }
		end
		G.waits[#G.waits + 1] = { at = G.frames + 120, fn = afterLine }
	end)
	if not ok then say("error " .. tostring(err)); autoFinish() end
end

-- (0.8.3) autotest loantest (one company per player): the host's company asks the client's for a loan of 100000 over 2 months at
-- 10 % (scenario by host), the client's accepts it (scenario by client), then each game reads both balances: the lender 100000
-- less, the borrower 100000 more, the same on both games (the session's checks then compare them)
H.loantest = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	local function ev(name, param) uiRequest("makeScriptingSendEventCmd", { n = 4, [1] = "mpfever", [2] = "mpfever", [3] = name, [4] = param }) end
	local function note(t) AUTO.results[#AUTO.results + 1] = t; log("AUTOTEST loantest " .. t) end
	local ok, err = pcall(function()
		if not (G.co and G.myCo) then note("not in the companies mode"); return autoFinish() end
		local function bal(c) local okB, b = pcall(api.engine.util.finance.getPlayersBalance, c.ent) return okB and b or nil end
		local mine = CO.find(G.co, G.myCo)
		-- (the other player's company: its chief is the other game's player, "client" or "host"; it may come a few seconds later)
		local want = C.ROLE == "host" and "client" or "host"
		local function otherCo()
			for _, c in ipairs(G.co.list or {}) do
				if c.id ~= G.myCo and c.ent and not c.gone and tostring(CO.chief(c) or ""):lower() == want then return c end
			end
		end
		local tries = 0
		local function go()
			tries = tries + 1
			local other = otherCo()
			mine = CO.find(G.co, G.myCo)
			local o = (G.co.loanOffers or {})[1]
			if not other or not mine or (C.ROLE == "client" and not o) then
				if tries < 60 then G.waits[#G.waits + 1] = { at = G.frames + 60, fn = go } return end
				note(not other and "no other company" or (not mine and "no company here" or "no offer to answer"))
				return autoFinish()
			end
			if C.ROLE == "host" then
				ev("co_loan_ask", { to = other.id, amount = 100000, months = 2, rate = 10 })
				G.waits[#G.waits + 1] = { at = G.frames + 300, fn = function()
					local o2 = (G.co.loanOffers or {})[1]
					note("ask: " .. (o2 and ("offer " .. o2.id .. " " .. o2.amount .. "/" .. o2.months .. "/" .. o2.rate .. " turn " .. o2.turn .. " from " .. o2.borrower .. " to " .. o2.lender) or "no offer"))
					autoFinish()
				end }
				return
			end
			local b0, l0 = bal(other), bal(mine)
			ev("co_loan_answer", { id = o.id, accept = true })
			G.waits[#G.waits + 1] = { at = G.frames + 300, fn = function()
				local l = (G.co.loans or {})[1]
				note("accepted: " .. (l and ("loan " .. l.id .. ", " .. l.total .. " to pay back, " .. l.monthly .. " a month") or "no loan")
					.. "; borrower " .. tostring(b0) .. " -> " .. tostring(bal(other)) .. ", lender " .. tostring(l0) .. " -> " .. tostring(bal(mine)))
				autoFinish()
			end }
		end
		go()
	end)
	if not ok then note("error " .. tostring(err)); autoFinish() end
end

H.coeco = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	local function ev(name, param) uiRequest("makeScriptingSendEventCmd", { n = 4, [1] = "mpfever", [2] = "mpfever", [3] = name, [4] = param }) end
	local function note(t) AUTO.results[#AUTO.results + 1] = t; log("AUTOTEST " .. t) end
	if not (G.co and G.myCo) then note("coeco: not in the companies mode"); return autoFinish() end
	if C.ROLE == "host" then
		-- (0.5.2: tracks are open when nothing was set, expect "open 1000" here)
		local r0 = C.eco() and C.eco().trackRule(G.co, CO.find(G.co, G.myCo))
		note("host: tracks of company " .. tostring(G.myCo) .. " before: " .. tostring(r0 and r0.rule) .. " " .. tostring(r0 and r0.toll))
		ev("co_track_rule", { rule = "toll", toll = 1500 })
		G.waits[#G.waits + 1] = { at = G.frames + 300, fn = function()
			local r = C.eco() and C.eco().trackRule(G.co, CO.find(G.co, G.myCo))
			note("host: tracks of company " .. tostring(G.myCo) .. ": " .. tostring(r and r.rule) .. " " .. tostring(r and r.toll))
			autoFinish()
		end }
		return
	end
	-- the client: a list of steps, each waiting for its condition (at most 40 s)
	local steps = {}
	local function step(what, start, done) steps[#steps + 1] = { what = what, start = start, done = done } end
	local first = nil
	step("join company 1", function() first = G.myCo; ev("co_join_ask", { to = 1 }) end, function() return G.myCo == 1 end)
	step("leave company 1", function() ev("co_leave", {}) end, function() return G.myCo ~= nil and G.myCo ~= 1 end)
	step("merge into company 1", function() ev("co_merge_ask", { to = 1 }) end, function() return G.myCo == 1 end)
	step("leave again", function() ev("co_leave", {}) end, function() return G.myCo ~= nil and G.myCo ~= 1 end)
	step("company 1 bankrupt", function() ev("co_test", { op = "bankrupt", co = 1, maxLots = 2 }) end,
		function() local c1 = CO.find(G.co, 1); return c1 and c1.gone == "bankrupt" and G.co.auction ~= nil end)
	step("bid on lot 1", function()
			local au = G.co.auction
			-- (0.7.4: every lot at once, its first lot; one after the other: the lot under the hammer)
			local idx = au and (au.v == 2 and 1 or au.idx)
			local lot = au and au.lots[idx]
			if lot then ev("co_bid", { seq = au.seq, lot = idx, amount = lot.reserve }) end
		end,
		function() local au = G.co.auction; if au and au.v == 2 then return au.lots[1] and au.lots[1].bidder == G.myCo end return au and au.bidder == G.myCo end)
	step("auction over", function() end, function() return G.co.auction == nil end)
	-- MPFEVER_COECO_UNTIL=join or merge: the client stops once it is a member of company 1 again, right after its join or after
	-- its merger, so that a resynchronisation chained after it (MPFEVER_SCENARIO=coeco,resync,cocheck) reloads a company 1 with
	-- two members. On one PC (two games, one Steam account) that reload once gave the client a new company (see CO.join).
	local stopAfter = ({ join = "join company 1", merge = "merge into company 1" })[os.getenv("MPFEVER_COECO_UNTIL") or ""]
	if stopAfter then
		for k, s in ipairs(steps) do
			if s.what == stopAfter then
				for j = #steps, k + 1, -1 do table.remove(steps, j) end
				break
			end
		end
	end
	local i, since = 0, 0
	local function nextStep()
		i = i + 1
		local s = steps[i]
		if not s then
			note("client plays company " .. tostring(G.myCo) .. " (first " .. tostring(first) .. ")")
			for _, c in ipairs(G.co.list) do
				local m = {}
				for _, x in ipairs(CO.members(c)) do m[#m + 1] = x.key end
				note("company " .. c.id .. " " .. tostring(c.gone or "playing") .. " members " .. table.concat(m, ","))
			end
			G.waits[#G.waits + 1] = { at = G.frames + 600, fn = autoFinish }
			return
		end
		pcall(s.start)
		since = G.frames
		local function poll()
			local ok, d = pcall(s.done)
			if ok and d then note("step '" .. s.what .. "': done in " .. (G.frames - since) .. " frames"); return nextStep() end
			if G.frames - since > 2400 then note("step '" .. s.what .. "': NOT DONE within 40 s"); return nextStep() end
			G.waits[#G.waits + 1] = { at = G.frames + 30, fn = poll }
		end
		G.waits[#G.waits + 1] = { at = G.frames + 30, fn = poll }
	end
	nextStep()
end

-- Companies after a reload (MPFEVER_SCENARIO=coeco,resync,cocheck with MPFEVER_COECO_UNTIL=join or merge, companies mode, the host
-- with MPFEVER_COAUTO=1): each game waits until its joins are done (at most 30 s), then notes the company it plays, each
-- company's members and chief, and the registry's signature (what the checks compare). With MPFEVER_COECO_UNTIL set, the client
-- must still play company 1, with the host, and no company may have a member written twice.
H.cocheck = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	local function note(t) AUTO.results[#AUTO.results + 1] = t; log("AUTOTEST " .. t) end
	local since = G.frames
	local function poll()
		local pending = G.coBusy ~= nil
		for _, q in ipairs(G.nativeQueue) do if q.fn == "mpfCoJoin" then pending = true end end
		if (pending or not (G.co and G.myCo)) and G.frames - since < 1800 then
			G.waits[#G.waits + 1] = { at = G.frames + 30, fn = poll }
			return
		end
		if not (G.co and G.myCo) then note("cocheck: not in the companies mode"); return autoFinish() end
		note(C.ROLE .. " plays company " .. tostring(G.myCo) .. (pending and " (a join still under way after 30 s)" or ""))
		local twice = 0
		for _, c in ipairs(G.co.list) do
			local m, seen = {}, {}
			for _, x in ipairs(CO.members(c)) do
				local k = tostring(x.key)
				m[#m + 1] = k
				if seen[k] then twice = twice + 1 end
				seen[k] = true
			end
			note("company " .. c.id .. " " .. tostring(c.gone or "playing") .. " members " .. table.concat(m, ",") .. " chief " .. tostring(CO.chief(c)))
		end
		note("registry " .. CO.signature(G.co))
		note("members written twice: " .. twice .. (twice > 0 and " (WRONG)" or ""))
		local stopAfter = os.getenv("MPFEVER_COECO_UNTIL")
		if C.ROLE ~= "host" and (stopAfter == "join" or stopAfter == "merge") then
			note("client still in company 1 after the reload: " .. (G.myCo == 1 and "yes" or ("NO (company " .. tostring(G.myCo) .. ")")))
		end
		G.waits[#G.waits + 1] = { at = G.frames + 300, fn = autoFinish }
	end
	G.waits[#G.waits + 1] = { at = G.frames + 30, fn = poll }
end

-- (0.6) Trade scenario (MPFEVER_SCENARIO=tradetest with MPFEVER_TOGETHER=1, companies mode, the host with MPFEVER_COAUTO=1, on a
-- COPY of a test savegame whose savegame company has a line, a station or a depot): the host's game switches the options "sales"
-- and "contracts" on for this session (as its lobby would: G.featOpts), then offers its first line (else its first station, else
-- its first depot) to the client's company for 1000, through the trade module's request (its chief check included); the client's
-- game accepts it. Each game then notes the lots of both companies and their money (both games must note the same). Then the
-- client offers a supply contract (the host delivers a cargo at the client's first station, 10 a month for 3 months, 5 a unit),
-- which the host's game signs. The checks then say whether every game did the same (mpfever_feat_trade.lua).
H.tradetest = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	local function note(t) AUTO.results[#AUTO.results + 1] = t; log("AUTOTEST " .. t) end
	local F, E = C.feat(), C.eco()
	if not (F and E) then note("tradetest: no options host"); return autoFinish() end
	F.load(log)
	local TR = F.byId.trade
	if not TR then note("tradetest: no trade module"); return autoFinish() end
	if C.ROLE == "host" then G.featOpts = F.canon("contracts=1;sales=1", "separate") end
	local function S() return G.featSt and G.featSt.feat and G.featSt.feat.trade end
	local function req(kind, t) F.request("trade", kind, TR.encode(t), G.featSt or {}, G.featBridge()) end
	local function otherCo()
		for _, c in ipairs(G.co.list) do if c.id ~= G.myCo and c.ent and not c.gone and not E.isAi(c) then return c end end
		return nil
	end
	local function lotsOf(id)
		local c = CO.find(G.co, id)
		if not (c and c.ent) then return {} end
		local ok, l = pcall(E.lotsOf, { R = R, log = log, CO = CO }, c)
		return ok and l or {}
	end
	local function holdings(tag)
		for _, id in ipairs({ G.myCo, (otherCo() or {}).id }) do
			local c = CO.find(G.co, id)
			if c and c.ent then
				local n = { line = 0, station = 0, depot = 0 }
				for _, l in ipairs(lotsOf(id)) do n[l.kind] = (n[l.kind] or 0) + 1 end
				local okB, b = pcall(api.engine.util.finance.getPlayersBalance, c.ent)
				note(tag .. ": company " .. id .. " has " .. n.line .. " line(s), " .. n.station .. " station(s), " .. n.depot .. " depot(s), money "
					.. tostring(okB and math.floor(b) or "?"))
			end
		end
		local s = S()
		note(tag .. ": trade state: seq " .. tostring(s and s.seq) .. ", " .. #(s and s.offers or {}) .. " offer(s), " .. #(s and s.ct or {}) .. " contract(s)")
	end
	local steps, offerId, myLot = {}, nil, nil
	local function step(what, start, done) steps[#steps + 1] = { what = what, start = start, done = done } end
	-- (the client's company may come a moment after the scenario starts: MPFEVER_TOGETHER starts both at once)
	step("a company here", function() end, function() return G.co ~= nil and G.myCo ~= nil end)
	step("options on", function() end, function() local o = G.featSt and G.featSt.opts; return o and o.sales == "1" and o.contracts == "1" end)
	if C.ROLE == "host" then
		step("offer a lot", function()
				local other = otherCo()
				for _, l in ipairs(lotsOf(G.myCo)) do if not myLot or (l.kind == "line" and myLot.kind ~= "line") then myLot = l end end
				if not (other and myLot) then note("host: nothing to offer (company " .. tostring(other and other.id) .. ")"); return end
				note("host offers " .. myLot.kind .. " '" .. tostring(myLot.label) .. "' (" .. tostring(myLot.vehicles or 0) .. " vehicle(s)) to company " .. other.id)
				holdings("before")
				req("offer", { to = other.id, kind = myLot.kind, key = myLot.key, price = 1000 })
			end,
			function()
				for _, o in ipairs((S() or {}).offers or {}) do if o.from == G.myCo and myLot and o.key == myLot.key then offerId = o.id; return true end end
				return false
			end)
		step("sold", function() end, function()
			for _, o in ipairs((S() or {}).offers or {}) do if o.id == offerId then return false end end
			return true
		end)
		local signed = {}
		step("sign the client's contract", function() end, function()
			for _, c in ipairs((S() or {}).ct or {}) do
				if c.state == "offer" and c.by ~= G.myCo and not signed[c.id] then signed[c.id] = true; req("ct_answer", { id = c.id, accept = true }) end
				if c.state == "active" then return true end
			end
			return false
		end)
	else
		step("accept the offer", function() end, function()
			for _, o in ipairs((S() or {}).offers or {}) do
				if o.to == G.myCo then
					if offerId ~= o.id then offerId = o.id; holdings("before"); req("answer", { id = o.id, accept = true }) end
					return false
				end
			end
			return offerId ~= nil
		end)
		step("offer a contract", function()
				local other = otherCo()
				local station = nil
				for _, l in ipairs(lotsOf(G.myCo)) do if l.kind == "station" and not station then station = l end end
				local cargos = TR.rt.cargos()
				local cargo = nil
				for _, x in ipairs(cargos) do if x.name == "COAL" then cargo = x end end
				cargo = cargo or cargos[1]
				if not (other and station and cargo) then note("client: no contract offered (station " .. tostring(station and station.key) .. ", cargo " .. tostring(cargo and cargo.name) .. ")"); return end
				note("client offers a contract: company " .. other.id .. " delivers 10 " .. cargo.name .. " a month at " .. tostring(station.label))
				req("ct_offer", { to = other.id, role = "pay", station = station.key, cargo = cargo.name, per = 10, price = 5, penalty = 1, months = 3 })
			end,
			function() for _, c in ipairs((S() or {}).ct or {}) do if c.state == "active" then return true end end return false end)
	end
	local i, since = 0, 0
	local function nextStep()
		i = i + 1
		local s = steps[i]
		if not s then
			G.waits[#G.waits + 1] = { at = G.frames + 300, fn = function()
				holdings("after")
				for _, n in ipairs((S() or {}).news or {}) do note("news " .. tostring(n.n) .. ": " .. tostring(n.kind) .. (n.why and (" " .. n.why) or "")) end
				G.waits[#G.waits + 1] = { at = G.frames + 300, fn = autoFinish }
			end }
			return
		end
		pcall(s.start)
		since = G.frames
		local function poll()
			local ok, d = pcall(s.done)
			if ok and d then note(C.ROLE .. ": step '" .. s.what .. "': done in " .. (G.frames - since) .. " frames"); return nextStep() end
			if G.frames - since > 2400 then note(C.ROLE .. ": step '" .. s.what .. "': NOT DONE within 40 s"); return nextStep() end
			G.waits[#G.waits + 1] = { at = G.frames + 30, fn = poll }
		end
		G.waits[#G.waits + 1] = { at = G.frames + 30, fn = poll }
	end
	nextStep()
end

-- Owner scenario (sharing system, MPFEVER_SCENARIO=ownertest with MPFEVER_TOGETHER=1, MPFEVER_COMPANIES=separate, the host with
-- MPFEVER_COAUTO=1, on a COPY of a savegame whose savegame company has lines, vehicles, stations and depots; the client's company
-- is the empty one): what the client's company may do to the host's company's objects today. Read-only for the host: it notes
-- the same counts. The client tries, one after the other, as a player's action: to sell a vehicle of the host, to rename a station,
-- to destroy a line, and (a build, as a tool would send it) to remove a station and a depot. Each attempt notes what this game
-- sees after it, and both games note the host company's counts again at the end (they must be the same). The answer to the
-- question "is a demolition by a non-owner refused by the guard, by the engine on this game, or by the engine on the other game".
H.ownertest = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	local function note(t) AUTO.results[#AUTO.results + 1] = t; log("AUTOTEST ownertest " .. t) end
	local E = C.eco()
	local function otherCo()
		for _, c in ipairs(G.co.list) do if c.id ~= G.myCo and c.ent and not c.gone and not (E and E.isAi(c)) then return c end end
		return nil
	end
	local function victim()
		if C.ROLE == "host" then return G.myCo end
		local o = otherCo()
		return o and o.id or nil
	end
	local function coOf(e)
		local okO, o = pcall(function() return CO.idOfEntity(G.co, R.ownerOf(e)) end)
		return okO and o or nil
	end
	local function ownedBy(co, kind)
		local out = {}
		for _, e in ipairs(R.entitiesWith(kind)) do if coOf(e) == co then out[#out + 1] = e end end
		table.sort(out)
		return out
	end
	local function constructionsOf(co, what)
		local out = {}
		for _, e in ipairs(ownedBy(co, "CONSTRUCTION")) do
			local okc, c = pcall(function() return api.engine.getComponent(e, api.type.ComponentType.CONSTRUCTION) end)
			if okc and c then
				local n = 0
				pcall(function() n = #c[what] end)
				if n > 0 then out[#out + 1] = e end
			end
		end
		return out
	end
	local function nameOf(e)
		local okN, n = pcall(function() return api.engine.getComponent(e, api.type.ComponentType.NAME).name end)
		return okN and tostring(n) or "?"
	end
	local function counts(tag)
		local v = victim()
		if not v then note(tag .. ": no company to look at"); return end
		note(tag .. ": company " .. v .. " has " .. #ownedBy(v, "TRANSPORT_VEHICLE") .. " vehicle(s), " .. #ownedBy(v, "LINE") .. " line(s), "
			.. #constructionsOf(v, "stations") .. " station construction(s), " .. #constructionsOf(v, "depots") .. " depot(s)")
	end
	local targets = {}
	local function removeTry(what, e)
		local okP, errP = pcall(function()
			local P = api.type.Proposal.new()
			P.toRemove = { e }
			local ctx = api.type.Context.new()
			ctx.checkTerrainAlignment = true
			ctx.cleanupStreetGraph = false
			ctx.gatherBuildings = true
			ctx.player = api.engine.util.getPlayer()
			deferredSend(G.wbp(P, ctx, false, true), function(res, success)
				local why = ""
				if not success then pcall(function() why = C.ser(C.marshal(res.resultProposalData.errorState.messages)) end) end
				note("remove " .. what .. " " .. tostring(e) .. ": the engine here says " .. (success and "built (accepted)" or ("refused " .. why)))
			end)
		end)
		if not okP then note("remove " .. what .. " " .. tostring(e) .. ": the proposal could not be made: " .. shortErr(errP)) end
	end
	local steps = {}
	local function step(what, start, done, limit, secs) steps[#steps + 1] = { what = what, start = start, done = done, limit = limit, secs = secs } end
	step("a company here", function() end, function() return G.co ~= nil and G.myCo ~= nil and otherCo() ~= nil or C.ROLE == "host" and G.co ~= nil end)
	step("settle", function() end, (function() local t0; return function() t0 = t0 or G.frames; return G.frames - t0 > 300 end end)())
	step("before", function()
			counts("before")
			local v = victim()
			targets.veh = (ownedBy(v, "TRANSPORT_VEHICLE"))[1]
			targets.line = (ownedBy(v, "LINE"))[1]
			targets.station = constructionsOf(v, "stations")[1]
			targets.depot = constructionsOf(v, "depots")[1]
			targets.stations = ownedBy(v, "STATION_GROUP")
			note("targets: vehicle " .. tostring(targets.veh) .. ", line " .. tostring(targets.line) .. ", station " .. tostring(targets.station) .. " '" .. nameOf(targets.station or -1)
				.. "', depot " .. tostring(targets.depot))
		end, function() return true end)
	-- the sharing system (MPFEVER_OWNERGRANT=0: the option "grants" on, nothing given; =1: the host's chief gives the client's company
	-- the right to build on its depot (b), to manage its station and its line (m); the client accepts; its attempts then follow;
	-- =6: only the right b on its depot, and the client only demolishes that depot: a granted demolition and nothing forged, to see whether
	-- using the right alone leaves the games apart; =9: the real bulldozer, a person at the client's game, a right given then taken back)
	local grantMode = os.getenv("MPFEVER_OWNERGRANT")
	-- (=6 and =8: only the right b on the depot, and the client only demolishes it; =8: the client does not answer the offer, so it has no
	-- right: its build is left out at its click and the games stay together)
	local depotOnly = grantMode == "6" or grantMode == "8"
	local F = C.feat()
	local SH = nil
	if grantMode and F then
		F.load(log)
		SH = F.byId and F.byId.share
		if C.ROLE == "host" then G.featOpts = F.canon("grants=1", "separate"); G.featTestOpts = G.featOpts; G.featOptsAt = nil end
	end
	local function GS() return G.featSt and G.featSt.feat and G.featSt.feat.share end
	local function gReq(kind, t) F.request("share", kind, SH.encode(t), G.featSt or {}, G.featBridge()) end
	local function activeGrants()
		local n = 0
		for _, g in ipairs((GS() or {}).grants or {}) do if g.state == "active" then n = n + 1 end end
		return n
	end
	local useMode = grantMode == "2" or grantMode == "3"
	if useMode and C.ROLE == "host" then
		-- (the use right: the host's company is private for the other companies, its stations and its depots)
		step("make everything private", function()
				uiRequest("makeScriptingSendEventCmd", { n = 4, [1] = "mpfever", [2] = "mpfever", [3] = "co_stop_rule", [4] = { rule = "private" } })
				uiRequest("makeScriptingSendEventCmd", { n = 4, [1] = "mpfever", [2] = "mpfever", [3] = "co_depot_default", [4] = { rule = "private", toll = 0 } })
				note("host: the company's stations and depots are private")
			end, (function() local t0; return function() t0 = t0 or G.frames; return G.frames - t0 > 240 end end)())
	end
	-- (=9, the maintainer's review of 2026-12-08: the REAL bulldozer, a person at the client's game) The host gives the right "b" on two
	-- of its depots; the client accepts; its camera is put over the first one, which the person bulldozes by hand (it must go on both
	-- games); the host then takes the right on the second one back, the client's camera goes over it and the person tries the bulldozer
	-- again (it must stay on both games: the tool does not let it be picked, or the build is left out at the click). The sync checks of
	-- the whole run say whether the games stayed together. MPFEVER_SCENARIO_SECONDS=1500 at least.
	if grantMode == "9" and SH then
		local function stands(e) return e ~= nil and api.engine.entityExists(e) and api.engine.getComponent(e, api.type.ComponentType.CONSTRUCTION) ~= nil end
		local function keyOf(e) local k, key = SH.rt.describe({ R = R, E = C.eco() }, e or -1); return k == "depot" and key or nil end
		local function grantOn(key, state)
			for _, g in ipairs((GS() or {}).grants or {}) do if g.kind == "depot" and g.key == key and g.state == (state or "active") then return g end end
			return nil
		end
		local function lookAt(e)
			pcall(function()
				local c = api.engine.getComponent(e, api.type.ComponentType.CONSTRUCTION)
				local m = c.transf
				local x, y = m[13], m[14]
				local cam = api.gui.camera
				local d = cam.getCameraData()
				if d.x ~= nil then d.x, d.y = x, y else d[1], d[2], d[3] = x, y, 150 end
				cam.setCameraData(d)
			end)
		end
		step("options on", function() end, function() local o = G.featSt and G.featSt.opts; return o and o.grants == "1" end)
		-- (the second test of 2026-12-08: the savegame's depots are a mission's, locked for the bulldozer even for their owner. The
		-- host builds two road depots of its own next to its first one, copies of it named "OWNERTEST A" and "OWNERTEST B", and both
		-- games take them by their name. MPFEVER_OWNERBUILD=0: the savegame's first two depots, as before)
		local ownBuild = os.getenv("MPFEVER_OWNERBUILD") ~= "0"
		local function named(n)
			for _, e in ipairs(constructionsOf(victim(), "depots")) do if nameOf(e) == n then return e end end
			return nil
		end
		if ownBuild and C.ROLE == "host" then
			local built, tries, busy = 0, 0, false
			step("build two depots", function() end, function()
					if named("OWNERTEST A") and named("OWNERTEST B") then return true end
					if busy then return false end
					local tpl = nil
					for _, e in ipairs(constructionsOf(G.myCo, "depots")) do
						local c = api.engine.getComponent(e, api.type.ComponentType.CONSTRUCTION)
						if not tpl and c and tostring(c.fileName):find("road", 1, true) then tpl = c end
					end
					tries = tries + 1
					if not tpl or tries > 48 then
						if tries == 49 or not tpl then note("host: NO depot built (" .. (tpl and "every place refused" or "no road depot to copy") .. ")"); tries = 99 end
						return false
					end
					-- (8 directions, 4 distances: the next place each time the engine refuses one)
					local dir, dist = (tries - 1) % 8, ({ 40, 70, 100, 140 })[math.floor((tries - 1) / 8) + 1] or 180
					local a = dir * math.pi / 4
					local name = built == 0 and named("OWNERTEST A") == nil and "OWNERTEST A" or "OWNERTEST B"
					local okP, errP = pcall(function()
						local ce = C.newOf("ConstructionEntity")
						ce.fileName = tpl.fileName
						ce.params = C.plain(tpl.params)
						-- (a new matrix: C.plain hands the component's own back, and writing in it moved the savegame's depot on this game
						-- alone, the test of 2026-12-08)
						local m = { __mat = true }
						for k = 1, 16 do m[k] = tpl.transf[k] end
						m[13], m[14] = m[13] + dist * math.cos(a), m[14] + dist * math.sin(a)
						ce.transf = C.plain(m)
						ce.playerEntity = api.engine.util.getPlayer()
						ce.name = name
						local sp = api.type.SimpleProposal.new()
						sp.constructionsToAdd = { ce }
						local ctx = api.type.Context.new()
						ctx.checkTerrainAlignment = true
						ctx.cleanupStreetGraph = true
						ctx.gatherBuildings = true
						ctx.player = api.engine.util.getPlayer()
						busy = true
						deferredSend(G.wbp(sp, ctx, false, true), function(res, success)
							busy = false
							if success then built = built + 1 end
							local why = ""
							if not success then pcall(function() why = " " .. C.ser(C.marshal(res.resultProposalData.errorState.messages)):sub(1, 160) end) end
							note("host builds '" .. name .. "' " .. dist .. " m away (direction " .. dir .. "): " .. (success and "built" or ("refused" .. why)))
						end)
					end)
					if not okP then busy = false; note("host: the depot's proposal could not be made: " .. shortErr(errP)) end
					return false
				end, nil, 300)
		end
		step("two depots", function() end, function()
				local ds = constructionsOf(victim(), "depots")
				if ownBuild then ds = { named("OWNERTEST A"), named("OWNERTEST B") } end
				if not (ds[1] and ds[2]) then return false end
				targets.depotA, targets.depotB = ds[1], ds[2]
				targets.keyA, targets.keyB = keyOf(ds[1]), keyOf(ds[2])
				note("real tool: depot A " .. tostring(ds[1]) .. " '" .. tostring(targets.keyA) .. "', depot B " .. tostring(ds[2]) .. " '" .. tostring(targets.keyB) .. "'")
				return true
			end, nil, 420)
		if C.ROLE == "host" then
			step("give b on both depots", function()
					local other = otherCo()
					for _, key in ipairs({ targets.keyA, targets.keyB }) do
						if other and key then note("host gives b on depot '" .. key .. "' to company " .. other.id); gReq("offer", { to = other.id, kind = "depot", key = key, rights = "b", rent = 0, months = 0 }) end
					end
				end, function() return grantOn(targets.keyA) ~= nil and grantOn(targets.keyB) ~= nil end, 3600)
			step("depot A bulldozed by hand on the client's game", function() end, function() return not stands(targets.depotA) end, nil, 330)
			step("take the right on depot B back", function()
					local g = grantOn(targets.keyB)
					if g then note("host takes back grant " .. g.id .. " on depot B"); gReq("revoke", { id = g.id }) end
				end, function() return grantOn(targets.keyB) == nil end, 3600)
			step("the client tries depot B", function() end, (function() local t0; return function() t0 = t0 or os.clock(); return os.clock() - t0 > 150 end end)(), nil, 160)
		else
			local answered = {}
			step("accept the rights", function() end, function()
					for _, g in ipairs((GS() or {}).grants or {}) do
						if g.state == "offer" and g.to == G.myCo and not answered[g.id] then answered[g.id] = true; gReq("answer", { id = g.id, accept = true }) end
					end
					return grantOn(targets.keyA) ~= nil and grantOn(targets.keyB) ~= nil
				end, 3600)
			step("the grants start", function() end, (function() local t0; return function() t0 = t0 or G.frames; return G.frames - t0 > 600 end end)())
			step("bulldoze depot A by hand", function()
					lookAt(targets.depotA)
					note("A PERSON: in the CLIENT's game, take the bulldozer and demolish the depot under the camera (depot A, " .. tostring(targets.depotA) .. "), within 5 minutes")
					G.coSay("AUTOTEST: bulldoze the depot under the camera (depot A)")
				end, function() return not stands(targets.depotA) end, nil, 300)
			step("after depot A", function() note("depot A " .. (stands(targets.depotA) and "STILL STANDS here (not bulldozed in time?)" or "bulldozed by hand: gone here")) end, function() return true end)
			step("the right on depot B taken back", function() end, function() return grantOn(targets.keyB) == nil end, 3600)
			step("its end counts", function() end, (function() local t0; return function() t0 = t0 or G.frames; return G.frames - t0 > 600 end end)())
			step("try depot B by hand", function()
					lookAt(targets.depotB)
					note("A PERSON: in the CLIENT's game, try to bulldoze the depot under the camera (depot B, " .. tostring(targets.depotB) .. ") within 2 minutes: the right was taken back")
					G.coSay("AUTOTEST: try to bulldoze the depot under the camera (depot B): the right was taken back")
				end, (function() local t0; return function() t0 = t0 or os.clock(); return os.clock() - t0 > 120 end end)(), nil, 130)
		end
		step("the end", function()
				note("real tool, on this game (" .. C.ROLE .. "): depot A " .. (stands(targets.depotA) and "stands" or "gone") .. ", depot B " .. (stands(targets.depotB) and "stands" or "gone"))
			end, function() return true end)
	end
	if C.ROLE == "client" and grantMode == "5" then
		-- (counts the host's ROAD segments (tracks are open by default, only the roads follow the grant) that are in this game's open_net.txt: G.netIn of G.netMine; see G.grantNet and G.openTracks)
		G.netCount = function()
			local f = C.IO.open(C.DIR .. BS .. "open_net.txt", "rb")
			local txt = ""
			if f then txt = f:read("*a") or ""; f:close() end
			local pad = " " .. txt:gsub("%s+", " ") .. " "
			local other = otherCo()
			G.netMine, G.netIn = 0, 0
			if other then
				for _, e in ipairs(R.entitiesWith("BASE_EDGE")) do
					local isStreet = false
					pcall(function() isStreet = api.engine.getComponent(e, api.type.ComponentType.BASE_EDGE_STREET) ~= nil end)
					if isStreet and CO.idOfEntity(G.co, R.ownerOf(e)) == other.id then
						G.netMine = G.netMine + 1
						if pad:find(" " .. tostring(e) .. " ", 1, true) then G.netIn = G.netIn + 1 end
					end
				end
			end
			return #txt
		end
	end
	if (grantMode == "1" or grantMode == "2" or grantMode == "4" or grantMode == "5" or depotOnly) and SH then
		step("options on", function() end, function() local o = G.featSt and G.featSt.opts; return o and o.grants == "1" end)
		if C.ROLE == "host" and grantMode == "2" then
			step("give the use right", function()
					local other = otherCo()
					local function give(kind, e)
						local k, key = SH.rt.describe({ R = R, E = C.eco() }, e or -1)
						if k ~= kind or not other then return note("cannot give: " .. tostring(kind) .. " " .. tostring(e) .. " is " .. tostring(k)) end
						note("host gives u on " .. kind .. " '" .. tostring(key) .. "' to company " .. other.id)
						gReq("offer", { to = other.id, kind = kind, key = key, rights = "u", rent = 0, months = 0 })
					end
					for _, e in ipairs(targets.stations or {}) do give("station", e) end
					give("depot", targets.depot)
				end, function() return activeGrants() == #(targets.stations or {}) + 1 end)
		elseif C.ROLE == "host" and grantMode == "5" then
			-- (the right to build on the whole network of the host's company: MPFEVER_OWNERGRANT=5. Its tracks and roads are open by default,
			-- so they are closed first: the grant is then the only thing that can put them in the other game's tools' list)
			step("close the network", function()
					local function ev(name, param) uiRequest("makeScriptingSendEventCmd", { n = 4, [1] = "mpfever", [2] = "mpfever", [3] = name, [4] = param }) end
					ev("co_track_rule", { rule = "private" })
					ev("co_road_rule", { rule = "private" })
					note("host closes its tracks and roads to the others")
				end, (function() local t0; return function() t0 = t0 or G.frames; return G.frames - t0 > 1500 end end)())
			step("give the network", function()
					local other = otherCo()
					if not (other and G.myCo) then return note("cannot give the network: no other company") end
					note("host gives b on the network of company " .. G.myCo .. " to company " .. other.id)
					gReq("offer", { to = other.id, kind = "net", key = "N:" .. G.myCo, rights = "b", rent = 0, months = 0 })
				end, function() return activeGrants() == 1 end)
		elseif C.ROLE == "host" then
			step("give the rights", function()
					local other = otherCo()
					local function give(kind, e, rights)
						local k, key = SH.rt.describe({ R = R, E = C.eco() }, e or -1)
						if k ~= kind or not other then return note("cannot give: " .. tostring(kind) .. " " .. tostring(e) .. " is " .. tostring(k)) end
						note("host gives " .. rights .. " on " .. kind .. " '" .. tostring(key) .. "' to company " .. other.id)
						gReq("offer", { to = other.id, kind = kind, key = key, rights = grantMode == "4" and ("u" .. rights) or rights, rent = grantMode == "4" and 5000 or 0, months = grantMode == "4" and 3 or 0 })
					end
					give("depot", targets.depot, "b")
					if not depotOnly then
						give("station", targets.station, "m")
						give("line", targets.line, "m")
					end
				end, function() return activeGrants() == (depotOnly and 1 or 3) end)
		else
			local answered = {}
			if grantMode == "5" then
				step("the tools' list before the grant", function() end, (function() local t0; return function() t0 = t0 or G.frames; if G.frames - t0 > 1000 then
					G.netCount()
					G.netBefore = G.netIn
					note("open_net.txt BEFORE the grant: " .. G.netIn .. " of the host's " .. G.netMine .. " road segment(s) are in the list")
					return true end end end)())
			end
			step("accept the rights", function() end, function()
			if grantMode == "8" then
				-- (no answer to the offer: the right is never there)
				G.t8 = G.t8 or G.frames
				return G.frames - G.t8 > 900
			end
				for _, g in ipairs((GS() or {}).grants or {}) do
					if g.state == "offer" and g.to == G.myCo and not answered[g.id] then answered[g.id] = true; gReq("answer", { id = g.id, accept = true }) end
				end
				local want = grantMode == "2" and #(targets.stations or {}) + 1 or ((grantMode == "5" or depotOnly) and 1 or 3)
				if activeGrants() == want then note("client: the " .. want .. " rights are active"); return true end
				return false
			end)
		end
	elseif grantMode == "0" then
		note(C.ROLE .. ": the option 'grants' is on, nothing given")
	end
	if C.ROLE == "client" and grantMode == "1" then
		-- (the tools' list: the depot the host gave the right to build on is in this game's open_net.txt, see G.grantNet)
		step("the tools' list", function() end, (function() local t0; return function() t0 = t0 or G.frames; if G.frames - t0 > 900 then
			local f = C.IO.open(C.DIR .. BS .. "open_net.txt", "rb")
			local txt = ""
			if f then txt = f:read("*a") or ""; f:close() end
			local inList = (" " .. txt:gsub("%s+", " ") .. " "):find(" " .. tostring(targets.depot) .. " ", 1, true) ~= nil
			note("open_net.txt: the depot " .. tostring(targets.depot) .. " the host gave the right to build on is " .. (inList and "in" or "NOT in") .. " the list (" .. #txt .. " characters)")
			return true end end end)())
	end
	if C.ROLE == "client" and grantMode == "5" then
		-- (the network: the host's track segments are in this game's open_net.txt, see G.grantNet and G.openTracks)
		step("the tools' list (the network)", function() end, (function() local t0; return function() t0 = t0 or G.frames; if G.frames - t0 > 900 then
			local n = G.netCount()
			note("open_net.txt AFTER the grant: " .. G.netIn .. " of the host's " .. G.netMine .. " road segment(s) are in the list (" .. n .. " characters)")
			local ok = G.netMine > 0 and G.netIn == G.netMine and (G.netBefore or 0) < G.netMine
			note("network right: " .. (ok and ("OK, the grant added " .. (G.netMine - (G.netBefore or 0)) .. " segment(s) to the tools' list") or ("NOT shown (before " .. tostring(G.netBefore) .. ", after " .. G.netIn .. " of " .. G.netMine .. ")")))
			return true end end end)())
	end
	if C.ROLE == "client" and useMode then
		local lines0, veh0 = 0, 0
		step("the host's rules are in", function() end, (function() local t0; return function() t0 = t0 or G.frames; return G.frames - t0 > 900 end end)())
		step("a line through the host's private stations", function()
				local lc = targets.line and api.engine.getComponent(targets.line, api.type.ComponentType.LINE)
				if not lc then return note("no line to copy") end
				lines0 = #R.entitiesWith("LINE")
				uiRequest("makeLineCreateCmd", { n = 4, [1] = "OT line", [2] = C.marshal(api.type.Vec3f.new(0.9, 0.2, 0.1)),
					[3] = api.engine.util.getPlayer(), [4] = C.marshal(lc) })
			end,
			(function() local t0; return function() t0 = t0 or G.frames; if G.frames - t0 > 400 then
				note("line through the host's private stations: lines " .. lines0 .. " -> " .. #R.entitiesWith("LINE")); return true end end end)())
		step("a vehicle bought at the host's private depot", function()
				local tv = targets.veh and api.engine.getComponent(targets.veh, api.type.ComponentType.TRANSPORT_VEHICLE)
				if not (tv and type(tv.depot) == "number") then return note("no vehicle to copy") end
				veh0 = #R.entitiesWith("TRANSPORT_VEHICLE")
				uiRequest("makeVehicleBuyCmd", { n = 3, [1] = api.engine.util.getPlayer(), [2] = tv.depot, [3] = C.marshal(tv.transportVehicleConfig) })
			end,
			(function() local t0; return function() t0 = t0 or G.frames; if G.frames - t0 > 400 then
				note("vehicle bought at the host's private depot: vehicles " .. veh0 .. " -> " .. #R.entitiesWith("TRANSPORT_VEHICLE")); return true end end end)())
	elseif C.ROLE == "client" and grantMode ~= "4" and grantMode ~= "7" and grantMode ~= "9" then
		if not depotOnly then
		step("sell the host's vehicle", function()
				if not targets.veh then return note("no vehicle to try") end
				uiRequest("makeVehicleSellCmd", { n = 1, [1] = { targets.veh } })
			end,
			(function() local t0; return function() t0 = t0 or G.frames; if G.frames - t0 > 240 then
				note("sell vehicle " .. tostring(targets.veh) .. ": it " .. (targets.veh and api.engine.entityExists(targets.veh) and "still exists" or "is gone")); return true end end end)())
		step("rename the host's station", function()
				if not targets.station then return note("no station to try") end
				uiRequest("makeEntitySetNameCmd", { n = 2, [1] = targets.station, [2] = "OWNERTEST" })
			end,
			(function() local t0; return function() t0 = t0 or G.frames; if G.frames - t0 > 240 then
				note("rename station " .. tostring(targets.station) .. ": its name is now '" .. nameOf(targets.station or -1) .. "'"); return true end end end)())
		step("destroy the host's line", function()
				if not targets.line then return note("no line to try") end
				uiRequest("makeLineDestroyCmd", { n = 1, [1] = targets.line })
			end,
			(function() local t0; return function() t0 = t0 or G.frames; if G.frames - t0 > 240 then
				note("destroy line " .. tostring(targets.line) .. ": it " .. (targets.line and api.engine.entityExists(targets.line) and "still exists" or "is gone")); return true end end end)())
		step("remove the host's station", function()
				if not targets.station then return note("no station to try") end
				removeTry("station", targets.station)
			end,
			(function() local t0; return function() t0 = t0 or G.frames; if G.frames - t0 > 360 then
				note("station " .. tostring(targets.station) .. " " .. (targets.station and api.engine.entityExists(targets.station) and "still exists here" or "is gone here")); return true end end end)())
		end
		if grantMode == "6" then
			-- (a grant starts a few steps after its acceptance: the demolition is asked once it has)
			step("the grant starts", function() end, (function() local t0; return function() t0 = t0 or G.frames; return G.frames - t0 > 600 end end)())
		end
		step("remove the host's depot", function()
				if not targets.depot then return note("no depot to try") end
				removeTry("depot", targets.depot)
			end,
			(function() local t0; return function() t0 = t0 or G.frames; if G.frames - t0 > 360 then
				note("depot " .. tostring(targets.depot) .. " " .. (targets.depot and api.engine.entityExists(targets.depot) and "still exists here" or "is gone here")); return true end end end)())
	elseif (C.ROLE ~= "client" or grantMode == "7") and grantMode ~= "9" then
		if grantMode == "7" and C.ROLE ~= "client" then
			-- (=7: the baseline of =6: the host demolishes its OWN depot with the same scripted build, nobody else involved)
			step("remove its own depot", function()
					if not targets.depot then return note("no depot to try") end
					removeTry("depot", targets.depot)
				end,
				(function() local t0; return function() t0 = t0 or G.frames; if G.frames - t0 > 600 then
					note("depot " .. tostring(targets.depot) .. " " .. (targets.depot and api.engine.entityExists(targets.depot) and "still exists here" or "is gone here")); return true end end end)())
		end
		step("watch", function() end, (function() local t0; return function() t0 = t0 or G.frames; return G.frames - t0 > 4200 end end)())
	end
	-- (MPFEVER_OWNERWATCH=<frames>: both games stay open that long, for a person to look at the pages and to take pictures)
	if tonumber(os.getenv("MPFEVER_OWNERWATCH") or "") then
		local keep = tonumber(os.getenv("MPFEVER_OWNERWATCH"))
		step("stay open", function() end, (function() local t0; return function() t0 = t0 or G.frames; return G.frames - t0 > keep end end)())
	end
	local i, since = 0, 0
	local function nextStep()
		i = i + 1
		local s = steps[i]
		if not s then
			G.waits[#G.waits + 1] = { at = G.frames + 120, fn = function()
				counts("after")
				for _, k in ipairs({ "veh", "line", "station", "depot" }) do
					note("on this game (" .. C.ROLE .. "): " .. k .. " " .. tostring(targets[k]) .. " " .. ((targets[k] and api.engine.entityExists(targets[k]) and ((k ~= "station" and k ~= "depot") or api.engine.getComponent(targets[k], api.type.ComponentType.CONSTRUCTION) ~= nil)) and "exists" or "is gone"))
				end
				G.waits[#G.waits + 1] = { at = G.frames + 300, fn = autoFinish }
			end }
			return
		end
		pcall(s.start)
		since = G.frames
		local sinceClock = os.clock()
		local function poll()
			local ok, d = pcall(s.done)
			if ok and d then return nextStep() end
			local limit = s.limit or (s.what == "stay open" and (tonumber(os.getenv("MPFEVER_OWNERWATCH")) or 0) + 1200 or 2400)
			if (s.secs and os.clock() - sinceClock > s.secs) or (not s.secs and G.frames - since > limit) then note(C.ROLE .. ": step '" .. s.what .. "': NOT DONE within " .. (s.secs or math.floor(limit / 60)) .. " s"); return nextStep() end
			G.waits[#G.waits + 1] = { at = G.frames + 30, fn = poll }
		end
		G.waits[#G.waits + 1] = { at = G.frames + 30, fn = poll }
	end
	nextStep()
end

-- Bankruptcy scenario (MPFEVER_SCENARIO=cobroke, companies mode, MPFEVER_BANKRUPT=3 for the host's rule): the client's company
-- spends all its money and 100000 more; the host's look at each new month counts it in debt; after 3 months it goes bankrupt
-- and the client gets a new company. Waits at most 12 minutes (the game's speed: MPFEVER_SPEED).
H.cobroke = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	local function note(t) AUTO.results[#AUTO.results + 1] = t; log("AUTOTEST " .. t) end
	if not (G.co and G.myCo) then note("cobroke: not in the companies mode"); return autoFinish() end
	if C.ROLE == "host" then note("host: rule " .. tostring((G.co.rules or {}).bankrupt) .. ", month " .. tostring(G.co.month) .. " (a month is " .. tostring(api.util.getDefaultMonthDuration()) .. " ms of game time)"); return autoFinish() end
	local first = G.myCo
	uiRequest("makeScriptingSendEventCmd", { n = 4, [1] = "mpfever", [2] = "mpfever", [3] = "co_test", [4] = { op = "broke", co = first } })
	local since = G.frames
	local lastDebt = nil
	local function poll()
		local c = CO.find(G.co, first)
		if c and c.debt ~= lastDebt then lastDebt = c.debt; note("company " .. first .. " in debt for " .. tostring(c.debt) .. " month(s) at t=" .. tostring(gameTime())) end
		if c and c.gone == "bankrupt" and G.myCo and G.myCo ~= first and not G.coNone then
			note("company " .. first .. " bankrupt after " .. math.floor((G.frames - since) / 60) .. " s; the client now plays company " .. tostring(G.myCo))
			G.waits[#G.waits + 1] = { at = G.frames + 900, fn = autoFinish }
			return
		end
		if G.frames - since > 60 * 720 then note("NOT bankrupt within 12 minutes (debt " .. tostring(c and c.debt) .. ")"); return autoFinish() end
		G.waits[#G.waits + 1] = { at = G.frames + 60, fn = poll }
	end
	G.waits[#G.waits + 1] = { at = G.frames + 60, fn = poll }
end

-- Broke scenario (companies mode): the host's company is left 100000 in debt; the other scenarios then show whether another
-- company can still build with its own money
H.broke = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	if C.ROLE ~= "host" then AUTO.results = { "host only" }; return autoFinish() end
	uiRequest("makeScriptingSendEventCmd", { n = 4, [1] = "mpfever", [2] = "mpfever", [3] = "broke", [4] = { x = 1 } })
	G.waits[#G.waits + 1] = { at = G.frames + 200, fn = function()
		pcall(function()
			local acc = api.engine.getComponent(api.engine.util.getPlayer(), api.type.ComponentType.ACCOUNT)
			AUTO.results[#AUTO.results + 1] = "host money " .. tostring(acc and acc.balance)
		end)
		autoFinish()
	end }
end

-- Buy2 scenario: two purchases a second apart, then each bought vehicle put on the line of the copied vehicle (as a
-- player does in the depot window); every game must end with the same vehicles (a purchase applied twice made a copy)
H.buy2 = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	local me = api.engine.util.getPlayer()
	local pick = nil
	for _, v in ipairs(R.entitiesWith("TRANSPORT_VEHICLE")) do
		local tv = api.engine.getComponent(v, api.type.ComponentType.TRANSPORT_VEHICLE)
		if tv and type(tv.depot) == "number" and tv.depot >= 0 and api.engine.entityExists(tv.depot) and tv.line and tv.line >= 0
			and (pick == nil or (R.ownerOf(v) == me and R.ownerOf(pick.v) ~= me)) then
			-- (a component read is only valid until the next one: its fields are copied now)
			pick = { v = v, depot = tv.depot, line = tv.line, cfg = C.marshal(tv.transportVehicleConfig) }
		end
	end
	if not pick then AUTO.results[#AUTO.results + 1] = "no vehicle with a depot and a line"; return autoFinish() end
	local before = {}
	for _, v in ipairs(R.entitiesWith("TRANSPORT_VEHICLE")) do before[v] = true end
	for k = 1, 2 do
		G.waits[#G.waits + 1] = { at = G.frames + k * 45, fn = function()
			uiRequest("makeVehicleBuyCmd", { n = 3, [1] = me, [2] = pick.depot, [3] = C.copy(pick.cfg) })
		end }
	end
	G.waits[#G.waits + 1] = { at = G.frames + 400, fn = function()
		local new = {}
		for _, v in ipairs(R.entitiesWith("TRANSPORT_VEHICLE")) do if not before[v] then new[#new + 1] = v end end
		AUTO.results[#AUTO.results + 1] = "bought " .. #new .. " vehicle(s) (2 asked)"
		for i, v in ipairs(new) do
			G.waits[#G.waits + 1] = { at = G.frames + i * 20, fn = function() uiRequest("makeVehicleSetLineCmd", { n = 3, [1] = v, [2] = pick.line, [3] = 0 }) end }
		end
		G.waits[#G.waits + 1] = { at = G.frames + 400, fn = function()
			for _, v in ipairs(new) do
				local tv = api.engine.getComponent(v, api.type.ComponentType.TRANSPORT_VEHICLE)
				AUTO.results[#AUTO.results + 1] = "vehicle " .. v .. " line " .. tostring(tv and tv.line)
			end
			autoFinish()
		end }
	end }
end

-- Sharemine scenario (companies mode): the client shares every station of its own (fee 500); pickcheck: each game asks its
-- interface whether the line tool may pick each station of another company (ui_mod.log "selftest window ... pickable")
H.sharemine = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	if C.ROLE == "host" then AUTO.results = { "client only" }; return autoFinish() end
	local me = api.engine.util.getPlayer()
	local n = 0
	pcall(function()
		for _, sg in ipairs(R.entitiesWith("STATION_GROUP")) do
			if R.ownerOf(sg) == me then
				uiRequest("makeScriptingSendEventCmd", { n = 4, [1] = "mpfever", [2] = "mpfever", [3] = "share", [4] = { key = R.sgKey(sg), fee = 500 } })
				n = n + 1
				AUTO.results[#AUTO.results + 1] = "share " .. R.sgKey(sg)
			end
		end
	end)
	AUTO.results[#AUTO.results + 1] = "asked to share " .. n .. " station(s) of mine"
	G.waits[#G.waits + 1] = { at = G.frames + 240, fn = autoFinish }
end

H.pickcheck = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	local me = api.engine.util.getPlayer()
	local list = {}
	pcall(function()
		for _, sg in ipairs(R.entitiesWith("STATION_GROUP")) do
			local o = R.ownerOf(sg)
			if o and o ~= me and o >= 0 then
				local key = R.sgKey(sg)
				local rule, fee = nil, 0
				if C.eco() then rule, fee = C.eco().stationRule(G.co or {}, key, CO.idOfEntity(G.co, o)) end
				if rule and rule ~= "private" and #list < 4 then list[#list + 1] = sg; AUTO.results[#AUTO.results + 1] = "foreign station " .. sg .. " " .. key .. " " .. rule .. " fee " .. fee end
			end
		end
	end)
	local i = 0
	local function nextOne()
		i = i + 1
		if not list[i] then return autoFinish() end
		local f = C.IO.open(C.DIR .. BS .. "ui_selftest.txt", "wb")
		if f then f:write(tostring(list[i])); f:close() end
		G.waits[#G.waits + 1] = { at = G.frames + 90, fn = nextOne }
	end
	nextOne()
end

-- Observe scenario: this game's own vehicles (line, next stop, state, speed) and the issues the game finds on its own lines
H.observe = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	local me = api.engine.util.getPlayer()
	pcall(function()
		for _, v in ipairs(R.entitiesWith("TRANSPORT_VEHICLE")) do
			if R.ownerOf(v) == me then
				local tv = api.engine.getComponent(v, api.type.ComponentType.TRANSPORT_VEHICLE)
				local mp = api.engine.getComponent(v, api.type.ComponentType.MOVE_PATH)
				local sp = "?"
				pcall(function() sp = string.format("%.1f", mp.dyn.speed) end)
				AUTO.results[#AUTO.results + 1] = "vehicle " .. v .. ": line " .. tostring(tv and tv.line) .. " stop " .. tostring(tv and tv.stopIndex)
					.. " state " .. tostring(tv and tv.state) .. " speed " .. sp .. (mp and "" or " (no path)")
			end
		end
	end)
	pcall(function()
		local issues = api.engine.util.line.getLinesIssues(me, false)
		local n = 0
		for line, iss in pairs(issues or {}) do
			n = n + 1
			AUTO.results[#AUTO.results + 1] = "line issue " .. tostring(line) .. ": " .. C.ser(C.marshal(iss)):sub(1, 300)
		end
		AUTO.results[#AUTO.results + 1] = "lines with issues: " .. n
	end)
	AUTO.results[#AUTO.results + 1] = "station fees earned: " .. C.ser((G.co and G.co.shareIncome) or {})
	G.waits[#G.waits + 1] = { at = G.frames + 30, fn = autoFinish }
end

-- Share scenario (companies mode): the host shares the stations of the save's first line (fee 1000 per stop); the client then
-- creates a line through them (scenario line) and pays for every stop
H.share = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	-- (0.5.2: the stations' own settings are in reg.stationRule)
	if C.ROLE ~= "host" then
		G.waits[#G.waits + 1] = { at = G.frames + 60, fn = function()
			local t = 0
			for _ in pairs((G.co and G.co.stationRule) or {}) do t = t + 1 end
			AUTO.results[#AUTO.results + 1] = "stations shared seen here: " .. t
			autoFinish()
		end }
		return
	end
	local ok, err = pcall(function()
		local lines = R.entitiesWith("LINE")
		local lc = api.engine.getComponent(lines[1], api.type.ComponentType.LINE)
		local n = 0
		for i = 1, #lc.stops do
			local sg = lc.stops[i].stationGroup
			uiRequest("makeScriptingSendEventCmd", { n = 4, [1] = "mpfever", [2] = "mpfever", [3] = "share", [4] = { key = R.sgKey(sg), fee = 1000 } })
			n = n + 1
		end
		AUTO.results[#AUTO.results + 1] = "asked to share " .. n .. " station(s)"
	end)
	if not ok then AUTO.results[#AUTO.results + 1] = "share error " .. tostring(err) end
	G.waits[#G.waits + 1] = { at = G.frames + 240, fn = function()
		local t = 0
		for _ in pairs((G.co and G.co.stationRule) or {}) do t = t + 1 end
		AUTO.results[#AUTO.results + 1] = "stations shared now: " .. t
		autoFinish()
	end }
end

-- Fees scenario: what the shared stations earned their company so far (logged by both games); the interface tells what the window
-- of the save's first station shows (ui_mod.log, "selftest window")
H.fees = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	AUTO.running = true
	AUTO.results = { "station fees earned: " .. C.ser((G.co and G.co.shareIncome) or {}) }
	AUTO.points = {}
	pcall(function()
		local lines = R.entitiesWith("LINE")
		local lc = api.engine.getComponent(lines[1], api.type.ComponentType.LINE)
		local f = C.IO.open(C.DIR .. BS .. "ui_selftest.txt", "wb")
		f:write(tostring(lc.stops[1].stationGroup))
		f:close()
	end)
	G.waits[#G.waits + 1] = { at = G.frames + 180, fn = autoFinish }
end

-- Station rules scenario (0.5.2; MPFEVER_SCENARIO=line,stoprule,stoprule in the companies mode, MPFEVER_SPEED=4 advised so that
-- the vehicles stop often): the client's line (scenario line) stops at the host's stations, open by default (free).
--  host, round 1: A) 15 s as they are: nothing earned, no vehicle followed (reg.vstop empty); B) its company's rule a toll of
--     500 per stop, 40 s: the earnings grow by multiples of 500, the first growth at most 500 per vehicle of the other companies'
--     lines (no round of a line charged at once); C) its rule open again and one station of the client's line private, 40 s: the
--     client's line keeps its stop there and pays 100 per stop (MPFEVER_PRIVATEFEE).
--  client, round 1: its line updated (a waiting time changed) while it keeps the private stop: refused on every game ("is
--     private" in both mod.logs, "refused" counted by the launcher, the waiting time unchanged); then 15 s of what it pays.
--  host, round 2: D) the station back to the company's rule (open), 15 s: nothing earned; E) its own toll of 1000, 25 s:
--     multiples of 1000; F) the company's rule open for every station (reset): no setting of its own left, 15 s: nothing earned,
--     no vehicle followed.
--  client, round 2: its line updated again: accepted now (the new waiting time is there).
-- The checkpoints and the launcher's last "sync:" line then say whether every game did the same.
H.stoprule = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	local function ev(name, param) uiRequest("makeScriptingSendEventCmd", { n = 4, [1] = "mpfever", [2] = "mpfever", [3] = name, [4] = param }) end
	local function note(t) AUTO.results[#AUTO.results + 1] = t; log("AUTOTEST stoprule " .. t) end
	local E = C.eco()
	if not (E and G.co and G.co.mode == "separate" and G.myCo and G.myEnt) then note("not in the companies mode"); return autoFinish() end
	G.stopruleRound = (G.stopruleRound or 0) + 1
	local round = G.stopruleRound
	local me, myEnt = G.myCo, G.myEnt
	local function sum(t) return math.floor(tonumber(t and t[tostring(me)]) or 0) end
	local function vstopCount() local n = 0; for _ in pairs((G.co and G.co.vstop) or {}) do n = n + 1 end; return n end
	local function ownCount()
		local n = 0
		for _, o in pairs((G.co and G.co.stationRule) or {}) do if type(o) == "table" and o.co == me then n = n + 1 end end
		return n
	end
	-- (the steps one after the other, real time: the launcher waits 180 s for each round)
	local steps, i = {}, 0
	local function nextStep()
		i = i + 1
		local s = steps[i]
		if not s then return autoFinish() end
		local okS, errS = pcall(s)
		if not okS then note("step " .. i .. " failed: " .. tostring(errS)); autoFinish() end
	end
	-- until cond() (at most `secs` seconds), then nextStep
	local function waitFor(what, cond, secs)
		local t0 = os.clock()
		local function look()
			local ok, yes = pcall(cond)
			if ok and yes then note(what .. ": applied after " .. string.format("%.1f", os.clock() - t0) .. " s"); return nextStep() end
			if os.clock() - t0 > secs then note(what .. ": NOT APPLIED after " .. secs .. " s"); return nextStep() end
			G.waits[#G.waits + 1] = { at = G.frames + 15, fn = look }
		end
		look()
	end
	-- what the company earns (field "shareIncome") or pays ("shareExpense") during `secs` seconds, looked at every 10 frames
	-- (a growth then holds one look of the fees, every 5 steps, most of the time): the whole sum, the first growth, and whether
	-- every growth is a multiple of `unit`
	local function sample(label, field, secs, unit, firstMax)
		local t0 = os.clock()
		local start = sum(G.co and G.co[field])
		local last, first, steps2, odd = start, nil, 0, 0
		local function look()
			local now = sum(G.co and G.co[field])
			if now ~= last then
				local d = now - last
				steps2 = steps2 + 1
				if not first then first = d end
				if unit and unit > 0 and d % unit ~= 0 then odd = odd + 1 end
				last = now
			end
			if os.clock() - t0 < secs then G.waits[#G.waits + 1] = { at = G.frames + 10, fn = look }; return end
			local t = label .. ": " .. field .. " +" .. (now - start) .. " in " .. secs .. " s (" .. steps2 .. " growth(s)"
				.. (unit and ("; not a multiple of " .. unit .. ": " .. odd) or "")
				.. (first and ("; first +" .. first) or "") .. (firstMax and first and (first <= firstMax and " (at most " .. firstMax .. ": OK)" or " (MORE THAN " .. firstMax .. ")") or "")
				.. "), vehicles followed " .. vstopCount()
			note(t)
			nextStep()
		end
		look()
	end
	if C.ROLE == "host" then
		-- the other companies' lines stopping at this company's stations: their vehicles, and one such station
		local nVeh, key, nLines = 0, nil, 0
		for _, l in ipairs(R.entitiesWith("LINE")) do
			local lo = R.ownerOf(l)
			if lo and lo ~= myEnt then
				local mineHere = false
				pcall(function()
					local lc = api.engine.getComponent(l, api.type.ComponentType.LINE)
					local sgs = {}
					for k = 1, #lc.stops do sgs[k] = lc.stops[k].stationGroup end
					for _, sg in ipairs(sgs) do
						if R.ownerOf(sg) == myEnt then
							mineHere = true
							local k = R.sgKey(sg)
							if not key and k:sub(1, 3) ~= "id:" then key = k end
						end
					end
				end)
				if mineHere then
					nLines = nLines + 1
					pcall(function() nVeh = nVeh + #api.engine.system.transportVehicleSystem.getLineVehicles(l) end)
				end
			end
		end
		note("round " .. round .. ": " .. nLines .. " line(s) of other companies stop at this company's stations, " .. nVeh .. " vehicle(s), station " .. tostring(key))
		if not key then note("no station of this company on another company's line (run the scenario line before)"); return autoFinish() end
		local function myRule() local r = G.co.stops and G.co.stops[tostring(me)]; return r and r.rule end
		local function stationOwn() local o = G.co.stationRule and G.co.stationRule[key]; return o and o.rule end
		if round == 1 then
			local r0, f0 = E.stationRule(G.co, key, me)
			note("A: station " .. key .. " " .. tostring(r0) .. " " .. tostring(f0) .. " (expected open)")
			steps = {
				function() sample("A open", "shareIncome", 15, nil, nil) end,
				function() ev("co_stop_rule", { rule = "toll", fee = 500 }); waitFor("B toll 500", function() return myRule() == "toll" end, 10) end,
				function() sample("B toll 500", "shareIncome", 40, 500, 500 * math.max(1, nVeh)) end,
				function()
					ev("co_stop_rule", { rule = "open" })
					ev("share", { key = key, rule = "private" })
					waitFor("C open, station private", function() return myRule() == "open" and stationOwn() == "private" end, 10)
				end,
				function() sample("C private, its lines pay " .. tostring(E.STOP_FEE_DEFAULT), "shareIncome", 40, E.STOP_FEE_DEFAULT, nil) end,
			}
		else
			steps = {
				function() ev("share", { key = key, rule = "co" }); waitFor("D station back to the company's rule", function() return stationOwn() == nil end, 10) end,
				function() sample("D open", "shareIncome", 15, nil, nil) end,
				function() ev("share", { key = key, rule = "toll", fee = 1000 }); waitFor("E station toll 1000", function() return stationOwn() == "toll" end, 10) end,
				function() sample("E toll 1000", "shareIncome", 25, 1000, 1000 * math.max(1, nVeh)) end,
				function() ev("co_stop_rule", { rule = "open", reset = true }); waitFor("F open for every station", function() return myRule() == "open" and ownCount() == 0 end, 10) end,
				function() sample("F open, reset", "shareIncome", 15, nil, nil) end,
				function() note("F: settings of its own left " .. ownCount() .. ", vehicles followed " .. vstopCount()); nextStep() end,
			}
		end
		return nextStep()
	end
	-- the client: its line that stops at another company's station
	local line = G.stopruleLine
	if not line then
		for _, l in ipairs(R.entitiesWith("LINE")) do
			if not line and R.ownerOf(l) == myEnt then
				pcall(function()
					local lc = api.engine.getComponent(l, api.type.ComponentType.LINE)
					local sgs = {}
					for k = 1, #lc.stops do sgs[k] = lc.stops[k].stationGroup end
					for _, sg in ipairs(sgs) do
						local o = R.ownerOf(sg)
						if o and o ~= myEnt and CO.idOfEntity(G.co, o) then line = l end
					end
				end)
			end
		end
		G.stopruleLine = line
	end
	if not line then note("no line of this company stops at another company's station (run the scenario line before)"); return autoFinish() end
	local function waiting() return api.engine.getComponent(line, api.type.ComponentType.LINE).stops[1].minWaitingTime end
	local before = waiting()
	local want = (before or 0) + 7
	note("round " .. round .. ": line " .. line .. ", stop 1 waits " .. tostring(before) .. ", asked " .. want)
	steps = {
		function()
			local lc = C.marshal(api.engine.getComponent(line, api.type.ComponentType.LINE))
			lc.stops[1].minWaitingTime = want
			lc.stops[1].maxWaitingTime = math.max(tonumber(lc.stops[1].maxWaitingTime) or 0, want + 60)
			uiRequest("makeLineUpdateCmd", { n = 2, [1] = line, [2] = lc })
			G.waits[#G.waits + 1] = { at = G.frames + 300, fn = function()
				local now = waiting()
				note("line update " .. (now == want and "ACCEPTED" or "refused") .. " (stop 1 waits " .. tostring(now) .. "; expected "
					.. (round == 1 and "refused: a private station" or "accepted") .. ")")
				nextStep()
			end }
		end,
		function() sample("client pays", "shareExpense", 15, round == 1 and E.STOP_FEE_DEFAULT or nil, nil) end,
	}
	nextStep()
end

-- API probe (diagnostic): which native types a script can make, and their members (for trees and ground paint)
H.apiprobe = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	local names = { "ConstructionEntity", "Proposal.ConstructionEntity", "Construction", "SubConstruction", "Subconstruction", "ModelInstance",
		"ModelInstanceList", "Proposal", "ProposalTerrain", "Proposal.Terrain", "TerrainProposal", "GridVec2f", "GridFloat", "GridU8", "GridVec4f",
		"TerrainMaterialMod", "MaterialMod", "Model", "ModelInstanceProposal", "SimpleProposal.ConstructionEntity", "Asset", "AssetEntity" }
	for _, n in ipairs(names) do
		local ok, info = pcall(function()
			local t = api.type
			for part in n:gmatch("[^.]+") do t = t[part] end
			if t == nil then return "absent" end
			local okn, obj = pcall(function() return t.new() end)
			if not okn then return "type, new() fails: " .. tostring(obj):sub(1, 80) end
			local m = C.members(obj)
			local ms = {}
			if m then for i = 1, #m do ms[#ms + 1] = tostring(m[i]) end end
			return "members {" .. table.concat(ms, ",") .. "}"
		end)
		local line = n .. ": " .. (ok and tostring(info) or ("error " .. tostring(info):sub(1, 80)))
		log("APIPROBE " .. line)
		AUTO.results[#AUTO.results + 1] = line
	end
	-- the terrain part of a native proposal
	pcall(function()
		local P = api.type.Proposal.new()
		local m = C.members(P.terrain)
		local ms = {}
		if m then for i = 1, #m do ms[#ms + 1] = tostring(m[i]) end end
		local line = "Proposal.terrain members {" .. table.concat(ms, ",") .. "}"
		log("APIPROBE " .. line)
		AUTO.results[#AUTO.results + 1] = line
		local ce = C.members(P.toAdd)
		log("APIPROBE Proposal.toAdd: " .. tostring(P.toAdd) .. " " .. tostring(#P.toAdd))
	end)
	autoFinish()
end

-- Tree probe (diagnostic): what the constructions without a file (assets: trees, rocks placed with the brush) look like
H.treeprobe = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	if C.ROLE ~= "host" then AUTO.results = { "host only" } return autoFinish() end
	local blank, files = {}, {}
	for _, e in ipairs(R.entitiesWith("CONSTRUCTION")) do
		local c = api.engine.getComponent(e, api.type.ComponentType.CONSTRUCTION)
		local f = c and tostring(c.fileName) or "?"
		files[f] = (files[f] or 0) + 1
		if f == "" then blank[#blank + 1] = e end
	end
	local t = {}
	for f, n in pairs(files) do if n > 3 or f == "" then t[#t + 1] = f .. "=" .. n end end
	table.sort(t)
	log("TREEPROBE constructions by file: " .. table.concat(t, " "):sub(1, 1500))
	AUTO.results[#AUTO.results + 1] = "constructions without file: " .. #blank
	if blank[1] then
		local e = blank[1]
		pcall(function()
			C.appendFile(C.DIR .. BS .. "treeprobe.txt", "==== CONSTRUCTION " .. e .. NL .. C.dump(api.engine.getComponent(e, api.type.ComponentType.CONSTRUCTION)):sub(1, 20000) .. NL)
			C.appendFile(C.DIR .. BS .. "treeprobe.txt", "==== MODEL_INSTANCE_LIST " .. e .. NL .. C.dump(api.engine.getComponent(e, api.type.ComponentType.MODEL_INSTANCE_LIST)):sub(1, 8000) .. NL)
			for _, n in ipairs({ "PLAYER_OWNED", "TOWN_BUILDING", "NAME", "BOUNDING_VOLUME", "COLLIDER", "PARCEL" }) do
				local okc, cc = pcall(function() return api.engine.getComponent(e, api.type.ComponentType[n]) end)
				if okc and cc then C.appendFile(C.DIR .. BS .. "treeprobe.txt", "==== " .. n .. NL .. C.dump(cc):sub(1, 2000) .. NL) end
			end
		end)
	end
	-- the models a brush offers (trees)
	pcall(function()
		local list = {}
		api.res.modelRep.forEachModelWithMetadata("tree", function(resName) if #list < 5 then list[#list + 1] = resName end end)
		log("TREEPROBE tree models: " .. table.concat(list, ", "))
		AUTO.results[#AUTO.results + 1] = "tree models: " .. table.concat(list, ", ")
	end)
	pcall(function()
		local ce = api.type.Proposal.ConstructionEntity.new()
		C.appendFile(C.DIR .. BS .. "treeprobe.txt", "==== new Proposal.ConstructionEntity" .. NL .. C.dump(ce):sub(1, 6000) .. NL)
		local con = api.type.Construction.new()
		C.appendFile(C.DIR .. BS .. "treeprobe.txt", "==== new Construction" .. NL .. C.dump(con):sub(1, 6000) .. NL)
	end)
	autoFinish()
end

-- Asset scenario: trees placed (1) as the brush makes them (a construction without a file, its models inline), when a script can
-- make that, and (2) with the mod's own construction; the other game must end with the same trees
local function assetCount()
	local n = 0
	for _, e in ipairs(R.entitiesWith("CONSTRUCTION")) do
		local c = api.engine.getComponent(e, api.type.ComponentType.CONSTRUCTION)
		if c and R.isAssetFile(c.fileName) then n = n + 1 end
	end
	return n
end

H.assettest = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	local function say(t) log("AUTOTEST assets " .. t) AUTO.results[#AUTO.results + 1] = t end
	-- (the client builds: the game log of the game started last is the one kept)
	if C.ROLE ~= "client" then
		G.waits[#G.waits + 1] = { at = G.frames + 120, fn = function() say("asset constructions here: " .. assetCount()) autoFinish() end }
		return
	end
	local model = nil
	pcall(function() api.res.modelRep.forEachModelWithMetadata("tree", function(resName) if not model and resName:find("trees", 1, true) then model = resName end end) end)
	pcall(function() if not model then api.res.modelRep.forEachModelWithMetadata("tree", function(resName) model = model or resName end) end end)
	say("model " .. tostring(model) .. ", con " .. tostring(assetConName()) .. ", asset constructions before " .. assetCount())
	local ends = deadEnds()
	local q = nodePosition(ends[((p.offset or 0) * 13 + 5) % #ends + 1])
	local function tf(dx, dy)
		local x, y = q.x + dx, q.y + dy
		return api.type.Mat4f.new(api.type.Vec4f.new(1, 0, 0, 0), api.type.Vec4f.new(0, 1, 0, 0), api.type.Vec4f.new(0, 0, 1, 0), api.type.Vec4f.new(x, y, groundZ(x, y, q.z), 1))
	end
	-- (1) the brush's kind of construction
	local okN, errN = pcall(function()
		local P = api.type.Proposal.new()
		local ce = api.type.Proposal.ConstructionEntity.new()
		ce.fileName = ""
		ce.transf = tf(25, 25)
		ce.playerEntity = api.engine.util.getPlayer()
		local con = ce.construction
		local subs = con.subconstructions
		say("native construction: subconstructions " .. tostring(subs) .. " (" .. tostring(#subs) .. ")")
		pcall(function() say("native construction: subconstruction members " .. C.ser(C.members(subs[1]) or {})) end)
	end)
	if not okN then say("native construction: " .. shortErr(errN)) end
	-- (2) the mod's construction, as another game rebuilds a brush stroke
	local okM, errM = pcall(function()
		local sp = api.type.SimpleProposal.new()
		local cons = {}
		for k = 1, 3 do
			local ce = api.type.SimpleProposal.ConstructionEntity.new()
			ce.fileName = assetConName()
			ce.params = { mpfModels = { { id = model, transf = { 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1 } }, { id = model, transf = { 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 4, 3, 0, 1 } } }, seed = 1 }
			ce.transf = tf(20 + 9 * k, -20)
			ce.playerEntity = api.engine.util.getPlayer()
			pcall(function() ce.name = "" end)
			cons[k] = ce
		end
		sp.constructionsToAdd = cons
		local ctx = playerContext()
		deferredSend(G.wbp(sp, ctx, os.getenv("MPFEVER_ASSETIE") == "1", true), function(res, success, ear)
			local why = ""
			if not success then pcall(function() why = C.ser(C.marshal(res.resultProposalData.errorState.messages)) end) end
			say("mod construction: " .. (success and "BUILT" or ("refused " .. why)) .. ", result entities " .. C.ser(C.marshal(res.resultEntities)):sub(1, 200) .. ", now " .. assetCount())
			G.waits[#G.waits + 1] = { at = G.frames + 30, fn = function()
				pcall(function()
					for _, e in ipairs(G.madeEntities(res, ear)) do
						local have = {}
						for _, n in ipairs({ "CONSTRUCTION", "MODEL_INSTANCE_LIST", "PLAYER_OWNED", "NAME", "SUBCONSTRUCTION", "TOWN_BUILDING", "BOUNDING_VOLUME", "TRANSFORM" }) do
							local okc, cc = pcall(function() return api.engine.getComponent(e, api.type.ComponentType[n]) end)
							if okc and cc then have[#have + 1] = n end
						end
						local okc, c = pcall(function() return api.engine.getComponent(e, api.type.ComponentType.CONSTRUCTION) end)
						say("entity " .. tostring(e) .. " exists " .. tostring(api.engine.entityExists(e)) .. " {" .. table.concat(have, ",") .. "} file " .. tostring(okc and c and c.fileName))
					end
				end)
			end }
			G.waits[#G.waits + 1] = { at = G.frames + 240, fn = function()
				local names = {}
				for _, e in ipairs(R.entitiesWith("CONSTRUCTION")) do
					local c = api.engine.getComponent(e, api.type.ComponentType.CONSTRUCTION)
					if c and tostring(c.fileName):find("mpf", 1, true) then names[#names + 1] = tostring(c.fileName) end
				end
				say("asset constructions here: " .. assetCount() .. " {" .. table.concat(names, ","):sub(1, 200) .. "}")
				autoFinish()
			end }
		end)
	end)
	if not okM then say("mod construction: " .. shortErr(errM)) autoFinish() end
end

-- Tree groups described (MPFEVER_SCENARIO=assetdescribe, no build, any savegame, e.g. k98resync): the first 30 groups of trees
-- (AssetGroup) within 400 m of a dead end of the street network (else of the camera), each with its numbers of fat and thin
-- models, what 0.5.1 made of it (nil for a forest of thin models only: its removal was dropped, the 22:30 resync) and the new
-- description, found again here by its id and by its place alone (the octree search another game makes when the id differs).
-- Then what the engine made of the trees this game rebuilt for another player (after a treeerase, e.g.
-- MPFEVER_SCENARIO=treeerase,assetdescribe): an AssetGroup as the builder's trees, or not.
-- Check in mod.log ("AUTOTEST assetdescribe"): no "new nil", "by place" names the group itself, the same lines on both games.
H.assetdescribe = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	local function say(t) log("AUTOTEST assetdescribe " .. t) AUTO.results[#AUTO.results + 1] = t end
	local ok, err = pcall(function()
		-- (the first of the street network's first 10 dead ends with trees around: the same place on every game of one savegame;
		-- else the camera's place)
		local c, list = nil, {}
		local ends = deadEnds()
		for k = 1, math.min(10, #ends) do
			local q = nodePosition(ends[k])
			if not c and q then
				local l = R.assetsNear(q, 400, "ASSET_GROUP")
				if #l > 0 then c, list = q, l end
			end
		end
		if not c then
			pcall(function()
				local d = api.gui.camera.getCameraData()
				local x, y = d.x, d.y
				if x == nil then x, y = d[1], d[2] end
				if type(x) == "number" and type(y) == "number" then c = { x = x, y = y, z = 0 } end
			end)
			c = c or { x = 0, y = 0, z = 0 }
			list = R.assetsNear(c, 400, "ASSET_GROUP")
		end
		say(#list .. " tree group(s) within 400 m of " .. string.format("%.0f,%.0f", c.x, c.y))
		local n, thinOnly, oldNil, newNil, byId, byPlace = math.min(30, #list), 0, 0, 0, 0, 0
		for i = 1, n do
			local g = list[i]
			local nf, nt = R.instanceCounts(g)
			if nf == 0 and nt > 0 then thinOnly = thinOnly + 1 end
			local okO, old = pcall(R.describeAssetOld, g)
			if not (okO and old) then oldNil = oldNil + 1 end
			local okN, d = pcall(R.describe, "con", g)
			local line = "group " .. g .. ": fat " .. nf .. ", thin " .. nt .. ", 0.5.1 " .. ((okO and old) and "ok" or "nil") .. ", new "
			if okN and type(d) == "table" then
				local okI, i1 = pcall(R.resolve, d)
				local okP, i2 = pcall(R.resolve, { k = d.k, id = -1, p = d.p, m = d.m, bb = d.bb })
				i1, i2 = okI and i1 or nil, okP and i2 or nil
				if i1 == g then byId = byId + 1 end
				if i2 == g then byPlace = byPlace + 1 end
				local q = d.p
				line = line .. tostring(d.k) .. " " .. (q and string.format("%.2f,%.2f,%.2f", q.x, q.y, q.z or 0) or "without a place") .. " " .. tostring(d.m)
					.. " n " .. tostring(d.n) .. (d.ag and " ag" or "") .. (d.bb and " bbox" or "") .. ", by id " .. tostring(i1) .. ", by place " .. tostring(i2)
			else
				newNil = newNil + 1
				line = line .. "nil" .. (okN and "" or (" (" .. shortErr(d) .. ")"))
			end
			say(line)
		end
		say(string.format("summary: %d group(s), %d of thin models only, 0.5.1 nil %d, new nil %d, found by id %d, by place %d", n, thinOnly, oldNil, newNil, byId, byPlace))
		local rep = G.assetReplayed or {}
		if #rep == 0 then say("no tree rebuilt here for another player yet (run treeerase before this scenario)") end
		for _, e in ipairs(rep) do say("rebuilt trees " .. e .. ": " .. R.assetComponents(e)) end
	end)
	if not ok then say("error " .. shortErr(err)) end
	autoFinish()
end

-- Tree erase scenario (MPFEVER_SCENARIO=treeerase,newroad with MPFEVER_PAUSED=1, as the friends' bulldozer click on one tree of a
-- forest in a pause at 22:23): this game takes one tree out of a group of trees the way the bulldozer does, in ONE build: the group
-- removed, its other trees built again in one construction (the mod's asset construction here: a script cannot make one without a
-- file). The group is a small forest of thin models when there is one near the street network (the kind 0.5.1 could not describe).
-- MPFEVER_TREEERASE=whole removes the whole group (the bulldozer on a group of one tree: nothing added, a build 0.5.1 replayed
-- nowhere); =reforest sends the engine's own reforestation proposal (groups recycled into constructions without a file, as the tree
-- brush does) when it has groups to recycle, else one tree as by default; =lasttree takes the group's last tree out instead of its
-- first (the removal is then described by that tree, not by the first one the build keeps: the same checks as by default).
-- Check: this game logs "assets placed ... N removed, 0 not described" and "AUTOTEST treeerase ...: BUILT", then the group gone
-- ("here after the build: exists false", or its id taken again by the new trees); the other game "ASSET REPLAY ...: N removed (G):
-- BUILT" and "removed tree group(s) gone here: yes"; nowhere "asset removal not found" nor a resync; the newroad after it prints the
-- same "build ids" on both games. As 0.5.1 (MPFEVER_ASSETREF=0, MPFEVER_ASSETCAPTURE=0, MPFEVER_ASSETSTRICT=0): "0 removed" and the
-- build ids shifted by one, expected.
-- (autotest treeremove) The engine's own removal proposal for a group of trees (api.engine.util.proposal.createProposalRemove,
-- what the game's scripts use to demolish an industry): built by this game as a player's build, the other games replay it.
-- A script proposal with a group of trees in constructionsToRemove is refused ("Unknown exception", treeerase 2026-10-25).
H.treeremove = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	local function say(t) log("AUTOTEST treeremove " .. t) AUTO.results[#AUTO.results + 1] = t end
	local ok, sent = pcall(function()
		local ends = deadEnds()
		local best = nil
		for j = 0, math.min(5, #ends - 1) do
			local q = nodePosition(ends[((p.offset or 0) * 13 + 5 + j * 7) % #ends + 1])
			for _, e in ipairs(q and R.assetsNear(q, 300, "ASSET_GROUP") or {}) do
				if R.isTreeGroup(e) and (best == nil or e < best) then best = e end
			end
		end
		local g = best
		if not g then say("no group of trees near the street network's dead ends") return false end
		local d = R.describe("con", g)
		if d and d.p then AUTO.points[#AUTO.points + 1] = { x = d.p.x, y = d.p.y, z = d.p.z or 0 } end
		local okP, P = pcall(api.engine.util.proposal.createProposalRemove, g, playerContext())
		-- (refused for a group of trees, "Unknown exception", 2026-10-25: a native proposal naming the group, as G.treeProposal;
		-- MPFEVER_TREEREMOVE=engine: the engine's removal only)
		if (not okP or not P) and os.getenv("MPFEVER_TREEREMOVE") ~= "engine" then
			say("group " .. g .. ": createProposalRemove " .. shortErr(P) .. ": a native proposal instead")
			okP, P = pcall(function()
				local q = api.type.Proposal.new()
				q.toRemove = { g }
				return q
			end)
		end
		if not okP or not P then say("group " .. g .. ": no removal proposal " .. shortErr(P)) return false end
		local nr = -1
		pcall(function() nr = P.toRemove_native:size() end)
		if nr < 0 then pcall(function() nr = #P.toRemove end) end
		say("group " .. g .. " (" .. R.assetComponents(g) .. "): the removal proposal removes " .. tostring(nr))
		deferredSend(G.wbp(P, playerContext(), false, true), function(res, success)
			local why = ""
			if not success then pcall(function() why = C.ser(C.marshal(res.resultProposalData.errorState.messages)) end) end
			say("removal of group " .. g .. ": " .. (success and "BUILT" or ("refused " .. why)))
			G.waits[#G.waits + 1] = { at = G.frames + 30, fn = function()
				say("group " .. g .. " here after the build: " .. (R.isTreeGroup(g) and "STILL HERE" or "gone"))
				G.waits[#G.waits + 1] = { at = G.frames + 60, fn = autoFinish }
			end }
		end)
		return true
	end)
	if not ok then say("error " .. shortErr(sent)) end
	if not (ok and sent) then autoFinish() end
end

H.treeerase = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	local function say(t) log("AUTOTEST treeerase " .. t) AUTO.results[#AUTO.results + 1] = t end
	local mode = os.getenv("MPFEVER_TREEERASE") or "onetree"
	local ok, sent = pcall(function()
		local P, what, g, kept = nil, nil, nil, {}
		if mode == "reforest" then
			for seed = 1, 5 do
				if not P then
					local okP, q = pcall(function() return api.engine.util.proposal.makeReforestationProposal(seed, 4, 10) end)
					local nr, na = 0, 0
					if okP and q then pcall(function() nr, na = #q.toRemove, #q.toAdd end) end
					if nr > 0 then
						P = q
						what = "reforestation (seed " .. seed .. "): " .. nr .. " group(s) recycled, " .. na .. " construction(s)"
						pcall(function()
							for i = 1, math.min(nr, 5) do
								local e = q.toRemove[i]
								local d = R.describe("con", e)
								say("recycled group " .. tostring(e) .. ": " .. R.assetComponents(e) .. ", described " .. (d and (tostring(d.k) .. (d.p and "" or " without a place")) or "nil"))
							end
						end)
					end
				end
			end
			if not P then say("reforestation: no group to recycle (no forest_mask, or no tile qualifies): one tree instead") end
		end
		if not P then
			-- (a small forest of thin models first, then the smallest group of two trees or more, then any)
			local ends = deadEnds()
			local best, bestScore = nil, nil
			for j = 0, math.min(5, #ends - 1) do
				local q = nodePosition(ends[((p.offset or 0) * 13 + 5 + j * 7) % #ends + 1])
				for _, e in ipairs(q and R.assetsNear(q, 300, "ASSET_GROUP") or {}) do
					if R.isTreeGroup(e) then
						local nf, nt = R.instanceCounts(e)
						local n = nf + nt
						local score = (nf == 0 and n >= 2 and n <= 200) and n or (n >= 2 and 1000 + n or 1000000)
						if n > 0 and (bestScore == nil or score < bestScore or (score == bestScore and e < best)) then best, bestScore = e, score end
					end
				end
			end
			g = best
			if not g then say("no group of trees within 300 m of the street network's dead ends") return false end
			-- its trees, each with its matrix (a thin model has an angle and a scale instead)
			local inst = {}
			R.eachInstance(g, function(id, q, it, thin)
				if not q then return end
				local tf
				if thin then
					local a, s = 0, 1
					pcall(function() a, s = it.rot or 0, it.scale or 1 end)
					local c, si = math.cos(a) * s, math.sin(a) * s
					tf = { c, si, 0, 0, -si, c, 0, 0, 0, 0, s, 0, q.x, q.y, q.z, 1 }
				else
					tf = {}
					local m = it.transf
					for k = 1, 16 do tf[k] = m[k] end
				end
				inst[#inst + 1] = { id = id, tf = tf }
			end)
			local d = R.describe("con", g)
			local old = R.describeAssetOld(g)
			say("group " .. g .. ": " .. R.assetComponents(g) .. ", " .. #inst .. " read; described " .. (d and (tostring(d.k) .. " " .. tostring(d.m) .. (d.p and "" or " without a place")) or "nil")
				.. "; 0.5.1 described it " .. (old and "with a place" or "NOT (nil)"))
			if d and d.p then AUTO.points[#AUTO.points + 1] = { x = d.p.x, y = d.p.y, z = d.p.z or 0 } end
			-- (a model of the game is named with "::/" for the mod's construction, see mpfever_asset.script)
			local function loadable(id)
				local raw = ""
				pcall(function() raw = tostring(api.res.modelRep.getName(id) or "") end)
				if raw:find("::", 1, true) then return raw end
				if raw:sub(1, 1) == "/" then return "::" .. raw end
				return "::/" .. raw
			end
			local sp = api.type.SimpleProposal.new()
			sp.constructionsToRemove = { g }
			if mode ~= "whole" and #inst >= 2 then
				-- (the first tree out, the others kept, relative to the first kept one; MPFEVER_TREEERASE=lasttree: the last tree out,
				-- the group's first kept: the removal must then be described by the felled tree, see R.describe's kept)
				local out = (mode == "lasttree") and #inst or 1
				local b = nil
				local models = {}
				for k = 1, #inst do
					if k ~= out then
						b = b or { x = inst[k].tf[13], y = inst[k].tf[14], z = inst[k].tf[15] }
						local t = {}
						for q = 1, 16 do t[q] = inst[k].tf[q] end
						t[13], t[14], t[15] = t[13] - b.x, t[14] - b.y, t[15] - b.z
						models[#models + 1] = { id = loadable(inst[k].id), transf = t }
					end
				end
				local V = api.type.Vec4f.new
				local ce = api.type.SimpleProposal.ConstructionEntity.new()
				ce.fileName = assetConName()
				ce.params = { mpfModels = models, seed = 1 }
				ce.transf = api.type.Mat4f.new(V(1, 0, 0, 0), V(0, 1, 0, 0), V(0, 0, 1, 0), V(b.x, b.y, b.z, 1))
				ce.playerEntity = api.engine.util.getPlayer()
				pcall(function() ce.name = "" end)
				sp.constructionsToAdd = { ce }
				kept = { ce }
				what = "one tree taken out of group " .. g .. " (" .. #models .. " kept tree(s) built again)"
			else
				what = "group " .. g .. " removed whole (" .. #inst .. " tree(s))"
			end
			P = sp
		end
		local function built(res, success, ear)
			local why = ""
			if not success then pcall(function() why = C.ser(C.marshal(res.resultProposalData.errorState.messages)) end) end
			say(what .. ": " .. (success and "BUILT" or ("refused " .. why)))
			local made = G.madeEntities(res, ear)
			G.waits[#G.waits + 1] = { at = G.frames + 30, fn = function()
				if g then
					local reused = false
					for _, e in ipairs(made) do if e == g then reused = true end end
					say("group " .. g .. " here after the build: " .. R.assetComponents(g)
						.. (reused and " (its id taken again by the new trees)" or (R.isTreeGroup(g) and " STILL HERE" or "")))
				end
				for i = 1, math.min(#made, 5) do say("made " .. made[i] .. ": " .. R.assetComponents(made[i])) end
				G.waits[#G.waits + 1] = { at = G.frames + 60, fn = autoFinish }
			end }
		end
		-- (a script's proposal naming the group is refused by the factory: one native build as the bulldozer's, G.treeProposal;
		-- MPFEVER_TREENATIVE=0: the script's proposal, as before)
		if g and mode ~= "reforest" and os.getenv("MPFEVER_TREENATIVE") ~= "0" and os.getenv("MPFEVER_ASSETOLDFLAGS") ~= "1" then
			local function dry(cmd, cb)
				toSim("replaying", { nots = true })
				replaySend(cmd, cb)
			end
			G.treeProposal({ g }, kept, playerContext(), true, dry, function(cmd, how, builtDry)
				say(how)
				if not cmd then G.waits[#G.waits + 1] = { at = G.frames + 30, fn = autoFinish } return end
				deferredSend(cmd, function(res, success, ear) G.treeDryRes = nil built(res, success, ear) end)
			end)
			return true
		end
		deferredSend(G.wbp(P, playerContext(), false, true), built)
		return true
	end)
	if not ok then say("error " .. shortErr(sent)) end
	if not (ok and sent) then autoFinish() end
end

-- Waypoint scenario (issue #27): a waypoint added after the first stop of a train line, on a track its train drives on,
-- through the line window's command; then every game must have it
H.waypoint = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	local ok, err = pcall(function()
		AUTO.running = true
		AUTO.results = {}
		AUTO.points = {}
		-- a train on a line, and a track segment of its path (a waypoint is a place on a lane: the path's edge ids are such places)
		local pick = nil
		for _, v in ipairs(R.entitiesWith("TRANSPORT_VEHICLE")) do
			local tv = api.engine.getComponent(v, api.type.ComponentType.TRANSPORT_VEHICLE)
			local mp = api.engine.getComponent(v, api.type.ComponentType.MOVE_PATH)
			if tv and mp and type(tv.line) == "number" and tv.line >= 0 then
				if not AUTO.mpShown then
					AUTO.mpShown = true
					pcall(function() log("AUTOTEST waypoint: a vehicle's path " .. C.ser(C.marshal(mp.path)):sub(1, 700)) end)
				end
				local okp, errp = pcall(function()
					local edges = mp.path.edges
					AUTO.wpSeen = (AUTO.wpSeen or 0) + 1
					for i = math.max(1, math.floor(#edges / 2)), #edges do
						local eid = edges[i].edgeId
						local e = eid.entity
						local isEdge = api.engine.getComponent(e, api.type.ComponentType.BASE_EDGE) ~= nil
						local isStreet = api.engine.getComponent(e, api.type.ComponentType.BASE_EDGE_STREET) ~= nil
						AUTO.wpEdges = (AUTO.wpEdges or 0) + (isEdge and 1 or 0)
						AUTO.wpStreets = (AUTO.wpStreets or 0) + (isStreet and 1 or 0)
						if isEdge and not isStreet then
							pick = pick or { line = tv.line, e = e, index = eid.index, veh = v }
							break
						end
						-- (else a street: the same kind of place on a lane, for a save without trains)
						if isEdge and not AUTO.wpStreet and os.getenv("MPFEVER_WP_STREET") then AUTO.wpStreet = { line = tv.line, e = e, index = eid.index, veh = v } end
					end
				end)
				if not okp and not AUTO.mpErr then AUTO.mpErr = true; log("AUTOTEST waypoint: path not read: " .. tostring(errp)) end
			end
			if pick and (C.ROLE == "host" or pick.veh ~= v) then break end
		end
		pick = pick or AUTO.wpStreet
		AUTO.wpStreet = nil
		if not pick then
			AUTO.results[#AUTO.results + 1] = "waypoint: no train on a track (vehicles on lines " .. tostring(AUTO.wpSeen) .. ", path edges that are segments "
				.. tostring(AUTO.wpEdges) .. ", streets " .. tostring(AUTO.wpStreets) .. ")"
			return autoFinish()
		end
		local function count()
			local n = 0
			pcall(function()
				local lc = api.engine.getComponent(pick.line, api.type.ComponentType.LINE)
				for i = 1, #lc.stops do n = n + #lc.stops[i].waypoints end
			end)
			return n
		end
		local before = count()
		local lc = C.marshal(api.engine.getComponent(pick.line, api.type.ComponentType.LINE))
		local wps = lc.stops[1].waypoints or {}
		wps[#wps + 1] = { tag = before + 10, edgePos = { edgeId = { entity = pick.e, index = pick.index }, param = (C.ROLE == "host") and 0.3 or 0.6 } }
		lc.stops[1].waypoints = wps
		uiRequest("makeLineUpdateCmd", { n = 2, [1] = pick.line, [2] = lc })
		log("AUTOTEST waypoint on line " .. pick.line .. ", track " .. pick.e .. " lane " .. tostring(pick.index) .. ", waypoints before " .. before)
		G.waits[#G.waits + 1] = { at = G.frames + 400, fn = function()
			local line = "waypoint on line " .. pick.line .. ": waypoints " .. before .. " -> " .. count()
			log("AUTOTEST " .. line)
			AUTO.results[#AUTO.results + 1] = line
			autoFinish()
		end }
	end)
	if not ok then
		log("AUTOTEST waypoint failed: " .. tostring(err))
		AUTO.results[#AUTO.results + 1] = "waypoint error " .. tostring(err)
		autoFinish()
	end
end

H.line = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	local ok, err = pcall(runLine, p)
	if not ok then
		log("AUTOTEST line failed: " .. tostring(err))
		AUTO.results[#AUTO.results + 1] = "line error " .. tostring(err)
		autoFinish()
	end
end

-- Commands scenario: the player commands that no other scenario exercises (names, stopping and reversing a vehicle,
-- sending it to a depot, changing a line's waiting times, selling), sent as the interface would; the checkpoint hash
-- (names, vehicle state, lines) then says whether every game ended up the same.
local function runCmds(p)
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	local lines = R.entitiesWith("LINE")
	local vehs = R.entitiesWith("TRANSPORT_VEHICLE")
	if #lines == 0 or #vehs < 2 then AUTO.results[#AUTO.results + 1] = "needs a line and two vehicles"; return autoFinish() end
	local line = lines[1]
	local v1 = vehs[((p.offset or 0) % #vehs) + 1]
	local v2 = vehs[((p.offset or 0) + 1) % #vehs + 1]
	local role = C.ROLE
	local steps = {
		{ "rename the line", function() uiRequest("makeEntitySetNameCmd", { n = 2, [1] = line, [2] = "MPF line " .. role }) end },
		{ "rename a vehicle", function() uiRequest("makeEntitySetNameCmd", { n = 2, [1] = v1, [2] = "MPF vehicle " .. role }) end },
		{ "line colour", function() uiRequest("makeEntitySetColorCmd", { n = 2, [1] = line, [2] = C.marshal(api.type.Vec3f.new(0.2, 0.8, role == "host" and 0.1 or 0.9)) }) end },
		{ "stop a vehicle", function() uiRequest("makeVehicleSetStoppedByUserCmd", { n = 2, [1] = v1, [2] = true }) end },
		{ "restart it", function() uiRequest("makeVehicleSetStoppedByUserCmd", { n = 2, [1] = v1, [2] = false }) end },
		{ "reverse a vehicle", function() uiRequest("makeVehicleReverseCmd", { n = 1, [1] = v2 }) end },
		{ "line waiting times", function()
			local lc = C.marshal(api.engine.getComponent(line, api.type.ComponentType.LINE))
			lc.stops[1].minWaitingTime = (role == "host") and 21 or 33
			lc.stops[1].maxWaitingTime = 60
			uiRequest("makeLineUpdateCmd", { n = 2, [1] = line, [2] = lc })
		end },
		{ "send a vehicle to the depot", function() uiRequest("makeVehicleSendToDepotCmd", { n = 2, [1] = v2, [2] = false }) end },
	}
	local i = 0
	local function nextStep()
		i = i + 1
		local st = steps[i]
		if not st then
			AUTO.results[#AUTO.results + 1] = "all commands sent"
			return autoFinish()
		end
		local ok, err = pcall(st[2])
		local line1 = st[1] .. ": " .. (ok and "sent" or ("error " .. tostring(err)))
		log("AUTOTEST cmds " .. line1)
		AUTO.results[#AUTO.results + 1] = line1
		G.waits[#G.waits + 1] = { at = G.frames + 240, fn = nextStep }
	end
	nextStep()
end

-- Names of another language scenario (issue #97): the given role names a station, a line and a vehicle on its own game only,
-- as a game of another language names what it builds; the checks after it say whether the other games took the host's names
-- (MPFEVER_NAMESYNC=0: they differ for good, "names" and "lines")
H.langnames = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	-- (only the host's names are sent: a name only another game has is not a case of the game, which names a new entity on every game)
	if C.ROLE ~= "host" then
		AUTO.results[1] = "nothing named here (the host's names count)"
		return autoFinish()
	end
	local picks = {}
	for _, k in ipairs({ "STATION_GROUP", "LINE", "TRANSPORT_VEHICLE" }) do
		local list = R.entitiesWith(k)
		if #list > 0 then picks[#picks + 1] = { k = k, e = list[(#list > 1) and 2 or 1] } end
	end
	for i, pk in ipairs(picks) do
		local nm = "MPF " .. C.ROLE .. " Sprache " .. i
		local ok, err = pcall(function() O.sendCommand(api.cmd.makeEntitySetNameCmd(pk.e, nm)) end)
		local line1 = pk.k .. " " .. pk.e .. " named here only: " .. (ok and nm or ("error " .. tostring(err)))
		log("AUTOTEST langnames " .. line1)
		AUTO.results[#AUTO.results + 1] = line1
	end
	-- (the checks after it decide; the scenario ends after four of them)
	G.waits[#G.waits + 1] = { at = G.frames + 60 * 45, fn = function()
		local same = 0
		for _, pk in ipairs(picks) do if R.nameOf(pk.e):find("MPF " .. C.ROLE .. " Sprache", 1, true) then same = same + 1 end end
		AUTO.results[#AUTO.results + 1] = same .. "/" .. #picks .. " names still this game's own"
		autoFinish()
	end }
end

-- Command latency scenario: how many interface frames the engine takes to answer a command, the game running or paused
H.cmdlat = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	local line = R.entitiesWith("LINE")[1]
	local k = 0
	local function one()
		k = k + 1
		if k > 6 then return autoFinish() end
		local f0 = G.frames
		local t0 = gameTime()
		local cmd = api.cmd.makeEntitySetNameCmd(line, "MPF lat " .. C.ROLE .. k)
		O.sendCommand(cmd, function(res, success)
			local msg = "cmd latency " .. (G.frames - f0) .. " frames, game speed " .. tostring(gameSpeed()) .. ", game time moved " .. (gameTime() - t0)
			log("AUTOTEST " .. msg)
			AUTO.results[#AUTO.results + 1] = msg
			G.waits[#G.waits + 1] = { at = G.frames + 60, fn = one }
		end)
	end
	one()
end

-- Line edits scenario (0.7.0, MPFEVER_SCENARIO=lineedit; MPFEVER_LINEEDIT_N edits, 12): the line window's edits one after
-- the other, each sent once the previous one shows on this game, as a player adds stops; the time each one took is the
-- result (with MPFEVER_LINELEAD=1 and MPFEVER_BUILDLEAD=1: the line lead, see G.lineLeadStamp). The checks say whether the
-- games stayed the same.
H.lineedit = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	local lines = R.entitiesWith("LINE")
	if #lines == 0 then AUTO.results[1] = "needs a line"; return autoFinish() end
	local line = lines[1]
	local total = tonumber(os.getenv("MPFEVER_LINEEDIT_N") or "12") or 12
	local took = {}
	local i = 0
	local function waitOf()
		local okW, w = pcall(function() return api.engine.getComponent(line, api.type.ComponentType.LINE).stops[1].minWaitingTime end)
		return okW and w or nil
	end
	local function nextEdit()
		i = i + 1
		if i > total then
			table.sort(took)
			local med = took[math.max(1, math.floor(#took / 2 + 0.5))] or -1
			local r = string.format("%d line edits, median %.2f s, max %.2f s", #took, med, took[#took] or -1)
			log("AUTOTEST lineedit " .. r)
			AUTO.results[#AUTO.results + 1] = r
			return autoFinish()
		end
		local want = 10 + i
		local okE, errE = pcall(function()
			local lc = C.marshal(api.engine.getComponent(line, api.type.ComponentType.LINE))
			lc.stops[1].minWaitingTime = want
			uiRequest("makeLineUpdateCmd", { n = 2, [1] = line, [2] = lc })
		end)
		if not okE then AUTO.results[#AUTO.results + 1] = "edit error " .. tostring(errE); return autoFinish() end
		local c0, f0 = os.clock(), G.frames
		local function poll()
			if waitOf() == want then
				took[#took + 1] = os.clock() - c0
				log(string.format("AUTOTEST lineedit %d applied after %.2f s", i, os.clock() - c0))
				G.waits[#G.waits + 1] = { at = G.frames + 20, fn = nextEdit }
			elseif G.frames - f0 > 1200 then
				AUTO.results[#AUTO.results + 1] = "edit " .. i .. " never applied"
				autoFinish()
			else
				G.waits[#G.waits + 1] = { at = G.frames + 1, fn = poll }
			end
		end
		poll()
	end
	nextEdit()
end

H.cmds = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	local ok, err = pcall(runCmds, p)
	if not ok then
		log("AUTOTEST cmds failed: " .. tostring(err))
		AUTO.results[#AUTO.results + 1] = "cmds error " .. tostring(err)
		autoFinish()
	end
end

-- Stop on a town street: the engine converts our simple proposal (refused for the parcels), we fix the converted
-- proposal (old/new segment maps, as the native stop tool sets them) and send it again
local function runStops3(p)
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	local list = {}
	for _, e in ipairs(R.allEdges()) do
		local c = api.engine.getComponent(e, api.type.ComponentType.BASE_EDGE)
		if c and c.type == 0 and c.roadTemplate and c.roadTemplate:find("town", 1, true) and #c.objects == 0 then list[#list + 1] = e end
	end
	local E = list[((p.offset or 0) * 31 + 67) % #list + 1]
	local c = api.engine.getComponent(E, api.type.ComponentType.BASE_EDGE)
	local sp = api.type.SimpleProposal.new()
	local ssp = sp.streetProposal
	local e = api.type.SegmentAndEntity.new()
	e.entity = -1
	e.type = 0
	local cc = e.comp
	cc.node0 = c.node0; cc.node1 = c.node1
	cc.tangent0 = vec(c.tangent0); cc.tangent1 = vec(c.tangent1)
	cc.type = 0; cc.typeIndex = -1
	cc.roadTemplate = c.roadTemplate; cc.roadStyle = c.roadStyle; cc.roadType = c.roadType
	cc.laneConfigs = C.templateLanes(c.roadTemplate)
	e.comp = cc
	local se = e.streetEdge; se.precedenceNode0 = 2; se.precedenceNode1 = 2; e.streetEdge = se
	local o = api.type.SimpleStreetProposal.EdgeObject.new()
	o.edgeEntity = -1; o.param = 0.5; o.oneWay = false; o.left = false
	o.model = "stations/street/small_stops/small_old.con"
	o.playerEntity = api.engine.util.getPlayer(); o.name = "MPF stop"
	ssp.edgesToRemove = { E }
	ssp.edgesToAdd = { e }
	ssp.edgeObjectsToAdd = { o }
	sp.streetProposal = ssp
	log("STOPS3 step 1: simple proposal on town segment " .. E)
	local ctx = playerContext()
	O.sendCommand(api.cmd.makeWorldBuildProposalCmd(sp, ctx, false, true), function(res, success)
		local why = ""
		if not success then pcall(function() why = C.ser(C.marshal(res.resultProposalData.errorState.messages)) end) end
		log("STOPS3 step 1 result: " .. (success and "BUILT" or ("refused " .. why)))
		if success then AUTO.results[#AUTO.results + 1] = "stop built directly"; return autoFinish() end
		local okp, errp = pcall(function()
			local P2 = res.proposal
			local st = P2.proposal
			local eo = st.edgeObjectsToAdd
			local segs = st.addedSegments
			log("STOPS3 converted: added " .. #segs .. " removed " .. #st.removedSegments .. " stops " .. #eo
				.. " seg id " .. tostring(segs[1] and segs[1].entity) .. " objects " .. C.ser(C.marshal(segs[1] and segs[1].comp.objects)))
			local newId = segs[1].entity
			local seg = segs[1]
			local sc = seg.comp
			sc.objects = { { -400000000, 1 } }
			seg.comp = sc
			segs[1] = seg
			st.addedSegments = segs
			pcall(function() log("STOPS3 stop object: left=" .. tostring(eo[1].left) .. " segment=" .. tostring(eo[1].segmentEntity) .. " category=" .. tostring(eo[1].category)) end)
			-- attempts A: the converted proposal itself, repaired (positions always; maps / stop reference optional)
			local pa, pb = nodePosition(c.node0), nodePosition(c.node1)
			local base = C.ser(1)
			local function variantA(withMaps, withObj)
				local PA = res.proposal
				local stA = PA.proposal
				local segsA = stA.addedSegments
				local sA = segsA[1]
				local cA = sA.comp
				cA.position0 = vec(pa)
				cA.position1 = vec(pb)
				if withObj then cA.objects = { { -400000000, 1 } } end
				sA.comp = cA
				segsA[1] = sA
				stA.addedSegments = segsA
				if withMaps then
					stA.new2oldSegments = { [sA.entity] = { E } }
					stA.old2newSegments = { [E] = { sA.entity } }
				end
				PA.proposal = stA
				return PA
			end
			local tries = {}
			local chosen = nil
			for _, t in ipairs(tries) do
				local okf, cmdA = pcall(function() return api.cmd.makeWorldBuildProposalCmd(variantA(t[2], t[3]), playerContext(), false, true) end)
				log("STOPS3 attempt A " .. t[1] .. ": factory " .. (okf and "OK" or shortErr(cmdA)))
				if okf and cmdA and not chosen then chosen = { name = t[1], cmd = cmdA } end
			end
			if chosen then
				O.sendCommand(chosen.cmd, function(resA, successA)
					local whyA = ""
					if not successA then pcall(function() whyA = C.ser(C.marshal(resA.resultProposalData.errorState.messages)) end) end
					local nA = 0
					pcall(function() for _ in pairs(api.engine.system.streetSystem.getEdgeObject2EdgeMap()) do nA = nA + 1 end end)
					log("STOPS3 attempt A '" .. chosen.name .. "': " .. (successA and "BUILT" or ("refused " .. whyA)) .. ", edge objects " .. nA)
					AUTO.results[#AUTO.results + 1] = "A " .. chosen.name .. ": " .. (successA and "BUILT" or ("refused " .. whyA))
				end)
			end
			-- attempt B: graft the converted stop object onto the engine's own replacement of the segment
			local P3 = api.engine.util.proposal.replaceSegment(E)
			local st3 = P3.proposal
			local segs3 = st3.addedSegments
			local seg3 = segs3[1]
			local c3 = seg3.comp
			c3.objects = { { -400000000, 1 } }
			seg3.comp = c3
			segs3[1] = seg3
			st3.addedSegments = segs3
			local obj = eo[1]
			obj.segmentEntity = seg3.entity
			st3.edgeObjectsToAdd = { obj }
			st3.new2oldSegments = { [seg3.entity] = { E } }
			st3.old2newSegments = { [E] = { seg3.entity } }
			log("STOPS3 node configs: converted +" .. #st.nodeConfigsToAdd .. " -" .. #st.nodeConfigsToRemove
				.. ", engine replacement +" .. #st3.nodeConfigsToAdd .. " -" .. #st3.nodeConfigsToRemove
				.. "; converted toAdd " .. #P2.toAdd .. ", segmentTags " .. tostring(#P2.segmentTags))
			if #st.nodeConfigsToAdd > 0 then
				st3.nodeConfigsToAdd = st.nodeConfigsToAdd
				st3.nodeConfigsToRemove = st.nodeConfigsToRemove
			end
			P3.proposal = st3
			log("STOPS3 grafted: segment id " .. tostring(seg3.entity) .. ", stops " .. #P3.proposal.edgeObjectsToAdd)
			P2 = P3
			O.sendCommand(api.cmd.makeWorldBuildProposalCmd(P2, playerContext(), false, true), function(res2, success2)
				local why2 = ""
				if not success2 then
					pcall(function() why2 = C.ser(C.marshal(res2.resultProposalData.errorState)) end)
					pcall(function() why2 = why2 .. " collisions " .. C.ser(C.marshal(res2.resultProposalData.collisionInfo)):sub(1, 300) end)
				end
				local n = 0
				pcall(function() for _ in pairs(api.engine.system.streetSystem.getEdgeObject2EdgeMap()) do n = n + 1 end end)
				local line = "stop via converted proposal on town segment " .. E .. ": " .. (success2 and "BUILT" or ("refused " .. why2)) .. ", edge objects now " .. n
				log("STOPS3 " .. line)
				AUTO.results[#AUTO.results + 1] = line
				G.waits[#G.waits + 1] = { at = G.frames + 60, fn = autoFinish }
			end)
		end)
		if not okp then
			log("STOPS3 converted proposal failed: " .. tostring(errp))
			AUTO.results[#AUTO.results + 1] = "converted proposal error " .. tostring(errp)
			autoFinish()
		end
	end)
end

H.stops3 = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	local ok, err = pcall(runStops3, p)
	if not ok then
		log("STOPS3 failed: " .. tostring(err))
		AUTO.results[#AUTO.results + 1] = "stops3 error " .. tostring(err)
		autoFinish()
	end
end

-- Split scenario: a branch joining the middle of an existing segment (the most common road build)
local function runSplit(p)
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	local list = {}
	for _, e in ipairs(R.allEdges()) do
		local c = api.engine.getComponent(e, api.type.ComponentType.BASE_EDGE)
		if c and c.type == 0 and c.roadTemplate and #c.objects == 0 then
			local a, b = nodePosition(c.node0), nodePosition(c.node1)
			-- (p.otherCo, the keepowner scenario: a street of another company only)
			local other = true
			if p.otherCo then
				local o = R.ownerOf(e)
				local okS, st = pcall(api.engine.getComponent, e, api.type.ComponentType.BASE_EDGE_STREET)
				other = type(o) == "number" and o >= 0 and o ~= api.engine.util.getPlayer() and okS and st ~= nil
					and tostring(c.roadTemplate):find("/street/", 1, true) ~= nil
			end
			if other and a and b and math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2) > 60 then list[#list + 1] = e end
		end
	end
	if #list == 0 then AUTO.results[#AUTO.results + 1] = "split: no segment to split"; return autoFinish() end
	local E = list[((p.offset or 0) * 31 + 11) % #list + 1]
	AUTO.splitSeg = { node0 = api.engine.getComponent(E, api.type.ComponentType.BASE_EDGE).node0, node1 = api.engine.getComponent(E, api.type.ComponentType.BASE_EDGE).node1, owner = R.ownerOf(E) }
	local c = api.engine.getComponent(E, api.type.ComponentType.BASE_EDGE)
	local A, B = nodePosition(c.node0), nodePosition(c.node1)
	local M = { x = (A.x + B.x) / 2, y = (A.y + B.y) / 2, z = (A.z + B.z) / 2 }
	local dx, dy = B.x - A.x, B.y - A.y
	local len = math.sqrt(dx * dx + dy * dy)
	local P = { x = M.x - dy / len * 40, y = M.y + dx / len * 40 }
	P.z = groundZ(P.x, P.y, M.z)
	local lanes = C.templateLanes(c.roadTemplate)
	if p.lanesFrom == "segment" then lanes = c.laneConfigs end
	local function seg(id, n0, n1, p0, p1, owner)
		local e = api.type.SegmentAndEntity.new()
		e.entity = id
		e.type = 0
		local cc = e.comp
		cc.node0 = n0; cc.node1 = n1
		local t = { x = p1.x - p0.x, y = p1.y - p0.y, z = p1.z - p0.z }
		cc.tangent0 = vec(t); cc.tangent1 = vec(t)
		cc.position0 = vec(p0); cc.position1 = vec(p1)
		cc.type = 0; cc.typeIndex = -1
		cc.roadTemplate = c.roadTemplate; cc.roadStyle = c.roadStyle; cc.roadType = c.roadType
		cc.laneConfigs = lanes
		e.comp = cc
		local se = e.streetEdge; se.precedenceNode0 = 2; se.precedenceNode1 = 2; e.streetEdge = se
		if owner then local po = C.newOf("PlayerOwned"); po.player = api.engine.util.getPlayer(); e.playerOwned = po end
		return e
	end
	local function node(id, q)
		local n = api.type.NodeAndEntity.new()
		n.entity = id
		local bn = n.comp; bn.position = vec(q); n.comp = bn
		return n
	end
	local sp = api.type.SimpleProposal.new()
	local ssp = sp.streetProposal
	ssp.nodesToAdd = { node(-1, M), node(-2, P) }
	-- (p.otherCo: the pieces the builder's, as a station put on the street makes them; see SIM.keepStreetOwner)
	ssp.edgesToAdd = { seg(-3, c.node0, -1, A, M, p.otherCo == true), seg(-4, -1, c.node1, M, B, p.otherCo == true), seg(-5, -1, -2, M, P, true) }
	ssp.edgesToRemove = { E }
	-- lane connections of the nodes touching the removed segment refer to it: remove those node configurations
	local ncr = {}
	for _, n in ipairs({ c.node0, c.node1 }) do
		local okn, nc = pcall(function() return api.engine.getComponent(n, api.type.ComponentType.BASE_NODE_CONFIG) end)
		if okn and nc then ncr[#ncr + 1] = n end
	end
	if p.nodeConfigs then ssp.nodeConfigsToRemove = ncr end
	log("SPLIT node configs on the segment's nodes: " .. #ncr .. (p.nodeConfigs and " (removed)" or " (kept)"))
	sp.streetProposal = ssp
	log("SPLIT segment " .. E .. " (" .. tostring(c.roadTemplate) .. "), lanes from " .. tostring(p.lanesFrom or "template")
		.. ": template " .. tostring(#(C.templateLanes(c.roadTemplate) or {})) .. " lanes, segment " .. #c.laneConfigs .. " lanes")
	pcall(function()
		local function d(l) local t = {} for i = 1, #l do t[#t + 1] = string.format("%.1f/%s/%.2f", l[i].width, tostring(l[i].forward), l[i].offset) end return table.concat(t, " ") end
		log("SPLIT lanes template: " .. d(C.templateLanes(c.roadTemplate)) .. " | segment: " .. d(c.laneConfigs))
	end)
	local okf, cmd = pcall(function() return api.cmd.makeWorldBuildProposalCmd(sp, playerContext(), false, true) end)
	log("SPLIT factory: " .. (okf and "OK" or shortErr(cmd)))
	AUTO.results[#AUTO.results + 1] = "split factory " .. (okf and "OK" or shortErr(cmd))
	if not okf then return autoFinish() end
	-- (p.defer: sent like a tool's build, held and shipped as a native build)
	local sendIt = p.defer and deferredSend or O.sendCommand
	sendIt(cmd, function(res, success)
		local why = ""
		if not success then pcall(function() why = C.ser(C.marshal(res.resultProposalData.errorState.messages)) end) end
		log("SPLIT build: " .. (success and "BUILT" or ("refused " .. why)))
		AUTO.results[#AUTO.results + 1] = "split build " .. (success and "BUILT" or ("refused " .. why))
		-- (keepowner: the owners a few seconds later, the build landed on every game)
		if p.otherCo then G.waits[#G.waits + 1] = { at = G.frames + 600, fn = function() G.keepOwnerLog(); autoFinish() end }
		else G.waits[#G.waits + 1] = { at = G.frames + 60, fn = autoFinish } end
	end)
end

H.split = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	p.nodeConfigs = true
	local ok, err = pcall(runSplit, p)
	if not ok then
		log("SPLIT failed: " .. tostring(err))
		AUTO.results[#AUTO.results + 1] = "split error " .. tostring(err)
		autoFinish()
	end
end

-- A shared street of another company cut by this company's build (MPFEVER_SCENARIO=keepowner, one company per player, the
-- client): the split of dsplit on a street of the host's company, its two pieces made the builder's as a station's are. Each game
-- logs who owns the pieces a few seconds later ("AUTOTEST keepowner"): the host's company on both with SIM.keepStreetOwner,
-- the client's without (MPFEVER_KEEPSTREETOWNER=0)
H.keepowner = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	if C.ROLE == "host" then
		AUTO.running = true
		AUTO.results = { "keepowner: the client builds" }
		AUTO.points = {}
		G.waits[#G.waits + 1] = { at = G.frames + 900, fn = function()
			G.keepOwnerLog()
			autoFinish()
		end }
		return
	end
	p.nodeConfigs = true
	p.defer = true
	p.otherCo = true
	local ok, err = pcall(runSplit, p)
	if not ok then
		log("SPLIT failed: " .. tostring(err))
		AUTO.results[#AUTO.results + 1] = "keepowner error " .. tostring(err)
		autoFinish()
	end
end
-- (the owners of the street segments at the split segment's two end nodes, on this game)
G.keepOwnerLog = function()
	local k = AUTO.splitSeg or G.keepOwnerSeg
	-- (every game: the segments of each owner, which the sync check compares too)
	local per = {}
	for _, e in ipairs(R.allEdges()) do local o = tostring(R.ownerOf(e)); per[o] = (per[o] or 0) + 1 end
	local pl = {}
	for o, n in pairs(per) do pl[#pl + 1] = o .. "=" .. n end
	table.sort(pl)
	log("AUTOTEST keepowner: segments per owner " .. table.concat(pl, " "))
	AUTO.results[#AUTO.results + 1] = "keepowner: segments per owner " .. table.concat(pl, " ")
	if not k then return end
	local out = {}
	for _, e in ipairs(R.allEdges()) do
		local b = api.engine.getComponent(e, api.type.ComponentType.BASE_EDGE)
		if b and (b.node0 == k.node0 or b.node1 == k.node0 or b.node0 == k.node1 or b.node1 == k.node1) then out[#out + 1] = e .. ":" .. tostring(R.ownerOf(e)) end
	end
	local line = "keepowner: owners at the split street's ends (its owner " .. tostring(k.owner) .. "): " .. table.concat(out, ",")
	log("AUTOTEST " .. line)
	AUTO.results[#AUTO.results + 1] = line
end

-- the same split sent like a tool's build (native: the other games rebuild it from what is shipped)
H.dsplit = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	p.nodeConfigs = true
	p.defer = true
	local ok, err = pcall(runSplit, p)
	if not ok then
		log("SPLIT failed: " .. tostring(err))
		AUTO.results[#AUTO.results + 1] = "split error " .. tostring(err)
		autoFinish()
	end
end

-- A segment a vehicle is on, cut in two by a new road (a native proposal, like a tool's), held and shipped as a native build.
-- MPFEVER_SPLITMAPS=1: with the tool's maps of which new segments replace the old one
H.dsplitbusy = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	local ok, err = pcall(function()
		local busy, seen = {}, {}
		for _, v in ipairs(R.entitiesWith("TRANSPORT_VEHICLE")) do
			pcall(function()
				local mp = api.engine.getComponent(v, api.type.ComponentType.MOVE_PATH)
				local e = mp.path.edges[mp.dyn.pathPos.edgeIndex + 1].edgeId.entity
				local c = api.engine.getComponent(e, api.type.ComponentType.BASE_EDGE)
				if c and c.type == 0 and #c.objects == 0 and not seen[e] then
					local a, b = nodePosition(c.node0), nodePosition(c.node1)
					if a and b and math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2) > 30 then seen[e] = true; busy[#busy + 1] = e end
				end
			end)
		end
		table.sort(busy)
		if #busy == 0 then AUTO.results[#AUTO.results + 1] = "dsplitbusy: no vehicle on a plain segment"; return autoFinish() end
		local E = busy[((C.ROLE == "host") and 0 or 1) % #busy + 1]
		local c = api.engine.getComponent(E, api.type.ComponentType.BASE_EDGE)
		local A, B = nodePosition(c.node0), nodePosition(c.node1)
		local M = { x = (A.x + B.x) / 2, y = (A.y + B.y) / 2, z = (A.z + B.z) / 2 }
		local dx, dy = B.x - A.x, B.y - A.y
		local len = math.sqrt(dx * dx + dy * dy)
		local Q = { x = M.x - dy / len * 30, y = M.y + dx / len * 30 }
		Q.z = groundZ(Q.x, Q.y, M.z)
		local function seg(id, n0, n1, p0, p1, t0, t1)
			local e = api.type.SegmentAndEntity.new()
			e.entity = id
			e.type = 0
			local cc = e.comp
			cc.node0 = n0; cc.node1 = n1
			cc.tangent0 = vec(t0); cc.tangent1 = vec(t1)
			cc.position0 = vec(p0); cc.position1 = vec(p1)
			cc.type = 0; cc.typeIndex = -1
			cc.roadTemplate = c.roadTemplate; cc.roadStyle = c.roadStyle; cc.roadType = c.roadType
			cc.laneConfigs = c.laneConfigs
			e.comp = cc
			local se = e.streetEdge; se.precedenceNode0 = 2; se.precedenceNode1 = 2; e.streetEdge = se
			local po = C.newOf("PlayerOwned"); po.player = api.engine.util.getPlayer(); e.playerOwned = po
			return e
		end
		local function node(id, q)
			local n = api.type.NodeAndEntity.new()
			n.entity = id
			local bn = n.comp; bn.position = vec(q); n.comp = bn
			return n
		end
		local half = { x = (B.x - A.x) / 2, y = (B.y - A.y) / 2, z = (B.z - A.z) / 2 }
		local side = { x = Q.x - M.x, y = Q.y - M.y, z = Q.z - M.z }
		local P = api.engine.util.proposal.makeSegmentsRemoveProposal({ E })
		local st = P.proposal
		st.addedNodes = { node(-1, M), node(-2, Q) }
		st.addedSegments = { seg(-3, c.node0, -1, A, M, half, half), seg(-4, -1, c.node1, M, B, half, half), seg(-5, -1, -2, M, Q, side, side) }
		local maps = os.getenv("MPFEVER_SPLITMAPS") == "1"
		if maps then
			st.new2oldSegments = { [-3] = { E }, [-4] = { E } }
			st.old2newSegments = { [E] = { -3, -4 } }
		end
		local ncr = {}
		for _, n in ipairs({ c.node0, c.node1 }) do
			local okn, nc = pcall(function() return api.engine.getComponent(n, api.type.ComponentType.BASE_NODE_CONFIG) end)
			if okn and nc then ncr[#ncr + 1] = n end
		end
		if #ncr > 0 then st.nodeConfigsToRemove = ncr end
		P.proposal = st
		AUTO.points[#AUTO.points + 1] = M
		log("DSPLITBUSY segment " .. E .. " (" .. tostring(c.roadTemplate) .. "), " .. #busy .. " busy segments, maps " .. tostring(maps)
			.. ", removed nodes " .. #P.proposal.removedNodes)
		deferredSend(G.wbp(P, playerContext(), false, true), function(res, success)
			local why = ""
			if not success then pcall(function() why = C.ser(C.marshal(res.resultProposalData.errorState.messages)) end) end
			log("DSPLITBUSY build: " .. (success and "BUILT" or ("refused " .. why)))
			AUTO.results[#AUTO.results + 1] = "busy split of " .. E .. ": " .. (success and "built" or ("refused " .. why))
			G.waits[#G.waits + 1] = { at = G.frames + 90, fn = autoFinish }
		end)
	end)
	if not ok then
		log("DSPLITBUSY failed: " .. tostring(err))
		AUTO.results[#AUTO.results + 1] = "dsplitbusy error " .. tostring(err)
		autoFinish()
	end
end

-- A node of two segments replaced by a node 2 m aside with a branch (as a tool joining a road to it does: the node and its two
-- segments are replaced by reshaped ones), a native proposal held and shipped as a native build. MPFEVER_SPLITMAPS=1: with
-- the tool's maps of which new node and segments replace the old ones
H.dnodemove = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	local ok, err = pcall(function()
		local busy = {}
		for _, v in ipairs(R.entitiesWith("TRANSPORT_VEHICLE")) do
			pcall(function()
				local mp = api.engine.getComponent(v, api.type.ComponentType.MOVE_PATH)
				busy[mp.path.edges[mp.dyn.pathPos.edgeIndex + 1].edgeId.entity] = true
			end)
		end
		local deg, segs = {}, {}
		for _, e in ipairs(R.allEdges()) do
			local c = api.engine.getComponent(e, api.type.ComponentType.BASE_EDGE)
			if c then
				for _, n in ipairs({ c.node0, c.node1 }) do
					deg[n] = (deg[n] or 0) + 1
					segs[n] = segs[n] or {}
					segs[n][#segs[n] + 1] = e
				end
			end
		end
		local cands = {}
		for n, d in pairs(deg) do
			if d == 2 then
				local s1, s2 = segs[n][1], segs[n][2]
				local c1 = api.engine.getComponent(s1, api.type.ComponentType.BASE_EDGE)
				local c2 = api.engine.getComponent(s2, api.type.ComponentType.BASE_EDGE)
				if s1 ~= s2 and c1.type == 0 and c2.type == 0 and #c1.objects == 0 and #c2.objects == 0 and c1.roadTemplate == c2.roadTemplate
					and api.engine.getComponent(s1, api.type.ComponentType.BASE_EDGE_STREET) and api.engine.getComponent(s2, api.type.ComponentType.BASE_EDGE_STREET) then
					cands[#cands + 1] = { n = n, s1 = s1, s2 = s2, busy = (busy[s1] or busy[s2]) and 1 or 0 }
				end
			end
		end
		table.sort(cands, function(x, y) if x.busy ~= y.busy then return x.busy > y.busy end return x.n < y.n end)
		if #cands == 0 then AUTO.results[#AUTO.results + 1] = "dnodemove: no node of two plain segments"; return autoFinish() end
		local pick = cands[((C.ROLE == "host") and 0 or 1) % #cands + 1]
		local N, S1, S2 = pick.n, pick.s1, pick.s2
		local c1 = api.engine.getComponent(S1, api.type.ComponentType.BASE_EDGE)
		local c2 = api.engine.getComponent(S2, api.type.ComponentType.BASE_EDGE)
		local a = (c1.node0 == N) and c1.node1 or c1.node0
		local b = (c2.node0 == N) and c2.node1 or c2.node0
		local PA, PB, PN = nodePosition(a), nodePosition(b), nodePosition(N)
		local dx, dy = PB.x - PA.x, PB.y - PA.y
		local len = math.sqrt(dx * dx + dy * dy)
		local ux, uy = -dy / len, dx / len
		local N2 = { x = PN.x + ux * 2, y = PN.y + uy * 2, z = PN.z }
		local Q = { x = PN.x + ux * 30, y = PN.y + uy * 30 }
		Q.z = groundZ(Q.x, Q.y, PN.z)
		local function d(p0, p1) return { x = p1.x - p0.x, y = p1.y - p0.y, z = p1.z - p0.z } end
		local function seg(id, n0, n1, p0, p1, tmpl)
			local e = api.type.SegmentAndEntity.new()
			e.entity = id
			e.type = 0
			local cc = e.comp
			cc.node0 = n0; cc.node1 = n1
			cc.tangent0 = vec(d(p0, p1)); cc.tangent1 = vec(d(p0, p1))
			cc.position0 = vec(p0); cc.position1 = vec(p1)
			cc.type = 0; cc.typeIndex = -1
			cc.roadTemplate = tmpl.roadTemplate; cc.roadStyle = tmpl.roadStyle; cc.roadType = tmpl.roadType
			cc.laneConfigs = tmpl.laneConfigs
			e.comp = cc
			local se = e.streetEdge; se.precedenceNode0 = 2; se.precedenceNode1 = 2; e.streetEdge = se
			local po = C.newOf("PlayerOwned"); po.player = api.engine.util.getPlayer(); e.playerOwned = po
			return e
		end
		local function node(id, q)
			local nn = api.type.NodeAndEntity.new()
			nn.entity = id
			local bn = nn.comp; bn.position = vec(q); nn.comp = bn
			return nn
		end
		local P = api.engine.util.proposal.makeSegmentsRemoveProposal({ S1, S2 })
		local st = P.proposal
		st.addedNodes = { node(-1, N2), node(-2, Q) }
		st.addedSegments = { seg(-3, a, -1, PA, N2, c1), seg(-4, -1, b, N2, PB, c2), seg(-5, -1, -2, N2, Q, c1) }
		local maps = os.getenv("MPFEVER_SPLITMAPS") == "1"
		if maps then
			st.new2oldNodes = { [-1] = { N } }
			st.old2newNodes = { [N] = { -1 } }
			st.new2oldSegments = { [-3] = { S1 }, [-4] = { S2 } }
			st.old2newSegments = { [S1] = { -3 }, [S2] = { -4 } }
		end
		local ncr = {}
		for _, n in ipairs({ a, b }) do
			local okn, nc = pcall(function() return api.engine.getComponent(n, api.type.ComponentType.BASE_NODE_CONFIG) end)
			if okn and nc then ncr[#ncr + 1] = n end
		end
		if #ncr > 0 then st.nodeConfigsToRemove = ncr end
		P.proposal = st
		AUTO.points[#AUTO.points + 1] = PN
		log("DNODEMOVE node " .. N .. " segments " .. S1 .. "," .. S2 .. " busy " .. pick.busy .. " (" .. tostring(c1.roadTemplate) .. "), maps " .. tostring(maps)
			.. ", removed nodes " .. #P.proposal.removedNodes)
		deferredSend(G.wbp(P, playerContext(), false, true), function(res, success)
			local why = ""
			if not success then pcall(function() why = C.ser(C.marshal(res.resultProposalData.errorState.messages)) end) end
			log("DNODEMOVE build: " .. (success and "BUILT" or ("refused " .. why)))
			AUTO.results[#AUTO.results + 1] = "node move " .. N .. ": " .. (success and "built" or ("refused " .. why))
			G.waits[#G.waits + 1] = { at = G.frames + 90, fn = autoFinish }
		end)
	end)
	if not ok then
		log("DNODEMOVE failed: " .. tostring(err))
		AUTO.results[#AUTO.results + 1] = "dnodemove error " .. tostring(err)
		autoFinish()
	end
end

-- A signal put on a track like the signal tool does (its segment replaced by a copy carrying the new signal, no street graph
-- cleanup), held and shipped as a native build: the other games replay it. MPFEVER_DSIGNALBRIDGE=1: on a track bridge (issue #85)
H.dsignal = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	-- (MPFEVER_DSIG_ROLE=host or client: only that game puts a signal, the other only replays it)
	local onlyRole = os.getenv("MPFEVER_DSIG_ROLE")
	if onlyRole and onlyRole ~= C.ROLE then
		AUTO.results[#AUTO.results + 1] = "dsignal: not this game's turn (MPFEVER_DSIG_ROLE=" .. onlyRole .. ")"
		return autoFinish()
	end
	local ok, err = pcall(function()
		local list = {}
		for _, e in ipairs(R.allEdges()) do
			local c = api.engine.getComponent(e, api.type.ComponentType.BASE_EDGE)
			local bridge = os.getenv("MPFEVER_DSIGNALBRIDGE") == "1"
			if c and c.type == (bridge and 1 or 0) and #c.objects == 0 and not api.engine.getComponent(e, api.type.ComponentType.BASE_EDGE_STREET) then
				local a, b = nodePosition(c.node0), nodePosition(c.node1)
				if a and b and math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2) > (bridge and 12 or 40) then list[#list + 1] = e end
			end
		end
		if #list == 0 then AUTO.results[#AUTO.results + 1] = "dsignal: no free track segment"; return autoFinish() end
		-- (MPFEVER_DSIG_INDEX: which of the free segments, the same on every game)
		local E = list[(tonumber(os.getenv("MPFEVER_DSIG_INDEX") or "") or ((C.ROLE == "host") and 7 or 23)) % #list + 1]
		local c = api.engine.getComponent(E, api.type.ComponentType.BASE_EDGE)
		local sp = api.type.SimpleProposal.new()
		local ssp = sp.streetProposal
		local e = api.type.SegmentAndEntity.new()
		e.entity = -1
		e.type = 1
		local cc = e.comp
		cc.node0 = c.node0; cc.node1 = c.node1
		cc.tangent0 = vec(c.tangent0); cc.tangent1 = vec(c.tangent1)
		-- (the segment's own ends, as the signal tool copies them, see G.autoSegEnds)
		cc.position0, cc.position1 = G.autoSegEnds(c)
		cc.type = c.type; cc.typeIndex = c.typeIndex
		pcall(function() if c.distance ~= 0 then cc.distance = c.distance end end)
		cc.roadTemplate = c.roadTemplate; cc.roadStyle = c.roadStyle; cc.roadType = c.roadType
		cc.laneConfigs = c.laneConfigs
		cc.objects = { { -400000000, 2 } }
		e.comp = cc
		local se = e.streetEdge; se.precedenceNode0 = 2; se.precedenceNode1 = 2; e.streetEdge = se
		local po = C.newOf("PlayerOwned"); po.player = api.engine.util.getPlayer(); e.playerOwned = po
		-- (MPFEVER_DSIGEMIT=1, diagnostic: the segment's emission emitter given to its copy, as the signal tool's proposal has it)
		if os.getenv("MPFEVER_DSIGEMIT") == "1" then
			local oke, ee = pcall(function()
				local em = api.engine.getComponent(E, api.type.ComponentType.EMISSION_EMITTER)
				if not em then return "none on the segment" end
				e.emissionEmitter = em
				return "copied"
			end)
			log("DSIGNAL emission emitter: " .. (oke and tostring(ee) or shortErr(ee)))
		end
		local eo = api.type.SimpleStreetProposal.EdgeObject.new()
		eo.edgeEntity = -1
		eo.param = 0.5
		eo.oneWay = false
		eo.left = true
		eo.model = "infrastructure/signal/signal_path_a.con"
		eo.playerEntity = api.engine.util.getPlayer()
		eo.name = "MPF signal"
		-- (MPFEVER_DSIGPARAMS=1, diagnostic: whether a script's signal can carry the construction params the signal tool gives it)
		if os.getenv("MPFEVER_DSIGPARAMS") == "1" then
			local okm, mem = pcall(C.members, eo)
			log("DSIGNAL edge object members: " .. (okm and type(mem) == "table" and table.concat(mem, ",") or tostring(mem)))
			local okp, ep = pcall(function() eo.params = { oneWay = 1, year = 1948, seed = 0 } end)
			log("DSIGNAL params written: " .. tostring(okp) .. (okp and "" or (" " .. tostring(ep):sub(1, 160))))
		end
		ssp.edgesToRemove = { E }
		ssp.edgesToAdd = { e }
		ssp.edgeObjectsToAdd = { eo }
		sp.streetProposal = ssp
		local ctx = api.type.Context.new()
		ctx.checkTerrainAlignment = false
		ctx.cleanupStreetGraph = false
		ctx.gatherBuildings = false
		ctx.gatherFields = true
		ctx.player = api.engine.util.getPlayer()
		local p0 = nodePosition(c.node0)
		AUTO.points[#AUTO.points + 1] = p0
		local off0, off1 = G.autoEndsOff(c)
		log("DSIGNAL on track segment " .. E .. " (" .. tostring(c.roadTemplate) .. ")"
			.. (off0 and string.format(", its ends off its nodes by %.5f/%.5f m", off0, off1) or ""))
		local cmd = api.cmd.makeWorldBuildProposalCmd(sp, ctx, false, true)
		-- MPFEVER_SPLITMAPS=1: the command's own native proposal (the engine's conversion), with the map of the replaced segment
		-- added, as the signal tool's build has it
		if os.getenv("MPFEVER_SPLITMAPS") == "1" then
			local okc, P = pcall(function() return cmd.proposal end)
			log("DSIGNAL command's proposal: " .. tostring(okc) .. " " .. tostring(P):sub(1, 60))
			if okc and P then
				local okm, em = pcall(function()
					local st = P.proposal
					local newId = st.addedSegments[1].entity
					log("DSIGNAL converted: +segments " .. #st.addedSegments .. " (" .. tostring(newId) .. ") -segments " .. #st.removedSegments
						.. " objects " .. #st.edgeObjectsToAdd .. " maps " .. C.mapSizes({ proposal = { new2oldSegments = C.marshalMap(st.new2oldSegments), old2newSegments = C.marshalMap(st.old2newSegments) } }))
					st.new2oldSegments = { [newId] = { E } }
					st.old2newSegments = { [E] = { newId } }
					P.proposal = st
					cmd = api.cmd.makeWorldBuildProposalCmd(P, ctx, false, true)
				end)
				log("DSIGNAL maps added: " .. (okm and "yes" or shortErr(em)))
			end
		end
		deferredSend(cmd, function(res, success)
			local why = ""
			if not success then pcall(function() why = C.ser(C.marshal(res.resultProposalData.errorState.messages)) end) end
			log("DSIGNAL build: " .. (success and "BUILT" or ("refused " .. why)))
			AUTO.results[#AUTO.results + 1] = "signal on segment " .. E .. ": " .. (success and "built" or ("refused " .. why))
			if success and os.getenv("MPFEVER_DSIGPARAMS") == "1" then
				-- (the nodes' ids now: a component is never kept across frames)
				local n0, n1 = cc.node0, cc.node1
				G.waits[#G.waits + 1] = { at = G.frames + 30, fn = function()
					pcall(function()
						for _, s in ipairs(R.allEdges()) do
							local be = api.engine.getComponent(s, api.type.ComponentType.BASE_EDGE)
							if be and be.node0 == n0 and be.node1 == n1 then
								local em = api.engine.getComponent(s, api.type.ComponentType.EMISSION_EMITTER)
								local eline = "DSIGNAL new segment " .. s .. " emission emitter " .. (em and C.ser(C.marshal(em)):sub(1, 200) or "NONE")
								log(eline)
								AUTO.results[#AUTO.results + 1] = eline
								for _, o in ipairs(be.objects) do
									local ec = api.engine.getComponent(o[1], api.type.ComponentType.EDGE_OBJECT)
									local line = "DSIGNAL new signal " .. o[1] .. " params " .. C.ser(C.marshal(ec and ec.params))
									log(line)
									AUTO.results[#AUTO.results + 1] = line
								end
							end
						end
					end)
				end }
			end
			G.waits[#G.waits + 1] = { at = G.frames + 90, fn = autoFinish }
		end)
	end)
	if not ok then
		log("DSIGNAL failed: " .. tostring(err))
		AUTO.results[#AUTO.results + 1] = "dsignal error " .. tostring(err)
		autoFinish()
	end
end

-- (0.7.13, #161 #166) Two players' held builds at the same step (MPFEVER_SCENARIO=samestep with MPFEVER_TOGETHER=1): the game
-- ranked first (its player's name first, as G.sameStepWait orders them) puts a signal on a plain track as H.dsignal does (its
-- replay on the other game is the engine's conversion: a dry run, then the build), the other lays a road as the autotest scenario
-- does (runScenario); both builds are held for the same step T, which the host chooses (3 periods of 50 steps ahead) and sends
-- (samestep_at; the client computes it itself if it has not come in 10 s). Expected on the game ranked second: "native build
-- 1000NN for t=T waits: a replay is in the engine's hands", its release at t=T after "native stop BUILT", then the build shipped
-- and replayed on the other game; never "produced nothing" or "TOWN STATS DIFFER". With MPFEVER_OWNAFTERREPLAY=0 on both games:
-- the race of #166 ("OWN BUILD ... released while a replay is in the engine's hands"). Not with MPFEVER_DSIG_ROLE.
H.samestep = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	local peer = nil
	for name in pairs(G.peers or {}) do
		if type(name) == "string" and name ~= G.me and (peer == nil or name < peer) then peer = name end
	end
	local first = peer == nil or tostring(G.me) < tostring(peer)
	local per = 50 * STEP
	local function go(T, how)
		log("SAMESTEP T=" .. tostring(T) .. " rank=" .. (first and 1 or 2) .. " (" .. tostring(G.me) .. " against " .. tostring(peer) .. ", T " .. how .. ", now " .. tostring(gameTime()) .. ")")
		G.autoStampAt = T
		local ok, err = pcall(function()
			if first then return H.dsignal(from, p) end
			return runScenario(p)
		end)
		-- (only the scenario's first build is held for T, see deferredSend)
		G.autoStampAt = nil
		if not ok then
			log("SAMESTEP failed: " .. tostring(err))
			AUTO.results = AUTO.results or {}
			AUTO.results[#AUTO.results + 1] = "samestep error " .. tostring(err)
			autoFinish()
		end
	end
	if C.ROLE == "host" then
		local T = (math.floor(gameTime() / per) + 3) * per
		send("samestep_at", { at = T })
		return go(T, "chosen here")
	end
	local t0 = G.frames
	local function wait()
		if type(G.sameStepT) == "number" and G.sameStepT > gameTime() + STEP then
			local T = G.sameStepT
			G.sameStepT = nil
			return go(T, "the host's")
		end
		if G.frames - t0 > 600 then return go((math.floor(gameTime() / per) + 3) * per, "computed here (the host's not come in 10 s)") end
		G.waits[#G.waits + 1] = { at = G.frames + 1, fn = wait }
	end
	wait()
end

-- (H.samestep) the step the host chose
H.samestep_at = function(from, p)
	if type(p) == "table" and type(p.at) == "number" then G.sameStepT = p.at end
end

-- Signals re-created on several track segments in ONE build (MPFEVER_SCENARIO=dsigmulti, the host then the client as builder;
-- MPFEVER_DSIG_ROLE=host or client: only that game builds): a chain of MPFEVER_DSIG_N (2, at most 8) consecutive plain track
-- segments, replaced by copies that carry a signal each, as the Auto Signals mod or a track upgrade of a signalled line builds it.
-- Held and shipped as a native build with the signal tool's flags (32): the other game replays it. As before (MPFEVER_EOINLINE=0
-- on the replaying game): the track, then one signal build per segment (1 + N builds, the entity ids then differ: "stops placed
-- again on a street build" in the replaying game's mod.log); by default: one native proposal with the engine's own signals ("edge
-- objects: the engine's conversion has 2N", "native street: with its N new stop(s)/signal(s)", "edge objects here N, originator N"). The
-- "build ids t=..." line of that build must be the same in both games' mod.log (MPFEVER_ENTWATCH=1 MPFEVER_ENTLOG=1: entseq.txt too).
H.dsigmulti = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	local function say(t) log("DSIGMULTI " .. t); AUTO.results[#AUTO.results + 1] = t end
	local only = os.getenv("MPFEVER_DSIG_ROLE")
	if only and only ~= "" and only ~= C.ROLE then say("only the " .. only .. " builds"); return autoFinish() end
	local ok, err = pcall(function()
		local k = math.max(1, math.min(8, math.floor(tonumber(os.getenv("MPFEVER_DSIG_N") or "2") or 2)))
		local BE = api.type.ComponentType.BASE_EDGE
		-- the segments at each node (streets and tracks)
		local at = {}
		local all = R.allEdges()
		for _, e in ipairs(all) do
			local c = api.engine.getComponent(e, BE)
			if c then
				for _, nd in ipairs({ c.node0, c.node1 }) do at[nd] = at[nd] or {}; at[nd][#at[nd] + 1] = e end
			end
		end
		-- (a plain track segment of nobody's construction, no signal on it yet, 30 m at least)
		local function free(e)
			local c = api.engine.getComponent(e, BE)
			if not c or c.type ~= 0 or #c.objects > 0 or api.engine.getComponent(e, api.type.ComponentType.BASE_EDGE_STREET) then return nil end
			local okC, con = pcall(function() return api.engine.system.streetConnectorSystem.getConstructionEntityForEdge(e) end)
			if okC and type(con) == "number" and con >= 0 then return nil end
			local a, b = nodePosition(c.node0), nodePosition(c.node1)
			if not (a and b) or math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2) < 30 then return nil end
			return c
		end
		-- k segments one after the other through nodes that join only those two segments (no switch on the way)
		local function chainFrom(e)
			local c = free(e)
			if not c then return nil end
			local chain, seen, node, cur = { e }, { [e] = true }, c.node1, e
			while #chain < k do
				local segs = at[node] or {}
				if #segs ~= 2 then return nil end
				local nxt = (segs[1] == cur) and segs[2] or segs[1]
				if seen[nxt] then return nil end
				local cn = free(nxt)
				if not cn then return nil end
				chain[#chain + 1] = nxt
				seen[nxt] = true
				node = (cn.node0 == node) and cn.node1 or cn.node0
				cur = nxt
			end
			return chain
		end
		local list = {}
		for _, e in ipairs(all) do if free(e) then list[#list + 1] = e end end
		table.sort(list)
		if #list == 0 then say("no free track segment"); return autoFinish() end
		local chain = nil
		local start = ((C.ROLE == "host") and 7 or 23) % #list
		for i = 0, #list - 1 do
			chain = chainFrom(list[(start + i) % #list + 1])
			if chain then break end
		end
		if not chain then say("no chain of " .. k .. " plain track segments"); return autoFinish() end
		local sp = api.type.SimpleProposal.new()
		local ssp = sp.streetProposal
		local edges, eos, touched, ncr = {}, {}, {}, {}
		for i, E in ipairs(chain) do
			local c = api.engine.getComponent(E, BE)
			local e = api.type.SegmentAndEntity.new()
			e.entity = -i
			e.type = 1
			local cc = e.comp
			cc.node0 = c.node0; cc.node1 = c.node1
			cc.tangent0 = vec(c.tangent0); cc.tangent1 = vec(c.tangent1)
			cc.position0 = vec(nodePosition(c.node0)); cc.position1 = vec(nodePosition(c.node1))
			cc.type = c.type; cc.typeIndex = c.typeIndex
			pcall(function() if c.distance ~= 0 then cc.distance = c.distance end end)
			pcall(function() if #c.edgeDecorations > 0 then cc.edgeDecorations = c.edgeDecorations end end)
			cc.roadTemplate = c.roadTemplate; cc.roadStyle = c.roadStyle; cc.roadType = c.roadType
			cc.laneConfigs = c.laneConfigs
			cc.objects = { { -400000000 - (i - 1), 2 } }
			e.comp = cc
			local se = e.streetEdge; se.precedenceNode0 = 2; se.precedenceNode1 = 2; e.streetEdge = se
			local po = C.newOf("PlayerOwned"); po.player = api.engine.util.getPlayer(); e.playerOwned = po
			edges[i] = e
			local eo = api.type.SimpleStreetProposal.EdgeObject.new()
			eo.edgeEntity = -i
			eo.param = 0.5
			eo.oneWay = false
			eo.left = true
			eo.model = "infrastructure/signal/signal_path_a.con"
			eo.playerEntity = api.engine.util.getPlayer()
			eo.name = "MPF signal " .. i
			eos[i] = eo
			for _, nd in ipairs({ c.node0, c.node1 }) do
				if not touched[nd] then
					touched[nd] = true
					local okn, nc = pcall(function() return api.engine.getComponent(nd, api.type.ComponentType.BASE_NODE_CONFIG) end)
					if okn and nc then ncr[#ncr + 1] = nd end
				end
			end
		end
		ssp.edgesToRemove = chain
		ssp.edgesToAdd = edges
		ssp.edgeObjectsToAdd = eos
		if #ncr > 0 then ssp.nodeConfigsToRemove = ncr end
		sp.streetProposal = ssp
		local ctx = api.type.Context.new()
		ctx.checkTerrainAlignment = false
		ctx.cleanupStreetGraph = false
		ctx.gatherBuildings = false
		ctx.gatherFields = true
		ctx.player = api.engine.util.getPlayer()
		local c1 = api.engine.getComponent(chain[1], BE)
		AUTO.points[#AUTO.points + 1] = nodePosition(c1.node0)
		say(k .. " signal(s) on track segments " .. table.concat(chain, ",") .. " (" .. tostring(c1.roadTemplate):match("[^/]*$") .. "), "
			.. #ncr .. " junction configuration(s) removed, edge objects on the map " .. G.eoCount())
		deferredSend(G.wbp(sp, ctx, false, true), function(res, success)
			local why = ""
			if not success then pcall(function() why = C.ser(C.marshal(res.resultProposalData.errorState.messages)) end) end
			say("build: " .. (success and "BUILT" or ("refused " .. why)) .. ", edge objects on the map " .. G.eoCount())
			G.waits[#G.waits + 1] = { at = G.frames + 300, fn = autoFinish }
		end)
		-- (shipped with the signal tool's flags, 32: nothing cleaned up, no terrain alignment, see pollNativeEvents)
		G.natCtx = G.natCtx or {}
		G.natCtx[100000 + G.autoBuildSeq] = 32
	end)
	if not ok then
		say("failed " .. shortErr(err))
		autoFinish()
	end
end

-- Which form of a stop's replay shapes the ground on a bridge or in a tunnel (MPFEVER_SCENARIO=bridgestopprobe, on each game in
-- turn, nothing built, nothing shipped: the games stay alike): for each segment, a two-sided stop of the stop tool as replayStop
-- would replay it, and the native forms; their terrain alignment by the engine's proposal data, without building (G.stopAlignProbe,
-- "STOPALIGNPROBE" lines). MPFEVER_PROBE_SEGMENT=id,id...: those segments (a track gets a signal); MPFEVER_PROBE_AT=x,y[,r]: the
-- bridge and tunnel street segments with an end within r m (40) of x,y; else MPFEVER_PROBE_COUNT (4) bridge and tunnel street
-- segments of the map, those at an end of a bridge first (a segment in the middle of a high bridge replayed at 0/0 even with the
-- old way). MPFEVER_PROBE_MODEL: the stop's model (stations/street/small_stops/small_old_twosided.con).
H.bridgestopprobe = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	local function say(t) log("BRIDGESTOPPROBE " .. t); AUTO.results[#AUTO.results + 1] = t end
	-- (0.7.13, #161: MPFEVER_PROBE_NOSIDEWALK=1, street segments on the ground without a sidewalk instead of bridges and tunnels;
	-- MPFEVER_PROBE_LANES=platforms, the new segment with a 5 m platform lane on each side, as the stop tool gives it there:
	-- yoyo:24, see G.stopLanesChange)
	local nosw = os.getenv("MPFEVER_PROBE_NOSIDEWALK") == "1"
	local platforms = os.getenv("MPFEVER_PROBE_LANES") == "platforms"
	local function noSidewalk(c)
		local okw, yes = pcall(function()
			for k = 1, #c.laneConfigs do
				if c.laneConfigs[k].transportModes[0] == true then return false end
			end
			return #c.laneConfigs > 0
		end)
		return okw and yes == true
	end
	local ok, err = pcall(function()
		local BE = api.type.ComponentType.BASE_EDGE
		local list = {}
		local want = os.getenv("MPFEVER_PROBE_SEGMENT")
		if want and want ~= "" then
			for id in want:gmatch("%d+") do
				local e = tonumber(id)
				local okc, c = pcall(function() return api.engine.getComponent(e, BE) end)
				if okc and c then list[#list + 1] = e else say("segment " .. id .. " is not here") end
			end
		else
			local ax, ay, ar = nil, nil, 40
			local pat = os.getenv("MPFEVER_PROBE_AT")
			if pat then
				local x, y, r = pat:match("^%s*([%-%d%.]+)%s*,%s*([%-%d%.]+)%s*,?%s*([%d%.]*)")
				ax, ay, ar = tonumber(x), tonumber(y), tonumber(r) or 40
			end
			local n2s = {}
			local all = R.allEdges()
			for _, e in ipairs(all) do
				local c = api.engine.getComponent(e, BE)
				if c then
					for _, nd in ipairs({ c.node0, c.node1 }) do n2s[nd] = n2s[nd] or {}; n2s[nd][#n2s[nd] + 1] = e end
				end
			end
			local ends, mids = {}, {}
			for _, e in ipairs(all) do
				local c = api.engine.getComponent(e, BE)
				local okC, con = pcall(function() return api.engine.system.streetConnectorSystem.getConstructionEntityForEdge(e) end)
				local kind = c and ((nosw and c.type == 0 and noSidewalk(c)) or (not nosw and c.type ~= 0))
				if kind and api.engine.getComponent(e, api.type.ComponentType.BASE_EDGE_STREET) and not (okC and type(con) == "number" and con >= 0) then
					local near = true
					if ax then
						near = false
						for _, nd in ipairs({ c.node0, c.node1 }) do
							local q = nodePosition(nd)
							if q and math.sqrt((q.x - ax) ^ 2 + (q.y - ay) ^ 2) <= ar then near = true end
						end
					end
					if near then
						-- (an end of the bridge: a segment on the ground at one of its nodes)
						local isEnd = nosw
						for _, nd in ipairs(nosw and {} or { c.node0, c.node1 }) do
							for _, s in ipairs(n2s[nd] or {}) do
								local cs = s ~= e and api.engine.getComponent(s, BE)
								if cs and cs.type == 0 then isEnd = true end
							end
						end
						if isEnd then ends[#ends + 1] = e else mids[#mids + 1] = e end
					end
				end
			end
			table.sort(ends)
			table.sort(mids)
			local cap = math.max(1, tonumber(os.getenv("MPFEVER_PROBE_COUNT") or "4") or 4)
			for _, e in ipairs(ends) do if #list < cap then list[#list + 1] = e end end
			for _, e in ipairs(mids) do if #list < cap then list[#list + 1] = e end end
			say(#ends + #mids .. (nosw and " street segment(s) without a sidewalk" or " bridge or tunnel street segment(s)") .. (ax and string.format(" near %.1f,%.1f", ax, ay) or "") .. ", " .. #ends .. " at an end")
		end
		if #list == 0 then say("no segment to probe"); return autoFinish() end
		local model = os.getenv("MPFEVER_PROBE_MODEL") or "stations/street/small_stops/small_old_twosided.con"
		for _, E in ipairs(list) do
			local c = api.engine.getComponent(E, BE)
			local track = api.engine.getComponent(E, api.type.ComponentType.BASE_EDGE_STREET) == nil
			local objs
			if track then
				objs = { { model = "infrastructure/signal/signal_path_a.con", category = 2, param = 0.5, left = true, oneWay = false } }
			else
				objs = { { model = model, category = 0, param = 0.5, left = true, oneWay = false }, { model = model, category = 0, param = 0.5, left = false, oneWay = false } }
			end
			local owner = R.ownerOf(E)
			local comp = {}
			if platforms and not track then
				local okl, lanes = pcall(function()
					local function platform()
						local tm = {}
						for j = 0, 15 do tm[j] = j == 0 end
						return { width = 5, height = 0.1, forward = true, offset = 0, speed = 10, transportModes = tm }
					end
					local l = { platform() }
					for k = 1, #c.laneConfigs do l[#l + 1] = C.marshal(c.laneConfigs[k]) end
					l[#l + 1] = platform()
					return l
				end)
				if okl then comp.laneConfigs = lanes else say("segment " .. E .. ": platform lanes not made (" .. shortErr(lanes) .. ")") end
			end
			local plan = { E = E, seg = { comp = comp, playerOwned = (type(owner) == "number" and owner >= 0) and { player = owner } or nil }, objs = objs,
				removeIdx = {}, nodeConfigs = {}, segType = track and 1 or 0, probeOnly = true, probeSink = say }
			if comp.laneConfigs then
				say("segment " .. E .. ": " .. #c.laneConfigs .. " lane(s) here, " .. #comp.laneConfigs .. " in the new segment (a 5 m platform on each side), lanes change "
					.. tostring(G.stopLanesChange(plan)) .. " (MPFEVER_NATIVESTOPLANES=1 would replay it natively)")
			end
			say("segment " .. E .. " (" .. tostring(c.roadTemplate):match("[^/]*$") .. ", type " .. tostring(c.type) .. "/" .. tostring(c.typeIndex) .. ", " .. #c.objects .. " object(s) on it)")
			AUTO.points[#AUTO.points + 1] = nodePosition(c.node0)
			-- (the stop tool's flags, 32: nothing cleaned up, no terrain alignment)
			local okp, errp = pcall(replayStop, { uid = "probe:" .. E, ctx = 32 }, plan)
			if not okp then say("segment " .. E .. ": " .. shortErr(errp)) end
		end
		G.waits[#G.waits + 1] = { at = G.frames + 30, fn = autoFinish }
	end)
	if not ok then
		say("failed " .. shortErr(err))
		autoFinish()
	end
end

-- Road junctions of the street tool (MPFEVER_SCENARIO=streetcon, issue #72): roundabout, T, trumpet and diamond junctions
-- (street_construction/*.con, their parameters at the game's defaults) built by each game on open ground next to a dead end, held
-- and shipped as a native build: the other games replay them. MPFEVER_STREETCON_FILES=names separated by commas.
H.streetcon = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	local function say(t) log("AUTOTEST streetcon " .. t); AUTO.results[#AUTO.results + 1] = t end
	local names = {}
	for n in (os.getenv("MPFEVER_STREETCON_FILES") or "roundabout,t_interchange,trumpet_interchange,diamond_interchange"):gmatch("[^,]+") do names[#names + 1] = n end
	local i = 0
	local nextOne
	nextOne = function()
		i = i + 1
		if i > #names then G.waits[#G.waits + 1] = { at = G.frames + 180, fn = autoFinish }; return end
		local ok, err = pcall(function()
			local file, id = nil, -1
			-- (a name with a "/" is the file itself, e.g. landmarks/white_heron_castle/white_heron_castle: issue #121's landmark)
			local tries = names[i]:find("/") and { "::/" .. names[i] .. ".con", names[i] .. ".con" }
				or { "::/infrastructure/street_construction/" .. names[i] .. ".con", "infrastructure/street_construction/" .. names[i] .. ".con" }
			for _, f in ipairs(tries) do
				local okf, r = pcall(api.res.constructionRep.find, f)
				if okf and type(r) == "number" and r >= 0 then file, id = f, r break end
			end
			if not file then say(names[i] .. ": construction not found"); return nextOne() end
			local params = { seed = 1 }
			pcall(function()
				local rep = api.res.constructionRep.get(id)
				for k = 1, #rep.params do local pp = rep.params[k]; params[pp.key] = pp.defaultIndex or 0 end
			end)
			-- (open ground: 250 m beyond a dead end, away from the ones the other game takes)
			local ends = deadEnds()
			local n = ends[(((p.role == "host") and 11 or 29) + i * 17) % #ends + 1]
			local info = select(2, deadEnds())[n]
			local pn, po = nodePosition(n), nodePosition(info.other)
			local dx, dy = pn.x - po.x, pn.y - po.y
			local len = math.sqrt(dx * dx + dy * dy)
			local x, y = pn.x + dx / len * 250, pn.y + dy / len * 250
			local z = groundZ(x, y, pn.z)
			AUTO.points[#AUTO.points + 1] = { x = x, y = y, z = z }
			local sp = api.type.SimpleProposal.new()
			local ce = api.type.SimpleProposal.ConstructionEntity.new()
			ce.fileName = file
			ce.params = params
			ce.transf = api.type.Mat4f.new(api.type.Vec4f.new(1, 0, 0, 0), api.type.Vec4f.new(0, 1, 0, 0), api.type.Vec4f.new(0, 0, 1, 0), api.type.Vec4f.new(x, y, z, 1))
			ce.playerEntity = api.engine.util.getPlayer()
			pcall(function() ce.name = "" end)
			sp.constructionsToAdd = { ce }
			local edges0 = #R.allEdges()
			deferredSend(G.wbp(sp, playerContext(), false, true), function(res, success)
				local why = ""
				if not success then pcall(function() why = " " .. C.ser(C.marshal(res.resultProposalData.errorState.messages)) end) end
				say(names[i] .. ": " .. (success and "built" or ("refused" .. why)) .. ", edges " .. edges0 .. " -> " .. #R.allEdges())
				G.waits[#G.waits + 1] = { at = G.frames + 120, fn = nextOne }
			end)
		end)
		if not ok then say(tostring(names[i]) .. " failed: " .. shortErr(err)); G.waits[#G.waits + 1] = { at = G.frames + 40, fn = nextOne } end
	end
	nextOne()
end

-- Two-sided stop experiment (MPFEVER_SCENARIO=stopexp, host only, nothing shipped: the games differ afterwards): a pair of
-- "small_mid_twosided" stops at one place, one on each side, as the stop tool places them (issue: the friends' replays of such
-- pairs made one station less than the builder's tool). On a first town segment the pair is built by the replay's simple
-- proposal: what it makes (stations, constructions, names, node configurations, town buildings, cost, the stops' parameters).
-- On a second one, the engine's conversion of the same proposal (made to fail: the segment twice): its native edge objects.
H.stopexp = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	local function say(t) log("STOPEXP " .. t); AUTO.results[#AUTO.results + 1] = t end
	if C.ROLE ~= "host" then say("host only"); return autoFinish() end
	local function count(kind)
		local n = 0
		pcall(function() n = #R.entitiesWith(kind) end)
		return n
	end
	local function snapshot()
		local s = { st = count("STATION"), sg = count("STATION_GROUP"), con = count("CONSTRUCTION"), tb = count("TOWN_BUILDING"), nm = count("NAME"), nc = count("BASE_NODE_CONFIG") }
		s.eo = 0
		pcall(function() for _ in pairs(api.engine.system.streetSystem.getEdgeObject2EdgeMap()) do s.eo = s.eo + 1 end end)
		return s
	end
	local function diff(a, b)
		local t = {}
		for _, k in ipairs({ "st", "sg", "con", "tb", "nm", "nc", "eo" }) do t[#t + 1] = k .. " " .. (b[k] - a[k] >= 0 and "+" or "") .. (b[k] - a[k]) end
		return table.concat(t, ", ")
	end
	local list = {}
	for _, e in ipairs(R.allEdges()) do
		local c = api.engine.getComponent(e, api.type.ComponentType.BASE_EDGE)
		local okC, con = pcall(function() return api.engine.system.streetConnectorSystem.getConstructionEntityForEdge(e) end)
		if c and c.type == 0 and #c.objects == 0 and api.engine.getComponent(e, api.type.ComponentType.BASE_EDGE_STREET) and tostring(c.roadTemplate):find("/town/", 1, true)
			and not (okC and type(con) == "number" and con >= 0) then
			local a, b = nodePosition(c.node0), nodePosition(c.node1)
			local len = a and b and math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2) or 0
			if len > 50 and len < 120 then list[#list + 1] = e end
		end
	end
	if #list < 2 then say("not enough town segments"); return autoFinish() end
	local model = os.getenv("MPFEVER_STOPEXP_MODEL") or "stations/street/small_stops/small_mid_twosided.con"
	local function proposal(E, twice)
		local c = api.engine.getComponent(E, api.type.ComponentType.BASE_EDGE)
		local sp = api.type.SimpleProposal.new()
		local ssp = sp.streetProposal
		local edges, eos = {}, {}
		for k = 1, (twice and 2 or 1) do
			local e = api.type.SegmentAndEntity.new()
			e.entity = -k
			e.type = 0
			local cc = e.comp
			cc.node0 = c.node0; cc.node1 = c.node1
			cc.tangent0 = vec(c.tangent0); cc.tangent1 = vec(c.tangent1)
			cc.position0 = vec(nodePosition(c.node0)); cc.position1 = vec(nodePosition(c.node1))
			cc.type = c.type; cc.typeIndex = c.typeIndex
			cc.roadTemplate = c.roadTemplate; cc.roadStyle = c.roadStyle; cc.roadType = c.roadType
			cc.laneConfigs = c.laneConfigs
			cc.objects = { { -400000000 - 2 * (k - 1), 0 }, { -400000001 - 2 * (k - 1), 1 } }
			e.comp = cc
			local se = e.streetEdge; se.precedenceNode0 = 2; se.precedenceNode1 = 2; e.streetEdge = se
			edges[k] = e
			for side = 0, 1 do
				local eo = api.type.SimpleStreetProposal.EdgeObject.new()
				eo.edgeEntity = -k
				eo.param = 0.5
				eo.oneWay = false
				eo.left = side == 0
				eo.model = model
				eo.playerEntity = api.engine.util.getPlayer()
				eo.name = "MPF two-sided"
				eos[#eos + 1] = eo
			end
		end
		ssp.edgesToRemove = { E }
		ssp.edgesToAdd = edges
		ssp.edgeObjectsToAdd = eos
		local ncr = {}
		for _, nd in ipairs({ c.node0, c.node1 }) do
			local okn, nc = pcall(function() return api.engine.getComponent(nd, api.type.ComponentType.BASE_NODE_CONFIG) end)
			if okn and nc then ncr[#ncr + 1] = nd end
		end
		if #ncr > 0 then ssp.nodeConfigsToRemove = ncr end
		sp.streetProposal = ssp
		local ctx = api.type.Context.new()
		ctx.checkTerrainAlignment = false
		ctx.cleanupStreetGraph = false
		ctx.gatherBuildings = false
		ctx.gatherFields = true
		ctx.player = api.engine.util.getPlayer()
		return sp, ctx
	end
	local A, B = list[1], list[math.floor(#list / 2) + 1]
	local s0 = snapshot()
	local cons0 = {}
	for _, e in ipairs(R.entitiesWith("CONSTRUCTION")) do cons0[e] = true end
	local sp, ctx = proposal(A, false)
	replaySend(api.cmd.makeWorldBuildProposalCmd(sp, ctx, false, true), function(res, success)
		local costs, why = "?", ""
		pcall(function() costs = tostring(res.resultProposalData.costs) end)
		if not success then pcall(function() why = C.ser(C.marshal(res.resultProposalData.errorState.messages)) end) end
		G.waits[#G.waits + 1] = { at = G.frames + 30, fn = function()
			say("simple proposal on segment " .. A .. ": " .. (success and "built" or ("refused " .. why)) .. ", costs " .. costs .. "; " .. diff(s0, snapshot()))
			-- the new constructions, their stations and parameters
			pcall(function()
				for _, e in ipairs(R.entitiesWith("CONSTRUCTION")) do
					if not cons0[e] then
						local cc = api.engine.getComponent(e, api.type.ComponentType.CONSTRUCTION)
						local pr = "?"
						pcall(function() pr = C.ser(C.marshal(cc.params)) end)
						say("new construction " .. e .. " " .. tostring(cc.fileName) .. " stations " .. #cc.stations .. " params " .. pr:sub(1, 200))
					end
				end
			end)
			-- the conversion of the same proposal by the engine (the segment twice: refused, nothing built)
			local sp2, ctx2 = proposal(B, true)
			replaySend(api.cmd.makeWorldBuildProposalCmd(sp2, ctx2, false, true), function(r2, ok2)
				local lines = { "conversion on segment " .. B .. ": " .. (ok2 and "BUILT (unexpected)" or "refused, as wanted") }
				pcall(function()
					local eo = r2.proposal.proposal.edgeObjectsToAdd
					lines[#lines + 1] = #eo .. " native edge object(s)"
					for i = 1, math.min(#eo, 4) do
						local x = eo[i]
						local f = {}
						for _, k in ipairs({ "model", "param", "left", "category", "segmentEntity", "oneWay", "name" }) do
							local okf, v = pcall(function() return x[k] end)
							f[#f + 1] = k .. "=" .. tostring(okf and v or "?")
						end
						local okp, pv = pcall(function() return C.ser(C.marshal(x.params)) end)
						f[#f + 1] = "params=" .. tostring(okp and pv or ("unreadable " .. tostring(pv)))
						local okw, ew = pcall(function() x.params = { year = 1961, seed = 0 } end)
						f[#f + 1] = "params writable=" .. tostring(okw) .. (okw and "" or (" (" .. tostring(ew):sub(1, 80) .. ")"))
						lines[#lines + 1] = "#" .. i .. " " .. table.concat(f, " ")
					end
				end)
				pcall(function() lines[#lines + 1] = "conversion costs " .. tostring(r2.resultProposalData.costs) end)
				for _, l in ipairs(lines) do say(l) end
				G.waits[#G.waits + 1] = { at = G.frames + 60, fn = autoFinish }
			end)
		end }
	end)
end

-- Stops put on town streets the way the stop tool builds them (MPFEVER_SCENARIO=dstop): the street segment is replaced by a copy
-- carrying the stop, with the tool's Context (nothing cleaned up) and the junctions' node configurations removed (the tool also puts
-- them back; this does not), sent as a script's command marked like a replayed stop (doDust: the native module prices it like the
-- tool's build, the replaced segment free), held and shipped as a native build: the other games replay it and must pay what this one
-- did. MPFEVER_DSTOP_COUNT stops (3), each on a segment of its own. MPFEVER_STOPTOOL=0 or MPFEVER_REPLACEFREE=0: not marked (the
-- segment is paid for, the replay then pays it too). The copy keeps the segment's own ends, as the tool does (G.autoSegEnds).
-- MPFEVER_DSTOPOFFSET=1: segments with an end off its node are taken first (town streets: about 3 % of the ends), to see that
-- the replay keeps them (no terrain alignment, no town building taken away on the replaying game; with MPFEVER_STOPNODEPOS=1 on
-- the replaying game, MPFEVER_ENV_CLIENT for the host's stops, the bug of 2026-10-24 comes back: the segment laid again there).
H.dstop = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	-- (0.9.0) not before this game's company is known: its stops would be refused (see G.coUnknownHere); again every 30 frames,
	-- a minute at most
	if G.coUnknownHere() and (p.coWaits or 0) < 120 then
		p.coWaits = (p.coWaits or 0) + 1
		if p.coWaits == 1 then log("DSTOP waits for this game's company") end
		G.waits[#G.waits + 1] = { at = G.frames + 30, fn = function() H.dstop(from, p) end }
		return
	end
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	local function say(t) log("DSTOP " .. t); AUTO.results[#AUTO.results + 1] = t end
	local ok, err = pcall(function()
		local want = tonumber(os.getenv("MPFEVER_DSTOP_COUNT") or "3") or 3
		local list, offList = {}, {}
		for _, e in ipairs(R.allEdges()) do
			local c = api.engine.getComponent(e, api.type.ComponentType.BASE_EDGE)
			local okC, con = pcall(function() return api.engine.system.streetConnectorSystem.getConstructionEntityForEdge(e) end)
			-- (MPFEVER_DSTOPBRIDGE=1: street segments of bridges instead, any length: the replay of a stop on a bridge, see
			-- G.replayNativeStop)
			local bridge = os.getenv("MPFEVER_DSTOPBRIDGE") == "1"
			if c and c.type == (bridge and 1 or 0) and #c.objects == 0 and api.engine.getComponent(e, api.type.ComponentType.BASE_EDGE_STREET)
				and (bridge or tostring(c.roadTemplate):find("/town/", 1, true)) and not (okC and type(con) == "number" and con >= 0) then
				local a, b = nodePosition(c.node0), nodePosition(c.node1)
				local len = a and b and math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2) or 0
				if (len > 40 and len < 120) or (bridge and len > 12) then
					list[#list + 1] = e
					local d0, d1 = G.autoEndsOff(c)
					-- ((0.8.11, #261) MPFEVER_DSTOPFAR=1: only an end more than 2 m off its node counts, the case of chris's stops)
					local far = os.getenv("MPFEVER_DSTOPFAR") == "1"
					if d0 and ((not far and (d0 > 0 or d1 > 0)) or (far and (d0 > 2 or d1 > 2))) then offList[#offList + 1] = e end
				end
			end
		end
		if #list < want then say("dstop: only " .. #list .. " free town street segments"); return autoFinish() end
		local offFirst = os.getenv("MPFEVER_DSTOPOFFSET") == "1"
		say("dstop: " .. #offList .. " of " .. #list .. " free town street segments have an end off its node" .. (offFirst and " (taken first)" or ""))
		local used, n, step = {}, 0, ((C.ROLE == "host") and 7 or 23)
		-- (0.8.9, MPFEVER_DSTOP_LEAD=1) the other game has a terrain tool in hand and shapes the ground while this one puts its
		-- stops (the terrain lead scenario's leader, see H.terrainlead): each stop is a held build of the game that does not lead,
		-- the stands of #296 and #297; the logs show whether it was shipped at the click (PRESHIP) and how long the leader stood
		local lead = os.getenv("MPFEVER_DSTOP_LEAD") == "1"
		local function done()
			if lead then send("terrainlead_stop", {}) end
			G.waits[#G.waits + 1] = { at = G.frames + 90, fn = autoFinish }
		end
		local nextOne
		nextOne = function()
			if n >= want then return done() end
			local E
			-- ((0.8.11, #316) MPFEVER_DSTOPADJ=1: the next stop on a segment next to the last one (sharing a node), so that with
			-- MPFEVER_DSTOP_LEAD=1 two held builds of this game name the same node: the second goes the usual way, see
			-- G.prePendingOverlap)
			if os.getenv("MPFEVER_DSTOPADJ") == "1" and G.dstopLast then
				local last = api.engine.getComponent(G.dstopLast, api.type.ComponentType.BASE_EDGE)
				for _, cand in ipairs(list) do
					local cc0 = cand ~= G.dstopLast and api.engine.getComponent(cand, api.type.ComponentType.BASE_EDGE)
					if last and cc0 and #cc0.objects == 0 and (cc0.node0 == last.node0 or cc0.node0 == last.node1 or cc0.node1 == last.node0 or cc0.node1 == last.node1) then
						E = cand
						break
					end
				end
			end
			for _, pool in ipairs((E == nil) and ((offFirst and #offList > 0) and { offList, list } or { list }) or {}) do
				for k = 1, #pool do
					local cand = pool[(step * (n + 1) + k) % #pool + 1]
					local cc0 = api.engine.getComponent(cand, api.type.ComponentType.BASE_EDGE)
					if cc0 and #cc0.objects == 0 and not used[cc0.node0] and not used[cc0.node1] then E = cand; break end
				end
				if E then break end
			end
			if not E then say("dstop: no segment left"); return done() end
			G.dstopLast = E
			n = n + 1
			local c = api.engine.getComponent(E, api.type.ComponentType.BASE_EDGE)
			used[c.node0] = true; used[c.node1] = true
			local sp = api.type.SimpleProposal.new()
			local ssp = sp.streetProposal
			local e = api.type.SegmentAndEntity.new()
			e.entity = -1
			e.type = 0
			local cc = e.comp
			-- (MPFEVER_DSTOPREVERSE=1: the segment rebuilt the other way round, as it may run on another game after a replay:
			-- the other games' segment then runs the other way round than this one)
			local rev = os.getenv("MPFEVER_DSTOPREVERSE") == "1"
			if rev then
				cc.node0 = c.node1; cc.node1 = c.node0
				cc.tangent0 = api.type.Vec3f.new(-c.tangent1.x, -c.tangent1.y, -c.tangent1.z)
				cc.tangent1 = api.type.Vec3f.new(-c.tangent0.x, -c.tangent0.y, -c.tangent0.z)
				cc.position0, cc.position1 = G.autoSegEnds(c, true)
			else
				cc.node0 = c.node0; cc.node1 = c.node1
				cc.tangent0 = vec(c.tangent0); cc.tangent1 = vec(c.tangent1)
				cc.position0, cc.position1 = G.autoSegEnds(c)
			end
			cc.type = c.type; cc.typeIndex = c.typeIndex
			cc.roadTemplate = c.roadTemplate; cc.roadStyle = c.roadStyle; cc.roadType = c.roadType
			if rev then
				local rl = {}
				for k = #c.laneConfigs, 1, -1 do
					local l = C.marshal(c.laneConfigs[k])
					l.forward = not l.forward
					if type(l.offset) == "number" then l.offset = -l.offset end
					rl[#rl + 1] = l
				end
				cc.laneConfigs = C.rebuildLanes(rl)
			else
				cc.laneConfigs = c.laneConfigs
			end
			C.keepSegmentLook(cc, c, rev)
			local left = n % 2 == 0
			cc.objects = { { -400000000, left and 0 or 1 } }
			e.comp = cc
			-- (the segment's owner, as the stop tool keeps it and as the replays copy it: a bridge built by a company is owned. Without
			-- it the copy belonged to nobody on this game and to the bridge's company on the replaying game, which keeps the owner of
			-- the segment it replaces: with MPFEVER_DSTOPBRIDGE=1 the "owners" differed. MPFEVER_DSTOPOWNER=0: as before, no owner)
			if os.getenv("MPFEVER_DSTOPOWNER") ~= "0" then
				local owner = R.ownerOf(E)
				if type(owner) == "number" and owner >= 0 then
					pcall(function() local po = C.newOf("PlayerOwned"); po.player = owner; e.playerOwned = po end)
				end
			end
			local se = e.streetEdge; se.precedenceNode0 = 2; se.precedenceNode1 = 2; e.streetEdge = se
			local eo = api.type.SimpleStreetProposal.EdgeObject.new()
			eo.edgeEntity = -1
			eo.param = 0.3 + 0.1 * n
			eo.oneWay = false
			eo.left = left
			eo.model = K.STOP_MODEL
			eo.playerEntity = api.engine.util.getPlayer()
			eo.name = "MPF stop " .. C.ROLE .. n
			ssp.edgesToRemove = { E }
			ssp.edgesToAdd = { e }
			ssp.edgeObjectsToAdd = { eo }
			-- (the junctions' node configurations refer to the replaced segment: removed, and put back on the copy as the tool does,
			-- 0.6.9: removed alone, a junction with traffic lights asserted on the building game. MPFEVER_KEEPNODECFG=0: removed only)
			local ncr = {}
			for _, nd in ipairs({ c.node0, c.node1 }) do
				local okn, nc = pcall(function() return api.engine.getComponent(nd, api.type.ComponentType.BASE_NODE_CONFIG) end)
				if okn and nc then ncr[#ncr + 1] = nd end
			end
			if #ncr > 0 then ssp.nodeConfigsToRemove = ncr end
			sp.streetProposal = ssp
			local ctx = api.type.Context.new()
			ctx.checkTerrainAlignment = false
			ctx.cleanupStreetGraph = false
			ctx.gatherBuildings = false
			ctx.gatherFields = true
			ctx.player = api.engine.util.getPlayer()
			local tool = os.getenv("MPFEVER_STOPTOOL") ~= "0" and os.getenv("MPFEVER_REPLACEFREE") ~= "0"
			-- (doDust set: the native module turns that into the tool's terms)
			local function make(q) return tool and api.cmd.makeWorldBuildProposalCmd(q, ctx, false, true, true) or api.cmd.makeWorldBuildProposalCmd(q, ctx, false, true) end
			local cmd
			if #ncr > 0 and os.getenv("MPFEVER_KEEPNODECFG") ~= "0" then
				local tried
				cmd, tried = C.stopWithNodeConfigs(sp, ssp, ncr, E, make)
				say("stop " .. n .. ": " .. #ncr .. " junction configuration(s) " .. (cmd and "put back on the copy" or "NOT put back, stop left out") .. " (" .. tried .. ")")
				if not cmd then G.waits[#G.waits + 1] = { at = G.frames + 60, fn = nextOne }; return end
			end
			local p0, p1 = nodePosition(c.node0), nodePosition(c.node1)
			AUTO.points[#AUTO.points + 1] = p0
			local off0, off1 = G.autoEndsOff(c)
			say("stop " .. n .. " on segment " .. E .. " (" .. tostring(c.roadTemplate):match("[^/]+$") .. ", chord "
				.. string.format("%.2f", math.sqrt((p0.x - p1.x) ^ 2 + (p0.y - p1.y) ^ 2 + (p0.z - p1.z) ^ 2)) .. (tool and ", priced like the tool's build" or ", priced as a script's")
				.. (off0 and string.format(", ends off its nodes by %.5f/%.5f m", off0, off1) or "") .. ")")
			cmd = cmd or make(sp)
			deferredSend(cmd, function(res, success)
				local why, costs = "", "?"
				if not success then pcall(function() why = C.ser(C.marshal(res.resultProposalData.errorState.messages)) end) end
				pcall(function() costs = tostring(res.resultProposalData.costs) end)
				say("stop " .. n .. ": " .. (success and "built" or ("refused " .. why)) .. ", costs " .. costs)
				G.waits[#G.waits + 1] = { at = G.frames + 60, fn = nextOne }
			end)
			-- (what the native module reports of a tool's command: its flags, 32 = known, see pollNativeEvents)
			if tool then
				G.natCtx = G.natCtx or {}
				G.natCtx[100000 + G.autoBuildSeq] = 32
			end
		end
		if lead then
			send("terrainlead", { role = C.ROLE })
			local startFrame = G.frames
			local function waitLead()
				local leads = otherLeads()
				if leads or G.frames - startFrame > 1800 then
					say(leads and ("dstop: the other game leads after " .. (G.frames - startFrame) .. " frames") or "dstop: no lead of the other game seen in 1800 frames")
					return nextOne()
				end
				G.waits[#G.waits + 1] = { at = G.frames + 5, fn = waitLead }
			end
			waitLead()
		else
			nextOne()
		end
	end)
	if not ok then
		say("failed " .. shortErr(err))
		autoFinish()
	end
end

-- A construction against a street (station, depot) bulldozed, sent like a tool's build (issue #15: the other game removed its
-- entrance street but not the construction, and crashed). MPFEVER_CONEDIT_FILE=part of a file name picks it.
H.conbulldoze = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	local ok, err = pcall(function()
		local want = os.getenv("MPFEVER_CONEDIT_FILE")
		local pick, pc = nil, nil
		-- (0.8.3, #230 #242: MPFEVER_CONBULLDOZE_IND=1 bulldozes an industry with its entrance street instead, nobody's)
		if os.getenv("MPFEVER_CONBULLDOZE_IND") == "1" then
			local nInd, nOwned = 0, 0
			for _, e in ipairs(R.entitiesWith("CONSTRUCTION")) do
				local okc, c = pcall(function() return api.engine.getComponent(e, api.type.ComponentType.CONSTRUCTION) end)
				if okc and c and R.isIndustryConstruction(c) then
					nInd = nInd + 1
					if R.ownerOf(e) then nOwned = nOwned + 1
					elseif (not want or tostring(c.fileName):find(want, 1, true)) and (not pick or e > pick) then pick, pc = e, c end
				end
			end
			log("AUTOTEST conbulldoze: industries " .. nInd .. " (with an owner " .. nOwned .. ")")
		end
		for _, e in ipairs(pick and {} or R.entitiesWith("CONSTRUCTION")) do
			local okc, c = pcall(function() return api.engine.getComponent(e, api.type.ComponentType.CONSTRUCTION) end)
			if okc and c and R.ownerOf(e) then
				local f = tostring(c.fileName)
				local has = false
				pcall(function() has = #c.stations > 0 or #c.depots > 0 end)
				local street = f:find("street", 1, true) or f:find("depot", 1, true)
				if has and street and (not want or f:find(want, 1, true)) and (not pick or e > pick) then pick, pc = e, c end
			end
		end
		if not pick then AUTO.results[#AUTO.results + 1] = "conbulldoze: no construction against a street"; return autoFinish() end
		local sp = api.type.SimpleProposal.new()
		sp.constructionsToRemove = { pick }
		local cons0, edges0 = #R.entitiesWith("CONSTRUCTION"), #R.allEdges()
		local pcName = tostring(pc.fileName)   -- (0.9.13) read before the build, see conedit
		log("AUTOTEST conbulldoze: construction " .. pick .. " " .. pcName)
		local ctx = api.type.Context.new()
		ctx.checkTerrainAlignment = false
		ctx.cleanupStreetGraph = true
		ctx.gatherBuildings = false
		ctx.gatherFields = true
		ctx.player = api.engine.util.getPlayer()
		deferredSend(G.wbp(sp, ctx, false, true), function(res, success)
			local why = ""
			if not success then pcall(function() why = C.ser(C.marshal(res.resultProposalData.errorState.messages)) end) end
			G.waits[#G.waits + 1] = { at = G.frames + 20, fn = function()
				local line = "conbulldoze " .. pcName .. ": " .. (success and "built" or ("refused " .. why)) .. ", constructions " .. cons0 .. " -> " .. #R.entitiesWith("CONSTRUCTION") .. ", edges " .. edges0 .. " -> " .. #R.allEdges()
				log("AUTOTEST " .. line)
				AUTO.results[#AUTO.results + 1] = line
				G.waits[#G.waits + 1] = { at = G.frames + 60, fn = autoFinish }
			end }
		end)
	end)
	if not ok then
		log("AUTOTEST conbulldoze failed: " .. tostring(err))
		AUTO.results[#AUTO.results + 1] = "conbulldoze error " .. tostring(err)
		autoFinish()
	end
end

-- Town buildings bulldozed one after the other, as the bulldozer builds it (MPFEVER_SCENARIO=housebulldoze, both games: the
-- friends' houses stayed on the other game). MPFEVER_HOUSE_COUNT (3) houses, each away from the streets' ends.
H.housebulldoze = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	local function say(t) log("AUTOTEST housebulldoze " .. t); AUTO.results[#AUTO.results + 1] = t end
	local want = tonumber(os.getenv("MPFEVER_HOUSE_COUNT") or "3") or 3
	local houses = {}
	for _, e in ipairs(R.entitiesWith("CONSTRUCTION")) do
		local okc, c = pcall(function() return api.engine.getComponent(e, api.type.ComponentType.CONSTRUCTION) end)
		if okc and c and #c.townBuildings > 0 then houses[#houses + 1] = e end
	end
	if #houses < want then say("only " .. #houses .. " town buildings"); return autoFinish() end
	local step = (C.ROLE == "host") and 7 or 13
	local n = 0
	local nextOne
	nextOne = function()
		n = n + 1
		if n > want then G.waits[#G.waits + 1] = { at = G.frames + 120, fn = autoFinish }; return end
		local e = houses[(step * n * 37) % #houses + 1]
		local tb0 = #R.entitiesWith("TOWN_BUILDING")
		local sp = api.type.SimpleProposal.new()
		sp.constructionsToRemove = { e }
		local ctx = api.type.Context.new()
		ctx.checkTerrainAlignment = true
		ctx.cleanupStreetGraph = false
		ctx.gatherBuildings = false
		ctx.gatherFields = true
		ctx.player = api.engine.util.getPlayer()
		deferredSend(G.wbp(sp, ctx, false, true), function(res, success)
			local costs = "?"
			pcall(function() costs = tostring(res.resultProposalData.costs) end)
			G.waits[#G.waits + 1] = { at = G.frames + 20, fn = function()
				say("house " .. n .. " (construction " .. e .. "): " .. (success and "bulldozed" or "refused") .. ", costs " .. costs .. ", town buildings " .. tb0 .. " -> " .. #R.entitiesWith("TOWN_BUILDING"))
				G.waits[#G.waits + 1] = { at = G.frames + 60, fn = nextOne }
			end }
		end)
		-- (the bulldozer's flags: terrain aligned, known)
		G.natCtx = G.natCtx or {}
		G.natCtx[100000 + G.autoBuildSeq] = 32 + 2
	end
	nextOne()
end

-- A road joined to the middle of a street that carries a stop, as the street tool builds it (the stops removed and placed
-- again on the new pieces: edgeObjectsToRemove / edgeObjectsToAdd), sent like a tool's build (C:12 in the 0.3.6 tests)
H.splitstop = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	local ok, err = pcall(function()
		local E, c = nil, nil
		for _, e in ipairs(R.allEdges()) do
			local be = api.engine.getComponent(e, api.type.ComponentType.BASE_EDGE)
			if be and be.type == 0 and #be.objects > 0 then
				local a, b = nodePosition(be.node0), nodePosition(be.node1)
				local stopsOnly = true
				for i = 1, #be.objects do if be.objects[i][2] == 2 then stopsOnly = false end end
				if stopsOnly and a and b and math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2) > 50 and (not E or e > E) then E, c = e, be end
			end
		end
		if not E then AUTO.results[#AUTO.results + 1] = "splitstop: no street with a stop"; return autoFinish() end
		local A, B = nodePosition(c.node0), nodePosition(c.node1)
		local M = { x = (A.x + B.x) / 2, y = (A.y + B.y) / 2, z = (A.z + B.z) / 2 }
		local dx, dy = B.x - A.x, B.y - A.y
		local len = math.sqrt(dx * dx + dy * dy)
		local P = { x = M.x - dy / len * 40, y = M.y + dx / len * 40 }
		P.z = groundZ(P.x, P.y, M.z)
		local lanes = C.templateLanes(c.roadTemplate) or c.laneConfigs
		local function seg(id, n0, n1, p0, p1, objs)
			local e = api.type.SegmentAndEntity.new()
			e.entity = id
			e.type = 0
			local cc = e.comp
			cc.node0 = n0; cc.node1 = n1
			local t = { x = p1.x - p0.x, y = p1.y - p0.y, z = p1.z - p0.z }
			cc.tangent0 = vec(t); cc.tangent1 = vec(t)
			cc.position0 = vec(p0); cc.position1 = vec(p1)
			cc.type = 0; cc.typeIndex = -1
			cc.roadTemplate = c.roadTemplate; cc.roadStyle = c.roadStyle; cc.roadType = c.roadType
			cc.laneConfigs = lanes
			if objs then cc.objects = objs end
			e.comp = cc
			local se = e.streetEdge; se.precedenceNode0 = 2; se.precedenceNode1 = 2; e.streetEdge = se
			return e
		end
		local function node(id, q)
			local n = api.type.NodeAndEntity.new()
			n.entity = id
			local bn = n.comp; bn.position = vec(q); n.comp = bn
			return n
		end
		-- the stops of the segment: removed, and placed again on the half where they were
		local rmObjs, adds, half = {}, {}, { {}, {} }
		for i = 1, #c.objects do
			local id, side = c.objects[i][1], c.objects[i][2]
			local par = 0.25
			pcall(function() par = api.engine.getComponent(id, api.type.ComponentType.EDGE_OBJECT).param end)
			rmObjs[#rmObjs + 1] = id
			local h = par < 0.5 and 1 or 2
			local eo = api.type.SimpleStreetProposal.EdgeObject.new()
			eo.edgeEntity = -h
			eo.param = (h == 1) and par * 2 or (par - 0.5) * 2
			eo.oneWay = false
			eo.left = side == 0
			eo.model = K.STOP_MODEL
			eo.playerEntity = api.engine.util.getPlayer()
			adds[#adds + 1] = eo
			half[h][#half[h] + 1] = { -400000000 - (#adds - 1), side }
		end
		local sp = api.type.SimpleProposal.new()
		local ssp = sp.streetProposal
		ssp.nodesToAdd = { node(-1, M), node(-2, P) }
		ssp.edgesToAdd = { seg(-1, c.node0, -1, A, M, half[1]), seg(-2, -1, c.node1, M, B, half[2]), seg(-3, -1, -2, M, P) }
		ssp.edgesToRemove = { E }
		ssp.edgeObjectsToRemove = rmObjs
		ssp.edgeObjectsToAdd = adds
		local ncr = {}
		for _, n in ipairs({ c.node0, c.node1 }) do
			local okn, nc = pcall(function() return api.engine.getComponent(n, api.type.ComponentType.BASE_NODE_CONFIG) end)
			if okn and nc then ncr[#ncr + 1] = n end
		end
		if #ncr > 0 then ssp.nodeConfigsToRemove = ncr end
		sp.streetProposal = ssp
		local stops0 = 0
		pcall(function() for _ in pairs(api.engine.system.streetSystem.getEdgeObject2EdgeMap()) do stops0 = stops0 + 1 end end)
		local edges0 = #R.allEdges()
		log("AUTOTEST splitstop: segment " .. E .. " with " .. #rmObjs .. " stop(s)")
		local ctx = api.type.Context.new()
		ctx.checkTerrainAlignment = true
		ctx.cleanupStreetGraph = false
		ctx.gatherBuildings = true
		ctx.gatherFields = true
		ctx.player = api.engine.util.getPlayer()
		deferredSend(G.wbp(sp, ctx, false, true), function(res, success)
			local why = ""
			if not success then pcall(function() why = C.ser(C.marshal(res.resultProposalData.errorState.messages)) end) end
			G.waits[#G.waits + 1] = { at = G.frames + 20, fn = function()
				local stops = 0
				pcall(function() for _ in pairs(api.engine.system.streetSystem.getEdgeObject2EdgeMap()) do stops = stops + 1 end end)
				local line = "splitstop on segment " .. E .. ": " .. (success and "built" or ("refused " .. why)) .. ", edges " .. edges0 .. " -> " .. #R.allEdges() .. ", edge objects " .. stops0 .. " -> " .. stops
				log("AUTOTEST " .. line)
				AUTO.results[#AUTO.results + 1] = line
				G.waits[#G.waits + 1] = { at = G.frames + 60, fn = autoFinish }
			end }
		end)
	end)
	if not ok then
		log("AUTOTEST splitstop failed: " .. tostring(err))
		AUTO.results[#AUTO.results + 1] = "splitstop error " .. tostring(err)
		autoFinish()
	end
end

-- Road types scenario: every street/track template the game has, applied with the engine's own upgrade proposal (the
-- tools' native path: captured here, replayed by the other game); the edge hash (template, style, type, decorations)
-- then shows what a replay loses.
local function allTemplateNames()
	local names = {}
	local rep = api.res.streetTemplateRep
	local ok, list = pcall(function() return rep.getAll() end)
	if ok and type(list) == "table" then
		for _, n in pairs(list) do names[#names + 1] = n end
	else
		log("AUTOTEST roadtypes: getAll failed: " .. tostring(list))
		for i = 0, 400 do
			local okg, t = pcall(function() return rep.get(i) end)
			if not okg or t == nil then break end
			local okn, nm = pcall(function() return rep.getName(i) end)
			if okn and nm then names[#names + 1] = nm end
		end
	end
	table.sort(names)
	return names
end

local function runRoadTypes(p)
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	local names = allTemplateNames()
	log("AUTOTEST roadtypes (" .. C.ROLE .. "): " .. #names .. " templates: " .. table.concat(names, ", "))
	local streets, tracks = {}, {}
	for _, e in ipairs(R.allEdges()) do
		local c = api.engine.getComponent(e, api.type.ComponentType.BASE_EDGE)
		if c and c.roadTemplate and c.roadTemplate ~= "" and #c.objects == 0 and not c.roadTemplate:find("entrance", 1, true) then
			local list = (c.type == 0) and streets or tracks
			list[#list + 1] = { e = e, c = c }
		end
	end
	log("AUTOTEST roadtypes: " .. #streets .. " plain street segments, " .. #tracks .. " plain track segments")
	local queue = {}
	for _, t in ipairs(names) do
		-- (highway_new_small_*: the engine itself hangs applying it as an upgrade of a country road, with or without MPFever)
		if not t:find("entrance", 1, true) and not t:find("constructions", 1, true) and not t:find("highway_new_small", 1, true) then queue[#queue + 1] = t end
	end
	-- MPFEVER_TOWN=1: town streets widened to the largest town templates (the upgrade moves buildings of the town)
	if os.getenv("MPFEVER_TOWN") then
		local town = {}
		for _, e in ipairs(streets) do if e.c.roadTemplate:find("/town/", 1, true) then town[#town + 1] = e end end
		streets = town
		queue = {}
		for _, t in ipairs(names) do
			if t:find("/town/town_new_large", 1, true) and not t:find("tram", 1, true) and not t:find("bus", 1, true) then queue[#queue + 1] = t end
		end
		for _, t in ipairs(names) do
			if t:find("/town/town_new_medium", 1, true) and not t:find("tram", 1, true) then queue[#queue + 1] = t end
		end
		log("AUTOTEST roadtypes (town mode): " .. #streets .. " town segments, templates " .. table.concat(queue, ", "))
	end
	local first = (p.offset or 0) + 1
	local done, step = 0, 0
	local limit = tonumber(os.getenv("MPFEVER_ROADTYPES") or "") or 10
	local used = {}
	local function nextOne()
		step = step + 1
		local stride = os.getenv("MPFEVER_TOWN") and 1 or 3
		local t = queue[((first - 1) + (step - 1) * stride) % math.max(1, #queue) + 1]
		if done >= limit or step > #queue + 4 + (os.getenv("MPFEVER_TOWN") and 20 or 0) or not t then return autoFinish() end
		local isTrack = t:find("track", 1, true) ~= nil
		local pool = isTrack and tracks or streets
		local pick = nil
		for k = 1, #pool do
			local cand = pool[((p.offset or 0) * 31 + step * 53 + k * 7) % #pool + 1]
			if cand.c.roadTemplate ~= t and not used[cand.e] then pick = cand; break end
		end
		if not pick then
			AUTO.results[#AUTO.results + 1] = t:match("[^/]+$") .. ": no candidate segment"
			return nextOne()
		end
		used[pick.e] = true
		local okp, P = pcall(function() return api.engine.util.proposal.replaceSegment(pick.e, t) end)
		if not okp or not P then
			local line = t:match("[^/]+$") .. ": replaceSegment failed (" .. shortErr(P) .. ")"
			log("AUTOTEST roadtypes " .. line)
			AUTO.results[#AUTO.results + 1] = line
			return nextOne()
		end
		-- (0.9.13: the old template as a Lua string before the build; the component is gone once the upgrade replaced the segment)
		local pickTpl = tostring(pick.c.roadTemplate)
		local a = nodePosition(pick.c.node0)
		local okc, errc = pcall(function()
			local ctx = playerContext()
			if os.getenv("MPFEVER_TOOLCTX") then
				-- the flags of the game's own tools (what a replay of an upgrade uses)
				ctx.checkTerrainAlignment = true
				ctx.cleanupStreetGraph = true
				ctx.gatherBuildings = true
			end
			deferredSend(G.wbp(P, ctx, false, true), function(res, success)
				local why = ""
				if not success then pcall(function() why = C.ser(C.marshal(res.resultProposalData.errorState.messages)) end) end
				local line = t:match("[^/]+$") .. " on " .. pickTpl:match("[^/]+$") .. ": " .. (success and "built" or ("refused " .. why))
				log("AUTOTEST roadtypes " .. line .. " [frame " .. G.frames .. "]")
				AUTO.results[#AUTO.results + 1] = line
				if success then done = done + 1; AUTO.points[#AUTO.points + 1] = a end
				G.waits[#G.waits + 1] = { at = G.frames + 90, fn = nextOne }
			end)
		end)
		if not okc then
			log("AUTOTEST roadtypes command failed: " .. shortErr(errc))
			nextOne()
		end
	end
	nextOne()
end

H.roadtypes = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	local ok, err = pcall(runRoadTypes, p)
	if not ok then
		log("AUTOTEST roadtypes failed: " .. tostring(err))
		AUTO.results[#AUTO.results + 1] = "roadtypes error " .. tostring(err)
		autoFinish()
	end
end

H.upgrade = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	local ok, err = pcall(runUpgrade, p)
	if not ok then
		log("AUTOTEST upgrade failed: " .. tostring(err))
		AUTO.results[#AUTO.results + 1] = "upgrade error " .. tostring(err)
		autoFinish()
	end
end

-- Upgrade of another company's street (MPFEVER_SCENARIO=upgowner, one company per player, issue #104): the client's company
-- upgrades two street segments of the host's company, as the street upgrade tool does with the sharing rules on: the first with
-- the engine's upgrade proposal as it is (its new segment keeps the old owner), the second with the new segment's owner left out,
-- as in the tool's proposals of #104 (the engine then decides). The sync check after it compares the owners of both games; each
-- game logs who owns the new segments ("AUTOTEST upgowner ... owner").
G.runUpgOwner = function(p)
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	if C.ROLE == "host" then
		AUTO.results[#AUTO.results + 1] = "upgowner: the client upgrades"
		return autoFinish()
	end
	local me = api.engine.util.getPlayer()
	local list, templates = {}, {}
	for _, e in ipairs(R.allEdges()) do
		local c = api.engine.getComponent(e, api.type.ComponentType.BASE_EDGE)
		local st = c and api.engine.getComponent(e, api.type.ComponentType.BASE_EDGE_STREET)
		local own = R.ownerOf(e)
		if st and c.type == 0 and #c.objects == 0 and c.roadTemplate and c.roadTemplate ~= "" then templates[c.roadTemplate] = true end
		if st and c.type == 0 and #c.objects == 0 and own and own ~= me and c.roadTemplate and c.roadTemplate ~= "" then list[#list + 1] = { e = e, c = c, own = own } end
	end
	table.sort(list, function(x, y) return x.e < y.e end)
	local names = {}
	for t, _ in pairs(templates) do names[#names + 1] = t end
	table.sort(names)
	log("AUTOTEST upgowner: " .. #list .. " street segment(s) of other companies, this company " .. tostring(me))
	if #list < 2 then
		AUTO.results[#AUTO.results + 1] = "upgowner: fewer than 2 street segments of another company"
		return autoFinish()
	end
	local picks = { list[1], list[math.floor(#list / 2) + 1] }
	local function ownersAt(c)
		local out = {}
		for _, e in ipairs(R.allEdges()) do
			local b = api.engine.getComponent(e, api.type.ComponentType.BASE_EDGE)
			if b and ((b.node0 == c.node0 and b.node1 == c.node1) or (b.node0 == c.node1 and b.node1 == c.node0)) then
				out[#out + 1] = e .. ":" .. tostring(R.ownerOf(e))
			end
		end
		return table.concat(out, ",")
	end
	local function one(k)
		local pick = picks[k]
		if not pick then return autoFinish() end
		local target = nil
		for _, t in ipairs(names) do if t ~= pick.c.roadTemplate and not t:find("entrance", 1, true) then target = t; break end end
		local okp, P = pcall(function() return api.engine.util.proposal.replaceSegment(pick.e, target) end)
		if not okp or not P then
			AUTO.results[#AUTO.results + 1] = "upgowner " .. k .. ": no proposal " .. tostring(P)
			return one(k + 1)
		end
		local variant = (k == 1) and "explicit" or "none"
		if k == 2 then
			local okn, errn = pcall(function()
				local sp = P.proposal
				local list2 = sp.addedSegments
				local seg = list2[1]
				local n = C.newOf("SegmentAndEntity")
				for _, f in ipairs({ "entity", "type", "comp", "streetEdge", "trackEdge", "params", "emissionEmitter" }) do
					pcall(function() local v = seg[f]; if v ~= nil then n[f] = v end end)
				end
				list2[1] = n
				sp.addedSegments = list2
				P.proposal = sp
			end)
			if not okn then variant = "none failed (" .. shortErr(errn) .. ")" end
		end
		log("AUTOTEST upgowner " .. k .. " (" .. variant .. "): segment " .. pick.e .. " of " .. tostring(pick.own) .. " to " .. tostring(target))
		local ctx = playerContext()
		deferredSend(G.wbp(P, ctx, false, true), function(res, success)
			local why = ""
			if not success then pcall(function() why = C.ser(C.marshal(res.resultProposalData.errorState.messages)) end) end
			G.waits[#G.waits + 1] = { at = G.frames + 60, fn = function()
				local line = "upgowner " .. k .. " (" .. variant .. "): " .. (success and "built" or ("refused " .. why)) .. ", owner " .. ownersAt(pick.c)
				log("AUTOTEST " .. line)
				AUTO.results[#AUTO.results + 1] = line
				one(k + 1)
			end }
		end)
	end
	one(1)
end

H.upgowner = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	local ok, err = pcall(G.runUpgOwner, p)
	if not ok then
		log("AUTOTEST upgowner failed: " .. tostring(err))
		AUTO.results[#AUTO.results + 1] = "upgowner error " .. tostring(err)
		autoFinish()
	end
end

-- A burst of street upgrades (MPFEVER_SCENARIO=upgburst, issue #121: the host upgraded some 20 town streets in a pause, every one
-- at the same paused time, then 20 more at x2, and "script:towns" was apart 10 s later): this game upgrades MPFEVER_UPGBURST_N
-- town street segments (12 by default) to a wider town street one after the other, a build every MPFEVER_UPGBURST_GAP frames
-- (40), as the upgrade tool does: the engine's proposal in the tool's context (terrain aligned, street graph cleaned up, the
-- town buildings in the way taken away; with the scripts' context instead, terrain aligned otherwise and "town stats differ" at
-- the 3rd build: autotest ub1). Segments picked by id from the role's offset, neighbours possible (#121 upgraded along streets).
-- (several connected segments at once, as Balle's upgrades of 3 and 8 segments, cannot be made so: the engine's proposals of the
-- segments put together lack the tool's junctions, "Unknown exception", autotest ub6)
H.upgburst = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	local ok, err = pcall(function()
		AUTO.running = true
		AUTO.results = {}
		AUTO.points = {}
		local n = tonumber(os.getenv("MPFEVER_UPGBURST_N") or "") or 12
		local gap = tonumber(os.getenv("MPFEVER_UPGBURST_GAP") or "") or 40
		-- ((0.8.11, #316) MPFEVER_UPGBURST_LEAD=1: the other game leads with its terrain tool (H.terrainlead), this game's upgrades are
		-- held; MPFEVER_UPGBURST_ADJ=1: each next segment shares a node with the last one; MPFEVER_UPGBURST_NOWAIT=1: the next one
		-- after the gap without waiting for the answer. Together: two held builds of this game name the same node, the second goes
		-- the usual way, see G.prePendingOverlap)
		local leadOther = os.getenv("MPFEVER_UPGBURST_LEAD") == "1"
		local adj = os.getenv("MPFEVER_UPGBURST_ADJ") == "1"
		local noWait = os.getenv("MPFEVER_UPGBURST_NOWAIT") == "1"
		local lastC = nil
		local list, templates = {}, {}
		for _, e in ipairs(R.allEdges()) do
			local c = api.engine.getComponent(e, api.type.ComponentType.BASE_EDGE)
			local t = c and c.type == 0 and tostring(c.roadTemplate or "") or ""
			if c and #c.objects == 0 and t:find("town", 1, true) and not t:find("entrance", 1, true) then
				list[#list + 1] = { e = e, c = c, t = t }
				templates[t] = true
			end
		end
		local names = {}
		for t in pairs(templates) do names[#names + 1] = t end
		table.sort(names)
		log("AUTOTEST upgburst (" .. C.ROLE .. "): " .. #list .. " town street segments, types: " .. table.concat(names, ", "))
		-- (the wider type: a "large" one for a small or medium street, else none)
		local function wider(t)
			if t:find("large", 1, true) then return nil end
			for _, u in ipairs(names) do if u ~= t and u:find("large", 1, true) and not u:find("x_large", 1, true) then return u end end
			return nil
		end
		local built, tried, used = 0, 0, {}
		local function nextOne()
			if built >= n or tried >= n * 4 or #list == 0 then
				AUTO.results[#AUTO.results + 1] = "upgburst: " .. built .. " upgrades built, " .. (tried - built) .. " refused or skipped"
				if leadOther then send("terrainlead_stop", {}); G.waits[#G.waits + 1] = { at = G.frames + 120, fn = autoFinish }; return end
				return autoFinish()
			end
			tried = tried + 1
			local pick = list[((p.offset or 0) * 131 + tried * 211) % #list + 1]
			if adj and lastC then
				for _, cand in ipairs(list) do
					if not used[cand.e] and api.engine.entityExists(cand.e) and wider(cand.t)
						and (cand.c.node0 == lastC.node0 or cand.c.node0 == lastC.node1 or cand.c.node1 == lastC.node0 or cand.c.node1 == lastC.node1) then
						pick = cand
						break
					end
				end
			end
			local target = wider(pick.t)
			if used[pick.e] or not target or not api.engine.entityExists(pick.e) then
				G.waits[#G.waits + 1] = { at = G.frames + 1, fn = nextOne }
				return
			end
			used[pick.e] = true
			lastC = pick.c
			local okp, P = pcall(function() return api.engine.util.proposal.replaceSegment(pick.e, target) end)
			if not okp or not P then
				log("AUTOTEST upgburst replaceSegment(" .. pick.e .. ") failed: " .. tostring(P))
				G.waits[#G.waits + 1] = { at = G.frames + 1, fn = nextOne }
				return
			end
			local a = nodePosition(pick.c.node0)
			local ctx = playerContext()
			if os.getenv("MPFEVER_UPGBURST_CTX") ~= "script" then
				ctx.checkTerrainAlignment = true
				ctx.cleanupStreetGraph = true
			end
			ctx.gatherBuildings = true
			local okc, errc = pcall(function()
				deferredSend(G.wbp(P, ctx, false, true), function(res, success)
					local why = ""
					if not success then pcall(function() why = C.ser(C.marshal(res.resultProposalData.errorState.messages)):sub(1, 200) end) end
					log("AUTOTEST upgburst segment " .. pick.e .. " " .. pick.t:match("[^/]+$") .. " -> " .. target:match("[^/]+$") .. ": " .. (success and "built" or ("refused " .. why)) .. " [frame " .. G.frames .. "]")
					if success then built = built + 1; AUTO.points[#AUTO.points + 1] = a end
					if not noWait then G.waits[#G.waits + 1] = { at = G.frames + gap, fn = nextOne } end
				end)
			end)
			if not okc then
				log("AUTOTEST upgburst command failed: " .. shortErr(errc))
				G.waits[#G.waits + 1] = { at = G.frames + 1, fn = nextOne }
			elseif noWait then
				G.waits[#G.waits + 1] = { at = G.frames + gap, fn = nextOne }
			end
		end
		if leadOther then
			send("terrainlead", { role = C.ROLE })
			G.waits[#G.waits + 1] = { at = G.frames + 300, fn = nextOne }
		else
			nextOne()
		end
	end)
	if not ok then
		log("AUTOTEST upgburst failed: " .. tostring(err))
		AUTO.results[#AUTO.results + 1] = "upgburst error " .. tostring(err)
		autoFinish()
	end
end

-- (0.9.12, plan 1.0, cause B: #658 Samu/Holzi, 5 reloads in 52 min on a game without mods) A burst of builds of BOTH players in
-- and around one town, in a pause, all at the same game time (MPFEVER_SCENARIO=townburst with MPFEVER_TOGETHER=1): after some 30
-- paused builds of the two players (underground stations, streets, town buildings taken away) town 7's TerrainModification
-- penalty was 0.0035 on one game and 0.018 on the other, while every build's own town statistics were its builder's ("town stats
-- of build ... as the builder's"): the towns script adds each build's penalty to the town's (town_util.applyEventStats, not
-- linear), so the order the builds are applied in, or a build counted on one game only, changes the sum.
-- Each game makes MPFEVER_TOWNBURST_N builds (15), one after the other, a build every MPFEVER_TOWNBURST_GAP frames (40) after
-- the answer of the one before, around the same town (the place of the town street segment of the smallest id, within
-- MPFEVER_TOWNBURST_RADIUS, 400 m), of four kinds in turn: a town street made wider with the tool's context (ground aligned,
-- town buildings in the way taken away, as H.upgburst), a town building bulldozed (as H.housebulldoze), a new street from a
-- dead end of the town with the ground aligned, a stop on a town street. MPFEVER_TOWNBURST_KINDS=<letters of u,h,r,s>: only
-- those kinds (default "uhrs").
-- MPFEVER_TOWNBURST_PAUSED=0: the session runs meanwhile; else (default) this game asks for the pause first (the players' own
-- request, ui.log's speed_req) and, the bursts of both games over (townburst_done; alone: its own), for speed 1 again.
-- Then the games run MPFEVER_TOWNBURST_SOAK seconds of game time (60) and each game logs, for every town of the towns script's
-- state, one line "TOWNBURST town <key> ..." (the score, every penalty by its reason, every cached rating, sorted): the lines
-- of the two games' mod.log must be the same ("TOWNBURST0 town" lines: the same before the burst). The launcher's "sync:" line
-- is the verdict; the scenario's result line counts the builds made and refused.
-- (0.9.12) The game's balloons (see G.funEvent in the bridge): each game sends the spawn event from the game scripts' interface
-- state, as the game's own guiUpdate does (holiday_balloon.script, the Deluxe pack's balloon.script), the client 45 frames
-- after the host, MPFEVER_FUNSPAWN_N times (2), then waits MPFEVER_FUNSPAWN_SOAK seconds (60). With the fix only the host's
-- events are shipped (one balloon each, at the same step on every game) and the client's are dropped: the games stay alike.
-- With MPFEVER_FUNLOCAL=1 each game makes its own balloons at its own steps: the ids part. MPFEVER_FUNSPAWN_EVENT: the event
-- (spawnHolidayBalloon; spawnBalloon needs the Deluxe pack). Run with MPFEVER_TOGETHER=1
H.funspawn = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	local function say(t) log("FUNSPAWN " .. t); AUTO.results[#AUTO.results + 1] = "funspawn: " .. t end
	local n = tonumber(os.getenv("MPFEVER_FUNSPAWN_N") or "") or 2
	local ev = os.getenv("MPFEVER_FUNSPAWN_EVENT") or "spawnHolidayBalloon"
	local soak = tonumber(os.getenv("MPFEVER_FUNSPAWN_SOAK") or "") or 60
	local k = 0
	local function counts()
		local h = package.loaded["mpfever_gs_hook"]
		local f = type(h) == "table" and h.fun or nil
		return f and f.sent or 0, f and f.dropped or 0
	end
	local function one()
		k = k + 1
		if k > n then
			G.waits[#G.waits + 1] = { at = G.frames + math.floor(soak * 60), fn = function()
				local sent, dropped = counts()
				say(C.ROLE .. ": " .. n .. " " .. ev .. " event(s) sent from this game's interface: " .. sent .. " shipped to every game, " .. dropped
					.. " not sent from this game, " .. (n - sent - dropped) .. " left to this game alone; t=" .. tostring(gameTime()))
				autoFinish()
			end }
			return
		end
		local ok, err = pcall(function() api.cmd.sendCommand(api.cmd.makeScriptingSendEventCmd("", "FunElements", ev, {})) end)
		log("FUNSPAWN " .. C.ROLE .. " event " .. k .. " " .. ev .. " at t=" .. tostring(gameTime()) .. " speed " .. tostring(gameSpeed()) .. " [frame " .. G.frames .. "]"
			.. (ok and "" or (" FAILED " .. tostring(err):sub(1, 120))))
		G.waits[#G.waits + 1] = { at = G.frames + 300, fn = one }
	end
	G.waits[#G.waits + 1] = { at = G.frames + 120 + ((C.ROLE == "host") and 0 or 45), fn = one }
end

-- (0.9.12) The tutorial in a session (#633, see G.tutorialOff in the bridge). No test savegame has the tutorial running, so
-- the host's game starts it in the game loaded: the game's own event ("", "", "initNewGame"), which the mission script takes as
-- a new game's (isTutorialActive = true: the tutorial's resources are in every game), sent as an interface command, so applied
-- by every game at the same step. The tutorial then runs MPFEVER_TUTORIAL_RUN seconds (45): its own time (guiTimeSeconds)
-- counts on each game. Then the host's check of H.session is armed again (as after a load): the host must end the tutorial on
-- every game. Every game writes "TUTORIAL state <phase> ..." lines (before, started, running, ended): after "ended" both games
-- must read complete=true tasks=0; with MPFEVER_TUTORIALKEEP=1 the tutorial stays (active=true, the times of the two games
-- part and the launcher's verdict names script:mission). The host's game drives; the client's part only notes its states.
H.tutorial = function(from, p)
	local run = tonumber(os.getenv("MPFEVER_TUTORIAL_RUN") or "") or 45
	local function state(phase)
		local txt = "unreadable"
		pcall(function()
			local e = api.engine.system.gameScriptSystem.getEntityForGameScript("::mission/mission.gs")
			local c = e and e >= 0 and api.engine.getComponent(e, api.type.ComponentType.GAME_SCRIPT)
			local s = c and c.state
			if type(s) ~= "table" then txt = "no mission state (entity " .. tostring(e) .. ")"; return end
			local tasks = 0
			if type(s.tasks) == "table" then for _ in pairs(s.tasks) do tasks = tasks + 1 end end
			txt = "active=" .. tostring(s.isTutorialActive) .. " complete=" .. tostring(s.isComplete) .. " tasks=" .. tasks
				.. " guiTimeSeconds=" .. tostring(s.guiTimeSeconds)
		end)
		log("TUTORIAL state " .. phase .. " " .. C.ROLE .. ": " .. txt .. " t=" .. tostring(gameTime()))
		return txt
	end
	local function later(sec, fn) G.waits[#G.waits + 1] = { at = G.frames + math.floor(sec * 60), fn = fn } end
	if C.ROLE ~= "host" then
		if p.role == C.ROLE then
			-- (the launcher's turn of the client: nothing to drive from here)
			if AUTO.running then return end
			AUTO.running = true
			AUTO.results = { "tutorial: client: driven by the host's game only; " .. state("client-turn") }
			AUTO.points = {}
			autoFinish()
			return
		end
		state("before")
		later(6, function() state("started") end)
		later(6 + run, function() state("running") end)
		later(6 + run + 40, function() state("ended") end)
		return
	end
	if p.role ~= C.ROLE or AUTO.running then return end
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	local function say(t) log("TUTORIAL " .. t); AUTO.results[#AUTO.results + 1] = "tutorial: " .. t end
	local keep = os.getenv("MPFEVER_TUTORIALKEEP") == "1"
	state("before")
	local ok, err = pcall(uiRequest, "makeScriptingSendEventCmd", { n = 4, [1] = "", [2] = "", [3] = "initNewGame", [4] = {} })
	say("host: the game's new-game event sent to every game at t=" .. tostring(gameTime()) .. (ok and "" or (" FAILED " .. shortErr(err))))
	later(6, function()
		local s = state("started")
		if not s:find("active=true", 1, true) then
			say("host: the tutorial did NOT start in this savegame (" .. s .. "): nothing tested, start a new game with the tutorial by hand")
			autoFinish()
			return
		end
		later(run, function()
			state("running")
			-- as after a load: the check of H.session looks again at its next message
			local req0 = 0
			G.tutorialChecked, G.tutorialSentAt, G.tutorialReq = false, nil, 0
			local waited = 0
			local function ended()
				later(30, function()
					local e = state("ended")
					local done = e:find("complete=true", 1, true) ~= nil
					say("host: after the end: " .. e .. " -> " .. (keep and (done and "ENDED although MPFEVER_TUTORIALKEEP=1" or "kept running, as asked (MPFEVER_TUTORIALKEEP=1)")
						or (done and "ended on this game (the client's TUTORIAL state ended line must read the same)" or "NOT ended")))
					autoFinish()
				end)
			end
			local function watch()
				if (G.tutorialReq or 0) > req0 then
					say("host: the session's check ended the tutorial (request " .. tostring(G.tutorialReq) .. ") " .. waited .. " s after it was armed")
					return ended()
				end
				if keep and G.tutorialChecked then
					say("host: the session's check saw the tutorial and left it (MPFEVER_TUTORIALKEEP=1)")
					return ended()
				end
				waited = waited + 1
				if waited >= 20 then
					local sent = G.tutorialOff(true)
					say("host: no session message in 20 s: G.tutorialOff called by the scenario itself -> " .. tostring(sent))
					return ended()
				end
				later(1, watch)
			end
			later(1, watch)
		end)
	end)
end

-- (0.9.12) The module editor's held click (#635, native/mb_guard2.h). Nobody clicks in an autotest, so the native module is
-- told to believe a click of the module editor is held on this game (control line "mg2test <n>", taken only with
-- MPFEVER_MG2TEST=1 in the games' environment): from there everything is the real path. This game waits (no build: no event
-- may come), then the OTHER game lays a road: its replay is a build given to this game's engine while the click "waits", the
-- module must write "mbstale", the mod's script must tell the chat and the other game (H.mb_stale). Lines "MODGUARD ...".
-- With MPFEVER_NOMODGUARD2=1 no event comes. What it does not prove: the tool's own site (which build is the module
-- editor's) and that the tool letting its station go avoids the game's assertion: that needs a player's click.
-- (0.9.14, #679 #682) then a second test click made as the first one ends, and a third one well after: with
-- MPFEVER_MG2OWN=1 the second brings "mbstale <id> own" (its own previous build counts), the third nothing; without it
-- (the default) neither brings anything of its own.
H.modguard = function(from, p)
	local function later(sec, fn) G.waits[#G.waits + 1] = { at = G.frames + math.floor(sec * 60), fn = fn } end
	if p.role ~= C.ROLE then
		if G.modguardOther then return end
		G.modguardOther = true
		local told = 0
		local say0 = G.mbStaleSay
		G.mbStaleSay = function(origin, why) told = told + 1; log("MODGUARD " .. C.ROLE .. " (other game): told about " .. tostring(origin) .. "'s module editor" .. (why and " (" .. tostring(why) .. ")" or "")); return say0(origin, why) end
		later(12, function()
			local okr, errr = pcall(function()
				local n, info, pn, a = matrixPlace((p.offset or 0) + 140)
				local o = { tlanes = true, template = true, roadType = true, street = true, owner = true, positions = true, sharedIds = true,
					tmpl = { roadTemplate = info.c.roadTemplate, roadStyle = info.c.roadStyle, roadType = info.c.roadType } }
				local sp = buildMatrixProposal(o, n, pn, a)
				local ctx = api.type.Context.new()
				ctx.checkTerrainAlignment = true
				ctx.gatherBuildings = true
				ctx.gatherFields = true
				ctx.player = api.engine.util.getPlayer()
				local edges0 = edgeCount()
				deferredSend(G.wbp(sp, ctx, false, true), function(res, success)
					log("MODGUARD " .. C.ROLE .. " (other game) road from node " .. n .. ": " .. (success and "built" or "refused") .. ", edges " .. edges0 .. " -> " .. edgeCount()
						.. " at t=" .. tostring(gameTime()))
				end)
			end)
			if not okr then log("MODGUARD " .. C.ROLE .. " (other game) road failed: " .. shortErr(errr)) end
		end)
		later(40, function()
			log("MODGUARD " .. C.ROLE .. " (other game): told " .. told .. " time(s) by the game with the held click")
			G.mbStaleSay = say0
			G.modguardOther = nil
		end)
		return
	end
	if AUTO.running then return end
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	local function say(t) log("MODGUARD " .. t); AUTO.results[#AUTO.results + 1] = "modguard: " .. t end
	local hook, off = os.getenv("MPFEVER_MG2TEST") == "1", os.getenv("MPFEVER_NOMODGUARD2") == "1"
	if not hook then say(C.ROLE .. ": MPFEVER_MG2TEST=1 is not set in the games' environment: the native module will not take the test line") end
	G.mg2TestN = (G.mg2TestN or 0) + 1
	local k = G.mg2TestN
	-- (no build of its own for a while: a build given less than a second before the click counts)
	later(4, function()
		local s0 = G.mbStaled or 0
		nativeCtl("mg2test " .. k)
		say(C.ROLE .. ": a click of the module editor held (test id " .. (900000 + k) .. ") at t=" .. tostring(gameTime()))
		later(5, function()
			local quiet = (G.mbStaled or 0) - s0
			say(C.ROLE .. ": 5 s with no build: " .. quiet .. " event(s)" .. (quiet == 0 and " (as it must)" or " (NONE expected)"))
			local waited = 0
			local function watch()
				local got = (G.mbStaled or 0) - s0 - quiet
				if got > 0 or waited >= 30 then
					say(C.ROLE .. ": after the other game's build: " .. got .. " mbstale event(s) in " .. waited .. " s -> "
						.. (off and (got == 0 and "none, as asked (MPFEVER_NOMODGUARD2=1)" or "EVENT although MPFEVER_NOMODGUARD2=1")
							or (got > 0 and "the tool would have let its station go, the chat was told" or "NO event: the guard did not see the build")))
					-- (0.9.14, #679 #682) the module editor's own previous build, with MPFEVER_MG2OWN=1 (or =<milliseconds>) in
					-- the games' environment. The test click that ends leaves as a released build does (the native module's test
					-- hook), so a second test click made at once is "passed by its own previous build": "mbstale <id> own" must
					-- come with no other build around (the first click is kept 2.5 s more, so that the other game's build is
					-- older than the window). A third click made well after the second one's end must bring nothing. Without
					-- MPFEVER_MG2OWN (the default): nothing either time
					local ownEnv = tonumber(os.getenv("MPFEVER_MG2OWN") or "") or 0
					local win = ownEnv == 1 and 1000 or (ownEnv >= 100 and ownEnv <= 10000) and ownEnv or 0
					local ownOff = win == 0
					later(2.5, function()
						local o0, a0 = G.mbStaledOwn or 0, G.mbStaled or 0
						G.mg2TestN = G.mg2TestN + 1
						nativeCtl("mg2test " .. G.mg2TestN)
						later(3, function()
							local own, all = (G.mbStaledOwn or 0) - o0, (G.mbStaled or 0) - a0
							say(C.ROLE .. ": a second click right after the first one's build: " .. own .. " 'own' event(s) of " .. all .. " -> "
								.. (off and (all == 0 and "none, as asked (MPFEVER_NOMODGUARD2=1)" or "EVENT although MPFEVER_NOMODGUARD2=1")
									or ownOff and (own == 0 and "none of its own, as it must (MPFEVER_MG2OWN is not set)" or "'own' EVENT although MPFEVER_MG2OWN is not set")
									or (own > 0 and "the tool would have let its station go (#679)" or "NO 'own' event: its own previous build was not counted")))
							nativeCtl("mg2test 0")
							later(math.max(4, win / 1000 + 2), function()
								local a1 = G.mbStaled or 0
								G.mg2TestN = G.mg2TestN + 1
								nativeCtl("mg2test " .. G.mg2TestN)
								later(3, function()
									local late = (G.mbStaled or 0) - a1
									say(C.ROLE .. ": a third click well after the second one's build: " .. late .. " event(s)" .. (late == 0 and " (as it must)" or " (NONE expected)"))
									nativeCtl("mg2test 0")
									later(3, autoFinish)
								end)
							end)
						end)
					end)
					return
				end
				waited = waited + 1
				later(1, watch)
			end
			later(1, watch)
		end)
	end)
end

-- (0.9.14) The sandbox mode's town tools (#694 #664, native/sandbox_town.h, G.sbTown). Nobody clicks the town builder in an
-- autotest, and a town cannot be made from here as the tool makes it. But a TownCreate command with no town in it is a real
-- command of the same kind (the map editor's own script sends its TownCreate whatever the number of towns to add) and changes
-- nothing of the world.
-- This game sends three of them, the other game watches:
--   1. the games running, through MPFever (an interface command, as a mod's window): every game applies it in its simulation's
--      script, the native module must tell nothing;
--   2. in a pause, through MPFever: every game's interface gives it to its engine itself; the native module tells it on every
--      game, the mod's script must take it for MPFever's own (nothing said, nothing asked);
--   3. in the pause, given to this game's engine alone, as the sandbox's tool gives its command: the native module tells it and
--      the mod's script must take it for a tool's: the chat and the other game told, a resynchronisation asked for (an
--      autotest's launcher reloads nothing: the requests stop by themselves after 30 s).
-- Lines "SANDBOXTOWN ...". With MPFEVER_SANDBOXTOWN=0 no event comes. What it does not prove: that the tool's own command comes
-- the same way (the reports' rings say so: "c34 loop") and the reload that follows the request: that needs a session of two
-- players with the Sandbox mod on and a click of its town builder.
H.sandboxtown = function(from, p)
	local function later(sec, fn) G.waits[#G.waits + 1] = { at = G.frames + math.floor(sec * 60), fn = fn } end
	local S = G.sbTownState
	if p.role ~= C.ROLE then
		if G.sbTownOther then return end
		G.sbTownOther = true
		local seen0, mine0 = S.seen, S.mine
		later(60, function()
			log("SANDBOXTOWN " .. C.ROLE .. " (other game): " .. (S.mine - mine0) .. " town command(s) taken for MPFever's own here, " .. (S.seen - seen0)
				.. " for a tool's (1 and 0 expected: the pause's action is applied by every game, the lone one by the other game only; 0 and 0 with MPFEVER_SANDBOXTOWN=0)")
			G.sbTownOther = nil
		end)
		return
	end
	if AUTO.running then return end
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	local function say(t) log("SANDBOXTOWN " .. t); AUTO.results[#AUTO.results + 1] = "sandboxtown: " .. t end
	local off = os.getenv("MPFEVER_SANDBOXTOWN") == "0"
	local function guard(fn)
		return function(...)
			local okg, errg = pcall(fn, ...)
			if not okg then say(C.ROLE .. ": error " .. tostring(errg)); autoFinish() end
		end
	end
	-- cond looked at every frame, sec seconds at most; fn(true) when it came
	local function waitFor(cond, sec, fn)
		local n = 0
		local poll
		poll = guard(function()
			n = n + 1
			local okc, r = pcall(cond)
			if (okc and r) or n > sec * 60 then return fn((okc and r) and true or false) end
			G.waits[#G.waits + 1] = { at = G.frames + 1, fn = poll }
		end)
		G.waits[#G.waits + 1] = { at = G.frames + 1, fn = poll }
	end
	local function speedReq(s) C.appendFile(C.DIR .. BS .. "ui.log", C.line("speed_req", { speed = s })) end
	guard(function()
		if G.session.pauseAt ~= nil then say(C.ROLE .. ": the session is paused already: inconclusive (run it with the session running)"); return autoFinish() end
		local speed = math.max(1, math.min(4, tonumber(G.session.speed) or 1))
		local seen0, mine0, asked0, said0 = S.seen, S.mine, S.asked, S.said
		-- 1. the games running
		uiRequest("makeTownCreateCmd", { n = 1, [1] = {} })
		later(6, guard(function()
			local seen1, mine1 = S.seen - seen0, S.mine - mine0
			say(C.ROLE .. ": running, an empty TownCreate through MPFever: " .. (seen1 + mine1) .. " event(s) of the native module"
				.. ((seen1 + mine1) == 0 and " (as it must: applied by the simulation's script)" or (" (NONE expected: " .. seen1 .. " taken for a tool's)")))
			seen0, mine0 = S.seen, S.mine
			speedReq(0)
			waitFor(function() return G.session.pauseAt ~= nil and gameSpeed() == 0 and gameTime() >= G.session.pauseAt end, 40, function(paused)
				if not paused then say(C.ROLE .. ": the game did not stop at a pause point in 40 s"); speedReq(speed); return autoFinish() end
				-- 2. in the pause, through MPFever
				uiRequest("makeTownCreateCmd", { n = 1, [1] = {} })
				waitFor(function() return S.mine > mine0 or S.seen > seen0 end, 15, function()
					local seen2, mine2 = S.seen - seen0, S.mine - mine0
					say(C.ROLE .. ": paused, an empty TownCreate through MPFever: " .. mine2 .. " taken for MPFever's own, " .. seen2 .. " for a tool's -> "
						.. (off and ((seen2 + mine2) == 0 and "nothing, as asked (MPFEVER_SANDBOXTOWN=0)" or "EVENT although MPFEVER_SANDBOXTOWN=0")
							or (mine2 == 1 and seen2 == 0 and "MPFever's own, nothing asked (as it must)"
								or (seen2 > 0 and "TAKEN FOR A TOOL'S (a resynchronisation would follow in a session)" or "NO event: the native module did not see the command"))))
					seen0, mine0 = S.seen, S.mine
					-- 3. in the pause, to this game's engine alone
					local okc, errc = pcall(function() O.sendCommand(api.cmd.makeTownCreateCmd({})) end)
					if not okc then say(C.ROLE .. ": the lone TownCreate could not be sent: " .. tostring(errc)) end
					waitFor(function() return S.seen > seen0 or S.mine > mine0 end, 15, function()
						local seen3, mine3 = S.seen - seen0, S.mine - mine0
						say(C.ROLE .. ": paused, an empty TownCreate given to this game's engine alone: " .. seen3 .. " taken for a tool's, " .. mine3 .. " for MPFever's own, "
							.. (S.said - said0) .. " line(s) on the chat, " .. (S.asked - asked0) .. " request(s) for a resynchronisation -> "
							.. (off and ((seen3 + mine3) == 0 and "nothing, as asked (MPFEVER_SANDBOXTOWN=0)" or "EVENT although MPFEVER_SANDBOXTOWN=0")
								or (seen3 == 1 and S.asked > asked0 and S.said > said0 and "a tool's: said and asked (as it must)"
									or (seen3 == 0 and "NO event: the native module did not see the command" or "seen, but NOT said or asked"))))
						speedReq(speed)
						later(3, autoFinish)
					end)
				end)
			end)
		end))
	end)()
end

H.townburst_done = function(from, p)
	if type(p) == "table" and p.role and p.role ~= C.ROLE then G.townBurstOther = (G.townBurstOther or 0) + 1 end
end

H.townburst = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	local function say(t) log("AUTOTEST townburst " .. t); AUTO.results[#AUTO.results + 1] = "townburst: " .. t end
	local CT = api.type.ComponentType
	local n = tonumber(os.getenv("MPFEVER_TOWNBURST_N") or "") or 15
	local gap = tonumber(os.getenv("MPFEVER_TOWNBURST_GAP") or "") or 40
	local radius = tonumber(os.getenv("MPFEVER_TOWNBURST_RADIUS") or "") or 400
	local soak = tonumber(os.getenv("MPFEVER_TOWNBURST_SOAK") or "") or 60
	local paused = os.getenv("MPFEVER_TOWNBURST_PAUSED") ~= "0"
	local together = os.getenv("MPFEVER_TOGETHER") == "1"
	local kinds = tostring(os.getenv("MPFEVER_TOWNBURST_KINDS") or "uhrs")
	if kinds == "" or kinds:find("[^uhrs]") then kinds = "uhrs" end
	local function speedReq(s) pcall(function() C.appendFile(C.DIR .. BS .. "ui.log", C.line("speed_req", { speed = s })) end) end

	-- every town of the towns script's state, one sorted line each
	-- ((0.9.13) and what was read is given back: each town's line and how many have a score under 1, for the count at the
	-- end, see townsCount)
	local function dumpTowns(prefix)
		local snap = { lines = {}, low = 0, n = 0 }
		local ok, err = pcall(function()
			local e = api.engine.system.gameScriptSystem.getEntityForGameScript("::/game_mechanics/towns/town.gs")
			local c = e and e >= 0 and api.engine.getComponent(e, CT.GAME_SCRIPT)
			local ts = c and type(c.state) == "table" and c.state.townStates
			if type(ts) ~= "table" then log(prefix .. " none: the towns script's state has no townStates"); return end
			local keys = {}
			for k in pairs(ts) do keys[#keys + 1] = k end
			table.sort(keys, function(x, y) return tostring(x) < tostring(y) end)
			local function num(v) return type(v) == "number" and string.format("%.10g", v) or tostring(v) end
			for _, k in ipairs(keys) do
				local t = ts[k]
				local parts = {}
				local ef = type(t) == "table" and t.eventFactors
				if type(ef) == "table" then
					parts[#parts + 1] = "score=" .. num(ef.score)
					local rs = {}
					for r in pairs(type(ef.reasonToPenalty) == "table" and ef.reasonToPenalty or {}) do rs[#rs + 1] = tostring(r) end
					table.sort(rs)
					for _, r in ipairs(rs) do parts[#parts + 1] = "penalty." .. r .. "=" .. num(ef.reasonToPenalty[r]) end
				end
				local cr = type(t) == "table" and t.cachedRatings
				if type(cr) == "table" then
					local rk = {}
					for r in pairs(cr) do rk[#rk + 1] = tostring(r) end
					table.sort(rk)
					for _, r in ipairs(rk) do
						local v = cr[r]
						parts[#parts + 1] = "rating." .. r .. "=" .. num(type(v) == "table" and v.value or v)
					end
				end
				if type(t) == "table" and type(t.authorityScore) == "number" then parts[#parts + 1] = "authority=" .. num(t.authorityScore) end
				log(prefix .. " " .. tostring(k) .. " " .. table.concat(parts, " "))
				snap.lines[tostring(k)] = table.concat(parts, " ")
				snap.n = snap.n + 1
				if type(ef) == "table" and type(ef.score) == "number" and ef.score < 1 then snap.low = snap.low + 1 end
			end
			log(prefix .. " end: " .. #keys .. " town(s) at t=" .. tostring(gameTime()))
		end)
		if not ok then log(prefix .. " failed: " .. shortErr(err)) end
		return snap
	end
	local snaps = {}
	-- (0.9.13, #658) did the burst reach the towns at all: the builds are sent as a tool's (playerInitiated, G.wbp's last
	-- argument), the only ones the towns script counts (town_util.getProposalStats). One line, "TOWNBURST towns: ...": how many
	-- towns have a score under 1 before, at the end of the burst and after the soak, and how many towns' lines the burst
	-- changed. 0 changed: the burst told nothing about the towns' penalties (a save where the builds cost the towns nothing)
	local function townsCount()
		local a, b, c = snaps["TOWNBURST0 town"], snaps["TOWNBURST1 town"], snaps["TOWNBURST town"]
		if not (a and c) then return end
		local changed, changedSoak = 0, 0
		for k, l in pairs((b or c).lines) do if a.lines[k] ~= l then changed = changed + 1 end end
		if b then for k, l in pairs(c.lines) do if b.lines[k] ~= l then changedSoak = changedSoak + 1 end end end
		say(C.ROLE .. ": TOWNBURST towns: " .. a.low .. " of " .. a.n .. " under a score of 1 before, " .. (b and b.low or c.low) .. " at the burst's end, "
			.. c.low .. " after the soak; the burst changed " .. changed .. " town(s)' line, the soak " .. changedSoak
			.. (changed == 0 and " (THE BURST DID NOT REACH THE TOWNS)" or ""))
	end
	-- (0.9.13, #658: the last drift of that report was not the towns' penalties but the persons: at the first destination
	-- updates after the pause, 400 ms to 8 s of game time, two persons got the one free place of a building in another order
	-- on each game, the people's happiness of two towns followed 30 s later) every person's destinations, one digest
	-- ("TOWNBURST persons <n> digest <d>", the same on every game) and one sorted line a person in townburst_persons.txt of
	-- the session's folder, to compare the two games' files. MPFEVER_TOWNBURST_PERSONS=0: not
	local function dumpPersons(prefix)
		if os.getenv("MPFEVER_TOWNBURST_PERSONS") == "0" then return end
		local ok, err = pcall(function()
			local lines, d = {}, 0
			for _, e in ipairs(R.entitiesWith("SIM_PERSON")) do
				local sp = api.engine.getComponent(e, CT.SIM_PERSON)
				if sp then
					local ds = {}
					pcall(function() for i = 1, #sp.destinations do ds[#ds + 1] = tostring(sp.destinations[i]) end end)
					local l = tostring(e) .. " dest " .. table.concat(ds, ",") .. " at " .. tostring(sp.targetOrAtEntity) .. " upd " .. tostring(sp.lastDestinationUpdate)
					lines[#lines + 1] = l
					d = (d + C.hashStr(0, l)) % 4294967296
				end
			end
			table.sort(lines)
			log(prefix .. " " .. #lines .. " digest " .. d .. " at t=" .. tostring(gameTime()))
			pcall(function()
				local f = C.IO.open(C.DIR .. BS .. "townburst_persons.txt", "wb")
				if f then f:write(prefix .. " " .. #lines .. " digest " .. d .. " at t=" .. tostring(gameTime()), NL, table.concat(lines, NL), NL); f:close() end
			end)
		end)
		if not ok then log(prefix .. " failed: " .. shortErr(err)) end
	end

	local ok, err = pcall(function()
		-- the town streets, and the burst's town: around the town street segment of the smallest id (the same on every game)
		local streets, templates, first = {}, {}, nil
		for _, e in ipairs(R.allEdges()) do
			local c = api.engine.getComponent(e, CT.BASE_EDGE)
			local t = c and c.type == 0 and tostring(c.roadTemplate or "") or ""
			if c and t:find("town", 1, true) and not t:find("entrance", 1, true) then
				local a, b = nodePosition(c.node0), nodePosition(c.node1)
				if a and b then
					streets[#streets + 1] = { e = e, c = c, t = t, a = a, b = b, objs = #c.objects }
					templates[t] = true
					if not first or e < first.e then first = streets[#streets] end
				end
			end
		end
		if not first then error("no town street") end
		local centre = first.a
		local function near(q) return q and math.sqrt((q.x - centre.x) ^ 2 + (q.y - centre.y) ^ 2) <= radius end
		local list = {}
		for _, s in ipairs(streets) do if near(s.a) then list[#list + 1] = s end end
		table.sort(list, function(x, y) return x.e < y.e end)
		local names = {}
		for t in pairs(templates) do names[#names + 1] = t end
		table.sort(names)
		local function wider(t)
			if t:find("large", 1, true) then return nil end
			for _, u in ipairs(names) do if u ~= t and u:find("large", 1, true) and not u:find("x_large", 1, true) then return u end end
			return nil
		end
		local houses = {}
		for _, e in ipairs(R.entitiesWith("CONSTRUCTION")) do
			local okc, c = pcall(function() return api.engine.getComponent(e, CT.CONSTRUCTION) end)
			if okc and c and #c.townBuildings > 0 then
				local q = nil
				pcall(function() q = R.matPos(c.transf) end)
				if type(q) ~= "table" or type(q.x) ~= "number" or near(q) then houses[#houses + 1] = e end
			end
		end
		table.sort(houses)
		local ends, edgeOf = deadEnds()
		local townEnds = {}
		for _, node in ipairs(ends) do
			local info = edgeOf[node]
			if info and tostring(info.c.roadTemplate or ""):find("town", 1, true) and near(nodePosition(node)) then townEnds[#townEnds + 1] = node end
		end
		say(C.ROLE .. ": " .. #list .. " town street segments, " .. #houses .. " town buildings and " .. #townEnds .. " dead ends within " .. radius
			.. " m of " .. string.format("%.0f,%.0f", centre.x, centre.y) .. "; " .. n .. " builds of kinds " .. kinds .. (paused and ", in a pause" or ", the session running"))
		AUTO.points[#AUTO.points + 1] = centre

		local off = (p.offset or 0) + ((C.ROLE == "host") and 0 or 3)
		local used = {}
		local built, refused, skipped, tried = 0, 0, 0, 0
		local byKind = {}
		local finish

		local function sendBuild(kind, what, P, ctx, flags, after)
			local okc, errc = pcall(function()
				deferredSend(G.wbp(P, ctx, false, true), function(res, success)
					local why = ""
					if not success then pcall(function() why = " " .. C.ser(C.marshal(res.resultProposalData.errorState.messages)):sub(1, 160) end) end
					log("AUTOTEST townburst " .. C.ROLE .. " build " .. tried .. " (" .. kind .. ") " .. what .. ": " .. (success and "built" or ("refused" .. why))
						.. " at t=" .. tostring(gameTime()) .. " [frame " .. G.frames .. "]")
					if success then built = built + 1; byKind[kind] = (byKind[kind] or 0) + 1 else refused = refused + 1 end
					G.waits[#G.waits + 1] = { at = G.frames + gap, fn = after }
				end, P)
				if flags then
					G.natCtx = G.natCtx or {}
					G.natCtx[100000 + G.autoBuildSeq] = flags
				end
			end)
			if not okc then
				log("AUTOTEST townburst command failed (" .. kind .. " " .. what .. "): " .. shortErr(errc))
				refused = refused + 1
				G.waits[#G.waits + 1] = { at = G.frames + 2, fn = after }
			end
		end

		-- one build of the kind asked for; false: nothing of that kind left here
		local makers = {}
		makers.u = function(i, after)
			for k = 1, #list do
				local s = list[(off * 131 + i * 211 + k) % #list + 1]
				local target = wider(s.t)
				if target and s.objs == 0 and not used[s.e] and api.engine.entityExists(s.e) then
					used[s.e] = true
					local okp, P = pcall(function() return api.engine.util.proposal.replaceSegment(s.e, target) end)
					if okp and P then
						local ctx = playerContext()
						ctx.checkTerrainAlignment = true
						ctx.cleanupStreetGraph = true
						ctx.gatherBuildings = true
						sendBuild("u", "segment " .. s.e .. " -> " .. tostring(target:match("[^/]+$")), P, ctx, nil, after)
						return true
					end
				end
			end
			return false
		end
		makers.h = function(i, after)
			for k = 1, #houses do
				local e = houses[(off * 37 + i * 53 + k) % #houses + 1]
				if not used[e] and api.engine.entityExists(e) then
					used[e] = true
					local sp = api.type.SimpleProposal.new()
					sp.constructionsToRemove = { e }
					local ctx = api.type.Context.new()
					ctx.checkTerrainAlignment = true
					ctx.cleanupStreetGraph = false
					ctx.gatherBuildings = false
					ctx.gatherFields = true
					ctx.player = api.engine.util.getPlayer()
					-- (the bulldozer's flags: terrain aligned, known; as H.housebulldoze)
					sendBuild("h", "town building " .. e, sp, ctx, 32 + 2, after)
					return true
				end
			end
			return false
		end
		makers.r = function(i, after)
			for k = 1, #townEnds do
				local node = townEnds[(off * 17 + i * 29 + k) % #townEnds + 1]
				local info = edgeOf[node]
				local pn, po = nodePosition(node), info and nodePosition(info.other)
				if not used["n" .. node] and pn and po and api.engine.entityExists(node) then
					used["n" .. node] = true
					local dx, dy = pn.x - po.x, pn.y - po.y
					local len = math.sqrt(dx * dx + dy * dy)
					if len >= 1 then
						dx, dy = dx / len, dy / len
						local a = { x = pn.x + dx * 60, y = pn.y + dy * 60 }
						a.z = groundZ(a.x, a.y, pn.z)
						local tmpl = { roadTemplate = info.c.roadTemplate, roadStyle = info.c.roadStyle, roadType = info.c.roadType }
						local okp, sp = pcall(roadProposal, node, pn, a, tmpl)
						if okp and sp then
							local ctx = playerContext()
							ctx.checkTerrainAlignment = true
							ctx.gatherBuildings = true
							sendBuild("r", "street from dead end " .. node, sp, ctx, nil, after)
							return true
						end
					end
				end
			end
			return false
		end
		makers.s = function(i, after)
			for k = 1, #list do
				local s = list[(off * 71 + i * 97 + k) % #list + 1]
				local len = math.sqrt((s.a.x - s.b.x) ^ 2 + (s.a.y - s.b.y) ^ 2)
				if s.objs == 0 and len > 30 and not used[s.e] and api.engine.entityExists(s.e) then
					used[s.e] = true
					local okp, sp = pcall(stopProposal, s.e)
					if okp and sp then
						sendBuild("s", "stop on segment " .. s.e, sp, nil, nil, after)
						return true
					end
				end
			end
			return false
		end

		local function nextOne()
			if built + refused >= n or tried >= n * 3 then return finish() end
			tried = tried + 1
			-- (the kind of this turn, then the others in order: a town without dead ends still gets its n builds)
			for j = 0, #kinds - 1 do
				local k = kinds:sub((tried - 1 + j) % #kinds + 1, (tried - 1 + j) % #kinds + 1)
				local okm, made = pcall(makers[k], tried, nextOne)
				if not okm then log("AUTOTEST townburst kind " .. k .. " failed: " .. shortErr(made)) end
				if okm and made then return end
			end
			skipped = skipped + 1
			say(C.ROLE .. ": nothing left to build around this town after " .. (built + refused) .. " build(s)")
			return finish()
		end

		finish = function()
			local kk = {}
			for k, v in pairs(byKind) do kk[#kk + 1] = k .. " " .. v end
			table.sort(kk)
			say(C.ROLE .. ": " .. built .. " built (" .. table.concat(kk, ", ") .. "), " .. refused .. " refused, at t=" .. tostring(gameTime()))
			send("townburst_done", { role = C.ROLE })
			local f0, t0 = G.frames, nil
			local settled = false
			-- (the other game's burst over too, or 90 s: then the session runs again, by the host's request, or this game's when alone)
			local function run()
				local otherDone = (not together) or (G.townBurstOther or 0) > 0
				if not otherDone and G.frames - f0 < 5400 then G.waits[#G.waits + 1] = { at = G.frames + 10, fn = run }; return end
				if not otherDone then say(C.ROLE .. ": the other game's burst not over after 90 s") end
				-- ((0.9.13) the towns at the burst's end, before the soak's recovery of the reputation: in a pause, with the
				-- other game's builds replayed here (3 s left to its last one), the same lines on every game)
				if not settled then settled = true; G.waits[#G.waits + 1] = { at = G.frames + 180, fn = run }; return end
				snaps["TOWNBURST1 town"] = dumpTowns("TOWNBURST1 town")
				if paused and (C.ROLE == "host" or not together) then speedReq(1) end
				local f1 = G.frames
				local function wait()
					local now = gameTime()
					t0 = t0 or now
					-- (the soak in game time; 3 times that in frames at most: a session that does not run again ends the scenario too)
					if now - t0 < soak * 1000 and G.frames - f1 < soak * 180 + 600 then G.waits[#G.waits + 1] = { at = G.frames + 30, fn = wait }; return end
					if now - t0 < soak * 1000 then say(C.ROLE .. ": the session ran only " .. tostring(now - t0) .. " ms of game time after the burst") end
					snaps["TOWNBURST town"] = dumpTowns("TOWNBURST town")
					townsCount()
					dumpPersons("TOWNBURST persons")
					G.townBurstOther = nil
					autoFinish()
				end
				wait()
			end
			run()
		end

		snaps["TOWNBURST0 town"] = dumpTowns("TOWNBURST0 town")
		G.townBurstOther = nil
		if paused then
			speedReq(0)
			local f0 = G.frames
			local function waitPause()
				if gameSpeed() > 0 and G.frames - f0 < 600 then G.waits[#G.waits + 1] = { at = G.frames + 5, fn = waitPause }; return end
				if gameSpeed() > 0 then say(C.ROLE .. ": the session did not pause in 10 s, the burst is made running") end
				log("AUTOTEST townburst " .. C.ROLE .. ": the burst starts at t=" .. tostring(gameTime()) .. ", speed " .. tostring(gameSpeed()))
				-- (a moment for the pause to reach the other game before the first build)
				G.waits[#G.waits + 1] = { at = G.frames + 60, fn = nextOne }
			end
			waitPause()
		else
			nextOne()
		end
	end)
	if not ok then
		log("AUTOTEST townburst failed: " .. tostring(err))
		AUTO.results[#AUTO.results + 1] = "townburst error " .. tostring(err)
		autoFinish()
	end
end

-- (0.9.12, plan 1.0, cause A.1: "late build after another build", #638 nikla/BigManni, #641) Two players' builds at the same
-- place a few steps apart (MPFEVER_SCENARIO=latebuild, best with MPFEVER_TOGETHER=1): in #638 nikla:576, stamped t=1678600,
-- reached BigManni's game 23 steps late at x4 (t=1683200) after that game had built its own build at t=1680200 at the same
-- place (G.lateSkip: "this game built at t=... since its t=...: not built here, the host's game is reloaded"); every later
-- build of nikla was left out too until the reload.
-- MPFEVER_LATEBUILD_N tries (10). At each try the host picks a junction of exactly two plain town street segments (as
-- H.restale; another one each try) and a step T some 2 to 3 seconds ahead, and tells the client (latebuild_at): the host
-- upgrades the first segment in a build held for T, the client the second one in a build held for T + k steps, k = 1 to 4 in
-- turn (MPFEVER_LATEBUILD_K=<k>: always that one; 0: the same step, H.samestep's case). Both builds are prepared before the
-- other's replay comes: each changes the junction the other was computed on.
-- The first half of the tries at speed 1, the second half at x4 (the host's speed_req; MPFEVER_LATEBUILD_SPEED=<s>: every try
-- at that speed, 0: the speed is left alone). For a build that really comes late as in #638, add MPFEVER_SLOWCAPTURE=<seconds>
-- (each capture that much longer, as a big build's: the builds then reach the other game steps after their time).
-- Each game logs "LATEBUILD try <i> ..." for its own build and, at the end, one line per junction "LATEBUILD junction <node>:
-- <segments' templates>": the same lines in the two games' mod.log. Expected: no "LATE native build ... not built here", no
-- reload (the launcher's "sync:" line, desyncs 0), each try's two builds built on both games or one cancelled on both
-- ("nat_cancel samespot").
H.latebuild_at = function(from, p)
	if type(p) ~= "table" then return end
	if C.ROLE == "host" then return end
	G.lateBuildQ = G.lateBuildQ or {}
	G.lateBuildQ[#G.lateBuildQ + 1] = p
	if G.lateBuildRun then pcall(G.lateBuildRun) end
end

H.latebuild = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	local function say(t) log("LATEBUILD " .. t); AUTO.results[#AUTO.results + 1] = "latebuild: " .. t end
	local CT = api.type.ComponentType
	local n = tonumber(os.getenv("MPFEVER_LATEBUILD_N") or "") or 10
	local fixK = tonumber(os.getenv("MPFEVER_LATEBUILD_K") or "")
	local fixS = tonumber(os.getenv("MPFEVER_LATEBUILD_SPEED") or "")
	local function speedReq(s) pcall(function() C.appendFile(C.DIR .. BS .. "ui.log", C.line("speed_req", { speed = s })) end) end
	local seen = {}

	local function segsOf(node)
		local list = {}
		pcall(function()
			local m = api.engine.system.streetSystem.getNode2SegmentMap() or {}
			local segs = m[node]
			if segs then for i = 1, #segs do list[#list + 1] = segs[i] end end
		end)
		table.sort(list)
		return list
	end
	local function otherTemplate(cur)
		local target = nil
		for _, e in ipairs(R.allEdges()) do
			local c = api.engine.getComponent(e, CT.BASE_EDGE)
			local t = c and tostring(c.roadTemplate) or ""
			if t ~= cur and t:find("town", 1, true) and not t:find("entrance", 1, true) and (target == nil or t < target) then target = t end
		end
		return target
	end
	-- this game's build of a try: the segment of its rank at the junction, upgraded in a build held for the step given
	local function build(try, node, at, after)
		local segs = segsOf(node)
		local E = segs[(C.ROLE == "host") and 1 or 2]
		seen[#seen + 1] = node
		if not E or not api.engine.entityExists(E) then say("try " .. try .. ": junction " .. tostring(node) .. " has no segment for the " .. C.ROLE .. " here"); return after() end
		local cur = tostring(api.engine.getComponent(E, CT.BASE_EDGE).roadTemplate)
		local target = otherTemplate(cur)
		if not target then say("try " .. try .. ": no other town template"); return after() end
		local q = nodePosition(node)
		if q then AUTO.points[#AUTO.points + 1] = q end
		local okb, errb = pcall(function()
			local P = api.engine.util.proposal.replaceSegment(E, target)
			local ctx = api.type.Context.new()
			ctx.checkTerrainAlignment = false
			ctx.cleanupStreetGraph = false
			ctx.gatherBuildings = false
			ctx.gatherFields = true
			ctx.player = api.engine.util.getPlayer()
			G.autoStampAt = at
			log("LATEBUILD try " .. try .. " " .. C.ROLE .. ": segment " .. E .. " at junction " .. node .. " for t=" .. tostring(at) .. " (now " .. tostring(gameTime())
				.. ", speed " .. tostring(gameSpeed()) .. ") [frame " .. G.frames .. "]")
			deferredSend(G.wbp(P, ctx, false, true), function(res, success)
				local why = ""
				if not success and res then pcall(function() why = " " .. C.ser(C.marshal(res.resultProposalData.errorState.messages)):sub(1, 160) end) end
				say("try " .. try .. " " .. C.ROLE .. ": segment " .. E .. " at junction " .. node .. " for t=" .. tostring(at) .. ": "
					.. (success and "built" or ("refused" .. why)) .. " at t=" .. tostring(gameTime()))
				G.waits[#G.waits + 1] = { at = G.frames + 150, fn = after }
			end, P)
			G.autoStampAt = nil
		end)
		G.autoStampAt = nil
		if not okb then say("try " .. try .. " " .. C.ROLE .. ": error " .. shortErr(errb)); G.waits[#G.waits + 1] = { at = G.frames + 2, fn = after } end
	end
	-- the junctions built at, as this game has them now
	local function dump()
		table.sort(seen)
		local last = nil
		for _, node in ipairs(seen) do
			if node ~= last then
				last = node
				local parts = {}
				for _, s in ipairs(segsOf(node)) do
					local okc, c = pcall(api.engine.getComponent, s, CT.BASE_EDGE)
					parts[#parts + 1] = (okc and c) and tostring(tostring(c.roadTemplate):match("[^/]+$")) or "?"
				end
				table.sort(parts)
				log("LATEBUILD junction " .. tostring(node) .. ": " .. #parts .. " segment(s) " .. table.concat(parts, ", "))
			end
		end
		log("LATEBUILD junction end at t=" .. tostring(gameTime()))
	end

	local ok, err = pcall(function()
		if C.ROLE ~= "host" then
			-- the client: its builds at the host's tries (which may have come before this message: one game after the other)
			local busy, over = false, false
			local f0 = G.frames
			local function pump()
				if busy or over then return end
				local q = G.lateBuildQ and table.remove(G.lateBuildQ, 1)
				if not q then return end
				if q.done then
					over = true
					G.lateBuildRun = nil
					G.waits[#G.waits + 1] = { at = G.frames + 200, fn = function() dump(); G.lateBuildQ = nil; autoFinish() end }
					return
				end
				local at = (q.at or gameTime()) + (q.k or 0) * STEP
				-- (its step gone by already: the games ran the scenario one after the other; it needs MPFEVER_TOGETHER=1)
				if at <= gameTime() + STEP then
					say("try " .. tostring(q.try) .. " client: its step t=" .. tostring(at) .. " is gone by (now " .. tostring(gameTime()) .. "): not built; run with MPFEVER_TOGETHER=1")
					return pump()
				end
				busy = true
				build(q.try or 0, q.node, at, function() busy = false; pump() end)
			end
			G.lateBuildRun = pump
			pump()
			-- (no host's try in 10 minutes: the scenario ends)
			local function guard()
				if over then return end
				if G.frames - f0 > 36000 then over = true; G.lateBuildRun = nil; say("client: the host's tries did not end in 10 minutes"); dump(); return autoFinish() end
				pump()
				G.waits[#G.waits + 1] = { at = G.frames + 60, fn = guard }
			end
			guard()
			return
		end
		-- the host: the junctions of exactly two plain town street segments, in a fixed order
		local nodes = {}
		for node, segs in pairs(api.engine.system.streetSystem.getNode2SegmentMap() or {}) do
			local list = {}
			pcall(function() for i = 1, #segs do list[#list + 1] = segs[i] end end)
			if #list == 2 then
				local good = true
				for _, e in ipairs(list) do
					local c = api.engine.getComponent(e, CT.BASE_EDGE)
					if not (c and c.type == 0 and #c.objects == 0 and tostring(c.roadTemplate):find("town", 1, true)) then good = false end
				end
				if good then nodes[#nodes + 1] = node end
			end
		end
		table.sort(nodes)
		if #nodes == 0 then error("no junction of two town streets") end
		say("host: " .. #nodes .. " junctions of two town streets, " .. n .. " tries")
		local usedNode = {}
		local try = 0
		local per = 10 * STEP
		local function nextTry()
			try = try + 1
			if try > n then
				send("latebuild_at", { done = true })
				if fixS ~= 0 then speedReq(1) end
				G.waits[#G.waits + 1] = { at = G.frames + 300, fn = function() dump(); autoFinish() end }
				return
			end
			local want = fixS or ((try <= math.ceil(n / 2)) and 1 or 4)
			if want > 0 and gameSpeed() ~= want and (try == 1 or try == math.ceil(n / 2) + 1 or fixS) then speedReq(want) end
			local node = nil
			for j = 1, #nodes do
				local cand = nodes[(try * 37 + j * 101) % #nodes + 1]
				if not usedNode[cand] and api.engine.entityExists(cand) and #segsOf(cand) == 2 then node = cand; break end
			end
			if not node then say("host: no junction left at try " .. try); try = n; return nextTry() end
			usedNode[node] = true
			local k = fixK or ((try - 1) % 4 + 1)
			-- (the speed's change given 60 frames; T far enough for the message to reach the client: some 2.5 s of game time at the
			-- speed wanted, on a multiple of 10 steps)
			G.waits[#G.waits + 1] = { at = G.frames + 60, fn = function()
				local ahead = math.max(1, gameSpeed()) * 2500
				local T = (math.floor((gameTime() + ahead) / per) + 1) * per
				send("latebuild_at", { try = try, node = node, at = T, k = k })
				build(try, node, T, function() G.waits[#G.waits + 1] = { at = G.frames + 120, fn = nextTry } end)
			end }
		end
		nextTry()
	end)
	if not ok then
		log("LATEBUILD failed: " .. tostring(err))
		AUTO.results[#AUTO.results + 1] = "latebuild error " .. tostring(err)
		G.lateBuildRun = nil
		autoFinish()
	end
end

-- (0.9.13, #658) The order a build's removed nodes leave a game in (MPFEVER_SCENARIO=rmorder). A tool's build names the nodes it
-- takes away in its own order; a game that replays it took the order of the engine's removal proposal (ascending ids) until
-- 0.9.13 (C.orderAsTool, MPFEVER_RMORDER=0: as before). A script cannot hold a tool, so this game makes the tool's shape itself:
-- a road of MPFEVER_RMORDER_K (5) pieces of MPFEVER_RMORDER_LEN (18) m laid at a dead end, one build a piece, then ONE build that
-- takes away all pieces but the last and joins the dead end to the last node kept with one new piece (the shape of a removal the
-- bulldozer joins again, G.trackMergeNative: the other games replay it with the tool's own proposal, replayNativeStreet). That
-- build is made as the replays make theirs (C.rebuildNativeWithConstruction on the engine's removal proposal), with its K - 2
-- removed nodes and K - 1 removed segments put in DESCENDING ids, whatever MPFEVER_RMORDER says here: this game's engine removes
-- them so. The other game's mod.log then says "native street: removal nodes tool {...} engine {...}" and, with the fix,
-- "native street: removed in the tool's order: <K-2> node(s) and <K-1> segment(s)"; the native rings (MPFEVER_RINGDUMPAT) have
-- the removals of that step at site 45f4bfa in the same order on both games, and in another order with MPFEVER_RMORDER=0.
-- MPFEVER_RMORDER_MAPS=0: the build without its old-to-new maps (tried by itself when the engine refuses it with them).
H.rmorder = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	local function say(t) log("AUTOTEST rmorder " .. t); AUTO.results[#AUTO.results + 1] = "rmorder: " .. t end
	local CT = api.type.ComponentType
	local K = math.floor(math.max(3, math.min(8, tonumber(os.getenv("MPFEVER_RMORDER_K") or "") or 5)))
	local LEN = tonumber(os.getenv("MPFEVER_RMORDER_LEN") or "") or 18
	local withMaps = os.getenv("MPFEVER_RMORDER_MAPS") ~= "0"
	local spots = 0
	local function later(frames, fn) G.waits[#G.waits + 1] = { at = G.frames + frames, fn = fn } end
	-- (an error in an answer of the engine would leave the scenario open until the launcher's timeout)
	local function guard(what, fn)
		return function(...)
			local ok, err = pcall(fn, ...)
			if not ok then say(what .. " failed: " .. shortErr(err)); AUTO.keep = nil; autoFinish() end
		end
	end
	local function edgeSet() local s = {} for _, e in ipairs(R.allEdges()) do s[e] = true end return s end
	local function ids(list)
		local t = {}
		for i = 1, #list do local x = list[i]; t[i] = tostring(type(x) == "number" and x or x.entity) end
		return table.concat(t, ",")
	end
	local tryPlace
	local merge
	merge = function(n0, pn, nodes, segs, o, maps)
		local keepNode = nodes[K - 1]
		local rmSegs, rmNodes = {}, {}
		for i = 1, K - 1 do rmSegs[i] = segs[i] end
		for i = 1, K - 2 do rmNodes[i] = nodes[i] end
		-- the order this build names them in: descending ids (the engine's own removal has them ascending)
		table.sort(rmSegs, function(a, b) return a > b end)
		table.sort(rmNodes, function(a, b) return a > b end)
		local rm = api.engine.util.proposal.makeSegmentsRemoveProposal(rmSegs)
		local engSegs, engNodes = ids(rm.proposal.removedSegments), ids(rm.proposal.removedNodes)
		if #rm.proposal.removedSegments ~= #rmSegs or #rm.proposal.removedNodes ~= #rmNodes then
			say("the engine's removal of segments {" .. ids(rmSegs) .. "} takes segments {" .. engSegs .. "} and nodes {" .. engNodes .. "}, not the "
				.. #rmNodes .. " node(s) {" .. ids(rmNodes) .. "} alone: nothing built, nothing proven")
			return autoFinish()
		end
		-- the new piece, from the dead end to the last node kept, as the pieces were made
		local sp0 = buildMatrixProposal(o, n0, pn, nodePosition(keepNode))
		local e = sp0.streetProposal.edgesToAdd[1]
		local c = e.comp
		c.node1 = keepNode
		e.comp = c
		e.entity = -1
		-- the build in the form a capture ships it (see G.stopAlignProbe), its removed nodes and segments in this build's order
		local m = { toAdd = {}, toRemove = {}, proposal = { addedNodes = {}, removedNodes = {}, addedSegments = { C.marshal(e) }, removedSegments = {},
			edgeObjectsToAdd = {}, edgeObjectsToRemove = {}, nodeConfigsToAdd = {}, nodeConfigsToRemove = {} } }
		for i, s in ipairs(rmSegs) do m.proposal.removedSegments[i] = { entity = s, type = 0, comp = C.marshal(api.engine.getComponent(s, CT.BASE_EDGE)) } end
		for i, nd in ipairs(rmNodes) do m.proposal.removedNodes[i] = { entity = nd, comp = C.marshal(api.engine.getComponent(nd, CT.BASE_NODE)) } end
		if maps then
			local o2n, olds = {}, {}
			for i, s in ipairs(rmSegs) do o2n[s] = { -1 }; olds[i] = s end
			m.proposal.new2oldSegments = { [-1] = olds }
			m.proposal.old2newSegments = o2n
		end
		C.errors = {}
		local P = C.rebuildNativeWithConstruction(m, nil, rm, { noMaps = not maps })
		-- (whatever MPFEVER_RMORDER says on this game: the builder's order is this scenario's, the switch is the replays')
		local sp = P.proposal
		for _, f in ipairs({ { "removedNodes", m.proposal.removedNodes }, { "removedSegments", m.proposal.removedSegments } }) do
			local ord = C.orderAsTool(sp[f[1]], f[2])
			if ord then sp[f[1]] = ord end
		end
		P.proposal = sp
		local sentNodes, sentSegs = ids(P.proposal.removedNodes), ids(P.proposal.removedSegments)
		say("ONE build takes " .. #rmSegs .. " pieces away and joins dead end " .. n0 .. " to node " .. keepNode .. (maps and "" or " (without maps)")
			.. ": removed nodes sent {" .. sentNodes .. "}, the engine's own order {" .. engNodes .. "}; removed segments sent {" .. sentSegs
			.. "}, the engine's {" .. engSegs .. "}" .. (#C.errors > 0 and (" [" .. table.concat(C.errors, " ; "):sub(1, 200) .. "]") or ""))
		if sentNodes ~= ids(rmNodes) or sentNodes == engNodes then
			say("the removed nodes could NOT be put in another order than the engine's in this proposal: nothing built, nothing proven")
			return autoFinish()
		end
		-- (the engine's removal proposal holds the node and segment objects of this build: kept until it is applied, as G.convKeep)
		AUTO.keep = { rm = rm, P = P, sp = sp }
		local before = #R.allEdges()
		deferredSend(G.wbp(P, playerContext(), false, true), guard("the removal's answer", function(res, success)
			local why = ""
			if not success and res then pcall(function() why = " " .. C.ser(C.marshal(res.resultProposalData.errorState.messages)):sub(1, 200) end) end
			if not success and maps then
				say("refused with its maps" .. why .. ": once more without them")
				return later(90, guard("the removal without maps", function() merge(n0, pn, nodes, segs, o, false) end))
			end
			later(240, guard("the last look", function()
				local left = 0
				for _, nd in ipairs(rmNodes) do if api.engine.entityExists(nd) then left = left + 1 end end
				say((success and "BUILT" or ("REFUSED" .. why .. ": nothing proven")) .. " at t=" .. tostring(gameTime()) .. ": segments " .. before .. " -> " .. #R.allEdges()
					.. ", removed nodes still here " .. left .. (success and ("; the other game's mod.log: \"native street: removed in the tool's order: "
						.. #rmNodes .. " node(s) and " .. #rmSegs .. " segment(s)\" (none with MPFEVER_RMORDER=0)") or ""))
				AUTO.keep = nil
				later(420, autoFinish)
			end))
		end), P)
	end
	tryPlace = function()
		spots = spots + 1
		if spots > 8 then say("no place for a road of " .. K .. " pieces (8 dead ends tried): nothing proven"); return autoFinish() end
		local n, info, pn, a0 = matrixPlace((p.offset or 0) + (C.ROLE == "host" and 210 or 110) + spots * 7)
		local dx, dy = (a0.x - pn.x) / 40, (a0.y - pn.y) / 40
		local o = { tlanes = true, template = true, roadType = true, street = true, owner = true, positions = true, sharedIds = true,
			tmpl = { roadTemplate = info.c.roadTemplate, roadStyle = info.c.roadStyle, roadType = info.c.roadType } }
		local nodes, segs = {}, {}
		local fromNode, fromPos = n, pn
		local hop
		hop = function(i)
			if i > K then
				AUTO.points[#AUTO.points + 1] = pn
				say("road of " .. K .. " pieces at dead end " .. n .. ": nodes " .. table.concat(nodes, ",") .. ", segments " .. table.concat(segs, ","))
				return merge(n, pn, nodes, segs, o, withMaps)
			end
			local a = { x = pn.x + dx * LEN * i, y = pn.y + dy * LEN * i }
			a.z = groundZ(a.x, a.y, fromPos.z)
			local before = edgeSet()
			deferredSend(G.wbp(buildMatrixProposal(o, fromNode, fromPos, a), playerContext(), false, true), guard("piece " .. i, function(res, success)
				local new = {}
				for _, e in ipairs(R.allEdges()) do if not before[e] then new[#new + 1] = e end end
				local c = (success and #new == 1) and api.engine.getComponent(new[1], CT.BASE_EDGE) or nil
				if not c then
					say("spot " .. spots .. ", piece " .. i .. ": " .. (success and (#new .. " new segments") or "refused") .. ": another dead end")
					return later(60, guard("the next spot", tryPlace))
				end
				segs[i] = new[1]
				nodes[i] = (c.node0 == fromNode) and c.node1 or c.node0
				fromNode, fromPos = nodes[i], nodePosition(nodes[i]) or a
				later(90, guard("piece " .. (i + 1), function() hop(i + 1) end))
			end))
		end
		hop(1)
	end
	guard("the first spot", tryPlace)()
end

H.autotest_done = function(from, p)
	G.autoPoints = G.autoPoints or {}
	for _, q in ipairs(p.points or {}) do G.autoPoints[#G.autoPoints + 1] = q end
end

H.autotest = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	local ok, err = pcall(runScenario, p)
	if not ok then
		log("AUTOTEST failed: " .. tostring(err))
		AUTO.results[#AUTO.results + 1] = "scenario error " .. tostring(err)
		autoFinish()
	end
end

-- what this game has around the test points: edges (rounded end positions, template) and stops
-- autotest: one game moves its camera around the map (does the camera change the simulation?)
-- ((0.8.6, #150 research) MPFEVER_CAMTOUR=both: every game; with MPFEVER_CAMFIX=1 every game puts its camera at the same place
-- once (the first spot) and leaves it there: does a camera at another place on each game change the simulation?)
H.camtour = function(from, p)
	if p.role ~= C.ROLE and p.role ~= "both" then return end
	local cam = api.gui and api.gui.camera
	if not cam then log("camtour: no api.gui.camera"); return end
	local okc, data = pcall(cam.getCameraData)
	log("camtour: camera " .. (okc and C.dump(data):sub(1, 300) or tostring(data)))
	if not okc then return end
	local spots = {}
	pcall(function()
		local edges = R.allEdges()
		for k = 1, #edges, math.max(1, math.floor(#edges / 12)) do
			local c = api.engine.getComponent(edges[k], api.type.ComponentType.BASE_EDGE)
			local q = c and nodePosition(c.node0)
			if q then spots[#spots + 1] = q end
		end
	end)
	-- (MPFEVER_CAMFIX=log: the camera only said, now and every 600 frames; MPFEVER_CAMFIX=<x>,<y>: put at that place)
	local fix = os.getenv("MPFEVER_CAMFIX")
	if fix == "log" then
		local function say() pcall(function() log("camtour: camera now " .. C.dump(cam.getCameraData()):gsub("%s+", " "):sub(1, 200)) end); G.waits[#G.waits + 1] = { at = G.frames + 600, fn = say } end
		say()
		return
	end
	local fx, fy = tostring(fix or ""):match("^(%-?[%d.]+),(%-?[%d.]+)$")
	if fx then spots = { { x = tonumber(fx), y = tonumber(fy) } }; fix = "1" end
	if fix == "1" then
		local q = spots[1]
		if q then
			local ok, err = pcall(function()
				local dd = cam.getCameraData()
				if dd.x ~= nil then dd.x, dd.y = q.x, q.y else dd[1], dd[2] = q.x, q.y end
				cam.setCameraData(dd)
			end)
			log("camtour: camera fixed at " .. string.format("%.0f,%.0f", q.x, q.y) .. " -> " .. (ok and "ok" or tostring(err)) .. ": " .. C.dump(cam.getCameraData()):sub(1, 200))
		end
		return
	end
	local i = 0
	local function hop()
		i = i + 1
		local q = spots[(i % math.max(1, #spots)) + 1]
		if q then
			local ok, err = pcall(function()
				local d = cam.getCameraData()
				if d.x ~= nil then d.x, d.y = q.x, q.y else d[1], d[2] = q.x, q.y end
				cam.setCameraData(d)
			end)
			if i <= 2 then log("camtour: hop " .. i .. " -> " .. (ok and "ok" or tostring(err))) end
		end
		if i < 400 then G.waits[#G.waits + 1] = { at = G.frames + 90, fn = hop } end
	end
	hop()
end

H.area_dump = function(from, p)
	local lines = {}
	local function near(q)
		for _, c in ipairs(G.autoPoints or {}) do
			local dx, dy = q.x - c.x, q.y - c.y
			if dx * dx + dy * dy < 400 * 400 then return true end
		end
		return false
	end
	local function r(v) return string.format("%.0f", v) end
	for _, e in ipairs(R.allEdges()) do repeat
		local c = api.engine.getComponent(e, api.type.ComponentType.BASE_EDGE)
		if not c then break end
		local a, b = nodePosition(c.node0), nodePosition(c.node1)
		if a and b and (near(a) or near(b)) then
			local s1, s2 = r(a.x) .. "," .. r(a.y), r(b.x) .. "," .. r(b.y)
			if s1 > s2 then s1, s2 = s2, s1 end
			local objs = {}
			for i = 1, #c.objects do
				local eo = api.engine.getComponent(c.objects[i][1], api.type.ComponentType.EDGE_OBJECT)
				objs[#objs + 1] = (eo and tostring(eo.edgeObjectConstruction) or "?") .. "@" .. (eo and string.format("%.2f", eo.param) or "?")
			end
			lines[#lines + 1] = "edge " .. s1 .. " - " .. s2 .. " " .. tostring(c.roadTemplate) .. (#objs > 0 and (" objects " .. table.concat(objs, ";")) or "")
		end
	until true end
	-- every node configuration (lane connections, crosswalks, traffic lights), as the checkpoint hash sees it
	pcall(function()
		for _, n in ipairs(R.allNodes()) do
			local okc, nc = pcall(function() return api.engine.getComponent(n, api.type.ComponentType.BASE_NODE_CONFIG) end)
			local q = okc and nc and nodePosition(n)
			if q then
				lines[#lines + 1] = string.format("nodecfg %.0f,%.0f lc=%d cw=%d pref=%s", q.x, q.y, #nc.laneConnections, #nc.crosswalks, tostring(nc.trafficLightPreference))
			end
		end
	end)
	-- every construction (file and rounded position, as the checkpoint hash sees it): what a moved building changes
	pcall(function()
		for _, e in ipairs(R.entitiesWith("CONSTRUCTION")) do
			local c = api.engine.getComponent(e, api.type.ComponentType.CONSTRUCTION)
			local m = c and c.transf
			if m then
				local pp = R.matPos and R.matPos(m)
				lines[#lines + 1] = string.format("con %s %.1f,%.1f", tostring(c.fileName), pp and pp.x or 0, pp and pp.y or 0)
			end
		end
	end)
	table.sort(lines)
	local f = C.IO.open(C.DIR .. BS .. "area.txt", "wb")
	if f then
		f:write("t=" .. gameTime() .. NL .. table.concat(lines, NL) .. NL)
		f:close()
	end
	send("area_done", { n = #lines })
end
-- (0.9.8) Industry window's expansion preview (MPFEVER_SCENARIO=extendpreview, PR #546 MPFEVER_EXTENDLOCAL): this game's interface
-- asks for the extension proposal of MPFEVER_EXTEND_N (4) industries the way the industry window does (api.cmd.sendCommand with its
-- callback, through MPFever's hook: with EXTENDLOCAL answered by this game only). ui_mod.log says each answer ("autotest
-- extendpreview"). Run it by both games, then a soak, with MPFEVER_RINGDUMPAT: the free-id queues of both games must stay alike
-- (the preview may make no entity on one game alone) and the sync checks in sync
H.extendpreview = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	local cons, had = {}, {}
	for _, e in ipairs(R.entitiesWith("INDUSTRY")) do
		pcall(function()
			local c = api.engine.getComponent(e, api.type.ComponentType.INDUSTRY).construction
			pcall(function()
				local top = api.engine.system.streetConnectorSystem.getConstructionEntityForSubconstruction(c)
				if type(top) == "number" and top >= 0 then c = top end
			end)
			if type(c) == "number" and c >= 0 and not had[c] then had[c] = true; cons[#cons + 1] = c end
		end)
	end
	table.sort(cons)
	local want = math.min(#cons, tonumber(os.getenv("MPFEVER_EXTEND_N") or "") or 4)
	local list = {}
	for k = 1, want do list[k] = tostring(cons[k]) end
	local f = C.IO.open(C.DIR .. BS .. "ui_extendtest.txt", "wb")
	if f then f:write(table.concat(list, " ")); f:close() end
	AUTO.results[1] = want .. " expansion preview(s) asked by " .. tostring(C.ROLE) .. "'s interface at t=" .. tostring(gameTime())
		.. " (EXTENDLOCAL=" .. tostring(os.getenv("MPFEVER_EXTENDLOCAL")) .. "; answers in ui_mod.log)"
	log("AUTOTEST extendpreview: " .. AUTO.results[1])
	G.waits[#G.waits + 1] = { at = G.frames + 300, fn = autoFinish }
end
end


return scenarios
