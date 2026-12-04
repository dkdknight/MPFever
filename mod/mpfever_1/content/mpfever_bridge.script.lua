-- MPFever bridge (v0.8), game script.
--
-- Lockstep "with a barrier": every game runs its own simulation at the session speed, but never runs past the clock
-- of the slowest other player. So when a player acts at game time T, no other game has passed T yet, and each of them
-- applies the action exactly at T, in its simulation script (update is called once per simulation step).
--
-- Player actions:
--  * native construction tools (roads, tracks, stops, stations, depots, bulldozer...): they apply natively, as in solo.
--    The simulation half sees them in the engine event onPreBuildProposal, at the exact step, and ships the proposal;
--    the other games rebuild it at that same game time;
--  * commands issued from Lua windows (vehicle purchase, lines...): held by the UI hook (ui.log), stamped here two
--    steps ahead and applied by every game at that stamp, the originator included.
-- Entity ids are never shipped raw (they differ between games): see mpfever_refs.lua.
-- Without MPFEVER_DIR (game not started by MPFever.exe) the mod does nothing.

local okC, C = pcall(ug_require, "mpfever_common.lua")
if not okC then C = ug_require("mpfever_1::/mpfever_common.lua") end
local log = C.logger("", "mod.log")
local okR, R = pcall(ug_require, "mpfever_refs.lua")
if not okR then R = ug_require("mpfever_1::/mpfever_refs.lua") end
local okCO, CO = pcall(ug_require, "mpfever_co.lua")
if not okCO then CO = ug_require("mpfever_1::/mpfever_co.lua") end
-- companies: the registry of this state (set from the simulation state / the GUI mirror) maps company numbers and player entities
R.coEntity = function(id) return R.CO and CO.entityOf(R.CO, id) or nil end
R.coIdOf = function(e) return R.CO and CO.idOfEntity(R.CO, e) or nil end
-- the native module stamps the segments' ages the same on every game (native_state.txt, written when it starts): read once
R.tickEpochsOn = function()
	if R.tickState == nil then
		local f = C.IO and C.IO.open(C.DIR .. C.BS .. "native_state.txt", "rb")
		local t = f and f:read("*a") or ""
		if f then f:close() end
		R.tickState = t:find("tickepochs=1", 1, true) ~= nil
	end
	return R.tickState
end
local BS, NL, CR, TAB = C.BS, C.NL, C.CR, C.TAB

local STEP = 200          -- game time units per simulation step
local STAMP_AHEAD = 3     -- steps between an action and its application on every game (barrier slack + 1)
-- constants and counters of the main chunk, in one table: the chunk is close to the game's limit of local variables (0.3.16
-- went over it and the mod did not load at all)
local K = {}
-- (0.6) the game options (mpfever_feat.lua, docs/FEATURES-0.6.md): MPFEVER_FEAT=0 turns every one of their hooks off, as in 0.5.14.
-- Read once, as the game loads: every game of a session is started with the host's settings
K.FEAT = os.getenv("MPFEVER_FEAT") ~= "0"
-- (0.6) the modules' answers to this player's interface events (M.guiVeto: a tool's build in another company's territory refused
-- before the click, see G.featGuiVeto). MPFEVER_FEATVETO=0: the bridge answers nothing, as in 0.5.14
K.FEATVETO = os.getenv("MPFEVER_FEATVETO") ~= "0"

local function gameTime()
	local gt = api.engine.getComponent(api.engine.util.getWorld(), api.type.ComponentType.GAME_TIME)
	return gt.gameTime
end

local function gameSpeed()
	-- (the engine's own speed, not the session's speed the interface shows on the speed buttons, see the UI hook)
	local gs = api.engine.getComponent(api.engine.util.getWorld(), api.type.ComponentType.GAME_SPEED)
	if type(gs) == "table" and gs.mpfRealSpeedup ~= nil then return gs.mpfRealSpeedup end
	return gs and gs.speedup or 0
end

-- (diagnostic) MPFEVER_EDGEDUMP=1: the text of every segment at each check (the "edges" measure), in edges_<game time>.txt, to
-- find the segment two games see otherwise
if os.getenv("MPFEVER_EDGEDUMP") == "1" then
	R.edgeDump = function() return {} end
	R.edgeDumpDone = function(d)
		table.sort(d)
		local f = C.IO.open(C.DIR .. C.BS .. "edges_" .. string.format("%012d", gameTime()) .. ".txt", "wb")
		if f then f:write(table.concat(d, "\n")); f:close() end
	end
end

-- order-independent hash of a plain Lua value (game script states): tables are hashed as a sum over their entries,
-- so that the iteration order (which differs between Lua states) does not matter
-- (noName: the texts kept under "name" left out. The subsidies' script keeps the title of each one in the language of the
-- game that made it, "Transport Workers" here and "Arbeiter transportieren" there: games in different languages were found
-- out of sync and reloaded at every new subsidy, #102. MPFEVER_SUBNAMES=1: hashed as before)
-- (the game's scripts forbid new globals: kept in the common module's table)
C.marketingHash = os.getenv("MPFEVER_MARKETINGHASH") ~= "0"
local function valueHash(v, d, noName)
	local t = type(v)
	if t == "number" then
		if v ~= v then return 1 end
		if math.floor(v) == v and math.abs(v) < 1e15 then return C.hashStr(7, C.int(v)) end
		return C.hashStr(7, string.format("%.6g", v))
	elseif t == "string" then
		return C.hashStr(11, v)
	elseif t == "boolean" then
		return v and 3 or 5
	elseif t == "table" then
		if d > 14 then return 13 end
		local acc = 17
		-- (0.6.12) a town's marketing campaign that is not running: the game's town_util.getTownState writes these two fields
		-- with their defaults (timestamp 0, duration 0) into every town a build touches, and the town's next update drops them
		-- again (applyEventDecay keeps a campaign only while it runs). A build and its replay do not touch exactly the same
		-- towns (towns with no effect at all are listed by one only), so the fields stood in one game's state and not in the
		-- other's until that update, through a whole pause: "script:towns" differed and the games reloaded (the user's session
		-- of 2026-11-03 20:37, after three maintenance stations built in a pause). Both forms mean no campaign
		-- (isMarketingActive): they hash alike. MPFEVER_MARKETINGHASH=0: as before.
		local idle = (v.marketingInitiatedTimestamp ~= nil or v.marketingParams ~= nil) and (tonumber(v.marketingInitiatedTimestamp) or 0) <= 0
			and C.marketingHash
		for k, x in pairs(v) do
			-- local counters, not game state: entity revisions (bumped by each game's own component writes) and the
			-- interface clock of the mission script
			if idle and (k == "marketingInitiatedTimestamp" or k == "marketingParams") then
				-- (an idle campaign's default fields, see above)
			elseif k ~= "revision" and k ~= "guiTimeSeconds" and not (noName and k == "name" and type(x) == "string") then
				acc = (acc + C.hashStr(valueHash(k, d + 1), tostring(valueHash(x, d + 1, noName)))) % 4294967296
			end
		end
		return acc
	end
	return 19
end

-- game mechanics written as game scripts (their whole state lives in the savegame and must be equal everywhere)
local GAME_SCRIPTS = {
	company = "::/game_mechanics/company/company.gs",
	progression = "::game_mechanics/company/company_progression.gs",
	loan = "::/game_mechanics/finance/loan.gs",
	subventions = "::/game_mechanics/subventions/subventions.gs",
	mission = "::mission/mission.gs",
	gametime = "::/game_mechanics/game_time/game_time.gs",
	industries = "::/game_mechanics/industries/industries.gs",
	towns = "::/game_mechanics/towns/town.gs",
	towncargo = "::/game_mechanics/towns/town_cargo.gs",
	celebrations = "::/game_mechanics/celebrations/celebrations.gs",
}

-- multiset of counts (entity ids differ between games: only the amounts are compared)
local function countsHash(counts)
	local n, total, acc = 0, 0, 0
	for _, c in ipairs(counts) do
		n = n + 1
		total = total + c
		acc = (acc + C.hashStr(23, C.int(c))) % 4294967296
	end
	return n .. "/" .. total .. "/" .. acc
end

-- diagnostic: every value of the game script states, one "path = value" per line, sorted, so that two games' files at
-- the same game time can be compared line by line. Kept for the last 12 checks (sdump_ring_<n>.txt, the game time on the
-- first line), so that a drift of script:towns... reported by a player comes with both games' states (MPFEVER_SDUMP=0:
-- off; =1: the first 40 checks, each in its own file)
-- (one table: the main chunk is close to the game's limit of local variables, 0.3.16 went over it and did not load)
-- (MPFEVER_SDUMP_PERSONS=1: every person too, where it is and where it goes: the first person that differs between two
-- games' files shows where a drift of the towns' happiness started)
-- (MPFEVER_SDUMP=all, tests: every check in its own file, no limit, to find the first check of a drift in a long autotest)
local SDUMP = { on = os.getenv("MPFEVER_SDUMP") ~= "0", all = os.getenv("MPFEVER_SDUMP") == "1" or os.getenv("MPFEVER_SDUMP") == "all", n = 0,
	persons = os.getenv("MPFEVER_SDUMP_PERSONS") == "1" }
local function flatten(v, path, out, d)
	if type(v) == "table" and d < 16 then
		for k, x in pairs(v) do flatten(x, path .. "." .. tostring(k), out, d + 1) end
	else
		out[#out + 1] = path .. " = " .. (type(v) == "number" and string.format("%.10g", v) or tostring(v))
	end
end

-- (0.8.17, #393) every segment's TICK_EPOCH (time/commandIndex/subIndex) by the places of its ends, see SDUMP.keepDrift
function SDUMP.epochs(slot, n)
	local CT = api.type.ComponentType
	local ct = CT.TICK_EPOCH
	if not ct then return end
	local lines = {}
	local function pos(node)
		local okN, bn = pcall(api.engine.getComponent, node, CT.BASE_NODE)
		local p = okN and bn and bn.position
		return p and string.format("%.1f,%.1f,%.1f", p.x, p.y, p.z) or "?"
	end
	for _, e in ipairs(R.allEdges()) do
		local okE, be = pcall(api.engine.getComponent, e, CT.BASE_EDGE)
		local okT, t = pcall(api.engine.getComponent, e, ct)
		if okE and be then
			local a, b = pos(be.node0), pos(be.node1)
			if b < a then a, b = b, a end
			lines[#lines + 1] = a .. " " .. b .. " " .. tostring(be.type) .. " = " .. ((okT and t) and (tostring(t.time) .. "/" .. tostring(t.commandIndex) .. "/" .. tostring(t.subIndex)) or "-")
		end
	end
	table.sort(lines)
	local f = C.IO.open(C.DIR .. BS .. "sdump_epochs_" .. tostring(slot) .. ".txt", "wb")
	if f then
		f:write("t = " .. tostring(gameTime()) .. " check " .. tostring(n) .. " segments " .. #lines, NL, table.concat(lines, NL), NL)
		f:close()
	end
end

-- (0.8.2) the dump of a drift kept apart, in three slots by turn (sdump_drift_<0..2>.txt, the check's number on its first line),
-- and the native module's rings asked for
SDUMP.keptN = SDUMP.keptN or 0
function SDUMP.keepDrift(n, dump)
	local slot = SDUMP.keptN % 3
	SDUMP.keptN = SDUMP.keptN + 1
	local f = C.IO.open(C.DIR .. BS .. "sdump_drift_" .. tostring(slot) .. ".txt", "wb")
	if f then
		f:write("t = " .. tostring(gameTime()) .. " check " .. tostring(n), NL, table.concat(dump, NL), NL)
		f:close()
	end
	-- (0.8.4) the first drift since this game was loaded also kept apart, never overwritten by the three slots (in #255-#261 and the
	-- test of 2026-11-12 the slots held checks 25, 27, 29 on one game and 25, 27, 30 on the other: the first drift was gone from
	-- both reports). The native module keeps that check's rings too. MPFEVER_DRIFTFIRST=0: the three slots only, as before
	if not SDUMP.firstKept and os.getenv("MPFEVER_DRIFTFIRST") ~= "0" then
		SDUMP.firstKept = true
		local ff = C.IO.open(C.DIR .. BS .. "sdump_drift_first.txt", "wb")
		if ff then
			ff:write("t = " .. tostring(gameTime()) .. " check " .. tostring(n) .. " (the first drift since the load)", NL, table.concat(dump, NL), NL)
			ff:close()
		end
	end
	local w = C.IO.open(C.DIR .. BS .. "native_drift.txt", "wb")
	if w then w:write(tostring(n), NL); w:close() end
	-- (0.8.17, #393: beule and Erik, "ages" apart from the first check after a load: the 9308 segments' TICK_EPOCH sets differed, the
	-- same count, and no dump said which.) Each segment's stamp, by the places of its two ends (ids may differ between games), sorted,
	-- in sdump_epochs_<slot>.txt: the two games' files compared line by line name the segments. MPFEVER_EPOCHDUMP=0: not written
	if os.getenv("MPFEVER_EPOCHDUMP") ~= "0" then pcall(SDUMP.epochs, slot, n) end
	log("drift diagnostic: check " .. tostring(n) .. " kept (sdump_drift_" .. tostring(slot) .. ".txt, the native module's rings asked for)")
end

-- (0.8.6, #150) the cargo waiting in each stock and the industries' production state, in the world part of the dump: #274's
-- drift began as ONE cargo item more on one game ("stocks" 22969/22970, then a cargo item removed by the engine's StockListSystem
-- on one game only), and the dumps of both games were alike, holding no stock. Each stock by its holder's kind and place (ids
-- may differ between games): "~stock <holder> s<stock> = <items>"; each industry: "~stocklist <file>@x,y = <hash of its stock
-- list component> <rule states>"; the cargo on board by line: "~onboard <line> = <items>". MPFEVER_SDUMPSTOCKS=0: not
function SDUMP.stocks(dump)
	if os.getenv("MPFEVER_SDUMPSTOCKS") == "0" then return end
	local CT = api.type.ComponentType
	local place = {}
	-- (the holders' places: a station's construction, an industry's construction, a town building's construction)
	pcall(function()
		for _, e in ipairs(R.entitiesWith("CONSTRUCTION")) do
			local c = api.engine.getComponent(e, CT.CONSTRUCTION)
			if c then
				local p = R.matPos(c.transf)
				local where = tostring(c.fileName):match("[^/]*$") .. "@" .. string.format("%.0f,%.0f", p.x or 0, p.y or 0)
				pcall(function() for _, ind in ipairs(c.industries) do place[ind] = "industry " .. where end end)
				pcall(function() for _, s in ipairs(c.stations) do place[s] = "station " .. where end end)
				pcall(function() for _, b in ipairs(c.townBuildings) do place[b] = "townbuilding " .. where end end)
			end
		end
	end)
	local function holder(e)
		if place[e] then return place[e] end
		local tb = api.engine.getComponent(e, CT.TOWN_BUILDING)
		if tb then
			local w = "?"
			pcall(function() local cc = api.engine.getComponent(tb.construction, CT.CONSTRUCTION); local m = R.matPos(cc.transf); w = string.format("%.0f,%.0f", m.x, m.y) end)
			return "townbuilding @" .. w
		end
		return "entity"
	end
	pcall(function()
		for k, list in pairs(api.engine.system.simEntityAtStockSystem.getStock2SimEntityMap() or {}) do
			local e, sid = nil, nil
			pcall(function() e, sid = k[1], k[2] end)
			if e == nil then pcall(function() e, sid = k.entity, k.stockId end) end
			dump[#dump + 1] = "~stock " .. (type(e) == "number" and holder(e) or "?") .. " s" .. tostring(sid) .. " = " .. tostring(#list)
		end
	end)
	pcall(function()
		for _, ind in ipairs(R.entitiesWith("INDUSTRY")) do
			local ic = api.engine.getComponent(ind, CT.INDUSTRY)
			local sle = (ic and type(ic.stockList) == "number" and ic.stockList >= 0) and ic.stockList or ind
			local sl = api.engine.getComponent(sle, CT.STOCK_LIST)
			if sl then
				-- ((0.8.10, #317) without the rules' whole application histories, see K.ruleDatasText: this dump took 4.5 to 6 s
				-- on BeunHaas34's game after two hours. MPFEVER_INDDIGESTFULL=1: whole, as before)
				local full = os.getenv("MPFEVER_INDDIGESTFULL") == "1"
				local okW, whole = true, nil
				if full then whole = C.dump(sl) else
					okW, whole = pcall(function() return C.dump(sl.stocks) .. "|" .. C.dump(sl.rules) .. "|" .. C.dump(sl.stockDatas) .. "|" .. K.ruleDatasText(sl) end)
					if not okW then whole = "ERR " .. tostring(whole):sub(1, 80) end
				end
				local rules = {}
				pcall(function()
					if full then
						for i = 1, #sl.ruleDatas do rules[#rules + 1] = C.dump(sl.ruleDatas[i]):gsub("%s+", " "):sub(1, 120) end
					else
						for i = 1, #sl.ruleDatas do
							local h = sl.ruleDatas[i].applyHistory
							rules[#rules + 1] = (#h .. " " .. (#h > 0 and C.dump(h[#h]) or "-")):gsub("%s+", " "):sub(1, 120)
						end
					end
				end)
				dump[#dump + 1] = "~stocklist " .. holder(ind) .. " = #" .. tostring(C.hashStr(0, whole)) .. " thrown " .. tostring(sl.thrownAwayCargo) .. " rules " .. table.concat(rules, " | ")
			end
		end
	end)
	pcall(function()
		for v, byCargo in pairs(api.engine.system.simEntityAtVehicleSystem.getVehicle2Cargo2SimEntitesMap() or {}) do
			local n = 0
			for _, list in pairs(byCargo) do n = n + #list end
			local ln = "-"
			pcall(function()
				local tv = api.engine.getComponent(v, CT.TRANSPORT_VEHICLE)
				local nm = tv and tv.line and tv.line >= 0 and api.engine.getComponent(tv.line, CT.NAME)
				ln = nm and tostring(nm.name) or "-"
			end)
			dump[#dump + 1] = "~onboard " .. ln .. " = " .. n
		end
	end)
end

local function extendedParts(parts, checkN)
	local dump = SDUMP.on and (not SDUMP.all or SDUMP.n < 40 or os.getenv("MPFEVER_SDUMP") == "all") and {}
	-- (0.7.5) the dump's cost, apart (K.dumpCost, in the "hash costs" lines): the dump is a diagnostic, the check holds the
	-- simulation for it
	local tDump = 0
	for name, res in pairs(GAME_SCRIPTS) do
		local ok, v = pcall(function()
			local e = api.engine.system.gameScriptSystem.getEntityForGameScript(res)
			if not e or e < 0 then return "absent" end
			local c = api.engine.getComponent(e, api.type.ComponentType.GAME_SCRIPT)
			if not c then return "absent" end
			if dump then local t0 = os.clock(); flatten(c.state, name, dump, 0); tDump = tDump + os.clock() - t0 end
			return tostring(valueHash(c.state, 0, name == "subventions" and os.getenv("MPFEVER_SUBNAMES") ~= "1"))
		end)
		if ok and v ~= "absent" then parts["script:" .. name] = v end
	end
	-- (0.7.5) the world's part of the dump (vehicles, lines, names, stations, constructions: a loop over every construction of
	-- the map) in one dump of three, the game scripts' states (the drifts seen most, "script:towns") in every one: the check
	-- held the simulation 0.15 to 0.3 s every 10 s on the user's server, a hitch the players felt. The dumps are not part of
	-- the check (each game writes its own files). MPFEVER_SDUMPWORLD=1: in every dump, as before
	-- ((0.7.5, later) one dump of six, once a minute: the dump's world part still cost 0.05 to 0.09 s on a big world)
	-- ((0.7.7) one check of six by the check's number, the same on every game: counted by each game's own dumps, the world
	-- parts fell at other moments on each game (a pause makes more dumps on one), t=42066200 on the player's and 42105800
	-- on the server, 2026-11-08 00:00: no two files to tell which vehicle moved otherwise first. MPFEVER_SDUMPWORLDN=0: each
	-- game's own count, as before)
	local worldTurn = SDUMP.n % 6 == 0
	if type(checkN) == "number" and os.getenv("MPFEVER_SDUMPWORLDN") ~= "0" then worldTurn = checkN % 6 == 0 end
	-- ((0.7.7) and at the check the launcher asks it for, the one after a difference (SDUMP.forceWorld, the same request on every
	-- game): 2026-11-08 02:40, the vehicles were alike at the dump of t=49442400 and apart at the check of 49452600, with no
	-- dump of the vehicles between. MPFEVER_SDUMPAFTER=0: not)
	local forced = SDUMP.forceWorld == true and os.getenv("MPFEVER_SDUMPAFTER") ~= "0"
	local world = dump and (SDUMP.all or worldTurn or forced or os.getenv("MPFEVER_SDUMPWORLD") == "1")
	local tWorld = os.clock()
	if dump and world then
		-- the vehicles too, by their line and where they are (their ids differ between games): the first vehicle that moved
		-- otherwise in two games' files shows where a drift of "vehicles" started
		-- ((0.7.7) with the hash of its whole state, the text the check hashes (the line showed its first 160 characters only:
		-- two games alike there may differ further on); the whole state in a dump the launcher asked for)
		pcall(function()
			for _, v in ipairs(R.entitiesWith("TRANSPORT_VEHICLE")) do
				local tv = api.engine.getComponent(v, api.type.ComponentType.TRANSPORT_VEHICLE)
				local mp = api.engine.getComponent(v, api.type.ComponentType.MOVE_PATH)
				local ln = ""
				pcall(function()
					local n = tv and tv.line and tv.line >= 0 and api.engine.getComponent(tv.line, api.type.ComponentType.NAME)
					ln = n and tostring(n.name) or "-"
				end)
				local whole = mp and C.dump(mp.dyn) or nil
				dump[#dump + 1] = "~vehicle " .. ln .. " = " .. (whole and ((forced and whole or whole:sub(1, 160)) .. " #" .. tostring(C.hashStr(0, whole))) or "depot")
			end
		end)
		-- the lines and the names (the parts "lines" and "names" of the checks)
		pcall(function()
			for _, l in ipairs(api.engine.system.lineSystem.getLines()) do dump[#dump + 1] = "~line = " .. tostring(R.lineText(l)) end
			for _, cname in ipairs({ "STATION_GROUP", "LINE", "TRANSPORT_VEHICLE" }) do
				for _, e in ipairs(R.entitiesWith(cname)) do dump[#dump + 1] = "~name " .. cname .. " = " .. R.nameOf(e) end
			end
		end)
		-- the stations with their construction and its place (an industry that grew in one game only shows here)
		pcall(function()
			for _, s in ipairs(R.entitiesWith("STATION")) do
				local con, f, p = nil, "-", nil
				pcall(function() con = api.engine.system.streetConnectorSystem.getConstructionEntityForStation(s) end)
				local cc = type(con) == "number" and con >= 0 and api.engine.getComponent(con, api.type.ComponentType.CONSTRUCTION)
				if cc then
					f = tostring(cc.fileName)
					pcall(function() local m = R.matPos(cc.transf); p = string.format("%.0f,%.0f", m.x, m.y) end)
				end
				local sg = nil
				pcall(function() sg = api.engine.system.stationGroupSystem.getStationGroup(s) end)
				dump[#dump + 1] = "~station " .. (type(sg) == "number" and sg >= 0 and R.nameOf(sg) or "-") .. " = " .. f .. "@" .. tostring(p)
			end
		end)
		-- the constructions (part "conParams" of the checks): how many of each kind, and every industry with its place, its
		-- modules (a farm's fields, a fishing ground's nets) and its production level: an industry rebuilt or spawned in one
		-- game only shows here
		pcall(function()
			local kinds = {}
			for _, e in ipairs(R.entitiesWith("CONSTRUCTION")) do
				local c = api.engine.getComponent(e, api.type.ComponentType.CONSTRUCTION)
				if c and not api.engine.getComponent(e, api.type.ComponentType.TOWN_BUILDING) then
					local f = tostring(c.fileName)
					kinds[f] = (kinds[f] or 0) + 1
					if f:find("/industries/", 1, true) then
						local mods, lvl = {}, "?"
						pcall(function() for k in pairs(c.params.modules) do mods[#mods + 1] = tostring(k) end end)
						table.sort(mods)
						pcall(function()
							for _, ind in ipairs(c.industries) do
								local ic = api.engine.getComponent(ind, api.type.ComponentType.INDUSTRY)
								if ic then lvl = tostring(ic.productionLevel) .. "/" .. tostring(ic.maxLevel) end
							end
						end)
						local p = R.matPos(c.transf)
						dump[#dump + 1] = string.format("~industry %s@%.0f,%.0f = modules {%s} level %s", f:match("[^/]*$"), p and p.x or 0, p and p.y or 0, table.concat(mods, ","), lvl)
					end
				end
			end
			for f, n in pairs(kinds) do dump[#dump + 1] = "~constructions " .. f .. " = " .. n end
		end)
		-- (0.8.6, #150: the stocks, see SDUMP.stocks)
		pcall(SDUMP.stocks, dump)
		-- ((0.7.13, #150/#166: no report had the persons, the dump's persons being a test switch, MPFEVER_SDUMP_PERSONS=1: the
		-- person that went otherwise first, before the towns' happiness and the fares, could not be told) the persons and the
		-- town buildings too in the dump the launcher asks for after a difference, on every game at the same check.
		-- MPFEVER_SDUMPPERSONSAFTER=0: not, as before)
		-- ((0.7.13, later) a lasting difference forces every check (the launcher asks for it after each check that differs): the
		-- persons only at the first forced check of a run, one forced after a check that was not, the same check on every game
		-- (the checks' numbers and the request are the host's, every game reloads at a resynchronisation): 3 to 12 dumps of every
		-- person in a row held every game's check 2 to 4 times longer. SDUMP.forcedN: the last forced check's number, a field,
		-- not a local of the main chunk. MPFEVER_SDUMPPERSONSAFTER=each: at every forced check, as before)
		local pAfter = forced and os.getenv("MPFEVER_SDUMPPERSONSAFTER") ~= "0"
		if forced and type(checkN) == "number" then
			if pAfter and SDUMP.forcedN == checkN - 1 and os.getenv("MPFEVER_SDUMPPERSONSAFTER") ~= "each" then pAfter = false end
			SDUMP.forcedN = checkN
		end
		-- (0.8.2, the drift diagnostic) the first forced check of a run, the same check on every game: kept apart from the ring
		-- (sdump_drift_<check>.txt, the last 3) and the native module asked for its rings (native_drift.txt, see InstallDriftDiag),
		-- so that a report made an hour later still holds the moment the games parted. MPFEVER_DRIFTKEEP=0: not
		SDUMP.driftN = (pAfter and type(checkN) == "number" and os.getenv("MPFEVER_DRIFTKEEP") ~= "0") and checkN or nil
		if SDUMP.persons or pAfter then
			pcall(function()
				local CT = api.type.ComponentType
				local function ids(list)
					local out = {}
					pcall(function() for i = 1, #list do out[#out + 1] = tostring(list[i]) end end)
					return table.concat(out, ",")
				end
				for _, p in ipairs(R.entitiesWith("SIM_PERSON")) do
					local sp = api.engine.getComponent(p, CT.SIM_PERSON)
					if sp then
						local st = "-"
						local v = api.engine.getComponent(p, CT.SIM_ENTITY_AT_VEHICLE)
						local t = not v and api.engine.getComponent(p, CT.SIM_ENTITY_AT_TERMINAL)
						local m = not v and not t and api.engine.getComponent(p, CT.SIM_ENTITY_MOVING)
						if v then
							st = string.format("vehicle %s line %s %s>%s", tostring(v.vehicle), tostring(v.line), tostring(v.lineStop0), tostring(v.lineStop1))
						elseif t then
							st = string.format("terminal line %s %s>%s since %.6g", tostring(t.line), tostring(t.lineStop0), tostring(t.lineStop1), t.arrivalTime or -1)
						elseif m then
							st = string.format("moving line %s %s>%s partial %s", tostring(m.line), tostring(m.lineStop0), tostring(m.lineStop1), tostring(m.partialPath))
						elseif api.engine.getComponent(p, CT.SIM_ENTITY_AT_BUILDING) then
							st = "building"
						elseif api.engine.getComponent(p, CT.SIM_ENTITY_IDLE) then
							st = "idle"
						end
						local tt = {}
						pcall(function() for i = 1, #sp.travelTimes do tt[#tt + 1] = string.format("%.6g", sp.travelTimes[i]) end end)
						dump[#dump + 1] = string.format("~person %d = happy %.6g at %s dest %s modes %s last %s times %s upd %s pick %s %s",
							p, sp.happiness or -1, tostring(sp.targetOrAtEntity), ids(sp.destinations), ids(sp.moveModes),
							tostring(sp.lastMoveMode), table.concat(tt, ","), tostring(sp.lastDestinationUpdate), tostring(sp.pickupTime), st)
					end
				end
				-- the town buildings with their capacities (the persons' destinations) and their place: a building numbered
				-- otherwise in the two games shows with the same place and time under two numbers
				for _, b in ipairs(R.entitiesWith("TOWN_BUILDING")) do
					local tb = api.engine.getComponent(b, CT.TOWN_BUILDING)
					if tb then
						local cap = tb.personCapacity and tb.personCapacity >= 0 and api.engine.getComponent(tb.personCapacity, CT.PERSON_CAPACITY)
						local where = "-"
						pcall(function()
							local cc = api.engine.getComponent(tb.construction, CT.CONSTRUCTION)
							local mp = R.matPos(cc.transf)
							where = string.format("%.1f,%.1f", mp.x, mp.y)
						end)
						dump[#dump + 1] = string.format("~townbuilding %d = cap %s type %s n %s level %s built %s con %s stock %s town %s @%s", b,
							tostring(tb.personCapacity), cap and tostring(cap.type) or "-", cap and tostring(cap.capacity) or "-", tostring(tb.level),
							tostring(tb.timeBuilt), tostring(tb.construction), tostring(tb.stockList), tostring(tb.town), where)
					end
				end
			end)
		end
	end
	if dump then
		SDUMP.n = SDUMP.n + 1
		table.sort(dump)
		pcall(function()
			local name = SDUMP.all and ("sdump_" .. string.format("%012d", gameTime()) .. ".txt") or ("sdump_ring_" .. (SDUMP.n % 12) .. ".txt")
			local f = C.IO.open(C.DIR .. BS .. name, "wb")
			f:write("t = " .. tostring(gameTime()), NL, table.concat(dump, NL), NL)
			f:close()
		end)
		if SDUMP.driftN then
			pcall(SDUMP.keepDrift, SDUMP.driftN, dump)
			SDUMP.driftN = nil
		end
		-- (0.9.7, #150 research; tests: MPFEVER_RINGDUMPAT=<check>[,<check>...]) the native module's rings asked for at these checks
		-- without any drift, on every game at the same check: two games in sync compared over the same steps (which commands each
		-- one applied, kinds 17/27/52 of #454), with tools/drift_diff.py. Nothing without the variable
		local ringAt = os.getenv("MPFEVER_RINGDUMPAT")
		if ringAt and type(checkN) == "number" and ("," .. ringAt .. ","):find("," .. tostring(checkN) .. ",", 1, true) then
			local w = C.IO.open(C.DIR .. BS .. "native_drift.txt", "wb")
			if w then w:write(tostring(checkN), NL); w:close() end
			log("drift diagnostic: the native module's rings asked for at check " .. tostring(checkN) .. " (MPFEVER_RINGDUMPAT, no drift)")
		end
		K.dumpCost = tDump + os.clock() - tWorld
	end
	-- cargo waiting in buildings (industries, warehouses, stations)
	-- ((0.7.5) their costs apart, K.extCost: "x.stocks" / "x.onboard" in the "hash costs" lines)
	local tS = os.clock()
	pcall(function()
		local counts = {}
		for _, list in pairs(api.engine.system.simEntityAtStockSystem.getStock2SimEntityMap() or {}) do counts[#counts + 1] = #list end
		parts.stocks = countsHash(counts)
	end)
	local tO = os.clock()
	-- cargo and passengers on board of vehicles
	pcall(function()
		local counts = {}
		for _, byCargo in pairs(api.engine.system.simEntityAtVehicleSystem.getVehicle2Cargo2SimEntitesMap() or {}) do
			local n = 0
			for _, list in pairs(byCargo) do n = n + #list end
			counts[#counts + 1] = n
		end
		parts.onboard = countsHash(counts)
	end)
	K.extCost = { stocks = tO - tS, onboard = os.clock() - tO }
	pcall(function()
		local gt = api.engine.getComponent(api.engine.util.getWorld(), api.type.ComponentType.GAME_TIME)
		parts.timeOfDay = gt.timeOfDaySec
	end)
end

-- Refunds: the engine gives back what a player has just built when that player demolishes it (the tool's refundable
-- entities, api.gui.construction), on the builder's game only: a replay pays the full removal (a heliport: -2 190 453 on the
-- builder's game, +36 162 on the host's). What a native build cost its builder (the proposal data's costs) is shipped with
-- it; each replaying game adds up what its replay of it cost (every proposal applied for it at its time) and, at its next
-- update, books the difference on the builder's company: every game charged what the builder's game charged. Until the
-- booking is applied the amount counts as booked in the checks (REFUND.pending): the builder's game has it already.
-- (The builder's game pays nothing for a removal that refunds nothing, its replays pay 3 000 to 450 000: booked too. Not
-- booking them, as tried after issue #50, put the money of the shared company apart at once.)
-- MPFEVER_NOREFUND=1 turns it off (on every game).
-- (one table: the main chunk is close to Lua's 200 locals)
local REFUND = { pending = {}, on = os.getenv("MPFEVER_NOREFUND") ~= "1" }
-- (0.6.7) A mod that makes building free (the game's own "No costs", urbangames_no_costs): nothing is charged on any game,
-- but the proposal data still say what the build would cost, and the differences booked moved the money at every build of the
-- session of 2026-11-01 (corrected by the host at each check, never right). The savegame's mods are in host_mods.txt (the
-- host's menu) or session_mods.txt (written by MPFever.exe on the other games): with such a mod nothing is booked.
-- MPFEVER_NOCOSTREFUND=1: booked as before
REFUND.NOCOST = { "no_costs", "nocosts", "no_cost", "free_build" }
function REFUND.noCostMod(text)
	if os.getenv("MPFEVER_NOCOSTREFUND") == "1" or type(text) ~= "string" then return nil end
	for entry in (text .. ";;"):gmatch("(.-);;") do
		local id = (entry:match("^%s*([^|]+)") or ""):lower()
		for _, k in ipairs(REFUND.NOCOST) do if id:find(k, 1, true) then return id end end
	end
	return nil
end
function REFUND.freeBuilds()
	if REFUND.free == nil then
		REFUND.free = false
		for _, name in ipairs({ "host_mods.txt", "session_mods.txt" }) do
			local f = C.IO and C.DIR and C.IO.open(C.DIR .. BS .. name, "rb")
			if f then
				local id = REFUND.noCostMod(f:read("*a"))
				f:close()
				if id then REFUND.free = id; log("refund: the mod " .. id .. " makes building free: no difference booked"); break end
			end
		end
	end
	return REFUND.free ~= false
end
function REFUND.costOf(param)
	local c = nil
	pcall(function() c = tonumber(param[2].costs) end)
	return c
end

function REFUND.key(reg, co)
	if reg and reg.mode == "separate" then return "b" .. tostring(co) end
	return "balance"
end

-- what is booked for a refund and not applied yet, by REFUND.key (see authValues and the money part of the checks)
function REFUND.pendingOf(key)
	local sum = 0
	for _, p in ipairs(REFUND.pending or {}) do if p.key == key then sum = sum + p.amount end end
	return sum
end

-- (0.6.12) The differences recorded and not booked yet (st.rcost: the replays of a pause are booked at the first step after
-- it), counted as booked in the checks and the host's money corrections too: the paused checkpoints corrected a replaying game
-- by the difference, and the booking after the pause added it again (the user's session of 2026-11-03 20:37: -336 456 on the
-- client, the sum of the eight differences booked at 20:36:20). REFUND.list: this state's copy of st.rcost (the simulation's
-- own, the interface's from the state it reads). MPFEVER_REFUNDCHECK=0: not counted, 8 records kept, as before.
REFUND.CHECKED = os.getenv("MPFEVER_REFUNDCHECK") ~= "0"
function REFUND.unbooked(key)
	if not REFUND.CHECKED or type(REFUND.list) ~= "table" or #REFUND.list == 0 or REFUND.freeBuilds() then return 0 end
	local sum = 0
	for _, rc in ipairs(REFUND.list) do
		if (rc.n or 0) > 0 and type(rc.cost) == "number" and (key == "balance" or key == "b" .. tostring(rc.co)) then
			-- ((0.7.17) what was booked during the pause already is counted by REFUND.pending, then by the balance)
			sum = sum + math.floor((rc.got or 0) - rc.cost + 0.5) - (rc.booked or 0)
		end
	end
	return sum
end
function REFUND.heldOf(key) return REFUND.pendingOf(key) + REFUND.unbooked(key) end

function REFUND.book(st, now)
	-- (a booking whose answer never came is not counted for ever)
	if #REFUND.pending > 0 then
		local live = {}
		for _, p in ipairs(REFUND.pending) do
			if p.till >= now then live[#live + 1] = p elseif not p.quiet then log("refund booking of " .. p.amount .. " (" .. p.key .. ") not answered by the engine within two steps: no longer counted") end
		end
		REFUND.pending = live
	end
	if not st.rcost or #st.rcost == 0 then return false end
	if REFUND.freeBuilds() then st.rcost = nil; return true end
	local keep = {}
	-- (0.7.17, #191: liber's street replayed in a pause, 19:21:48, cost 143 180 for him and 14 365 less here; the difference was
	-- booked only at the first step after the pause, 19:36:02. Meanwhile the two games' money differed by 157 545, and the host's
	-- vehicle bought in that pause (pc:153, 19:36:00) passed on the host and was refused on liber's game for lack of money: the next
	-- action named a vehicle liber did not have, a resync. A replay's difference is now booked while its game time stands, one
	-- update of the simulation after its last proposal, and again for what a later proposal of it adds (rc.booked: what is
	-- booked). MPFEVER_REFUNDPAUSE=0: at the first step after it, as before)
	local pauseBook = os.getenv("MPFEVER_REFUNDPAUSE") ~= "0"
	-- (0.8.1, REGRESSION of 0.7.17: this function is written above "local SIM", so SIM here was the global, nil: "attempt to
	-- index global 'SIM'" at each replay's own step aborted the whole simApplyDue of that step on that game, #200/#201/#208.
	-- The simulation's tick comes through REFUND.sim, set once SIM exists)
	local tick = (REFUND.sim and REFUND.sim.ctTick) or 0
	for _, rc in ipairs(st.rcost) do
		local due = nil
		if pauseBook and rc.at >= now and (rc.n or 0) > 0 and type(rc.cost) == "number" and tick - (rc.tick or tick) >= 1 then
			due = math.floor((rc.got or 0) - rc.cost + 0.5) - (rc.booked or 0)
			if due == 0 then due = nil end
		end
		-- (0.7.3: a copy shipped at the click waits for its builder's cost, 50 steps at most, see replay_cost_set)
		if (rc.at >= now and not due) or (rc.late and rc.cost == nil and now - rc.at <= 50 * STEP) then
			keep[#keep + 1] = rc
		elseif (rc.n or 0) > 0 and type(rc.cost) == "number" then
			local d = math.floor((rc.got or 0) - rc.cost + 0.5) - (rc.booked or 0)
			-- (in the pause: booked now, kept for what its other proposals may add)
			if rc.at >= now then keep[#keep + 1] = rc; rc.booked = (rc.booked or 0) + d end
			if d ~= 0 then
				local ent = nil
				if st.co and st.co.mode == "separate" then ent = rc.co and CO.entityOf(st.co, rc.co) or nil else ent = api.engine.util.getPlayer() end
				if ent then
					local entry = api.type.JournalEntry.new()
					entry.amount = d
					entry.time = -1
					-- (in the finance window's line of the build, as the builder's game booked it: roads, tracks, infrastructure,
					-- bulldozer; before 0.5.0 under « Other »: the players saw other expenses than the builder. MPFEVER_REFUNDOTHER=1:
					-- as before)
					local sub = rc.kind and os.getenv("MPFEVER_REFUNDOTHER") ~= "1" and api.type.JournalEntry.Construction[rc.kind] or nil
					if sub then
						entry.category.type = api.type.JournalEntry.Type.CONSTRUCTION
						entry.category.construction = sub
					else
						entry.category.type = api.type.JournalEntry.Type.OTHER
					end
					-- (applied with the next iteration's commands; counted until its answer, at most two steps)
					local p = { key = REFUND.key(st.co, rc.co), amount = d, till = now + 2 * STEP }
					REFUND.pending[#REFUND.pending + 1] = p
					local cmd = api.cmd.makeJournalBookAssetCmd(ent, entry, api.type.Vec3f.new(0, 0, 0))
					local okcb = pcall(api.cmd.sendCommand, cmd, function()
						for i, q in ipairs(REFUND.pending or {}) do if q == p then table.remove(REFUND.pending, i); break end end
					end)
					-- (the simulation's states take no callback: applied with the next iteration all the same, counted until then,
					-- without the "not answered" note)
					if not okcb then api.cmd.sendCommand(cmd); p.quiet = true end
					-- (0.7.11, #147: the simulation's booking is applied with the next step's commands; counted two steps, a check
					-- one step later counted it on top of the balance that had it already, the host's value was off by the refund
					-- and every other game was "corrected" by it, then back at the next check (keviK 2026-11-07: -252676, +252676).
					-- Counted during this update only. MPFEVER_REFUNDSTEP=0: two steps, as before)
					if p.quiet and os.getenv("MPFEVER_REFUNDSTEP") ~= "0" then p.till = now end
					log("refund: build " .. tostring(rc.uid) .. " cost its builder " .. rc.cost .. ", its replay here " .. rc.got .. " (" .. rc.n
						.. " proposal(s)): " .. d .. " booked on company " .. tostring(rc.co or "-") .. " as " .. (sub and ("construction " .. rc.kind) or "other") .. " at t=" .. now)
				else
					log("refund: build " .. tostring(rc.uid) .. ": company " .. tostring(rc.co) .. " unknown here, difference " .. d .. " not booked")
				end
			end
		elseif (rc.n or 0) == 0 then
			log("refund: build " .. tostring(rc.uid) .. " (cost " .. tostring(rc.cost) .. " for its builder) was not applied here: nothing booked")
		elseif rc.cost == nil then
			-- (0.8.17, #398: said, it went without a word)
			log("refund: build " .. tostring(rc.uid) .. ": its builder's cost never came (50 steps): its replay here (" .. tostring(rc.got) .. ") not compared, nothing booked")
		end
	end
	st.rcost = #keep > 0 and keep or nil
	return true
end

-- values the host imposes on the other games (corrected at every checkpoint)
local function authValues(reg)
	if reg and reg.mode == "separate" then
		-- one balance and one loan per company (flat numbers: the launcher forwards the host's top-level numbers)
		local t = {}
		for _, c in ipairs(reg.list) do
			local okc, acc = pcall(function() return api.engine.getComponent(c.ent, api.type.ComponentType.ACCOUNT) end)
			if okc and acc then t["b" .. c.id] = acc.balance + REFUND.heldOf("b" .. c.id); t["l" .. c.id] = acc.loan end
		end
		return t
	end
	local acc = api.engine.getComponent(api.engine.util.getPlayer(), api.type.ComponentType.ACCOUNT)
	return { balance = acc.balance + REFUND.heldOf("balance"), loan = acc.loan }
end

-- a client brings its money to the host's value at checkpoint n: the difference measured at the same game time
local function correctMoney(own, host, n, sendCommand, reg)
	if reg and reg.mode == "separate" then
		if not own then return end
		for _, c in ipairs(reg.list) do
			local hb, ob = host["b" .. c.id], own["b" .. c.id]
			if c.ent and type(hb) == "number" and type(ob) == "number" and hb ~= ob then
				local entry = api.type.JournalEntry.new()
				entry.amount = math.floor(hb - ob + 0.5)
				entry.time = -1
				entry.category.type = api.type.JournalEntry.Type.OTHER
				sendCommand(api.cmd.makeJournalBookAssetCmd(c.ent, entry))
				log("host authority: money of company " .. c.id .. " corrected by " .. entry.amount .. " (checkpoint " .. tostring(n) .. ")")
			end
		end
		return
	end
	if not own or type(host.balance) ~= "number" or type(own.balance) ~= "number" then return end
	local delta = host.balance - own.balance
	if delta == 0 then return end
	local entry = api.type.JournalEntry.new()
	entry.amount = math.floor(delta + 0.5)
	entry.time = -1
	entry.category.type = api.type.JournalEntry.Type.OTHER
	sendCommand(api.cmd.makeJournalBookAssetCmd(api.engine.util.getPlayer(), entry))
	log("host authority: money corrected by " .. entry.amount .. " (checkpoint " .. tostring(n) .. ")")
end

-- The host's game sends its names to the games of the other languages (issue #97, see R.nameChanges and H.namesync)
function K.nameSyncOn() return C.ROLE == "host" and os.getenv("MPFEVER_NAMESYNC") ~= "0" end

-- The terrain edits applied, for the checks: a note per edit (its time and the checksum of its cells) reaches the simulation when
-- the interface sends it, a little after the edit's time and not at the same moment on every game. A check at time T counts the
-- edits older than T by more than a note can take to arrive (they are then known everywhere), folded into st.terrainSig.
K.TERRAIN_SIG_LAG = 150 * STEP
local function terrainSigAt(st, now)
	local sig, keep = st.terrainSig or 0, {}
	for _, n in ipairs(st.terrainNotes or {}) do
		if n.at <= now - K.TERRAIN_SIG_LAG then sig = (sig + n.v) % 4294967296 else keep[#keep + 1] = n end
	end
	st.terrainSig, st.terrainNotes = sig, keep
	return sig
end

local hashShown = false
K.hashCostsShown = 0
-- (0.8.3) The native module's digest of the 50 simulation steps up to the check's step less 20, rounded down to 10 (every game has
-- made those, see StepsWindow in mpfever_native.cpp): "stepsDigest", a diagnostic part of the checks (never a reason to reload).
-- The launcher asks every game for its drift rings at the first check where it differs, so they still hold the step where the
-- games parted. "off": no native module or MPFEVER_STEPSDIGEST=0; "absent": that step not in its file (or not 50 steps in a row
-- since the load yet). K.stepsDigestAt(at, text): text is native_steps.txt's content (read here when nil)
K.stepsDigestAt = function(at, text)
	if os.getenv("MPFEVER_STEPSDIGEST") == "0" or type(at) ~= "number" then return "off" end
	if text == nil then
		local f = C.IO and C.IO.open(C.DIR .. C.BS .. "native_steps.txt", "rb")
		if not f then return "off" end
		text = f:read("*a") or ""
		f:close()
	end
	local step = math.floor(at / STEP) - 20
	step = step - step % 10
	-- (0.8.8) Not a step from before this game was loaded. The native module's file still held the lines of the game before until
	-- the first step after the load, and a resynchronisation's games stand still for seconds after their load: the first check
	-- read the hash of a step of the drift just repaired, every game dumped its rings for nothing, and the report's first drift
	-- was that false alarm (the session of 2026-11-14: check 420, 1380440891 here and 3824206710 there, 12 s after the load).
	-- This script's state is made anew at every load: the first check's time is at or after the load, and a window is taken only
	-- when its 50 steps come after it. MPFEVER_STEPSFLOOR=0: as before
	if os.getenv("MPFEVER_STEPSFLOOR") ~= "0" then
		K.stepsFloor = K.stepsFloor or math.floor(at / STEP)
		if step - 50 < K.stepsFloor then return "absent" end
	end
	for s, h in tostring(text):gmatch("(%d+) (%d+)") do
		if tonumber(s) == step then return (h ~= "0") and h or "absent" end
	end
	return "absent"
end

-- (0.8.6, #150) "industriesDigest", a diagnostic part of the checks (never a reason to reload): the production state of every
-- industry (its stock list's rules' and stocks' runtime data, the cargo it threw away), an order-free sum over the industries.
-- #274's drift began as one cargo item more on one game and showed in "stocks" and "vehicles" only later: this tells at which
-- check the industries went apart first (then the dumps' "~stocklist" lines tell which one). MPFEVER_INDDIGEST=0: not measured
-- (0.8.10, #317) A stock list's rules' runtime data, bounded: each rule's application history keeps every application of the
-- rule since the industry was founded (it grows with the game's time and is saved with the game), and the whole of it was read
-- and turned into text at every check, every industry: BeunHaas34's checks grew from 0.01 s to 2 to 8.7 s in two hours of play
-- (2026-11-14, a small map), stayed so after a resynchronisation (the same save) and went back to 0.13 s with a new game only.
-- Now: each rule's history length, its last decay factor and its last K.RULE_TAIL applications (a drift shows in the newest
-- ones first). MPFEVER_INDDIGESTFULL=1: the whole history, as before
K.RULE_TAIL = 4
K.ruleDatasText = function(sl)
	if os.getenv("MPFEVER_INDDIGESTFULL") == "1" then return C.dump(sl.ruleDatas) end
	local t = {}
	local rds = sl.ruleDatas
	for i = 1, #rds do
		local rd = rds[i]
		local h = rd.applyHistory
		local n = #h
		local s = { tostring(n), string.format("%.9g", rd.lastApplyDecayFactor or 0) }
		for k = math.max(1, n - K.RULE_TAIL + 1), n do s[#s + 1] = C.dump(h[k]) end
		t[#t + 1] = table.concat(s, ";")
	end
	return table.concat(t, "|")
end
K.industriesDigest = function()
	if os.getenv("MPFEVER_INDDIGEST") == "0" then return nil end
	local n, sum = 0, 0
	-- (MPFEVER_INDPROBE=1, diagnostic: what the digest reads and costs, logged)
	local probe = os.getenv("MPFEVER_INDPROBE") == "1" and { get = 0, rules = 0, len = 0, hist = 0 } or nil
	for _, ind in ipairs(R.entitiesWith("INDUSTRY")) do
		-- (the stock list is the entity the industry names, as the game's industries script reads it: industry.stockList)
		local t0 = probe and os.clock()
		local ic = api.engine.getComponent(ind, api.type.ComponentType.INDUSTRY)
		local sle = (ic and type(ic.stockList) == "number" and ic.stockList >= 0) and ic.stockList or ind
		local sl = api.engine.getComponent(sle, api.type.ComponentType.STOCK_LIST)
		if probe then probe.get = probe.get + os.clock() - t0 end
		if sl then
			local t = {}
			pcall(function() t[#t + 1] = tostring(ic and ic.level) .. "/" .. string.format("%.9g", ic and ic.upgradeProgress or 0) .. "/" .. tostring(ic and ic.closureTimeStamp) end)
			local t1 = probe and os.clock()
			pcall(function() t[#t + 1] = K.ruleDatasText(sl) end)
			if probe then
				probe.rules = probe.rules + os.clock() - t1
				probe.len = probe.len + #(t[#t] or "")
				pcall(function() for i = 1, #sl.ruleDatas do probe.hist = math.max(probe.hist, #sl.ruleDatas[i].applyHistory) end end)
			end
			pcall(function() t[#t + 1] = C.dump(sl.stockDatas) end)
			pcall(function() t[#t + 1] = tostring(sl.thrownAwayCargo) end)
			sum = (sum + C.hashStr(0, table.concat(t, "|"))) % 4294967296
			n = n + 1
		end
	end
	if probe then
		log(string.format("industries digest probe: %d industries, components %.3f s, rules' text %.3f s (%d characters), longest history %d%s",
			n, probe.get, probe.rules, probe.len, probe.hist, os.getenv("MPFEVER_INDDIGESTFULL") == "1" and " (whole histories)" or ""))
	end
	return n .. "/" .. sum
end
local function simHash(terrainSig, reg, n, buildIds, at)
	local tStart = os.clock()
	-- the expensive parts take turns (issue #32: the whole check held the simulation step about 0.3 s every 10 s): every
	-- checkpoint hashes the cheap parts and one group, chosen by the checkpoint's number, the same on every game. The
	-- launcher keeps a difference per part until that part is checked again. (Not in the autotests, nor without a number:
	-- the determinism run; MPFEVER_HASHROT=0 / 1 forces it off / on.)
	local rot = os.getenv("MPFEVER_HASHROT")
	R.hashSkip = nil
	-- (0.7.5) the two heaviest parts in halves ("conParams" and "conParams2", "edges" and "edges2", R.hashHalves: see
	-- mpfever_refs), each half its own turn: a check held the simulation 0.27 to 0.38 s on a big world (Test Lag Rp, 5 874
	-- constructions, two games on one PC, 2026-11-07), "conParams" alone 0.17 to 0.29 s. Each part is checked every 50 s
	-- instead of 30. MPFEVER_HASHHALVES=0 (on every game): whole, as before
	R.hashHalves = os.getenv("MPFEVER_HASHHALVES") ~= "0" and os.getenv("MPFEVER_HASHGROUPS") ~= "0"
	if n and (rot == "1" or (rot ~= "0" and not os.getenv("MPFEVER_SAVE"))) then
		-- (0.6.8: the segments alone, their ages with the constructions and the nodes: the heaviest check of a big world held
		-- the simulation 0.26 s, a hitch every 30 s. MPFEVER_HASHGROUPS=0: the groups of before)
		-- ((0.8.17, #405) seven turns: Flubi's host held the simulation 0.17 to 0.24 s at most checks, "constructions",
		-- "nodeConfigs" and "ages" together 0.16 s of them; each one its own turn now (each part every 70 s instead of 50; the
		-- persons' digest still meets every eighth, 7 being prime to 8). MPFEVER_HASHGROUPS7=0: the five turns of 0.7.5)
		local seven = R.hashHalves and os.getenv("MPFEVER_HASHGROUPS7") ~= "0"
		local groups = os.getenv("MPFEVER_HASHGROUPS") == "0" and { { "conParams" }, { "edges", "ages" }, { "constructions", "nodeConfigs" } }
			or seven and { { "conParams" }, { "edges" }, { "constructions" }, { "nodeConfigs" }, { "conParams2" }, { "edges2", "owners" }, { "ages" } }
			or R.hashHalves and { { "conParams" }, { "edges" }, { "constructions", "nodeConfigs", "ages" }, { "conParams2" }, { "edges2", "owners" } }
			or { { "conParams" }, { "edges" }, { "constructions", "nodeConfigs", "ages" } }
		-- ((0.7.13) the persons' digest takes its turn too, with the last group (with "edges2" and "owners", or the constructions
		-- and the nodes): it lists every person again and reads up to five components of each of its eighth, 0.03 to 0.05 s of
		-- every check on a world of 37 000 persons, as "owners" before it. Its checks (n % #groups, 5 or 3, both prime to 8) still
		-- meet every eighth (n % 8), each within 8 of its turns. MPFEVER_PERSONDIGEST=each: at every check, as before)
		if os.getenv("MPFEVER_PERSONDIGEST") ~= "each" then local g = groups[#groups]; g[#g + 1] = "personsDigest" end
		local keep = groups[(n % #groups) + 1]
		R.hashSkip = {}
		for _, g in ipairs(groups) do for _, p in ipairs(g) do R.hashSkip[p] = true end end
		for _, p in ipairs(keep) do R.hashSkip[p] = nil end
	end
	-- ((0.7.13) the check's number, for the persons' digest: which eighth of the persons it reads, see R.personsDigest)
	R.hashCheckN = n
	local parts = R.contentHash(C.hashStr, C.dump)
	R.hashCheckN = nil
	if R.namesDumpOut then
		local nd = R.namesDumpOut
		R.namesDumpOut = nil
		pcall(C.appendFile, C.DIR .. BS .. "names_dump.txt", "== n=" .. tostring(n) .. " t=" .. tostring(at) .. NL .. table.concat(nd, NL) .. NL)
	end
	-- (the builds of 50 steps ago and before: every game has checked those, a few steps after the build, but not at the same
	-- step - the checks follow the script's update calls)
	local bn, bs = 0, 0
	if type(buildIds) == "table" then
		bn, bs = tonumber(buildIds.n0) or 0, tonumber(buildIds.s0) or 0
		local upto = (tonumber(at) or 0) - 50 * STEP
		for _, e in ipairs(type(buildIds.list) == "table" and buildIds.list or {}) do
			if (tonumber(e.at) or 0) <= upto then bn = bn + 1; bs = (bs + (tonumber(e.h) or 0)) % 4294967296 end
		end
	end
	parts.buildIds = bn .. "/" .. bs
	-- (0.8.10, #317) the diagnostic parts timed too ("y.*" in the "hash costs" lines): a player's checks grew to seconds with
	-- most of their time in no part listed
	local tY = os.clock()
	local yCost = { contentHash = tY - tStart }
	pcall(function() parts.stepsDigest = K.stepsDigestAt(tonumber(at)) end)
	yCost.stepsDigest = os.clock() - tY
	tY = os.clock()
	pcall(function() parts.industriesDigest = K.industriesDigest() end)
	yCost.industriesDigest = os.clock() - tY
	-- ((0.7.5) with the halves, "owners" takes its turn too, with "edges2": it reads every road, construction and vehicle
	-- again, 0.03 to 0.07 s of every check)
	local skipOwners = R.hashSkip and R.hashSkip.owners
	R.hashSkip = nil
	-- diagnostic (MPFEVER_VDUMP set): every vehicle and every company's money at each checkpoint, to diff two games
	if os.getenv("MPFEVER_VDUMP") then
		pcall(function()
			local t = { "== t=" .. tostring(gameTime()) }
			for _, e in ipairs(R.entitiesWith("TRANSPORT_VEHICLE")) do
				local tv = api.engine.getComponent(e, api.type.ComponentType.TRANSPORT_VEHICLE)
				local mp = api.engine.getComponent(e, api.type.ComponentType.MOVE_PATH)
				local po = api.engine.getComponent(e, api.type.ComponentType.PLAYER_OWNED)
				local nm = api.engine.getComponent(e, api.type.ComponentType.NAME)
				t[#t + 1] = string.format("%s owner=%s line=%s stop=%s state=%s | %s", nm and tostring(nm.name) or tostring(e), po and tostring(po.player) or "-",
					tostring(tv and tv.line), tostring(tv and tv.stopIndex), tostring(tv and tv.state), mp and C.dump(mp.dyn) or "depot")
			end
			pcall(function()
				for _, c in ipairs(reg and reg.list or {}) do
					local acc = api.engine.getComponent(c.ent, api.type.ComponentType.ACCOUNT)
					t[#t + 1] = "account " .. tostring(c.id) .. " " .. tostring(acc and acc.balance)
				end
			end)
			C.appendFile(C.DIR .. BS .. "vdump.txt", table.concat(t, NL) .. NL)
		end)
	end
	local costs = {}
	for k, v in pairs(R.partCost or {}) do costs[k] = v end
	for k, v in pairs(yCost) do costs["y." .. k] = v end
	local tMark = os.clock()
	if reg and reg.mode == "separate" then
		parts.companies = CO.signature(reg)
		-- who owns what: roads, constructions and vehicles counted per company (0 = nobody's)
		if not skipOwners then pcall(function()
			local cnt = {}
			-- ((0.7.5) the engine's function through pcall directly, no new closure for each road, construction and vehicle)
			local getC, ctPO = api.engine.getComponent, api.type.ComponentType.PLAYER_OWNED
			local function tally(kind, list)
				for _, e in ipairs(list) do
					local okc, po = pcall(getC, e, ctPO)
					local id = (okc and po) and (CO.idOfEntity(reg, po.player) or -1) or 0
					cnt[kind .. id] = (cnt[kind .. id] or 0) + 1
				end
			end
			tally("e", R.allEdges())
			tally("c", R.withoutAssets(R.entitiesWith("CONSTRUCTION")))
			tally("v", R.entitiesWith("TRANSPORT_VEHICLE"))
			local keys = {}
			for k, v in pairs(cnt) do keys[#keys + 1] = k .. "=" .. v end
			table.sort(keys)
			parts.owners = table.concat(keys, " ")
		end) end
		-- the loans of the companies other than the savegame's (the savegame company's are in script:loan)
		pcall(function()
			local t = {}
			for _, c in ipairs(reg.list) do
				local lt = reg.loan and reg.loan[c.id]
				if lt then
					local sum = 0
					for _, l in ipairs(lt.obtainedLoans or {}) do sum = sum + (l.amount or 0) * 7 + (l.timesPaid or 0) end
					t[#t + 1] = c.id .. ":" .. #(lt.obtainedLoans or {}) .. "/" .. tostring(lt.freeId) .. "/" .. sum
				end
			end
			parts.loans = table.concat(t, " ")
		end)
	end
	costs.companyParts = os.clock() - tMark
	-- the terrain edits applied so far (the sum of their cells' checksums, kept in the simulation state)
	parts.terrain = tostring(terrainSig or 0)
	tMark = os.clock()
	local okx, errx = pcall(extendedParts, parts, n)
	if not okx then parts.extended = "ERR " .. tostring(errx):sub(1, 80) end
	costs.extended = os.clock() - tMark
	if K.dumpCost then costs.dump = K.dumpCost; K.dumpCost = nil end
	if K.extCost then for k, v in pairs(K.extCost) do costs["x." .. k] = v end; K.extCost = nil end
	-- (diagnostic, MPFEVER_HASHPROF=1: one check in four also times the steps of the heaviest parts, after the check's own costs)
	if os.getenv("MPFEVER_HASHPROF") == "1" and n and n % 4 == 0 then
		local okp, pr = pcall(R.hashProfile, C.hashStr)
		log("hash profile: " .. tostring(pr))
	end
	-- (0.6.8: and later a check that held the simulation more than 0.12 s, one in 20 of them: which part weighs, on a big world)
	K.hashHeavy = (K.hashHeavy or 0) + ((os.clock() - tStart > 0.12) and 1 or 0)
	-- (MPFEVER_HASHCOSTLOG=1, measures: every check's line)
	if K.hashCostsShown < 3 or (os.clock() - tStart > 0.12 and K.hashHeavy % 20 == 1) or os.getenv("MPFEVER_HASHCOSTLOG") == "1" then
		K.hashCostsShown = K.hashCostsShown + 1
		local t = {}
		for k, v in pairs(costs) do t[#t + 1] = string.format("%s=%.3f", k, v) end
		table.sort(t)
		log(string.format("hash costs (%.3f s): ", os.clock() - tStart) .. table.concat(t, " "))
	end
	if not hashShown then
		hashShown = true
		local t = {}
		for k, v in pairs(parts) do t[#t + 1] = k .. "=" .. tostring(v) end
		table.sort(t)
		log("hash parts: " .. table.concat(t, " ; "))
		for k, v in pairs(R.loopErrors) do log("cannot list " .. k .. ": " .. v) end
	end
	local ok, t = pcall(gameTime)
	parts.time = ok and t or "?"
	if R.ncDump then
		pcall(function()
			table.sort(R.ncDump)
			local f = C.IO.open(C.DIR .. BS .. "nc_" .. string.format("%012d", t) .. ".txt", "wb")
			f:write(table.concat(R.ncDump, NL), NL)
			f:close()
		end)
		R.ncDump = nil
	end
	local okm, money = pcall(function()
		if reg and reg.mode == "separate" then
			local t = {}
			for _, c in ipairs(reg.list) do
				local acc = api.engine.getComponent(c.ent, api.type.ComponentType.ACCOUNT)
				t[#t + 1] = c.id .. ":" .. (acc.balance + REFUND.heldOf("b" .. c.id)) .. "/" .. acc.loan
			end
			return table.concat(t, "|")
		end
		local acc = api.engine.getComponent(api.engine.util.getPlayer(), api.type.ComponentType.ACCOUNT)
		return (acc.balance + REFUND.heldOf("balance")) .. "/" .. acc.loan
	end)
	parts.money = okm and money or "?"
	if reg and reg.mode == "separate" then log("companies check at t=" .. tostring(parts.time) .. ": owners {" .. tostring(parts.owners) .. "} money " .. tostring(parts.money)) end
	-- debugging (MPFEVER_CONDUMP=1): every construction at each checkpoint, to find the first action that differs
	if os.getenv("MPFEVER_CONDUMP") then
		pcall(function()
			local lines = {}
			for _, e in ipairs(R.entitiesWith("CONSTRUCTION")) do
				local c = api.engine.getComponent(e, api.type.ComponentType.CONSTRUCTION)
				local pp = c and c.transf and R.matPos(c.transf)
				if pp then lines[#lines + 1] = string.format("%s %.1f,%.1f #%d", tostring(c.fileName):match("[^/]+$"), pp.x, pp.y, e) end
			end
			table.sort(lines)
			local f = C.IO.open(C.DIR .. BS .. "con_" .. tostring(parts.time) .. ".txt", "wb")
			if f then f:write(table.concat(lines, NL) .. NL); f:close() end
		end)
	end
	return parts
end

-- deterministic order of actions applied at the same time
local function before(x, y)
	if x.at ~= y.at then return x.at < y.at end
	if (x.origin or "") ~= (y.origin or "") then return (x.origin or "") < (y.origin or "") end
	return (x.oseq or 0) < (y.oseq or 0)
end

local SIM = { subscribed = false }
-- (0.8.1) the functions written above SIM read it through this reference (see REFUND.book)
REFUND.sim = SIM
-- (0.8.17) The public API for other mods (mpfever_api.lua, docs/MOD-API.md): package.loaded["mpfever"] of this state, the
-- simulation's (SIM.installApi, from update) or the game scripts' interface half's (G.installApi, from guiUpdate). The same
-- module for both. MPFEVER_MODAPI=0: none
pcall(function()
	local okA, A = pcall(ug_require, "mpfever_api.lua")
	if not (okA and type(A) == "table") then okA, A = pcall(ug_require, "mpfever_1::/mpfever_api.lua") end
	if okA and type(A) == "table" then SIM.MPAPI = A end
end)
SIM.installApi = function()
	if SIM.api ~= nil or not SIM.MPAPI then return end
	SIM.api = false
	local okD, dbg = pcall(function() return debug end)
	SIM.api = SIM.MPAPI.install({
		half = "simulation", version = C.MODVERSION, log = log,
		getinfo = okD and type(dbg) == "table" and dbg.getinfo or nil,
		role = function() return C.ACTIVE and C.ROLE or "solo" end,
		server = function() return C.SERVER end,
		mode = function() return SIM.coRegistry and SIM.coRegistry.mode end,
		companyOf = function(e) return CO.idOfEntity(SIM.coRegistry, e) end,
		entityOf = function(n) return CO.entityOf(SIM.coRegistry, n) end,
		gamePlayer = function() return api.engine.util.getPlayer() end,
	}) or false
end

-- ================================================================== action execution

local ENTITY_ARGS = {
	makeVehicleBuyCmd = { 1, 2 }, makeVehicleSellCmd = { 1 }, makeVehicleSetLineCmd = { 1, 2 }, makeVehicleSendToDepotCmd = { 1 },
	makeVehicleReverseCmd = { 1 }, makeVehicleReplaceCmd = { 1 }, makeVehicleSetStoppedByUserCmd = { 1 },
	makeLineUpdateCmd = { 1 }, makeLineDestroyCmd = { 1 }, makeLineCreateCmd = { 3 }, makeEntitySetNameCmd = { 1 }, makeEntitySetColorCmd = { 1 },
}

local function missingEntities(fn, margs)
	local missing = {}
	-- (kind: the component the entity must have. A vehicle command given an entity that is no vehicle here stopped the engine
	-- on an assertion: a sale of 8 vehicles by their ids, one of them another kind of entity on this game, crashed both games of
	-- a replay at once, 2026-10-26. MPFEVER_ARGKIND=0: existence only, as before)
	local function check(e, what, kind)
		if type(e) == "table" then
			for k, v in ipairs(e) do check(v, what .. "[" .. k .. "]", kind) end
			return
		end
		if type(e) == "number" and e >= 0 then
			local ok, exists = pcall(function() return api.engine.entityExists(e) end)
			if ok and exists == false then missing[#missing + 1] = what .. "=" .. e; return end
			if kind and os.getenv("MPFEVER_ARGKIND") ~= "0" then
				local okc, comp = pcall(function() return api.engine.getComponent(e, api.type.ComponentType[kind]) end)
				if okc and comp == nil then missing[#missing + 1] = what .. "=" .. e .. " (no " .. kind .. ")" end
			end
		end
	end
	local vehicleCmd = type(fn) == "string" and fn:find("^makeVehicle") ~= nil and fn ~= "makeVehicleBuyCmd"
	for _, i in ipairs(ENTITY_ARGS[fn] or {}) do
		local kind = nil
		if vehicleCmd and i == 1 then kind = "TRANSPORT_VEHICLE" elseif fn == "makeVehicleSetLineCmd" and i == 2 then kind = "LINE" end
		check(margs[i], "arg" .. i, kind)
	end
	if fn == "makeLineCreateCmd" or fn == "makeLineUpdateCmd" then
		local line = margs[fn == "makeLineCreateCmd" and 4 or 2]
		if type(line) == "table" then
			for k, stop in ipairs(line.stops or {}) do
				if type(stop) == "table" then check(stop.stationGroup, "stop" .. k .. ".stationGroup") end
			end
		end
	end
	return missing
end

-- Ways to rebuild a captured build, tried in this order; a factory failure has no side effect, so the same sequence
-- gives the same outcome on every machine. ie/pi: the ignoreErrors and playerInitiated flags given to the factory
-- (the game's own scripts pass true/false; the native tools true... as captured).
local BUILD_TRIES = {
	{ v = "full" }, { v = "minimal" }, { v = "minimalNoOwner" }, { v = "bare" },
	{ v = "full", ie = true, pi = false }, { v = "minimal", ie = true, pi = false },
	{ v = "minimalNoOwner", ie = true, pi = false }, { v = "bare", ie = true, pi = false },
	{ v = "full", raw = true }, { v = "minimal", raw = true, ie = true, pi = false },
}

local function shortErr(e)
	local m = tostring(e)
	m = m:match("^[^" .. NL .. "]*") or m
	m = m:gsub("^.*%.lua" .. string.char(34) .. "%]:%d+: ", "")
	return m:sub(1, 90)
end

local function tryLabel(t)
	return t.v .. (t.raw and "/raw" or "") .. (t.ie ~= nil and "/ie" or "")
end

-- returns the command (or nil), the label of the combination that worked, the failures, and the rebuilt arguments (0.7.13:
-- the purchase's configuration, for its price, see executeActionOnce)
-- (0.9.4, build 40444) The railroad crossing's and the signal's windows make their build with
-- api.engine.util.proposal.makeRailroadCrossingProposal(crossing, type) / makeSignalTypeProposal(signal, oneWay) and send it with
-- makeWorldBuildProposalCmd. Rebuilt from the shipped form, the crossing's new type was lost (node2rcType) and the signal's new
-- object had no model: the old signal went and none came (autotest rcsig, 2026-11-19; #444 #445), so 0.9.2 refused them in a
-- session. Such a build is now shipped with what its window made it from (U.winShip in the interface: "win" = { kind, ent, v }),
-- and every game makes the same proposal itself with the same function on its own world (its maker's, the games being in sync),
-- then sends it with the shipped flags and context. MPFEVER_WINREPLAY=0: refused at its maker, as in 0.9.2.
C.winOf = function(x)
	local w = type(x) == "table" and x.win or nil
	if type(w) ~= "table" or os.getenv("MPFEVER_WINREPLAY") == "0" then return nil end
	if (w.kind ~= "crossing" and w.kind ~= "signal") or type(w.ent) ~= "number" or type(w.v) ~= "number" then return nil end
	return { kind = w.kind, ent = w.ent, v = w.v }
end
C.winCommand = function(a)
	local w = C.winOf(a)
	if not w then error("no window build") end
	local up = api.engine.util.proposal
	local p = nil
	if w.kind == "crossing" then p = up.makeRailroadCrossingProposal(w.ent, w.v) else p = up.makeSignalTypeProposal(w.ent, w.v == 1) end
	if p == nil then error("the window's proposal could not be made here (" .. w.kind .. " " .. w.ent .. ")") end
	-- (the shipped context and flags, rebuilt as for any build; the proposal is this game's own)
	local margs = C.copy(a.args or {})
	margs[1] = false
	local args, n = C.rebuildArgs(a.fn, margs, { seed = 7919, variant = "full" })
	args[1] = p
	return api.cmd.makeWorldBuildProposalCmd(table.unpack(args, 1, n))
end

local function buildCommand(fn, srcArgs, tries)
	local errs = {}
	-- (0.9.4) a crossing's or a signal's window build (tries = { { win = its action } }): made by the window's own function, see
	-- C.winCommand
	local winAct = type(tries[1]) == "table" and tries[1].win or nil
	if winAct then
		C.rebuiltCfgs = nil
		local okW, wc = pcall(C.winCommand, winAct)
		if okW and wc then return wc, "window " .. tostring(winAct.win.kind), errs, nil end
		errs[#errs + 1] = "window: " .. shortErr(wc)
		return nil, nil, errs
	end
	for _, t in ipairs(tries) do
		local margs = C.deser(srcArgs)
		if t.ie ~= nil then margs[3] = t.ie; margs[4] = t.pi end
		C.rebuiltCfgs = nil
		local okr, args, n = pcall(C.rebuildArgs, fn, margs, { seed = 7919, variant = t.v, raw = t.raw })
		if not okr then
			errs[#errs + 1] = tryLabel(t) .. ": rebuild " .. shortErr(args)
		else
			local okc, c = pcall(function() return api.cmd[fn](table.unpack(args, 1, n)) end)
			if okc and c then return c, tryLabel(t), errs, args end
			errs[#errs + 1] = tryLabel(t) .. ": " .. shortErr(c)
		end
	end
	return nil, nil, errs
end

-- (sharing system) whether company `actor` holds a right of company `owner`'s on entity `e` for this command (remove = a build that
-- demolishes it): read from the saved state the simulation (a fresh state:get() in the simulation's Lua state, SIM.stGui in the interface's) holds, the same on every game.
-- Nothing while the option "grants" is off. `at`: the game time the build is stamped with: the answer is the one for that time (the grants
-- start and end a few steps after their events, see M.has), the same on every game whatever step this game's state stands at.
SIM.shareCheck = function(fn, i, e, actor, owner, remove, at)
	local ok, res = pcall(function()
		local function why(t)
			SIM.shareWhyN = (SIM.shareWhyN or 0) + 1
			if SIM.shareWhyN <= 12 and os.getenv("MPFEVER_SHARELOG") == "1" then log("share: " .. tostring(fn) .. "#" .. tostring(i) .. " of company " .. tostring(actor) .. ": no right looked for: " .. t) end
			return false
		end
		local F = C.feat()
		if not F then return why("no options host") end
		-- (the state the simulation holds, else the interface's: whichever of the two has the option on; each is the saved state of
		-- the game, the options as the options host keeps them in st.opts, else read again from the text every game applied)
		local st, opts = nil, nil
		-- (state:get() copies the whole state: only here, when a command or a build on another company's object is looked at; the
		-- state captured at the top of an update is a stale copy by the time the events of that update have been applied)
		local fresh = false
		if SIM.stateObj then
			local okG, got = pcall(function() return SIM.stateObj:get() end)
			if okG and type(got) == "table" then fresh = got end
		end
		for _, cand in ipairs({ fresh, SIM.stGui or false }) do
			if type(cand) == "table" then
				local o = cand.opts
				if not F.on(o, "grants") and type(cand.optsText) == "string" then o = F.parse(cand.optsText) end
				if F.on(o, "grants") then st, opts = cand, o; break end
			end
		end
		if not st then
			local function peek(c) return type(c) ~= "table" and type(c) or ("opts " .. tostring(c.opts ~= nil) .. ", text '" .. tostring(c.optsText) .. "'") end
			return why("the option grants is off in both states (sim: " .. peek(fresh) .. "; interface: " .. peek(SIM.stGui) .. ")")
		end
		F.load(log)
		local SH = F.byId and F.byId.share
		if not SH then return why("no share module") end
		local env = { on = function(id) return F.on(opts, id) end, R = R, E = C.eco() }
		local yes
		if remove then yes = SH.allowsRemove(st, env, e, actor, owner, at) else yes = SH.allows(st, env, fn, i, e, actor, owner, at) end
		-- (a few lines for the in-game checks: what the entity is and whether a grant was found)
		SIM.shareLogs = (SIM.shareLogs or 0) + 1
		if SIM.shareLogs <= 12 and os.getenv("MPFEVER_SHARELOG") == "1" then
			local k, key = SH.rt.describe(env, e)
			log("share: " .. tostring(fn) .. "#" .. tostring(i) .. " of company " .. tostring(actor) .. " on entity " .. tostring(e) .. " of company " .. tostring(owner)
				.. (remove and " (a build that demolishes it)" or "") .. ": it is " .. tostring(k) .. " " .. tostring(key) .. ", " .. #((st.feat and st.feat.share and st.feat.share.grants) or {})
				.. " grant(s) in the state: " .. (yes and "allowed" or "refused"))
		end
		return yes
	end)
	if not ok then
		SIM.shareErrs = (SIM.shareErrs or 0) + 1
		if SIM.shareErrs <= 5 then log("share: the check failed: " .. tostring(res)) end
	end
	return ok and res == true
end

-- (sharing system) Why company `co` may not make this build at game time `at`, or nil: it demolishes a construction of another company
-- that `co` has no right to build on, or it also builds something (the right "b" is to demolish: a rebuild of a station would make the
-- new construction its builder's and take it from its owner). Constructions only: a track or a street segment goes with the build of a
-- connection to another company's open network, a node or an edge is not a building. bind: the references of a replay's arguments.
-- MPFEVER_BUILDGUARD=0 (the host's session setting, the same on every game) turns it off.
SIM.buildGuardWhy = function(co, prop, at, bind)
	if not (co and R.CO and R.CO.mode == "separate" and type(prop) == "table" and type(prop.toRemove) == "table") then return nil end
	if os.getenv("MPFEVER_BUILDGUARD") == "0" or os.getenv("MPFEVER_NOOWNERGUARD") == "1" then return nil end
	local adds = type(prop.toAdd) == "table" and #prop.toAdd > 0
	local why = nil
	pcall(function()
		for _, x in ipairs(prop.toRemove) do
			local ent = x
			if type(x) == "table" then ent = x.__ref and R.resolve(x, bind or {}) or x.entity end
			local isCon = false
			if type(ent) == "number" and ent >= 0 then pcall(function() isCon = api.engine.getComponent(ent, api.type.ComponentType.CONSTRUCTION) ~= nil end) end
			local owner = isCon and CO.idOfEntity(R.CO, R.ownerOf(ent)) or nil
			if owner and owner ~= co then
				local c = CO.find(R.CO, owner)
				local who = "company " .. owner .. ((c and c.name ~= "") and (" (" .. c.name .. ")") or "")
				if not SIM.shareCheck("makeWorldBuildProposalCmd", 0, ent, co, owner, true, at) then
					why = "a construction to demolish belongs to " .. who
					return
				elseif adds then
					why = "the right to demolish a construction of " .. who .. " does not cover building on it"
					return
				end
			end
		end
	end)
	return why
end

-- Executes one replicated action. Returns a result record (for the originator's UI and the bindings).
-- done (optional, with useCallback): called with the result once the engine has answered (or at once on failure)
-- (in a block: the main chunk of this script is at Lua's limit of 200 locals)
local executeAction
do
local function executeActionOnce(a, sendCommand, useCallback, bind, done)
	local result = { tok = a.tok, id = a.id, uid = a.uid, fn = a.fn, success = false }
	-- companies mode: a new line takes its company's colour (a little darker for each line the company already has), so that the
	-- lines of each company can be told apart on the map and in the line lists
	-- (MPFEVER_LINECOLOR=1: the players do not see the other companies' lines, so a line keeps the colour its player gave it)
	if a.fn == "makeLineCreateCmd" and a.co and R.CO and type(a.args) == "table" and os.getenv("MPFEVER_LINECOLOR") == "1" then
		pcall(function()
			local c = CO.find(R.CO, a.co)
			if not c then return end
			local r, g, b = CO.rgb(c.color)
			local n = 0
			if c.ent then n = #api.engine.system.lineSystem.getLinesForPlayer(c.ent) end
			local f = 1 - 0.12 * (n % 4)
			a.args[2] = { __vec = true, x = r * f, y = g * f, z = b * f }
		end)
	end
	-- companies mode: the game's loan and company scripts work for ONE company (the savegame's: they ask getPlayer() when the event
	-- reaches them, a moment after this call), so their events from another company are not applied instead of being booked on
	-- somebody else's account
	-- contracts: the company accepting or declining an offer travels with the event (see CO.installContracts); the same for the
	-- MPFever events of the interface (sharing a station)
	if a.fn == "makeScriptingSendEventCmd" and a.co and R.CO and R.CO.mode == "separate" and type(a.args) == "table"
		and (a.args[2] == "Subvention" or a.args[2] == "mpfever" or (a.args[2] == "Companies" and os.getenv("MPFEVER_NOCOACTIONS") ~= "1"))
		and type(a.args[4]) == "table" then
		a.args[4].mpfCo = a.co
		-- (and the player who sent it: a company's chief answers the requests to join it, see mpfever_eco.lua)
		if a.args[2] == "mpfever" then a.args[4].mpfFrom = a.origin end
	end
	-- (0.6) the events of the game options (f_opts, the modules' f_<module>_...) carry their sender in both company modes: only the
	-- host's f_opts is taken (see mpfever_feat.lua). No such event is ever sent while no option is on
	if K.FEAT and a.fn == "makeScriptingSendEventCmd" and type(a.args) == "table" and a.args[2] == "mpfever" and type(a.args[3]) == "string"
		and a.args[3]:sub(1, 2) == "f_" and type(a.args[4]) == "table" then
		a.args[4].mpfFrom = a.origin
		if a.co then a.args[4].mpfCo = a.co end
	end
	if a.fn == "makeScriptingSendEventCmd" and a.co and R.CO and R.CO.canon and a.co ~= CO.idOfEntity(R.CO, R.CO.canon)
		and type(a.args) == "table" and (a.args[2] == "Loan" or a.args[2] == "Company"
			or (a.args[2] == "Companies" and os.getenv("MPFEVER_NOCOACTIONS") == "1")) then
		result.err = "not available to this company yet (" .. tostring(a.args[2]) .. "." .. tostring(a.args[3]) .. ")"
		log("action " .. tostring(a.uid) .. " " .. result.err .. ": ignored on every game")
		return result
	end
	local okt, unresolved = pcall(R.translateIn, a.args or {}, bind or {})
	if not okt then
		result.err = "references: " .. tostring(unresolved)
		log("action " .. tostring(a.uid) .. " reference resolution failed: " .. tostring(unresolved))
		return result
	end
	if #unresolved > 0 then
		result.err = "DESYNC unresolved: " .. table.concat(unresolved, ",")
		log("action " .. tostring(a.uid) .. " " .. tostring(a.fn) .. " SKIPPED, " .. result.err)
		return result
	end
	-- a mod's automatic command (see DET.installModCmds) names, colours or updates a line: on anything else (an id that is
	-- another entity here) the engine asserts and the game closes. Skipped instead, the same on every game. (0.7.1, issue #128:
	-- a name or a colour goes on any entity that has one here, a vehicle's too: Improved Destination Displays names the
	-- vehicles after their destination, every name was skipped, the mod saw the old name 2 s later and sent it again, without
	-- end: 206000 commands in a session, the game at half its speed. A line update still needs a line. MPFEVER_MODANYTARGET=0:
	-- lines only, as before)
	-- (0.7.12, #162: rasma's game, 2026-11-08 20:03: a game script mod of the host named its new station "Avenue de la Scierie"
	-- by the host's id, 215954; on rasma's game that id was a cargo item, with no name, and the game stopped on
	-- GetComponentDataIndex (Name). The game scripts' interface commands ("gsmod-...") were not checked as the simulation's mods'
	-- are. A name, whoever gives it, and a game script's colour now go only on an entity that has one here. MPFEVER_NAMEGUARD=0:
	-- the simulation's mods' commands only, as before)
	-- (0.7.13, #168: lukas' game, 2026-11-08 22:28: Philipp coloured 8 vehicles he had just bought, stamped 2 s ahead; lukas paused
	-- before that step, Philipp sold the 8 in the pause (a paused action applies at once, before the colours sent earlier), lukas'
	-- paused builds took their ids, and the colours went on track segments: "HasComponent(cmd.entity, Color)" failed. The engine
	-- asserts on every colour without a Color component, whoever sends it: every colour is checked now. MPFEVER_COLORANY=0: a game
	-- script's colours only, as in 0.7.12)
	local nameGuard = os.getenv("MPFEVER_NAMEGUARD") ~= "0" and a.tok ~= "mod" and (a.fn == "makeEntitySetNameCmd"
		or (a.fn == "makeEntitySetColorCmd" and (os.getenv("MPFEVER_COLORANY") ~= "0"
			or (type(a.tok) == "string" and a.tok:sub(1, 6) == "gsmod-"))))
	-- (0.7.13, found by the night's game test: the check below skipped every vehicle's colour, a vehicle's Color component being
	-- one the scripts cannot read. A colour from a player or a game script is skipped only on what has surely no colour here, see
	-- C.notColourable. MPFEVER_COLORNEG=0: the Color component asked, as in 0.7.12)
	if nameGuard and a.fn == "makeEntitySetColorCmd" and type(a.args) == "table" and os.getenv("MPFEVER_COLORNEG") ~= "0" then
		local why = C.notColourable(a.args[1])
		if why then
			result.err = "colour on entity " .. tostring(a.args[1]) .. ": " .. why
			log("action " .. tostring(a.uid) .. " " .. tostring(a.fn) .. " SKIPPED, " .. result.err)
			return result
		end
	elseif (a.tok == "mod" or nameGuard) and type(a.args) == "table" then
		local need, what = api.type.ComponentType.LINE, "a line"
		if nameGuard or os.getenv("MPFEVER_MODANYTARGET") ~= "0" then
			if a.fn == "makeEntitySetNameCmd" then need, what = api.type.ComponentType.NAME, "something with a name"
			elseif a.fn == "makeEntitySetColorCmd" then need, what = api.type.ComponentType.COLOR, "something with a colour" end
		end
		local okL, has = pcall(function() return api.engine.getComponent(a.args[1], need) ~= nil end)
		if not (okL and has) then
			result.err = "mod command on entity " .. tostring(a.args[1]) .. ", which is not " .. what .. " here"
			log("action " .. tostring(a.uid) .. " " .. tostring(a.fn) .. " SKIPPED, " .. result.err)
			return result
		end
	end
	-- (0.7.11, #156: Julian's game, 2026-11-08 18:07, the host's L-Signalsystem previews: a custom entity made, moved and taken
	-- away by commands that name the host's id; on Julian's game that id was no custom entity, the engine applied the move all the
	-- same (an entity missing in both of its states passes its check) and stopped on "Engine.h:323 GetComponentDataIndex
	-- 'it != components.end()'". A custom entity's move, state or removal on an entity that is not one here is skipped: it would
	-- have been refused, or stopped the game. #158, 18:33: that id was a node of Julian's tracks there, see C.notCustomEntity.
	-- MPFEVER_CUSTOMGUARD=0: as before)
	if C.CUSTOM_ENTITY_FNS[a.fn] and type(a.args) == "table" and type(a.args[1]) == "number" and os.getenv("MPFEVER_CUSTOMGUARD") ~= "0" then
		local why = C.notCustomEntity(a.args[1], true)
		if why then
			result.err = "custom entity " .. tostring(a.args[1]) .. ": " .. why .. " (its id on its maker's game)"
			log("action " .. tostring(a.uid) .. " " .. tostring(a.fn) .. " SKIPPED, " .. result.err)
			return result
		end
	end
	local okm, missing = pcall(missingEntities, a.fn, a.args or {})
	if okm and #missing > 0 then
		result.err = "DESYNC missing entities: " .. table.concat(missing, ",")
		log("action " .. tostring(a.uid) .. " " .. tostring(a.fn) .. " SKIPPED, " .. result.err)
		return result
	end
	-- (0.7.15, issue #174) a script's street build whose node configurations name a segment that is no longer at its node (taken
	-- away by an earlier build at this game time, or before): refused on every game, as the game alone refuses it; the engine
	-- stopped on it (see C.staleNodeConfig). A native build is only looked at (said in mod.log). MPFEVER_STALECFG=0: as before
	local stepGone = nil
	if a.fn == "makeWorldBuildProposalCmd" and type(a.args) == "table" and type(a.args[1]) == "table" and os.getenv("MPFEVER_STALECFG") ~= "0" then
		-- (kept for the builds sent in this update of the simulation, or this frame of the interface, at this game time: the commands
		-- sent before were applied since, and the world says what they took away. Not for the whole game time: in a pause it stays
		-- the same while each paused build is applied before the next, and the engine gives a freed id to a new segment)
		local okT, tNow = pcall(gameTime)
		local key = (useCallback and ("u" .. tostring(C.uiFrame or 0)) or ("s" .. tostring(SIM.ctTick or 0))) .. "@" .. tostring(okT and tNow or "")
		if not (C.stepGone and C.stepGone.at == key) then C.stepGone = { at = key, ids = {} } end
		stepGone = C.stepGone.ids
		local okS, stale = pcall(C.staleNodeConfig, a.args[1], stepGone)
		if okS and stale then
			result.err = "its node configuration" .. (stale.node and (" of node " .. tostring(stale.node)) or "") .. " names "
				.. (stale.seg and ("segment " .. tostring(stale.seg)) or "a node") .. ", " .. stale.why
			log("action " .. tostring(a.uid) .. " " .. tostring(a.fn) .. " refused on every game: " .. result.err)
			return result
		elseif not okS then
			log("action " .. tostring(a.uid) .. ": node configurations not checked (" .. tostring(stale):sub(1, 120) .. ")")
		end
		-- (0.9.6, #467) constructions an earlier build at this game time already demolishes: left out, or the build skipped when
		-- nothing else is left in it (the engine stopped on the same construction removed twice in one update, see C.removeOnce)
		local okR, nGone, left = pcall(C.removeOnce, a.args[1], stepGone)
		if okR and nGone > 0 then
			if not left then
				result.err = nGone .. " construction(s) to demolish already demolished by an earlier build at this time: nothing left to do"
				log("action " .. tostring(a.uid) .. " " .. tostring(a.fn) .. " refused on every game: " .. result.err)
				return result
			end
			log("action " .. tostring(a.uid) .. ": " .. nGone .. " construction(s) to demolish already demolished by an earlier build at this time, left out")
		elseif not okR then
			log("action " .. tostring(a.uid) .. ": demolitions not checked (" .. tostring(nGone):sub(1, 120) .. ")")
		end
		if type(a.args[1].proposal) == "table" and next(stepGone) ~= nil then
			pcall(function()
				local probe = { streetProposal = { nodeConfigsToAdd = a.args[1].proposal.nodeConfigsToAdd, edgesToRemove = a.args[1].proposal.removedSegments } }
				local s2 = C.staleNodeConfig(probe, stepGone, function() return true end)
				if s2 then log("action " .. tostring(a.uid) .. ": a native build that names " .. tostring(s2.seg or s2.node) .. ", " .. s2.why .. " (applied as before)") end
			end)
		end
	end
	-- companies mode, builds (sharing system, docs/SHARING-MAP.md section 11): the simulation never checked who owns the
	-- constructions a build removes (only the tools' filter did), so a modified client could demolish another company's depot, station
	-- or warehouse. Such a build is refused on every game unless its owner gave that company the right to build on it
	-- (mpfever_feat_share.lua), and then it demolishes only (see SIM.buildGuardWhy). MPFEVER_BUILDGUARD=0 (the host's setting) or
	-- MPFEVER_NOOWNERGUARD=1 turn it off.
	if a.co and a.fn == "makeWorldBuildProposalCmd" and type(a.args) == "table" then
		local refusedB = SIM.buildGuardWhy(a.co, a.args[1], a.at, bind)
		if refusedB then
			result.err = refusedB
			log("action " .. tostring(a.uid) .. " " .. tostring(a.fn) .. " of company " .. tostring(a.co) .. " refused on every game: " .. refusedB)
			return result
		end
	end
	-- companies mode: what belongs to another company is not touched by this one, the same on every game (ported from TPF3-MP's
	-- companies.mayTouch and mayBuyAtDepot): its vehicles, lines, depots and stations (selling, sending to a line or a depot,
	-- editing, renaming, recolouring, buying a vehicle in its depot). What belongs to no company (the towns' streets, the
	-- savegame's objects without an owner) stays everyone's. MPFEVER_NOOWNERGUARD=1 turns it off (on every game).
	if a.co and R.CO and R.CO.mode == "separate" and type(a.args) == "table" and C.OWNER_ARGS[a.fn] and os.getenv("MPFEVER_NOOWNERGUARD") ~= "1" then
		local refused, toll = nil, nil
		pcall(function()
			for _, i in ipairs(C.OWNER_ARGS[a.fn]) do
				local e = a.args[i]
				-- (0.5.14: a list of entities, a sale of several vehicles: each one is checked; before, a list was never checked and
				-- a company could sell another's vehicles. MPFEVER_OWNERLISTS=0: as before)
				if type(e) == "table" and os.getenv("MPFEVER_OWNERLISTS") ~= "0" then
					for _, x in ipairs(e) do
						local o = type(x) == "number" and CO.idOfEntity(R.CO, R.ownerOf(x)) or nil
						if o and o ~= a.co then e = x; break end
					end
				end
				local owner = type(e) == "number" and CO.idOfEntity(R.CO, R.ownerOf(e)) or nil
				if owner and owner ~= a.co then
					-- (a depot its company opened to the others, 0.5.0: a vehicle bought there or sent there, for a toll or not; the
					-- depot's own setting, else its company's rule for its depots, 0.5.2)
					local open, fee = false, 0
					if ((a.fn == "makeVehicleBuyCmd" and i == 2) or (a.fn == "makeVehicleSendToDepotCmd" and i == 3)) and C.eco() then
						open, fee = C.eco().depotUse(R.CO, nil, e, a.co, owner)
					end
					-- (a right the owner gave this company on this asset, mpfever_feat_share.lua)
					if not open and SIM and SIM.shareCheck and SIM.shareCheck(a.fn, i, e, a.co, owner, nil, a.at) then open, fee = true, 0 end
					if open then
						if fee > 0 then toll = { to = owner, fee = fee } end
					else
						local c = CO.find(R.CO, owner)
						refused = "it belongs to company " .. owner .. ((c and c.name ~= "") and (" (" .. c.name .. ")") or "")
						break
					end
				end
			end
		end)
		if refused then
			result.err = refused
			log("action " .. tostring(a.uid) .. " " .. tostring(a.fn) .. " of company " .. tostring(a.co) .. " refused on every game: " .. refused)
			return result
		end
		if toll then
			pcall(function()
				local JE = api.type.JournalEntry
				local from, to = CO.entityOf(R.CO, a.co), CO.entityOf(R.CO, toll.to)
				local function entry(n, earn)
					local x = JE.new()
					x.amount = n
					x.time = -1
					if earn then
						x.category.type = JE.Type.INCOME
						x.category.carrier = JE.Carrier.OTHER
					else
						x.category.type = JE.Type.MAINTENANCE
						x.category.maintenance = JE.Maintenance.INFRASTRUCTURE
						x.category.construction = JE.Construction.DEPOT
						x.category.carrier = JE.Carrier.OTHER
					end
					return x
				end
				if from and to then
					api.cmd.sendCommand(api.cmd.makeJournalBookAssetCmd(from, entry(-toll.fee, false), api.type.Vec3f.new(0, 0, 0)))
					api.cmd.sendCommand(api.cmd.makeJournalBookAssetCmd(to, entry(toll.fee, true), api.type.Vec3f.new(0, 0, 0)))
				end
				-- (0.6.11, #122: kept by the caller in the state it saves, see SIM.noteDepotToll; noted here it went into a copy of the
				-- registry that the simulation dropped right after, the window showed no depot toll. MPFEVER_DEPOTTOLLNOTE=0: as before)
				local eco = C.eco()
				if os.getenv("MPFEVER_DEPOTTOLLNOTE") ~= "0" then
					if from and to then result.toll = { from = a.co, to = toll.to, fee = toll.fee } end
				elseif from and to and eco and eco.notePaid then eco.notePaid(R.CO, a.co, toll.to, "d", toll.fee) end
				log("companies: company " .. tostring(a.co) .. " uses a depot of company " .. toll.to .. " for " .. toll.fee)
			end)
		end
	end
	-- companies mode: a line stops only at its company's stations and at the stations of another company that are not private
	-- (0.5.2: the station's rule, its own setting or its company's, see mpfever_eco.lua's stationRule; before, its fee: 0 = not
	-- shared, no fee = shared for $100. Without mpfever_eco.lua: as before)
	if (a.fn == "makeLineCreateCmd" or a.fn == "makeLineUpdateCmd") and a.co and R.CO and R.CO.mode == "separate" and type(a.args) == "table" then
		local line = a.args[a.fn == "makeLineCreateCmd" and 4 or 2]
		local blocked = nil
		local eco = C.eco()
		pcall(function()
			for _, stop in ipairs(type(line) == "table" and line.stops or {}) do
				local sg = type(stop) == "table" and stop.stationGroup
				if type(sg) == "number" and sg >= 0 then
					local owner = CO.idOfEntity(R.CO, R.ownerOf(sg))
					if owner and owner ~= a.co then
						local key = R.sgKey(sg)
						local private
						if eco then private = eco.stationRule(R.CO, key, owner) == "private" else private = C.shareFee(R.CO.shares, key) <= 0 end
						if private and eco and eco.useGranted and eco.useGranted(R.CO, "station", key, a.co) then private = false end
						if private then blocked = sg break end
					end
				end
			end
		end)
		if blocked then
			result.err = "station " .. tostring(blocked) .. " belongs to another company and is private"
			log("action " .. tostring(a.uid) .. " " .. tostring(a.fn) .. " refused on every game: " .. result.err)
			return result
		end
	end
	-- (0.7.13, #172: CowboyPilot's session, 2026-11-08 15:47, a resynchronisation for "script:gametime") The calendar's sliders
	-- (gui/game_bar/game_bar_widgets.tl): the clouds' slider sets this game's sky only (api.gui.rendering.setEnvironment) and sends
	-- the event "CloudCoverage"/"OnManualCloudCoverageChanged", which game_time.gs answers on every game with that game's own cloud
	-- coverage as its target: the target was each player's sky, and the games' game_time states differed. The time of day's
	-- slider does the same with the time of day ("GameTime"/"OnManualGameTimeChanged", its own command sent before it). The value
	-- the slider gave travels with the event: every game sets it first, then the event finds the same sky everywhere (the players
	-- also see the same sky now). MPFEVER_SKYSYNC=0: the event alone, as before
	if a.fn == "makeScriptingSendEventCmd" and type(a.args) == "table" and os.getenv("MPFEVER_SKYSYNC") ~= "0" then
		local v = tonumber(a.args[4])
		local sky = nil
		if v and a.args[2] == "CloudCoverage" and a.args[3] == "OnManualCloudCoverageChanged" then
			sky = function() return api.cmd.makeGameSetCloudCoverageCmd(math.max(0, math.min(1, v))) end
		elseif v and a.args[2] == "GameTime" and a.args[3] == "OnManualGameTimeChanged" then
			sky = function() return api.cmd.makeGameSetTimeOfDayCmd(math.floor(v + 0.5) % 86400) end
		end
		if sky then
			local okS, errS = pcall(function() sendCommand(sky()) end)
			if not okS then log("action " .. tostring(a.uid) .. ": the slider's value not set first (" .. tostring(errS) .. ")") end
		end
	end
	local isBuild = a.fn == "makeWorldBuildProposalCmd"
	-- (0.9.4) a railroad crossing's or a signal's window build: made again here from what it was made of (C.winCommand)
	local winBuild = isBuild and C.winOf(a) ~= nil
	local cmd, label, errs, cargs = buildCommand(a.fn, C.ser(a.args or {}), winBuild and { { win = a } } or (isBuild and BUILD_TRIES or { { v = "full" } }))
	local rcfgs = C.rebuiltCfgs
	if not cmd then
		result.err = table.concat(errs, " | ")
		log("BUILD NOT REPLAYABLE " .. tostring(a.uid) .. " " .. tostring(a.fn) .. ": " .. result.err)
		return result
	end
	if winBuild then
		log("action " .. tostring(a.uid) .. " made here as its window made it: " .. label .. " " .. tostring(a.win.ent) .. " -> " .. tostring(a.win.v))
	elseif isBuild then
		pcall(function()
			local src = a.args[1].proposal or {}
			local seg = (src.addedSegments or {})[1]
			local shipped = seg and seg.comp and seg.comp.roadTemplate
			local margs = C.copy(a.args)
			local args = C.rebuildArgs(a.fn, margs, { seed = 7919, variant = label:match("^[^/]+"), raw = label:find("/raw") ~= nil })
			local ssp = args[1].streetProposal
			local e = ssp.edgesToAdd[1]
			log("  debug: shipped segments=" .. #(src.addedSegments or {}) .. " removed=" .. #(src.removedSegments or {}) .. " template=" .. tostring(shipped)
				.. " | rebuilt add=" .. #ssp.edgesToAdd .. " remove=" .. #ssp.edgesToRemove .. " nodes=" .. #ssp.nodesToAdd
				.. (e and (" e.id=" .. tostring(e.entity) .. " n0=" .. tostring(e.comp.node0) .. " n1=" .. tostring(e.comp.node1) .. " tmpl=" .. tostring(e.comp.roadTemplate) .. " lanes=" .. tostring(#e.comp.laneConfigs)) or "")
				.. " removeIds=" .. C.ser(ssp.edgesToRemove))
		end)
		log("action " .. tostring(a.uid) .. " rebuilt as '" .. label .. "'" .. (#errs > 0 and (" after " .. #errs .. " refused form(s)") or ""))
		if #C.errors > 0 then log("  notes: " .. table.concat(C.errors, " ; "):sub(1, 300)) end
		-- (0.9.3, #444 #445) A build that replaces segments and whose stop or signal cannot be rebuilt (an edge object without a
		-- model: in Transport Fever 3's build 40444 the windows of a level crossing's or a signal's type send such builds, refused
		-- at their maker since MPFever 0.9.2) is refused on every game. Rebuilt, it removed the signal and added none; alex's game,
		-- 2026-11-19 21:24:43: Angelo#11:5 (0.9.1) did so, Angelo#11:6 changed it again and every game stopped on the assertion
		-- "it != components.end()" (entity 56613); started again with 0.9.2 over that session, the old action came back and stopped
		-- the game again (#445). Every game rebuilds the same shipped form, so every game refuses it. MPFEVER_EOGUARD=0: rebuilt
		-- without them, as before
		if os.getenv("MPFEVER_EOGUARD") ~= "0" then
			local lost, removed = 0, 0
			for _, e in ipairs(C.errors) do if tostring(e):find("without model (not replicated)", 1, true) then lost = lost + 1 end end
			pcall(function() removed = #((a.args[1].proposal or {}).removedSegments or {}) end)
			if lost > 0 and removed > 0 then
				result.err = "its " .. lost .. " stop(s) or signal(s) cannot be rebuilt (no model): it would remove them from the "
					.. removed .. " segment(s) it replaces"
				log("action " .. tostring(a.uid) .. " " .. tostring(a.fn) .. " refused on every game: " .. result.err)
				return result
			end
		end
		-- (0.7.7, issue #133) what this form builds, when it is not what was shipped (fewer node configurations: see C.rebuiltSig):
		-- the engine's second application of it is recognised too, not shipped by every game. Said before the command goes,
		-- the engine applies it after. MPFEVER_REBUILTSIG=0: the shipped build's signature only, as before
		if os.getenv("MPFEVER_REBUILTSIG") ~= "0" and type(rcfgs) == "table" then
			local okS, rs = pcall(C.rebuiltSig, type(a.args) == "table" and a.args[1] or nil, rcfgs)
			if okS and rs then
				result.rebuiltSig = rs
				log("action " .. tostring(a.uid) .. " rebuilt form's signature " .. rs:sub(1, 120))
				if C.rebuiltSigHook then pcall(C.rebuiltSigHook, rs) end
			end
		end
	end
	-- (0.7.13, #148: a purchase the buying company could not pay was "nothing created" in mod.log, no reason given, and its buyer
	-- was told nothing; see C.buyWhy. The price (the parts' prices, as the vehicle store adds them up) and the buyer's money are
	-- read when the command goes to the engine, which applies it in its next step: a refusal says whether the money was why. Read
	-- only, the same on every game; nothing sent differs. The depot toll above is only queued yet: C.buyWhy takes it off.
	-- MPFEVER_BUYMONEY=0: nothing read, as in 0.7.12)
	local buyMoney = nil
	if a.fn == "makeVehicleBuyCmd" and os.getenv("MPFEVER_BUYMONEY") ~= "0" and type(a.args) == "table" then
		pcall(function()
			local price, cfg = 0, cargs and cargs[3]
			local okP = pcall(function()
				local parts = cfg.vehicles
				for i = 1, #parts do price = price + (tonumber(api.engine.util.vehicle.getPartPrice(parts[i])) or 0) end
			end)
			if not okP or price <= 0 then
				price = 0
				local parts = type(a.args[3]) == "table" and a.args[3].vehicles or {}
				for i = 1, #parts do price = price + (tonumber(api.res.modelRep.get(parts[i].part.modelId).metadata.cost.price) or 0) end
			end
			local bal = api.engine.util.finance.getPlayersBalance(a.args[1])
			buyMoney = { price = math.floor(price + 0.5), balance = type(bal) == "number" and math.floor(bal) or nil, toll = result.toll and result.toll.fee or nil }
		end)
	end
	local createdKey = (a.fn == "makeLineCreateCmd" and "L" or ((a.fn == "makeVehicleBuyCmd" or a.fn == "makeVehicleReplaceCmd") and "V" or nil))
	-- (the key of what the action creates: its uid and its stamp. The uid alone came back after every load, its counter
	-- starting again from 0, while the bindings stay in the savegame: a line of an earlier session had the same key as a new
	-- one, an update of the old line went to the new one after it was removed, and every game crashed, issue #53)
	local ckey = createdKey and (createdKey .. tostring(a.uid) .. "@" .. tostring(a.at or ""))
	local oks, errs
	if useCallback then
		oks, errs = pcall(sendCommand, cmd, function(data, ok, resultEntities)
			result.success = ok
			if buyMoney then
				-- (the fee as tollFee: result.toll stays the owner guard's { from, to, fee }, which the pause's end gives to the
				-- simulation, see SIM.noteDepotToll; the fee in its place, a number, and a toll paid in a pause was never noted)
				result.price, result.balance, result.tollFee = buyMoney.price, buyMoney.balance, buyMoney.toll
				if not ok and C.buyWhy(buyMoney) then result.why = "money" end
			end
			if isBuild then
				local why = ""
				if not ok then pcall(function() why = " " .. C.ser(C.marshal(data.resultProposalData.errorState.messages)) end) end
				log("action " .. tostring(a.uid) .. " applied by the engine: " .. (ok and "BUILT" or ("REFUSED" .. why)))
			end
			result.data = C.marshal(data)
			result.entities = C.marshal(resultEntities)
			local first = nil
			pcall(function() first = resultEntities[1][1] end)
			if ok and createdKey and type(first) == "number" then result.created = { key = ckey, e = first } end
			result.answered = true
			if done and result.returned then done(result) end
		end)
	else
		-- simulation state: no callbacks; the command runs at once; created entities are found by difference
		local watch = createdKey == "L" and "LINE" or (createdKey == "V" and "TRANSPORT_VEHICLE" or nil)
		local function list()
			local r = {}
			if watch == "LINE" then
				for _, e in ipairs(api.engine.system.lineSystem.getLines()) do r[e] = true end
			else
				for _, e in ipairs(R.entitiesWith("TRANSPORT_VEHICLE")) do r[e] = true end
			end
			return r
		end
		local beforeSet = nil
		if watch then
			local okl, l = pcall(list)
			if okl then beforeSet = l else log("creation watch failed: " .. tostring(l)) end
		end
		oks, errs = pcall(sendCommand, cmd)
		if oks then
			result.success = true
			local data = {}
			-- the line manager's callback reads the vehicle and the line of an assignment ("Send To Line": with an empty
			-- result it failed, and the window's follow-up never ran, issue #22); the references are this game's ids here
			if a.fn == "makeVehicleSetLineCmd" and type(a.args) == "table" then
				data.vehicleEntity, data.lineEntity, data.stopIndex = a.args[1], a.args[2], a.args[3]
			end
			if beforeSet then
				local created = nil
				local okl, after = pcall(list)
				if okl then
					for e, _ in pairs(after) do
						if not beforeSet[e] and (created == nil or e > created) then created = e end
					end
				end
				if created then
					if watch == "TRANSPORT_VEHICLE" then data.resultVehicleEntity = created else data.resultEntity = created end
					result.entities = { { created, 0 } }
					result.created = { key = ckey, e = created }
				else
					-- the engine may create it during the next step: watch for it
					local seen = {}
					for e, _ in pairs(beforeSet) do seen[#seen + 1] = e end
					result.watch = { kind = watch, key = ckey, before = seen, steps = 0, fn = a.fn, money = buyMoney }
				end
			end
			result.data = data
		end
	end
	if not oks then
		result.err = "send: " .. tostring(errs)
		log("SEND FAILED " .. tostring(a.uid) .. ": " .. tostring(errs))
		if done then done(result) end
		return result
	end
	-- (0.7.15, #174) what this build takes away, for the builds after it at this game time (see C.staleNodeConfig)
	if stepGone and isBuild then pcall(C.noteGone, a.args[1], stepGone) end
	if useCallback and done then
		-- the verdict comes in the callback (logged and reported there)
		result.returned = true
		if result.answered then done(result) end
		return result
	end
	if not a.batchQuiet then log("action " .. tostring(a.uid) .. " " .. tostring(a.fn) .. " at t=" .. tostring(gameTime()) .. " -> " .. (result.success and "OK" or "REFUSED")) end
	return result
end

-- done is called exactly once, also for an action skipped before it reached the engine (an unresolved reference...):
-- a skipped paused action was never reported (issue #12)
-- (0.8.11, #331) A burst of one game script's commands shipped as one action ("mpfBatch", see G.gsBatch): each command applied in
-- its order, as its own action would have been (the same checks, skipped the same way on every game), with one line in mod.log
-- for the whole burst. (0.8.16, #369) The batch's result lists each command's id and whether it was applied (itemIds, itemOk):
-- the game that sent them gives each one its answer, as a command shipped alone gets it (G.reportResult -> G.gsAnswer).
local function executeBatch(a, sendCommand, bind)
	local result = { tok = a.tok, id = a.id, uid = a.uid, fn = a.fn, success = true, itemIds = {}, itemOk = {} }
	local list = type(a.args) == "table" and type(a.args[1]) == "table" and a.args[1] or {}
	local ok, skipped, kinds = 0, 0, {}
	for k, item in ipairs(list) do
		if type(item) == "table" and type(item.fn) == "string" and item.fn ~= "mpfBatch" then
			local sub = { tok = a.tok, id = item.id, fn = item.fn, args = item.args, origin = a.origin, co = a.co, uid = tostring(a.uid) .. "#" .. k,
				at = a.at, paused = a.paused, ep = a.ep, batchQuiet = true }
			local okE, r = pcall(executeActionOnce, sub, sendCommand, false, bind, nil)
			if okE and type(r) == "table" and r.success then ok = ok + 1 else skipped = skipped + 1 end
			result.itemIds[#result.itemIds + 1] = item.id
			result.itemOk[#result.itemOk + 1] = (okE and type(r) == "table" and r.success) and true or false
			kinds[item.fn] = (kinds[item.fn] or 0) + 1
		else
			skipped = skipped + 1
		end
	end
	local t = {}
	for f, n in pairs(kinds) do t[#t + 1] = f .. " x" .. n end
	table.sort(t)
	log("action " .. tostring(a.uid) .. " mpfBatch of " .. #list .. " command(s) of a game script (" .. table.concat(t, ", ") .. ") at t=" .. tostring(gameTime())
		.. ": " .. ok .. " applied, " .. skipped .. " skipped")
	return result
end
executeAction = function(a, sendCommand, useCallback, bind, done)
	if a.fn == "mpfBatch" then
		local r = executeBatch(a, sendCommand, bind)
		if done then done(r) end
		return r
	end
	if not (useCallback and done) then return executeActionOnce(a, sendCommand, useCallback, bind, done) end
	local fired = false
	local function once(r)
		if fired then return end
		fired = true
		done(r)
	end
	local r = executeActionOnce(a, sendCommand, useCallback, bind, once)
	if not r.returned then once(r) end
	return r
end
end

local function reverseOf(bind)
	local rev = {}
	for k, e in pairs(bind or {}) do rev[e] = k end
	return rev
end

-- ================================================================== simulation half (engine state)


-- ================================================================== companies (simulation half)
-- Mode "one company per player". The game's own scripts (loans, company level, ticket prices, notifications...) call
-- api.engine.util.getPlayer() and keep the state of ONE company. Each game's interface acts as its own company (the native module
-- writes it into the engine's local-player word), so the simulation of every game must see the SAME player, whatever its
-- interface plays: the savegame's company ("canon"), or the company of the action being replayed (SIM.actor, set around the
-- replay). The replacement is installed in every simulation Lua state that runs this script; it is never installed in the shared
-- mode, where nothing changes.
-- The game keeps api.engine.util from one game to the next in the same run: without companies (a new game, a savegame played
-- alone or shared) the game's own getPlayer() comes back, else the next game asked the company of the game before (issue #88: a
-- new game after a session of companies, getPlayer() gave entity 68473, a group of trees there, and the game crashed).
local function installSimPlayer(st)
	local reg = st and st.co
	local util = api.engine.util
	if util.mpfRealGetPlayer == nil then pcall(function() util.mpfRealGetPlayer = util.getPlayer end) end
	if not (reg and reg.canon) then
		local real = util.mpfRealGetPlayer
		if real and util.getPlayer ~= real then
			util.getPlayer = real
			SIM.wrapper = nil
			log("companies: getPlayer() given back to the game (no company here)")
		end
		return
	end
	SIM.canon = reg.canon
	if SIM.wrapper and util.getPlayer == SIM.wrapper then return end
	SIM.wrapper = function()
		if SIM.actor then return SIM.actor end
		return SIM.canon
	end
	util.getPlayer = SIM.wrapper
	log("companies: getPlayer() fixed to the savegame's company " .. tostring(reg.canon) .. " in this simulation state")
end

-- ---- loans of the companies other than the savegame's
-- The game's loan script keeps ONE list of loans and books them on getPlayer(): it works for the savegame's company only. Every
-- other company keeps its own list in the companies registry (st.co.loan[company]) and is served here, with the game's own loan
-- rules (loan_util): taking and repaying a loan (events of the player's loan window), and the monthly payments.
local function loanMods()
	if SIM.loanMods == nil then
		local ok1, lu = pcall(ug_require, "/game_mechanics/finance/loan_util.tl")
		local ok2, mu = pcall(ug_require, "/scripts/mathutil.lua")
		SIM.loanMods = (ok1 and ok2 and type(lu) == "table" and type(mu) == "table") and { lu = lu, mu = mu } or false
		if not SIM.loanMods then log("companies: the loan modules are not reachable (loans of the other companies are ignored)") end
	end
	return SIM.loanMods or nil
end

local function coLoanTable(st, co)
	local M = loanMods()
	if not M then return nil end
	st.co.loan = st.co.loan or {}
	local t = st.co.loan[co]
	if not t then
		t = { availableLoans = M.lu.createAvailableLoans(), obtainedLoans = {}, freeId = 0 }
		st.co.loan[co] = t
	end
	return t
end

local function coBook(ent, entry)
	api.cmd.sendCommand(api.cmd.makeJournalBookAssetCmd(ent, entry, api.type.Vec3f.new(0, 0, 0)))
end

local function coLoanEvent(st, co, name, loans)
	local M = loanMods()
	local c = st.co and CO.find(st.co, co)
	if not (M and c and c.ent) then return false end
	local lt = coLoanTable(st, co)
	local availed = type(loans) == "table" and loans[1] or nil
	local obtained = type(loans) == "table" and loans[2] or nil
	if type(obtained) ~= "table" then return false end
	if name == "Obtain" then
		if #lt.obtainedLoans >= M.lu.maximalObtainableLoans then return false end
		coBook(c.ent, M.lu.makeLoan(obtained.amount, -1))
		local now = gameTime()
		local fresh = {}
		for _, loan in ipairs(lt.availableLoans) do
			local nl = loan
			if type(availed) == "table" and availed.type == loan.type then
				nl = { type = loan.type, cooldownUntil = now + math.random(api.util.getDefaultMonthDuration() * 4, api.util.getDefaultMonthDuration() * 8) }
			end
			fresh[#fresh + 1] = nl
		end
		lt.availableLoans = fresh
		lt.obtainedLoans[#lt.obtainedLoans + 1] = M.lu.createNewObtainedLoan(obtained, lt.freeId)
		lt.freeId = lt.freeId + 1
		log("companies: company " .. co .. " took a loan of " .. tostring(obtained.amount))
		return true
	elseif name == "Repay" then
		local idx = nil
		for i, loan in ipairs(lt.obtainedLoans) do if loan.id == obtained.id then idx = i; break end end
		if not idx then return false end
		local amount = M.lu.getFullLoanAndInterestPayBack(obtained)
		coBook(c.ent, M.lu.makeLoan(-amount, -1))
		table.remove(lt.obtainedLoans, idx)
		log("companies: company " .. co .. " repaid a loan")
		return true
	end
	return false
end

-- every simulation step: the offers renew themselves, the monthly payments of the loans taken are booked. Returns whether the state changed.
local function coLoanUpdate(st, dt)
	local reg = st.co
	if not (reg and reg.mode == "separate" and dt and dt > 0) then return false end
	local M = loanMods()
	if not M then return false end
	local now = gameTime()
	local changed = false
	for _, c in ipairs(reg.list) do
		if c.ent and c.ent ~= reg.canon and api.engine.util.finance.getPlayersBalance(c.ent) ~= nil then
			if not (st.co.loan and st.co.loan[c.id]) then changed = true end
			local lt = coLoanTable(st, c.id)
			local fresh = {}
			for _, loan in ipairs(lt.availableLoans) do
				local nl = loan
				if loan.birthDay ~= nil and (loan.birthDay + api.util.getDefaultYearDuration() / 2 <= now) or (loan.cooldownUntil and loan.cooldownUntil < now) then
					local t = loan.type
					if t == "Small" then nl = M.lu.createSmallLoan()
					elseif t == "Medium" then nl = M.lu.createMediumLoan()
					elseif t == "Large" then nl = M.lu.createLargeLoan()
					elseif t == "ExtraLarge" then nl = M.lu.createExtraLargeLoan() end
					if nl ~= loan then changed = true end
				end
				fresh[#fresh + 1] = nl
			end
			lt.availableLoans = fresh
			local done = {}
			for i, loan in ipairs(lt.obtainedLoans) do
				local months = M.mu.round(loan.duration / api.util.getDefaultMonthDuration())
				local step = loan.duration / months
				if loan.lastPayDay + step <= now then
					loan.timesPaid = loan.timesPaid + 1
					loan.lastPayDay = now
					local ml, mi, le, ie = M.lu.getMonthlyLoanAndInterestWithErrors(loan.amount, loan.duration, loan.percentage)
					if loan.timesPaid == months then
						coBook(c.ent, M.lu.makeLoan(-(ml + le), -1))
						coBook(c.ent, M.lu.makeInterest(-(mi + ie), -1))
					else
						coBook(c.ent, M.lu.makeLoan(-ml, -1))
						coBook(c.ent, M.lu.makeInterest(-mi, -1))
					end
					changed = true
				end
				if loan.timesPaid == months then done[#done + 1] = i end
			end
			for k = #done, 1, -1 do table.remove(lt.obtainedLoans, done[k]); changed = true end
		end
	end
	return changed
end

-- a company takes another colour: its player entity and, when asked from the MPFever window, its lines (a little darker for
-- each line, as a new line), on every game. The colour picked in the menu leaves the savegame's lines as their owner made them.
-- (in a field of SIM: the main chunk is at Lua's limit of 200 locals)
-- A new game of one company per player (0.5.14): the savegame's company (the host's) starts with the money every other company
-- gets, once, when the registry is made, and only where it has nothing yet (no vehicle, no line): a game under way keeps
-- everybody's money. Applied by the simulation of every game at the same step. (MPFEVER_SHARESWITCH=0: as before, the
-- savegame's own money, often 0)
SIM.coStartCanon = function(st, start)
	if os.getenv("MPFEVER_SHARESWITCH") == "0" or not start or start < 0 or not st.co then return end
	local canon = st.co.canon
	local owned = 0
	for _, v in ipairs(R.entitiesWith("TRANSPORT_VEHICLE")) do
		local po = api.engine.getComponent(v, api.type.ComponentType.PLAYER_OWNED)
		if po and po.player == canon then owned = owned + 1; break end
	end
	pcall(function() if #api.engine.system.lineSystem.getLinesForPlayer(canon) > 0 then owned = owned + 1 end end)
	-- (and a loan: a map prepared with borrowed money lost the money and kept the debt; the game's loans are the savegame's
	-- company's until the registry is made)
	pcall(function()
		local e = api.engine.system.gameScriptSystem.getEntityForGameScript(GAME_SCRIPTS.loan)
		local s = e and e >= 0 and C.marshal(api.engine.getComponent(e, api.type.ComponentType.GAME_SCRIPT).state) or nil
		if type(s) == "table" and type(s.obtainedLoans) == "table" and #s.obtainedLoans > 0 then owned = owned + 1 end
	end)
	if owned > 0 then log("companies: the savegame's company already runs vehicles or lines, or has a loan: it keeps its money"); return end
	local acc = api.engine.getComponent(canon, api.type.ComponentType.ACCOUNT)
	local bal = acc and tonumber(acc.balance) or nil
	if not bal then return end
	local delta = math.floor(start - bal + 0.5)
	if delta == 0 then return end
	local entry = api.type.JournalEntry.new()
	entry.amount = delta
	entry.time = -1
	entry.category.type = api.type.JournalEntry.Type.OTHER
	api.cmd.sendCommand(api.cmd.makeJournalBookAssetCmd(canon, entry))
	log("companies: a new game: the savegame's company takes the start money of every company (" .. start .. ", booked " .. delta .. ")")
end

SIM.coRecolor = function(st, c, withLines)
	if not (c and c.ent) then return end
	local r, g, b = CO.rgb(c.color)
	api.cmd.sendCommand(api.cmd.makeEntitySetColorCmd(c.ent, api.type.Vec3f.new(r, g, b)))
	local lines = {}
	if withLines ~= false then pcall(function() for _, l in ipairs(api.engine.system.lineSystem.getLinesForPlayer(c.ent)) do lines[#lines + 1] = l end end) end
	table.sort(lines)
	for k, l in ipairs(lines) do
		local f = 1 - 0.12 * ((k - 1) % 4)
		pcall(function() api.cmd.sendCommand(api.cmd.makeEntitySetColorCmd(l, api.type.Vec3f.new(r * f, g * f, b * f))) end)
	end
	log("companies: company " .. c.id .. " takes colour " .. tostring(c.color) .. " (" .. #lines .. " line(s) recoloured)")
end

-- an event of the loan window sent by a company other than the savegame's
local function coIsLoanEvent(st, a)
	return a.fn == "makeScriptingSendEventCmd" and a.co and st.co and st.co.canon and a.co ~= CO.idOfEntity(st.co, st.co.canon)
		and type(a.args) == "table" and a.args[2] == "Loan"
end

local function coApply(st, a)
	local p = a.args or {}
	if coIsLoanEvent(st, a) then
		local ok, err = pcall(coLoanEvent, st, a.co, a.args[3], a.args[4])
		if not ok then log("companies: loan event failed: " .. tostring(err)) end
		return
	end
	if a.fn ~= "mpfCoJoin" or p.mode ~= "separate" then return end
	if not st.co then
		st.co = CO.new("separate", api.engine.util.getPlayer(), tonumber(p.start))
		local r, g, b = CO.rgb(1)
		pcall(function() api.cmd.sendCommand(api.cmd.makeEntitySetColorCmd(st.co.canon, api.type.Vec3f.new(r, g, b))) end)
		log("companies: registry created, the savegame's company is player entity " .. tostring(st.co.canon))
		pcall(SIM.coStartCanon, st, tonumber(p.start))
	end
	-- (a dedicated server names the player who gets the savegame's company)
	if type(p.owner) == "string" then st.co.owner = p.owner end
	-- (two names announcing one Steam account at the same time: two games of one PC, see CO.noteAnnounce)
	if CO.noteAnnounce(st.co, tostring(p.key), p.sid, tonumber(a.at)) then
		log("companies: two players announced the same Steam account (two games of one PC): their companies follow their names only")
	end
	local c, isNew, recolor, dropped = CO.join(st.co, tostring(p.key), tostring(p.name), p.host == true, p.cname, p.sid, tonumber(p.color))
	-- (0.5.14: a new company's start money, its join's: the players' value of the session, or a computer company's own)
	if isNew and c and not c.ent and tonumber(p.start) and os.getenv("MPFEVER_SHARESWITCH") ~= "0" then c.start = math.max(0, math.floor(tonumber(p.start))) end
	if (dropped or 0) > 0 then log("companies: " .. dropped .. " member(s) written twice in a company dropped (a registry saved by 0.5.1 on one PC)") end
	log("companies: player '" .. tostring(p.key) .. "' plays company " .. c.id .. (isNew and " (new)" or " (known)") .. " colour " .. tostring(c.color))
	-- The company this join gave, for the interface of this game, which waits for it (see pumpCompanies): its copy of the
	-- registry is read once per frame, and the frame that sent the join still showed the registry from before it. Known by the
	-- token of that send (a.coTok, this game's own), else by the act's number and time; the last 8 are kept.
	st.co.joined = type(st.co.joined) == "table" and st.co.joined or {}
	st.co.joined[#st.co.joined + 1] = { k = a.coTok or (tostring(a.uid) .. "@" .. tostring(a.at)), id = c.id }
	while #st.co.joined > 8 do table.remove(st.co.joined, 1) end
	if recolor then pcall(SIM.coRecolor, st, c, false) end
	installSimPlayer(st)
end

-- an action's identity across the queue: its number and its stamp (the numbers start again after a resynchronisation,
-- at a later game time); none for checkpoints and company joins
local function doneKey(a)
	if a.uid and a.at and a.fn ~= "mpfCoJoin" then return tostring(a.uid) .. "@" .. tostring(a.at) end
	return nil
end

-- (0.7.13, #168: lukas' game, 2026-11-08 22:26: Philipp coloured 8 vehicles, stamped for a step after the pause point lukas had just
-- asked for, then sold them in the pause; the paused sale was applied at once in its turn and the colours after the pause, on the
-- ids lukas' paused builds had taken meanwhile: the game stopped) An action of p's player still waiting in the queue that this
-- player made before p: by its load first (ep, older first; none: older), then by its number. Not a checkpoint, a company join, a
-- build, nor a rank taken (the queue's own path, PG.take, has no paused form). See G.pullHold
SIM.pullable = function(a, p)
	if type(a) ~= "table" or type(p) ~= "table" or a.origin == nil or a.origin ~= p.origin or a.kind == "hash" or a.fn == "mpfCoJoin" or a.native then return false end
	if a.fn == "makeScriptingSendEventCmd" and type(a.args) == "table" and a.args[3] == "applyLevel" then return false end
	local ea, ep = tonumber(a.ep) or 0, tonumber(p.ep) or 0
	if ea ~= ep then return ea < ep end
	return (tonumber(a.oseq) or 0) < (tonumber(p.oseq) or 0)
end
-- (the interface asks for them, for its paused action p: in the queue's order, after every queue event it sent before; each stays
-- in the queue until the interface applies it, see SIM.unqueue)
-- (0.7.13: not one this simulation's next update applies itself at now, the game standing: due by simApplyDue's rule, its one
-- purchase per step included (a purchase held back by it is pulled). A late earlier action queued in the same command list as
-- the question was pulled too and applied twice, on this game only: by that update, then by the interface. That update comes
-- before anything the interface sends once it read the answer, so the order stays: it, the pulled ones, the paused action. No
-- time given: every one, as before)
SIM.ptPull = function(st, p, now)
	local got, stays, nStay, q, bought = {}, {}, 0, {}, false
	if type(now) == "number" then
		for _, x in ipairs(st.q or {}) do q[#q + 1] = x end
		table.sort(q, before)
		local oldRule = os.getenv("MPFEVER_OLDBUY") == "1"
		for _, x in ipairs(q) do
			local buy = x.fn == "makeVehicleBuyCmd"
			if type(x.at) == "number" and x.at <= now and not (buy and (bought or (not oldRule and st.buyAt and st.buyAt >= now))) then
				if buy then bought = true end
				if SIM.pullable(x, p) then stays[x] = true; nStay = nStay + 1 end
			end
		end
	end
	for _, x in ipairs(st.q or {}) do if not stays[x] and SIM.pullable(x, p) then got[#got + 1] = C.copy(x) end end
	table.sort(got, before)
	st.pulled = { tok = p.tok, uid = p.uid, list = got }
	if #got > 0 then log("ORDER: " .. #got .. " action(s) of " .. tostring(p.origin) .. " still in the queue go before its paused action " .. tostring(p.uid)) end
	if nStay > 0 then
		log("ORDER: " .. nStay .. " action(s) of " .. tostring(p.origin) .. " due at t=" .. tostring(now) .. " left to the simulation's own update (not pulled), before its paused action " .. tostring(p.uid))
	end
end
-- (one of them handed to the engine by the interface, in the same command list: out of the queue, and known as applied)
SIM.unqueue = function(st, p, now)
	if type(p) ~= "table" or p.dk == nil then return end
	local keep = {}
	for _, x in ipairs(st.q or {}) do if doneKey(x) ~= p.dk then keep[#keep + 1] = x end end
	st.q = keep
	st.doneUid = st.doneUid or {}
	st.doneUid[p.dk] = now
end

-- (0.6.11, #122) a depot toll an action paid (its result's toll, see the owner guard of executeActionOnce), kept in the registry
-- the caller saves: what this company paid to the depot's (the window's "Paid to ..."), and both companies' toll totals (the
-- window's "Tolls: earned, paid", the track tolls' only before)
SIM.noteDepotToll = function(reg, t)
	if type(reg) ~= "table" or type(t) ~= "table" or not (tonumber(t.fee) and tonumber(t.fee) > 0) then return false end
	local fee = math.floor(tonumber(t.fee))
	local eco = C.eco()
	if eco and eco.notePaid then eco.notePaid(reg, t.from, t.to, "d", fee) end
	reg.tollIncome = reg.tollIncome or {}
	reg.tollExpense = reg.tollExpense or {}
	reg.tollIncome[tostring(t.to)] = (reg.tollIncome[tostring(t.to)] or 0) + fee
	reg.tollExpense[tostring(t.from)] = (reg.tollExpense[tostring(t.from)] or 0) + fee
	return true
end

local function simApplyDue(state)
	local st = state:get() or {}
	R.CO = st.co
	local now = gameTime()
	local changed = false
	if REFUND.on and REFUND.book(st, now) then changed = true end
	-- (the replays of an earlier game time are all applied: their town statistics against their builders', see SIM.townStats)
	if st.rstats then
		local okT, closed = pcall(SIM.townDue, st, now, false)
		if okT and closed then changed = true end
	end
	-- each company's rank, four times a game month (mpfever_progression.lua)
	if st.co and st.co.mode == "separate" then
		local PG = C.progression()
		local okG, ch = pcall(function() return PG and PG.update(st, api, ug_require, log) end)
		if okG and ch then changed = true elseif not okG then log("ranks: " .. tostring(ch)) end
	end
	local q = st.q or {}
	-- The queue is saved with the game. At the first step after a load, an action whose time has passed without being
	-- applied (no other kind is left behind: a due action leaves the queue before it runs) belongs to the session the
	-- savegame was made in: a vehicle sold by such an action as the world loaded crashed the game at every load (« it !=
	-- components.end() » in UI::CSelector, issue #84, a 0.4.5 savegame). Every game loads the same file and drops the same
	-- actions. Purchases waiting for their step (one per step, a.spread) are kept. MPFEVER_KEEPSTALE=1: as before
	if not SIM.loadChecked then
		SIM.loadChecked = true
		-- (the names of the savegame as every game loaded it: the first check sends what changed since, see R.nameSeed; on
		-- every game, the names its first check counts)
		R.namesStore = st
		pcall(R.nameSeed, not K.nameSyncOn())
		R.namesStore = nil
		if os.getenv("MPFEVER_NAMESSTATE") ~= "0" then changed = true end
		if os.getenv("MPFEVER_KEEPSTALE") ~= "1" then
			local kept, gone = {}, {}
			for _, a in ipairs(q) do
				if type(a.at) == "number" and a.at < now and not (a.fn == "makeVehicleBuyCmd" and a.spread) then
					gone[#gone + 1] = tostring(a.uid) .. " " .. tostring(a.fn or a.kind) .. " for t=" .. a.at
				else
					kept[#kept + 1] = a
				end
			end
			if #gone > 0 then
				log("loaded: " .. #gone .. " action(s) of the savegame's session past their time, not applied (now t=" .. now .. "): " .. table.concat(gone, ", "))
				st.q, q, changed = kept, kept, true
			end
		end
	end
	if #q > 0 then
		table.sort(q, before)
		-- the due actions leave the queue before any of them runs: a state saved while one runs (or an event handled
		-- meanwhile) never holds them again (a player's purchase was once applied three times on the host)
		-- (one vehicle purchase per game step, not per call: this function also runs while the game time stands still, at a
		-- held build, at the barrier or behind a terrain tool, and a game standing still then created several vehicles at one
		-- step that a running game created one step apart: other ids, the games drifted apart, issue #35. The step of the last
		-- purchase is part of the state saved with the game, so every game applies the same rule after a reload)
		local due, keep, bought = {}, {}, false
		local oldRule = os.getenv("MPFEVER_OLDBUY") == "1"   -- (tests: the rule of 0.3.9 and before, one purchase per call)
		for _, a in ipairs(q) do
			local buy = a.fn == "makeVehicleBuyCmd"
			if a.at <= now and not (buy and (bought or (not oldRule and st.buyAt and st.buyAt >= now))) then
				if buy then st.buyAt = now; bought = true end
				due[#due + 1] = a
			else
				if buy and a.at <= now then a.spread = true end
				keep[#keep + 1] = a
			end
		end
		st.q = keep
		st.results = st.results or {}
		st.bind = st.bind or {}
		st.doneUid = st.doneUid or {}
		for uid, t in pairs(st.doneUid) do if t < now - 600 * STEP then st.doneUid[uid] = nil end end
		for _, a in ipairs(due) do
			changed = true
			local dk = doneKey(a)
			if dk and st.doneUid[dk] then
				log("action " .. tostring(a.uid) .. " " .. tostring(a.fn) .. " already applied at t=" .. st.doneUid[dk] .. ": skipped")
			else
				if dk then st.doneUid[dk] = now end
				if a.kind == "hash" then
					local c0 = os.clock()
					REFUND.list = st.rcost
					local okA, auth = pcall(authValues, st.co)
					local nameSync = K.nameSyncOn()
					if nameSync then R.nameCollect = {} end
					R.namesStore = st
					SDUMP.forceWorld = a.world == true
					st.hash = { n = a.n, parts = simHash(terrainSigAt(st, now), st.co, a.n, st.buildIds, now), cost = os.clock() - c0, auth = okA and auth or nil }
					SDUMP.forceWorld = nil
					R.namesStore = nil
					if nameSync then
						local col = R.nameCollect
						R.nameCollect = nil
						if col and next(col) ~= nil then st.hash.names = R.nameChanges(col) end
					end
					st.authOwn = st.authOwn or {}
					st.authOwn[#st.authOwn + 1] = { n = a.n, auth = okA and auth or nil }
					while #st.authOwn > 10 do table.remove(st.authOwn, 1) end
					-- (0.7.11, #147) the host's values for this checkpoint that came before it: applied now
					if st.authEarly and okA then
						local keepE = {}
						for _, e in ipairs(st.authEarly) do
							if e.n == a.n and not (st.authDone and st.authDone[a.n]) then
								log("host authority: checkpoint " .. tostring(a.n) .. " of the host came before this game took it: applied now")
								correctMoney(auth, e, a.n, api.cmd.sendCommand, st.co)
								st.authDone = st.authDone or {}
								st.authDone[a.n] = true
							elseif e.n > a.n then keepE[#keepE + 1] = e end
						end
						st.authEarly = #keepE > 0 and keepE or nil
					end
					-- (the corrected checkpoints remembered for the last 20)
					if st.authDone then for k, _ in pairs(st.authDone) do if k < a.n - 20 then st.authDone[k] = nil end end end
				elseif a.fn == "mpfCoJoin" then
					local okc, errc = pcall(coApply, st, a)
					if not okc then log("companies: " .. tostring(a.fn) .. " failed: " .. tostring(errc)) end
				elseif a.fn == "makeScriptingSendEventCmd" and type(a.args) == "table" and a.args[3] == "applyLevel"
					and (a.args[2] == "Companies" or a.args[2] == "Company") and st.co and C.progression() and C.progression().multi(st.co) then
					-- a company takes a rank in the company window: its own rank (mpfever_progression.lua), the same on every
					-- game; the savegame's company also takes it in the game's own state (kept when it is alone again)
					local PG = C.progression()
					local co = a.co or 1
					local level = type(a.args[4]) == "table" and tonumber(a.args[4].level) or nil
					local okR, why = PG.take(st.prog, st.co, co, level)
					log("ranks: company " .. tostring(co) .. " takes rank " .. tostring(level) .. ": " .. (okR and "done" or tostring(why)))
					st.results = st.results or {}
					st.results[#st.results + 1] = { tok = a.tok, id = a.id, uid = a.uid, fn = a.fn, success = okR, err = (not okR) and why or nil, at = now }
					while #st.results > 40 do table.remove(st.results, 1) end
					if okR and co == 1 then
						state:set(st)
						pcall(executeAction, a, api.cmd.sendCommand, false, st.bind)
						st = state:get() or st
					end
				elseif coIsLoanEvent(st, a) then
					local okc, errc = pcall(coApply, st, a)
					if not okc then log("companies: loan event failed: " .. tostring(errc)) end
					st.results = st.results or {}
					st.results[#st.results + 1] = { tok = a.tok, id = a.id, uid = a.uid, fn = a.fn, success = true, at = now }
					while #st.results > 40 do table.remove(st.results, 1) end
				else
					if a.at < now and a.spread then
						-- (a purchase that waited for the one before it: the same step on every game, not a late action, #34)
						log("action " .. tostring(a.uid) .. " for t=" .. a.at .. " applied at " .. now .. ": one purchase per step")
					elseif a.at < now then
						log("LATE action " .. tostring(a.uid) .. " for t=" .. a.at .. " applied at " .. now .. " (" .. ((now - a.at) / STEP) .. " step(s) late)")
						st.late = (st.late or 0) + 1
					end
					-- mark the replay so that onPreBuildProposal does not ship it again
					if C.makesProposal(a.fn) then
						st.replay = { at = now, n = ((st.replay and st.replay.at == now) and st.replay.n or 0) + 1 }
						-- (and what it builds: the engine's second application of the same build is not shipped either)
						if a.fn == "makeWorldBuildProposalCmd" then
							if not (st.replaySigs and st.replaySigs.at == now) then st.replaySigs = { at = now, list = {} } end
							local okg, sig = pcall(C.buildSig, type(a.args) == "table" and a.args[1] or nil)
							if okg and sig then st.replaySigs.list[#st.replaySigs.list + 1] = sig end
						end
					end
					state:set(st)
					-- (0.6) what the game options' modules keep of it, before its references are translated (nothing while no option is on)
					SIM.featDg = nil
					if SIM.featOn then
						local okD, dg = pcall(SIM.featDigests, st, a)
						if okD then SIM.featDg = dg end
					end
					SIM.actor = (st.co and a.co) and CO.entityOf(st.co, a.co) or nil
					local okx, r = pcall(executeAction, a, api.cmd.sendCommand, false, st.bind)
					SIM.actor = nil
					if not okx then error(r) end
					st = state:get() or st
					if r.toll and SIM.noteDepotToll(st.co, r.toll) then changed = true end
					-- (0.7.7, issue #133: what the rebuilt form builds, when it is not what was shipped; the engine applies it after
					-- this script's update, see C.rebuiltSig)
					if r.rebuiltSig then
						SIM.addReplaySig(st, now, r.rebuiltSig)
						r.rebuiltSig = nil
						changed = true
					end
					-- (not replayable here: no build of it comes, the count above is taken back. Else the player's own next
					-- build in this step was taken as this replay and never shipped)
					if C.makesProposal(a.fn) and not r.success and st.replay and st.replay.at == now and st.replay.n > 0 then
						st.replay.n = st.replay.n - 1
					end
					-- (0.6) the game options' modules hear the action and the engine's verdict, on every game at this step (nothing
					-- while no option is on, see SIM.featOn)
					if SIM.featOn then
						local okF, errF = pcall(SIM.featAction, st, a, r.success == true)
						if not okF then log("options: onAction failed: " .. tostring(errF)) end
						SIM.featDg = nil
					end
					r.at = now
					if r.created then st.bind = st.bind or {}; st.bind[r.created.key] = r.created.e end
					if r.watch then
						st.watches = st.watches or {}
						st.watches[#st.watches + 1] = r
					else
						st.results = st.results or {}
						st.results[#st.results + 1] = r
						while #st.results > 40 do table.remove(st.results, 1) end
					end
				end
			end
		end
	end
	-- entities created one or more steps after their command (vehicle purchases)
	if st.watches and #st.watches > 0 then
		local keepW = {}
		for _, r in ipairs(st.watches) do
			local w = r.watch
			-- (steps of game time: this runs while the game stands still too, #35)
			if w.lastT ~= now then w.steps = w.steps + 1; w.lastT = now end
			local seen = {}
			for _, e in ipairs(w.before) do seen[e] = true end
			local created = nil
			pcall(function()
				local function consider(e) if not seen[e] and (created == nil or e > created) then created = e end end
				if w.kind == "LINE" then
					for _, e in ipairs(api.engine.system.lineSystem.getLines()) do consider(e) end
				else
					for _, e in ipairs(R.entitiesWith("TRANSPORT_VEHICLE")) do consider(e) end
				end
			end)
			if created or w.steps >= 10 then
				r.watch = nil
				if created then
					r.created = { key = w.key, e = created }
					r.entities = { { created, 0 } }
					r.data = (w.kind == "LINE") and { resultEntity = created } or { resultVehicleEntity = created }
					st.bind = st.bind or {}
					st.bind[w.key] = created
				elseif w.fn == "makeVehicleReplaceCmd" then
					-- (a replacement is made when the vehicle reaches a depot, later: not a refusal; issue #47 counted it as one
					-- on every game)
				else
					r.success = false
					r.err = "created entity not found"
					-- (0.7.13, #148: whether the buyer's money was why, see C.buyWhy; a watch of 0.7.12's save has no figures.
					-- MPFEVER_BUYMONEY=0: as before)
					if os.getenv("MPFEVER_BUYMONEY") ~= "0" and w.money then
						-- (the fee as tollFee, r.toll left as the owner guard's table, see the callback in executeActionOnce)
						r.price, r.balance, r.tollFee = w.money.price, w.money.balance, w.money.toll
						if C.buyWhy(w.money) then r.why = "money" end
					end
				end
				log("action " .. tostring(r.uid) .. " result after " .. w.steps .. " step(s): " .. (created and ("entity " .. created)
					or (w.fn == "makeVehicleReplaceCmd" and "nothing created yet (the replacement is made at a depot)"
						or ("nothing created" .. ((w.money and os.getenv("MPFEVER_BUYMONEY") ~= "0") and C.buyNote(w.money) or "")))))
				st.results = st.results or {}
				st.results[#st.results + 1] = r
			else
				keepW[#keepW + 1] = r
			end
		end
		st.watches = keepW
		changed = true
	end
	installSimPlayer(st)
	if st.pauseAt and now >= st.pauseAt and not st.pausedAt then
		st.pausedAt = now
		api.cmd.sendCommand(api.cmd.makeGameSetSpeedCmd(0))
		changed = true
	end
	if changed then state:set(st) end
end

-- Deterministic math.random for the game mechanics: a draw depends only on the game time, the place in the code that draws
-- (file and line) and how many draws that place made at this game time, whatever else drew before. One count for every
-- draw of the state was not enough: something drew at every frame of a pause, as many times as each machine showed frames
-- (81 draws before a player's three loans at one game time, issue #51), and every later draw of that game time, the loans'
-- delays among them, differed between games. math.randomseed(n) (the construction scripts seed from their parameters) starts
-- that place's draws from n until the game time changes.
-- (one table: see SDUMP)
local DET = {}
local function installRandom()
	if DET.random and math.random == DET.random then return end
	local lastT, counts, seeds = -1, {}, {}
	local function mix(h)
		for _ = 1, 3 do
			-- 32-bit multiply in doubles (exact: each partial product stays below 2^53), then fold the high bits down
			local hi, lo = math.floor(h / 65536), h % 65536
			h = ((hi * 2246822519) % 65536 * 65536 + lo * 2246822519) % 4294967296
			h = (h + math.floor(h / 8192)) % 4294967296
		end
		return h
	end
	local function now()
		local okT, t = pcall(gameTime)
		t = okT and t or 0
		if t ~= lastT then lastT, counts, seeds = t, {}, {} end
		return t
	end
	-- (the caller's file and line; level 3: this function, DET.random or DET.seed, their caller. The file's name only: the folders
	-- of the game and of the mods differ between machines)
	local getinfo = type(debug) == "table" and debug.getinfo or nil
	local function where()
		local info = getinfo and getinfo(3, "Sl")
		if not info then return "?" end
		local src = tostring(info.source):gsub("\\", "/"):match("([^/]*)$")
		return src .. ":" .. tostring(info.currentline)
	end
	local function placeHash(s)
		local h = 2166136261
		for i = 1, #s do h = ((h % 16777216) * 16777619 + s:byte(i) * 4099) % 4294967296 end
		return h
	end
	DET.random = function(m, k)
		local t = now()
		local key = where()
		local file = key:match("^(.*):%-?%d+$") or key
		local sd = seeds[file]
		local n
		local h
		if sd then
			-- seeded: the place's file draws in turn from its seed
			sd.n = sd.n + 1
			h = mix((sd.seed + sd.n * 2654435769) % 4294967296)
		elseif DET.ctxCounts then
			-- (0.9.6, #470) inside a game script's event, or a callback of a command it sent (see DET.wrapEventDraws): counted from
			-- that event only, the same in every Lua state of the simulation
			n = (DET.ctxCounts[key] or 0) + 1
			DET.ctxCounts[key] = n
			h = mix((t % 4294967296 + n * 2654435769 + placeHash(key) + (DET.ctxHash or 0)) % 4294967296)
		else
			n = (counts[key] or 0) + 1
			counts[key] = n
			h = mix((t % 4294967296 + n * 2654435769 + placeHash(key)) % 4294967296)
		end
		local x = h / 4294967296
		if m == nil then return x end
		if k == nil then m, k = 1, m end
		return m + math.floor(x * (k - m + 1))
	end
	local origSeed = (DET.seed and math.randomseed == DET.seed) and DET.origSeed or math.randomseed
	DET.origSeed = origSeed
	-- (0.8.6, #279 research: the game's own math.random, kept for the autotest farmdraw)
	if math.random ~= DET.random then DET.origRandom = math.random end
	DET.seed = function(s)
		now()
		local key = where()
		local file = key:match("^(.*):%-?%d+$") or key
		s = tonumber(s) or 0
		seeds[file] = { seed = mix(math.floor(s) % 4294967296), n = 0 }
		pcall(origSeed, s)
	end
	math.random = DET.random
	math.randomseed = DET.seed
	DET.hashKey = placeHash
	log("deterministic math.random installed")
end

-- (0.9.6, #470: Hansen's session, 2026-11-21: ChristianHansen's loans of a pause, Obtain, Repay and Obtain at one game time; the
-- loans' state differed and the games reloaded, twice. Reproduced by the autotest loanseq: script:loan apart after the pause.) The
-- game's loan script draws a loan's delay (cooldownUntil, 4 to 8 months) in the callback of the journal command its Obtain event
-- sends. The simulation runs in two Lua states, one per state of the world, taken in turn from one batch to the next; each has its
-- own counts of the draws (see installRandom), and in a pause the game time stays the same while each machine takes its states in
-- its own rhythm. The second loan's delay was the place's first draw on one game, its second on the other (the host drew
-- 96789070 twice, the client 96789070 then 96538587). Now the draws of that script's event, and of the callbacks of the commands
-- it sends there, are counted from the event alone (its script, id and name in the draw), whatever state runs it. Only the game's
-- loan script (DET.EVENT_SCRIPTS); once per Lua state. MPFEVER_DETEVENT=0: as before
DET.EVENT_SCRIPTS = { ["::/game_mechanics/finance/loan.script"] = true }
function DET.ctxEnter(key)
	local prev = { DET.ctxCounts, DET.ctxHash }
	DET.ctxCounts = {}
	DET.ctxHash = DET.hashKey and DET.hashKey(key) or 0
	return prev
end
function DET.ctxLeave(prev)
	DET.ctxCounts, DET.ctxHash = prev[1], prev[2]
end
-- fn(...) run inside the context key; errors go on after the context is left
function DET.inCtx(key, fn, ...)
	local prev = DET.ctxEnter(key)
	local r = table.pack(pcall(fn, ...))
	DET.ctxLeave(prev)
	if not r[1] then error(r[2], 0) end
	return table.unpack(r, 2, r.n)
end
function DET.wrapEventDraws()
	if os.getenv("MPFEVER_DETEVENT") == "0" or type(game) ~= "table" or not C.ACTIVE then return end
	for k in pairs(DET.EVENT_SCRIPTS) do
		local v = game[k]
		if type(v) == "table" and type(v.handleEvent) == "function" and not v.__mpfDetEv then
			v.__mpfDetEv = true
			local orig = v.handleEvent
			v.handleEvent = function(u, st, src, id, name, param, ...)
				if not (DET.random and math.random == DET.random) then return orig(u, st, src, id, name, param, ...) end
				local key = k .. "|" .. tostring(id) .. "|" .. tostring(name)
				-- (and the kind of loan it is about: loans of several kinds taken at one game time get delays of their own)
				pcall(function() if type(param) == "table" and type(param[1]) == "table" and param[1].type ~= nil then key = key .. "|" .. tostring(param[1].type) end end)
				-- (the callbacks of the commands sent from this event: run in the same context, when the engine answers)
				local sc = nil
				pcall(function() sc = api.cmd.sendCommand end)
				local wrapped = false
				if sc ~= nil then
					wrapped = pcall(function()
						api.cmd.sendCommand = function(command, cb, ...)
							if type(cb) == "function" then
								local cb0 = cb
								cb = function(...) return DET.inCtx(key .. "|cb", cb0, ...) end
							end
							return sc(command, cb, ...)
						end
					end)
				end
				local r = table.pack(pcall(DET.inCtx, key, orig, u, st, src, id, name, param, ...))
				if wrapped then pcall(function() api.cmd.sendCommand = sc end) end
				if not r[1] then error(r[2], 0) end
				return table.unpack(r, 2, r.n)
			end
			log("the draws of " .. k .. "'s events counted from each event")
		end
	end
end

-- (0.7.13, #172, the review of the night's fix) game_time.gs's answer to the calendar's sliders also delays its automatic sky by
-- 60 s times the engine's speed (game_time.script.tl: interruptDelay * speedup), read in the simulation. The engines' speeds differ
-- for a moment around a speed change (the session's speed reaches each game at its own step) or a pause (a game stands at the
-- pause point at its speed while another is at 0), and the delays, part of script:gametime, differed. game_time.gs reads the speed
-- as 1, the factor of a paused or x1 game: its automatic sky resumes 60 game seconds after a slider, at every speed. Only that
-- script, only the GAME_SPEED component; once per Lua state (the wrapper is kept in package.loaded). MPFEVER_SKYSPEED=0: the
-- engine's speed, as before
DET.installSkySpeed = function()
	if os.getenv("MPFEVER_SKYSPEED") == "0" then return end
	local mark = package.loaded["mpfever_skyspeed"]
	if mark ~= nil and api.engine.getComponent == mark then return end
	if type(debug) ~= "table" or type(debug.getinfo) ~= "function" then return end
	local orig, speedType, getinfo = api.engine.getComponent, api.type.ComponentType.GAME_SPEED, debug.getinfo
	local said = false
	local wrapper = function(e, ct, ...)
		local c = orig(e, ct, ...)
		if ct == speedType and c ~= nil then
			local info = getinfo(2, "S")
			if info and tostring(info.source):find("game_time", 1, true) then
				if not said then said = true; log("game_time.gs reads the engine's speed as 1 (it was " .. tostring(c.speedup) .. "), see #172") end
				return setmetatable({ speedup = 1 }, { __index = function(_, k) return c[k] end })
			end
		end
		return c
	end
	local okW = pcall(function() api.engine.getComponent = wrapper end)
	if okW and api.engine.getComponent == wrapper then
		package.loaded["mpfever_skyspeed"] = wrapper
		log("game_time.gs: the speed of its slider delay read as 1 (#172)")
	end
end

-- Mods that rename, recolour or update lines by themselves (Auto Line Namer, Auto Color Lines, Auto Assign Terminals, issue
-- #58): their simulation script runs on every game, but decides on the computer's clock (os.time, os.clock), so each game
-- sent its own commands at its own steps and the line names differed. In a session only the host's commands count: they
-- are written to sim_mods.log, the interface half ships them like a player's (applied at the same step everywhere, the host
-- too), and the other games drop their own. (MPFEVER_MODHOST=0: as before, every game applies its own)
DET.mod = { hostOnly = { makeEntitySetNameCmd = true, makeEntitySetColorCmd = true, makeLineUpdateCmd = true } }

function DET.installModCmds()
	local MODCMD = DET.mod
	if MODCMD.installed or os.getenv("MPFEVER_MODHOST") == "0" or not C.ACTIVE then return end
	local getinfo = type(debug) == "table" and debug.getinfo or nil
	if not getinfo then
		if not MODCMD.warned then MODCMD.warned = true; log("mod commands: debug.getinfo missing, not intercepted") end
		return
	end
	MODCMD.installed = true
	local origSend = api.cmd.sendCommand
	local tags = setmetatable({}, { __mode = "k" })
	for name, _ in pairs(MODCMD.hostOnly) do
		local fn = api.cmd[name]
		if fn ~= nil then
			pcall(function()
				api.cmd[name] = function(...)
					local cmd = fn(...)
					if cmd ~= nil then tags[cmd] = { name = name, args = { n = select("#", ...), ... } } end
					return cmd
				end
			end)
		end
	end
	-- (0.7.11, #158: Julian's game, 2026-11-08 18:33) a mod's own custom entity commands, from its game script on every game
	-- (L-Signalsystem moves its previews when it hears of them, by the ids they have on the game that made them): one that names
	-- no custom entity here (a node of this game's tracks had that id) is not sent, the game stopped on it. Not one of these
	-- commands, or one on a custom entity: as before. MPFEVER_CUSTOMGUARD=0: sent as before
	local ctags = setmetatable({}, { __mode = "k" })
	local customDropped = 0
	if os.getenv("MPFEVER_CUSTOMGUARD") ~= "0" then
		for name, _ in pairs(C.CUSTOM_ENTITY_FNS) do
			local okF, fn = pcall(function() return api.cmd[name] end)
			if okF and fn ~= nil then
				pcall(function()
					api.cmd[name] = function(...)
						local cmd = fn(...)
						if cmd ~= nil then ctags[cmd] = { name = name, e = (...) } end
						return cmd
					end
				end)
			end
		end
	end
	local seen, dropped = {}, 0
	api.cmd.sendCommand = function(cmd, cb, ...)
		local ct = cmd ~= nil and ctags[cmd] or nil
		if ct and (C.ROLE == "host" or C.ROLE == "client") then
			local why = C.notCustomEntity(ct.e)
			if why then
				customDropped = customDropped + 1
				if customDropped <= 5 or customDropped % 100 == 0 then
					log("mod command " .. ct.name .. " on entity " .. tostring(ct.e) .. " not sent: " .. why .. " (x" .. customDropped .. ")")
				end
				if cb then pcall(cb, nil, false, {}) end
				return
			end
		end
		local tag = cmd ~= nil and tags[cmd] or nil
		-- (the first Lua function up the stack: MPFever applies the commands it ships through pcall, a C function)
		local src = ""
		if tag then
			for lv = 2, 12 do
				local info = getinfo(lv, "S")
				if not info then break end
				if info.what ~= "C" then src = tostring(info.source):gsub("\\", "/"); break end
			end
		end
		-- (MPFever's own replays of these commands, and anything not tagged, go to the engine)
		if tag == nil or src:find("mpfever", 1, true) or (C.ROLE ~= "host" and C.ROLE ~= "client") then return origSend(cmd, cb, ...) end
		local file = src:match("([^/]*)$") or src
		local okT, now = pcall(gameTime)
		now = okT and now or 0
		-- (0.7.1, issue #128: a name the entity already has changes nothing: neither shipped nor written down. MPFEVER_MODDEDUP=0:
		-- shipped, as before)
		if tag.name == "makeEntitySetNameCmd" and type(tag.args[2]) == "string" and os.getenv("MPFEVER_MODDEDUP") ~= "0" then
			local okN, same = pcall(function()
				local nc = api.engine.getComponent(tag.args[1], api.type.ComponentType.NAME)
				return nc ~= nil and nc.name == tag.args[2]
			end)
			if okN and same then
				if cb then pcall(cb, nil, true, {}) end
				return
			end
		end
		if not seen[file .. tag.name] then
			seen[file .. tag.name] = true
			log("mod command " .. tag.name .. " from " .. file .. " (" .. src:sub(1, 120) .. ") at t=" .. tostring(now) .. ": "
				.. (C.ROLE == "host" and "shipped from the host's game" or "dropped here, the host's game sends it"))
		end
		if C.ROLE == "host" then
			local okm, margs = pcall(function()
				local r = { n = tag.args.n }
				for i = 1, tag.args.n do r[i] = C.marshal(tag.args[i]) end
				return r
			end)
			if not okm then
				log("mod command " .. tag.name .. " from " .. file .. " cannot be shipped (" .. tostring(margs) .. "): applied here only (desync risk)")
				return origSend(cmd, cb, ...)
			end
			C.appendFile(C.DIR .. BS .. "sim_mods.log", C.line("mod_req", { fn = tag.name, args = margs, mod = file, t = now }))
		else
			dropped = dropped + 1
			if dropped % 200 == 0 then log("mod commands dropped here so far: " .. dropped) end
		end
		if cb then pcall(cb, nil, true, {}) end
	end
	log("mod commands intercepted in the simulation (" .. C.ROLE .. ")")
end

-- (0.7.1, issue #126) A town's pollution rating comes from the engine's emission grid (api.engine.util.town.getTownEmissionDB),
-- whose sums are made on the engine's thread pool and come out a little different on PCs of other thread counts (32 and 24
-- threads: 0.7808833144 here, 0.7808838594 there for the same town, the same step). The towns' script keeps the rating in its
-- state (cachedRatings.pollution), and the checks found "script:towns" apart: 11 reloads in one session, 2 towns of 21 each
-- time. The rating is kept in steps of 1/64 (rating.getRating of town_util, which the towns' script and its parallel helper
-- call): the same on every game unless two games fall on either side of a step (about once in 3600 computations of a town
-- whose grid differs). Pollution keeps its effect on the towns (MPFever turned it off before 0.6.9: the players asked for it
-- back). In a session only. MPFEVER_POLLUTIONQ=0: the engine's value as it comes, as before; MPFEVER_POLLUTIONQ=<n>: steps of
-- 1/n
-- (0.7.5) The noise and traffic ratings drift the same way. Noise comes from the same emission grid
-- (town_util.getRatingNoise), and traffic from the engine's traffic speed map (getRatingTraffic,
-- api.engine.util.town.computeTownsTrafficSpeedMap). On 2026-11-07 at 08:41, on a dedicated server (16 threads) and a
-- player's PC (32 threads), town 18 had noise 0.6701461792 here and 0.6701197306 there, and traffic 0.9849569798 here and
-- 0.9851356149 there. Every other measure was identical (vehicles and their positions, persons, lines, streets, money),
-- and the checks reloaded the game on "script:towns". Both ratings are kept in steps of 1/64 too (43/64 and 63/64 for
-- these values). MPFEVER_NOISEQ / MPFEVER_TRAFFICQ = 0: the engine's value, as before; = <n>: steps of 1/n.
DET.townQ = function(var)
	local v = os.getenv(var or "MPFEVER_POLLUTIONQ")
	if v == "0" then return nil end
	local n = tonumber(v or "")
	return (n and n >= 2) and math.floor(n) or 64
end
DET.quantRating = function(v, q)
	if type(v) ~= "number" or v ~= v or not q then return v end
	return math.floor(v * q + 0.5) / q
end
DET.townRatingList = {
	{ fn = "getRatingPollution", key = "pollution", var = "MPFEVER_POLLUTIONQ", mark = "__mpfPollution" },
	{ fn = "getRatingNoise", key = "noise", var = "MPFEVER_NOISEQ", mark = "__mpfNoise" },
	{ fn = "getRatingTraffic", key = "traffic_congestion", var = "MPFEVER_TRAFFICQ", mark = "__mpfTraffic" },
}
function DET.installTownRatings()
	if DET.townRatings or not C.ACTIVE then return end
	DET.townRatings = true
	local tu
	for _, path in ipairs({ "/game_mechanics/towns/town_util.tl", "::/game_mechanics/towns/town_util.tl" }) do
		local ok, m = pcall(ug_require, path)
		if ok and type(m) == "table" and type(m.getRatingPollution) == "function" then tu = m break end
	end
	if not tu then log("town ratings: the towns' module is not reachable, pollution, noise and traffic as the engine computes them (desync risk)") return end
	local said = {}
	for _, r in ipairs(DET.townRatingList) do
		local q = DET.townQ(r.var)
		if not q then
			said[#said + 1] = r.key .. " as the engine computes it (" .. r.var .. "=0)"
		elseif type(tu[r.fn]) ~= "function" then
			said[#said + 1] = r.key .. " not found (as the engine computes it)"
		else
			if not tu[r.mark] then
				local orig = tu[r.fn]
				tu[r.mark] = orig
				tu[r.fn] = function(...) return DET.quantRating(orig(...), q) end
			end
			local fn = r.fn
			local okG, same = pcall(function() return tu.GetRating(r.key).getRating == tu[fn] end)
			said[#said + 1] = r.key .. " kept in steps of 1/" .. q .. (okG and same and "" or " (the towns' ratings list was not seen using it)")
		end
	end
	log("town ratings: " .. table.concat(said, ", "))
end

-- A build replayed here for another player is announced by the engine to every script as made by a player (the replays
-- pass playerInitiated, as the tools do). Mods that answer a player's build with builds of their own (Auto Signals adds
-- signals after a signal is placed) then did it on every game, and each game shipped its own: the signals were built
-- several times. The mods' scripts (not the game's own, whose town reputation counts replayed builds too) are told that
-- such a build was not made by a player here. (MPFEVER_MODEVENTS=0: not changed)
function DET.wrapModEvents()
	if os.getenv("MPFEVER_MODEVENTS") == "0" or type(game) ~= "table" or not C.ACTIVE then return end
	for k, v in pairs(game) do
		if type(k) == "string" and type(v) == "table" and type(v.handleEvent) == "function" and not v.__mpfEv
			and k:sub(1, 3) ~= "::/" and not k:find("mpfever", 1, true) then
			v.__mpfEv = true
			local orig = v.handleEvent
			v.handleEvent = function(u, st, src, id, name, param, ...)
				if name == "onPostBuildProposal" and SIM.replayBuildAt ~= nil and type(param) == "table" and param[4] then
					local okT, now = pcall(gameTime)
					if okT and now == SIM.replayBuildAt then
						local p2 = {}
						for i, x in pairs(param) do p2[i] = x end
						p2[4] = false
						SIM.modEvTold = (SIM.modEvTold or 0) + 1
						if SIM.modEvTold <= 10 then log("replayed build at t=" .. tostring(now) .. " announced to " .. k .. " as not made by a player here") end
						return orig(u, st, src, id, name, p2, ...)
					end
				end
				return orig(u, st, src, id, name, param, ...)
			end
			log("mod script events watched: " .. k)
		end
		-- (0.8.3, #228) The game's landmarks script rebuilds a landmark at its level from its update: a new arena is rebuilt at
		-- once. On the game that replays another player's build, the game stands at the build's time and the engine calls the
		-- update with dt 0 there: the rebuild went in the same step, before the step's systems; on the builder's game, which did
		-- not stand, it went in the next step's scripts, after the animals. The animals took the freed entity id first on one game
		-- only, and from then on the ids, the people and the towns differed (Knight-HD's arena, 2026-11-11, step 390012). Its
		-- update is called with the steps only, the same step on every game. MPFEVER_LANDMARKDT0=1: every call, as before
		if k == "::/landmarks/landmarks.script" and type(v) == "table" and type(v.update) == "function" and not v.__mpfLmDt
			and os.getenv("MPFEVER_LANDMARKDT0") ~= "1" then
			v.__mpfLmDt = true
			local origL = v.update
			v.update = function(u, st, dt, ...)
				if dt == 0 and (C.ROLE == "host" or C.ROLE == "client") then
					SIM.lmDt0 = (SIM.lmDt0 or 0) + 1
					return
				end
				return origL(u, st, dt, ...)
			end
			log("the game's landmarks script: update called with the steps only")
		end
		-- (0.9.0, #425) The game's contracts script (subventions) ends a contract in its update, at the game time of that call: a
		-- contract "connect two towns" is reached by an event of the line (OnStartedLineUsage), and the next update completes it, pays
		-- its reward and doubles the line's ticket prices. A game standing at the step of another player's replayed line change got that
		-- update with dt 0 at once and completed the contract at that step; the game that did not stand completed it in the next
		-- step's update. The two games kept other completion times ("script:subventions", Flubi and lulei: a resync, 2026-11-18).
		-- Its update is called with the steps only in a session, as the landmarks script's: every game completes a contract at the
		-- same step. MPFEVER_SUBDT0=1: every call, as before
		if k == "::/game_mechanics/subventions/subventions.script" and type(v) == "table" and type(v.update) == "function"
			and not v.__mpfSubDt and os.getenv("MPFEVER_SUBDT0") ~= "1" then
			v.__mpfSubDt = true
			local origS = v.update
			v.update = function(u, st, dt, ...)
				if dt == 0 and (C.ROLE == "host" or C.ROLE == "client") then
					SIM.subDt0 = (SIM.subDt0 or 0) + 1
					return
				end
				return origS(u, st, dt, ...)
			end
			log("the game's contracts script: update called with the steps only")
		end
		-- (0.9.1, #150 test N1) The game's company growth script keeps, as the savegame company's experience, the highest world
		-- population it has seen (company_growth.script.tl: "if numResidents > experience then experience = numResidents"), counted at
		-- every call of its update, dt 0 too. A game standing at a stop point got calls with dt 0 between the steps and counted the
		-- population at moments the other game never looked at: test N1 (2026-11-19, Test Leawood, the client held at random),
		-- "script:progression" differed at check 173, experience 25159 on the client and 25156 on the host, alike again at the next
		-- check once the population grew past it; a population that fell back would have kept it (another rank on one game, other
		-- ticket prices, other money). Its update is called with the steps only in a session, as the contracts' and the landmarks'.
		-- MPFEVER_GROWTHDT0=1: every call, as before
		if k == "::/game_mechanics/company/company_growth.script" and type(v) == "table" and type(v.update) == "function"
			and not v.__mpfGrowDt and os.getenv("MPFEVER_GROWTHDT0") ~= "1" then
			v.__mpfGrowDt = true
			local origG = v.update
			v.update = function(u, st, dt, ...)
				if dt == 0 and (C.ROLE == "host" or C.ROLE == "client") then
					SIM.growthDt0 = (SIM.growthDt0 or 0) + 1
					return
				end
				return origG(u, st, dt, ...)
			end
			log("the game's company growth script: update called with the steps only")
		end
		-- (0.8.6, Elias, #276) "Deutsche Signale" (tf3_signale_de_1): after every load its engine sweeps the lamps no signal keeps,
		-- 400 entities an evaluation at most but stopping once 2 ms of the PC's clock have gone (its CLOCK, os.clock): each PC
		-- finished at another step, destroyed the orphan lamps at other steps, and the freed ids went to other entities (a resync a
		-- few minutes after the start). Its CLOCK is made the clock it uses when os.clock is missing (always 0): every game sweeps
		-- 400 entities an evaluation. MPFEVER_SIGNALECLOCK=0: as before
		if type(k) == "string" and k:find("de_signal_engine", 1, true) and type(v) == "table" and type(v.update) == "function"
			and not v.__mpfClock and os.getenv("MPFEVER_SIGNALECLOCK") ~= "0" then
			v.__mpfClock = true
			local okC, how = pcall(function()
				if type(debug) ~= "table" or type(debug.getupvalue) ~= "function" or type(debug.setupvalue) ~= "function" then return "no debug library" end
				for i = 1, 255 do
					local name = debug.getupvalue(v.update, i)
					if name == nil then break end
					if name == "CLOCK" then debug.setupvalue(v.update, i, function() return 0 end); return "set" end
				end
				return "no CLOCK in its update"
			end)
			log("Deutsche Signale: its engine's clock " .. ((okC and how == "set") and "is the same on every game now (its clean-up sweeps 400 entities an evaluation)"
				or ("not changed (" .. tostring(how) .. ")")) .. ": " .. k)
		end
		-- (0.7.0) The engine calls the game scripts' update once per step with dt 0.2, and with dt 0 in a batch of no step (a
		-- game standing at a stop point, a pause): how many of those calls a game makes depends on its frames. A mod that works
		-- at every call (Cargo & Passenger Station Range rebuilds two stations per call during an "apply to all") then did more
		-- of its work on one game than on another, and the stations were rebuilt at other steps. A mod's update is called with
		-- the steps only (the game's own scripts are left as they are: skipping their calls made things worse, STANDSKIP).
		-- MPFEVER_MODDT0=1: every call, as before
		if type(k) == "string" and type(v) == "table" and type(v.update) == "function" and not v.__mpfDt
			and k:sub(1, 3) ~= "::/" and not k:find("mpfever", 1, true) and os.getenv("MPFEVER_MODDT0") ~= "1" then
			v.__mpfDt = true
			local origU = v.update
			v.update = function(u, st, dt, ...)
				-- (in a session only: alone, the game runs as it always did)
				if dt == 0 and (C.ROLE == "host" or C.ROLE == "client") then
					SIM.modDt0 = (SIM.modDt0 or 0) + 1
					return
				end
				return origU(u, st, dt, ...)
			end
			log("mod script update called with the steps only: " .. k)
		end
		-- (0.7.15, Elias's wish list: German Trafficlights and German Railroadcrossings split their presets every 15 calls of
		-- postUpdate, which the engine also calls with dt 0 between steps) A mod's postUpdate too is called with the steps only.
		-- MPFEVER_MODPOSTDT0=1: every call, as before
		if type(k) == "string" and type(v) == "table" and type(v.postUpdate) == "function" and not v.__mpfPdt
			and k:sub(1, 3) ~= "::/" and not k:find("mpfever", 1, true) and os.getenv("MPFEVER_MODDT0") ~= "1"
			and os.getenv("MPFEVER_MODPOSTDT0") ~= "1" then
			v.__mpfPdt = true
			local origP = v.postUpdate
			v.postUpdate = function(u, st, dt, ...)
				if dt == 0 and (C.ROLE == "host" or C.ROLE == "client") then
					SIM.modPostDt0 = (SIM.modPostDt0 or 0) + 1
					return
				end
				return origP(u, st, dt, ...)
			end
			log("mod script postUpdate called with the steps only: " .. k)
		end
	end
end

-- Diagnostic (MPFEVER_EVSTEPLOG=1, tests): the step at which the contracts' script receives each engine event ("evstep <name>
-- t=<time> n=<entries>"), to compare two games: does an event reach the scripts at the same step on every game, whatever the
-- engine's batches? (a contract completed one step apart on two games, 2026-10-27, tests 522 and 525)
SIM.evStepInstall = function()
	local sub = type(game) == "table" and game["::/game_mechanics/subventions/subventions.script"]
	if type(sub) ~= "table" or type(sub.handleEvent) ~= "function" or sub.__mpfEvStep then return end
	sub.__mpfEvStep = true
	local oh, ou = sub.handleEvent, sub.update
	local function t()
		local ok, gt = pcall(function() return api.engine.getComponent(api.engine.util.getWorld(), api.type.ComponentType.GAME_TIME).gameTime end)
		return ok and gt or -1
	end
	sub.handleEvent = function(u, st, src, id, name, param, ...)
		if id ~= "Subvention" then log("evstep " .. tostring(name) .. " t=" .. tostring(t()) .. " n=" .. tostring(type(param) == "table" and #param or "-")) end
		return oh(u, st, src, id, name, param, ...)
	end
	if type(ou) == "function" then
		sub.update = function(u, st, dt, ...)
			SIM.evUp = (SIM.evUp or 0) + 1
			if SIM.evUp % 20 == 1 then log("evstep update t=" .. tostring(t()) .. " dt=" .. tostring(dt) .. " #" .. SIM.evUp) end
			return ou(u, st, dt, ...)
		end
	end
	log("evstep: the contracts' script events are logged with their step")
end

-- (probe) how the game's scripts are reached: the global table `game` keeps every script module by its file name
local function contractProbe()
	if SIM.probeDone then return end
	SIM.probeDone = true
	local okg = type(game) == "table"
	local keys = {}
	if okg then
		for k, v in pairs(game) do
			if type(k) == "string" and (k:find("subvention", 1, true) or k:find("notification", 1, true) or k:find("mpfever", 1, true)) then
				local sub = {}
				if type(v) == "table" then for k2, v2 in pairs(v) do sub[#sub + 1] = tostring(k2) .. ":" .. type(v2) end end
				table.sort(sub)
				keys[#keys + 1] = k .. "{" .. table.concat(sub, ","):sub(1, 200) .. "}"
			end
		end
	end
	table.sort(keys)
	log("PROBE game table " .. tostring(okg) .. ": " .. table.concat(keys, " | "):sub(1, 3000))
	if not okg then return end
	local sub = game["::/game_mechanics/subventions/subventions.script"]
	if type(sub) == "table" and type(sub.handleEvent) == "function" and not sub.__mpfProbe then
		sub.__mpfProbe = true
		local oh, ou = sub.handleEvent, sub.update
		sub.handleEvent = function(u, st, src, id, name, param, ...)
			if id == "Subvention" or name == "OnCalcTicketPrice" then
				SIM.subEv = (SIM.subEv or 0) + 1
				if SIM.subEv <= 12 or SIM.subEv % 200 == 0 then log("PROBE subventions handleEvent " .. tostring(id) .. "/" .. tostring(name) .. " #" .. SIM.subEv .. " param " .. C.ser(C.marshal(param)):sub(1, 200)) end
			end
			return oh(u, st, src, id, name, param, ...)
		end
		sub.update = function(...)
			SIM.subUp = (SIM.subUp or 0) + 1
			if SIM.subUp == 1 or SIM.subUp % 600 == 0 then log("PROBE subventions update #" .. SIM.subUp) end
			return ou(...)
		end
		log("PROBE subventions script wrapped")
	end
	for _, path in ipairs({ "::/game_mechanics/subventions/deliver_cargo/deliver_cargo.script", "::/game_mechanics/subventions/deliver_passengers/deliver_passengers.script",
		"::/game_mechanics/subventions/deliver_cargo_town/deliver_cargo_town.script", "::/game_mechanics/subventions/deliver_workers/deliver_workers.script" }) do
		local m = game[path]
		local name = path:match("([^/]+)%.script$")
		local t = type(m) == "table" and m[name]
		if type(t) == "table" and type(t.handleEvent) == "function" and not t.__mpfProbe then
			t.__mpfProbe = true
			local oh = t.handleEvent
			t.handleEvent = function(src, id, ename, param, s, ...)
				SIM.typeEv = (SIM.typeEv or 0) + 1
				if SIM.typeEv <= 6 or SIM.typeEv % 200 == 0 then log("PROBE " .. name .. " handleEvent " .. tostring(id) .. "/" .. tostring(ename) .. " #" .. SIM.typeEv .. " uid " .. tostring(s and s.uid) .. " owner " .. tostring(s and s.mpfOwner)) end
				return oh(src, id, ename, param, s, ...)
			end
			log("PROBE " .. name .. " wrapped")
		end
	end
end

-- Shared stations: the vehicles of a company stopping at a station of another company whose rule is a toll pay the fee set by its
-- owner (per stop), booked to both companies. Every few steps: the lines using such stations, their vehicles' next stop (a vehicle
-- whose next stop moved on has left the stops in between): see mpfever_eco.lua's stationFees (0.5.2; it was here before, it reads
-- the stations' rules there). In the finance window (0.5.0): the line's company pays them as station upkeep of its vehicles'
-- carrier, the station's company earns them as revenue of that carrier (before: one sum per company under « Other »).
-- MPFEVER_FEEOTHER=1: as before.
-- the journal's carrier of a vehicle's carrier (api.type.enum.Carrier, as the game's achievements read it)
SIM.journalCarrier = function(carrier)
	local JC = api.type.JournalEntry.Carrier
	local ok, EC = pcall(function() return api.type["enum"].Carrier end)
	if ok and EC then
		for _, n in ipairs({ "ROAD", "RAIL", "TRAM", "AIR", "WATER" }) do
			if carrier == EC[n] then return JC[n] end
		end
	end
	return JC.OTHER
end
local function chargeShares(st, dt)
	local reg = st.co
	if not (reg and reg.mode == "separate" and #(reg.list or {}) > 1 and dt and dt > 0) then return false end
	-- (on the game time, not on a counter: the simulation may run this script in several Lua states, each with its own counters,
	-- and every game must book the fees at the same steps)
	local stepNo = math.floor(gameTime() / STEP + 0.5)
	if stepNo % 5 ~= 0 then return false end
	-- (the same module on every game: without it, which never happens with MPFever's files in place, no fee is booked anywhere)
	local eco = C.eco()
	if not eco then
		if not SIM.feesNoEco then SIM.feesNoEco = true; log("companies: station fees: mpfever_eco.lua is not loaded, no fee is booked") end
		return false
	end
	local owed, changed = eco.stationFees(st, SIM.ecoEnv(), SIM)
	if #owed == 0 then return changed end
	local JE = api.type.JournalEntry
	local plain = os.getenv("MPFEVER_FEEOTHER") == "1"
	-- (one entry per company, way and carrier, booked in the order of their keys: the same on every game)
	local sums, order = {}, {}
	local function add(co, way, carrier, amount)
		local k = string.format("%04d %s %s", co, way, plain and "-" or tostring(carrier or "-"))
		if not sums[k] then sums[k] = { co = co, way = way, carrier = carrier, amount = 0 }; order[#order + 1] = k end
		sums[k].amount = sums[k].amount + amount
	end
	reg.shareIncome = reg.shareIncome or {}
	reg.shareExpense = reg.shareExpense or {}
	for _, o in ipairs(owed) do
		add(o.from, "pay", o.carrier, -o.fee)
		add(o.to, "earn", o.carrier, o.fee)
		reg.shareIncome[tostring(o.to)] = (reg.shareIncome[tostring(o.to)] or 0) + o.fee
		reg.shareExpense[tostring(o.from)] = (reg.shareExpense[tostring(o.from)] or 0) + o.fee
		if eco.notePaid then eco.notePaid(reg, o.from, o.to, "s", o.fee) end
	end
	table.sort(order)
	for _, k in ipairs(order) do
		local b = sums[k]
		local c = CO.find(reg, b.co)
		if c and c.ent and b.amount ~= 0 then
			local entry = JE.new()
			entry.amount = b.amount
			entry.time = -1
			if plain then
				entry.category.type = JE.Type.OTHER
			elseif b.way == "earn" then
				entry.category.type = JE.Type.INCOME
				entry.category.carrier = b.carrier or JE.Carrier.OTHER
			else
				entry.category.type = JE.Type.MAINTENANCE
				entry.category.maintenance = JE.Maintenance.INFRASTRUCTURE
				entry.category.construction = JE.Construction.STATION
				entry.category.carrier = b.carrier or JE.Carrier.OTHER
			end
			api.cmd.sendCommand(api.cmd.makeJournalBookAssetCmd(c.ent, entry, api.type.Vec3f.new(0, 0, 0)))
		end
	end
	SIM.shareLogged = (SIM.shareLogged or 0) + 1
	if SIM.shareLogged <= 20 then log("companies: station fees: " .. #owed .. " stop(s) at shared stations paid") end
	return true
end

-- this machine's company number (companies.txt, written by the GUI half), for what its player sees (contract cards)
local function simLocalCo()
	local now = os.clock()
	if SIM.localCoAt == nil or now - SIM.localCoAt > 2 then
		SIM.localCoAt = now
		pcall(function()
			local f = C.IO.open(C.DIR .. BS .. "companies.txt", "rb")
			if f then
				local me = (f:read("*a") or ""):match("^me" .. TAB .. "(%d+)")
				f:close()
				SIM.localCo = tonumber(me)
				if SIM.localCo == 0 then SIM.localCo = nil end
			end
		end)
	end
	return SIM.localCo
end

-- what mpfever_eco.lua needs from here
SIM.ecoEnv = function()
	if not SIM.eco then
		SIM.eco = { log = log, CO = CO, R = R, STEP = STEP, gameTime = gameTime, journalCarrier = SIM.journalCarrier, loanTable = coLoanTable,
			payBack = function(loan) local M = loanMods(); return M and M.lu.getFullLoanAndInterestPayBack(loan) or 0 end }
	end
	return SIM.eco
end

-- (0.6) The game options (mpfever_feat.lua, docs/FEATURES-0.6.md), the simulation's side: what the modules get from here (the
-- module's env is made of it, see F.simEnv) and the hooks below. None of them runs while no option is on: SIM.featOn is read from
-- the state at the top of every update (st.optsText, the options every game applied from the host's f_opts). MPFEVER_FEAT=0:
-- never (K.FEAT).
SIM.featBridge = function()
	if not SIM.featB then
		SIM.featB = { log = log, gameTime = gameTime, STEP = STEP, R = R, CO = CO,
			money = function(ent)
				local ok, b = pcall(api.engine.util.finance.getPlayersBalance, ent)
				return (ok and type(b) == "number") and b or nil
			end,
			-- (money added to or taken from a company, from an event: the same entry on every game, as a gift between companies;
			-- kind "subsidy": a SUBSIDY entry, as the game's own subsidies book their money, subvention_util.applyBonusMalus)
			book = function(ent, amount, who, kind)
				amount = math.floor((tonumber(amount) or 0) + 0.5)
				if not ent or amount == 0 then return false end
				local e = api.type.JournalEntry.new()
				e.amount = amount
				e.time = -1
				e.category.type = kind == "subsidy" and api.type.JournalEntry.Type.SUBSIDY or api.type.JournalEntry.Type.OTHER
				coBook(ent, e)
				log("options (" .. tostring(who) .. "): " .. amount .. " booked to player entity " .. tostring(ent) .. (kind and (" (" .. tostring(kind) .. ")") or ""))
				return true
			end,
			-- (the companies, sorted by number: those of the registry in the separate mode, the one company of the co-op else)
			companies = function(st)
				local out = {}
				local reg = st and st.co
				if type(reg) == "table" and reg.mode == "separate" then
					for _, c in ipairs(reg.list or {}) do
						if c.ent and not c.gone then
							local mem = {}
							for _, m in ipairs(CO.members(c)) do mem[#mem + 1] = m.key end
							out[#out + 1] = { id = c.id, ent = c.ent, name = c.name or "", ai = tostring(c.key or ""):sub(1, 3) == "ai:", members = mem }
						end
					end
					table.sort(out, function(x, y) return x.id < y.id end)
				else
					local ok, p = pcall(api.engine.util.getPlayer)
					if ok and p then out[1] = { id = 1, ent = p, name = "", ai = false, members = {} } end
				end
				return out
			end,
			-- (the game month, as mpfever_eco.lua counts it: the game time over a month's duration)
			month = function()
				local ok, d = pcall(api.util.getDefaultMonthDuration)
				if ok and type(d) == "number" and d > 0 then return math.floor(gameTime() / d) end
				return nil
			end,
			date = function()
				local ok, d = pcall(function()
					local x = api.engine.util.getCalendarDate(gameTime())
					return { year = x.year, month = x.month, day = x.day }
				end)
				return ok and d or nil
			end,
			-- (a company's lots, as its auction would list them: mpfever_eco.lua's E.lotsOf; nil without it)
			lots = function(st, id)
				local E, reg = C.eco(), st and st.co
				local c = E and E.lotsOf and type(reg) == "table" and CO.find(reg, tonumber(id)) or nil
				if not (c and c.ent) then return nil end
				return E.lotsOf(SIM.ecoEnv(), c)
			end,
			-- (a lot of company fromId to company toId, as an auction's lot sold, with the stations of a line's stops (lot.withStations)
			-- and the constructions' own tracks (lot.frozen): mpfever_eco.lua's E.transferLot. How many entities change hands, or nil
			-- and why. Money is not booked here: the module books it)
			transferLot = function(st, fromId, toId, lot)
				local E, reg = C.eco(), st and st.co
				if not (E and E.transferLot) then return nil, "mpfever_eco.lua has no transfer" end
				local from = type(reg) == "table" and CO.find(reg, tonumber(fromId)) or nil
				local to = type(reg) == "table" and CO.find(reg, tonumber(toId)) or nil
				if not (from and from.ent and to and to.ent) then return nil, "a company has no player entity on this game" end
				return E.transferLot(SIM.ecoEnv(), from, to, lot, { withStations = lot.withStations == true, frozen = lot.frozen == true, reg = reg })
			end,
			-- (company fromId goes into company intoId, the merge of companies with the option's opts, see E.coMerge; from an event:
			-- the same step on every game. The state is saved by handleEvent after the event)
			coMerge = function(st, fromId, intoId, opts)
				local E = C.eco()
				if not (E and E.coMerge) then return false, "mpfever_eco.lua not loaded" end
				return E.coMerge(st, fromId, intoId, SIM.ecoEnv(), opts)
			end,
		}
	end
	return SIM.featB
end
-- every step (update): each module's month and tick; the state is saved only when one of them changed it
SIM.featTick = function(state)
	local F = C.feat()
	local st = state:get()
	if not (F and type(st) == "table") then return end
	if F.simTick(st, SIM.featBridge()) then state:set(st) end
end
-- an MPFever event "f_..." (handleEvent saves the state after it)
SIM.featEvent = function(st, name, param)
	if name == "f_me" then
		-- (this game's session name, from its own interface: never another game's, whose events carry their sender, see
		-- executeActionOnce; for this game's own builds, see SIM.featWho)
		if type(param) == "table" and param.mpfFrom == nil and type(param.name) == "string" then SIM.featMe = param.name end
		return
	end
	local F = C.feat()
	if not F then
		if not SIM.featMissing then SIM.featMissing = true; log("options: mpfever_feat.lua is not loaded: event " .. tostring(name) .. " ignored") end
		return
	end
	F.simEvent(st, name, param, SIM.featBridge())
end
-- an action applied by the simulation (simApplyDue saves the state after it), with the modules' copies of it taken before it was
-- applied (SIM.featDg, see SIM.featDigests)
SIM.featAction = function(st, a, ok)
	local F = C.feat()
	if F then F.simAction(st, a, ok, SIM.featBridge(), SIM.featDg) end
end
-- what the modules on keep of an action before it is applied (its references are then translated in place, see F.digests); nil
-- when none takes a copy
SIM.featDigests = function(st, a)
	local F = C.feat()
	return F and F.digests(st.optsText, a) or nil
end
-- the captures of this game so far (before a tool's build is captured, see SIM.featNative); nil when the state cannot be read
SIM.featSeq = function(state)
	local ok, st = pcall(function() return state:get() end)
	if not ok then return nil end
	return type(st) == "table" and tonumber(st.outSeq) or 0
end
-- A tool's build, at the step the engine applies it: the builder's own (captured, so shipped to the others: seq0 tells) and the
-- replay of another player's (see captureNativeBuild), so every game hears the same builds at the same steps. What the simulation
-- does not know here, it does not say: who built it (a company's build carries its player entity in the proposal).
SIM.featNative = function(state, param, seq0)
	local st = state:get()
	if type(st) ~= "table" or st.solo then return end
	local now = gameTime()
	local own = seq0 ~= nil and (tonumber(st.outSeq) or 0) > seq0
	if not (SIM.replayBuildAt == now or own) then return end
	local F = C.feat()
	if not F then return end
	local a = { fn = "nativeBuild", native = true, at = now, proposal = param[1], data = param[2] }
	-- (who built it and what it cost its builder, when known: see SIM.featWho)
	pcall(SIM.featWho, st, a, own, now)
	if F.simAction(st, a, true, SIM.featBridge()) then state:set(st) end
end
-- The builder of a tool's build and its cost, the same on every game (a.origin, a.cost, a.co; a.uid for a replay): this game's own
-- build, the capture just made (its cost as shipped, REFUND.costOf; its builder this game's player under its session name, as the
-- others name it, told by the interface: f_me, see G.featGui; its company the one its owner references name: a computer
-- company's build is captured on the host's game too); another player's, the last announcement of a shipped build at this step
-- (replay_cost: its uid "<player>:<n>", its builder's cost and company), heard once (a replay of several proposals is one build).
-- Nothing when the cost was not shipped (MPFEVER_NOREFUND=1) or the name is not known yet.
SIM.featWho = function(st, a, own, now)
	if own then
		local o = type(st.out) == "table" and st.out[#st.out] or nil
		if not (o and o.n == st.outSeq and o.at == now) then return end
		if not SIM.featMe then
			if not SIM.featMeMissing then SIM.featMeMissing = true; log("options: this game's session name is not known yet: its build at t=" .. now .. " has no builder for the options") end
			return
		end
		a.origin, a.cost = SIM.featMe, o.cost
		if type(st.co) == "table" and st.co.mode == "separate" then a.co = SIM.featBuildCo(o.args) end
		return
	end
	local rc = type(st.rcost) == "table" and st.rcost[#st.rcost] or nil
	if not (rc and rc.at == now and not rc.heard) then return end
	rc.heard = true
	a.uid, a.cost, a.co = rc.uid, rc.cost, rc.co
	a.origin = type(rc.uid) == "string" and rc.uid:match("^(.*):%d+$") or nil
end
-- the company a captured build's owner references name most (as the capture's log counts them), nil for none
SIM.featBuildCo = function(args)
	local tally, seen = {}, 0
	local function walk(t, depth)
		if type(t) ~= "table" or depth > 7 or seen > 20000 then return end
		seen = seen + 1
		if t.k == "player" and type(t.co) == "number" then tally[t.co] = (tally[t.co] or 0) + 1 end
		for _, v in pairs(t) do if type(v) == "table" then walk(v, depth + 1) end end
	end
	pcall(walk, args, 0)
	local best, n = nil, 0
	for co, k in pairs(tally) do if k > n or (k == n and co < best) then best, n = co, k end end
	return best
end
-- whether a module on hears the game's own script events (and the modules loaded, with this log, at the first look); st: the
-- state of this step (a module may have nothing to hear now, see F.hearsGameEvents)
SIM.featHearing = function(text, st)
	local F = C.feat()
	if not F then return false end
	F.load(log)
	return F.hearsGameEvents(text, st)
end
-- the game's own script events, for the modules that hear them (SIM.featHears)
SIM.featGameEvent = function(state, src, id, name, param)
	local F = C.feat()
	-- (the state is read only for an event some module on hears by its name, see M.GAME_EVENTS: the game sends many)
	if F and F.wantsGameEvent and SIM.featText and not F.wantsGameEvent(SIM.featText, name) then return end
	local st = state:get()
	if not (F and type(st) == "table") then return end
	if F.simGameEvent(st, id, name, param, SIM.featBridge(), src) then state:set(st) end
end

-- (test only, MPFEVER_SIMCBTEST=1, 0.8 research) Does a build command sent from the simulation's game script run at once, and is
-- its callback called then, with the engine's verdict and the converted proposal? At one step after the load (the same on every
-- game), the station of the smallest id is built twice where it stands (refused: a conversion, as the native replays use it),
-- then built anew where it stands (accepted: nothing changes, as Advanced Station Builder's unmark). The order of the log lines
-- tells whether the callbacks came inside sendCommand.
SIM.cbTest = function()
	if SIM.cbDone or os.getenv("MPFEVER_SIMCBTEST") ~= "1" then return end
	local now = gameTime()
	SIM.cbFrom = SIM.cbFrom or now
	if now < SIM.cbFrom + 30000 or now % 20000 ~= 0 then return end
	SIM.cbDone = true
	local best = nil
	for _, e in ipairs(R.entitiesWith("CONSTRUCTION")) do
		local c = api.engine.getComponent(e, api.type.ComponentType.CONSTRUCTION)
		if c and tostring(c.fileName):find("modular_station.con", 1, true) and (best == nil or e < best) then best = e end
	end
	if not best then log("SIMCBTEST: no station") return end
	local con = api.engine.getComponent(best, api.type.ComponentType.CONSTRUCTION)
	local owner = R.ownerOf(best) or -1
	local function ce()
		local c = api.type.SimpleProposal.ConstructionEntity.new()
		c.fileName = con.fileName
		c.transf = con.transf
		local p = {}
		for k, v in pairs(con.params) do p[k] = v end
		c.params = p
		c.playerEntity = owner
		return c
	end
	local seq = {}
	local c0 = os.clock()
	local sp = api.type.SimpleProposal.new()
	sp.constructionsToAdd = { ce(), ce() }
	local okS, errS = pcall(api.cmd.sendCommand, api.cmd.makeWorldBuildProposalCmd(sp, nil, false, true), function(res, okb)
		local n = -1
		pcall(function() n = #res.proposal.toAdd end)
		local why = ""
		pcall(function() why = C.ser(C.marshal(res.resultProposalData.errorState.messages)):sub(1, 120) end)
		seq[#seq + 1] = "refused-cb t=" .. gameTime() .. " ok=" .. tostring(okb) .. " converted toAdd=" .. n .. " " .. why
		log("SIMCBTEST callback 1: " .. seq[#seq])
	end)
	seq[#seq + 1] = string.format("after send 1 (%s %s, %.3f s)", tostring(okS), tostring(errS), os.clock() - c0)
	local sp2 = api.type.SimpleProposal.new()
	local c2 = ce()
	-- (without Advanced Station Builder's marker, as its unmark does: is it gone afterwards?)
	pcall(function() local p = c2.params; p.advancedStationBuilder = nil; c2.params = p end)
	sp2.constructionsToAdd = { c2 }
	sp2.constructionsToRemove = { best }
	sp2.old2new = { [best] = 0 }
	local c1 = os.clock()
	local okS2, errS2 = pcall(api.cmd.sendCommand, api.cmd.makeWorldBuildProposalCmd(sp2, nil, true, false), function(res, okb, ents)
		local e1 = nil
		pcall(function() e1 = ents[1][1] end)
		seq[#seq + 1] = "accepted-cb t=" .. gameTime() .. " ok=" .. tostring(okb) .. " entity=" .. tostring(e1)
		log("SIMCBTEST callback 2: " .. seq[#seq])
	end)
	seq[#seq + 1] = string.format("after send 2 (%s %s, %.3f s)", tostring(okS2), tostring(errS2), os.clock() - c1)
	pcall(function()
		local c3 = api.engine.getComponent(best, api.type.ComponentType.CONSTRUCTION)
		seq[#seq + 1] = "marker before " .. tostring(con.params.advancedStationBuilder) .. ", after " .. tostring(c3 and c3.params.advancedStationBuilder)
	end)
	log("SIMCBTEST at t=" .. now .. " on station " .. best .. " (owner " .. tostring(owner) .. "): " .. table.concat(seq, " | "))
end

local function update(userParams, state, dt)
	if SIM.api == nil then pcall(SIM.installApi) end
	if not C.ACTIVE then return end
	if SIM.ksoQueue then
		local okK, errK = pcall(SIM.keepStreetFlush)
		if not okK then log("companies: street owners: " .. tostring(errK)) end
	end
	pcall(function()
		local st0 = state:get()
		SIM.coRegistry = st0 and st0.co or nil
		SIM.stateObj = state
		-- (0.6) whether a game option is on (st.optsText, the options every game applied from the host's f_opts): the only thing of
		-- them read while none is on (see SIM.featBridge)
		SIM.featOn = K.FEAT and type(st0) == "table" and type(st0.optsText) == "string" and st0.optsText ~= ""
		SIM.featHears = SIM.featOn and SIM.featHearing(st0.optsText, st0)
		SIM.featText = SIM.featOn and st0.optsText or nil
		-- (again from time to time: the game loads the script of a type of contract when it first needs it)
		SIM.ctTick = (SIM.ctTick or 0) + 1
		if SIM.ctTick % 50 == 1 and os.getenv("MPFEVER_EVSTEPLOG") == "1" then pcall(SIM.evStepInstall) end
		-- (0.9.0: at every update, every type of contract loaded at the first, see CO.installContracts. MPFEVER_CONTRACTWRAP=0:
		-- every 50 updates and as the game loads them, as before)
		local cwOld = os.getenv("MPFEVER_CONTRACTWRAP") == "0"
		if SIM.coRegistry and SIM.coRegistry.mode == "separate" and (not cwOld or SIM.ctTick % 50 == 1) then
			SIM.ctEnv = SIM.ctEnv or { log = log, registry = function() return SIM.coRegistry end, localCo = simLocalCo, preload = not cwOld }
			CO.installContracts(SIM.ctEnv)
		end
		-- (at every step, so that every game wraps the companies script at the same step: its prospections run per company from
		-- then on, and a game wrapping it later kept a different state for a while, "script:company" in the checks)
		if SIM.coRegistry and SIM.coRegistry.mode == "separate" and os.getenv("MPFEVER_NOCOACTIONS") ~= "1" then
			SIM.coActEnv = SIM.coActEnv or { log = log, registry = function() return SIM.coRegistry end }
			CO.installCompanyActions(SIM.coActEnv)
		end
		-- (0.7.15, Getriebesand: a landmark's next level made it the host's company's, see CO.installLandmarks; at every step too)
		if SIM.coRegistry and SIM.coRegistry.mode == "separate" and CO.installLandmarks then
			SIM.lmEnv = SIM.lmEnv or { log = log, registry = function() return SIM.coRegistry end }
			CO.installLandmarks(SIM.lmEnv)
		end
		-- (0.6.8, #95: the achievements per company, see mpfever_co.lua's CO.installAchievements; at every step as the companies
		-- script. MPFEVER_ACHIEVEMENTS=0: never)
		SIM.prog = st0 and st0.prog or nil
		if SIM.coRegistry and SIM.coRegistry.mode == "separate" and CO.installAchievements then
			SIM.achEnv = SIM.achEnv or { log = log, registry = function() return SIM.coRegistry end, prog = function() return SIM.prog end }
			CO.installAchievements(SIM.achEnv)
		end
	end)
	if os.getenv("MPFEVER_CPROBE") then local okp, errp = pcall(contractProbe) if not okp then log("PROBE failed: " .. tostring(errp)) end end
	-- The game mechanics scripts (contracts, loans, weather, industries, towns...) draw random numbers from the Lua
	-- generator, which is not part of the savegame and differs between games: reseeded from the game time at every
	-- simulation step, every game draws the same numbers.
	-- (scripts that kept the engine's own function draw from it: reseeded every step)
	pcall(function() if DET.seed and math.randomseed == DET.seed then DET.origSeed(gameTime()) else math.randomseed(gameTime()) end end)
	installRandom()
	pcall(DET.installModCmds)
	pcall(DET.installTownRatings)
	pcall(DET.installSkySpeed)
	SIM.evTick = (SIM.evTick or 0) + 1
	if SIM.evTick % 50 == 1 then pcall(DET.wrapModEvents); pcall(DET.wrapEventDraws) end
	-- (0.8.7 diagnostic build) the fine drift diagnostic: every aircraft's moving state and the animals' digest at every step,
	-- written with each drift kept (mpfever_finediag.lua). Only with MPFEVER_FINEDIAG=1: nothing of it is loaded otherwise
	if SIM.fine ~= false then
		if SIM.fine == nil then
			SIM.fine = false
			if os.getenv("MPFEVER_FINEDIAG") == "1" then
				local okm, m = pcall(ug_require, "mpfever_finediag.lua")
				if not okm then okm, m = pcall(ug_require, "mpfever_1::/mpfever_finediag.lua") end
				if okm and type(m) == "table" then
					SIM.fineMod = m
					local okI, fd = pcall(m.init, { api = api, log = log, gameTime = gameTime, C = C, R = R, BS = BS, NL = NL })
					if okI then SIM.fine = fd else log("fine diagnostic: not started: " .. tostring(fd)) end
				else
					log("fine diagnostic: module not loaded: " .. tostring(m))
				end
			end
		end
		if SIM.fine then
			local okF, errF = pcall(SIM.fineMod.step, SIM.fine)
			if not okF and not SIM.fineErr then SIM.fineErr = true; log("fine diagnostic: " .. tostring(errF)) end
		end
	end
	-- (how many engine events this script receives, every one of them: see subscribeToAllEvents below)
	-- (and how big the state the engine walks at every state:get() is, by its largest parts)
	if SIM.evTick % 3000 == 0 then
		local sizes = {}
		pcall(function()
			local function count(t, seen)
				if seen[t] then return 0 end
				seen[t] = true
				local n = 0
				for _, v in pairs(t) do n = n + 1; if type(v) == "table" then n = n + count(v, seen) end end
				return n
			end
			local st, seen, total = state:get() or {}, {}, 0
			for k, v in pairs(st) do
				local n = type(v) == "table" and count(v, seen) + 1 or 1
				total = total + n
				sizes[#sizes + 1] = { k = tostring(k), n = n }
			end
			table.sort(sizes, function(a, b) return a.n > b.n end)
			for i = #sizes, 5, -1 do sizes[i] = nil end
			for i, s in ipairs(sizes) do sizes[i] = s.k .. " " .. s.n end
			table.insert(sizes, 1, total .. " entries")
		end)
		log(string.format("events received: %.1f per update; state: %s", (SIM.evN or 0) / 3000, table.concat(sizes, ", ")))
		SIM.evN = 0
	end
	if not SIM.subscribed then
		SIM.subscribed = true
		pcall(function() state:subscribeToAllEvents() end)
	end
	local ok, err = pcall(simApplyDue, state)
	if not ok then log("simulation apply failed: " .. tostring(err)) end
	if SIM.cbTest then local okC, errC = pcall(SIM.cbTest); if not okC then log("SIMCBTEST: " .. tostring(errC)) end end
	if SIM.idChecks then pcall(SIM.idResolve, state, false) end
	local okl, errl = pcall(function()
		local st = state:get()
		if st and st.co and st.co.mode == "separate" and #st.co.list > 1 then
			SIM.loanCalls = (SIM.loanCalls or 0) + 1
			if SIM.loanCalls == 1 or SIM.loanCalls == 60 or SIM.loanCalls == 300 then
				local c2 = st.co.list[2]
				local bal = nil
				pcall(function() bal = api.engine.util.finance.getPlayersBalance(c2.ent) end)
				log("companies: loans of the other companies: update runs, dt " .. tostring(dt) .. " (" .. type(dt) .. "), company 2 entity " .. tostring(c2.ent) .. " balance " .. tostring(bal))
			end
			local ch1 = coLoanUpdate(st, dt)
			local okF, ch2 = pcall(chargeShares, st, dt)
			if not okF then log("companies: station fees failed: " .. tostring(ch2)); ch2 = false end
			if ch1 or ch2 then state:set(st) end
		end
	end)
	if not okl then log("companies: loans failed: " .. tostring(errl)) end
	-- the months in debt, the bankruptcies, the tolls (mpfever_eco.lua)
	local oke, erre = pcall(function()
		local st = state:get()
		if st and st.co and st.co.mode == "separate" and dt and dt > 0 and C.eco() then
			if C.eco().tick(st, SIM.ecoEnv()) then state:set(st) end
		end
		-- (0.8.15) the depots open to the other companies' vehicles for their maintenance, to the native module (mpfever_eco.lua
		-- E.maintSync: nothing is sent while the table is the one in use there). At every step, after the step's events and
		-- actions, from the registry this step saves; also when the companies are not separate (the table then says off; a game
		-- without a registry sends nothing, and the module never uses a table given before the last load)
		local eco = st and st.co and C.eco()
		if eco and eco.maintSync then
			eco.env = eco.env or SIM.ecoEnv()
			-- (its cost, said every 500 calls of this Lua state: the simulation's updates go through several states, each with
			-- its own counters)
			local t0 = os.clock()
			eco.maintSync(st.co)
			local dt0 = os.clock() - t0
			SIM.mtN = (SIM.mtN or 0) + 1
			SIM.mtSum = (SIM.mtSum or 0) + dt0
			if dt0 > (SIM.mtMax or 0) then SIM.mtMax = dt0 end
			if SIM.mtN % 500 == 0 then
				log(string.format("companies: shared maintenance: the table's check took %.1f us per step (at most %.1f us)", SIM.mtSum / SIM.mtN * 1e6, SIM.mtMax * 1e6))
				SIM.mtSum, SIM.mtMax, SIM.mtN = 0, 0, 0
			end
		end
	end)
	if not oke then log("companies: economy failed: " .. tostring(erre)) end
	-- (0.6) the game options' modules, their month and their tick (mpfever_feat.lua): nothing while no option is on
	if SIM.featOn then
		local okF, errF = pcall(SIM.featTick, state)
		if not okF then log("options: tick failed: " .. tostring(errF)) end
	end
end

-- A native build by this machine's player, announced by the engine just BEFORE it is applied (onPreBuildProposal).
-- The proposal is captured and stamped STAMP_AHEAD steps later, then emptied so that the engine applies nothing now
-- (strict mode: every game, this one included, builds it at the stamp). onPostBuildProposal tells whether emptying
-- worked; if the engine applied it anyway, this game keeps its native build and only the others replay it.
-- Street proposal experiments: which part of a script street proposal does the factory reject? Factories only (no
-- command is sent). Run once per game on the first captured road, before the native apply.
local function streetExperiments(compact, proposal)
	local st = compact.proposal or {}
	local seg = nil
	for _, sg in ipairs(st.addedSegments or {}) do
		if type(sg) == "table" and type(sg.comp) == "table" and sg.comp.roadTemplate then seg = sg; break end
	end
	if not seg then return end
	local c = seg.comp
	local function V(m) return api.type.Vec3f.new(m.x, m.y, m.z) end
	local p0, p1 = c.position0, c.position1
	if not (p0 and p1 and c.tangent0 and c.tangent1) then return end
	local existingEdge = nil
	for _, r in ipairs(st.removedSegments or {}) do
		if type(r) == "table" and type(r.entity) == "number" and r.entity >= 0 then existingEdge = r.entity; break end
	end
	local out = {}
	local function try(name, fn)
		local ok, res = pcall(fn)
		out[#out + 1] = name .. "=" .. (ok and (res and "OK" or "nil") or shortErr(res))
	end
	local factory = api.cmd.makeWorldBuildProposalCmd
	local function nodes(sp, how)
		local n0 = api.type.NodeAndEntity.new()
		n0.entity = -1
		n0.comp.position = V(p0)
		local n1 = api.type.NodeAndEntity.new()
		n1.entity = -2
		n1.comp.position = V(p1)
		if how == "table" then
			sp.streetProposal.nodesToAdd = { n0, n1 }
		else
			sp.streetProposal.nodesToAdd[1] = n0
			sp.streetProposal.nodesToAdd[2] = n1
		end
	end
	local function edge(opts)
		local e = api.type.SegmentAndEntity.new()
		e.entity = opts.eid or -1
		e.comp.node0 = -1
		e.comp.node1 = -2
		e.comp.tangent0 = V(c.tangent0)
		e.comp.tangent1 = V(c.tangent1)
		e.comp.type = 0
		e.comp.typeIndex = -1
		e.type = 0
		if opts.street then e.streetEdge = api.type.BaseEdgeStreet.new() end
		if opts.template then
			e.comp.roadTemplate = c.roadTemplate
			e.comp.roadStyle = c.roadStyle
		end
		if opts.roadType then e.comp.roadType = c.roadType end
		if opts.owner then
			local po = C.newOf("PlayerOwned")
			po.player = api.engine.util.getPlayer()
			e.playerOwned = po
		end
		return e
	end
	local function simple(opts)
		local sp = api.type.SimpleProposal.new()
		nodes(sp, opts.how)
		if opts.edge ~= false then
			local e = edge(opts)
			if opts.how == "table" then sp.streetProposal.edgesToAdd = { e } else sp.streetProposal.edgesToAdd[1] = e end
		end
		return factory(sp, nil, true, false)
	end
	try("empty", function() return factory(api.type.SimpleProposal.new(), nil, true, false) end)
	try("nodesOnly", function() return simple({ edge = false }) end)
	try("nodesOnlyTable", function() return simple({ edge = false, how = "table" }) end)
	try("edgeBare", function() return simple({}) end)
	try("edgeBareId3", function() return simple({ eid = -3 }) end)
	try("edgeStreet", function() return simple({ street = true }) end)
	try("edgeTemplate", function() return simple({ template = true }) end)
	try("edgeStreetTemplate", function() return simple({ street = true, template = true }) end)
	try("edgeStreetTemplateType", function() return simple({ street = true, template = true, roadType = true }) end)
	try("edgeAllOwner", function() return simple({ street = true, template = true, roadType = true, owner = true }) end)
	try("edgeAllTable", function() return simple({ street = true, template = true, roadType = true, how = "table" }) end)
	try("edgeAllIgnoreFalse", function()
		local sp = api.type.SimpleProposal.new()
		nodes(sp)
		sp.streetProposal.edgesToAdd[1] = edge({ street = true, template = true, roadType = true })
		return factory(sp, nil, false, true)
	end)
	if existingEdge then
		try("removeOnly", function()
			local sp = api.type.SimpleProposal.new()
			sp.streetProposal.edgesToRemove[1] = existingEdge
			return factory(sp, nil, true, false)
		end)
		try("replaceSegment", function()
			local P = api.engine.util.proposal.replaceSegment(existingEdge)
			if P == nil then return nil end
			C.appendFile(C.DIR .. BS .. "raw_builds.txt", "==== replaceSegment(" .. existingEdge .. ")" .. NL .. C.dump(P):sub(1, 20000) .. NL)
			return factory(P, nil, true, false)
		end)
		try("replaceSegmentWritable", function()
			local P = api.engine.util.proposal.replaceSegment(existingEdge)
			local sg = P.proposal.addedSegments[1]
			sg.comp.tangent0 = V(c.tangent0)
			return factory(P, nil, true, false)
		end)
	end
	try("proposalNew", function() return factory(api.type.Proposal.new(), nil, true, false) end)
	try("segmentsRemoveProposal", function()
		if not existingEdge then return nil end
		return factory(api.engine.util.proposal.makeSegmentsRemoveProposal({ existingEdge }), nil, true, false)
	end)
	log("street experiments: " .. table.concat(out, " ; "))
end

-- A build that only takes groups of trees away: the bulldozer on every tree of a group, or on a group of one tree, adds nothing
-- back (on some trees of a group it adds the others back in a construction without a file: the asset branch of
-- captureNativeBuild). Nothing else in it: no street, no terrain, no construction removed.
SIM.treeRemovalOnly = function(proposal)
	local ok, yes = pcall(function()
		local n = #proposal.toRemove
		if n == 0 then return false end
		local pr = nil
		pcall(function() pr = proposal.parcelsToRemove end)
		if pr ~= nil and #pr > 0 then return false end
		local g = nil
		pcall(function() g = proposal.terrain.baseHeightMod end)
		if g and (g.width or 0) * (g.height or 0) > 0 then return false end
		local sp = proposal.proposal
		for _, k in ipairs({ "addedNodes", "removedNodes", "addedSegments", "removedSegments", "edgeObjectsToAdd", "edgeObjectsToRemove", "nodeConfigsToAdd", "nodeConfigsToRemove" }) do
			local v = sp[k]
			if v ~= nil and #v > 0 then return false end
		end
		for i = 1, n do
			if not R.isTreeGroup(proposal.toRemove[i]) then return false end
		end
		return true
	end)
	return ok and yes == true
end

-- (diagnostic) a removed entity the capture could not describe: its components and its numbers of fat and thin models
SIM.assetDiag = function(e, why)
	log("ASSETS: removal " .. tostring(e) .. " " .. tostring(why) .. ": " .. R.assetComponents(e))
end

-- The town statistics of a build: what the game's towns script takes from every player's build (towns.script onPreBuildProposal ->
-- town_util.getProposalStats): the terrain alignment volumes added and removed, the trees and rocks the engine takes away (auto
-- removal), the terrain brush's volumes and the volume of new tunnels, each summed over the towns. A replay that gives the towns
-- other numbers than the builder's build gave its own makes the towns drift apart: script:towns at the next checks, then a
-- resynchronisation 30 to 140 s later (a stop placed on a bridge, replayed with 77.517/117.783 of terrain alignment against the
-- builder's 0/0, 2026-10-25). The builder ships them with its build (ts, next to its cost); each replaying game adds up its own
-- replay's proposals (SIM.townAdd) and, when they differ, asks for a resynchronisation at once (SIM.townClose, G.townDiffs). Not
-- the money (a replay's cost may differ, REFUND books that), nor the town buildings taken away (town streets: the engine puts them
-- back itself). MPFEVER_ALIGNCHECK=0: off (nothing shipped, nothing compared). Never part of the simulation: only a message to
-- the host.
-- Only the proposals of the announced replay are added up: each of its "replaying" events carries the mark of its announcement
-- (tok, see G.townExpect), and the simulation adds a proposal to the open record only when the last "replaying" event before it
-- carried that record's mark. Before, every proposal taken as a replay at the record's game time was added: in a pause (the same
-- game time for minutes) a terrain edit near a town replayed after a road counted its brush volume into the road's record, and
-- the host reloaded every game although both builds were made exactly (a false "TOWN STATS DIFFER"). The replays that announce
-- nothing (terrain, trees, the edits from a window, the paused actions of scripts) are never added. MPFEVER_TOWNTAG=0: as before
-- (every replay at that game time added to the last record).
SIM.TOWNKEYS = { "al", "ar", "tr", "rk", "ba", "br", "tv" }
SIM.alignShip = os.getenv("MPFEVER_ALIGNCHECK") ~= "0"
SIM.townTag = os.getenv("MPFEVER_TOWNTAG") ~= "0"
SIM.townStats = function(proposal, data, pi)
	local t = { al = 0, ar = 0, tr = 0, rk = 0, ba = 0, br = 0, tv = 0 }
	-- (a build not initiated by a player: the towns script takes nothing from it)
	if pi == false then return t end
	local U = api.engine.util.town or {}
	-- (a value that cannot be read is left out, and then never compared)
	local function sum(fn, arg, ka, kb)
		local ok, r = pcall(fn, arg)
		if not (ok and type(r) == "table") then t[ka], t[kb] = nil, nil return end
		for _, v in pairs(r) do
			t[ka] = t[ka] + (tonumber(v[1]) or 0)
			t[kb] = t[kb] + (tonumber(v[2]) or 0)
		end
	end
	sum(U.getTerrainAlignmentImpact, data, "al", "ar")
	sum(U.getAutoRemovalEntityImpact, data, "tr", "rk")
	sum(U.getTerrainBrushVolumeImpact, proposal, "ba", "br")
	-- (the towns count what a build adds of tunnels beyond what it removes, never less than nothing)
	local okv, va, vr = pcall(SIM.tunnelVolume, proposal, data)
	if okv and type(va) == "number" and type(vr) == "number" then t.tv = math.max(0, va - vr) else t.tv = nil end
	return t
end

-- The volume of the tunnels a build adds and removes, as town_util.getProposalStats measures it (its getBaseParallelStripVolume:
-- length x width x height of each strip whose first edge is a tunnel), without the towns' share by distance
SIM.tunnelVolume = function(proposal, data)
	local BE = api.type.ComponentType.BASE_EDGE
	local added = {}
	local sp = proposal.proposal
	for i = 1, sp.addedSegments_native:size() do
		local s = sp.addedSegments_native:at(i)
		added[s.entity] = s.comp
	end
	local function edgeOf(e)
		if e >= 0 then return api.engine.getComponent(e, BE) end
		return added[e]
	end
	local function len(be)
		local p, q = be.position0, be.position1
		return math.sqrt((p.x - q.x) ^ 2 + (p.y - q.y) ^ 2 + (p.z - q.z) ^ 2)
	end
	local function volume(strip)
		local v, width, height = 0, 0, 0
		local groups = strip.rangeGroups_native
		for i = 1, groups:size() do
			local g = groups:at(i)
			local first = edgeOf(g:at(1).edge)
			if not first then return 0 end
			if i == 1 then
				if first.type ~= 2 then return 0 end
				local tun = api.res.tunnelTypeRep.get(first.typeIndex)
				if not tun then return 0 end
				local w = 0
				for k = 1, first.laneConfigs_native:size() do w = w + first.laneConfigs_native:at(k).width end
				if g:size() == 1 then width = w + 2 * tun.padding else width = w * g:size() + 2 * tun.padding + (g:size() - 1) * first.distance end
				height = tun.height
			end
			local l = len(first) * math.abs(g:at(1).bounds[1] - g:at(1).bounds[2])
			if g:size() > 1 then
				local last = edgeOf(g:at(g:size()).edge)
				if last then l = (l + len(last) * math.abs(g:at(g:size()).bounds[1] - g:at(g:size()).bounds[2])) / 2 end
			end
			v = v + l * width * height
		end
		return v
	end
	local va, vr = 0, 0
	local pp = data.parallelProposal
	for i = 1, pp.toAdd_native:size() do va = va + volume(pp.toAdd_native:at(i)) end
	for i = 1, pp.toRemove_native:size() do
		local s = api.engine.getComponent(pp.toRemove_native:at(i), api.type.ComponentType.BASE_PARALLEL_STRIP)
		if s then vr = vr + volume(s) end
	end
	return va, vr
end

-- (event replay_stats, from G.townExpect) a replay about to be applied here, with its builder's town statistics: the replays
-- before it are all applied, they are compared now
SIM.townExpect = function(st, p)
	SIM.townDue(st, gameTime(), true)
	if type(p) ~= "table" or type(p.ts) ~= "table" then return end
	local got = {}
	for _, k in ipairs(SIM.TOWNKEYS) do got[k] = 0 end
	st.rstats = st.rstats or {}
	st.rstats[#st.rstats + 1] = { at = gameTime(), uid = p.uid, tok = p.tok, exp = p.ts, got = got, n = 0 }
	while #st.rstats > 8 do table.remove(st.rstats, 1) end
end

-- (captureNativeBuild) one proposal applied here for the replay announced last, at its time; tok: the mark of the last "replaying"
-- event, which must be that replay's (see SIM.townTag)
SIM.townAdd = function(st, now, ts, tok)
	local rs = st.rstats and st.rstats[#st.rstats]
	if not rs or rs.at ~= now or type(ts) ~= "table" then return end
	if SIM.townTag and (rs.tok == nil or tok ~= rs.tok) then return end
	rs.n = rs.n + 1
	for _, k in ipairs(SIM.TOWNKEYS) do
		if rs.got[k] ~= nil and type(ts[k]) == "number" then rs.got[k] = rs.got[k] + ts[k] else rs.got[k] = nil end
	end
end

-- the replays whose builds are applied (an earlier game time, or all of them): their statistics against the builder's
SIM.townDue = function(st, now, all)
	if not st.rstats or #st.rstats == 0 then return false end
	local keep = {}
	for _, rc in ipairs(st.rstats) do
		if all or rc.at < now then
			local ok, err = pcall(SIM.townClose, st, rc)
			if not ok then log("town stats of build " .. tostring(rc.uid) .. " not compared: " .. tostring(err)) end
		else
			keep[#keep + 1] = rc
		end
	end
	local closed = #keep ~= #st.rstats
	st.rstats = #keep > 0 and keep or nil
	return closed
end

SIM.townClose = function(st, rc)
	-- (nothing applied here: a refused replay asks for the resynchronisation itself)
	if (rc.n or 0) == 0 or type(rc.exp) ~= "table" or type(rc.got) ~= "table" then return end
	local diffs, shown = {}, {}
	for _, k in ipairs(SIM.TOWNKEYS) do
		local e, g = tonumber(rc.exp[k]), tonumber(rc.got[k])
		if e and g then
			-- (the same proposal gives the same numbers on every game: the native replays of two bridges on 2026-10-25 gave their
			-- builder's to the last digit; a relative margin for the big volumes)
			local tol = math.max(0.05, 1e-5 * math.max(math.abs(e), math.abs(g)))
			if math.abs(e - g) > tol then diffs[#diffs + 1] = string.format("%s %.3f/%.3f", k, e, g) end
			if e ~= 0 or g ~= 0 then shown[#shown + 1] = string.format("%s %.3f", k, g) end
		end
	end
	if #diffs == 0 then
		if #shown > 0 then log("town stats of build " .. tostring(rc.uid) .. " as the builder's (" .. rc.n .. " proposal(s) here): " .. table.concat(shown, ", ")) end
		return
	end
	-- (0.7.13, #161 #166: with the number of proposals added up here, which the host's log then shows without this game's report:
	-- 2 for one build of the builder's said that a build of this game was taken for the replay. MPFEVER_TOWNWHYN=0: as before)
	local why = ((os.getenv("MPFEVER_TOWNWHYN") == "0") and "town stats differ (builder/here): " or ("town stats differ (builder/here, " .. tostring(rc.n) .. " proposal(s)): "))
		.. table.concat(diffs, ", ")
	log("TOWN STATS DIFFER for build " .. tostring(rc.uid) .. " (" .. rc.n .. " proposal(s) here): " .. table.concat(diffs, ", ")
		.. " (al/ar terrain alignment added/removed, tr/rk trees/rocks taken away, ba/br terrain brush, tv tunnels)")
	st.townDiffs = st.townDiffs or {}
	st.townDiffs[#st.townDiffs + 1] = { uid = rc.uid, tok = rc.tok, at = rc.at, why = why:sub(1, 110) }
	while #st.townDiffs > 8 do table.remove(st.townDiffs, 1) end
end

-- the build ids of the builds applied before ("build ids", part buildIds), read two steps after each build or, at the latest,
-- when a later build is about to be applied (force): at x4 the script runs once per batch of steps, and one game read after
-- the next build had split a segment (-1) while the other read before it (towncross with the builder leading, 2026-10-27).
-- MPFEVER_IDREADEARLY=0: only two steps after, as before.
-- (0.7.7, issue #133) one more signature of a build this game replays at game time t (the rebuilt form's, see C.rebuiltSig):
-- its engine's second application is not shipped as a build of this game. Once in the list.
SIM.addReplaySig = function(st, t, sig)
	if type(sig) ~= "string" then return end
	if not (st.replaySigs and st.replaySigs.at == t) then st.replaySigs = { at = t, list = {} } end
	for _, s in ipairs(st.replaySigs.list) do if s == sig then return end end
	st.replaySigs.list[#st.replaySigs.list + 1] = sig
	log("replay at t=" .. tostring(t) .. ": its rebuilt form's signature kept too (" .. #st.replaySigs.list .. " for this time)")
end

SIM.idReadPost = function() return os.getenv("MPFEVER_IDREADPOST") ~= "0" end

SIM.idResolve = function(state, force)
	if not SIM.idChecks then return end
	local keep = {}
	-- (read two steps after the build, at that game time on every game: read two script updates after it, one game read
	-- after the next build had removed the segment (-1) and the other before, a false "buildIds" difference, 2026-10-25)
	local okT, tCk = pcall(gameTime)
	for _, ck in ipairs(SIM.idChecks) do
		ck.ticks = ck.ticks + 1
		-- (0.8.6: force "post", the engine's onPostBuildProposal of the build itself, reads that step's builds only: see
		-- SIM.idReadPost)
		local due = (force == "post") and (okT and ck.at == tCk)
			or (force ~= "post" and okT and (tCk >= ck.at + 2 * STEP or (force and ck.at <= tCk)))
		if due then
			-- (0.7.7, lag research F4: what this costs the simulation thread on a big map, said in a line of its own when it is more
			-- than 20 ms; the "build ids" line itself stays the same on every game)
			local idc0 = os.clock()
			local si, ni = R.idsAt(ck.segs, ck.nodes)
			local idMs = (os.clock() - idc0) * 1000
			if idMs > 20 then
				SIM.idSlow = (SIM.idSlow or 0) + 1
				if SIM.idSlow <= 20 or SIM.idSlow % 50 == 0 then log(string.format("build ids t=%.0f: found in %.0f ms (%d segment(s), %d node(s); slow %d time(s))", ck.at, idMs, #si, #ni, SIM.idSlow)) end
			end
			-- (and how many of its new nodes have a node configuration: issue #50's drift, nodeConfigs 7418 / 7420 after
			-- a station of 200 nodes, compares here between the builder's game and the others)
			local cfg = 0
			for _, n in ipairs(ni) do
				if type(n) == "number" and n >= 0 then
					local okc, nc = pcall(function() return api.engine.getComponent(n, api.type.ComponentType.BASE_NODE_CONFIG) end)
					if okc and nc then cfg = cfg + 1 end
				end
			end
			-- (MPFEVER_EDGENAMES=1, diagnostic: the street names of its segments too, issue #121's "Stop #1" stops)
			local nms = ""
			if os.getenv("MPFEVER_EDGENAMES") == "1" then
				local t = {}
				for _, s in ipairs(si) do t[#t + 1] = (type(s) == "number" and s >= 0) and ("'" .. R.nameOf(s) .. "'") or "-" end
				nms = " names " .. table.concat(t, ",")
			end
			-- (0.8.9 research, #261, MPFEVER_ENDSPROBE=1) how far each new segment's own ends lie from its nodes: a replay that leaves
			-- them elsewhere than its builder's build did (#288: 0.095 m after a merged upgrade, 0 on the builder's game) is not seen
			-- by the checks (they read the nodes' places) until a later build on that segment comes out otherwise
			if os.getenv("MPFEVER_ENDSPROBE") == "1" then
				local t = {}
				for _, sgi in ipairs(si) do
					if type(sgi) == "number" and sgi >= 0 then
						pcall(function()
							local c = api.engine.getComponent(sgi, api.type.ComponentType.BASE_EDGE)
							local a, b = api.engine.getComponent(c.node0, api.type.ComponentType.BASE_NODE), api.engine.getComponent(c.node1, api.type.ComponentType.BASE_NODE)
							local function d(p, q) return math.sqrt((p.x - q.x) ^ 2 + (p.y - q.y) ^ 2 + (p.z - q.z) ^ 2) end
							t[#t + 1] = string.format("%d:%.5f/%.5f", sgi, d(c.position0, a.position), d(c.position1, b.position))
						end)
					end
				end
				nms = nms .. (#t > 0 and (" ends off " .. table.concat(t, " ")) or "")
			end
			log("build ids t=" .. ck.at .. ": segments " .. table.concat(si, ",") .. " nodes " .. table.concat(ni, ",") .. " (node configurations " .. cfg .. ")" .. nms)
			-- (and summed for the checks, part "buildIds": every game gives a build the same ids, or the games went apart
			-- right there - an entity one game made and not the other, 2026-10-25 11:03 - long before it shows elsewhere. In
			-- the simulation's state: the script runs in more than one Lua state, and the interface's checks read it too)
			local okI, errI = pcall(function()
				local st = state:get() or {}
				local b = type(st.buildIds) == "table" and st.buildIds or {}
				b.n0, b.s0 = tonumber(b.n0) or 0, tonumber(b.s0) or 0
				local list = type(b.list) == "table" and b.list or {}
				list[#list + 1] = { at = ck.at, h = C.hashStr(0, ck.at .. ":" .. table.concat(si, ",") .. "|" .. table.concat(ni, ",")) }
				-- (the old ones folded into one sum: the checks count them all the same)
				local keep, old = {}, gameTime() - 600 * STEP
				for _, e in ipairs(list) do
					if (tonumber(e.at) or 0) <= old then b.n0 = b.n0 + 1; b.s0 = (b.s0 + (tonumber(e.h) or 0)) % 4294967296 else keep[#keep + 1] = e end
				end
				b.list = keep
				b.n, b.sum = nil, nil
				st.buildIds = b
				state:set(st)
			end)
			if not okI then log("build ids sum: " .. tostring(errI)) end
		else
			keep[#keep + 1] = ck
		end
	end
	SIM.idChecks = (#keep > 0) and keep or nil
end

local function captureNativeBuild(state, param)
	-- (before this build changes the world: the ids of the builds before it, see SIM.idResolve)
	if SIM.idChecks and os.getenv("MPFEVER_IDREADEARLY") ~= "0" then pcall(SIM.idResolve, state, true) end
	local st = state:get() or {}
	-- (a game without a lobby sends its builds to nobody: they are not kept, see H.solo)
	if st.solo then SIM.replayBuildAt = nil; return end
	R.CO = st.co
	local now = gameTime()
	SIM.replayBuildAt = nil   -- (see DET.wrapModEvents)
	-- (the build's town statistics, see SIM.townStats)
	local tstats = nil
	if SIM.alignShip then
		local okS, ts = pcall(SIM.townStats, param[1], param[2], param[4])
		if okS then tstats = ts else log("town stats not read: " .. tostring(ts)) end
	end
	-- diagnostic: what the game's town script takes from every player build (town reputation, see town_util.getProposalStats)
	-- and what it costs, on the builder's game and on the replaying ones alike: a replay that differs here makes the towns
	-- (script:towns) and the money drift apart
	pcall(function()
		local proposal, data, pi = param[1], param[2], param[4]
		if pi == false then return end
		local function impact(fn)
			local a, r, n = 0, 0, 0
			local okI, t = pcall(fn, data)
			if okI and type(t) == "table" then
				for _, v in pairs(t) do a = a + (v[1] or 0); r = r + (v[2] or 0); n = n + 1 end
			end
			return string.format("%.3f/%.3f/%d", a, r, n)
		end
		local tb, rem = 0, 0
		pcall(function()
			for i = 1, proposal.toRemove_native:size() do
				rem = rem + 1
				local c = api.engine.getComponent(proposal.toRemove_native:at(i), api.type.ComponentType.CONSTRUCTION)
				if c then tb = tb + #c.townBuildings end
			end
		end)
		local costs = "?"
		pcall(function() costs = tostring(data.costs) end)
		log("build stats t=" .. now .. ": costs " .. costs .. ", terrain alignment " .. impact(api.engine.util.town.getTerrainAlignmentImpact)
			.. ", auto removal " .. impact(api.engine.util.town.getAutoRemovalEntityImpact) .. ", removed " .. rem .. " (town buildings " .. tb .. ")")
	end)
	-- diagnostic: the ids this game gives to the new segments and nodes, logged once they exist ("build ids"). The same places
	-- must get the same ids on every game: a game that numbers them differently numbers everything after differently too
	-- (vehicles, people) and the games drift apart
	pcall(function()
		local sp = param[1].proposal
		local segs, nodes = {}, {}
		local function p3(v) return { x = v.x, y = v.y, z = v.z } end
		for i = 1, #sp.addedSegments do
			local c = sp.addedSegments[i].comp
			segs[i] = { p3(c.position0), p3(c.position1) }
		end
		for i = 1, #sp.addedNodes do nodes[i] = p3(sp.addedNodes[i].comp.position) end
		if #segs + #nodes > 0 then
			SIM.idChecks = SIM.idChecks or {}
			SIM.idChecks[#SIM.idChecks + 1] = { at = now, segs = segs, nodes = nodes, ticks = 0 }
		end
	end)
	if st.replay and st.replay.at == now and st.replay.n > 0 then
		st.replay.n = st.replay.n - 1     -- our own replay of a shipped action
		SIM.replayBuildAt = now
		-- (what it costs here, for the refund of a shipped native build: see REFUND.book)
		local rc = st.rcost and st.rcost[#st.rcost]
		local cl = REFUND.costOf(param)
		if rc and rc.at == now and cl then rc.got = (rc.got or 0) + cl; rc.n = (rc.n or 0) + 1; rc.tick = SIM.ctTick or 0 end
		-- (and its town statistics, against the builder's: see SIM.townStats; only for the replay announced, SIM.townTag)
		if tstats then pcall(SIM.townAdd, st, now, tstats, st.replay.tok) end
		-- (BUILDLEAD: a build this game released at once may land at this step too: taken for the replay, it would never be
		-- shipped. The interface avoids it (buildLeadState); this says when it happened anyway)
		if st.leadOut and #st.leadOut > 0 then
			log("BUILDLEAD WARNING: build at t=" .. tostring(now) .. " taken as a replay while a build released here at once (t="
				.. table.concat(st.leadOut, ",") .. ") is not captured yet: if it is the released one, the games now differ")
		end
		state:set(st)
		log("build at t=" .. tostring(now) .. " taken as a replay (" .. st.replay.n .. " more expected at this time)")
		return
	end
	local proposal, playerInitiated = nil, nil
	pcall(function() proposal, playerInitiated = param[1], param[4] end)
	if proposal == nil or playerInitiated == false then return end
	-- A terrain modification (raising / lowering the ground) alone: a script cannot read its height cells nor write them, so
	-- the native module copies them (terrain_out_<n>.txt, announced in native_events.log) when the engine applies the
	-- command; the other games get them back through an empty grid of the same size (replayTerrain). The terrain tools cannot
	-- be held like the others: the edit is made here at once and the others make it at the same game time when they can.
	local okt, terrainOnly = pcall(function()
		local g = proposal.terrain and proposal.terrain.baseHeightMod
		if not g or (g.width or 0) * (g.height or 0) <= 0 then return false end
		if #proposal.toAdd > 0 or #proposal.toRemove > 0 then return false end
		local sp = proposal.proposal
		for _, k in ipairs({ "nodesToAdd", "nodesToRemove", "edgesToAdd", "edgesToRemove", "edgeObjectsToAdd", "edgeObjectsToRemove" }) do
			local v = sp[k]
			if v ~= nil and #v > 0 then return false end
		end
		return true
	end)
	if okt and terrainOnly then
		local dims = nil
		pcall(function()
			local g = proposal.terrain.baseHeightMod
			dims = { x0 = g.x0, y0 = g.y0, w = g.width, h = g.height }
		end)
		log("terrain modification at t=" .. now .. (dims and (": " .. dims.w .. "x" .. dims.h .. " cells at " .. dims.x0 .. "," .. dims.y0) or ""))
		st.terrainEdits = (st.terrainEdits or 0) + 1
		st.out = st.out or {}
		st.outSeq = (st.outSeq or 0) + 1
		st.out[#st.out + 1] = { n = st.outSeq, at = now, paused = (st.pauseAt ~= nil and now >= st.pauseAt) or nil,
			fn = "terrainEdit", args = dims or {}, terrain = true, captured = now }
		while #st.out > 50 do table.remove(st.out, 1) end
		state:set(st)
		return
	end
	pcall(function()
		local g = proposal.terrain and proposal.terrain.baseHeightMod
		if g and (g.width or 0) * (g.height or 0) > 0 then
			log("WARNING: a build at t=" .. now .. " carries " .. g.width .. "x" .. g.height .. " terrain cells besides other content: the cells are not copied to the other games")
		end
	end)
	-- A build with nothing in it that a script can see (a stroke of the ground painter: its material grids are native only): there
	-- is nothing to rebuild on the other games, and shipping it would only make them replay an empty build (refused: a reload).
	local okE, isEmpty = pcall(function()
		if #proposal.toAdd > 0 or #proposal.toRemove > 0 or #proposal.parcelsToRemove > 0 then return false end
		local sp = proposal.proposal
		for _, k in ipairs({ "addedNodes", "removedNodes", "addedSegments", "removedSegments", "edgeObjectsToAdd", "edgeObjectsToRemove", "nodeConfigsToAdd", "nodeConfigsToRemove" }) do
			local v = sp[k]
			if v ~= nil and #v > 0 then return false end
		end
		return true
	end)
	if okE and isEmpty then
		st.emptyBuilds = (st.emptyBuilds or 0) + 1
		if st.emptyBuilds <= 5 then log("build at t=" .. now .. " has nothing a script can see (ground paint?): not shipped to the other games (they do not get the paint)") end
		state:set(st)
		return
	end
	-- Trees, plants and rocks placed with the brush: constructions without a file, their models listed in the proposal. A script
	-- cannot make that kind of construction: the other games build the same models (same places) with the mod's own construction
	-- (mpfever_asset.con, see replayAssets).
	-- The bulldozer on trees builds the same way: the group it took trees from is removed and its other trees are added back in one
	-- construction without a file. On every tree of a group (or on a group of one tree) it only removes the group: that build took
	-- the general path, where nothing removes a group of trees, and the other games kept it. It comes here too now, and so does a
	-- build of the mod's own asset construction made by a script (the treeerase autotest): the same trees for the other games.
	-- MPFEVER_ASSETCAPTURE=0: as before (constructions without a file only, at least one; removals described all in one go)
	local assetCap = os.getenv("MPFEVER_ASSETCAPTURE") ~= "0"
	local okA, assets = pcall(function()
		local n = #proposal.toAdd
		if n == 0 then return (assetCap and SIM.treeRemovalOnly(proposal)) and {} or nil end
		local list = {}
		for i = 1, n do
			local ce = proposal.toAdd[i]
			local f = tostring(ce.fileName)
			if f ~= "" and not (assetCap and R.isAssetFile(f)) then return nil end
			local models = {}
			local con = ce.construction
			for s = 1, #con.subconstructions do
				local ms = con.subconstructions[s].models
				for k = 1, #ms do
					local m = ms[k]
					local id = m.id
					if type(id) == "number" then id = api.res.modelRep.getName(id) end
					local t, tf = {}, m.transf
					for q = 1, 16 do t[q] = tf[q] end
					models[#models + 1] = { id = tostring(id), transf = t }
				end
			end
			-- (the mod's construction with no model read here: the general path, the others would get a marker in its place)
			if f ~= "" and #models == 0 then return nil end
			list[#list + 1] = { transf = C.marshal(ce.transf), models = models, player = ce.playerEntity }
		end
		return list
	end)
	if not okA then
		-- constructions without a file that could not be read (a brush build of an unknown kind): not shipped (a difference of
		-- decoration only, the others would refuse to rebuild it)
		local blank = false
		pcall(function() blank = #proposal.toAdd > 0 and tostring(proposal.toAdd[1].fileName) == "" end)
		if (st.assetErr or 0) < 3 then
			st.assetErr = (st.assetErr or 0) + 1
			log("asset capture failed (" .. tostring(assets):sub(1, 160) .. ")" .. (blank and ": not shipped" or ""))
			pcall(function() C.appendFile(C.DIR .. BS .. "raw_builds.txt", "==== asset capture failed t=" .. now .. NL .. C.dump(proposal):sub(1, 40000) .. NL) end)
		end
		if blank then state:set(st) return end
	end
	if okA and assets and (#assets > 0 or assetCap) then
		local removed, lost = {}, 0
		if assetCap then
			-- (each removal on its own: one that cannot be described is logged with what it is made of, and shipped as lost, so that
			-- the other games resync at once instead of keeping it, see replayAssets. 0.5.1 dropped it without a word)
			local nrm = 0
			pcall(function() nrm = #proposal.toRemove end)
			-- (a group of trees described by a tree this build takes away, not by one it adds back: see R.describe's kept.
			-- MPFEVER_ASSETFELLED=0: as before, by its first tree)
			local kept = nil
			if nrm > 0 and os.getenv("MPFEVER_ASSETFELLED") ~= "0" then
				local okK, g = pcall(R.keptGrid, assets)
				if okK then kept = g else log("assets: the trees kept not read: " .. tostring(g):sub(1, 120)) end
			end
			for i = 1, nrm do
				local e = nil
				pcall(function() e = proposal.toRemove[i] end)
				local okd, d = pcall(R.describe, "con", e, kept)
				if okd and type(d) == "table" then
					d.__ref = true
					removed[#removed + 1] = d
				else
					lost = lost + 1
					pcall(SIM.assetDiag, e, okd and "not described" or ("describe failed: " .. tostring(d):sub(1, 120)))
				end
			end
		else
			pcall(function()
				for i = 1, #proposal.toRemove do
					local d = R.describe("con", proposal.toRemove[i])
					if d then d.__ref = true; removed[#removed + 1] = d end
				end
			end)
		end
		for _, as in ipairs(assets) do
			if type(as.player) == "number" and as.player >= 0 then
				local co = R.CO and CO.idOfEntity(R.CO, as.player) or nil
				as.player = co and { __ref = true, k = "player", id = as.player, co = co } or nil
			else
				as.player = nil
			end
		end
		local nm = 0
		for _, as in ipairs(assets) do nm = nm + #as.models end
		st.assetBuilds = (st.assetBuilds or 0) + 1
		-- (the first ones in full, for a bug report)
		if st.assetBuilds <= 2 then
			pcall(function() C.appendFile(C.DIR .. BS .. "raw_builds.txt", "==== assets t=" .. now .. NL .. C.dump(proposal):sub(1, 40000) .. NL) end)
		end
		-- (every one that removes something: the bulldozer on trees, whose removal must be the same on every game)
		if st.assetBuilds <= 10 or #removed > 0 or lost > 0 then
			local first = assets[1] and assets[1].models[1] and assets[1].models[1].id
			log("assets placed at t=" .. now .. ": " .. #assets .. " construction(s), " .. nm .. " model(s) (" .. tostring(first) .. "...), " .. #removed .. " removed"
				.. (assetCap and (", " .. lost .. " not described") or ""))
		end
		st.out = st.out or {}
		st.outSeq = (st.outSeq or 0) + 1
		st.out[#st.out + 1] = { n = st.outSeq, at = now, paused = (st.pauseAt ~= nil and now >= st.pauseAt) or nil,
			fn = "assetBuild", args = { assets = assets, toRemove = removed, lost = lost > 0 and lost or nil }, captured = now }
		if st.leadOut and #st.leadOut > 0 then table.remove(st.leadOut, 1) end   -- (BUILDLEAD: the released build, captured)
		while #st.out > 50 do table.remove(st.out, 1) end
		state:set(st)
		return
	end
	-- diagnostic for the asset (tree) brush: its constructions have no file, their models are listed in the proposal
	pcall(function()
		local n = #proposal.toAdd
		local firstBlank = nil
		for i = 1, n do if tostring(proposal.toAdd[i].fileName) == "" then firstBlank = i; break end end
		if not firstBlank or (st.dynLogged or 0) >= 4 then return end
		st.dynLogged = (st.dynLogged or 0) + 1
		st.dynDiag = now
		local ce = proposal.toAdd[firstBlank]
		local con = ce.construction
		local nsub, nmod, firstModel = 0, 0, "?"
		pcall(function()
			nsub = #con.subconstructions
			for _, sc in ipairs(con.subconstructions) do
				nmod = nmod + #sc.models
				if firstModel == "?" and sc.models[1] then firstModel = tostring(sc.models[1].id) end
			end
		end)
		local pd = ""
		pcall(function() pd = C.dump(con.params):sub(1, 200) end)
		log("asset construction(s) at t=" .. now .. ": " .. n .. " without a file; first: construction.fileName '" .. tostring(con and con.fileName) .. "', desc.fileName '"
			.. tostring(ce.desc and ce.desc.fileName) .. "', " .. nsub .. " subconstruction(s), " .. nmod .. " model(s), first model " .. firstModel .. ", params " .. pd)
	end)
	local c0 = os.clock()
	log("capture: start t=" .. now)
	-- MPFEVER_SLOWCAPTURE=<seconds> (tests): each capture takes that much longer, as a big build does (a street through a town
	-- that took 28 town buildings away: 1.7 s); the simulation stands still meanwhile, the interface runs on
	local slow = tonumber(os.getenv("MPFEVER_SLOWCAPTURE") or "")
	if slow and slow > 0 then
		while os.clock() - c0 < slow do end
		log("capture: held back " .. slow .. " s (MPFEVER_SLOWCAPTURE)")
	end
	local okc, compact = pcall(C.compactProposal, proposal)
	-- (0.6.12: its size is no longer written out here, a whole C.ser of it, 0.15 s of a big station's capture while the simulation
	-- stood; the interface logs it when it ships it. MPFEVER_CAPSIZE=1: here, as before)
	log("capture: compact " .. string.format("%.3f", os.clock() - c0) .. " s" .. (os.getenv("MPFEVER_CAPSIZE") == "1" and (", " .. #C.ser(compact or {}) .. " bytes") or "") .. C.mapSizes(compact))
	if not okc then
		log("native build capture failed at t=" .. now .. ": " .. tostring(compact) .. " (desync)")
		return
	end
	-- (diagnostic, MPFEVER_RAWBUILDS=1: the first native proposals in full. Dumping a big one took the capture 4 to 74 s on a
	-- large map while the simulation stood still: the build counted as refused, the others ran on and got it late)
	st.rawLogged = (st.rawLogged or 0) + 1
	if st.rawLogged <= 6 and os.getenv("MPFEVER_RAWBUILDS") == "1" then
		C.appendFile(C.DIR .. BS .. "raw_builds.txt", "==== t=" .. now .. NL .. C.dump(proposal):sub(1, 60000) .. NL
			.. "---- compact" .. NL .. C.ser(compact) .. NL)
	end
	local args = { n = 4, [1] = compact, [2] = { __player = true }, [3] = false, [4] = true }
	local okt, errt = pcall(R.translateOut, "makeWorldBuildProposalCmd", args, reverseOf(st.bind))
	if not okt then log("reference translation failed: " .. tostring(errt)) end
	if false and not st.experimented and #((compact.proposal or {}).addedSegments or {}) > 0 then
		st.experimented = true
		local oke, erre = pcall(streetExperiments, compact, proposal)
		if not oke then log("street experiments failed: " .. tostring(erre)) end
	end
	log("capture: translated " .. string.format("%.3f", os.clock() - c0) .. " s")
	-- the same build as an action this game just applied, at the same moment: the engine's second application of it, which
	-- every game makes by itself (shipped, each game replayed the other's copy late)
	do
		local okg, sig = pcall(C.buildSig, compact)
		if okg and sig and st.replaySigs and st.replaySigs.at == now then
			for i, s in ipairs(st.replaySigs.list or {}) do
				-- (0.8.6, #278: and the same constructions taken away, see C.sigSame; MPFEVER_SIGRM=0 makes no "|rm|" part)
				if (C.sigSame and C.sigSame(s, sig)) or s == sig then
					-- (once: a third build alike at this time is the player's own)
					if os.getenv("MPFEVER_SIGCON") ~= "0" then table.remove(st.replaySigs.list, i) end
					log("build at t=" .. now .. ": the same as the action just applied here (the engine applies it again): not shipped")
					state:set(st)
					return
				end
			end
			log("capture: build " .. sig .. " differs from the action(s) applied at this time (" .. table.concat(st.replaySigs.list or {}, " ; ") .. ")")
		end
	end
	local ownerCo = nil
	if R.CO and R.CO.mode == "separate" then
		-- who the captured build says it is for (companies mode): a company number per owner reference
		local tally, seen = {}, 0
		local function walk(t, depth)
			if type(t) ~= "table" or depth > 7 or seen > 20000 then return end
			seen = seen + 1
			if t.k == "player" and t.co then tally[t.co] = (tally[t.co] or 0) + 1 end
			for _, v in pairs(t) do if type(v) == "table" then walk(v, depth + 1) end end
		end
		pcall(walk, args, 0)
		local parts = {}
		for co, n in pairs(tally) do parts[#parts + 1] = "company " .. co .. " x" .. n end
		table.sort(parts)
		log("capture: owner references: " .. (#parts > 0 and table.concat(parts, ", ") or "none"))
		-- (0.6.10: one company named: the build is for it, see the shipping of G.natShipIds)
		if #parts == 1 then ownerCo = next(tally) end
	end
	-- self-check: can this build be rebuilt from what is shipped? (factories only, nothing is applied)
	st.selfChecks = (st.selfChecks or 0) + 1
	if false and st.selfChecks <= 12 then
		local oks, errs = pcall(function()
			local margs = C.copy(args)
			local missing = R.translateIn(margs, st.bind or {})
			local cmd, label, fails = buildCommand("makeWorldBuildProposalCmd", C.ser(margs), BUILD_TRIES)
			local nObj = #((compact.proposal or {}).edgeObjectsToAdd or {})
			log("self-check build t=" .. now .. " (" .. #(compact.toAdd or {}) .. " construction(s), "
				.. #((compact.proposal or {}).addedSegments or {}) .. " segment(s), " .. nObj .. " stop(s)): "
				.. (cmd and ("replayable as '" .. label .. "'") or "NOT replayable")
				.. (#missing > 0 and (" ; unresolved here: " .. table.concat(missing, ",")) or ""))
			if #fails > 0 then log("  refused: " .. table.concat(fails, " | "):sub(1, 1500)) end
			if #C.errors > 0 then log("  notes: " .. table.concat(C.errors, " ; "):sub(1, 300)) end
		end)
		if not oks then log("self-check failed: " .. tostring(errs)) end
		if st.selfChecks <= 3 then
			local okn, errn = pcall(function()
				local c2 = api.cmd.makeWorldBuildProposalCmd(proposal, nil, true, false)
				log("  probe: the captured native proposal itself " .. (c2 and "OK" or "nil"))
			end)
			if not okn then log("  probe failed: " .. shortErr(errn)) end
		end
	end
	st.out = st.out or {}
	st.outSeq = (st.outSeq or 0) + 1
	-- applied natively here at "now": the other games apply it at the same game time
	log("capture: checked " .. string.format("%.3f", os.clock() - c0) .. " s")
	local hasObjects = #((compact.proposal or {}).edgeObjectsToAdd or {}) > 0
	-- (ts: its town statistics, which the replaying games compare with their replay's, see SIM.townStats)
	st.out[#st.out + 1] = { n = st.outSeq, at = now, paused = (st.pauseAt ~= nil and now >= st.pauseAt) or nil,
		fn = "makeWorldBuildProposalCmd", args = args, captured = now, ready = not hasObjects, cost = REFUND.on and REFUND.costOf(param) or nil,
		ts = tstats, oco = ownerCo }
	if st.leadOut and #st.leadOut > 0 then table.remove(st.leadOut, 1) end   -- (BUILDLEAD: the released build, captured)
	st.lastCapture = hasObjects and { n = st.outSeq, at = now } or nil
	while #st.out > 50 do table.remove(st.out, 1) end
	state:set(st)
end

-- After the native apply of a captured build with stops: read what the engine created (model, position on the edge)
local function enrichAfterBuild(state, param)
	local st = state:get() or {}
	local lc = st.lastCapture
	if not lc or lc.at ~= gameTime() then return end
	st.lastCapture = nil
	local o = nil
	for _, x in ipairs(st.out or {}) do if x.n == lc.n then o = x end end
	if not o then state:set(st); return end
	o.ready = true
	local compact = o.args and o.args[1]
	local list = compact and compact.proposal and compact.proposal.edgeObjectsToAdd or {}
	local EO = api.type.ComponentType.EDGE_OBJECT
	local function edgeObject(e)
		if type(e) ~= "number" or e < 0 then return nil end
		local ok, c = pcall(function() return api.engine.getComponent(e, EO) end)
		return ok and c or nil
	end
	-- candidates: the proposal's own result entities, then every result entity that is an edge object
	local fromProposal, results = {}, {}
	pcall(function()
		local eo = param[1].proposal.edgeObjectsToAdd
		for i = 1, #eo do fromProposal[i] = eo[i].resultEntity end
	end)
	pcall(function()
		local res = param[3]
		for i = 1, #res do
			local e = res[i]
			if type(e) ~= "number" then pcall(function() e = e[1] end) end
			if edgeObject(e) then results[#results + 1] = e end
		end
	end)
	local found = 0
	for i, entry in ipairs(list) do
		local e = edgeObject(fromProposal[i]) and fromProposal[i] or results[i]
		local c = edgeObject(e)
		if c then
			entry.model = c.edgeObjectConstruction
			entry.param = c.param
			entry.params = C.marshal(c.params)
			found = found + 1
			log("stop captured: model=" .. tostring(entry.model) .. " param=" .. tostring(entry.param) .. " left=" .. tostring(entry.left))
		end
	end
	if found < #list then
		log("stop details: " .. found .. "/" .. #list .. " found (proposal ids " .. C.ser(fromProposal) .. ", result edge objects " .. C.ser(results) .. ")")
	end
	state:set(st)
end

-- (0.6.10) One company per player: a station, stop or depot put on another company's shared street (its road rule open; one not
-- shared is turned down in the tool, see G.streetVeto) made the street's new pieces the builder's, the game's own rule ("the
-- street no longer belongs to me", 2026-11-01). The user's rule: a shared street stays its company's. Before the build is
-- applied ("pre"), the street segments it takes away that belong to a company whose roads are open are noted by their end
-- nodes; right after ("post", the same step), each new street segment of the build that starts or ends at one of those nodes,
-- belongs to another company and is not part of a construction (a station's own segments stay the station's) is given back to
-- the old owner (makeEntitySetPlayerCmd). Every game applies the build at the same step, the builder's tool build as the others'
-- replays, and does the same. MPFEVER_KEEPSTREETOWNER=0: the builder's, as before
SIM.keepStreetOwner = function(phase, param)
	if os.getenv("MPFEVER_KEEPSTREETOWNER") == "0" then return end
	if phase == "pre" then
		SIM.ksoEnds = nil
		local reg = R.CO
		if type(reg) ~= "table" or reg.mode ~= "separate" then return end
		local E = C.eco()
		if not (E and E.roadRule) then return end
		local removed = nil
		pcall(function() removed = param[1].proposal.removedSegments end)
		if removed == nil then return end
		if #removed > 0 and (SIM.ksoPre or 0) < 5 then
			SIM.ksoPre = (SIM.ksoPre or 0) + 1
			local e1, o1 = nil, nil
			pcall(function() e1 = removed[1].entity; o1 = R.ownerOf(e1) end)
			log("companies: street owners: a build takes away " .. #removed .. " segment(s), the first " .. tostring(e1) .. " of " .. tostring(o1) .. " (company " .. tostring(o1 and CO.idOfEntity(reg, o1)) .. ")")
		end
		local CT = api.type.ComponentType
		local ends, n = {}, 0
		for i = 1, #removed do
			local e = nil
			pcall(function() e = removed[i].entity end)
			if type(e) == "number" and e >= 0 then
				local okS, street = pcall(api.engine.getComponent, e, CT.BASE_EDGE_STREET)
				local owner = (okS and street) and R.ownerOf(e) or nil
				local co = type(owner) == "number" and CO.idOfEntity(reg, owner) or nil
				local c = co and CO.find(reg, co) or nil
				-- (the first few streets of a company taken away, in the log: what was seen)
				if c and (SIM.ksoSeen or 0) < 5 then
					SIM.ksoSeen = (SIM.ksoSeen or 0) + 1
					log("companies: street owners: the build takes away street " .. e .. " of company " .. tostring(co) .. " (roads " .. tostring(E.roadRule(reg, c).rule) .. ")")
				end
				if c and E.roadRule(reg, c).rule == "open" then
					local okB, be = pcall(api.engine.getComponent, e, CT.BASE_EDGE)
					if okB and be then
						ends[be.node0] = owner
						ends[be.node1] = owner
						n = n + 1
					end
				end
			end
		end
		if n > 0 then
			-- (the build's new segments by their places: the engine gives no list of what it made, see the "build ids")
			local segs = {}
			pcall(function()
				local added = param[1].proposal.addedSegments
				for i = 1, #added do
					local c = added[i].comp
					segs[#segs + 1] = { { x = c.position0.x, y = c.position0.y, z = c.position0.z }, { x = c.position1.x, y = c.position1.y, z = c.position1.z } }
				end
			end)
			local okT, t = pcall(gameTime)
			SIM.ksoEnds = { at = okT and t or nil, ends = ends, segs = segs }
		end
		return
	end
	local k = SIM.ksoEnds
	SIM.ksoEnds = nil
	if not k then return end
	local okT, t = pcall(gameTime)
	if not okT or t ~= k.at then log("companies: street owners: the build applied at t=" .. tostring(t) .. ", not " .. tostring(k.at)); return end
	local res = R.idsAt(k.segs or {}, {})
	local CT = api.type.ComponentType
	local given, why = 0, {}
	for i = 1, #res do
		local e = res[i]
		if type(e) == "number" and e >= 0 then
			local okS, street = pcall(api.engine.getComponent, e, CT.BASE_EDGE_STREET)
			local okB, be = pcall(api.engine.getComponent, e, CT.BASE_EDGE)
			local to = (okS and street and okB and be) and (k.ends[be.node0] or k.ends[be.node1]) or nil
			local now = to and R.ownerOf(e) or nil
			local w = e .. ":" .. ((okS and street) and "s" or "-") .. "/" .. tostring(okB and be and be.node0) .. "-" .. tostring(okB and be and be.node1) .. "/" .. tostring(to) .. "/" .. tostring(now)
			if to and type(now) == "number" and now >= 0 and now ~= to then
				local okC, con = pcall(api.engine.system.streetConnectorSystem.getConstructionEntityForEdge, e)
				w = w .. "/con " .. tostring(con)
				-- (sent at the simulation's next update, SIM.keepStreetFlush: the engine refuses a command sent from this event,
				-- "Unknown exception" in the autotest ko6)
				if not (okC and type(con) == "number" and con >= 0) then
					SIM.ksoQueue = SIM.ksoQueue or {}
					SIM.ksoQueue[#SIM.ksoQueue + 1] = { e = e, to = to }
					given = given + 1
				end
			end
			why[#why + 1] = w
		end
	end
	local ends = {}
	for nd, o in pairs(k.ends) do ends[#ends + 1] = tostring(nd) .. ">" .. tostring(o) end
	if given > 0 then log("companies: " .. given .. " new piece(s) of a shared street to give back to its company (t=" .. tostring(t) .. ")")
	elseif (SIM.ksoNone or 0) < 5 then SIM.ksoNone = (SIM.ksoNone or 0) + 1; log("companies: street owners: none of the build's " .. #res .. " new segment(s) given back (" .. table.concat(why, ", ") .. "; ends " .. table.concat(ends, ",") .. ")") end
end

-- the pieces SIM.keepStreetOwner noted, given back at the simulation's update (every game at the same step), when their owner is
-- still the builder's
SIM.keepStreetFlush = function()
	local q = SIM.ksoQueue
	if not q then return end
	SIM.ksoQueue = nil
	local n = 0
	for _, x in ipairs(q) do
		local now = R.ownerOf(x.e)
		if type(now) == "number" and now >= 0 and now ~= x.to then
			local ok, err = pcall(function() api.cmd.sendCommand(api.cmd.makeEntitySetPlayerCmd(x.e, x.to)) end)
			if ok then n = n + 1 else log("companies: street owners: segment " .. x.e .. " not given back (" .. tostring(err):sub(1, 120) .. ")") end
		end
	end
	local okT, t = pcall(gameTime)
	if n > 0 then log("companies: " .. n .. " new piece(s) of a shared street given back to its company (t=" .. tostring(okT and t) .. ")") end
end

local function handleEvent(userParams, state, src, id, name, param)
	if not C.ACTIVE then return end
	SIM.evN = (SIM.evN or 0) + 1
	if id == "apply_command" and name == "onPostBuildProposal" then
		log("engine: post build t=" .. tostring(gameTime()))
		-- (0.8.6) the build's own ids, read as soon as the engine has applied it: with Responsive builds a player's next build
		-- lands 2 steps later and can split a segment of this one before the read two steps after; that game read -1 where the
		-- others read the segment, and "buildIds" told a difference that was none, 49 minutes before the real drift (#274,
		-- Peter's build at t=29110400). Every game reads at the same place now: right after that build. MPFEVER_IDREADPOST=0: as
		-- before (two steps after, or before the next captured build)
		if SIM.idChecks and SIM.idReadPost() then pcall(SIM.idResolve, state, "post") end
		do
			local okK, errK = pcall(SIM.keepStreetOwner, "post", param)
			if not okK and not SIM.ksoFailed then SIM.ksoFailed = true; log("companies: street owners: " .. tostring(errK)) end
		end
		if os.getenv("MPFEVER_CONDUMP") then
			pcall(function()
				local lines = {}
				for _, e in ipairs(R.entitiesWith("CONSTRUCTION")) do
					local c = api.engine.getComponent(e, api.type.ComponentType.CONSTRUCTION)
					local pp = c and c.transf and R.matPos(c.transf)
					if pp then lines[#lines + 1] = string.format("%s %.1f,%.1f #%d", tostring(c.fileName):match("[^/]+$"), pp.x, pp.y, e) end
				end
				table.sort(lines)
				local f = C.IO.open(C.DIR .. BS .. "conb_" .. tostring(gameTime()) .. ".txt", "wb")
				if f then f:write(table.concat(lines, NL) .. NL); f:close() end
			end)
		end
		local ok, err = pcall(enrichAfterBuild, state, param)
		if not ok then log("onPostBuildProposal failed: " .. tostring(err)) end
		pcall(function()
			local st = state:get() or {}
			if st.dynDiag ~= gameTime() then return end
			st.dynDiag = nil
			state:set(st)
			local res = param[3]
			local shown = 0
			for i = 1, #res do
				local e = res[i]
				if type(e) ~= "number" then pcall(function() e = e[1] end) end
				local okc, c = pcall(function() return api.engine.getComponent(e, api.type.ComponentType.CONSTRUCTION) end)
				if okc and c and shown < 3 then
					shown = shown + 1
					local pd = ""
					pcall(function() pd = C.dump(c.params):sub(1, 160) end)
					log("asset construction entity " .. tostring(e) .. ": fileName '" .. tostring(c.fileName) .. "' params " .. pd .. " transf " .. tostring(R.matPos(c.transf) and R.matPos(c.transf).x))
				end
			end
		end)
		return
	end
	if id == "apply_command" and name == "onPreBuildProposal" then
		-- (0.6.10: the shared streets of another company this build takes away, see SIM.keepStreetOwner)
		local okK, errK = pcall(SIM.keepStreetOwner, "pre", param)
		if not okK and not SIM.ksoFailed then SIM.ksoFailed = true; log("companies: street owners: " .. tostring(errK)) end
		-- (0.6: this game's captures so far, to tell its own build shipped to the others, see SIM.featNative)
		local seq0 = SIM.featOn and SIM.featSeq(state) or nil
		local ok, err = pcall(captureNativeBuild, state, param)
		if not ok then log("onPreBuildProposal capture failed: " .. tostring(err)) end
		-- (0.6) the game options' modules hear the tools' builds, on every game at the build's step (nothing while no option is on)
		if SIM.featOn then
			local okF, errF = pcall(SIM.featNative, state, param, seq0)
			if not okF then log("options: onAction of a build failed: " .. tostring(errF)) end
		end
		return
	end

	if id ~= "mpfever" then
		-- (0.6) the game's own script events, for the game options' modules that hear them (nothing while no option is on)
		if SIM.featHears then
			local okF, errF = pcall(SIM.featGameEvent, state, src, id, name, param)
			if not okF then log("options: onGameEvent failed: " .. tostring(errF)) end
		end
		return
	end
	local ok, err = pcall(function()
		local st = state:get() or {}
		if name == "queue" then
			st.q = st.q or {}
			local dk = doneKey(param)
			local dup = dk and st.doneUid and st.doneUid[dk]
			for _, a in ipairs(st.q) do if dk and doneKey(a) == dk then dup = true end end
			if dup then log("action " .. tostring(param.uid) .. " queued twice: ignored") else st.q[#st.q + 1] = param end
		elseif name == "pause_at" then
			st.pauseAt = param.at
			st.pausedAt = nil
		-- (0.7.13, #168: a paused action's player's earlier actions still in the queue, see SIM.ptPull and G.pullHold)
		elseif name == "pt_pull" then
			SIM.ptPull(st, param, gameTime())
		elseif name == "unqueue" then
			SIM.unqueue(st, param, gameTime())
		elseif name == "pt_pull_done" then
			if st.pulled and type(param) == "table" and st.pulled.tok == param.tok then st.pulled = nil end
		elseif name == "resume" then
			st.pauseAt = nil
			st.pausedAt = nil
		elseif name == "bind" then
			st.bind = st.bind or {}
			st.bind[param.key] = param.e
		elseif name == "depot_toll" then
			SIM.noteDepotToll(st.co, param)
		elseif name == "co_apply" then
			-- (an error is told: the interface waits for this join's company until its time runs out, see pumpCompanies)
			local okc, errc = pcall(coApply, st, param)
			if not okc then log("companies: co_apply " .. tostring(param and param.fn) .. " failed: " .. tostring(errc)) end
		elseif name == "broke" then
			-- test (scenario broke): the savegame's company spends nearly all its money
			local M = loanMods()
			if M and st.co and st.co.canon then
				local acc = api.engine.getComponent(st.co.canon, api.type.ComponentType.ACCOUNT)
				local have = acc and acc.balance or 0
				coBook(st.co.canon, M.lu.makeLoan(-(have + 100000), -1))
				log("test: the savegame's company spent " .. tostring(have + 100000))
			end
		elseif name == "share" then
			-- a company's setting for one of its stations (its window), for the other companies' vehicles: { key, rule, fee } with
			-- rule "co" (no setting of its own: the company's rule, see mpfever_eco.lua's stationRule), "open", "private" or "toll"
			-- (fee per stop). The form before 0.5.2, { key, fee }, stays: fee 0 = private, else that toll.
			-- Kept in reg.stationRule[key] = { rule, fee, co } (the company that set it: its "every station" choice clears them);
			-- a fee of 0.5.1 under the same key (reg.shares) goes.
			local reg = st.co
			if reg and reg.mode == "separate" and type(param.key) == "string" then
				local okS, errS = pcall(function()
					-- (a key "id:<n>" names the station by its entity id, which may be another station on another game: the
					-- setting would apply on some games only, and so would its fees. Refused on every game; the station window
					-- offers no choice for it. MPFEVER_IDKEYCHECK=0: as before)
					if param.key:sub(1, 3) == "id:" and os.getenv("MPFEVER_IDKEYCHECK") ~= "0" then
						log("companies: share of " .. param.key .. " refused (a station known by its entity id only)")
						return
					end
					local found = nil
					for _, sg in ipairs(R.entitiesWith("STATION_GROUP")) do
						if R.sgKey(sg) == param.key then found = sg break end
					end
					local owner = found and CO.idOfEntity(reg, R.ownerOf(found)) or nil
					local fee = math.max(0, math.floor(tonumber(param.fee) or 0))
					local rule = param.rule
					if rule == nil then rule = fee > 0 and "toll" or "private" end
					rule = tostring(rule)
					local why = nil
					if not (owner and owner == param.mpfCo) then why = "owner " .. tostring(owner) .. ", asked by " .. tostring(param.mpfCo)
					elseif rule ~= "co" and rule ~= "open" and rule ~= "private" and rule ~= "toll" then why = "rule " .. rule
					elseif rule == "toll" and fee <= 0 then why = "a toll of " .. fee end
					if why then
						log("companies: share of " .. tostring(param.key) .. " refused (" .. why .. ")")
						return
					end
					reg.stationRule = reg.stationRule or {}
					if rule == "co" then
						reg.stationRule[param.key] = nil
					else
						reg.stationRule[param.key] = { rule = rule, fee = rule == "toll" and fee or 0, co = owner }
					end
					if reg.shares then
						reg.shares[param.key] = nil
						if next(reg.shares) == nil then reg.shares = nil end
					end
					if next(reg.stationRule) == nil then reg.stationRule = nil end
					-- (the vehicles' next stops are read afresh: the fees count from the next look on, see E.stationFees.
					-- MPFEVER_FEESCAN=0: kept, as before)
					if os.getenv("MPFEVER_FEESCAN") ~= "0" then reg.vstop = nil end
					log("companies: company " .. owner .. " station " .. param.key .. ": " .. (rule == "co" and "the company's rule"
						or rule == "toll" and (fee .. " per stop") or rule))
				end)
				if not okS then log("companies: share failed: " .. tostring(errS)) end
			end
		elseif name == "ai_loan" then
			-- a computer company in debt takes the first loan on offer to it, as a player does from the loan window (see
			-- mpfever_ai.lua): every game takes the same offer at the same step. A player's company cannot send it.
			local reg = st.co
			local c = reg and reg.mode == "separate" and CO.find(reg, tonumber(param.mpfCo)) or nil
			local okL, errL = pcall(function()
				if not (c and type(c.key) == "string" and c.key:sub(1, 3) == "ai:") then log("companies: ai_loan refused to company " .. tostring(param.mpfCo)); return end
				local lt = coLoanTable(st, c.id)
				local now = gameTime()
				-- (0.5.14) at most param.max loans; with param.pick == 1 the offer of the lowest monthly payment (amount / months, plus
				-- its interest). The command's parameters and this simulation's offers are the same on every game: the same choice.
				-- Without them: the first offer, as before
				local most = tonumber(param.max)
				if most and #(lt and lt.obtainedLoans or {}) >= most then log("companies: computer company " .. c.id .. " has " .. most .. " loan(s) already"); return end
				local M = tonumber(param.pick) == 1 and loanMods() or nil
				local offer, pay = nil, nil
				for _, loan in ipairs(lt and lt.availableLoans or {}) do
					if type(loan.amount) == "number" and not (loan.cooldownUntil and loan.cooldownUntil > now) then
						if M then
							local p = loan.amount / math.max(1, M.lu.getDurationInMonths(loan.duration or 0)) * (1 + (loan.percentage or 0))
							if not pay or p < pay then offer, pay = loan, p end
						elseif not offer then offer = loan end
					end
				end
				-- (0.6.9) param.need (mpfever_ai.lua, MPFEVER_AILOANNEED): the smallest offer that covers it, the lowest monthly
				-- payment between equal ones; none covers it: the largest. The lowest payment alone took the largest (59 million)
				local need = M and tonumber(param.need)
				if need then
					local fit, big = nil, nil
					for _, loan in ipairs(lt and lt.availableLoans or {}) do
						if type(loan.amount) == "number" and not (loan.cooldownUntil and loan.cooldownUntil > now) then
							local p = loan.amount / math.max(1, M.lu.getDurationInMonths(loan.duration or 0)) * (1 + (loan.percentage or 0))
							if loan.amount >= need and (not fit or loan.amount < fit.amount or (loan.amount == fit.amount and p < fit.p)) then fit = { loan = loan, amount = loan.amount, p = p } end
							if not big or loan.amount > big.amount or (loan.amount == big.amount and p < big.p) then big = { loan = loan, amount = loan.amount, p = p } end
						end
					end
					offer = (fit or big or {}).loan or offer
				end
				if not offer then log("companies: no loan on offer to computer company " .. c.id); return end
				coLoanEvent(st, c.id, "Obtain", { offer, offer })
			end)
			if not okL then log("companies: ai_loan failed: " .. tostring(errL)) end
		elseif name == "ai_repay" then
			-- (0.5.14) a computer company with money to spare repays its oldest loan, as a player does from the loan window, when its
			-- money on this simulation, at this step, covers the loan and its interest plus what it keeps back (param.keep): every
			-- game decides the same. A player's company cannot send it. (mpfever_ai.lua: MPFEVER_AIREPAY=0, never sent)
			local reg = st.co
			local c = reg and reg.mode == "separate" and CO.find(reg, tonumber(param.mpfCo)) or nil
			local okR, errR = pcall(function()
				if not (c and c.ent and type(c.key) == "string" and c.key:sub(1, 3) == "ai:") then log("companies: ai_repay refused to company " .. tostring(param.mpfCo)); return end
				local M = loanMods()
				local lt = coLoanTable(st, c.id)
				local loan = lt and lt.obtainedLoans and lt.obtainedLoans[1]
				if not (M and loan) then return end
				local amount = M.lu.getFullLoanAndInterestPayBack(loan)
				local bal = api.engine.util.finance.getPlayersBalance(c.ent)
				local keep = math.max(0, tonumber(param.keep) or 0)
				if type(bal) ~= "number" or type(amount) ~= "number" or bal < amount + keep then
					log("companies: computer company " .. c.id .. " cannot repay its loan yet (" .. tostring(bal) .. " for " .. tostring(amount) .. " + " .. keep .. ")")
					return
				end
				coLoanEvent(st, c.id, "Repay", { loan, loan })
			end)
			if not okR then log("companies: ai_repay failed: " .. tostring(errR)) end
		elseif name == "recolor" then
			-- a company picks another colour in the MPFever window (one no other company has)
			local reg = st.co
			local c = reg and reg.mode == "separate" and CO.find(reg, tonumber(param.mpfCo)) or nil
			if c and CO.colorFree(reg, param.color, c.id) then
				c.color = tonumber(param.color)
				c.colorPicked = true
				pcall(SIM.coRecolor, st, c, os.getenv("MPFEVER_LINECOLOR") == "1")
			else
				log("companies: colour " .. tostring(param.color) .. " refused to company " .. tostring(param.mpfCo))
			end
		elseif name == "give" then
			-- a company gives money to another one (MPFever window): booked on both accounts at the same step on every game
			local reg = st.co
			local from = reg and tonumber(param.mpfCo)
			local to = reg and tonumber(param.to)
			local amount = math.floor(tonumber(param.amount) or 0)
			local cf, ct = from and CO.find(reg, from), to and CO.find(reg, to)
			local why = nil
			if not (reg and reg.mode == "separate") then why = "not in the companies mode"
			elseif not (cf and cf.ent and ct and ct.ent) then why = "unknown company"
			elseif from == to then why = "same company"
			elseif amount <= 0 then why = "amount " .. tostring(param.amount)
			else
				local okb, bal = pcall(api.engine.util.finance.getPlayersBalance, cf.ent)
				if not (okb and type(bal) == "number" and bal >= amount) then why = "balance " .. tostring(bal) .. " below " .. amount end
			end
			if why then
				log("companies: gift of " .. tostring(param.amount) .. " from company " .. tostring(from) .. " to " .. tostring(to) .. " refused: " .. why)
			else
				local function entry(n)
					local e = api.type.JournalEntry.new()
					e.amount = n
					e.time = -1
					e.category.type = api.type.JournalEntry.Type.OTHER
					return e
				end
				coBook(cf.ent, entry(-amount))
				coBook(ct.ent, entry(amount))
				reg.gifts = reg.gifts or {}
				reg.gifts[#reg.gifts + 1] = { at = gameTime(), from = from, to = to, amount = amount }
				while #reg.gifts > 20 do table.remove(reg.gifts, 1) end
				log("companies: company " .. from .. " gave " .. amount .. " to company " .. to)
			end
		elseif K.FEAT and type(name) == "string" and name:sub(1, 2) == "f_" then
			-- (0.6) the game options (mpfever_feat.lua): the host's options (f_opts), an action the interface applied (f_act), the
			-- modules' own events
			local okF, errF = pcall(SIM.featEvent, st, name, param)
			if not okF then log("options: event " .. name .. " failed: " .. tostring(errF)) end
		elseif C.eco() and C.eco().EVENTS[name] then
			-- mixed modes, bankruptcy, auctions, tracks' and depots' rules (mpfever_eco.lua)
			local okE, errE = pcall(C.eco().event, st, name, param, SIM.ecoEnv())
			if not okE then log("companies: event " .. name .. " failed: " .. tostring(errE)) end
		elseif name == "co_set" then
			local c = st.co and CO.find(st.co, param.id)
			if c then c.ent = param.ent; log("companies: company " .. c.id .. " is player entity " .. tostring(param.ent) .. " here") end
		elseif name == "terrain_note" then
			-- (counted by the checks from the edit's time on, see terrainSigAt)
			st.terrainNotes = st.terrainNotes or {}
			st.terrainNotes[#st.terrainNotes + 1] = { at = tonumber(param.at) or 0, v = tonumber(param.v) or 0 }
		elseif name == "lead_out" then
			-- (BUILDLEAD: this game released a build at once; it lands at this step or a few later, see captureNativeBuild)
			st.leadOut = st.leadOut or {}
			st.leadOut[#st.leadOut + 1] = gameTime()
			while #st.leadOut > 8 do table.remove(st.leadOut, 1) end
		elseif name == "lead_gone" then
			-- (BUILDLEAD: the oldest of them was refused, it will not be captured)
			if st.leadOut and #st.leadOut > 0 then table.remove(st.leadOut, 1) end
		elseif name == "replay_cost" then
			-- (a shipped native build about to be replayed here, with what it cost its builder: see REFUND.book; late: a copy shipped
			-- at the click, its builder's cost comes after, replay_cost_set)
			st.rcost = st.rcost or {}
			local cost, late = tonumber(param.cost), param.late == true or nil
			-- (0.8.17, #398: its builder's cost came before the replay, see replay_cost_set)
			-- ((0.8.17, the review) by its uid and its copy's time: a player's uids start again after a load; and not older than 600 steps)
			local ek = tostring(param.uid) .. "@" .. tostring(param.at)
			local early = cost == nil and late and type(st.rcostEarly) == "table" and st.rcostEarly[ek] or nil
			if early and gameTime() - (early.at or 0) > 600 * STEP then st.rcostEarly[ek] = nil; early = nil end
			if early then
				cost, late = early.cost, nil
				st.rcostEarly[ek] = nil
				if next(st.rcostEarly) == nil then st.rcostEarly = nil end
				log("refund: build " .. tostring(param.uid) .. ": its builder's cost " .. tostring(cost) .. " came before its replay here, kept for it")
			end
			st.rcost[#st.rcost + 1] = { at = gameTime(), uid = param.uid, cost = cost, co = param.co, got = 0, n = 0, kind = param.kind, late = late }
			-- (0.6.12: 256 kept; the oldest of a long pause's builds were dropped unbooked beyond 8)
			while #st.rcost > (REFUND.CHECKED and 256 or 8) do table.remove(st.rcost, 1) end
		elseif name == "replay_cost_set" then
			-- (0.7.3: the builder's cost of a copy shipped at the click, built here before it came)
			local found = false
			for _, rc in ipairs(st.rcost or {}) do
				if rc.uid == param.uid and rc.cost == nil then rc.cost = tonumber(param.cost); found = true; break end
			end
			-- (0.8.17, #398: the dedicated server, behind the others, got berni's confirmations of #3:98 and #3:104 (its builder built
			-- them as their copies) before it replayed them: the cost had no record to go into and was lost, the replay's record came
			-- after with none, waited 50 steps and went unbooked without a word; the server's company 3 kept 27 029 and 15 584 its
			-- builder had paid. A cost with no record yet is now kept in the state (st.rcostEarly, not part of any check; 64 at most,
			-- 600 steps) for the replay's record. MPFEVER_COSTEARLY=0: as before)
			if not found and type(param.uid) == "string" and tonumber(param.cost) and os.getenv("MPFEVER_COSTEARLY") ~= "0" then
				local now = gameTime()
				st.rcostEarly = type(st.rcostEarly) == "table" and st.rcostEarly or {}
				st.rcostEarly[tostring(param.uid) .. "@" .. tostring(param.at)] = { cost = tonumber(param.cost), at = now }
				local n = 0
				for k, e in pairs(st.rcostEarly) do
					if now - (e.at or now) > 600 * STEP then st.rcostEarly[k] = nil else n = n + 1 end
				end
				if n > 64 then
					local old, oldAt = nil, nil
					for k, e in pairs(st.rcostEarly) do if oldAt == nil or e.at < oldAt then old, oldAt = k, e.at end end
					if old then st.rcostEarly[old] = nil end
				end
			end
		elseif name == "replay_stats" then
			-- (a shipped native build about to be replayed here, with its builder's town statistics: see SIM.townStats)
			local okT, errT = pcall(SIM.townExpect, st, param)
			if not okT then log("town stats: " .. tostring(errT)) end
		elseif name == "replay_unused" then
			-- (a counted replay the engine refused: no build of it will come, see replaySend)
			if st.replay and st.replay.at == gameTime() and st.replay.n > 0 then
				st.replay.n = st.replay.n - 1
				log("replay refused here: " .. st.replay.n .. " build(s) still expected at t=" .. tostring(st.replay.at))
			end
		elseif name == "replaying" then
			-- (tok: the mark of the replay announced with its town statistics, whose next command this event precedes; none for a
			-- replay without statistics of its own (nots), see SIM.townTag)
			local tok = (type(param) == "table" and param.nots ~= true and type(param.tok) == "string") and param.tok or nil
			st.replay = { at = gameTime(), n = ((st.replay and st.replay.at == gameTime()) and st.replay.n or 0) + 1, tok = tok }
			-- (what it builds, when known: see C.buildSig)
			if type(param) == "table" and type(param.sig) == "string" then
				if not (st.replaySigs and st.replaySigs.at == gameTime()) then st.replaySigs = { at = gameTime(), list = {} } end
				st.replaySigs.list[#st.replaySigs.list + 1] = param.sig
			end
		elseif name == "replay_sig" then
			-- (0.7.7, issue #133: a paused action's rebuilt form builds something else than was shipped, see C.rebuiltSig)
			if type(param) == "table" and type(param.sig) == "string" then SIM.addReplaySig(st, gameTime(), param.sig) end
		elseif name == "out_shipped" then
			-- (the interface has sent the captured builds up to n: their proposals are not needed here any more. They made the
			-- state megabytes heavy, and the engine copies the whole state at every state:get())
			local upto = tonumber(param.n) or 0
			for _, o in ipairs(st.out or {}) do if o.n <= upto then o.args = nil end end
		elseif name == "teststall" then
			-- (tests: the simulation thread stands still, no handshake meanwhile; see MPFEVER_TESTSTALL)
			local t0 = os.clock()
			while os.clock() - t0 < (tonumber(param.s) or 0) do end
		elseif name == "solo" then
			-- (in the state: the simulation's script runs in more than one Lua state. Cleared at every load, see resumeAfterLoad)
			st.solo = param.on ~= false or nil
		elseif name == "auth" then
			local matched = false
			for _, o in ipairs(st.authOwn or {}) do
				if o.n == param.n then
					matched = true
					-- (0.7.11) a checkpoint corrected once only (its early copy applied already, or the message twice)
					if not (st.authDone and st.authDone[param.n]) then
						correctMoney(o.auth, param, param.n, api.cmd.sendCommand, st.co)
						st.authDone = st.authDone or {}
						st.authDone[param.n] = true
					end
				end
			end
			-- (0.7.11, #147: a game a few steps behind the host gets the host's values before it takes that checkpoint itself; they
			-- were dropped and its money was never corrected, Domenik's game for half an hour. Kept here, applied when it takes it,
			-- see the checkpoint below. MPFEVER_AUTHEARLY=0: dropped, as before)
			if not matched and type(param.n) == "number" and os.getenv("MPFEVER_AUTHEARLY") ~= "0" then
				st.authEarly = st.authEarly or {}
				st.authEarly[#st.authEarly + 1] = param
				while #st.authEarly > 8 do table.remove(st.authEarly, 1) end
			end
		end
		state:set(st)
	end)
	if not ok then log("simulation event " .. tostring(name) .. " failed: " .. tostring(err)) end
end

-- ================================================================== GUI half (persistent, every frame)

local O = {}
local G = {
	oldHolds = os.getenv("MPFEVER_OLDHOLDS") == "1",   -- (tests: the stop logic of 0.3.9 and before, issue #34)
	-- (experimental, off by default: the shorter proof that the engine stands still, see stillWatch; read once, and the counters
	-- are only watched with it or with MPFEVER_STEPLOG)
	fastStill = os.getenv("MPFEVER_FASTSTILL") ~= "0",   -- (on by default for testing; MPFEVER_FASTSTILL=0 turns it off)
	stillLog = os.getenv("MPFEVER_STEPLOG") ~= nil,
	-- (experimental, off by default: the builder leads, see buildLeadState; read once, every new path below is guarded by it)
	buildLead = os.getenv("MPFEVER_BUILDLEAD") == "1",
	inOff = 0, uiOff = 0, modOff = 0, frames = 0, started = false, me = C.NAME, connected = false,
	session = { speed = 0, pauseAt = nil, started = false },
	peers = {},                -- other players' clocks (barrier)
	oseq = 0, outSent = 0, lastClock = -1,
	hashSent = -1, resultsSeen = {}, lastSet = -1,
	leadStats = { atOnce = 0, held = 0, shipped = 0 },   -- (BUILDLEAD: builds released at once / held the usual way / shipped from the first)
	waits = {}, pendingPaused = {}, holdAt = nil, bind = {}, rev = {},
	ahead = 3, stampFloor = 0,    -- steps ahead of this game's stamps; no stamp below what others were allowed
	-- (0.7.13, #168) this game's load (an action's "ep": a player's actions are in the order it made them by load, then by number,
	-- which starts again at 1 after a load), the queue events this interface sent that its copy of the simulation's state does not
	-- show yet, and the actions it took out of the queue for a paused action (see G.pullHold)
	epoch = os.time(), qLedger = {}, pulledDk = {}, pullAdd = {},
}

-- Companies: the company whose action this game is replaying (G.actor, a player entity). The GUI's getPlayer() answers it while it is
-- set (see coGui); the continuations of a replay (command answers, deferred steps) run under the same company.
local WAITS_MT = { __newindex = function(t, k, v)
	if type(v) == "table" and v.actor == nil then v.actor = G.actor end
	if type(v) == "table" and v.refund == nil then v.refund = G.refund end
	rawset(t, k, v)
end }
setmetatable(G.waits, WAITS_MT)

local function withActor(ent, fn, ...)
	local prev = G.actor
	G.actor = ent
	local ok, r1, r2 = pcall(fn, ...)
	G.actor = prev
	if not ok then error(r1, 0) end
	return r1, r2
end

-- A creation key bound to an entity: the entity it named before loses it (an entity with a stale key travelled as that key and
-- reached what the key names now, issue #53)
G.rebind = function(key, e)
	local old = G.bind[key]
	if old and old ~= e and G.rev[old] == key then G.rev[old] = nil end
	G.bind[key] = e
	G.rev[e] = key
end

-- The builder's refundable entities (what that player had just built, see pollNativeEvents), while one of their builds is replayed
-- (G.refund, carried into the replay's callbacks and deferred steps like G.actor): put into a replay's Context, a demolition gives
-- the same money back as on the builder's game. Before, it cost money on the other games and the host's money was then imposed
-- on everyone: the builder lost the refund.
G.refundInto = function(ctx)
	if type(G.refund) ~= "table" or ctx == nil then return end
	local ok, err = pcall(function() ctx.refundableEntities = C.toRefund(G.refund) end)
	if not ok then
		G.refundErrors = (G.refundErrors or 0) + 1
		if G.refundErrors <= 3 then log("refundable entities not put into a replay's context: " .. shortErr(err)) end
	end
end

-- the player entity of the company that made an action (nil in the shared mode)
local function PL(a)
	if a and a.co and G.co then return CO.entityOf(G.co, a.co) end
	return nil
end

local function send(kind, payload)
	local line = C.line(kind, payload)
	if not C.appendFile(C.DIR .. BS .. "out.log", line) then log("cannot write out.log") end
	-- (the size of a big action, once written: see the capture)
	if kind == "act" and #line > 100000 then log("sent " .. tostring(type(payload) == "table" and payload.uid or "?") .. ": " .. #line .. " bytes") end
end

local function readLines(fileName, offKey)
	local f = C.keptOpen(C.DIR .. BS .. fileName)
	if not f then return {} end
	local size = f:seek("end")
	local lines = {}
	if size < G[offKey] then G[offKey] = 0 end
	if size > G[offKey] then
		f:seek("set", G[offKey])
		local chunk = f:read(size - G[offKey]) or ""
		local last, pos = nil, 1
		while true do
			local i = chunk:find(NL, pos, true)
			if not i then break end
			last = i
			local line = chunk:sub(pos, i - 1)
			if line:sub(-1) == CR then line = line:sub(1, -2) end
			if #line > 0 then lines[#lines + 1] = line end
			pos = i + 1
		end
		if last then G[offKey] = G[offKey] + last end
	end
	return lines
end

local function parseLine(line)
	local kind, from, payload = line:match("^([^" .. TAB .. "]*)" .. TAB .. "([^" .. TAB .. "]*)" .. TAB .. "(.*)$")
	return kind, from, payload
end

local function toSim(name, param)
	-- (a replay announced to the simulation: the next replaySend is the command it counts, see replaySend)
	if name == "replaying" then G.replayCounted = (G.replayCounted or 0) + 1 end
	O.sendCommand(O.event("mpfever", "mpfever", name, param))
end

local function setSpeed(sp)
	if sp ~= G.lastSet then
		G.lastSet = sp
		O.sendCommand(O.setSpeed(sp))
	end
end

-- queue an action on this game: simulation queue, or applied between steps while the session is paused
-- the game time at which an action issued now is applied everywhere
local function stampFor(t)
	local s = math.max(t + G.ahead * STEP, G.stampFloor)
	-- (0.7.2) A game that leads this one (a tool in hand: BUILDLEAD, or a terrain tool) runs ahead of it by the lead's steps. A
	-- stamp made from this game's clock alone was then behind that game's clock: an action of a player building while another
	-- one led landed there late ("MARGIN nat_pending -18 steps", "LATE native build ... 18 step(s) late", the ages apart and the
	-- games reloaded: the two-builder stress test with computer companies of 2026-11-06, with and without MPFEVER_NOWAIT). The
	-- stamp is now ahead of every other game's clock too, as it is now (the clock it sent, aged by the session's speed: see
	-- G.buildLeadState), by the stamp distance. Only clocks heard in the last 2 s (a game gone quiet would push every stamp
	-- away). Research, OFF (MPFEVER_LEADSTAMP=1): not enough on its own, the same stress test still had late actions with it
	-- (a line made by the host just as the client started to lead, 19 steps late), one run out of two desynced either way.
	if os.getenv("MPFEVER_LEADSTAMP") == "1" then
		local spd = math.max(1, math.min(4, G.session.speed or 1))
		local nowC = os.clock()
		for _, pc in pairs(G.peers) do
			if type(pc.t) == "number" and type(pc.at) == "number" and nowC - pc.at < 2 then
				local est = pc.t + (math.floor((nowC - pc.at) * 5 * spd) + 1) * STEP
				if est + G.ahead * STEP > s then s = est + G.ahead * STEP end
			end
		end
	end
	return s
end

-- stamp of an action issued while the session is paused: the games may have stopped a batch apart (a speed change
-- takes a frame), so the stamp is the latest of their times; the others catch up to it (pacing) before applying it
local function pausedStamp(now)
	local t = now
	for _, pc in pairs(G.peers) do if type(pc.t) == "number" and pc.t > t then t = pc.t end end
	return t
end

-- (0.6.4) A queued action holds the native stop point a step before its time until the simulation has taken it (the command's
-- answer, see pacing): it came with a margin of one step in a 45-minute test at 4x, the host's next clock moved the stop point
-- on before the simulation had it, and this game applied it 4 steps late (a vehicle sent to its line late, then vehicles,
-- money and towns apart, t1 of 2026-10-31). With the usual margin the answer comes long before. MPFEVER_QHOLD=0: as before
local function queueLocal(a)
	if a.paused then
		-- (its turn among the paused builds, given by the host: see G.actTurn)
		if G.actTurns and a.fn ~= "mpfCoJoin" and a.kind ~= "hash" then G.ptIssue(a.origin, G.actTurnId(a)) end
		G.pendingPaused[#G.pendingPaused + 1] = a
	elseif os.getenv("MPFEVER_QHOLD") ~= "0" and type(a.at) == "number" then
		-- (0.7.13, #168: noted until this interface's copy of the simulation's state shows it, see G.pullNote)
		pcall(G.pullNote, a)
		local h = { at = a.at, frame = G.frames, uid = a.uid }
		G.qHold = G.qHold or {}
		G.qHold[#G.qHold + 1] = h
		O.sendCommand(O.event("mpfever", "mpfever", "queue", a), function() h.done = true end)
	else
		pcall(G.pullNote, a)
		toSim("queue", a)
	end
end

-- A terrain tool applies its edit at once on the game of the player who uses it (the native module cannot hold it: the tool
-- crashed), at that game's time; a game already past that time made it late, the towns (whose reputation an edit changes) then
-- drifted apart. So while a player has a terrain tool in hand, that game LEADS: the others stay behind it by more than what a
-- game may overshoot a stop point, and get every edit before its time. It lasts a while after the tool was last seen or an edit
-- last made (the menu says when a terrain tool is picked, not when it is put away). Level 2 for a tool picked or used in the last
-- seconds, 1 for one picked a while ago: the higher level leads; two players at the same level: normal barrier between them.
K.TERRAIN_LEAD_SECONDS = 60
K.TERRAIN_ACTIVE_SECONDS = 10
local function terrainLead(why, what)
	-- (what: BUILDLEAD says it is a construction tool, whose lead has its own times and ranks below a terrain tool's, see
	-- leadLevel; the terrain tools' callers give nothing)
	if what ~= nil then
		local firstB = not G.buildLeadUntil or os.clock() >= G.buildLeadUntil
		G.buildLeadUntil = os.clock() + K.TERRAIN_LEAD_SECONDS
		G.buildActiveUntil = os.clock() + K.TERRAIN_ACTIVE_SECONDS
		if firstB then log(what .. " in hand (" .. tostring(why) .. "): the other games stay behind this one") end
		return
	end
	local first = not G.terrainLeadUntil or os.clock() >= G.terrainLeadUntil
	G.terrainLeadUntil = os.clock() + K.TERRAIN_LEAD_SECONDS
	G.terrainActiveUntil = os.clock() + K.TERRAIN_ACTIVE_SECONDS
	if first then log("terrain tool in hand (" .. tostring(why) .. "): the other games stay behind this one") end
end

-- 0: no terrain tool in hand, 1: picked a while ago, 2: picked or used in the last seconds
-- BUILDLEAD, when every game takes part: a terrain tool ranks above a construction tool, whatever the other game does (its
-- edits are made at once and must stay covered by a lead): construction tools 1 (picked a while ago) or 2, terrain tools 3 or 4.
-- (With a game that does not take part the levels of a terrain tool stay 1 and 2, as the others compare them.)
local function leadLevel()
	local now = os.clock()
	local terr = 0
	if G.terrainLeadUntil and now < G.terrainLeadUntil then terr = (G.terrainActiveUntil and now < G.terrainActiveUntil) and 2 or 1 end
	if not G.buildLead or not G.buildLeadPeers() then return terr end
	if terr > 0 then return terr + 2 end
	if G.buildLeadUntil and now < G.buildLeadUntil and not G.leadYields() then
		return (G.buildActiveUntil and now < G.buildActiveUntil) and 2 or 1
	end
	return 0
end

-- the steps a game may run past a stop point before its interface stops it (see the stamp distance)
local function overshootReserve()
	return 2 * math.max(1, math.min(4, G.session.speed or 1)) + 1
end

-- how far behind a leader the others stay: their overshoot, then as much again to stop exactly at an edit's time
local function terrainLeadSteps()
	return 2 * (overshootReserve() + 1)
end

-- another player leads this game (terrain tool in hand, game running)
local function otherLeads()
	if G.session.pauseAt ~= nil then return false end
	local mine = leadLevel()
	for _, pc in pairs(G.peers) do if (pc.tl or 0) > mine then return true end end
	return false
end

-- (0.7.3, MPFEVER_LEADACK=1, or MPFEVER_NOSTOP=1: the host's setting until 0.7.13) A game that leads (a tool in hand) ran ahead of the
-- others by the lead's steps at once (pacing), but another game stamps its actions from its own clock by its stamp distance (16
-- steps at 4x), and adds the lead's steps only once it knows of the lead (from the leader's next clock). An action it stamped in
-- between was behind the leader's clock and landed there late ("MARGIN nat_pending -18 steps", "LATE native build ... 18 step(s)
-- late", the ages apart and the games reloaded: the two-builder stress test with computer companies of 2026-11-06, a line of the
-- host made as the client started to lead). Now the leader runs no further past another game's clock than that game's stamp
-- distance as it sent it with that clock (its "ah"), less this game's overshoot and one step: once that game knows of the lead, the
-- distance it sends has the lead in it and the leader takes its lead. That game sends its clock after the actions it stamped
-- before it, and never stamps short of the distance it sent (G.stampFloor): every action it makes is ahead of the leader. Never
-- short of the usual barrier.
G.leadRoom = function(name, pc, limit)
	local ah = tonumber(pc.ah)
	if type(pc.t) ~= "number" or not ah then return limit end
	local cap = pc.t + math.max(G.window or 3, ah - overshootReserve() - 1) * STEP
	local capped = cap < limit
	G.leadAckState = G.leadAckState or {}
	local was = G.leadAckState[name]
	if capped ~= was then
		G.leadAckState[name] = capped
		if capped then
			log("LEADACK: this game leads, " .. tostring(name) .. " stamps its actions " .. ah .. " steps ahead of its clock: this game stays within "
				.. ((cap - pc.t) / STEP) .. " steps past it until it follows [frame " .. G.frames .. "]")
		elseif was ~= nil then
			log("LEADACK: " .. tostring(name) .. " follows (stamp distance " .. ah .. "): the lead's " .. ((limit - pc.t) / STEP) .. " steps [frame " .. G.frames .. "]")
		end
	end
	if capped then
		G.leadAckStats = G.leadAckStats or { capped = 0 }
		G.leadAckStats.capped = G.leadAckStats.capped + 1
		return cap
	end
	return limit
end

-- ---------------------------------------------------------------- the builder leads (experimental, MPFEVER_BUILDLEAD=1)
-- A tool's build is held by the native module until a game time 8 steps ahead, and the builder's game stops for it (issue
-- #34): a build appears about 2 s after the click, and the tool cannot place the next piece before. Here the construction tools
-- get the lead the terrain tools have: while a player has one in hand, that game LEADS (the others stay a few steps behind it,
-- see terrainLeadSteps) and its builds are not held at all: they are released at once, the engine applies them at the next
-- step wherever the game is, the capture ships the step they were applied at ("built here at t=..."), and the other games, far
-- enough behind, apply them there. Nothing else changes: two players at the same level, a paused session and every game that
-- does not take part (no "bl" in its clock) keep the held builds of today.
-- What makes it safe (a game must never pass the step a build lands at before it has the build):
--  * every other game is known to stay well behind this one when a build is released (buildLeadState: it says in its clock that
--    it follows this game's lead, and its clock is at least its overshoot plus the room to stop exactly, behind this one's);
--  * the build is announced at once ("nat_pending", marked "lead") for this game's current time. That is a LOWER bound of the
--    step it lands at: a game that has not got the build holds there (nativeHoldAt), so it cannot go past the real step either,
--    whatever the delays are; the real step (the capture's) replaces it when the build arrives (nativeReceived);
--  * while a released build has not been shipped, this game does not run on for long (leadCap in pacing), so that the others
--    do not come up against that hold;
--  * no other build lands on this game at the steps a released build may land at (buildLeadState): the capture takes the first
--    build at a step where it expects a replay for that replay (captureNativeBuild), and the released one would never be shipped.
-- (everything of it hangs on G: this chunk is a few locals short of the 200 a Lua function may have)

-- Which tools take the lead: every tool that sends builder events (guiHandleEvent), but the terrain tools, which have their own
-- lead (their edits are not held). (Seen in logs: streetBuilder, trackBuilder, constructionBuilder, streetTerminalBuilder,
-- bulldozer; a list guessed from the native module's tool classes named ids the game does not have.)
-- (the tools whose builds were tried with the lead: streets, tracks, constructions such as stations, street stops, the bulldozer;
-- the others, as the module builder or the lane and track modifiers, keep the held builds of today until they are tried)
G.BUILD_LEAD_TOOLS = { streetBuilder = true, trackBuilder = true, constructionBuilder = true, streetTerminalBuilder = true, bulldozer = true }
-- (0.6.12, the user's test of 2026-11-03 23:17: upgrading railway lines waited 16 steps before showing on the builder's game)
-- the street and track upgrade tool too. MPFEVER_LEADTOOLS=0: the five tools above, as before
if os.getenv("MPFEVER_LEADTOOLS") ~= "0" then G.BUILD_LEAD_TOOLS.streetTrackModifier = true end
G.buildLeadTool = function(id)
	return G.BUILD_LEAD_TOOLS[id] == true
end
-- (0.6.12) A tool's build held the usual way although no lead tool was in hand: the module tool of a station's or a warehouse's
-- window sends no tool event (the user's test of 2026-11-03 23:17: every module waited 16 steps on the builder's game and held
-- the others seconds). Such a build starts the lead as a tool in hand would: the next ones are released at once, and the others
-- stay behind meanwhile (BUILDLEAD's own checks still decide each build). Every build from a tool site keeps it going.
-- MPFEVER_LEADHELD=0: not, as before.
G.leadFromBuild = function(lead, why)
	if not G.buildLead or os.getenv("MPFEVER_LEADHELD") == "0" or not G.buildLeadPeers() then return end
	if lead or why == "no tool in hand" or (G.buildLeadUntil and os.clock() < G.buildLeadUntil) then
		terrainLead("a tool's build", "BUILDLEAD: a build without a lead tool (a module tool)")
	end
end

-- A lead that comes from construction tools only gives way while another game's build is announced to this one: that game
-- stamped it ahead of this one's clock and must come up to its time to release it, which the lead (that game stays well behind
-- this one) would keep it from: the other game would first wait for this one to reach the build's time (see pacing).
-- Meanwhile this game releases nothing at once (buildLeadState). A terrain tool's lead does not give way: its edits are made at
-- once, a game coming up to this one could pass them (the case of 0.3.10, unchanged).
G.leadYields = function()
	for _, w in ipairs(G.natWait or {}) do
		if not w.lead then
			if not G.leadYielding then G.leadYielding = true; log("BUILDLEAD: the lead gives way while the build of " .. tostring(w.origin) .. " for t=" .. tostring(w.at) .. " is due") end
			return true
		end
	end
	if G.leadYielding then G.leadYielding = nil; log("BUILDLEAD: the lead is back") end
	return false
end

-- The steps a build released at once may land at, after the time it was released at: this game does not run further while it
-- is not shipped (leadCap), and the others come up to its announced time only past that (see G.updateLeadCap).
G.leadWindow = function()
	return (terrainLeadSteps() - overshootReserve() - 1) * STEP
end

-- The times of the actions that make a build (C.makesProposal), this game's and the others', still to be applied here: a build
-- released at once must not land at one of them (buildLeadState).
G.leadDueList = {}
G.leadNoteDue = function(a)
	if type(a) ~= "table" or type(a.at) ~= "number" or a.fn == nil or not C.makesProposal(a.fn) then return end
	local l = G.leadDueList
	l[#l + 1] = a.at
	if #l > 200 then table.remove(l, 1) end
end
G.leadDue = function(now)
	local keep, first = {}, nil
	local last = now + G.leadWindow() + STEP
	for _, t in ipairs(G.leadDueList) do
		if t >= now then
			keep[#keep + 1] = t
			if t <= last and (first == nil or t < first) then first = t end
		end
	end
	G.leadDueList = keep
	return first
end

-- The other games' clocks say whether they can follow a builder's lead ("bl" 1; 2: and this game follows another one's lead
-- right now). Is it right to take a construction tool in hand for a lead? Only when every other game can follow.
G.buildLeadPeers = function()
	local n = 0
	for _, pc in pairs(G.peers) do
		n = n + 1
		if (pc.bl or 0) < 1 then return false end
	end
	return n > 0
end

-- a construction tool is in the player's hand (its events, see guiHandleEvent)
G.buildToolSeen = function(id)
	if not G.buildLeadTool(id) or not G.buildLeadPeers() then return end
	terrainLead(id, "BUILDLEAD: construction tool")
end

-- Is this game leading right now, so that a tool's build is released at once? Returns true, or false and why not.
G.buildLeadState = function()
	if not G.buildLead then return false, "off" end
	if not G.session.started then return false, "the session has not started" end
	if G.session.pauseAt ~= nil then return false, "the session is paused" end
		-- (at every speed since 0.5.9: what drifted was the seeds counting the frames a game stood still, fixed by the tick epochs of
	-- 0.5.3 - towncross at 4x: 3 of 3 desynced in 0.3.12, in sync now, and desynced again with MPFEVER_NOTICKEPOCH=1, tests
	-- 410-414 of 2026-10-27. MPFEVER_BUILDLEADX1=1: at 1x only, as before)
	if (G.session.speed or 1) > 1 and os.getenv("MPFEVER_BUILDLEADX1") == "1" then return false, "the session runs faster than 1x" end
	if G.leadYields() then return false, "the lead gives way to another game's build" end
	local mine = leadLevel()
	if mine == 0 then return false, "no tool in hand" end
	local okT, now = pcall(gameTime)
	if not okT then return false, "no clock" end
	-- no other build may land here at the steps this one may land at (see the top): none while this game is held or replays, nor
	-- while another game's build is announced or an action that makes a build is due within that window
	if G.holdAt ~= nil then return false, "this game is held for a build or an action" end
	if (G.replayOut or 0) > 0 or G.frames < (G.replayQuiet or 0) then return false, "a replay is in the engine's hands" end
	if #(G.nativeQueue or {}) > 0 or #(G.natWait or {}) > 0 then return false, "another game's build is announced or not applied yet" end
	local due = G.leadDue(now)
	if due then return false, "an action that makes a build is due at t=" .. due end
	-- the steps a game follows behind the leader's last reported clock are terrainLeadSteps(); it may be as far as its overshoot
	-- past that (the barrier keeps a reserve for it), and must still have the room to stop exactly at the announced step
	local need = (terrainLeadSteps() - overshootReserve()) * STEP
	local n = 0
	-- (0.6.12) the other game's clock as it is now, not as it was when it sent it: it ran on since, up to the session's speed (5
	-- steps a second at 1x), one step more for the frame. With the clock as it was sent (0.1 to 0.5 s old at 4x: 2 to 10
	-- steps), a build released at once landed 1 to 3 steps late on a game that had started building too (the final stress test
	-- of 2026-11-04, both games building at once: "already past t=...", a desync). MPFEVER_LEADAGE=0: the clock as sent, as before
	local spd = math.max(1, math.min(4, G.session.speed or 1))
	for name, pc in pairs(G.peers) do
		n = n + 1
		if (pc.tl or 0) >= mine then return false, tostring(name) .. " leads too (level " .. pc.tl .. ", this game " .. mine .. ")" end
		if (pc.bl or 0) < 2 then return false, tostring(name) .. " does not follow yet" end
		local est = pc.t
		if type(est) == "number" and type(pc.at) == "number" and os.getenv("MPFEVER_LEADAGE") ~= "0" then
			est = est + (math.floor((os.clock() - pc.at) * 5 * spd) + 1) * STEP
		end
		if type(est) ~= "number" or est > now - need then
			return false, tostring(name) .. " is only " .. (type(est) == "number" and ((now - est) / STEP) or "?") .. " steps behind (needs " .. (need / STEP) .. ")"
		end
	end
	if n == 0 then return false, "no other game" end
	return true
end

-- (0.7.0, experimental, MPFEVER_LINELEAD=1) A line edited in the line window: every stop added is a command stamped the stamp
-- distance ahead (7 steps at 1x, 16 at 4x), and the window shows the stop once it is applied: 1.3 s a stop in the user's
-- sessions of 2026-11-04 (120 edits, up to 3.7 s). A line command starts the builder's lead (the others stay behind this game,
-- see buildLeadState); while this game leads, its line commands are stamped as close as its own overshoot allows: the others,
-- far enough behind, get them before their time. The first command of an edit keeps the usual stamp (the others do not follow
-- yet). Off: as before.
G.LINE_LEAD_FNS = { makeLineCreateCmd = true, makeLineUpdateCmd = true }
-- (0.7.4, ACTLEAD, part of MPFEVER_NOSTOP=1, the host's setting until 0.7.13, MPFEVER_ACTLEAD=1 alone) the same for a vehicle bought,
-- sold, replaced, sent to a line or a depot, and a line made, edited or taken away: a player buying ten buses or making a line
-- stop by stop saw each one 1.4 s (7 steps at 1x) after the click. And the vehicle store open (its buy button shown) starts the
-- lead before the first purchase, as a construction tool in hand does. The stamp is never short of the overshoot of this game's
-- own simulation and one step: the others, kept behind, get it before their time
G.ACT_LEAD_FNS = { makeLineCreateCmd = true, makeLineUpdateCmd = true, makeLineDestroyCmd = true, makeVehicleBuyCmd = true,
	makeVehicleSellCmd = true, makeVehicleReplaceCmd = true, makeVehicleSetLineCmd = true, makeVehicleSendToDepotCmd = true,
	makeVehicleReverseCmd = true, makeVehicleSetStoppedByUserCmd = true }
G.actLeadOn = false
G.actLeadWindow = function(what)
	if not G.actLeadOn or not G.buildLead or not G.session.started or G.session.pauseAt ~= nil or not G.buildLeadPeers() then return end
	terrainLead(what, "ACTLEAD: " .. what)
end
G.lineLeadStamp = function(a, now)
	-- (0.7.9) a computer company's command (tok "ai": the host's AI buys, sells, sends vehicles to lines every few minutes) has
	-- no window anybody waits for: it started the lead like a player's vehicle window, and the other games stood behind the
	-- host 7 to 11 s each time (the user's server 2026-11-08 14:41-14:58, 8 times in 18 minutes). Stamped as usual now.
	-- MPFEVER_AILEAD=1: as before
	if a.tok == "ai" and os.getenv("MPFEVER_AILEAD") ~= "1" then return end
	local act = G.actLeadOn and G.ACT_LEAD_FNS[a.fn]
	if not act and (not G.LINE_LEAD_FNS[a.fn] or os.getenv("MPFEVER_LINELEAD") ~= "1") then return end
	if not G.buildLead then return end
	if not G.buildLeadPeers() then return end
	terrainLead(act and "vehicle or line window" or "line window", act and "ACTLEAD: a vehicle or a line" or "LINELEAD: a line edited")
	local ok, why = G.buildLeadState()
	if not ok then
		log("LINELEAD: " .. tostring(a.fn) .. " stamped as usual (" .. tostring(why) .. ")")
		return
	end
	-- (MPFEVER_LINELEADSTEPS=n, tests: n steps ahead instead of the overshoot and one, at least 2)
	local steps = math.max(2, tonumber(os.getenv("MPFEVER_LINELEADSTEPS") or "") or (overshootReserve() + 1))
	local at = now + steps * STEP
	if at < a.at then
		log("LINELEAD: " .. tostring(a.fn) .. " stamped t=" .. at .. " instead of " .. a.at .. " (" .. ((a.at - at) / STEP) .. " steps sooner)")
		a.at = at
	end
end

-- the time of this game's earliest held build (released by this script when the game stands at that time, see
-- runNativeRelease), nil when there is none
G.ownHeldAt = function()
	local m = nil
	for _, r in ipairs(G.natRelease or {}) do if m == nil or r.at < m then m = r.at end end
	return m
end

-- (0.8.17, #397 #398 #405) A held build of this game is released at its time, or just before it when the simulation is about to
-- stand there (G.nstopWillStand): the DLL puts it into the command list with the "nop" that follows, and the simulation takes that
-- list at the next handshake and applies it at the start of its next batch. The release took the build out of G.natRelease, so the
-- stop point moved on at once (to the barrier's), and when the simulation's batch came before the handshake that carried the list,
-- it made its steps and the build landed a batch late: Andy's 111 for t=78435800 landed at 78436600, berni's 45 for 75418000 at
-- 75418800 (2026-11-16), lulei's 138 two steps late; the copy shipped at the click no longer matched what the builder's game built
-- ("built here ... otherwise than shipped at the click"), and every game was reloaded. The same race as the queued actions'
-- (G.qHold, 0.6.4). Now a released build keeps the stop point at its time until this interface sees a handshake after the release
-- (the copy's tickCount moves: the list went with it), at most 60 frames (no counter readable: 30 frames); not for a build released
-- at once (BUILDLEAD: shipped with the time it really lands at), nor once the game is past its time. MPFEVER_RELHOLD=0: as before.
G.relHoldOn = function() return os.getenv("MPFEVER_RELHOLD") ~= "0" end
G.relHold = function(now)
	if not G.natShipIds or #G.natShipIds == 0 or not G.relHoldOn() then return nil end
	local tick = G.simTick and G.simTick() or nil
	local m = nil
	for _, e in ipairs(G.natShipIds) do
		if not e.lead and not e.relFree and type(e.at) == "number" then
			local age = G.frames - (e.frame or G.frames)
			local moved = tick ~= nil and e.relTick ~= nil and tick ~= e.relTick
			if moved or now > e.at or age > 60 or (tick == nil and age > 30) then
				e.relFree = true
				if age > 60 and not moved and now <= e.at then log("native build " .. tostring(e.id) .. ": no handshake seen 60 frames after its release, the stop point at t=" .. tostring(e.at) .. " given up") end
				-- (a measure: how long the stop point stayed, the first 20 builds)
				G.relFreedN = (G.relFreedN or 0) + 1
				if G.relFreedN <= 20 and e.relTold then log("native build " .. tostring(e.id) .. ": the stop point let go " .. age .. " frame(s) after the release (" .. (moved and "the command taken" or "past its time") .. ")") end
			else
				if not e.relTold then
					e.relTold = true
					G.relHeldN = (G.relHeldN or 0) + 1
					if G.relHeldN <= 20 then log("native build " .. tostring(e.id) .. " released for t=" .. tostring(e.at) .. " (now " .. tostring(now) .. "): the stop point stays there until the simulation has its command [frame " .. G.frames .. "]") end
				end
				if m == nil or e.at < m then m = e.at end
			end
		end
	end
	return m
end

-- (0.8.18, #150) the same batches on every game: the native module ends the batches at the multiples of the speed and keeps the
-- runs of still batches even (batch_align.h, MPFEVER_ALIGNBATCH). The stop points every game shares (another player's action, the
-- session's pause, this game's own build released for its time) stay exact; this game's own ones (the barrier of the other
-- players' clocks, the build lead's cap, a queued action's hold) are rounded down to a multiple of the speed, so that a game held
-- there ends its batches where the others do. MPFEVER_ALIGNBATCH=0: as before.
G.alignOn = os.getenv("MPFEVER_ALIGNBATCH") ~= "0"
G.alignDown = function(t, k)
	if not (G.alignOn and t and k and k > 1) then return t end
	local L = math.floor(t / STEP)
	return (L - L % k) * STEP
end

-- (0.9.0, #418) this game's pace, every 3 s to the host, which shows it next to the player's name in every game (a sign in green,
-- yellow, orange or red, see U.perfSign in mpfever_ui.script.lua): its frames per second, and the simulation's speed it reaches by
-- itself in % of the speed asked: the game time it made per second of the time it did NOT stand waiting for the other games (at
-- its stop point). The game every other game waits for stands little and shows the session's own pace; a game that waits for it
-- shows its own, higher. -1: paused or not known. MPFEVER_PERFSIGN=0: nothing sent
G.perfOn = os.getenv("MPFEVER_PERFSIGN") ~= "0"
G.perfTick = function()
	if not G.perfOn then return end
	local now = os.clock()
	local P = G.perfM
	local okT, t = pcall(gameTime)
	if not okT then return end
	local stood = G.standM and G.standM.t or 0
	if not P then G.perfM = { at = now, frames = G.frames, t = t, stood = stood }; return end
	local dt = now - P.at
	if dt < 3 then return end
	local fps = (G.frames - P.frames) / dt
	local spd = G.speedNow and G.speedNow(t) or (G.session and G.session.speed) or 0
	local pace = -1
	if G.session and G.session.started and not G.session.pauseAt and spd > 0 and t >= P.t then
		local busy = dt - math.max(0, stood - P.stood)
		pace = busy < 0.3 and 100 or math.floor(math.min(100, (t - P.t) / (busy * 1000 * spd) * 100) + 0.5)
	end
	G.perfM = { at = now, frames = G.frames, t = t, stood = stood }
	send("perf", { fps = math.floor(fps + 0.5), pace = pace })
end

-- (0.9.0, #150) the session's speed at game time `now`: a speed changed while running takes effect at speedAt (a common step, at
-- a multiple of 4 steps, see SpeedChangeStep in MainForm.cs), the speed before it up to then, so that every game cuts its steps
-- into the same batches around the change too
G.speedNow = function(now)
	local s = G.session
	if s.speedAt and s.speedFrom and now and now < s.speedAt then return s.speedFrom end
	return s.speed
end

-- the speed this game may run at: session speed, never past the slowest other player (barrier), stop points
G.pstat = { frames = 0, barrier = 0, hold = 0 }
local function pacing()
	local now = gameTime()
	local s = G.session
	G.lastStopAt = nil
	if not s.started then return 0 end
	local stopAt = s.pauseAt
	-- (0.9.0) a speed change to come: every game stands at its step (shared, exact) before going on at the new speed
	local spdNow = G.speedNow(now)
	-- (before a pause's step too; at the change's step the stop stays until the engine runs at the new speed: the speed command
	-- reaches the engine at a later handshake than the stop point, and a batch begun meanwhile would make the old speed's steps)
	if s.speedAt and (s.pauseAt == nil or s.speedAt < s.pauseAt) and (now < s.speedAt or (now == s.speedAt and (s.speed or 0) > 0 and gameSpeed() ~= s.speed)) then
		if stopAt == nil or s.speedAt < stopAt then stopAt = s.speedAt end
	end
	-- paused, but an action stamped later (another game stopped further): catch up to it, one step at a time
	local catchUp = s.pauseAt ~= nil and G.holdAt ~= nil and G.holdAt > s.pauseAt and now < G.holdAt
	if catchUp then stopAt = G.holdAt
	elseif G.holdAt and (stopAt == nil or G.holdAt < stopAt) then stopAt = G.holdAt end
	-- (0.6.4) a queued action the simulation has not taken yet: a step before its time (see queueLocal; 600 frames at most)
	if G.qHold and #G.qHold > 0 then
		local keep, q = {}, nil
		for _, h in ipairs(G.qHold) do
			if not h.done and G.frames - h.frame < 600 then
				keep[#keep + 1] = h
				if q == nil or h.at - STEP < q then q = h.at - STEP end
			elseif not h.done then
				log("queued action " .. tostring(h.uid) .. ": no answer of the simulation within 600 frames, no longer held")
			end
		end
		G.qHold = keep
		q = G.alignDown(q, spdNow)
		if q and (stopAt == nil or q < stopAt) then
			stopAt = q
			if now >= q and G.qHoldLogged ~= q then G.qHoldLogged = q; log("queued action held at t=" .. q .. " until the simulation has it (now " .. now .. ") [frame " .. G.frames .. "]") end
		end
	end
	-- (0.8.17, #397 #398 #405) this game's own held build, released for its time, keeps the stop point there until the
	-- simulation has taken the command list it went into (see G.relHold)
	local rh = G.relHold and G.relHold(now) or nil
	if rh and (stopAt == nil or rh < stopAt) then stopAt = rh end
	local barrier, exactBarrier = nil, nil
	local mine = leadLevel()
	for pname, pc in pairs(G.peers) do
		-- window (see G.ahead): a game that overshoots this limit by its reserve is still before the time stamped on
		-- the peer's next action
		local limit = pc.t + (G.window or 3) * STEP
		-- exact steps never overshoot: they may go up to the step before the peer's next action could be stamped (its stamp
		-- distance past its clock), one round less towards a build's time (issue #34)
		local exact = pc.t + math.max(G.window or 3, (tonumber(pc.ah) or 0) - 1) * STEP
		local theirs = pc.tl or 0
		if s.pauseAt == nil and theirs > mine then
			-- that player has a terrain tool in hand: stay behind it, overshoot included, with room to stop before its edits
			limit = pc.t - terrainLeadSteps() * STEP
			-- but not short of this game's own held build once the leader's clock has reached its time. That build is stamped
			-- ahead of the leader's clock, so the leader stops there and waits for it, and only this game can release it, at that
			-- time: kept behind the leader, the two games waited for each other until the hold expired (1800 frames) and the build
			-- landed late. The leader sends its clock after the edits it made up to that time, and this game comes up from
			-- terrainLeadSteps() behind it. An edit the leader makes while it waits lands at that time too; once the build is
			-- released this game is behind the leader again and does not pass that time before the leader is that far past it.
			local own = G.ownHeldAt()
			if own and pc.t >= own and own > limit then limit = own end
			exact = limit
		elseif s.pauseAt == nil and mine > theirs then
			-- this game leads: the others keep that distance behind it
			limit = pc.t + ((G.window or 3) + terrainLeadSteps()) * STEP
			-- (0.7.3, MPFEVER_LEADACK: no further past that game's clock than its stamps leave room, see G.leadRoom)
			if G.leadAckOn then limit = G.leadRoom(pname, pc, limit) end
			exact = limit
		end
		if G.oldHolds then exact = limit end
		if barrier == nil or limit < barrier then barrier = limit end
		if exactBarrier == nil or exact < exactBarrier then exactBarrier = exact end
	end
	-- BUILDLEAD: a build released at once and not shipped yet (leadCapAt, see guiUpdate): this game does not run on beyond it, as
	-- far as the others are concerned like a barrier (they hold at the build's step anyway, this keeps them from coming up to it)
	if G.buildLead and G.leadCapAt and s.pauseAt == nil then
		if barrier == nil or G.leadCapAt < barrier then barrier = G.leadCapAt end
		if exactBarrier == nil or G.leadCapAt < exactBarrier then exactBarrier = G.leadCapAt end
		if now >= G.leadCapAt and G.leadCapLogged ~= G.leadCapAt then
			G.leadCapLogged = G.leadCapAt
			G.leadStats.capped = (G.leadStats.capped or 0) + 1
			log("BUILDLEAD cap: this game stops at t=" .. G.leadCapAt .. " (now " .. now .. ") until the build released at once has been shipped [frame " .. G.frames .. "]")
		end
	end
	-- (the native stop point, see G.nstop: exact at the holds and the session's pause, but the barrier keeps its reserve for the
	-- overshoot as before: held exactly at the barrier, each game waited for the other's next clock and the games ran at half
	-- speed at 4x, 10 steps a second instead of 20, tests 602-639 of 2026-10-27. The stamp distance keeps that reserve too.)
	local nativeAt = stopAt
	if barrier then
		local soft = G.alignDown(barrier + overshootReserve() * STEP, spdNow)
		if nativeAt == nil or soft < nativeAt then nativeAt = soft end
	end
	G.lastStopAt = nativeAt
	if barrier and (stopAt == nil or barrier < stopAt) then stopAt = barrier end
	G.lastBarrier = barrier
	local want = spdNow
	if s.pauseAt == nil and G.holdAt then want = math.max(1, want) end
	if catchUp then want = 1 end
	-- statistics (logged with "gui alive"): frames slowed down by the other players' clocks, or by held actions
	local ps = G.pstat
	ps.frames = ps.frames + 1
	local function slowed(r)
		if r < want and s.pauseAt == nil then
			if stopAt == barrier then ps.barrier = ps.barrier + 1 else ps.hold = ps.hold + 1 end
		end
		return r
	end
	G.wantSteps = nil
	if stopAt then
		-- the native module keeps the stop point (G.nstop): the batches end there exactly, so the game runs at its speed up to it,
		-- with no pause short of it and no exact steps, and stands there at that speed (it goes on in the batch after the stop point
		-- moves, with no speed change to wait for). The session's own pause still pauses the game.
		if G.nstopOk() and not (s.pauseAt ~= nil and now >= s.pauseAt and not catchUp) then
			if now >= stopAt then slowed(0) end
			return want
		end
		if now >= stopAt then return slowed(0) end
		-- near a stop point, running at a speed would overshoot it (N steps per frame, a speed change takes a frame):
		-- the game pauses and the engine performs exactly the steps left
		-- (only for real stop points: the barrier keeps a reserve for the overshoot and moves all the time)
		-- (the zone a stop point is approached from, see nativeHoldAt: a game stopped inside it never runs at speed again; nor
		-- towards the barrier when an action waits just past it, which the overshoot would reach)
		local zone = (overshootReserve() + 1) * STEP
		local holdNear = G.holdAt ~= nil and G.holdAt - now <= zone
		if O.steps and holdNear and stopAt == barrier and exactBarrier and exactBarrier > barrier then
			-- towards a hold by exact steps: as far as the peers' stamp distances allow
			local target = math.min(G.holdAt, exactBarrier)
			if s.pauseAt ~= nil and not catchUp then target = math.min(target, s.pauseAt) end
			if now >= target then return slowed(0) end
			G.wantSteps = math.floor((target - now) / STEP)
			return slowed(0)
		end
		if O.steps and (stopAt ~= barrier or holdNear) and stopAt - now <= zone then
			G.wantSteps = math.floor((stopAt - now) / STEP)
			return slowed(0)
		end
		if want > 1 and stopAt - now < want * STEP then return slowed(1) end   -- do not overshoot a stop point inside a batch
	end
	return want
end

-- Smooth pacing: instead of running at full speed into the barrier and standing there until the slowest player's clock moves
-- (vehicles moved, stopped, moved: issue #47, a dedicated server on the same PC), this game's batches are shown a little
-- longer as it comes close to the barrier, and a little shorter when it is behind: the native module scales the engine's
-- batch interval by the factor written in native_pace.txt (see SyncCallWrap in mpfever_native.cpp; TPF3-MP's batch
-- interval). Only the real time between batches changes, every game still runs the same steps at the same game times. The
-- factor keeps a batch and a half of room before the barrier: 1 with that room or more, up to 2 (half speed) at the
-- barrier; the game that is behind never runs faster than the session's speed. (Tuned on a model of two games, one of them
-- 15 to 50 % slower, 50 to 300 ms apart: no stop left at 1x and 2x up to 30 % slower, fewer at 4x.) MPFEVER_SMOOTH=0 turns
-- it off.
G.smooth = { on = os.getenv("MPFEVER_SMOOTH") ~= "0", trim = 1, written = 1, frame = -1000, seq = 0 }
G.fastStand = os.getenv("MPFEVER_FASTSTAND") == "1"
G.smoothPace = function(sp)
	local S = G.smooth
	if not S.on then return end
	local s = G.session
	local target = 1
	local okT, now = pcall(gameTime)
	-- (0.6.12, MPFEVER_FASTSTAND=1) this game stands at a step for another player's build (or in a pause) while its replay is at
	-- the engine: every command waits for the next batch to go to the simulation and for the one after to come back (up to
	-- 200 ms each way; two commands for a station edit). The batches carry no step then (the native stop point, or the pause),
	-- so they are made ten times shorter (20 ms), only while the replay is out, written at once both ways.
	if G.fastStand then
		local standing = okT and (G.replayOut or 0) > 0 and (sp == 0 or (G.holdAt ~= nil and now >= G.holdAt))
		local want = standing and 0.1 or nil
		if want or S.trim < 1 then
			S.trim = want or 1
			if S.trim ~= S.written then
				S.written, S.frame, S.seq = S.trim, G.frames, S.seq + 1
				local f = C.IO.open(C.DIR .. BS .. "native_pace.txt", "wb")
				if f then f:write(tostring(math.floor(S.trim * 1000 + 0.5)) .. " " .. S.seq .. NL); f:close() end
				S.fastN = (S.fastN or 0) + (want and 1 or 0)
				if want and S.fastN <= 3 then log("fast stand: batches of 20 ms while a replay is at the engine [frame " .. G.frames .. "]") end
			end
			if want then return end
		end
	end
	-- (running at the session's speed, nothing held or stepped exactly: the stop points keep their own logic)
	if okT and s.started and s.pauseAt == nil and sp > 0 and sp == s.speed and G.holdAt == nil and not G.stepTarget and G.lastBarrier then
		local per = math.max(1, sp)                                  -- steps per batch
		-- (0.7.5) the room is counted to where this game really stops: the barrier and its overshoot reserve (the native stop
		-- point). Counted to the barrier alone, two games in step were always under a batch and a half from it (the barrier is
		-- the other game's last clock plus 6 steps at 4x, and that clock arrives a few steps old): both ran their batches twice
		-- as long, all game long. The user's server, 2026-11-07: x2.0 to x2.5 at 4x, x0.72 at 1x, the factor at 2.00 on both
		-- games; x3.05 at 4x on one PC. MPFEVER_PACEBARRIER=1: counted to the barrier, as before
		local stopRoom = os.getenv("MPFEVER_PACEBARRIER") == "1" and 0 or overshootReserve() * STEP
		local margin = (G.lastBarrier + stopRoom - now) / STEP / per -- batches left before this game stops
		target = 1 + 2 * (1.5 - margin)
		if target < 1 then target = 1 elseif target > 2 then target = 2 end
	end
	if target == 1 and sp == 0 then S.trim = 1 else S.trim = S.trim + (target - S.trim) * 0.15 end
	if math.abs(S.trim - 1) < 0.02 and math.abs(target - 1) < 0.02 then S.trim = 1 end
	-- (written when it moved by 3 %, at most every 6 frames, and every 2 s while it is not 1: the native module goes back to 1
	-- when it is not refreshed for 5 s)
	local due = math.abs(S.trim - S.written) >= 0.03 or (S.trim == 1 and S.written ~= 1) or (S.trim ~= 1 and G.frames - S.frame >= 120)
	if due and (G.frames - S.frame >= 6 or S.trim == 1) then
		S.written, S.frame, S.seq = S.trim, G.frames, S.seq + 1
		local f = C.IO.open(C.DIR .. BS .. "native_pace.txt", "wb")
		if f then f:write(tostring(math.floor(S.trim * 1000 + 0.5)) .. " " .. S.seq .. NL); f:close() end
		if S.trim ~= 1 and (S.logged or 0) < 5 then
			S.logged = (S.logged or 0) + 1
			log("smooth pacing: batches shown at " .. string.format("%.2f", S.trim) .. " times their interval (barrier " .. tostring(G.lastBarrier) .. ", t=" .. tostring(now) .. ") [frame " .. G.frames .. "]")
		end
	end
end

local H = {}

H.welcome = function(from, p)
	if p.you then G.me = p.you end
	G.connected = true
	if G.solo then G.solo = nil; pcall(toSim, "solo", { on = false }) end
	log("connected to session as " .. tostring(G.me) .. " (" .. tostring(p.role) .. ")")
end

-- The launcher has no lobby for this game (MPFever.exe, then a savegame loaded from the game's own menu): its builds go to nobody.
-- The simulation stops keeping them (issue #82: every edit of a train station kept in full in its state, which the engine copies
-- several times a frame; the frame rate fell with each module added)
H.solo = function(from, p)
	if G.connected then return end
	G.solo = true
	pcall(toSim, "solo", { on = true })
	log("no lobby: the builds of this game are not kept for other players")
end

H.chat = function(from, p) log("chat " .. tostring(from) .. ": " .. tostring(p.text)) end

H.session = function(from, p)
	if p.cmode ~= nil then G.cmode = p.cmode; G.coStart = p.cstart; G.coOwner = p.owner; G.coBankrupt = p.bankrupt; G.coAuction = p.auction end
	-- (0.5.14: the sharing rules between companies on or off, the host's choice; none: on)
	if p.cmode ~= nil then G.coShare = p.share ~= false and p.share ~= 0 end
	-- (the computer companies the host chose in its lobby, "n:colour,...": run by the host's game, see mpfever_ai.lua)
	if p.cmode ~= nil then G.coAi = p.ai end
	-- (0.6) the session's game options, the host's choice ("id=1;id.param=v;..."; none: nothing to change), see G.featGui
	-- (G.featTestOpts: an autotest's own options, see H.permstest and H.journaltest)
	if K.FEAT then G.featOpts = G.featTestOpts or (type(p.opts) == "string" and p.opts or nil) end
	G.session.started = p.started == true
	-- a resynchronisation is under way (see G.resyncRefuse); MPFEVER_RESYNCBUILDS=1: builds are not refused then (as before 0.5.0)
	local rs = p.resync == true and os.getenv("MPFEVER_RESYNCBUILDS") ~= "1"
	if rs ~= (G.session.resync == true) then log("session: resynchronisation " .. (rs and "under way: this player's builds are refused" or "over")) end
	G.session.resync = rs
	if not rs then G.resyncNewWorld = nil end
	G.session.speed = p.speed or 0
	-- (0.9.0) a speed changed while running takes effect at a common step: the speed before it up to then (see G.speedNow)
	G.session.speedAt = tonumber(p.speedAt)
	G.session.speedFrom = tonumber(p.speedFrom)
	-- the tutorial: its missions are validated by each game's own interface, so they diverge (a unique building the client
	-- built for its task stays a task on the host's game...): the players are told, once per game loaded
	if G.session.started and C.ROLE == "host" and not G.tutorialChecked then
		G.tutorialChecked = true
		pcall(function()
			local found, where = false, {}
			local function scan(v, d, path)
				if d > 12 then return end
				if type(v) == "string" then
					if v:lower():find("tutorial", 1, true) and #where < 6 then where[#where + 1] = path .. "=" .. v:sub(1, 60) end
				elseif type(v) == "table" then
					for k, x in pairs(v) do
						if type(k) == "string" and k:lower():find("tutorial", 1, true) and #where < 6 then where[#where + 1] = path .. "." .. k .. "=" .. tostring(x):sub(1, 40) end
						scan(x, d + 1, path .. "." .. tostring(k))
					end
				end
			end
			local e = api.engine.system.gameScriptSystem.getEntityForGameScript(GAME_SCRIPTS.mission)
			local c = e and e >= 0 and api.engine.getComponent(e, api.type.ComponentType.GAME_SCRIPT)
			if c then
				scan(c.state, 0, "mission")
				-- (the mission script's own flag; finished, it is no longer in the way)
				found = type(c.state) == "table" and c.state.isTutorialActive == true and c.state.isComplete ~= true
			end
			log("tutorial in this game: " .. tostring(found) .. " (mentions: " .. table.concat(where, " ; "):sub(1, 300) .. ")")
			if found then send("notice", { what = "tutorial" }) end
		end)
	end
	if p.pauseAt ~= G.session.pauseAt then
		G.session.pauseAt = p.pauseAt
		if p.pauseAt then toSim("pause_at", { at = p.pauseAt }) else toSim("resume", {}) end
	end
end

H.peerclock = function(from, p)
	if p.name and p.name ~= G.me then
		local was = G.peers[p.name] and G.peers[p.name].tl or 0
		local tl = tonumber(p.tl) or 0
		-- (bl: the game takes part in BUILDLEAD, 1; 2: and it follows another game's lead now; only sent with the switch on)
		local bl = tonumber(p.bl)
		-- (ns: that game keeps its stop points natively, see G.nstop)
		G.peers[p.name] = { t = p.t, ah = p.ah, tl = tl > 0 and tl or nil, bl = bl and bl > 0 and bl or nil, ns = tonumber(p.ns) == 1, at = os.clock() }
		if (tl > 0) ~= (was > 0) then
			log(tostring(p.name) .. (tl > 0 and (" has a tool in hand that leads (level " .. tl .. "): the game that used it last leads") or " put its leading tool away"))
		end
	end
end

H.peerleft = function(from, p)
	if p.name then G.peers[p.name] = nil end
end

-- native builds of other players: replayed here (callbacks give the engine's verdict), as soon as this game has
-- reached their time
G.nativeQueue = {}
local nativeReceived
-- how far ahead of this game an announced action still is when it arrives (steps): the margin the stamp distance leaves
-- The stamp distance (G.ahead) is the safe worst case. It is shortened (never below 60%) when the margins really left on
-- the announcements this game receives show that the games stay well within it, and given back for good the first time an
-- action arrives late.
G.consumed = {}
local function adaptAhead(base)
	-- MPFEVER_ADAPTAHEAD=1 is the launcher's "Slow PC mode", whose text says it gives builds more room on a busy PC: it did the
	-- opposite, it shortened the distance down to 60 % (a host with it on, #104: stamp distance 7 to 10 instead of 16 at x4, 70
	-- builds arrived with no step to spare). It now gives a third more room (the builds of this PC show a little later and
	-- reach the others in time). MPFEVER_ADAPTAHEAD=short: shortened, as before
	if os.getenv("MPFEVER_ADAPTAHEAD") == "1" then return base + math.ceil(base / 3) end
	-- (opt-in, MPFEVER_ADAPTAHEAD=short: on a loaded PC builds already arrive up to 3 steps late with the full distance, so it is
	-- not shortened by default)
	if os.getenv("MPFEVER_ADAPTAHEAD") ~= "short" or G.aheadLocked or #G.consumed < 8 then return base end
	local mx = 0
	for _, c in ipairs(G.consumed) do mx = math.max(mx, c) end
	return math.max(math.ceil(base * 0.6), math.min(base, math.ceil(mx * 1.5) + 4))
end

local function logMargin(kind, at, origin, lead)
	local ok, now = pcall(gameTime)
	if ok and type(at) == "number" then
		local m = (at - now) / STEP
		-- what the stamp's distance lost on the way: the other game's lead and the network
		-- (BUILDLEAD: a build released at once was not stamped ahead: its margin says nothing about the stamp distance)
		local pa = origin and G.peers[origin] and G.peers[origin].ah
		if pa and not lead and (kind == "nat_pending" or kind == "act") then
			table.insert(G.consumed, pa + (kind == "nat_pending" and 1 or 0) - m)
			if #G.consumed > 12 then table.remove(G.consumed, 1) end
		end
		G.minMargin = math.min(G.minMargin or 99, m)
		log("MARGIN " .. kind .. " " .. m .. " steps (smallest so far " .. G.minMargin .. ", stamp distance " .. tostring(G.ahead) .. ", speed " .. tostring(G.session.speed) .. ") [frame " .. G.frames .. "]")
	end
end

-- (0.7.0) The new file of a construction's edit, when it is not the construction's own (else nil): see the edits' replay
G.replaceNewFile = function(old, newFile)
	if os.getenv("MPFEVER_REPLACEFILE") == "0" or type(newFile) ~= "string" or newFile == "" then return nil end
	local okC, c = pcall(function() return api.engine.getComponent(old, api.type.ComponentType.CONSTRUCTION) end)
	local cur = okC and c and c.fileName or nil
	if type(cur) ~= "string" or cur == newFile then return nil end
	-- (the same resource written another way: "::/a.con" or "a.con")
	local function bare(s) return (s:gsub("^.-::/", ""):gsub("^/", "")) end
	if bare(cur) == bare(newFile) then return nil end
	return newFile
end

-- (0.8.17, #398: Andy's 16 builds at 20:07-20:08, 12 track pieces each with their signals, sent by the interface's Lua (no tool
-- the native module holds: no "held build" on his game), shipped as ordinary actions: every game rebuilt them by the script forms,
-- which refuse a build that cuts segments carrying stops or signals ("native form only", the stops stranded would crash the game),
-- so the build was lost everywhere, Andy's game too, with no word, and he made it again 16 times.) Such a build, a native proposal
-- (its removed segments with their components) that cuts a segment with stops or signals, is replayed as a tool's build on every
-- game, its sender's too, as the edits of constructions from a window are (G.uiEdit). MPFEVER_UIOBJBUILD=0: as before
G.uiObjBuild = function(p)
	if p.native or p.fn ~= "makeWorldBuildProposalCmd" or os.getenv("MPFEVER_UIOBJBUILD") == "0" then return false end
	-- (0.9.4: a crossing's or a signal's window build is made again by every game, see C.winCommand)
	if type(C) == "table" and C.winOf and C.winOf(p) then return false end
	local m = type(p.args) == "table" and p.args[1]
	local st = type(m) == "table" and m.proposal
	if type(st) ~= "table" or type(st.removedSegments) ~= "table" then return false end
	local gone = {}
	for _, o in ipairs(st.edgeObjectsToRemove or {}) do
		local id = type(o) == "table" and o.id or o
		if id ~= nil then gone[id] = true end
	end
	for _, rm in ipairs(st.removedSegments) do
		local objs = type(rm) == "table" and type(rm.comp) == "table" and rm.comp.objects
		for _, o in ipairs(type(objs) == "table" and objs or {}) do
			local e = type(o) == "table" and o[1]
			-- (an object by reference once shipped, by its id on the sending game)
			local id = type(e) == "table" and e.id or e
			if (type(e) == "table" and e.__ref) or (type(e) == "number" and e >= 0) then
				if not gone[id] then return true end
			end
		end
	end
	return false
end

-- The edit of an existing construction sent by a window of the interface (not by a tool, whose builds the native module holds):
-- the Drive-in Warehouses mod's goods for a warehouse. Its proposal (the engine's replacement of the construction) could not be
-- rebuilt from its pieces on any game ("Unknown exception": refused everywhere, a session of the friends). Such an edit is
-- replayed like another player's build on every game, the originator's too, by the engine's own replacement with the new
-- settings (see replayNative). MPFEVER_UIEDIT=0: as before.
G.uiEdit = function(p)
	if p.native or p.fn ~= "makeWorldBuildProposalCmd" or os.getenv("MPFEVER_UIEDIT") == "0" then return false end
	-- (0.9.4: a crossing's or a signal's window build is made again by every game, see C.winCommand)
	if type(C) == "table" and C.winOf and C.winOf(p) then return false end
	local m = type(p.args) == "table" and p.args[1]
	if type(m) ~= "table" or type(m.toAdd) ~= "table" or type(m.toRemove) ~= "table" or #m.toAdd ~= 1 or #m.toRemove ~= 1 then return false end
	local ce = m.toAdd[1]
	return type(ce) == "table" and type(ce.params) == "table" and ce.params.upgrade == true
end

-- The first read of in.log after a load over an existing session (G.staleBefore, set there): a build or an action stamped before
-- the time of the savegame loaded is in that savegame already, and is not applied again (MPFEVER_STALEDROP=0: it was, late)
-- (0.8.3) A player's first load in a session (G.staleLid, the resynchronisation's number, see the load) also leaves out a build
-- stamped at the savegame's very time when its builder made it before that resynchronisation's load (its a.lt is older) and not in
-- the pause after it: the host built it, then saved (Knight-HD#2:65, 2026-11-11). And the hold of a build left out goes with it.
-- (0.8.17, #407: Til, the host, put a signal as resynchronisation 2's pause began (Til:15, a build of that pause, stamped at its time
-- t=86439200); his game applied it, then saved. Eric, joining, read it and built it a second time: a build of a pause was always
-- kept, as the joins of the pause after the load are. The signal's new segment took the id the host's game had given an animal,
-- the ids stayed apart and the vehicles drifted (resynchronisation 3). Whatever its builder's game made before that load (its lt is
-- older) is in the savegame, or left out by every game alike (a game loaded reads from the load's order on): a build of the pause
-- before the load is left out too, its turn with it; not a join. MPFEVER_STALEPAUSED=0: kept as before)
G.staleDrop = function(kind, p, before)
	-- (0.8.17, #395: mandy, kicked and invited again, loaded resynchronisation 3's save; her game read the paused checkpoint n=1 of
	-- her connection before (t=12208000), took it after the load ("paused action nil ... applied at 12223400 (desync risk)"), and
	-- the host's values of that checkpoint then set her money to that older moment's; the next checkpoint put it back.) A
	-- checkpoint stamped before the savegame's time is left out too, and the host's values of it are never applied here (see
	-- G.staleAuth). MPFEVER_STALEHASH=0: kept, as before
	if kind == "hash" and type(p) == "table" and os.getenv("MPFEVER_STALEHASH") ~= "0" then
		local hat = tonumber(p.at)
		if hat and hat < before and type(p.n) == "number" then
			G.staleHashN = G.staleHashN or {}
			G.staleHashN[p.n] = true
			log("after the load: checkpoint " .. p.n .. " for t=" .. hat .. " left out, the savegame loaded (t=" .. before .. ") is past it")
			return true
		end
		return false
	end
	if (kind ~= "act" and kind ~= "nat_pending") or type(p) ~= "table" then return false end
	local at = tonumber(p.at)
	if not at then return false end
	local pausedOk = not p.paused or (p.fn ~= "mpfCoJoin" and os.getenv("MPFEVER_STALEPAUSED") ~= "0")
	local same = at == before and type(G.staleLid) == "number" and pausedOk and type(p.lt) == "number" and p.lt < G.staleLid
	if at >= before and not same then return false end
	-- (its turn of the pause is not waited for here)
	if p.paused and type(G.pt) == "table" and type(G.pt.skip) == "table" then
		local seq = p.pseq
		if seq == nil and type(G.pt.of) == "table" and G.ptKey then seq = G.pt.of[G.ptKey(p.origin, p.natId or p.id)] end
		if type(seq) == "number" and seq > (G.pt.done or 0) then G.pt.skip[seq] = true end
	end
	G.staleDropped = (G.staleDropped or 0) + 1
	log("after the load: " .. kind .. " " .. tostring(p.uid or p.id) .. " of " .. tostring(p.origin) .. " for t=" .. at
		.. " left out, the savegame loaded (t=" .. before .. ") has it already")
	if kind == "act" and p.native and type(G.natWait) == "table" then
		local keep = {}
		for _, w in ipairs(G.natWait) do
			local match = w.origin == p.origin and ((p.natId ~= nil and w.id == p.natId) or (p.natId == nil and w.at == at))
			if not match then keep[#keep + 1] = w end
		end
		G.natWait = keep
	end
	return true
end

-- (0.8.17, #395) the host's values of a checkpoint left out after a load: never applied here
G.staleAuth = function(p)
	if type(p) ~= "table" or type(p.n) ~= "number" or not G.staleHashN or not G.staleHashN[p.n] then return false end
	log("host authority: checkpoint " .. p.n .. " was left out after the load: its values not applied")
	G.staleHashN[p.n] = nil
	return true
end
H.act = function(from, p)
	-- (0.7.3: the capture of a build shipped at the click, see G.prePost: dropped when its copy was built here)
	if p.post and G.prePost then
		local okP, drop = pcall(G.prePost, p)
		if not okP then log("PRESHIP: " .. tostring(drop)) elseif drop then return end
	end
	logMargin(p.native and "act(native)" or "act", p.at, p.origin, p.lead)
	p.recvFrame = G.frames
	pcall(G.noteOthers, p)
	-- (a player announced while the session is paused: its turn among the others' announcements, see G.joinTurn)
	if p.fn == "mpfCoJoin" and p.paused and G.joinTurns then G.ptIssue(p.origin, G.joinTurnId(p)) end
	if G.uiEdit(p) then
		p.native, p.uiEdit = true, true
		log("action " .. tostring(p.uid) .. ": the edit of a construction from a window, replayed by the engine's replacement on every game")
		-- (in a pause: its turn among the paused builds and actions, see G.actTurn)
		if p.paused and G.actTurns then G.ptIssue(p.origin, G.actTurnId(p)) end
	elseif G.uiObjBuild and G.uiObjBuild(p) then
		-- (0.8.17, #398, see G.uiObjBuild)
		p.native, p.uiEdit = true, true
		log("action " .. tostring(p.uid) .. ": a build of the interface that cuts segments with stops or signals, replayed as a tool's build on every game")
		if p.paused and G.actTurns then G.ptIssue(p.origin, G.actTurnId(p)) end
	elseif p.native and p.uiEdit and p.paused and G.actTurns and p.origin ~= G.me and not G.pt.of[G.ptKey(p.origin, G.actTurnId(p))] and os.getenv("MPFEVER_UIEDITTURN") ~= "0" then
		-- ((0.8.17, the review of the night) its sender marked it already (a window's edit, a build of the interface, see the
		-- act_req): the host gives its turn here too, as for any action of a pause; G.ptIssue does nothing on the other games)
		G.ptIssue(p.origin, G.actTurnId(p))
	end
	if p.native then
		G.nativeQueue[#G.nativeQueue + 1] = p
		if nativeReceived then pcall(nativeReceived, p) end
	else
		queueLocal(p)
		if G.buildLead then G.leadNoteDue(p) end
	end
end

-- Replays of other players' builds: the engine applies a command a frame later (verdict in the callback). Until it
-- has, this game stays where it is (nativeHoldAt): resuming at once would let it run steps before the build lands.
-- The dust cloud of a construction going up is an effect of the interface, not of the simulation: only the game whose
-- tool issued the build shows it. The games that replay the build show it too.
local function buildEffects(res, success)
	if not success then return end
	local ok, err = pcall(function()
		local P = res.proposal
		if P == nil then return end
		local n = #P.toAdd
		for k = 1, math.min(n, 4) do
			local ce = P.toAdd[k]
			-- a box around the construction (its real size is not read: a puff the size of a small building)
			api.gui.rendering.spawnDust(api.type.Vec3f.new(-10, -10, 0), api.type.Vec3f.new(10, 10, 6), ce.transf)
		end
		G.dustCount = (G.dustCount or 0) + n
		if n > 0 and G.dustCount <= 8 then log("build effects: dust shown for " .. n .. " replayed construction(s)") end
	end)
	if not ok and not G.dustFailed then
		G.dustFailed = true
		log("build effects: no dust for replayed builds (" .. tostring(err):sub(1, 160) .. ")")
	end
end

-- (0.8.17, #397 #398: "SEGMENT COUNT DIFFERS" for berni1212#3:4 "1/0", #3:5 "0/6", #3:6 "0/-6", Andy#1:69 "3/0", none followed
-- by a drift) The segments of the map are counted a few frames after a replay, and another build applied meanwhile was counted
-- with it. A count is compared only when no other build went to the engine since this replay's last command (G.worldFrame);
-- else it is said as not compared. MPFEVER_COUNTGUARD=0: compared always, as before
G.countSince = function(since)
	if os.getenv("MPFEVER_COUNTGUARD") == "0" then return true end
	return (G.worldFrame or 0) <= (since or 0)
end
G.countLine = function(uid, got, expected, since)
	if got == expected then return "" end
	if not G.countSince(since) then return " (another build went to the engine since: not compared)" end
	return " SEGMENT COUNT DIFFERS"
end

-- (0.9.2) the entities a build made: the callback's third argument ({entity, revision} pairs, both builds), else the command's
-- resultEntities (40425: {entity, revision} pairs; 40444: entities, the constructions added only). MPFEVER_RESULTARG=0: the
-- command's list only, as before
G.madeEntities = function(res, ear)
	local out = {}
	local function take(list)
		pcall(function()
			for i = 1, #list do
				local e = list[i]
				if type(e) ~= "number" then e = e[1] end
				if type(e) == "number" then out[#out + 1] = e end
			end
		end)
	end
	if ear ~= nil and os.getenv("MPFEVER_RESULTARG") ~= "0" then take(ear) end
	if #out == 0 and res ~= nil then pcall(function() take(res.resultEntities) end) end
	return out
end

local function replaySend(cmd, cb, noGate)
	-- (0.8: a dry run, marked just before this call, is not the replay's build)
	if G.gateDryNext then noGate = true; G.gateDryNext = nil end
	-- A replay counted by the simulation ("replaying": its build there is taken as this replay, not shipped) that the engine
	-- refuses builds nothing: the simulation is told, else it kept waiting for that build. While the game is paused (the same
	-- game time for minutes) these counts added up (a station replay's conversion command, refused on purpose, counted one
	-- each) and the player's own next builds were taken as replays and never shipped (issues #64, #66)
	local counted = (G.replayCounted or 0) > 0 and os.getenv("MPFEVER_REPLAYUNUSED") ~= "0"
	if counted then G.replayCounted = G.replayCounted - 1 end
	if G.lagCommand then pcall(G.lagCommand) end
	G.replayOut = (G.replayOut or 0) + 1
	G.replaySince = G.frames
	-- (0.9.3, #447: counted until its answer, whatever the game's hold does, see G.replayPendingBusy)
	pcall(G.replayPendSent)
	-- (another player's build reaches the engine here: a build this game holds was computed before it, see G.restale)
	G.worldFrame = G.frames
	local who, rf = G.actor, G.refund
	-- (0.8, MPFEVER_NOWAIT: the replay's build handed to the engine, the game need not wait for the answer; a dry run, refused
	-- on purpose, does not count)
	if not noGate and G.gateCur ~= nil and G.gateOn() then G.gateCur.handed = (G.gateCur.handed or 0) + 1; G.gateStats.handed = G.gateStats.handed + 1 end
	O.sendCommand(cmd, function(...)
		if G.lagAnswer then pcall(G.lagAnswer) end
		G.replayOut = math.max(0, (G.replayOut or 1) - 1)
		pcall(G.replayPendAnswered)
		-- room for a follow-up command (next segment, next form); a longer hold for an edge-object count is kept (G.eoCheckHold)
		G.replayQuiet = G.eoHoldOwn and math.max(G.replayQuiet or 0, G.frames + 3) or (G.frames + 3)
		pcall(buildEffects, ...)
		if counted and select(2, ...) ~= true then pcall(toSim, "replay_unused", {}) end
		if cb then
			local prevRf = G.refund
			G.refund = rf
			local ok, r1, r2 = pcall(withActor, who, cb, ...)
			G.refund = prevRf
			if not ok then error(r1, 0) end
			return r1, r2
		end
	end)
end

-- engine verdicts arrive in callbacks: a refused native replay is retried with the next form, in a fixed order
local REPLAY_FORMS = {
	-- the tool's proposal is already cleaned up: cleaning it again can split a curved segment (one more segment here)
	{ v = "minimal", raw = true, ctx = "terrainNoCleanup" },
	{ v = "minimal", raw = true, ctx = "terrain" }, { v = "minimal", raw = true, ctx = "plain" },
	{ v = "minimalNoOwner", raw = true, ctx = "terrain" }, { v = "minimal", raw = true, ctx = "nil" },
	{ v = "minimal", ctx = "terrain" }, { v = "full", raw = true, ctx = "terrain" },
}
if os.getenv("MPFEVER_FORM1") then REPLAY_FORMS[1].ctx = os.getenv("MPFEVER_FORM1") end
-- a build that cuts a segment carrying stops or signals (they move to its new segments): only a native proposal moves them,
-- and the one rebuilt here is refused by the engine (an assert, "lc.segment0 not found") or, given the node configurations,
-- hangs the game. The script forms would strand the stops (a crash in their catchment area). So no form is tried: the build
-- is reported as not reproduced and the host's game is reloaded everywhere.
local OBJECT_FORMS = {}

-- A pure upgrade (every added segment replaces a removed one between the same nodes, nothing else): the engine's
-- replaceSegment builds it exactly as the upgrade tool does.
local function upgradePlan(margs, townAuto)
	-- (why there is no plan, for the log: G.upgradeWhy)
	local function no(why) G.upgradeWhy = why return nil end
	local st = margs[1] and margs[1].proposal
	if type(st) ~= "table" then return no("no proposal") end
	if #(st.addedNodes or {}) > 0 or #(st.removedNodes or {}) > 0 or #(st.edgeObjectsToAdd or {}) > 0 then return no("nodes added or removed, or stops added") end
	-- the tool said which new segment replaces which old one: the native proposal with those maps gives the new segments the
	-- builder's numbers. replaceSegment numbered them otherwise (issue #64: segment 290428 here, 272675 on the builder's
	-- game; an upgrade of 3 segments became 3 builds), and every later build then differed. MPFEVER_UPGRADEPLAN=1: as before.
	if C.hasReplaceMaps(st) and os.getenv("MPFEVER_UPGRADEPLAN") ~= "1" and os.getenv("MPFEVER_MAPREPLAY") ~= "0" then return no("replacement maps") end
	-- a stop removed with the bulldozer looks like an upgrade, but replaceSegment would keep the stop
	if #(st.edgeObjectsToRemove or {}) > 0 then return no("stops removed") end
	-- constructions: only town buildings the engine moved for the new street (nobody's, -1); every game's own
	-- replaceSegment moves them the same way (a rebuilt proposal could not make them town buildings again)
	local tAdd, tRem = margs[1].toAdd or {}, margs[1].toRemove or {}
	-- buildings moved for the new street: the engine picks their new places at random, so every game would put them
	-- elsewhere (the town then grows differently): they are rebuilt exactly as the originator's engine placed them
	-- (except town buildings the engine itself moves, townAuto: this game's replaceSegment, with buildings gathered, takes the
	-- same ones away and puts the same ones back. Rebuilt by the script forms, a widened street with trees made a proposal
	-- whose lanes the engine asserted on, and the game crashed: issue #65. MPFEVER_TOWNUPGRADE=0: as before)
	if (#tAdd > 0 or #tRem > 0) and not (townAuto and os.getenv("MPFEVER_TOWNUPGRADE") ~= "0") then return no("constructions other than town buildings") end
	local added, removed = st.addedSegments or {}, st.removedSegments or {}
	if #added == 0 or #added ~= #removed then return no("not one new segment per old one") end
	-- tram tracks added to (or taken from) a street: the tool also changes the lane connections of its crossings (node
	-- configurations), which replaceSegment leaves as they were (the tracks stopped at the crossings): the native proposal
	-- is replayed instead, node configurations included
	if #(st.nodeConfigsToAdd or {}) > 0 or #(st.nodeConfigsToRemove or {}) > 0 then
		local function lanes(s) return type(s.comp) == "table" and type(s.comp.laneConfigs) == "table" and C.laneSignature(s.comp.laneConfigs) or nil end
		for _, ad in ipairs(added) do
			for _, rm in ipairs(removed) do
				local ac, rc = ad.comp or {}, rm.comp or {}
				local same = (rc.node0 == ac.node0 and rc.node1 == ac.node1) or (rc.node0 == ac.node1 and rc.node1 == ac.node0)
				-- (same street type, other lanes: tracks; a new street type keeps the upgrade's replay)
				if same and ac.roadTemplate == rc.roadTemplate and lanes(ad) ~= lanes(rm) then return no("tram tracks (node configurations)") end
			end
		end
	end
	local plan = {}
	for _, ad in ipairs(added) do
		local c = ad.comp or {}
		local match, decorations = nil, nil
		local customLanes = C.customLanes(ad)
		for _, rm in ipairs(removed) do
			local rc = rm.comp or {}
			if (rc.node0 == c.node0 and rc.node1 == c.node1) or (rc.node0 == c.node1 and rc.node1 == c.node0) then
				match = rm.entity
				-- (0.6.5, #107) the tool's new segment runs the other way round than the old one (its ends swapped): replaceSegment
				-- keeps the old way round, and a one-way street (a motorway, highway_new_large_barriers) ran one way on the
				-- builder's game and the other way here: the vehicles took other roads from that build on ("vehicles" out of
				-- sync 33 s after the first such upgrade of Kev1505in's session, 2026-10-31). The tool's own proposal is replayed
				-- instead (as with replacement maps), the same way round everywhere. MPFEVER_UPGREV=0: as before (the
				-- decorations' sides swapped only)
				if rc.node0 == c.node1 and rc.node1 == c.node0 and rc.node0 ~= rc.node1 and os.getenv("MPFEVER_UPGREV") ~= "0" then
					log("NATIVE REPLAY: the tool's new segment for " .. tostring(rm.entity) .. " runs the other way round: no upgrade plan, the tool's proposal")
					return no("segment reversed")
				end
				-- more than a new template (a bridge, a different track...): replaceSegment would not make it
				if c.type ~= rc.type or c.typeIndex ~= rc.typeIndex or c.roadType ~= rc.roadType or ad.type ~= rm.type then return no("other segment type") end
				-- (the decorations, a noise barrier for instance, are put on the engine's upgrade proposal below)
				if C.ser(c.edgeDecorations or {}) ~= C.ser(rc.edgeDecorations or {}) then decorations = c.edgeDecorations or {} end
			end
		end
		if type(match) ~= "number" or match < 0 then return no("no old segment between the same nodes") end
		-- (who the tool gave the new segment to, nobody included: see G.stepOwner)
		local owner = type(ad.playerOwned) == "table" and type(ad.playerOwned.player) == "number" and ad.playerOwned.player or false
		plan[#plan + 1] = { edge = match, template = c.roadTemplate, decorations = decorations, lanes = customLanes, n0 = c.node0, owner = owner }
	end
	-- the junctions at both ends as the tool set them (lane connections, crosswalks, traffic lights): replaceSegment lets the
	-- engine work them out again, which almost always gives the same, but not always (a manual test: nodeConfigs differed from
	-- one upgrade on, the same number of junctions). Put on the upgrade's proposal (one segment). MPFEVER_UPGNC=0: as before
	if #plan == 1 and os.getenv("MPFEVER_UPGNC") ~= "0" and #(st.nodeConfigsToAdd or {}) > 0 then
		plan[1].nc = st.nodeConfigsToAdd
		local ncr = {}
		for _, n in ipairs(st.nodeConfigsToRemove or {}) do if type(n) == "number" and n >= 0 then ncr[#ncr + 1] = n end end
		plan[1].ncr = ncr
	end
	return plan
end

-- The engine's upgrade segment with what the template does not give: the originator's decorations (noise barrier, the trees
-- of a street with trees: the engine's upgrade to it has none) and lanes (tram tracks on a road), only where they differ
-- from the engine's segment
G.stepExtras = function(a, step, seg)
	local cmp = seg.comp
	if step.decorations then
		-- a decoration has a side (left of the segment's direction): when this game's segment runs the other way round than
		-- the originator's, the side is the opposite one
		local deco = C.plain(step.decorations)
		local be = api.engine.getComponent(step.edge, api.type.ComponentType.BASE_EDGE)
		if be and type(step.n0) == "number" and be.node0 ~= step.n0 then
			for _, d in ipairs(deco) do if type(d) == "table" then d[2] = not d[2] end end
			log("NATIVE REPLAY " .. tostring(a.uid) .. " segment " .. step.edge .. " runs the other way round: decoration sides swapped")
		end
		local have, want = nil, C.ser(deco)
		pcall(function()
			local t = {}
			for k = 1, #cmp.edgeDecorations do local d = cmp.edgeDecorations[k]; t[k] = { d[1], d[2] } end
			have = C.ser(t)
		end)
		if have == want then
			log("NATIVE REPLAY " .. tostring(a.uid) .. " segment " .. step.edge .. ": decorations already as the tool's")
		else
			log("NATIVE REPLAY " .. tostring(a.uid) .. " segment " .. step.edge .. ": decorations " .. tostring(have) .. " -> " .. want)
			cmp.edgeDecorations = deco
		end
	end
	if step.lanes and C.laneSignature(cmp.laneConfigs) ~= C.laneSignature(step.lanes) then cmp.laneConfigs = C.rebuildLanes(step.lanes) end
	seg.comp = cmp
	return seg
end

-- The engine's upgrade segment owned as the tool's: replaceSegment keeps the old segment's owner, while the tool's segment has
-- its own owner, or none (the engine then makes it nobody's). One company per player, a player who upgraded another company's
-- road had it his or nobody's on his game and still the other company's on the others (owners out of sync, a reload: #104;
-- the autotest upgowner, "none": nobody's on the builder's game, the old owner's here). step.owner: the tool's owner, false for
-- none. MPFEVER_UPGOWNER=0: as before (replaceSegment's owner)
G.stepOwner = function(a, step, seg)
	if os.getenv("MPFEVER_UPGOWNER") == "0" or step.owner == nil then return seg end
	local have = nil
	pcall(function() have = seg.playerOwned and seg.playerOwned.player end)
	if type(have) == "number" and have < 0 then have = nil end
	local want = (type(step.owner) == "number" and step.owner >= 0) and step.owner or nil
	if have == want then return seg end
	if want then
		local po = C.newOf("PlayerOwned")
		po.player = want
		seg.playerOwned = po
	else
		-- (a segment without an owner: a new one with everything but the owner)
		local n = C.newOf("SegmentAndEntity")
		for _, f in ipairs({ "entity", "type", "comp", "streetEdge", "trackEdge", "params", "emissionEmitter" }) do
			pcall(function() local v = seg[f]; if v ~= nil then n[f] = v end end)
		end
		seg = n
	end
	log("NATIVE REPLAY " .. tostring(a.uid) .. " segment " .. tostring(step.edge) .. ": owner " .. tostring(have) .. " -> " .. tostring(want) .. " (the tool's)")
	return seg
end

-- (0.6.10) The host's player edited a station of company 2, a company no player plays (tests nr2 to nr7 of 2026-11-03, Test
-- Gameplay, 0.6.9 as well): the engine kept the station's owner on the host's game (an edit keeps it, whoever's tool makes it:
-- the proposal names the host's player), and the other game's replay, converted by the engine for the replaying company (the
-- context's player), made it company 1's: owners and money apart at every check. An edit (a construction taken away) is now
-- converted for the owner of the construction it replaces, when that is a player of this game; a new construction for the
-- builder's company, as before. MPFEVER_CONOWNER=0: as before
G.conOwner = function(a, m, ctx)
	if os.getenv("MPFEVER_CONOWNER") == "0" then return end
	local o = nil
	pcall(function()
		local rm = m.toRemove and m.toRemove[1]
		-- (the same construction file: an edit, not a new construction in place of another)
		local con = type(rm) == "number" and rm >= 0 and api.engine.getComponent(rm, api.type.ComponentType.CONSTRUCTION) or nil
		if con and m.toAdd and m.toAdd[1] and tostring(con.fileName):match("[^/]*$") == tostring(m.toAdd[1].fileName):match("[^/]*$") then
			local po = api.engine.getComponent(rm, api.type.ComponentType.PLAYER_OWNED)
			if po and type(po.player) == "number" and po.player >= 0 then o = po.player end
		end
	end)
	if type(o) ~= "number" or o < 0 or o == ctx.player then return end
	local okP, pl = pcall(api.engine.getComponent, o, api.type.ComponentType.PLAYER)
	if not (okP and pl) then return end
	ctx.player = o
	-- (and the construction's own player, which the conversion and the build take: the first call, before the conversion)
	if m.toAdd[1].playerEntity ~= o then
		for i = 1, #m.toAdd do if type(m.toAdd[i]) == "table" then m.toAdd[i].playerEntity = o end end
		log("NATIVE REPLAY " .. tostring(a and a.uid) .. " native construction: an edit, built for the owner of what it replaces, " .. o)
	end
end

-- (0.6.7) An upgrade of ONE town street segment that moves town buildings (a.townAuto): replaceSegment aligned the terrain
-- otherwise than the tool (an autotest on #109's world, 2026-11-01: terrain aligned 1055.9 on the builder's game, 1079.0 here,
-- 5 town buildings taken away and 1 put back; "town stats differ", a reload). The tool's own proposal is replayed instead, as
-- for several segments. MPFEVER_TOWNONE=0: replaceSegment, as before
G.townOneNative = function(a, plan)
	if type(plan) ~= "table" or #plan ~= 1 or type(a) ~= "table" or a.townAuto ~= true then return false end
	return os.getenv("MPFEVER_TOWNONE") ~= "0" and os.getenv("MPFEVER_TOWNNATIVE") ~= "0"
end

local function replayUpgrade(a, plan, i)
	local step = plan[i]
	if not step then return end
	if #plan > 1 then pcall(G.gateGroup, "a street upgrade of " .. #plan .. " segments") end
	local okp, P = pcall(function() return api.engine.util.proposal.replaceSegment(step.edge, step.template) end)
	if not okp or not P then
		log("NATIVE REPLAY " .. tostring(a.uid) .. " upgrade of " .. tostring(step.edge) .. ": no proposal " .. tostring(P))
		return replayUpgrade(a, plan, i + 1)
	end
	if step.nc then
		local okn, errn = pcall(function()
			local sp = P.proposal
			sp.nodeConfigsToAdd = C.nodeConfigs(step.nc)
			-- (0.7.1, issue #127: a node configured here already gets its configuration replaced, never a second one)
			local ncr = {}
			for k, n in ipairs(step.ncr) do ncr[k] = n end
			ncr = C.cfgGuard(step.nc, ncr)
			if #ncr > 0 then sp.nodeConfigsToRemove = ncr end
			P.proposal = sp
		end)
		if not okn then log("NATIVE REPLAY " .. tostring(a.uid) .. " upgrade of " .. tostring(step.edge) .. ": the tool's junctions not applied (" .. shortErr(errn) .. ")") end
	end
	if step.decorations or step.lanes then
		local okd, errd = pcall(function()
			local sp = P.proposal
			local list = sp.addedSegments
			list[1] = G.stepExtras(a, step, list[1])
			sp.addedSegments = list
			P.proposal = sp
		end)
		if not okd then log("NATIVE REPLAY " .. tostring(a.uid) .. " upgrade of " .. tostring(step.edge) .. ": decorations/lanes not applied (" .. shortErr(errd) .. ")") end
	end
	do
		local oko, erro = pcall(function()
			local sp = P.proposal
			local list = sp.addedSegments
			for k = 1, #list do list[k] = G.stepOwner(a, step, list[k]) end
			sp.addedSegments = list
			P.proposal = sp
		end)
		if not oko then log("NATIVE REPLAY " .. tostring(a.uid) .. " upgrade of " .. tostring(step.edge) .. ": the tool's owner not applied (" .. shortErr(erro) .. ")") end
	end
	local ctx = api.type.Context.new()
	ctx.checkTerrainAlignment = true
	ctx.cleanupStreetGraph = true
	ctx.gatherBuildings = true
	ctx.gatherFields = true
	ctx.player = api.engine.util.getPlayer()
	G.refundInto(ctx)
	toSim("replaying", { tok = a.tsTok })
	-- (0.8: an upgrade of one segment is one command, see G.gateSingle; of several, one after the other: G.gateGroup)
	if #plan == 1 then pcall(G.gateSingle) end
	replaySend(api.cmd.makeWorldBuildProposalCmd(P, ctx, false, true), function(res, success)
		local why = ""
		if not success then pcall(function() why = C.ser(C.marshal(res.resultProposalData.errorState.messages)) end) end
		log("NATIVE REPLAY " .. tostring(a.uid) .. " upgrade of segment " .. step.edge .. " to " .. tostring(step.template) .. ": " .. (success and "BUILT" or ("refused " .. why)))
		pcall(function()
			local at = {}
			for k = 1, #res.proposal.toAdd do
				local ce = res.proposal.toAdd[k]
				local t = ce.transf
				at[#at + 1] = tostring(ce.fileName):match("[^/]+$") .. "@" .. string.format("%.1f,%.1f", t[13] or 0, t[14] or 0)
			end
			if #at > 0 then log("NATIVE REPLAY " .. tostring(a.uid) .. " engine's own constructions: " .. table.concat(at, " ") .. "; removed " .. #res.proposal.toRemove) end
		end)
		G.waits[#G.waits + 1] = { at = G.frames + 1, fn = function() replayUpgrade(a, plan, i + 1) end }
	end)
end

-- An upgrade of several segments at once, as the tool makes it: the engine's upgrade proposal of every segment (replaceSegment,
-- which gives the builder's result exactly for one segment) put together into one new proposal, with the tool's junctions,
-- built at once (the town buildings around are taken away and put back once for the whole street, as by the tool). Returns
-- whether the command was made (else the caller replays it another way).
-- (0.7.17, #191) the tool's junctions (st: its proposal) with their new segments numbered as in this merged upgrade (added: the
-- engine's new segments, in the plan's order, numbered -1, -2...): each of the tool's new segments matched to one of these by
-- its two nodes. nil when one cannot be matched (or two share their nodes), or when nothing changes.
G.mergeSegMap = function(st, added)
	local function key(a0, a1) if a0 > a1 then a0, a1 = a1, a0 end return a0 .. ":" .. a1 end
	local mine, seen = {}, {}
	for k = 1, #added do
		local sg = added[k]
		local n0, n1 = sg.comp.node0, sg.comp.node1
		local kk = key(n0, n1)
		if seen[kk] then return nil end
		seen[kk] = true
		mine[kk] = -k
	end
	local map, changed, tseen = {}, false, {}
	for _, ts in ipairs(st.addedSegments or {}) do
		local c = type(ts) == "table" and ts.comp or nil
		local e = type(ts) == "table" and ts.entity or nil
		if type(e) ~= "number" or type(c) ~= "table" or type(c.node0) ~= "number" or type(c.node1) ~= "number" then return nil end
		local kk = key(c.node0, c.node1)
		if tseen[kk] or mine[kk] == nil then return nil end
		tseen[kk] = true
		map[e] = mine[kk]
		if mine[kk] ~= e then changed = true end
	end
	if not changed then return nil end
	local out = {}
	for i, cfg in ipairs(st.nodeConfigsToAdd or {}) do
		local comp = type(cfg) == "table" and type(cfg.comp) == "table" and cfg.comp or {}
		local lcs = {}
		for j, l in ipairs(comp.laneConnections or {}) do
			local x = {}
			for kx, v in pairs(l) do x[kx] = v end
			for _, f in ipairs({ "segment0", "segment1" }) do
				local sv = x[f]
				if type(sv) == "number" and sv < 0 then
					if map[sv] == nil then return nil end
					x[f] = map[sv]
				end
			end
			lcs[j] = x
		end
		local cc = {}
		for kx, v in pairs(comp) do cc[kx] = v end
		cc.laneConnections = lcs
		local o = {}
		for kx, v in pairs(cfg) do o[kx] = v end
		o.comp = cc
		out[i] = o
	end
	return out
end

G.replayMergedUpgrade = function(a, plan, probe)
	local added, removed = {}, {}
	for _, step in ipairs(plan) do
		local okp, Pk = pcall(function() return api.engine.util.proposal.replaceSegment(step.edge, step.template) end)
		if not okp or not Pk then log("NATIVE REPLAY " .. tostring(a.uid) .. " merged upgrade: no proposal for " .. tostring(step.edge)) return false end
		if os.getenv("MPFEVER_MERGEDUMP") == "1" then pcall(function() C.appendFile(C.DIR .. BS .. "merge_dump.txt", "==== replaceSegment(" .. step.edge .. ")" .. NL .. C.dump(Pk):sub(1, 60000) .. NL) end) end
		local okc, errc = pcall(function()
			local spk = Pk.proposal
			-- (a new street type with trees: its decorations, as on the upgrade of one segment)
			if (step.decorations or step.lanes) and #spk.addedSegments ~= 1 then error(#spk.addedSegments .. " new segments for decorations/lanes") end
			for j = 1, #spk.addedSegments do
				local seg = spk.addedSegments[j]
				if (step.decorations or step.lanes) and os.getenv("MPFEVER_MERGEDECO") ~= "0" then seg = G.stepExtras(a, step, seg) end
				seg = G.stepOwner(a, step, seg)
				seg.entity = -(#added + 1)
				added[#added + 1] = seg
			end
			for j = 1, #spk.removedSegments do removed[#removed + 1] = spk.removedSegments[j] end
		end)
		if not okc then log("NATIVE REPLAY " .. tostring(a.uid) .. " merged upgrade: segment " .. tostring(step.edge) .. " (" .. shortErr(errc) .. ")") return false end
	end
	-- (0.7.17, #191: liber's street of 5 then 2 segments changed to another type, 22:05 and 22:10) the tool's junctions name its new
	-- segments -1, -2... in its own order; numbered here in the order of the plan, a lane connection named a segment with fewer
	-- lanes: the engine asserted (GetLaneOffset, 4 >= 4), the command was not made, and the street went one segment after the
	-- other, its ground levelled otherwise (the towns' numbers differed, a resync each time). The tool's new segments are now
	-- matched to these by their two nodes (G.mergeSegMap), and when the command still cannot be made, it is made once more
	-- without the tool's junctions (the engine's own), before the way of before. MPFEVER_MERGERETRY=0: as before
	local st = probe[1] and probe[1].proposal
	local retry = os.getenv("MPFEVER_MERGERETRY") ~= "0"
	local tries = { "tool" }
	local remapped = nil
	if retry and st and #(st.nodeConfigsToAdd or {}) > 0 then
		local okr, r = pcall(G.mergeSegMap, st, added)
		if okr and r then remapped = r; tries = { "matched", "tool", "engine" } else tries = { "tool", "engine" } end
	end
	local cmd, label = nil, nil
	for _, how in ipairs(tries) do
		local P = api.type.Proposal.new()
		local okm, errm = pcall(function()
			local sp = P.proposal
			sp.addedSegments = added
			sp.removedSegments = removed
			-- (the tool's junctions: their lane connections name the new segments -1, -2... in the tool's order, the same as here
			-- when the tool lists its new segments in the order of its removed ones; MPFEVER_MERGENC=0: the engine's own)
			if how ~= "engine" and st and os.getenv("MPFEVER_MERGENC") ~= "0" and #(st.nodeConfigsToAdd or {}) > 0 then
				local list = (how == "matched") and remapped or st.nodeConfigsToAdd
				sp.nodeConfigsToAdd = C.nodeConfigs(list)
				local ncr = {}
				for _, n in ipairs(st.nodeConfigsToRemove or {}) do if type(n) == "number" and n >= 0 then ncr[#ncr + 1] = n end end
				ncr = C.cfgGuard(list, ncr)
				if #ncr > 0 then sp.nodeConfigsToRemove = ncr end
			end
			P.proposal = sp
		end)
		if not okm then
			log("NATIVE REPLAY " .. tostring(a.uid) .. " merged upgrade not made (" .. how .. " junctions: " .. shortErr(errm) .. ")")
		else
			if os.getenv("MPFEVER_MERGEDUMP") == "1" then pcall(function() C.appendFile(C.DIR .. BS .. "merge_dump.txt", "==== merged" .. NL .. C.dump(P):sub(1, 60000) .. NL) end) end
			local ctx = api.type.Context.new()
			ctx.checkTerrainAlignment = true
			ctx.cleanupStreetGraph = true
			ctx.gatherBuildings = true
			ctx.gatherFields = true
			ctx.player = api.engine.util.getPlayer()
			G.refundInto(ctx)
			local okk, c = pcall(function() return api.cmd.makeWorldBuildProposalCmd(P, ctx, false, true) end)
			if okk and c then cmd, label = c, how break end
			log("NATIVE REPLAY " .. tostring(a.uid) .. " merged upgrade: command " .. shortErr(c) .. (#tries > 1 and (" (" .. how .. " junctions)") or ""))
		end
	end
	if not cmd then return false end
	if label ~= "tool" then log("NATIVE REPLAY " .. tostring(a.uid) .. " merged upgrade: made with the " .. label .. " junctions") end
	log("NATIVE REPLAY " .. tostring(a.uid) .. ": an upgrade of " .. #plan .. " segments at once, merged")
	toSim("replaying", { tok = a.tsTok })
	-- (0.8: one command, a refused one reloads, see G.gateSingle)
	pcall(G.gateSingle)
	replaySend(cmd, function(res, success)
		local why = ""
		if not success then pcall(function() why = C.ser(C.marshal(res.resultProposalData.errorState.messages)) end) end
		log("NATIVE REPLAY " .. tostring(a.uid) .. " merged upgrade: " .. (success and "BUILT" or ("refused " .. why .. " (desync)")))
		if not success and G.replayFailedFn then G.replayFailedFn(a, "merged upgrade refused") end
	end)
	return true
end

-- A pure removal (bulldozer): the engine's own removal proposal
local function removalPlan(margs)
	local st = margs[1] and margs[1].proposal
	if type(st) ~= "table" then return nil end
	if #(st.addedNodes or {}) > 0 or #(st.edgeObjectsToAdd or {}) > 0 then return nil end
	-- town buildings demolished with the road (toRemove) are recomputed by every game's own removal proposal; the player's own
	-- constructions in it are added to that proposal by engineReplay
	if #(margs[1].toAdd or {}) > 0 then return nil end
	-- segments the engine merged after the removal are re-added between surviving nodes: the bulldozed segments are
	-- the removed ones touching none of those ends (every game's engine redoes the same merge)
	local ends = {}
	for _, ad in ipairs(st.addedSegments or {}) do
		local c = ad.comp or {}
		if type(c.node0) ~= "number" or c.node0 < 0 or type(c.node1) ~= "number" or c.node1 < 0 then return nil end
		ends[c.node0] = true
		ends[c.node1] = true
	end
	local list = {}
	for _, rm in ipairs(st.removedSegments or {}) do
		if type(rm.entity) ~= "number" or rm.entity < 0 then return nil end
		local c = rm.comp or {}
		if not (ends[c.node0] or ends[c.node1]) then list[#list + 1] = rm.entity end
	end
	if #list == 0 then return nil end
	return list
end

-- (0.8.4, issue #221) A removal of tracks the tool joined again (segments removed, and the pieces left re-joined into new ones,
-- every new one a track): replayed by the engine's own removal, the ground was put back otherwise than on the builder's game (LPEM
-- bulldozed 20 tracks with signals, -5 +1 segments: terrain alignment removed 141.750 there, 99.417 on ls_pa's game, a
-- resynchronisation). The tool's own native proposal is replayed instead, as for a segment with stops cut.
-- (the autotest trackmerge cannot make the tool's shape: the engine's own removal joins nothing) ON by default since 0.8.5,
-- after the test with the real bulldozer (see below). MPFEVER_TRACKMERGENATIVE=0: the engine's removal, as before
-- (0.8.4, #255-#261, Kasper + Eier) The same with streets: Eier bulldozed streets the tool joined again (-8 +2 segments, twice);
-- the engine's own removal left one segment more on Kasper's game (edges 5589 / 5588), and Eier's next street there was refused
-- by the engine ("IsNodeLocked": a node his proposal removes still held a segment on Kasper's game), a resynchronisation each time.
-- Streets only (every new segment a street), ON by default since the test with the real bulldozer (2026-11-12, two games, a paused
-- street removal the tool joined again, -3 +1: the same on both games, in sync after; the running builds ship the tool's copy
-- anyway); MPFEVER_STREETMERGENATIVE=0: the engine's removal, as before. Tracks stay OFF (not met in that test); a street and a
-- track together: as before
G.trackMergeNative = function(probe)
	-- ((0.8.5) tracks ON by default too: the same bulldozer test with tracks, 2026-11-12 21:31, four paused removals the tool
	-- joined again (-3 +1, -5 +2), the same on both games, in sync after. MPFEVER_TRACKMERGENATIVE=0: the engine's removal)
	local tracks, streets = os.getenv("MPFEVER_TRACKMERGENATIVE") ~= "0", os.getenv("MPFEVER_STREETMERGENATIVE") ~= "0"
	if not tracks and not streets then return false end
	local st = probe and probe[1] and probe[1].proposal
	if type(st) ~= "table" then return false end
	local added = st.addedSegments or {}
	if #added == 0 or #(st.removedSegments or {}) <= #added then return false end
	local kind
	for _, ad in ipairs(added) do
		if type(ad) ~= "table" or (ad.type ~= 0 and ad.type ~= 1) then return false end
		if kind ~= nil and ad.type ~= kind then return false end
		kind = ad.type
	end
	return (kind == 1 and tracks) or (kind == 0 and streets)
end

-- cons: the player's constructions the tool removed with the segments (a street station bulldozed with its entrance
-- street): the engine's segment removal leaves them, then the station stayed connected to a removed node and the game
-- crashed (issue #15)
local function engineReplay(a, what, makeP, cons)
	local okp, P = pcall(makeP)
	if not okp or not P then
		log("NATIVE REPLAY " .. tostring(a.uid) .. " " .. what .. ": no proposal " .. tostring(P))
		return
	end
	if cons and #cons > 0 then
		local okr, er = pcall(function()
			local l, have = {}, {}
			for i = 1, #P.toRemove do l[#l + 1] = P.toRemove[i]; have[P.toRemove[i]] = true end
			for _, e in ipairs(cons) do if not have[e] then l[#l + 1] = e end end
			P.toRemove = l
		end)
		log("NATIVE REPLAY " .. tostring(a.uid) .. " " .. what .. ": constructions removed with it {" .. table.concat(cons, ",") .. "}" .. (okr and "" or (" NOT WRITTEN " .. shortErr(er))))
		if not okr then pcall(send, "replay_failed", { uid = tostring(a.uid), why = "constructions of a removal" }) return end
	end
	-- the bulldozer's own settings, as the tool built it (issue #20: with terrain alignment and buildings gathered, the
	-- same removal cost money on the other games, and may have reshaped the ground)
	local ctx = api.type.Context.new()
	local bits = tonumber(a.ctx)
	if bits and bits >= 32 then
		ctx.gatherBuildings = bits % 2 == 1
		ctx.checkTerrainAlignment = math.floor(bits / 2) % 2 == 1
		ctx.cleanupStreetGraph = math.floor(bits / 4) % 2 == 1
	else
		ctx.checkTerrainAlignment = false
		ctx.cleanupStreetGraph = true
		ctx.gatherBuildings = false
	end
	ctx.gatherFields = true
	ctx.player = api.engine.util.getPlayer()
	G.refundInto(ctx)
	toSim("replaying", { tok = a.tsTok })
	-- (0.8: one command, see G.gateSingle; a refused one reloads the host's game)
	pcall(G.gateSingle)
	replaySend(api.cmd.makeWorldBuildProposalCmd(P, ctx, false, true), function(res, success)
		local why = ""
		if not success then pcall(function() why = C.ser(C.marshal(res.resultProposalData.errorState.messages)) end) end
		log("NATIVE REPLAY " .. tostring(a.uid) .. " " .. what .. ": " .. (success and "BUILT" or ("refused " .. why)))
		if not success then pcall(send, "replay_failed", { uid = tostring(a.uid), why = ("removal refused " .. why):sub(1, 120) }) end
	end)
end

-- A stop placed on an existing street (the stop tool): rebuilt as the street tool would, from this game's segment
local function sVec(q) return api.type.Vec3f.new(q.x, q.y, q.z) end
local function sNodePos(n)
	local c = api.engine.getComponent(n, api.type.ComponentType.BASE_NODE)
	return c and { x = c.position.x, y = c.position.y, z = c.position.z } or nil
end
-- The context of a replayed stop or signal: the stop and signal tools clean nothing up. With cleanupStreetGraph the engine
-- reshaped the street around the replayed stop (issue #63: 4 segments and 2 nodes here, 1 segment on the builder's game,
-- so every later entity was numbered differently). The tool's own flags when the act carries them (bits of a.ctx, 32 and
-- up: a tool's build); MPFEVER_STOPCLEANUP=1 brings back the old context.
local function sContext(a, cleanup)
	local c = api.type.Context.new()
	local bits = a and tonumber(a.ctx)
	c.checkTerrainAlignment = false
	c.cleanupStreetGraph = cleanup == true or os.getenv("MPFEVER_STOPCLEANUP") == "1"
	c.gatherBuildings = false
	if bits and bits >= 32 and not cleanup and os.getenv("MPFEVER_STOPCLEANUP") ~= "1" then
		c.gatherBuildings = bits % 2 == 1
		c.checkTerrainAlignment = math.floor(bits / 2) % 2 == 1
		c.cleanupStreetGraph = math.floor(bits / 4) % 2 == 1
	end
	c.gatherFields = true
	c.player = api.engine.util.getPlayer()
	G.refundInto(c)
	return c
end

local function stopPlan(margs)
	local st = margs[1].proposal
	if #(st.addedNodes or {}) > 0 or #(st.addedSegments or {}) ~= 1 or #(st.removedSegments or {}) ~= 1 then
		return nil, "not a single segment replacement"
	end
	local ad, rm = st.addedSegments[1], st.removedSegments[1]
	local E = rm.entity
	if type(E) ~= "number" or E < 0 then return nil, "segment unresolved" end
	local objs = {}
	for i, o in ipairs(st.edgeObjectsToAdd or {}) do
		if type(o.model) ~= "string" then return nil, "stop " .. i .. " without model" end
		objs[#objs + 1] = o
	end
	-- removed stops (bulldozer): their ids differ between games, their rank on the segment does not
	local gone, removeIdx = {}, {}
	for _, id in ipairs(st.edgeObjectsToRemove or {}) do gone[id] = true end
	for k, o in ipairs((rm.comp or {}).objects or {}) do
		if type(o) == "table" and gone[o[1]] then removeIdx[k] = true end
	end
	-- (0.8.4: the kinds of the objects the builder's segment carried, see G.stopObjsDiffer)
	local oldKinds = {}
	for k, o in ipairs((rm.comp or {}).objects or {}) do oldKinds[k] = (type(o) == "table") and o[2] or false end
	return { E = E, seg = ad, objs = objs, removeIdx = removeIdx, nodeConfigs = st.nodeConfigsToAdd or {}, segType = rm.type, oldKinds = oldKinds }
end

-- (0.8.4, issue #253) A stop or signal removed from a segment is written by its rank on the segment: when this game's segment
-- carries other objects than the builder's (a count or a kind that differs: here a signal's conversion built twice, see
-- G.streetSignalDry), the removal took another object, and the engine stopped on it ("GetComponentDataIndex", a crash of the
-- replaying game 13 s after). Such a replay is not built: the games differ already, a resynchronisation follows.
-- MPFEVER_STOPOBJCHECK=0: as before
G.stopObjsDiffer = function(plan, c)
	if os.getenv("MPFEVER_STOPOBJCHECK") == "0" or next(plan.removeIdx or {}) == nil or type(plan.oldKinds) ~= "table" then return nil end
	local here = #c.objects
	if here ~= #plan.oldKinds then return "carries " .. here .. " object(s) here, " .. #plan.oldKinds .. " on the builder's game" end
	for k = 1, here do
		local kind = c.objects[k][2]
		if plan.oldKinds[k] ~= false and plan.oldKinds[k] ~= nil and kind ~= plan.oldKinds[k] then
			return "object " .. k .. " is of kind " .. tostring(kind) .. " here, " .. tostring(plan.oldKinds[k]) .. " on the builder's game"
		end
	end
	return nil
end

-- (0.8.4, issue #253) A new stop or signal whose model belongs to a mod this game does not run ("modid::/file.con", not found in
-- this game's constructions): marce's game ran "Deutsche Signale" (tf3_signale_de_1), the host's not ("Couldn't find resource for
-- edge object"); its replay could not be the builder's build, and its dry run was built. Such a replay fails at once (a
-- resynchronisation), nothing built. Only a mod's models are looked up (the game's own, "::/...", always exist).
-- MPFEVER_EOMODELCHECK=0: as before
G.missingEdgeModel = function(plan)
	if os.getenv("MPFEVER_EOMODELCHECK") == "0" then return nil end
	for _, o in ipairs(plan.objs or {}) do
		local m = type(o) == "table" and o.model
		if type(m) == "string" and m:match("^[%w_%-%.]+::") then
			local ok, id = pcall(api.res.constructionRep.find, m)
			if ok and type(id) == "number" and id < 0 then return m end
		end
	end
	return nil
end

-- (0.8.4, issue #253) A signal put on a STREET segment (a mod's signal, "Deutsche Signale" tf3_signale_de_1): the engine BUILT
-- the dry run of its conversion (G.eoDryRun, made to be refused) on the replaying game, every time (5 of 5 in that session), so
-- that game got the signals twice and a resynchronisation each time, then the crash above. Such a stop goes the old way
-- (replayStop). MPFEVER_STREETSIGDRY=1: the dry run, as before
G.streetSignalDry = function(plan, c)
	-- (a street: the segment's kind in the tool's proposal, plan.segType 0; a track is 1. Not BASE_EDGE.type, which is the
	-- segment's bridge or tunnel kind: read so in the first 0.8.4 build, every signal on a plain track went the old way and the
	-- node configurations drifted, the autotest dsignal)
	if os.getenv("MPFEVER_STREETSIGDRY") == "1" or plan.segType ~= 0 then return false end
	for _, o in ipairs(plan.objs or {}) do
		if o.category == 2 then return true end
	end
	return false
end

-- A tool's stop or signal pays nothing for the segment it replaces (the street or track under it); a script's command pays a
-- quarter of that segment's price for it (the Context's refund factor 0.75 against the replaced segment: 15 per metre of a town
-- street, issue #62), and the money was then booked back (REFUND.book). The replay of a tool's build (its flags came with it,
-- a.ctx) is sent with doDust set, which the native module turns into the same terms (refund factor 1.0). Only what was measured
-- against the tools: new stops or signals on a segment of the same template, none removed, the street not cleaned up (not the
-- bulldozer on a stop, nor the stops placed again after a street build, plan.after: what their builder paid is not known; the
-- bookings still even out any difference). MPFEVER_REPLACEFREE=0: as before; MPFEVER_REPLACEFREE=builder (tests): the replays as
-- before, the dstop scenario's builder still priced like the tool.
-- Whether the builder's tool sent its build with ignoreErrors (bit 8 of a.ctx: a signal's own window, which changes the signal
-- in place, does; the tools do not). MPFEVER_EOIGNORE=1 (tests): every replayed stop and signal as if it did
G.toolIgnoresErrors = function(a)
	local bits = tonumber(a and a.ctx)
	return (bits ~= nil and bits >= 32 and math.floor(bits / 8) % 2 == 1) or os.getenv("MPFEVER_EOIGNORE") == "1"
end

G.toolCosts = function(a, plan)
	local bits = tonumber(a and a.ctx)
	local sw = os.getenv("MPFEVER_REPLACEFREE")
	return bits ~= nil and bits >= 32 and math.floor(bits / 4) % 2 == 0 and #(plan.objs or {}) > 0 and next(plan.removeIdx or {}) == nil
		and not plan.after and not plan.plainCosts and not plan.cleanup and os.getenv("MPFEVER_STOPCLEANUP") ~= "1"
		and sw ~= "0" and sw ~= "builder"
end

-- (0.7.15, NOWAIT v3) whether the engine would refuse a proposal, from its proposal data (made, nothing built): its error state's
-- critical flag, and its messages (a short text). MPFEVER_STOPDRYFAKE=n (tests): the first n verdicts say "refused"
G.stopDryVerdict = function(sp, ctx)
	local fake = tonumber(os.getenv("MPFEVER_STOPDRYFAKE") or "")
	if fake and (G.dryFaked or 0) < fake then
		G.dryFaked = (G.dryFaked or 0) + 1
		return true, "MPFEVER_STOPDRYFAKE"
	end
	local pd = api.engine.util.proposal.makeProposalData(sp, ctx)
	local crit = false
	pcall(function() crit = pd.errorState.critical == true end)
	local msgs = ""
	if crit then pcall(function() msgs = C.ser(C.marshal(pd.errorState.messages)):sub(1, 120) end) end
	return crit, msgs, pd
end

-- (0.7.16, issues #177-#180) The numbers the towns would take from a stop's script form (its proposal data, nothing built), against
-- its builder's build (a.ts): nil when they agree within SIM.townClose's margin, else what differs ("al 0.000/0.416"). The terrain
-- alignment added and removed and the trees and rocks taken away, read as the towns' script and SIM.townStats read them; a stop
-- moves no terrain with the brush and digs no tunnel. A value not readable here or not shipped is left out.
G.stopTownDiff = function(a, pd)
	if type(a) ~= "table" or type(a.ts) ~= "table" or pd == nil then return nil end
	local got = { al = 0, ar = 0, tr = 0, rk = 0 }
	for _, f in ipairs({ { "getTerrainAlignmentImpact", "al", "ar" }, { "getAutoRemovalEntityImpact", "tr", "rk" } }) do
		-- (called through the table as G.stopAlignProbe does: the game's functions are not all Lua functions, a first version that
		-- asked type(fn) == "function" read nothing in the game)
		local ok, r = pcall(function() return api.engine.util.town[f[1]](pd) end)
		if ok and type(r) == "table" then
			for _, v in pairs(r) do
				got[f[2]] = got[f[2]] + (tonumber(v[1]) or 0)
				got[f[3]] = got[f[3]] + (tonumber(v[2]) or 0)
			end
		else
			got[f[2]], got[f[3]] = nil, nil
		end
	end
	local diffs, ents = {}, false
	for _, k in ipairs({ "al", "ar", "tr", "rk" }) do
		local e, g = tonumber(a.ts[k]), got[k]
		if e and g then
			local tol = math.max(0.05, 1e-5 * math.max(math.abs(e), math.abs(g)))
			if math.abs(e - g) > tol then
				diffs[#diffs + 1] = string.format("%s %.3f/%.3f", k, e, g)
				-- ((0.7.17) trees or rocks taken away on one game only: entities, not ground, see the caller)
				if k == "tr" or k == "rk" then ents = true end
			end
		end
	end
	if #diffs == 0 then return nil end
	return table.concat(diffs, ", "), ents
end

local function replayStop(a, plan, variant)
	variant = variant or 1
	local c = api.engine.getComponent(plan.E, api.type.ComponentType.BASE_EDGE)
	if not c then log("NATIVE REPLAY " .. tostring(a.uid) .. ": stop segment missing"); return end
	local sp = api.type.SimpleProposal.new()
	local ssp = sp.streetProposal
	local e = api.type.SegmentAndEntity.new()
	e.entity = -1
	e.type = (type(plan.segType) == "number") and plan.segType or 0   -- 1: a track (a signal)
	local cc = e.comp
	local sc = plan.seg.comp or {}
	-- this game's segment runs the other way round than the builder's (an earlier replay rebuilt it so): the tool's place
	-- along the segment, side, lanes and junction lanes all count from the builder's first node, so the new segment is
	-- made the builder's way round. Kept as it was, the stop went to the mirror place on the other pavement (a manual
	-- test: 2 town buildings taken away here, none on the builder's game). Not with stops already on the segment, whose
	-- places count from this game's first node. MPFEVER_STOPREVERSE=0: as before
	local rev = not plan.after and #c.objects == 0 and os.getenv("MPFEVER_STOPREVERSE") ~= "0" and type(sc.node0) == "number"
		and sc.node0 == c.node1 and sc.node1 == c.node0 and c.node0 ~= c.node1
	-- The segment's own ends (BASE_EDGE position0/1), exactly as the stop tool keeps them: on town streets an end may lie off
	-- its node (0.55 m, 0.08 m, down to one float step, 0.0005 m, in the session of 2026-10-24), and a copy whose ends differ
	-- at all is laid on the ground again by the engine, whatever the Context says: the terrain aligned, town buildings taken
	-- away and put back, on the replaying games only (the resyncs of 23:35 and 23:38, stops 177, 183 and 187). Rebuilt with its
	-- own ends, an offset segment stays where it is (the native street replays copy the ends: 8 of them rebuilt offset segments
	-- in that session, none laid one again).
	-- An end more than 2 m from its node on any axis is taken for a bad read: the node's position then, logged once.
	-- MPFEVER_STOPNODEPOS=1: the nodes' positions, as before
	-- ((0.8.11, #261: chris's stops of 2026-11-14 23:03 (#325-#329) and #288) Ends 2.7 m, 11.5 m and 11.9 m off their nodes are real:
	-- the builder's segment had the same ends (the copy's ends, plan.seg.comp). Rebuilt with the node's position, the street was
	-- laid on the ground again on the replaying games only: 68 to 790 m3 of terrain aligned and trees taken away, against 0 on
	-- the builder's game, and a resynchronisation each time. An end farther than 2 m that is one of the builder's ends (within
	-- 1 cm) is kept now. MPFEVER_STOPENDSBUILDER=0: the node's position, as before)
	local function builderEnd(q)
		if os.getenv("MPFEVER_STOPENDSBUILDER") == "0" then return false end
		for _, b in ipairs({ sc.position0, sc.position1 }) do
			if type(b) == "table" and type(b.x) == "number" and type(b.y) == "number" and type(b.z) == "number"
				and math.abs(q.x - b.x) < 0.01 and math.abs(q.y - b.y) < 0.01 and math.abs(q.z - b.z) < 0.01 then return true end
		end
		return false
	end
	local function segEnd(k)
		local np = sNodePos((k == 0) and c.node0 or c.node1)
		if os.getenv("MPFEVER_STOPNODEPOS") ~= "1" then
			local okp, q = pcall(function() local v = (k == 0) and c.position0 or c.position1; return { x = v.x, y = v.y, z = v.z } end)
			if okp and type(q) == "table" and type(q.x) == "number" and type(q.y) == "number" and type(q.z) == "number" then
				if not np and q.x == q.x and q.y == q.y and q.z == q.z then return sVec(q) end
				if np and math.abs(q.x - np.x) < 2 and math.abs(q.y - np.y) < 2 and math.abs(q.z - np.z) < 2 then return sVec(q) end
				if q.x == q.x and q.y == q.y and q.z == q.z and builderEnd(q) then
					if not plan.farEndLogged then
						log("NATIVE REPLAY " .. tostring(a.uid) .. " stop: segment " .. plan.E .. " end " .. k .. " lies far from its node, as on the builder's game: kept")
					end
					plan.farEndLogged = true
					return sVec(q)
				end
			end
			if not plan.endLogged then
				log("NATIVE REPLAY " .. tostring(a.uid) .. " stop: segment " .. plan.E .. " end " .. k .. " not usable ("
					.. (okp and "far from its node" or shortErr(q)) .. "): its node's position")
			end
			plan.endLogged = true
		end
		return sVec(np)
	end
	if rev then
		if not plan.revLogged then log("NATIVE REPLAY " .. tostring(a.uid) .. " stop: segment " .. plan.E .. " runs the other way round here: rebuilt the builder's way round") end
		plan.revLogged = true
		cc.node0 = c.node1; cc.node1 = c.node0
		cc.tangent0 = api.type.Vec3f.new(-c.tangent1.x, -c.tangent1.y, -c.tangent1.z)
		cc.tangent1 = api.type.Vec3f.new(-c.tangent0.x, -c.tangent0.y, -c.tangent0.z)
		-- (the new segment starts at this game's second node, whose end is this segment's position1)
		cc.position0 = segEnd(1); cc.position1 = segEnd(0)
	else
		cc.node0 = c.node0; cc.node1 = c.node1
		cc.tangent0 = sVec(c.tangent0); cc.tangent1 = sVec(c.tangent1)
		cc.position0 = segEnd(0); cc.position1 = segEnd(1)
	end
	-- (once per build, when the segment's ends lie off its nodes here or the ends sent differ from the builder's segment: how
	-- far, for the reports, see tools/stopacts.py. With plan.after the builder's segment may run the other way round: the
	-- nearer way is measured)
	if not plan.endsLogged then
		plan.endsLogged = true
		pcall(function()
			local function d(p, q)
				if type(p) ~= "table" or type(q) ~= "table" or type(q.x) ~= "number" then return -1 end
				return math.sqrt((p.x - q.x) ^ 2 + (p.y - q.y) ^ 2 + (p.z - q.z) ^ 2)
			end
			local okO, o0, o1 = pcall(function()
				return { x = c.position0.x, y = c.position0.y, z = c.position0.z }, { x = c.position1.x, y = c.position1.y, z = c.position1.z }
			end)
			local n0 = okO and d(o0, sNodePos(c.node0)) or -1
			local n1 = okO and d(o1, sNodePos(c.node1)) or -1
			local p0 = { x = cc.position0.x, y = cc.position0.y, z = cc.position0.z }
			local p1 = { x = cc.position1.x, y = cc.position1.y, z = cc.position1.z }
			local b0, b1 = d(p0, sc.position0), d(p1, sc.position1)
			local r0, r1 = d(p0, sc.position1), d(p1, sc.position0)
			if plan.after and r0 >= 0 and r1 >= 0 and (b0 < 0 or b1 < 0 or r0 + r1 < b0 + b1) then b0, b1 = r0, r1 end
			if n0 > 0 or n1 > 0 or b0 > 0 or b1 > 0 then
				log(string.format("NATIVE REPLAY %s stop: segment %s ends off its nodes here by %.5f/%.5f m, the ends sent off the builder's by %.5f/%.5f m (%s)",
					tostring(a.uid), tostring(plan.E), n0, n1, b0, b1,
					(os.getenv("MPFEVER_STOPNODEPOS") == "1") and "its nodes' positions, MPFEVER_STOPNODEPOS=1" or "its own ends kept"))
			end
		end)
	end
	-- the segment as it is (a stop or a signal changes none of these): a tunnel or a bridge stays one (type 2 / 1 and its
	-- index; written 0 / -1, a signal turned the tunnel into track dug in the ground), and a track keeps its distance
	-- (5: with 0 the games differed) and decorations (issue #16)
	cc.type = (type(c.type) == "number") and c.type or 0
	cc.typeIndex = (type(c.typeIndex) == "number") and c.typeIndex or -1
	pcall(function() if type(c.distance) == "number" and c.distance ~= 0 then cc.distance = c.distance end end)
	pcall(function()
		if #c.edgeDecorations == 0 then return end
		if not rev then cc.edgeDecorations = c.edgeDecorations; return end
		-- (a decoration's side counts from the first node too)
		local deco = {}
		for k = 1, #c.edgeDecorations do local d = c.edgeDecorations[k]; deco[k] = { d[1], not d[2] } end
		cc.edgeDecorations = deco
	end)
	cc.roadTemplate = sc.roadTemplate or c.roadTemplate
	cc.roadStyle = sc.roadStyle or c.roadStyle
	cc.roadType = c.roadType
	-- whether the town may develop the street, kept as the stop tool keeps it: a locked street replayed unlocked would be
	-- upgraded by its town on the replaying games only (false in every stop of the 2026-10-24 session: not yet seen to differ).
	-- MPFEVER_STOPDEVLOCK=0: as before (the new segment's default)
	if os.getenv("MPFEVER_STOPDEVLOCK") ~= "0" then pcall(function() cc.roadDevelopmentLocked = c.roadDevelopmentLocked == true end) end
	-- lanes as the stop tool computed them: on a street without sidewalks it adds the platform lanes, without which
	-- the engine accepts the build but silently drops the stop
	local capLanes = sc.laneConfigs
	if type(capLanes) == "table" and #capLanes > 0 then
		cc.laneConfigs = C.rebuildLanes(capLanes)
	elseif rev then
		-- (this game's lanes the other way round: from the other side, each in the other direction)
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
	-- objects: the stops already on this segment, then the new ones (placeholders, side)
	local list, removeIds = {}, {}
	for i = 1, #c.objects do
		if plan.removeIdx and plan.removeIdx[i] then removeIds[#removeIds + 1] = c.objects[i][1]
		else list[#list + 1] = { c.objects[i][1], c.objects[i][2] } end
	end
	-- the kind of each new object on the segment: a stop on the left (0) or the right (1), or a signal (2)
	for k, o in ipairs(plan.objs) do list[#list + 1] = { -400000000 - (k - 1), (o.category == 2) and 2 or (o.left and 0 or 1) } end
	cc.objects = list
	e.comp = cc
	-- the segment's owner, as the stop tool kept it (else the segment it replaces): without it the new segment belonged to
	-- nobody here and to its company on the builder's game (separate companies: "owners" desync, then a resynchronisation)
	local owner = type(plan.seg.playerOwned) == "table" and plan.seg.playerOwned.player or nil
	if type(owner) ~= "number" then owner = R.ownerOf(plan.E) end
	if type(owner) == "number" and owner >= 0 then
		pcall(function() local po = C.newOf("PlayerOwned"); po.player = owner; e.playerOwned = po end)
	end
	local se = e.streetEdge
	se.precedenceNode0 = (plan.seg.streetEdge and plan.seg.streetEdge.precedenceNode0) or 2
	se.precedenceNode1 = (plan.seg.streetEdge and plan.seg.streetEdge.precedenceNode1) or 2
	e.streetEdge = se
	-- the segment's noise and pollution as the stop or signal tool gave its copy (a script's segment gets none, see C.rebuild's
	-- SegmentAndEntity); MPFEVER_EMITTERS=0: as before
	if type(plan.seg.emissionEmitter) == "table" and os.getenv("MPFEVER_EMITTERS") ~= "0" then
		local oke, erre = pcall(function() e.emissionEmitter = C.rebuild("EmissionEmitter", plan.seg.emissionEmitter) end)
		if not oke and not G.emitterErr then G.emitterErr = true; log("NATIVE REPLAY stop: the segment's emission emitter not copied (" .. shortErr(erre) .. ")") end
	end
	local eos = {}
	for k, o in ipairs(plan.objs) do
		local eo = api.type.SimpleStreetProposal.EdgeObject.new()
		eo.edgeEntity = -1
		eo.param = o.param or 0.5
		eo.oneWay = o.oneWay == true
		eo.left = o.left == true
		-- (variant 2, for what the stop tool does not place: the model name as the capture has it)
		eo.model = (variant == 2) and o.model or (o.model:gsub("^::/", ""))
		eo.playerEntity = api.engine.util.getPlayer()
		pcall(function() eo.name = o.name or "" end)
		C.setEdgeObjectParams(eo, o)
		eos[k] = eo
	end
	local ncr = {}
	for _, n in ipairs({ c.node0, c.node1 }) do
		local okn, nc = pcall(function() return api.engine.getComponent(n, api.type.ComponentType.BASE_NODE_CONFIG) end)
		if okn and nc then ncr[#ncr + 1] = n end
	end
	ssp.edgesToRemove = { plan.E }
	ssp.edgesToAdd = { e }
	ssp.edgeObjectsToAdd = eos
	if #removeIds > 0 then ssp.edgeObjectsToRemove = removeIds end
	-- (0.7.1, issue #127: the configurations put back on other nodes configured here replace theirs)
	if variant < 3 then ncr = C.cfgGuard(plan.nodeConfigs, ncr) end
	if #ncr > 0 then ssp.nodeConfigsToRemove = ncr end
	-- and the configurations the stop tool puts back on them (lane connections, crosswalks): without them the junctions of the
	-- replaced segment were left without, unlike the player's game, and a later build there differed (variant 3: without)
	if variant < 3 and #(plan.nodeConfigs or {}) > 0 then
		local okn, errn = pcall(function() ssp.nodeConfigsToAdd = C.nodeConfigs(plan.nodeConfigs) end)
		if not okn then log("NATIVE REPLAY " .. tostring(a.uid) .. " stop: node configurations not copied: " .. tostring(errn)) end
	end
	sp.streetProposal = ssp
	-- (diagnostic, MPFEVER_STOPALIGNPROBE=1: a stop on a bridge or in a tunnel, =all: every stop; once per replay, nothing built:
	-- which form of the replay shapes the ground, see G.stopAlignProbe. plan.probeOnly: H.bridgestopprobe, the proposal is only
	-- probed, never sent)
	local probeSw = os.getenv("MPFEVER_STOPALIGNPROBE")
	if (plan.probeOnly or (probeSw and probeSw ~= "0")) and not plan.alignProbed then
		plan.alignProbed = true
		if plan.probeOnly or probeSw == "all" or ((type(c.type) == "number") and c.type or 0) ~= 0 then
			local okq, errq = pcall(G.stopAlignProbe, a, plan, sp, function() return sContext(not plan.after and a or nil, plan.cleanup) end)
			if not okq then log("STOPALIGNPROBE " .. tostring(a.uid) .. " failed: " .. shortErr(errq)) end
		end
		if plan.probeOnly then return end
	end
	local free = G.toolCosts(a, plan) and cc.roadTemplate == c.roadTemplate
	local okf, cmd = pcall(function()
		-- (a stop on a bridge or in a tunnel shapes the ground here and not on the builder's game whatever this context says: the
		-- stop tool's flags (32) already ask for no terrain alignment, the engine still aligns the ground around the rebuilt bridge
		-- segment (77.517/117.783 against the builder's 0/0, 2026-10-25). The check of 0.5.1 that turned the alignment off here
		-- never fired and is gone; see G.replayNativeStop (the tool's own native proposal) and SIM.townStats (the resynchronisation
		-- asked for at once when the towns would drift))
		local ctx = sContext(not plan.after and a or nil, plan.cleanup)
		-- (there, a builder's build that left the towns alike is replayed as a script's build, which the towns ignore as they
		-- ignored the builder's: G.stopNoTown. Issue #85: signals on track bridges, "TOWN STATS DIFFER" and a reload each time)
		-- (0.7.16: on a street too when its proposal data showed that the towns would take other numbers from it here, plan.noTown,
		-- see below)
		local pi = not (a and (((type(c.type) == "number") and c.type or 0) ~= 0 or plan.noTown) and G.stopNoTown(a))
		local ign = not plan.after and G.toolIgnoresErrors(a)
		if free then return api.cmd.makeWorldBuildProposalCmd(sp, ctx, ign, pi, true) end
		return api.cmd.makeWorldBuildProposalCmd(sp, ctx, ign, pi)
	end)
		if okf and cmd then log("NATIVE REPLAY " .. tostring(a.uid) .. " stop context: tool flags " .. tostring(a.ctx)) end
	if not okf or not cmd then
		log("NATIVE REPLAY " .. tostring(a.uid) .. " stop: factory (variant " .. variant .. ") " .. shortErr(cmd))
		if free then plan.plainCosts = true; return replayStop(a, plan, variant) end
		if variant < 2 then return replayStop(a, plan, variant + 1) end
		return
	end
	-- (0.7.15, NOWAIT v3) The engine's verdict on this form, asked before it is sent (its proposal data, nothing built): a form it
	-- would refuse is not sent, the next one is made at once, as its refusal would have led to (without the tool's pricing, with
	-- the street cleanup, then the engine's conversion of the tool's build). Every form is chosen at the stop's step, the same
	-- on every game: a street stop no longer waits for the engine's answer to be tried again (the 3 refusals of 736 stops in the
	-- field logs were "Collision"/"Construction Not Possible", which the proposal data shows). An answer that still says no
	-- goes the way it went (the next try then comes late, logged). MPFEVER_STOPDRYRUN=0: every form sent, the stops wait, as in 0.7.14
	local dryRun = os.getenv("MPFEVER_STOPDRYRUN") ~= "0" and not plan.probeOnly
	if dryRun then
		local okV, crit, msgs, pd = pcall(G.stopDryVerdict, sp, sContext(not plan.after and a or nil, plan.cleanup))
		-- (0.7.16, issues #177-#180) A form the engine accepts may still shape the ground here otherwise than the stop tool did on the
		-- builder's game. On the map of #177-#180 (Mittellandkanal, a map from mod.io) the replay re-laid the town street and aligned
		-- its terrain here (0.416, 0.084, 0.195 against the builder's 0), 3 stops of 4: "TOWN STATS DIFFER", the host's game reloaded
		-- after each stop. Every form does it alike: John's six stops replayed on that map gave the same numbers by the engine's
		-- conversion of the tool's build as by the script form (autotest replayfile, MPFEVER_NATIVESTOP=all with MPFEVER_STOPPI=1);
		-- only the stop tool's own build aligns nothing. The proposal data shows it before anything is built (G.stopTownDiff):
		-- when the builder's build left the towns alike (G.stopNoTown: its numbers all 0) and this one would not, the stop is
		-- replayed as a script's build, which the towns ignore as they ignored the builder's, as the stops on bridges since 0.5.x.
		-- The ground under the street may then differ by these few cubic metres until the next reload; MPFever's checks do not
		-- compare the ground. Not for the stops placed again after a street build (plan.after). A builder whose own build moved
		-- some ground: as before (a difference reloads the games). MPFEVER_STOPNOTOWN=0: as in 0.7.15
		if okV and not crit and pd ~= nil and not plan.after and not plan.noTown and type(a.ts) == "table"
			and os.getenv("MPFEVER_STOPNOTOWN") ~= "0" and ((type(c.type) == "number") and c.type or 0) == 0 and G.stopNoTown(a) then
			local okD, diff, ents = pcall(G.stopTownDiff, a, pd)
			-- (0.7.17, #194: keviK's stop, 21:15:05, "tr 0.000/0.895": the replay took trees away on AMD's and Sascha's games, not on
			-- keviK's. Hidden from the towns, the games went on with other entities: the ids and the people drifted apart (#150)
			-- and nothing said so. Trees or rocks taken away on one game only are no longer hidden: the replay goes as before 0.7.16
			-- (the towns' numbers differ, a resync). MPFEVER_STOPNOTOWNTREES=0: hidden as in 0.7.16)
			if okD and diff and ents and os.getenv("MPFEVER_STOPNOTOWNTREES") ~= "0" then
				log("NATIVE REPLAY " .. tostring(a.uid) .. " stop: it would take trees or rocks away here and not on the builder's game (builder/here "
					.. tostring(diff) .. "): replayed as before, not hidden from the towns")
			elseif okD and diff then
				plan.noTown = true
				log("NATIVE REPLAY " .. tostring(a.uid) .. " stop: it would give the towns other numbers here than the builder's build (builder/here "
					.. tostring(diff) .. "), which left the towns alike: replayed as a script's build (the towns ignore it)")
				return replayStop(a, plan, variant)
			elseif not okD then
				log("NATIVE REPLAY " .. tostring(a.uid) .. " stop: its towns' numbers not read (" .. shortErr(diff) .. ")")
			end
		end
		if okV and crit then
			if free then
				plan.plainCosts = true
				log("NATIVE REPLAY " .. tostring(a.uid) .. " stop: the engine would refuse it (" .. tostring(msgs) .. "), priced like the tool's build: without the tool's pricing")
				return replayStop(a, plan, variant)
			end
			if not plan.cleanup then
				plan.cleanup = true
				log("NATIVE REPLAY " .. tostring(a.uid) .. " stop: the engine would refuse it (" .. tostring(msgs) .. "): with the street cleanup")
				return replayStop(a, plan, variant)
			end
			if type(a.ts) == "table" and not plan.nativeTried and type(plan.E) == "number" and os.getenv("MPFEVER_STOPNATIVERETRY") ~= "0" then
				plan.nativeTried = true
				log("NATIVE REPLAY " .. tostring(a.uid) .. " stop: the engine would refuse its script forms (" .. tostring(msgs) .. "): by the engine's conversion of the tool's build")
				local okN, errN = pcall(G.replayNativeStop, a, plan)
				if okN then return end
				log("NATIVE REPLAY " .. tostring(a.uid) .. " stop: the engine's conversion failed: " .. shortErr(errN) .. " (the last form sent)")
			end
		elseif not okV then
			-- ((0.9.7, #482 #483) The engine's check itself failed (an exception, not a refusal): the build would fail the same way in
			-- the simulation, where nothing catches it. Both times it happened in the reports (williamcolberg's stops of the Traditional
			-- Bus Stops mod, without their parameters), the host's game stopped right after ("!mil.fatInstances.empty()",
			-- CalcBoundingBox). Not sent: the stop is not reproduced here, said so, and the host's game is reloaded everywhere, as for a
			-- refused one. An error of MPFever's own script ("<file>.lua:<line>") is not the engine's: sent, as before.
			-- MPFEVER_STOPDRYFAIL=0: sent, as before)
			if os.getenv("MPFEVER_STOPDRYFAIL") ~= "0" and not tostring(crit):find("%.lua:%d+") then
				local why = "stop: the engine's check failed (" .. shortErr(crit) .. "), not sent: it would stop the game"
				log("NATIVE REPLAY " .. tostring(a.uid) .. " " .. why)
				if G.replayFailedFn then pcall(G.replayFailedFn, a, why) else pcall(send, "replay_failed", { uid = tostring(a.uid), why = why }) end
				return
			end
			log("NATIVE REPLAY " .. tostring(a.uid) .. " stop: the engine's verdict not read (" .. shortErr(crit) .. "): sent")
		end
	end
	local function stopCount()
		local n = 0
		pcall(function() for _ in pairs(api.engine.system.streetSystem.getEdgeObject2EdgeMap()) do n = n + 1 end end)
		return n
	end
	local before = stopCount()
	toSim("replaying", { tok = a.tsTok })
	-- (0.8: one command: the real sessions' 322 stop replays never needed another try, see G.gateSingle)
	-- (0.7.14, NOWAIT v2) Not any more: a street stop refused in its first form is tried again (without the tool's pricing, with
	-- the street cleanup, by the engine's conversion), and that next try must come at the stop's step. The field logs of
	-- 2026-11-02 to 11-08 (65 sessions): 3 of 736 such stops refused once, every one built by its next try, and r161's built at
	-- its 4th try; without waiting it would have come steps late, then a reload. The other replays (streets and tracks by the
	-- script forms: 1 recovery in about 2000; the engine's conversions of stops and signals: 1085 built, none tried again) keep
	-- going without waiting. MPFEVER_NOWAITSTOPS=1: a street stop without waiting too, as in 0.7.12
	-- (0.7.15, NOWAIT v3: with the engine's verdict asked first, above, a street stop goes without waiting again; MPFEVER_NOWAITSTOPS=0:
	-- it waits, as in 0.7.14)
	local nws = os.getenv("MPFEVER_NOWAITSTOPS")
	if nws == "1" or (dryRun and nws ~= "0") then pcall(G.gateSingle) end
	replaySend(cmd, function(res, success)
		local why = ""
		if not success then pcall(function() why = C.ser(C.marshal(res.resultProposalData.errorState.messages)) end) end
		log("NATIVE REPLAY " .. tostring(a.uid) .. " stop on segment " .. plan.E .. ": " .. (success and "BUILT" or ("refused " .. why)) .. (free and ", priced like the tool's build" or ""))
		-- (refused in that form: once more without it, which pays the quarter of the replaced segment, booked back as before)
		if not success and free then
			plan.plainCosts = true
			log("NATIVE REPLAY " .. tostring(a.uid) .. " stop: tried again without the tool's pricing")
			pcall(G.gateLate, "a refused stop, tried again")
			G.waits[#G.waits + 1] = { at = G.frames + 1, fn = function() replayStop(a, plan, variant) end }
			return
		end
		-- (built on the player's game: a refusal here means the games differ, the host reloads at once)
		-- (refused without the street cleanup, "Collision" in a test: tried once more with it, as before 0.3.21)
		if not success and not plan.cleanup then
			plan.cleanup = true
			log("NATIVE REPLAY " .. tostring(a.uid) .. " stop: tried again with the street cleanup")
			pcall(G.gateLate, "a refused stop, tried again")
			G.waits[#G.waits + 1] = { at = G.frames + 1, fn = function() replayStop(a, plan, variant) end }
			return
		end
		if not success then
			-- (0.7.7, #133 resync 3: a street stop refused "Botsing" on one game only, its builder's log alone in the report) what
			-- the engine found in the way, in the log and in the reason the host's report carries
			pcall(G.logRefusal, a, res)
			local inWay = ""
			pcall(function() inWay = G.collisionShort(res) end)
			local late = (type(a.at) == "number") and math.floor((gameTime() - a.at) / STEP) or nil
			-- built on its builder's game, refused here in every script form: once more by the engine's own conversion of the tool's
			-- build (exact, as for the stops on bridges and the signals) before the games are reloaded. MPFEVER_STOPNATIVERETRY=0:
			-- as before
			if type(a.ts) == "table" and not plan.nativeTried and type(plan.E) == "number" and os.getenv("MPFEVER_STOPNATIVERETRY") ~= "0" then
				plan.nativeTried = true
				log("NATIVE REPLAY " .. tostring(a.uid) .. " stop refused in its script forms (" .. why .. inWay .. (late and (", " .. late .. " step(s) after its time") or "")
					.. "): once more by the engine's conversion of the tool's build")
				pcall(G.gateLate, "a refused stop, tried by the engine's conversion")
				G.waits[#G.waits + 1] = { at = G.frames + 1, fn = function()
					local okN, errN = pcall(G.replayNativeStop, a, plan)
					if not okN then
						log("NATIVE REPLAY " .. tostring(a.uid) .. " stop: the engine's conversion failed: " .. shortErr(errN))
						pcall(send, "replay_failed", { uid = tostring(a.uid), why = ("stop refused " .. why .. inWay):sub(1, 200) })
					end
				end }
				return
			end
			pcall(send, "replay_failed", { uid = tostring(a.uid), why = ("stop refused " .. why .. inWay .. (late and late > 0 and (", " .. late .. " step(s) late") or "")):sub(1, 200) })
		end
		if success then
			G.waits[#G.waits + 1] = { at = G.frames + 10, fn = function()
				local after = stopCount()
				local expected = before + #plan.objs - #removeIds
				local owners = {}
				pcall(function()
					for _, sg in ipairs(R.allEdges()) do
						local c = api.engine.getComponent(sg, api.type.ComponentType.BASE_EDGE)
						if c and c.node0 == cc.node0 and c.node1 == cc.node1 then owners[#owners + 1] = sg .. ":" .. tostring(R.ownerOf(sg)) end
					end
				end)
			log("NATIVE REPLAY " .. tostring(a.uid) .. " stops on the map " .. before .. " -> " .. after .. ((after == expected) and "" or (" (EXPECTED " .. expected .. ")"))
				.. ", segment owner " .. tostring(owner) .. " (here " .. table.concat(owners, ",") .. ")")
			pcall(G.groundProbe, a.args and a.args[1], a.uid, "replay")
			end }
		end
	end)
end

-- A construction placed against a street (depot, station): the tool's proposal also splits the street for it. The
-- engine refuses it rebuilt as one SimpleProposal ("Construction impossible"; without the street part: "Collision"),
-- and the native proposal type refuses the removed segments we rebuild ("Unknown exception"). So it is replayed in two
-- steps, in the order the engine needs: the street part alone (the forms that rebuild roads), then the construction
-- alone on the street that is now cut.
-- why the engine refused a build: error state, colliding entities and what they are
local function logRefusal(a, res)
	pcall(function()
		local rpd = res.resultProposalData
		log("NATIVE REPLAY " .. tostring(a.uid) .. " refusal: errorState " .. C.ser(C.marshal(rpd.errorState)):sub(1, 400))
		pcall(function() log("NATIVE REPLAY " .. tostring(a.uid) .. " refusal: collisionInfo " .. C.ser(C.marshal(rpd.collisionInfo)):sub(1, 500)) end)
		pcall(function()
			local ent = rpd.collisionInfo.collisionEntities[1].entity
			local have = {}
			for _, name in ipairs({ "BASE_EDGE", "BASE_NODE", "CONSTRUCTION", "TOWN_BUILDING", "STATION", "MODEL_INSTANCE_LIST", "NAME", "PLAYER_OWNED",
				"VEHICLE_DEPOT", "SUBCONSTRUCTION", "EDGE_OBJECT", "INDUSTRY", "WAREHOUSE" }) do
				local okc, c = pcall(function() return api.engine.getComponent(ent, api.type.ComponentType[name]) end)
				if okc and c then have[#have + 1] = name end
			end
			log("NATIVE REPLAY " .. tostring(a.uid) .. " refusal: colliding entity " .. tostring(ent) .. " components {" .. table.concat(have, ",") .. "}")
			pcall(function()
				local be = api.engine.getComponent(ent, api.type.ComponentType.BASE_EDGE)
				if be then
					local function pos(n) local c = api.engine.getComponent(n, api.type.ComponentType.BASE_NODE) return c and string.format("(%.1f %.1f %.1f)", c.position.x, c.position.y, c.position.z) or "?" end
					log("NATIVE REPLAY " .. tostring(a.uid) .. " refusal: edge " .. ent .. " " .. be.node0 .. pos(be.node0) .. " -> " .. be.node1 .. pos(be.node1) .. " " .. tostring(be.roadTemplate))
				end
			end)
			local okt, tf = pcall(function() return api.engine.getComponent(ent, api.type.ComponentType.CONSTRUCTION) end)
			if okt and tf then log("NATIVE REPLAY " .. tostring(a.uid) .. " refusal: construction " .. tostring(tf.fileName)) end
		end)
		-- every colliding entity, once: what it is and where
		pcall(function()
			local seen, out = {}, {}
			for _, ce in ipairs(rpd.collisionInfo.collisionEntities) do
				local ent = ce.entity
				if not seen[ent] then
					seen[ent] = true
					local d = tostring(ent)
					pcall(function()
						local be = api.engine.getComponent(ent, api.type.ComponentType.BASE_EDGE)
						if be then
							local p = api.engine.getComponent(be.node0, api.type.ComponentType.BASE_NODE).position
							d = d .. " edge(" .. string.format("%.0f %.0f", p.x, p.y) .. ")" .. tostring(be.roadTemplate):match("[^/]*$")
						end
					end)
					pcall(function()
						local c = api.engine.getComponent(ent, api.type.ComponentType.CONSTRUCTION)
						if c then d = d .. " con " .. tostring(c.fileName):match("[^/]*$") .. string.format("(%.0f %.0f)", c.transf[13], c.transf[14]) end
					end)
					out[#out + 1] = d
				end
			end
			log("NATIVE REPLAY " .. tostring(a.uid) .. " refusal: " .. #out .. " colliding entities: " .. table.concat(out, " | "):sub(1, 1500))
		end)
	end)
end

-- a build this game could not reproduce: the host reloads its game for everybody at once (without waiting for the
-- next checkpoints to notice the difference)
-- (0.7.7) for replayStop, defined before it
G.logRefusal = logRefusal
-- (0.7.7) what the engine found in the way of a refused build, short: " [in the way: town building 123 (owner -1), vehicle 456]"
G.collisionShort = function(res)
	local out, seen = {}, {}
	local rpd = res and res.resultProposalData
	if not rpd then return "" end
	local function kind(e)
		for _, k in ipairs({ { "TOWN_BUILDING", "town building" }, { "TRANSPORT_VEHICLE", "vehicle" }, { "CONSTRUCTION", "construction" },
			{ "BASE_EDGE", "segment" }, { "BASE_NODE", "node" }, { "EDGE_OBJECT", "stop or signal" }, { "SIM_PERSON", "person" } }) do
			local ok, c = pcall(function() return api.engine.getComponent(e, api.type.ComponentType[k[1]]) end)
			if ok and c then return k[2] end
		end
		return "entity"
	end
	for _, list in ipairs({ "collisionEntities", "buildingEntities" }) do
		pcall(function()
			local l = rpd.collisionInfo[list]
			for i = 1, #l do
				local x = l[i]
				local e = x
				if type(x) ~= "number" then pcall(function() e = x.entity end) end
				if type(e) == "number" and not seen[e] and #out < 6 then
					seen[e] = true
					local who = ""
					pcall(function() local po = api.engine.getComponent(e, api.type.ComponentType.PLAYER_OWNED); if po then who = " (owner " .. tostring(po.player) .. ")" end end)
					out[#out + 1] = kind(e) .. " " .. e .. who
				end
			end
		end)
	end
	if #out == 0 then return "" end
	return " [in the way: " .. table.concat(out, ", ") .. "]"
end

local function replayFailed(a, why)
	-- (0.7.3: a copy shipped at the click, refused here: its builder's engine may have refused it too, see G.prePost and
	-- G.preCancelled, which decide)
	if a and a.pre and G.preUsed and G.preUsed[tostring(a.uid)] and G.preVerdict[tostring(a.uid)] ~= "same" then
		G.preUsed[tostring(a.uid)].refused = true
		log("PRESHIP " .. tostring(a.uid) .. ": refused here (" .. tostring(why):sub(1, 100) .. "): waiting for what its builder's engine did")
		return
	end
	-- (0.8.17, #400: with the action's time, the launcher waits for every game's clock to pass it, see FailWaitDone)
	local okA, at = pcall(function() return tonumber(a.at) end)
	pcall(send, "replay_failed", { uid = tostring(a.uid), why = tostring(why):sub(1, 120), at = okA and at or nil })
	-- (0.6.7, issue #113) a player's game that could not reproduce a build differs from the host's for sure: the next builds of
	-- the others are left out until the host's game reloads it (see G.brokenSkip)
	if C.ROLE ~= "host" and os.getenv("MPFEVER_FAILHOLD") ~= "0" and G.replayBroken == nil then
		G.replayBroken = { uid = tostring(a and a.uid), why = tostring(why):sub(1, 120), at = os.clock() }
	end
	-- (0.8.9, #305) the host's game that could not reproduce the edit of a construction (its stops or signals on its own tracks
	-- not replayed): the next edits of constructions by the same player are left out until the resynchronisation, see
	-- G.brokenSkip. MPFEVER_HOSTFAILHOLD=0: applied as before
	if C.ROLE == "host" and a and os.getenv("MPFEVER_HOSTFAILHOLD") ~= "0" and tostring(why):find("construction edge objects", 1, true) then
		G.hostBroken = { uid = tostring(a.uid), origin = a.origin, why = tostring(why):sub(1, 120), at = os.clock() }
	end
end
G.replayFailedFn = replayFailed

-- the verdict of a replayed action for the host: a refusal is counted; an action skipped because something it refers to
-- is missing here means the games already differ, so the host's game is reloaded at once (issue #12: the next action
-- of the same player crashed the game before the next state check)
function G.reportResult(r)
	-- (0.7.1: the answer to a mod's game script command shipped from this game, see G.installGsMods; (0.8.16, #369) a batch's:
	-- each of its commands its own answer)
	if r.fn == "mpfBatch" and type(r.itemIds) == "table" then
		for i, id in ipairs(r.itemIds) do pcall(G.gsAnswer, { tok = r.tok, id = id, success = type(r.itemOk) == "table" and r.itemOk[i] == true }) end
	else
		pcall(G.gsAnswer, r)
	end
	if r.success then return end
	-- (0.7.13, #148: a purchase's reason and figures too, in the launcher's log and the reports; none without them)
	send("act_refused", { uid = r.uid, fn = r.fn, err = r.err, why = r.why, price = r.price, balance = r.balance })
	if tostring(r.err or ""):find("^DESYNC") then replayFailed(r, r.err) end
end

-- the street segments a construction brings with it (the entrance of a depot or of a street station, the paths of a
-- rail station): they belong to the construction, whose own script makes them
local function isConstructionSegment(sg)
	local tpl = tostring(sg and sg.comp and sg.comp.roadTemplate or "")
	-- (street entrances, the tracks of rail stations (simple, simple_catenary), the runways and taxiways of airports, the
	-- tracks of rail depots)
	return tpl:find("/constructions/", 1, true) ~= nil or tpl:find("/track/simple/simple[%w_]*%.street_template") ~= nil
		or tpl:find("/street/airport/", 1, true) ~= nil or tpl:find("/rail_depot[%w_]*%.street_template") ~= nil
end

-- A station, depot, airport or port of a player (not a town building): its tracks may be of any type. A modular station
-- whose tracks were set to standard or high-speed track had none of the templates above, its edit was rebuilt by the
-- script forms and then in two steps, and the engine asserted and the game crashed (issues #65 and #67)
-- The road junctions of the street tool (roundabout, T, trumpet, cloverleaf, diamond... in street_construction/) too: their
-- streets were rebuilt by the script forms and refused by the engine ("Construction impossible"), a desync each (issue #72)
-- (0.8.17, #400: yoyo's light rail station of the mod Ultimate Light Rail, "mrnickert_ultimate_metro::/light_rail_station.con",
-- built with a new tram street to it: no "/stations/" in its file, so the script forms rebuilt it, the engine refused every one
-- ("Construction Not Possible", nothing in the way), the two-step replay built the street and refused the station, and the host's
-- game was reloaded (resynchronisation 5 and both desyncs of the session). A player's construction of a mod (its file names its
-- mod: "<id>::/...") and any construction whose file says it is a station are taken the same way: the tool's own proposal with the
-- engine's conversion. MPFEVER_CONMOD=0: by the base game's folders only, as before)
G.conModOn = os.getenv("MPFEVER_CONMOD") ~= "0"
local function isTransportConstruction(ce)
	local f = tostring(type(ce) == "table" and ce.fileName or "")
	if f:find("/stations/", 1, true) ~= nil or f:find("depot", 1, true) ~= nil or f:find("airport", 1, true) ~= nil
		or f:find("airfield", 1, true) ~= nil or f:find("harbor", 1, true) ~= nil
		or (f:find("/street_construction/", 1, true) ~= nil and os.getenv("MPFEVER_JUNCTIONCON") ~= "0") then return true end
	if not G.conModOn then return false end
	-- (a new construction only, not the edit of one standing: see hasConstructionSegments)
	if G.conNewOnly == false then return false end
	-- (a player's, not a town's: a town building's playerEntity is -1)
	local pe = ce.playerEntity
	local player = type(pe) == "table" or (type(pe) == "number" and pe >= 0)
	if not player then return false end
	local fl = f:lower()
	return fl:find("station", 1, true) ~= nil or fl:match("^[%w_%-]+::/") ~= nil
end

local function hasConstructionSegments(m)
	if type(m) ~= "table" or #(m.toAdd or {}) == 0 or type(m.proposal) ~= "table" then return false end
	for _, sg in ipairs(m.proposal.addedSegments or {}) do if isConstructionSegment(sg) then return true end end
	if #(m.proposal.addedSegments or {}) > 0 and os.getenv("MPFEVER_CONBYFILE") ~= "0" then
		-- ((0.8.17) a mod's construction by its file only when it is new: the edit of an existing one keeps its way of before,
		-- the general forms first, see isTransportConstruction)
		-- ((0.8.17, the review) new also when what it takes away is town buildings only, as a station put in a town does)
		G.conNewOnly = true
		for _, r in ipairs(m.toRemove or {}) do
			local f = type(r) == "table" and tostring(r.f or "") or ""
			if not f:find("/buildings/", 1, true) then G.conNewOnly = false; break end
		end
		for _, ce in ipairs(m.toAdd) do if isTransportConstruction(ce) then G.conNewOnly = nil; return true end end
		G.conNewOnly = nil
	end
	return false
end

-- an existing station (or depot...) rebuilt with other tracks or modules: the engine's removal of the old one with the
-- new one is only safe as the tool's own native proposal. The script forms and the two-step replay make proposals the
-- engine asserts on (a segment removed twice, then a missing component: the game crashed, issues #65 and #67): such a
-- build is reported as not reproduced, and the host's game is reloaded everywhere instead
local function editsConstruction(m)
	return type(m) == "table" and #(m.toRemove or {}) > 0 and hasConstructionSegments(m) and os.getenv("MPFEVER_EDITFORMS") ~= "1"
end

-- Whether a build takes away segments that are the own (frozen) tracks of a construction it replaces (m: translated to this
-- game's entities). A modular station edited until tracks went and no new one came (issue #90: no new segment, so not seen by
-- hasConstructionSegments nor editsConstruction) was rebuilt by the script forms, which the engine refused (a segment removed
-- twice, once as the old station's own), then in two steps: the street part took the station's tracks away, the construction
-- was then refused, the station kept tracks that no longer existed (assertion 'it != components.end()' on them), and the
-- resynchronisation's save crashed the host's game. Every later edit of that station failed the same way.
G.ownTracksRemoved = function(m)
	-- (a construction replaced, not only taken away: a station bulldozed has its own removal, see removalPlan)
	if type(m) ~= "table" or type(m.proposal) ~= "table" or #(m.toRemove or {}) == 0 or #(m.toAdd or {}) == 0
		or #(m.proposal.removedSegments or {}) == 0 then return false end
	local own, nOwn = {}, 0
	for _, c in ipairs(m.toRemove) do
		local id = type(c) == "table" and c.entity or c
		if type(id) == "number" and id >= 0 then
			pcall(function()
				local con = api.engine.getComponent(id, api.type.ComponentType.CONSTRUCTION)
				if con then for i = 1, #con.frozenEdges do own[con.frozenEdges[i]] = true; nOwn = nOwn + 1 end end
			end)
		end
	end
	-- (and, second, whether it takes them ALL away: the new construction keeps no own track, issue #97, see G.replayByReplace)
	local any, gone = false, 0
	for _, sg in ipairs(m.proposal.removedSegments) do
		if type(sg) == "table" and own[sg.entity] then any = true; gone = gone + 1; own[sg.entity] = nil end
	end
	return any, any and gone >= nOwn
end

local STREET_FORMS = {
	{ v = "minimal", raw = true, ctx = "terrainNoCleanup" }, { v = "minimal", raw = true, ctx = "terrain" },
	{ v = "minimal", raw = true, ctx = "plain" }, { v = "full", raw = true, ctx = "terrain" },
}

-- Construction against a street, rebuilt as the tool's own native proposal (see C.rebuildNativeWithConstruction): the
-- engine converts the construction for us (the converted proposal comes back with the result of a command that is
-- refused on purpose: the same construction twice at the same place collides with itself, nothing is built).
local replayTwoStep
-- (diagnostic, MPFEVER_DEPOTEXP=1) which part of a rebuilt native construction proposal the command factory refuses; factories only,
-- nothing is sent to the engine
local function depotExperiments(a, m, conv, rm, ctx)
	local out = {}
	local function try(name, build)
		log("DEPOTEXP " .. tostring(a.uid) .. " trying " .. name)
		C.errors = {}
		local okb, P = pcall(build)
		if not okb then out[#out + 1] = name .. "=build " .. shortErr(P) return end
		local ok, cmd = pcall(function() return api.cmd.makeWorldBuildProposalCmd(P, ctx, false, true) end)
		out[#out + 1] = name .. "=" .. ((ok and cmd) and "OK" or shortErr(cmd)) .. (#C.errors > 0 and (" [" .. table.concat(C.errors, ";"):sub(1, 120) .. "]") or "")
	end
	local st = m.proposal
	local function base(opts) return C.rebuildNativeWithConstruction(m, conv, rm, opts) end
	try("full", function() return base() end)
	out[#out + 1] = "frozen " .. tostring(C.frozenHow)
	try("keepFrozen", function() return base({ keepFrozen = true }) end)
	try("noConfigsNoMaps", function() return base({ noConfigs = true, noMaps = true }) end)
	try("streetOnly", function()
		local P = api.type.Proposal.new()
		local sp = P.proposal
		local nodes, edges = {}, {}
		for i, n in ipairs(st.addedNodes or {}) do nodes[i] = C.rebuild("NodeAndEntity", n, "n" .. i) end
		for i, sg in ipairs(st.addedSegments or {}) do edges[i] = C.rebuild("SegmentAndEntity", sg, "s" .. i) end
		for i, e in ipairs(edges) do local c = e.comp c.laneConfigs = C.rebuildLanes(st.addedSegments[i].comp.laneConfigs) e.comp = c end
		sp.addedNodes = nodes sp.addedSegments = edges P.proposal = sp
		return P
	end)
	-- the segment rebuilt with the minimal fields, with and without its owner
	for _, v in ipairs({ { "minimalSeg", false }, { "minimalSegNoOwner", true } }) do
		try(v[1], function()
			local P = api.type.Proposal.new()
			local l = {} l[1] = conv.toAdd[1] P.toAdd = l
			local sp = P.proposal
			local nodes, edges = {}, {}
			for i, n in ipairs(st.addedNodes or {}) do nodes[i] = C.rebuild("NodeAndEntity", n, "n" .. i) end
			for i, sg in ipairs(st.addedSegments or {}) do
				local e = C.minimalSegment(sg, v[2], false)
				local c = e.comp c.laneConfigs = C.rebuildLanes(sg.comp.laneConfigs) e.comp = c
				edges[i] = e
			end
			sp.addedNodes = nodes sp.addedSegments = edges P.proposal = sp
			return P
		end)
	end
	-- the existing junction as a new node at the same place (what a split does)
	try("junctionAsNewNode", function()
		local P = api.type.Proposal.new()
		local l = {} l[1] = conv.toAdd[1] P.toAdd = l
		local sp = P.proposal
		local nodes, edges = {}, {}
		for i, n in ipairs(st.addedNodes or {}) do nodes[i] = C.rebuild("NodeAndEntity", n, "n" .. i) end
		local extra = {}
		for i, sg in ipairs(st.addedSegments or {}) do
			local c = C.copy(sg)
			for _, k in ipairs({ "node0", "node1" }) do
				if type(c.comp[k]) == "number" and c.comp[k] >= 0 then
					local q = api.engine.getComponent(c.comp[k], api.type.ComponentType.BASE_NODE).position
					local ne = api.type.NodeAndEntity.new() ne.entity = -50 - #extra ne.comp.position = api.type.Vec3f.new(q.x, q.y, q.z)
					extra[#extra + 1] = ne
					c.comp[k] = ne.entity
				end
			end
			local e = C.rebuild("SegmentAndEntity", c, "s" .. i)
			local cc = e.comp cc.laneConfigs = C.rebuildLanes(sg.comp.laneConfigs) e.comp = cc
			edges[i] = e
		end
		for _, ne in ipairs(extra) do nodes[#nodes + 1] = ne end
		sp.addedNodes = nodes sp.addedSegments = edges P.proposal = sp
		return P
	end)
	-- the converted construction's own street part (what the engine generated for it)
	pcall(function()
		local cp = conv.proposal
		out[#out + 1] = "conv street: +nodes " .. #cp.addedNodes .. " +segments " .. #cp.addedSegments .. " frozen " .. C.ser(C.marshal(conv.toAdd[1].frozenNodes)) .. "/" .. C.ser(C.marshal(conv.toAdd[1].frozenEdges))
	end)
	log("DEPOTEXP " .. tostring(a.uid) .. ": " .. table.concat(out, " ; "))
end

-- The edit of a station that took its last own tracks away (issue #97: a modular street station, one module fewer, one
-- segment and two nodes gone, no segment added). The conversion below makes two copies of the new construction to be
-- refused: two constructions of one proposal are not checked against each other, only their segments are, and this one has
-- none - the conversion was BUILT, two stations on this game, then the host's game was reloaded for everybody. The engine's
-- own replacement of the station with the tool's parameters instead, built only if it takes away exactly what the tool took
-- away; else nothing is built and the host's game is reloaded. (MPFEVER_EDITREPLACE=0: the conversion, as before)
G.replayByReplace = function(a)
	local function no(why)
		log("NATIVE REPLAY " .. tostring(a.uid) .. " station edit by the engine's replacement: " .. why .. ": not built (desync)")
		replayFailed(a, "station edit not replayed")
		return true
	end
	local cArgs = C.copy(a.args)
	local miss = R.translateIn(cArgs, G.bind)
	if #miss > 0 then return no("unresolved " .. table.concat(miss, ",")) end
	local m = cArgs[1]
	if #(m.toAdd or {}) ~= 1 or #(m.toRemove or {}) ~= 1 then return no(#(m.toAdd or {}) .. " construction(s) added, " .. #(m.toRemove or {}) .. " removed") end
	local old = type(m.toRemove[1]) == "table" and m.toRemove[1].entity or m.toRemove[1]
	local oc = type(old) == "number" and api.engine.getComponent(old, api.type.ComponentType.CONSTRUCTION) or nil
	if not oc or tostring(oc.fileName) ~= tostring(m.toAdd[1].fileName) then return no("not the same construction") end
	local params = C.plain(m.toAdd[1].params or {})
	local okp, P = pcall(function() return api.engine.util.proposal.createProposalReplaceConstruction(old, params) end)
	if not okp or not P then return no("no proposal (" .. shortErr(P) .. ")") end
	-- (what it takes away and adds, against the tool's build: the same entities taken away, as many added)
	local function ids(list)
		local t = {}
		-- (the tool's side: plain tables after the translation; the engine's: its own objects, userdata, read by their field)
		pcall(function()
			for i = 1, #list do
				local x = list[i]
				local id = x
				if type(x) ~= "number" then id = x.entity end
				t[#t + 1] = tonumber(id) or -1
			end
		end)
		table.sort(t)
		for i, v in ipairs(t) do t[i] = tostring(v) end
		return table.concat(t, ",")
	end
	local tp, ep = m.proposal or {}, nil
	pcall(function() ep = P.proposal end)
	if not ep then return no("no street part") end
	local cmp = {
		{ "removed segments", ids(tp.removedSegments or {}), ids(ep.removedSegments) },
		{ "removed nodes", ids(tp.removedNodes or {}), ids(ep.removedNodes) },
		{ "added segments", tostring(#(tp.addedSegments or {})), tostring(#ep.addedSegments) },
		{ "added nodes", tostring(#(tp.addedNodes or {})), tostring(#ep.addedNodes) },
		{ "constructions", "1", tostring(#P.toAdd) },
	}
	local diff = {}
	for _, c in ipairs(cmp) do if c[2] ~= c[3] then diff[#diff + 1] = c[1] .. " tool {" .. c[2] .. "} engine {" .. c[3] .. "}" end end
	if #diff > 0 then return no(table.concat(diff, "; ")) end
	local ctx = api.type.Context.new()
	ctx.checkTerrainAlignment = true
	ctx.cleanupStreetGraph = false
	ctx.gatherBuildings = true
	ctx.gatherFields = true
	ctx.player = api.engine.util.getPlayer()
	G.refundInto(ctx)
	local okk, cmd = pcall(function() return api.cmd.makeWorldBuildProposalCmd(P, ctx, false, true) end)
	if not okk or not cmd then return no("command " .. shortErr(cmd)) end
	log("NATIVE REPLAY " .. tostring(a.uid) .. " station edit by the engine's replacement: takes away {" .. cmp[1][3] .. "} as the tool did")
	toSim("replaying", { tok = a.tsTok })
	replaySend(cmd, function(res, success)
		if not success then
			local why = ""
			pcall(function() why = C.ser(C.marshal(res.resultProposalData.errorState.messages)) end)
			log("NATIVE REPLAY " .. tostring(a.uid) .. " station edit by the engine's replacement: refused " .. why .. " (desync)")
			logRefusal(a, res)
			replayFailed(a, "station edit refused " .. why)
			return
		end
		log("NATIVE REPLAY " .. tostring(a.uid) .. " station edit by the engine's replacement BUILT")
		pcall(function()
			local st = res.proposal.proposal
			log("NATIVE REPLAY " .. tostring(a.uid) .. " engine applied: +nodes " .. #st.addedNodes .. " -nodes " .. #st.removedNodes .. " +segments " .. #st.addedSegments .. " -segments " .. #st.removedSegments .. " +constructions " .. #res.proposal.toAdd)
		end)
	end)
	return true
end

-- (0.6.4, issue #109) Whether the edge objects a construction's build adds are the stops of the street it cuts: a tram depot put
-- on a street with stops, the tool takes them away and re-creates them on the new pieces of that street. All of them on new
-- segments of the build that are not the construction's own (an airport's signs are on its runways: not these), each with its
-- model and its segment's geometry, as G.eoDryRun needs. MPFEVER_CONSTOPS=0: never (the host's game reloaded, as before)
-- (0.8.14) Also the signals and stops on the construction's own TRACKS (G.conTrackObjOk): a rail depot laid over a signalled track,
-- a modular station's edit with signals on its tracks. The engine's conversion of the construction has none of them, and they
-- were never replayed: "construction edge objects (airport signs)", a resynchronisation each (#364, #374, #380: 5 builds on
-- 2026-11-15, From-Hellscream's modular_station.con, Holzi's rail_depot.con), and the host's game, left without the signal,
-- crashed on the builder's next signal on that track before the resynchronisation ('it != components.end()',
-- GetComponentDataIndex, #364 and #381). An airport's signs on its runways stay out: the engine's conversion makes them itself.
G.conTrackObjOk = function(sg)
	if os.getenv("MPFEVER_CONEDGEOBJ") == "0" then return false end
	if type(sg) ~= "table" or sg.type ~= 1 then return false end
	local tpl = tostring(sg.comp and sg.comp.roadTemplate or "")
	return tpl:find("/street/airport/", 1, true) == nil and tpl:find("airfield", 1, true) == nil
end
G.conStopsOk = function(m)
	if os.getenv("MPFEVER_CONSTOPS") == "0" then return false end
	local st = type(m) == "table" and m.proposal
	if type(st) ~= "table" or #(st.edgeObjectsToAdd or {}) == 0 then return false end
	local seg = {}
	for _, sg in ipairs(st.addedSegments or {}) do
		if type(sg) == "table" and type(sg.entity) == "number" and sg.entity < 0 then seg[sg.entity] = sg end
	end
	for _, o in ipairs(st.edgeObjectsToAdd) do
		local sg = type(o) == "table" and type(o.model) == "string" and seg[o.segmentEntity] or nil
		local c = sg and sg.comp
		if type(c) ~= "table" or (isConstructionSegment(sg) and not G.conTrackObjOk(sg)) or type(c.position0) ~= "table" or type(c.position1) ~= "table"
			or type(c.tangent0) ~= "table" or type(c.tangent1) ~= "table" then return false end
	end
	return true
end

local function replayNativeConstruction(a)
	local m0 = a.args[1]
	if not hasConstructionSegments(m0) and not a.industryEdit and not a.ownTracks then return false end
	-- (0.5.14, issue #97: a station edit that takes ALL its own tracks away; one that keeps some, issue #90, the conversion below)
	if a.ownTracks and a.ownTracksAll and not hasConstructionSegments(m0) and os.getenv("MPFEVER_EDITREPLACE") ~= "0" then return G.replayByReplace(a) end
	if G.lagMark then G.lagMark("construction") end
	local cArgs = C.copy(a.args)
	local miss = R.translateIn(cArgs, G.bind)
	if G.lagMark then G.lagMark("copied+translated again") end
	if #miss > 0 then log("NATIVE REPLAY " .. tostring(a.uid) .. " native construction: unresolved " .. table.concat(miss, ",")) return false end
	local m = cArgs[1]
	-- (0.6.10: an edit of another company's construction, for that company, see G.conOwner)
	pcall(G.conOwner, a, m, { player = api.engine.util.getPlayer() })
	if G.lagMark then G.lagMark("owner") end
	-- the engine's conversion of the construction (twice: guaranteed collision, so that nothing is built)
	-- (0.8.6, #279: a new industry with fields keeps the fields its builder's tool chose, the engine's autofill off, see
	-- C.newFieldIndustry; MPFEVER_FIELDSKEEP=0: autofilled again, as before)
	local keepFields = os.getenv("MPFEVER_FIELDSKEEP") ~= "0" and not a.industryEdit
	C.keptFields = 0
	local spCon = C.rebuildProposal(m, { noStreet = true, seed = 7919, keepFields = keepFields })
	if (C.keptFields or 0) > 0 then log("NATIVE REPLAY " .. tostring(a.uid) .. " native construction: a new industry with fields keeps the tool's fields (autofill off, #279)") end
	if G.lagMark then G.lagMark("rebuilt") end
	local cons = {}
	do
		local one = spCon.constructionsToAdd
		-- (every construction of the build, in the tool's order: a junction and the farm it cuts, see
		-- C.rebuildNativeWithConstruction; then the first one again, the collision)
		local nc = os.getenv("MPFEVER_ALLCONS") ~= "0" and #one or 1
		for i = 1, nc do cons[i] = one[i] end
		local two = C.rebuildProposal(m, { noStreet = true, seed = 7919, keepFields = keepFields }).constructionsToAdd
		cons[nc + 1] = two[1]
		spCon.constructionsToAdd = cons
	end
	local ctx = api.type.Context.new()
	ctx.checkTerrainAlignment = false
	ctx.cleanupStreetGraph = false
	ctx.gatherBuildings = true
	ctx.gatherFields = os.getenv("MPFEVER_CONVFIELDS") ~= "0"
	ctx.player = api.engine.util.getPlayer()
	pcall(G.conOwner, a, m, ctx)
	G.refundInto(ctx)
	if G.lagMark then G.lagMark("context") end
	local okc, dry = pcall(function() return api.cmd.makeWorldBuildProposalCmd(spCon, ctx, false, true) end)
	if G.lagMark then G.lagMark("conversion made") end
	if not okc or not dry then log("NATIVE REPLAY " .. tostring(a.uid) .. " native construction: conversion command " .. shortErr(dry)) return false end
	toSim("replaying", { tok = a.tsTok })
	-- (0.7.7, lag research F5: the map's counts, for the "edges here" line once it is built, read right after the conversion is
	-- handed to the engine and not before: they walk the whole street map (20 to 60 ms on a big one) while this game stands at
	-- the build's step, and the conversion is refused on purpose, nothing changes until the build. MPFEVER_COUNTSAFTER=0: before)
	local edgesBefore, objsBefore = nil, 0
	local function countNow()
		edgesBefore = #R.allEdges()
		objsBefore = 0
		pcall(function() for _ in pairs(api.engine.system.streetSystem.getEdgeObject2EdgeMap()) do objsBefore = objsBefore + 1 end end)
	end
	local countsAfter = os.getenv("MPFEVER_COUNTSAFTER") ~= "0"
	if not countsAfter then countNow() end
	G.gateDryNext = true; replaySend(dry, function(res, success)
		if edgesBefore == nil then countNow() end
		if success then
			log("NATIVE REPLAY " .. tostring(a.uid) .. " native construction: the conversion command was built instead of refused (desync)")
			replayFailed(a, "conversion built")
			return
		end
		local conv = res.proposal
		-- ((0.8.16) the dry run's result, its proposal and its edge object list kept referenced until the next replay: the
		-- edge objects below are the engine's own objects inside that list, and once Lua collected the list (it was only a
		-- temporary) the command made with them failed now and then, "Unknown exception" (chain h7ec: same build, same step,
		-- refused once, built twice), and the host's game was reloaded. MPFEVER_CONVKEEP=0: not kept, as before)
		if os.getenv("MPFEVER_CONVKEEP") ~= "0" then
			G.convKeep = { res = res, conv = conv }
			pcall(function() G.convKeep.p = conv.proposal end)
			pcall(function() G.convKeep.eo = conv.proposal.edgeObjectsToAdd end)
			pcall(function() G.convKeep.ta = conv.toAdd end)
		end
		-- the construction's edge objects (an airport's signs) as the engine converts them: a script cannot write a native
		-- edge object's model ("no writable member 'model'", issue #50). The conversion has them once per converted copy
		-- of the construction (C.nativeEdgeObjects matches them by model, place and side)
		local eoNative = nil
		if #(m.proposal.edgeObjectsToAdd or {}) > 0 and os.getenv("MPFEVER_CONEO") ~= "0" then
			pcall(function()
				local eo = conv.proposal.edgeObjectsToAdd
				eoNative = {}
				for i = 1, #eo do eoNative[i] = eo[i] end
			end)
			log("NATIVE REPLAY " .. tostring(a.uid) .. " native construction: the engine's conversion has " .. tostring(eoNative and #eoNative or "no")
				.. " edge object(s), the tool's build " .. #m.proposal.edgeObjectsToAdd)
		end
		pcall(function()
			local function keys(p)
				local t = {}
				pcall(function() for k in pairs(p.modules) do t[#t + 1] = tostring(k) end end)
				table.sort(t)
				return table.concat(t, ",")
			end
			local cp = conv.toAdd[1].params
			log("NATIVE REPLAY " .. tostring(a.uid) .. " native construction: modules tool {" .. keys(m.toAdd[1].params) .. "} converted {" .. keys(cp) .. "} seed " .. tostring(m.toAdd[1].params.seed) .. "/" .. tostring(cp.seed))
		end)
		local okn, nconv = pcall(function() return #conv.toAdd end)
		if not okn or nconv < 1 then log("NATIVE REPLAY " .. tostring(a.uid) .. " native construction: no converted construction in the result (" .. tostring(nconv) .. ")") replayFailed(a, "no converted construction") return end
		-- the removed segments as the engine's own removal proposal makes them
		local rmIds = {}
		for _, sg in ipairs(m.proposal.removedSegments or {}) do if type(sg.entity) == "number" then rmIds[#rmIds + 1] = sg.entity end end
		local okr, rm = pcall(function() return api.engine.util.proposal.makeSegmentsRemoveProposal(rmIds) end)
		if not okr then log("NATIVE REPLAY " .. tostring(a.uid) .. " native construction: removal proposal " .. shortErr(rm)) rm = nil end
		-- the engine's removal must be the tool's removal (same number of segments and nodes), else nothing is built
		local function ids(list, field)
			local t = {}
			pcall(function() for i = 1, #list do t[#t + 1] = tostring(field and list[i][field] or list[i]) end end)
			return table.concat(t, ",")
		end
		local capNodes = {}
		for _, nd in ipairs(m.proposal.removedNodes or {}) do capNodes[#capNodes + 1] = tostring(nd.entity) end
		local engSeg, engNodes = "?", "?"
		local nSeg, nNodes = -1, -1
		pcall(function() nSeg = #rm.proposal.removedSegments engSeg = ids(rm.proposal.removedSegments, "entity") end)
		pcall(function() nNodes = #rm.proposal.removedNodes engNodes = ids(rm.proposal.removedNodes, "entity") end)
		log("NATIVE REPLAY " .. tostring(a.uid) .. " native construction: removal segments tool {" .. table.concat((function() local t = {} for i, v in ipairs(rmIds) do t[i] = tostring(v) end return t end)(), ",") .. "} engine {" .. engSeg .. "}; nodes tool {" .. table.concat(capNodes, ",") .. "} engine {" .. engNodes .. "}")
		-- (same segments, other nodes: the engine also removes the free end of a dead-end street the tool kept, because the
		-- construction's entrance joins it there; the tool's removed nodes are then written instead of the engine's)
		local toolNodes = nSeg == #rmIds and nNodes ~= #capNodes and nNodes >= 0
		if nSeg ~= #rmIds or nNodes < 0 then
			log("NATIVE REPLAY " .. tostring(a.uid) .. " native construction: the engine's removal differs from the tool's (desync)")
			replayFailed(a, "removal differs")
			return
		end
		if toolNodes then log("NATIVE REPLAY " .. tostring(a.uid) .. " native construction: the tool's removed nodes are kept (the engine's removal has other nodes)") end
		-- (0.6.4, issue #109: the stops of the street the construction cuts, which the tool re-creates on the new pieces of that
		-- street, are not in the engine's conversion of the construction: they are taken from a dry run as for a street build,
		-- G.eoDryRun, and go in the same proposal; before, the construction was built without them and the host's game reloaded)
		local eoRank, eoRes = false, nil
		local function finish()
			-- the construction's edge objects (an airport's signs on its own runways and taxiways, issue #50) go in the same
			-- proposal, as the tool's; if this game cannot make it so, the replay goes without them and the host's game is
			-- reloaded once built (they are never placed afterwards: issue #49)
			local nEO = #(m.proposal.edgeObjectsToAdd or {})
			local withObjects = nEO > 0 and type(eoNative) == "table" and #eoNative >= nEO
			local ctx2 = api.type.Context.new()
			ctx2.checkTerrainAlignment = true
			ctx2.cleanupStreetGraph = false
			-- (0.6: a computer company's garage keeps the town buildings in its way, the build then fails on every game instead of
			-- taking them down: a.keepBuildings, set by mpfever_ai.lua, MPFEVER_AIKEEPBUILDINGS=0 there: not set, as before)
			ctx2.gatherBuildings = a.keepBuildings ~= true
			ctx2.gatherFields = true
			ctx2.player = api.engine.util.getPlayer()
			pcall(G.conOwner, a, m, ctx2)
			G.refundInto(ctx2)
			if a.keepBuildings == true then log("NATIVE REPLAY " .. tostring(a.uid) .. " native construction: the town buildings in its way are kept (a computer company's build)") end
			local okk, cmd = false, nil
			-- (0.8.16, tests only: MPFEVER_GCSTRESS=1 makes garbage enough for Lua to collect before the command, see G.convKeep)
			if os.getenv("MPFEVER_GCSTRESS") == "1" then
				local junk = nil
				for i = 1, 3000000 do junk = { i, junk ~= nil } end
				log("NATIVE REPLAY " .. tostring(a.uid) .. " native construction: garbage made before the command (MPFEVER_GCSTRESS)")
			end
			if withObjects then
				C.errors = {}
				local okw, PW = pcall(C.rebuildNativeWithConstruction, m, conv, rm, { toolNodes = toolNodes, withObjects = eoNative,
					eoByRank = eoRank or nil, eoMaps = eoRank and os.getenv("MPFEVER_EOMAPS") ~= "0" or nil })
				if okw and PW then okk, cmd = pcall(function() return api.cmd.makeWorldBuildProposalCmd(PW, ctx2, false, true) end) end
				if okk and cmd then
					log("NATIVE REPLAY " .. tostring(a.uid) .. " native construction: with its " .. nEO .. " edge object(s)")
				else
					log("NATIVE REPLAY " .. tostring(a.uid) .. " native construction: not made with its " .. nEO .. " edge object(s) ("
						.. (okw and shortErr(cmd) or tostring(PW):gsub("^.*%.lua" .. string.char(34) .. "%]:%d+: ", ""):sub(1, 700)) .. "): without them, then resynchronisation")
					okk, cmd, withObjects = false, nil, false
				end
			end
			local okp, P = true, nil
			if not cmd then
				C.errors = {}
				okp, P = pcall(C.rebuildNativeWithConstruction, m, conv, rm, { toolNodes = toolNodes })
			end
			if not cmd and (not okp or not P) then log("NATIVE REPLAY " .. tostring(a.uid) .. " native construction: not rebuilt (" .. shortErr(P) .. ")") replayFailed(a, "native rebuild") return end
			do
				local notes = {}
				for _, e in ipairs(C.errors) do if not tostring(e):find("no writable member 'params'", 1, true) then notes[#notes + 1] = e end end
				if #notes > 0 then log("NATIVE REPLAY " .. tostring(a.uid) .. " native construction: rebuild notes " .. table.concat(notes, "; ")) end
				log("NATIVE REPLAY " .. tostring(a.uid) .. " native construction: frozen nodes of the first construction " .. tostring(C.frozenHow))
				if C.replacedCons then log("NATIVE REPLAY " .. tostring(a.uid) .. " native construction: replaced as the engine replaces them: " .. C.replacedCons) end
			end
			if not cmd then okk, cmd = pcall(function() return api.cmd.makeWorldBuildProposalCmd(P, ctx2, false, true) end) end
			if (not okk or not cmd) and os.getenv("MPFEVER_DEPOTEXP") then
				local oke, erre = pcall(depotExperiments, a, m, conv, rm, ctx2)
				if not oke then log("DEPOTEXP failed: " .. tostring(erre)) end
			end
			if not okk or not cmd then
				log("NATIVE REPLAY " .. tostring(a.uid) .. " native construction: command " .. shortErr(cmd))
				-- the engine's own node configurations and id maps are recomputed when the proposal does not carry them
				for vi, variant in ipairs({ { noConfigs = true }, { noConfigs = true, noMaps = true } }) do
					if okk and cmd then break end
					C.errors = {}
					variant.toolNodes = toolNodes
					local okp2, P2 = pcall(C.rebuildNativeWithConstruction, m, conv, rm, variant)
					if okp2 and P2 then
						okk, cmd = pcall(function() return api.cmd.makeWorldBuildProposalCmd(P2, ctx2, false, true) end)
						log("NATIVE REPLAY " .. tostring(a.uid) .. " native construction: second try " .. vi .. " (" .. (variant.noMaps and "without node configurations and id maps" or "without node configurations") .. "): " .. ((okk and cmd) and "command made" or shortErr(cmd)))
					end
				end
			end
			if not okk or not cmd then
				-- (0.6: a computer company's garage that keeps the town buildings, a.keepBuildings: not the two-step replay, which gathers
				-- the buildings in its way; the host's game is reloaded instead, as when this replay returns false, see replayAction)
				if a.keepBuildings == true then
					log("NATIVE REPLAY " .. tostring(a.uid) .. " native construction: a computer company's build, no two-step replay (it takes buildings down)")
					replayFailed(a, "computer company's build not replayed")
					return
				end
				-- (the street part and the construction in two steps, see replayTwoStep)
				log("NATIVE REPLAY " .. tostring(a.uid) .. " native construction: trying the two-step replay")
				if not replayTwoStep(a) then replayFailed(a, "native command") end
				return
			end
			toSim("replaying", { tok = a.tsTok })
			-- (0.8: the construction's last command, its conversions went before, see G.gateSingle; a refused one reloads)
			pcall(G.gateSingle)
			replaySend(cmd, function(res2, success2)
				if not success2 then
					local why = ""
					pcall(function() why = C.ser(C.marshal(res2.resultProposalData.errorState.messages)) end)
					log("NATIVE REPLAY " .. tostring(a.uid) .. " native construction: refused " .. why .. " (desync)")
					logRefusal(a, res2)
					replayFailed(a, "native construction refused " .. why)
					return
				end
				log("NATIVE REPLAY " .. tostring(a.uid) .. " native construction BUILT"); pcall(G.groundProbe, a.args and a.args[1], a.uid, "replay")  -- ((0.8.11) the ground, see G.groundProbe)
				-- the edge objects of the tool's build (an airport's or an airfield's signs on its runways and taxiways) are not
				-- made by the engine's conversion. 0.3.13 placed them afterwards as stops are, by rebuilding each segment: those
				-- segments are the construction's own (frozen) edges, the construction kept the removed ones, and the game crashed
				-- as soon as the construction was selected or demolished (assertion 'it != components.end()', BaseEdge; issue
				-- #49). Never rebuilt now: they go in the replay's proposal (checked below), else the host's game is reloaded for
				-- everybody at once (the airport as the host has it).
				if nEO > 0 and not withObjects then
					log("NATIVE REPLAY " .. tostring(a.uid) .. " native construction: " .. nEO
						.. " edge object(s) of the build not replayed (signals or stops on the construction's own tracks, an airport's signs): resynchronisation")
					replayFailed(a, "construction edge objects (on its own tracks or runways)")
				end
				pcall(function()
					local st = res2.proposal.proposal
					log("NATIVE REPLAY " .. tostring(a.uid) .. " engine applied: +nodes " .. #st.addedNodes .. " -nodes " .. #st.removedNodes .. " +segments " .. #st.addedSegments .. " -segments " .. #st.removedSegments .. " +constructions " .. #res2.proposal.toAdd)
				end)
				local expected = #(m.proposal.addedSegments or {}) - #(m.proposal.removedSegments or {})
				-- (an airport's signs are edge objects of the tool's build: are they here too?)
				local objExpected = #(m.proposal.edgeObjectsToAdd or {}) - #(m.proposal.edgeObjectsToRemove or {})
				local since = G.frames
				G.waits[#G.waits + 1] = { at = G.frames + 10 + 30 * #(a.stopsAfter or {}) + 30, fn = function()
					local got = #R.allEdges() - edgesBefore
					local objs = 0
					pcall(function() for _ in pairs(api.engine.system.streetSystem.getEdgeObject2EdgeMap()) do objs = objs + 1 end end)
					-- (0.8.17: the stops it placed again after it went to the engine too: counted with it, as before)
					local alone = G.countSince(since + 10 + 30 * #(a.stopsAfter or {}))
					log("NATIVE REPLAY " .. tostring(a.uid) .. " edges here " .. got .. ", originator " .. expected .. G.countLine(a.uid, got, expected, since + 10 + 30 * #(a.stopsAfter or {}))
						.. (objExpected ~= 0 and (", edge objects here " .. (objs - objsBefore) .. ", originator " .. objExpected
							.. (objs - objsBefore == objExpected and "" or (alone and " EDGE OBJECT COUNT DIFFERS" or " (not compared: another build since)"))) or ""))
					-- ((0.8.17, the review) the reload asked as before even when another build went meanwhile: it also guards the host
					-- against the crash of #305/#364 (G.hostBroken); only the log line says the count was not alone)
					if withObjects and objs - objsBefore ~= objExpected then replayFailed(a, "construction edge objects differ") end
				end }
			end)
		end
		local nTool = #(m.proposal.edgeObjectsToAdd or {})
		if nTool > 0 and (type(eoNative) ~= "table" or #eoNative < nTool) and G.conStopsOk(m) then
			local okd, dry2, n = pcall(G.eoDryRun, m)
			if not okd or not dry2 then
				log("NATIVE REPLAY " .. tostring(a.uid) .. " native construction: the dry run of its " .. nTool .. " stop(s) not made (" .. shortErr(dry2) .. ")")
				return finish()
			end
			log("NATIVE REPLAY " .. tostring(a.uid) .. " native construction: " .. n .. " stop(s) of the street it cuts: their conversion by the engine (dry run)")
			G.gateDryNext = true; replaySend(dry2, function(res3, success3)
				if success3 then
					log("NATIVE REPLAY " .. tostring(a.uid) .. " native construction: the dry run of its stops was built instead of refused (desync)")
					replayFailed(a, "edge object dry run built")
					return
				end
				local eo = {}
				pcall(function() local l = res3.proposal.proposal.edgeObjectsToAdd; for i = 1, #l do eo[i] = l[i] end end)
				log("NATIVE REPLAY " .. tostring(a.uid) .. " native construction: the engine's conversion of its stops has " .. #eo .. ", the tool's build " .. n .. " (dry run: twice)")
				if #eo == 2 * n then
					local first = {}
					for i = 1, n do first[i] = eo[i] end
					-- (the converted objects live in that result: kept until the build is made)
					eoNative, eoRank, eoRes = first, true, res3
				end
				finish()
			end)
			return
		end
		finish()
	end)
	if countsAfter and edgesBefore == nil then countNow() end
	return true
end

-- A street build that cuts a segment carrying stops or signals: the native proposal moves them to the new segments (a script
-- proposal strands them). Rebuilt as for a construction against a street, without the construction: the removed segments and
-- nodes as the engine's own removal proposal makes them, the tool's node configurations and id maps (C.rebuildNativeWithConstruction).
-- The stops and signals the tool removed and placed again on the build's new segments (a.stopsAfter, see the stop branch
-- of replayNative): once the street build is applied, one stop build per new segment, found here by the positions of its
-- ends. Used after the script forms and after the native street proposal (issue #28).
G.placeStopsAfter = function(a)
	if not (a.stopsAfter and #a.stopsAfter > 0) then return end
	pcall(G.gateGroup, "stops placed again after the street")
	local groups = a.stopsAfter
	a.stopsAfter = nil
	-- The builder's game has all of them at once, in the build's step. Placed one every 30 frames while the game ran, they came
	-- over a dozen steps here: a track build with 14 signals placed again was checked half done, twice, and the games reloaded
	-- (the trains also met the signals at other times). The game is now held at the build's time until the last one is applied
	-- (G.stopsAfterBusy: nativeHoldAt, runNativeReplays), and each one goes as soon as the one before it is answered (at most
	-- 10 s each). MPFEVER_STOPSAFTEROLD=1: as before.
	local old = os.getenv("MPFEVER_STOPSAFTEROLD") == "1"
	local place, nextPlace
	local function near(p, q)
		return type(p) == "table" and type(q) == "table" and type(q.x) == "number"
			and math.abs(p.x - q.x) < 0.5 and math.abs(p.y - q.y) < 0.5 and math.abs(p.z - q.z) < 0.5
	end
	local function quiet() return (G.replayOut or 0) == 0 and G.frames >= (G.replayQuiet or 0) end
	nextPlace = function(k, since)
		if not groups[k] then
			if quiet() or G.frames - since > 600 then G.stopsAfterBusy = nil; return end
		elseif quiet() or G.frames - since > 600 then
			return place(k)
		end
		G.waits[#G.waits + 1] = { at = G.frames + 1, fn = function() nextPlace(k, since) end }
	end
	place = function(k)
		local g = groups[k]
		if not g then G.stopsAfterBusy = nil; return end
		local c = g.seg.comp or {}
		-- The new segment is found by its own ends (BASE_EDGE position0/1) first: the builder's segment ends, which the street
		-- build's replay copies exactly (C.minimalSegment). Its nodes' positions may lie further from them than the 0.5 m
		-- allowed (0.53 m in y on the street of stop 177, 2026-10-24): the stops were then given up ("stops' segment not
		-- found") and everybody reloaded. The nodes' positions are tried next, as before. MPFEVER_AFTERENDS=0: the nodes'
		-- positions only, as before
		local function search(own)
			for _, e in ipairs(R.allEdges()) do
				local be = api.engine.getComponent(e, api.type.ComponentType.BASE_EDGE)
				if be then
					local a0, a1 = nil, nil
					if own then
						local okE, e0, e1 = pcall(function()
							return { x = be.position0.x, y = be.position0.y, z = be.position0.z }, { x = be.position1.x, y = be.position1.y, z = be.position1.z }
						end)
						if okE then a0, a1 = e0, e1 end
					else
						a0, a1 = sNodePos(be.node0), sNodePos(be.node1)
					end
					if near(a0, c.position0) and near(a1, c.position1) then return e, false end
					if near(a0, c.position1) and near(a1, c.position0) then return e, true end
				end
			end
			return nil, false
		end
		local found, reversed = nil, false
		local byEnds = os.getenv("MPFEVER_AFTERENDS") ~= "0"
		if byEnds then found, reversed = search(true) end
		if not found then
			found, reversed = search(false)
			if found and byEnds then log("NATIVE REPLAY " .. tostring(a.uid) .. " stops: segment " .. found .. " found by its nodes' positions, not by its own ends") end
		end
		if not found then
			G.stopsAfterBusy = nil
			log("NATIVE REPLAY " .. tostring(a.uid) .. " stops: their new segment is not here")
			replayFailed(a, "stops' segment not found")
			return
		end
		-- (a construction's own segment is never rebuilt: the construction would keep the removed one, issue #49)
		local okC, con = pcall(function() return api.engine.system.streetConnectorSystem.getConstructionEntityForEdge(found) end)
		if okC and type(con) == "number" and con >= 0 then
			G.stopsAfterBusy = nil
			log("NATIVE REPLAY " .. tostring(a.uid) .. " stops: segment " .. found .. " belongs to construction " .. con .. ": not rebuilt, resynchronisation")
			replayFailed(a, "stops on a construction's segment")
			return
		end
		local objs = {}
		for _, o in ipairs(g.objs) do
			local x = C.copy(o)
			-- (this game's segment runs the other way round: the place along it and the side are the opposite ones)
			if reversed then x.param = 1 - (tonumber(x.param) or 0.5); x.left = not x.left end
			objs[#objs + 1] = x
		end
		log("NATIVE REPLAY " .. tostring(a.uid) .. " stops: " .. #objs .. " placed again on segment " .. found .. (reversed and " (reversed)" or ""))
		replayStop(a, { E = found, seg = g.seg, objs = objs, removeIdx = {}, nodeConfigs = G.keptNodeConfigs(a, found, g.seg), segType = g.seg.type or 0, after = true })
		if old then
			G.waits[#G.waits + 1] = { at = G.frames + 30, fn = function() place(k + 1) end }
		else
			-- (replayStop sends its command at once: from the next frame on it is out, see replaySend)
			local since = G.frames
			G.waits[#G.waits + 1] = { at = G.frames + 2, fn = function() nextPlace(k + 1, since) end }
		end
	end
	if not old then G.stopsAfterBusy = G.frames end
	G.waits[#G.waits + 1] = { at = G.frames + 3, fn = function() place(1) end }
end

-- The junctions of a segment as they are now, for a stop build that rebuilds it (G.placeStopsAfter): the street build just
-- gave them the tool's lane connections and crosswalks, and the stop build removes the configurations of the segment's two
-- nodes. Put back as they were, the segment itself named by the new segment's placeholder (-1). Without them the engine made
-- its own there: one configuration more or less than on the builder's game, whose single build kept the tool's (a desync of
-- nodeConfigs, then a resynchronisation). MPFEVER_AFTERNC=0: as before (none put back).
G.keptNodeConfigs = function(a, E, seg)
	if os.getenv("MPFEVER_AFTERNC") == "0" then return {} end
	local out = {}
	local ok, err = pcall(function()
		local be = api.engine.getComponent(E, api.type.ComponentType.BASE_EDGE)
		if not be then return end
		-- (the new segment takes the tool's lanes: with another number of lanes than this one, a lane connection could name a
		-- lane it does not have, which the engine asserts on: then none kept, as before)
		local capLanes = type(seg) == "table" and type(seg.comp) == "table" and seg.comp.laneConfigs or nil
		if type(capLanes) == "table" and #capLanes > 0 and #capLanes ~= #be.laneConfigs then
			log("NATIVE REPLAY " .. tostring(a.uid) .. " stops: the tool's segment has " .. #capLanes .. " lanes, this one " .. #be.laneConfigs .. ": its junctions not kept")
			return
		end
		for _, n in ipairs({ be.node0, be.node1 }) do
			local nc = api.engine.getComponent(n, api.type.ComponentType.BASE_NODE_CONFIG)
			if nc then
				local lcs = {}
				for j = 1, #nc.laneConnections do
					local l = nc.laneConnections[j]
					lcs[j] = { segment0 = (l.segment0 == E) and -1 or l.segment0, lane0 = l.lane0, segment1 = (l.segment1 == E) and -1 or l.segment1,
						lane1 = l.lane1, withRoad = l.withRoad, withTram = l.withTram }
				end
				local cws = {}
				pcall(function() for j = 1, #nc.crosswalks do cws[j] = nc.crosswalks[j] end end)
				local m = { entity = n, comp = { laneConnections = lcs, crosswalks = cws } }
				pcall(function() m.comp.trafficLightPreference = nc.trafficLightPreference end)
				pcall(function() m.comp.doubleSlipSwitch = nc.doubleSlipSwitch end)
				pcall(function() m.comp.userModifiedLaneConnections = nc.userModifiedLaneConnections end)
				out[#out + 1] = m
			end
		end
	end)
	if not ok then log("NATIVE REPLAY " .. tostring(a.uid) .. " stops: the junctions of segment " .. tostring(E) .. " not read: " .. tostring(err)); return {} end
	log("NATIVE REPLAY " .. tostring(a.uid) .. " stops: " .. #out .. " junction configuration(s) of segment " .. tostring(E) .. " kept")
	return out
end

local function replayNativeStreet(a)
	-- (a build that re-creates stops or signals on its new segments: the engine's own edge objects first, taken from a refused dry
	-- run, then this proposal with them, see G.replayStreetWithObjects; MPFEVER_EOINLINE=0: as before)
	if not a.eoTried and G.eoInlineOk(a.args and a.args[1]) then return G.replayStreetWithObjects(a) end
	-- (a plain new street of the tool, see replayNative: when the tool's proposal cannot be made or is refused here, the
	-- script forms are tried, as before 0.4.0)
	local fallback = a.plainStreet and G.replayForms or nil
	local function failed(why)
		if fallback then
			log("NATIVE REPLAY " .. tostring(a.uid) .. " native street: " .. why .. ", the script forms are tried")
			a.plainStreet, a.noNativeStreet = nil, true
			return fallback(a, 1)
		end
		replayFailed(a, why)
	end
	-- (with the engine's own edge objects, or sent here from the stop branch for them: what this proposal cannot do goes the way
	-- of before, which never needed it (the street, then its stops), never to a resynchronisation; see G.eoAsBefore)
	local function gaveUp(why)
		if a.eoNative or a.eoRoute == "stop" then return G.eoAsBefore(a, "native street: " .. why) end
		replayFailed(a, why)
	end
	local cArgs = C.copy(a.args)
	local miss = R.translateIn(cArgs, G.bind)
	if #miss > 0 then log("NATIVE REPLAY " .. tostring(a.uid) .. " native street: unresolved " .. table.concat(miss, ",")) gaveUp("unresolved references") return end
	local m = cArgs[1]
	local rmIds = {}
	for _, sg in ipairs(m.proposal.removedSegments or {}) do if type(sg.entity) == "number" and sg.entity >= 0 then rmIds[#rmIds + 1] = sg.entity end end
	local okr, rm = pcall(function() return api.engine.util.proposal.makeSegmentsRemoveProposal(rmIds) end)
	if not okr or not rm then log("NATIVE REPLAY " .. tostring(a.uid) .. " native street: removal proposal " .. shortErr(rm)) gaveUp("removal proposal") return end
	local nSeg, nNodes = -1, -1
	pcall(function() nSeg = #rm.proposal.removedSegments end)
	pcall(function() nNodes = #rm.proposal.removedNodes end)
	local capNodes = #(m.proposal.removedNodes or {})
	-- (0.7.17, #191: liber's street changed to another type, 11 segments and the junction node they met at, 22:05 to 22:12,
	-- four resyncs) the engine's removal of the tool's 11 segments took 13: the replay gave up every time. When the engine's
	-- removal holds every segment of the tool's and more, the tool's own ones only are removed (rmOnly, see
	-- C.rebuildNativeWithConstruction), as on the builder's game; refused, the way of before. MPFEVER_RMDIFFOK=0: as before
	local rmOnly = nil
	if nSeg > #rmIds and #rmIds > 0 and nNodes >= 0 and os.getenv("MPFEVER_RMDIFFOK") ~= "0" then
		local has, want, all = {}, {}, true
		pcall(function() for i = 1, #rm.proposal.removedSegments do has[rm.proposal.removedSegments[i].entity] = true end end)
		for _, e in ipairs(rmIds) do want[e] = true; if not has[e] then all = false end end
		if all then
			rmOnly = want
			log("NATIVE REPLAY " .. tostring(a.uid) .. " native street: the engine's removal (" .. nSeg .. " segments) takes more than the tool's ("
				.. #rmIds .. "): the tool's only")
		end
	end
	if (nSeg ~= #rmIds and not rmOnly) or nNodes < 0 then
		log("NATIVE REPLAY " .. tostring(a.uid) .. " native street: the engine's removal (" .. nSeg .. " segments) differs from the tool's (" .. #rmIds .. ")")
		gaveUp("removal differs")
		return
	end
	local toolNodes = nNodes ~= capNodes
	local ctx = api.type.Context.new()
	ctx.checkTerrainAlignment = true
	ctx.cleanupStreetGraph = false
	ctx.gatherBuildings = true
	-- the tool's own flags when they came with the build (the same proposal applied the same way)
	local bits = tonumber(a.ctx)
	if bits and bits >= 32 then
		ctx.gatherBuildings = bits % 2 == 1
		ctx.checkTerrainAlignment = math.floor(bits / 2) % 2 == 1
		ctx.cleanupStreetGraph = math.floor(bits / 4) % 2 == 1
	end
	-- never the street cleanup: the tool's proposal is already the cleaned-up result, and cleaned up once more here the
	-- engine merged one more node of the new road (one segment fewer on the replaying game, a cost a fourth off: a manual
	-- test on 40423, 2026-10-22; without it, the same cost and ground as the builder's). MPFEVER_STREETCLEANUP=1: the
	-- tool's flag as before
	if os.getenv("MPFEVER_STREETCLEANUP") ~= "1" then ctx.cleanupStreetGraph = false end
	ctx.gatherFields = true
	ctx.player = api.engine.util.getPlayer()
	G.refundInto(ctx)
	local okk, cmd, label = false, nil, nil
	local eoUsed = a.eoNative
	for _, variant in ipairs({ {}, { noConfigs = true }, { noConfigs = true, noMaps = true } }) do
		C.errors = {}
		variant.toolNodes = toolNodes or (rmOnly ~= nil)
		variant.rmOnly = rmOnly
		variant.townAuto = a.townAuto
		-- (the engine's own edge objects of the dry run, matched by rank, and the tool's map of the objects it re-created,
		-- MPFEVER_EOMAPS=0: without that map)
		if eoUsed then
			variant.withObjects = eoUsed
			variant.eoByRank = true
			variant.eoMaps = os.getenv("MPFEVER_EOMAPS") ~= "0"
		end
		local okp, P = pcall(C.rebuildNativeWithConstruction, m, nil, rm, variant)
		label = (variant.noMaps and "without node configurations and id maps") or (variant.noConfigs and "without node configurations") or "complete"
		if okp and P then
			okk, cmd = pcall(function() return api.cmd.makeWorldBuildProposalCmd(P, ctx, false, true) end)
			log("NATIVE REPLAY " .. tostring(a.uid) .. " native street (" .. label .. "): " .. ((okk and cmd) and "command made" or shortErr(cmd))
				.. (#C.errors > 0 and (" [" .. table.concat(C.errors, " ; "):sub(1, 200) .. "]") or ""))
		else
			log("NATIVE REPLAY " .. tostring(a.uid) .. " native street (" .. label .. "): not rebuilt (" .. shortErr(P) .. ")")
		end
		if okk and cmd then break end
	end
	if (not okk or not cmd) and eoUsed then return G.eoAsBefore(a, "native street command with its edge objects " .. shortErr(cmd)) end
	if not okk or not cmd then failed("native street command") return end
	local edgesBefore = #R.allEdges()
	local objsBefore = eoUsed and G.eoCount() or nil
	toSim("replaying", { tok = a.tsTok })
	-- (0.8: one command, unless the stops are placed again after it, see G.gateSingle)
	if not (a.stopsAfter and #a.stopsAfter > 0) then pcall(G.gateSingle) end
	replaySend(cmd, function(res, success)
		if not success then
			local why = ""
			pcall(function() why = C.ser(C.marshal(res.resultProposalData.errorState.messages)) end)
			log("NATIVE REPLAY " .. tostring(a.uid) .. " native street: refused " .. why .. ((a.plainStreet or eoUsed) and "" or " (desync)"))
			logRefusal(a, res)
			-- (refused, it changed nothing: the way of before)
			if eoUsed then return G.eoAsBefore(a, "native street with its edge objects refused " .. why) end
			failed("native street refused " .. why)
			return
		end
		log("NATIVE REPLAY " .. tostring(a.uid) .. " native street BUILT (" .. label .. ")"); pcall(G.groundProbe, a.args and a.args[1], a.uid, "replay")  -- ((0.8.11) the ground, see G.groundProbe)
		if eoUsed then
			-- one build as the builder's, its stops and signals in it: none placed afterwards (a.stopsAfter is never set on this
			-- way). Their number here against the builder's, net of what the build removed
			local exp = #(m.proposal.edgeObjectsToAdd or {}) - #(m.proposal.edgeObjectsToRemove or {})
			log("NATIVE REPLAY " .. tostring(a.uid) .. " native street: with its " .. #eoUsed .. " new stop(s)/signal(s), one build as the builder's")
			a.eoNative, a.eoRes = nil, nil
			G.waits[#G.waits + 1] = { at = G.frames + 10, fn = function()
				local got = G.eoCount() - objsBefore
				log("NATIVE REPLAY " .. tostring(a.uid) .. " edge objects here " .. got .. ", originator " .. exp .. (got == exp and "" or " EDGE OBJECT COUNT DIFFERS"))
				if got ~= exp then replayFailed(a, "edge objects differ") end
			end }
			G.eoCheckHold()
		end
		-- (diagnostic) the tool's new nodes and segments the engine did not apply here, by place
		pcall(function()
			local st = res.proposal.proposal
			local got, miss = {}, {}
			local function key(p) return string.format("%.0f,%.0f", p.x, p.y) end
			for i = 1, #st.addedNodes do got[key(st.addedNodes[i].comp.position)] = true end
			for _, n in ipairs(m.proposal.addedNodes or {}) do
				local p = n.comp and n.comp.position
				if p and not got[key(p)] then miss[#miss + 1] = "node " .. tostring(n.entity) .. "@" .. key(p) end
			end
			log("NATIVE REPLAY " .. tostring(a.uid) .. " engine applied: +nodes " .. #st.addedNodes .. " -nodes " .. #st.removedNodes .. " +segments " .. #st.addedSegments
				.. " -segments " .. #st.removedSegments .. (#miss > 0 and ("; missing " .. table.concat(miss, " ")) or ""))
		end)
		-- the stops and signals the tool re-created on the new segments (issue #28)
		G.placeStopsAfter(a)
		local expected = #(m.proposal.addedSegments or {}) - #(m.proposal.removedSegments or {})
		-- ((0.8.17, the review) its stops placed again in the frames after it go to the engine too: counted with it)
		local since = G.frames + 10 + 30 * #(a.stopsAfter or {})
		G.waits[#G.waits + 1] = { at = G.frames + 10, fn = function()
			local got = #R.allEdges() - edgesBefore
			log("NATIVE REPLAY " .. tostring(a.uid) .. " edges here " .. got .. ", originator " .. expected .. G.countLine(a.uid, got, expected, since))
		end }
	end)
end

-- ================================================================== edge objects in the tool's own proposal
-- (all of it table fields: the main chunk is at the game's limit of 200 local variables)

-- the stops and signals on the map (every edge object)
G.eoCount = function()
	local n = 0
	pcall(function() for _ in pairs(api.engine.system.streetSystem.getEdgeObject2EdgeMap()) do n = n + 1 end end)
	return n
end

-- After a replay whose stops and signals are counted on the whole map 10 frames later (native stop, a street with its edge
-- objects), nothing else is sent to the engine until that count is made: the next replay of a pause (or this game's own build
-- held at its step) answered within those frames added its objects to the count, a false difference and a resynchronisation on
-- a slow game. MPFEVER_EOCHECKHOLD=0: as before (3 frames).
G.eoHoldOwn = os.getenv("MPFEVER_EOCHECKHOLD") ~= "0"
G.eoCheckHold = function()
	if G.eoHoldOwn then G.replayQuiet = math.max(G.replayQuiet or 0, G.frames + 11) end
end

-- A fallback of a replay: at once, or on the next frame when it comes from an engine's answer, as the other retries (the game stays
-- held at the build's step meanwhile: G.replayQuiet, see replaySend)
G.nowOrNext = function(fn)
	if (G.replayOut or 0) == 0 and G.frames >= (G.replayQuiet or 0) then return fn() end
	G.waits[#G.waits + 1] = { at = G.frames + 1, fn = fn }
end

-- The engine's own native edge objects (stops, signals) for a build that adds them on its new segments: a script cannot write a
-- native edge object's model ("no writable member 'model'", issue #50), so they are taken from the engine's conversion of a script
-- proposal made to be refused, the shape of test 111 (H.stopexp): every new segment of the build that carries objects TWICE, both
-- copies between the SAME end nodes (an existing node as it is, a new node of the build once, at the tool's place), each copy
-- with the build's new objects. The copies collide with each other (and with the segments still there), so the engine refuses it
-- and builds nothing; its result still holds the converted proposal, whose edge objects come copy after copy in the order they
-- were given (test 111: segments -1, -1, -2, -2; model and place unreadable, so they are matched by rank). The placeholders of the
-- first copy are the tool's own (-400000000 - the object's rank). opts.removeE: the existing segment a stop is put on (no stop on
-- it yet), removed as in test 111. Returns the command and the number of the build's objects (the conversion has twice as many).
G.eoDryRun = function(m, opts)
	opts = opts or {}
	local st = (type(m) == "table" and m.proposal) or {}
	local list = st.edgeObjectsToAdd or {}
	local n = #list
	if n == 0 then error("no new edge objects") end
	local seg = {}
	for _, sg in ipairs(st.addedSegments or {}) do
		if type(sg) == "table" and type(sg.entity) == "number" and sg.entity < 0 then seg[sg.entity] = sg end
	end
	-- (the segments that carry them, in the order of their first object)
	local carriers, rank = {}, {}
	for k, o in ipairs(list) do
		if type(o) ~= "table" or type(o.model) ~= "string" then error("object " .. k .. " without model") end
		local sg = seg[o.segmentEntity]
		if not sg or type(sg.comp) ~= "table" then error("object " .. k .. ": its segment " .. tostring(o.segmentEntity) .. " is not a new segment of the build") end
		if not rank[o.segmentEntity] then carriers[#carriers + 1] = sg; rank[o.segmentEntity] = #carriers end
	end
	local newNode = {}
	for _, nd in ipairs(st.addedNodes or {}) do
		if type(nd) == "table" and type(nd.entity) == "number" then newNode[nd.entity] = nd end
	end
	local nodes, nodeOf, touched, touchedList = {}, {}, {}, {}
	local function endOf(id)
		if type(id) ~= "number" then error("segment end " .. tostring(id) .. " unresolved") end
		if id >= 0 then
			if not touched[id] then touched[id] = true; touchedList[#touchedList + 1] = id end
			return id
		end
		if nodeOf[id] then return nodeOf[id] end
		local p = newNode[id] and newNode[id].comp and newNode[id].comp.position
		if type(p) ~= "table" or type(p.x) ~= "number" then error("new node " .. id .. " without a position") end
		local ne = api.type.NodeAndEntity.new()
		ne.entity = -(#nodes + 1)
		local bn = ne.comp
		bn.position = api.type.Vec3f.new(p.x, p.y, p.z)
		ne.comp = bn
		nodes[#nodes + 1] = ne
		nodeOf[id] = ne.entity
		return ne.entity
	end
	local nC = #carriers
	local edges, eos = {}, {}
	for copy = 0, 1 do
		for ci, sg in ipairs(carriers) do
			local s = C.copy(sg)
			s.entity = -(copy * nC + ci)
			s.comp.node0 = endOf(sg.comp.node0)
			s.comp.node1 = endOf(sg.comp.node1)
			s.comp.objects = nil
			local e = C.minimalSegment(s, false, false)
			-- (the tool's own lanes: on a street without pavements the stop tool adds the platform lanes, without which the stop is
			-- dropped, see replayStop)
			local lanes = nil
			if type(sg.comp.laneConfigs) == "table" and #sg.comp.laneConfigs > 0 then lanes = C.rebuildLanes(sg.comp.laneConfigs) end
			lanes = lanes or C.templateLanes(sg.comp.roadTemplate)
			-- (only the new objects, never the ones already on the segment: one object on two new segments)
			local objs = {}
			for k, o in ipairs(list) do
				if o.segmentEntity == sg.entity then objs[#objs + 1] = { -400000000 - (copy * n + k - 1), (o.category == 2) and 2 or (o.left and 0 or 1) } end
			end
			local c = e.comp
			if lanes then c.laneConfigs = lanes end
			c.objects = objs
			e.comp = c
			if type(sg.streetEdge) ~= "table" then
				pcall(function() local se = e.streetEdge; se.precedenceNode0 = 2; se.precedenceNode1 = 2; e.streetEdge = se end)
			end
			if type(sg.playerOwned) ~= "table" or type(sg.playerOwned.player) ~= "number" then
				pcall(function() local po = C.newOf("PlayerOwned"); po.player = api.engine.util.getPlayer(); e.playerOwned = po end)
			end
			edges[#edges + 1] = e
		end
	end
	for copy = 0, 1 do
		for _, o in ipairs(list) do
			local eo = api.type.SimpleStreetProposal.EdgeObject.new()
			eo.edgeEntity = -(copy * nC + rank[o.segmentEntity])
			eo.param = tonumber(o.param) or 0.5
			eo.oneWay = o.oneWay == true
			eo.left = o.left == true
			eo.model = (o.model:gsub("^::/", ""))
			eo.playerEntity = api.engine.util.getPlayer()
			pcall(function() eo.name = o.name or "" end)
			C.setEdgeObjectParams(eo, o)
			eos[#eos + 1] = eo
		end
	end
	local sp = api.type.SimpleProposal.new()
	local ssp = sp.streetProposal
	if #nodes > 0 then ssp.nodesToAdd = nodes end
	ssp.edgesToAdd = edges
	ssp.edgeObjectsToAdd = eos
	if type(opts.removeE) == "table" and #opts.removeE > 0 then
		ssp.edgesToRemove = opts.removeE
		for _, e in ipairs(opts.removeE) do
			local be = api.engine.getComponent(e, api.type.ComponentType.BASE_EDGE)
			if be then endOf(be.node0); endOf(be.node1) end
		end
	end
	-- (the configurations of the existing nodes it touches name the segments there: removed, as every script proposal that changes
	-- a node's segments does (C.rebuildProposal); only those this game has, removing one that does not exist is an assertion)
	local ncr = {}
	for _, nd in ipairs(touchedList) do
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
	return api.cmd.makeWorldBuildProposalCmd(sp, ctx, false, true), n
end

-- A street or track build that re-creates stops or signals on its NEW segments (a track upgrade of a signalled line, the Auto
-- Signals mod, a road joined to a street with stops, a town street rebuilt with its bus stops): replayed as ONE native street
-- proposal that carries them (replayNativeStreet with the engine's own objects of a refused dry run, see G.eoDryRun), as the
-- builder's game made it. The way of before was the street, then one stop build per new segment (1 + N builds where the builder
-- made one: every later entity was numbered differently, 3 ids off from a track upgrade on 2026-10-24). Only builds whose objects
-- are all on new segments the capture describes, and whose constructions are town buildings; what it cannot make still goes the
-- way of before (G.eoAsBefore). On by default since the game test of 2026-10-25 (149: the signals re-created inline gave the same
-- build ids on both games); off until then (a scripted street can hang the engine). MPFEVER_EOINLINE=0: as before
G.eoInlineOk = function(m)
	if os.getenv("MPFEVER_EOINLINE") == "0" then return false end
	local st = type(m) == "table" and m.proposal
	if type(st) ~= "table" or #(st.edgeObjectsToAdd or {}) == 0 then return false end
	if hasConstructionSegments(m) then return false end
	for _, ce in ipairs(m.toAdd or {}) do if type(ce) ~= "table" or ce.playerEntity ~= -1 then return false end end
	local seg = {}
	for _, sg in ipairs(st.addedSegments or {}) do
		if type(sg) == "table" and type(sg.entity) == "number" and sg.entity < 0 then seg[sg.entity] = sg end
	end
	for _, o in ipairs(st.edgeObjectsToAdd) do
		local sg = type(o) == "table" and type(o.model) == "string" and seg[o.segmentEntity] or nil
		local c = sg and sg.comp
		if type(c) ~= "table" or type(c.position0) ~= "table" or type(c.position1) ~= "table" or type(c.tangent0) ~= "table"
			or type(c.tangent1) ~= "table" then return false end
	end
	return true
end

-- What the native proposal with the engine's objects could not do: the way of before (a.eoTried: replayNative from the start,
-- whose stop branch then places the stops after the street), never a resynchronisation. That way numbers the entities otherwise
-- than the builder's game: MPFEVER_EOFALLBACKRESYNC=1 asks for a resynchronisation once it is applied
G.eoAsBefore = function(a, why)
	log("NATIVE REPLAY " .. tostring(a.uid) .. " edge objects: " .. tostring(why) .. ": replayed as before (the stops and signals after the street: the entity ids may now differ from the builder's)")
	-- (eoRoute cleared too: the way of before may come back to replayNativeStreet, whose own failures are then the old ones)
	a.eoNative, a.eoRes, a.eoRoute = nil, nil, nil
	a.eoTried = true
	if os.getenv("MPFEVER_EOFALLBACKRESYNC") == "1" then
		local since = G.frames
		G.waits[#G.waits + 1] = { at = G.frames + 2, fn = function() G.eoResyncWhenQuiet(a, since) end }
	end
	return G.nowOrNext(function() G.replayForms(a, 1) end)
end

G.eoResyncWhenQuiet = function(a, since)
	local quiet = (G.replayOut or 0) == 0 and G.frames >= (G.replayQuiet or 0) and G.stopsAfterBusy == nil
	if quiet or G.frames - since > 1200 then
		log("NATIVE REPLAY " .. tostring(a.uid) .. " edge objects replayed as before: resynchronisation (MPFEVER_EOFALLBACKRESYNC)")
		return replayFailed(a, "edge objects replayed as before")
	end
	G.waits[#G.waits + 1] = { at = G.frames + 1, fn = function() G.eoResyncWhenQuiet(a, since) end }
end

G.replayStreetWithObjects = function(a)
	a.eoTried = true
	local uid = tostring(a.uid)
	local cArgs = C.copy(a.args)
	local miss = R.translateIn(cArgs, G.bind)
	if #miss > 0 then return G.eoAsBefore(a, "unresolved " .. table.concat(miss, ",")) end
	local okd, dry, n = pcall(G.eoDryRun, cArgs[1])
	if not okd or not dry then return G.eoAsBefore(a, "dry run not made (" .. shortErr(dry) .. ")") end
	log("NATIVE REPLAY " .. uid .. " edge objects: " .. n .. " new stop(s)/signal(s) of the build" .. C.mapSizes(cArgs[1]) .. ": their conversion by the engine (dry run)")
	toSim("replaying", { tok = a.tsTok })
	G.gateDryNext = true; replaySend(dry, function(res, success)
		if success then
			log("NATIVE REPLAY " .. uid .. " edge objects: the dry run was built instead of refused (desync)")
			replayFailed(a, "edge object dry run built")
			return
		end
		local eo = {}
		pcall(function() local l = res.proposal.proposal.edgeObjectsToAdd; for i = 1, #l do eo[i] = l[i] end end)
		local segs = {}
		pcall(function() for i = 1, math.min(#eo, 8) do segs[i] = tostring(eo[i].segmentEntity) end end)
		log("NATIVE REPLAY " .. uid .. " edge objects: the engine's conversion has " .. #eo .. ", the tool's build " .. n .. " (dry run: twice; segments " .. table.concat(segs, ",") .. ")")
		if #eo ~= 2 * n then return G.eoAsBefore(a, "the engine's conversion has " .. #eo .. " edge object(s)") end
		local first = {}
		for i = 1, n do first[i] = eo[i] end
		-- (the converted objects live in that result: kept with the replay until its build is applied)
		a.eoNative, a.eoRes = first, res
		return replayNativeStreet(a)
	end)
end

-- (0.7.13, #161) Whether the stop tool's copy of the segment has other lanes than the segment here: on a street without sidewalks
-- the tool adds the stop's platform lanes (yoyo:24, 2026-11-08 16:15Z: a Roads Plus one-way tram street of one 5.5 m lane, the
-- tool's copy 5 + 5.5 + 5 m). replayStop's script copy of that wider segment was laid on the ground again on the other game:
-- 57.430 / 2062.063 of terrain alignment against the builder's 0 / 0, "TOWN STATS DIFFER" and a resynchronisation. The number of
-- lanes and their summed width are compared, so a segment that runs the other way round here still matches; anything that cannot
-- be read: no change
G.stopLanesChange = function(plan)
	local new = type(plan) == "table" and type(plan.seg) == "table" and type(plan.seg.comp) == "table" and plan.seg.comp.laneConfigs or nil
	if type(new) ~= "table" or #new == 0 then return false end
	local okc, c = pcall(function() return api.engine.getComponent(plan.E, api.type.ComponentType.BASE_EDGE) end)
	if not (okc and c) then return false end
	local okl, n, w = pcall(function()
		local s = 0
		for k = 1, #c.laneConfigs do s = s + c.laneConfigs[k].width end
		return #c.laneConfigs, s
	end)
	if not (okl and type(n) == "number" and type(w) == "number") then return false end
	local n2, w2 = 0, 0
	for _, l in ipairs(new) do
		local wl = type(l) == "table" and tonumber(l.width) or nil
		if not wl then return false end
		n2, w2 = n2 + 1, w2 + wl
	end
	return n ~= n2 or math.abs(w - w2) > 0.001
end

-- A stop or a signal put on a bridge or in a tunnel (and the bulldozer on one), replayed as the tool's own native proposal instead
-- of replayStop's script proposal: the tool's segment replacement (its maps new2oldSegments / old2newSegments, the segment as the
-- tool made it), the engine's own removal of the old segment, and the new stops as the engine's own native edge objects of a dry
-- run it refuses (G.eoDryRun). The script proposal is converted as a removed bridge plus a new one, whose ground the engine aligns
-- again: 77.517/117.783 of terrain alignment here against the builder's 0/0 (2026-10-25), the towns drifted apart (script:towns)
-- and the games were reloaded 30 to 140 s later. The native replays of the bridges themselves gave the builder's alignment
-- exactly. What this way cannot make goes to replayStop as before (never to a resynchronisation); a native stop applied with
-- another number of stops than the builder's asks for one at once. On by default for the stops on bridges and in tunnels since the
-- game test of 2026-10-25 (132: the native stops on bridge segments built, and their town statistics were the builder's); the
-- signals there too since 0.5.3 (issue #85: signals on track bridges, the towns drifted after each), and on every track since
-- 0.5.7 (MPFEVER_NATIVESIGNAL=0: as before); MPFEVER_NATIVESTOP=all: every stop and signal (tests); MPFEVER_NATIVESTOP=0: as before (replayStop for every stop).
G.nativeStopWanted = function(a, plan)
	local sw = os.getenv("MPFEVER_NATIVESTOP")
	if sw == "0" then return false end
	if type(plan) ~= "table" or plan.after or type(plan.E) ~= "number" or type(a.args) ~= "table" then return false end
	if #(plan.objs or {}) == 0 and next(plan.removeIdx or {}) == nil then return false end
	if sw == "all" then return true end
	-- (a signal on any track since 0.5.7: the script's replay of a plain track's segment carries none of the tool's maps; a test
	-- replayed that way had other node configurations than the builder's, the tool's own proposal none, 2026-10-26)
	if plan.segType == 1 then return os.getenv("MPFEVER_NATIVESIGNAL") ~= "0" end
	-- (0.7.13, #161, experimental: a stop on a street without sidewalks, whose segment the tool gave its platform lanes, see
	-- G.stopLanesChange: the tool's own native proposal, as on a bridge; what it cannot make goes to replayStop as before.
	-- MPFEVER_NATIVESTOPLANES=1: on; off by default until H.bridgestopprobe (MPFEVER_PROBE_NOSIDEWALK=1,
	-- MPFEVER_PROBE_LANES=platforms) shows in the game that this form aligns no ground there)
	if os.getenv("MPFEVER_NATIVESTOPLANES") == "1" and G.stopLanesChange(plan) then return true end
	local okc, c = pcall(function() return api.engine.getComponent(plan.E, api.type.ComponentType.BASE_EDGE) end)
	if not (okc and c) or ((type(c.type) == "number") and c.type or 0) == 0 then return false end
	return true
end

-- A stop on a bridge or in a tunnel: the stop tool's build leaves the towns alike (no terrain alignment: 0/0 on the builder's game),
-- while the engine gives its replay terrain alignment (7 to 23 on 2026-10-25, the user's test: "TOWN STATS DIFFER", a
-- resynchronisation after each stop; the dstop tests built their stop by script, with alignment on both games, and showed nothing).
-- When the builder's statistics are all zero, the replay is sent as not initiated by a player: the towns script takes nothing from
-- it, as from the builder's. MPFEVER_STOPPI=1: as before (a player's build)
G.stopNoTown = function(a)
	if os.getenv("MPFEVER_STOPPI") == "1" or type(a.ts) ~= "table" then return false end
	for _, k in ipairs({ "al", "ar", "tr", "rk", "ba", "br", "tv" }) do
		if tonumber(a.ts[k]) ~= 0 then return false end
	end
	return true
end

G.replayNativeStop = function(a, plan)
	local uid = tostring(a.uid)
	local function asBefore(why)
		log("NATIVE REPLAY " .. uid .. " native stop: " .. why .. ": replayed as before (replayStop)")
		return G.nowOrNext(function() replayStop(a, plan) end)
	end
	local cArgs = C.copy(a.args)
	local miss = R.translateIn(cArgs, G.bind)
	if #miss > 0 then return asBefore("unresolved " .. table.concat(miss, ",")) end
	local m = cArgs[1]
	local c = api.engine.getComponent(plan.E, api.type.ComponentType.BASE_EDGE)
	if not c then return asBefore("segment " .. tostring(plan.E) .. " missing") end
	local differ = G.stopObjsDiffer(plan, c)
	if differ then
		log("NATIVE REPLAY " .. uid .. " native stop: segment " .. plan.E .. " " .. differ .. ": not built (resynchronisation)")
		return replayFailed(a, "native stop: the segment's objects differ")
	end
	local noModel = G.missingEdgeModel(plan)
	if noModel then
		log("NATIVE REPLAY " .. uid .. " native stop: model " .. noModel .. " not in this game (a mod it does not run): not built (resynchronisation)")
		return replayFailed(a, "native stop: model of a mod not run here")
	end
	if G.streetSignalDry(plan, c) then return asBefore("a signal on a street (the engine builds its dry run)") end
	-- (this game's segment the other way round than the builder's: the tool's segment replaces it the builder's way round, as
	-- replayStop does; not with stops already on it, whose places count from this game's first node)
	local sc = (type(plan.seg) == "table" and type(plan.seg.comp) == "table") and plan.seg.comp or {}
	if #c.objects > 0 and sc.node0 == c.node1 and sc.node1 == c.node0 and c.node0 ~= c.node1 then
		return asBefore("segment " .. plan.E .. " runs the other way round here and carries stops")
	end
	local okr, rm = pcall(function() return api.engine.util.proposal.makeSegmentsRemoveProposal({ plan.E }) end)
	local nSeg, nNodes = -1, -1
	if okr and rm then
		pcall(function() nSeg = #rm.proposal.removedSegments end)
		pcall(function() nNodes = #rm.proposal.removedNodes end)
	end
	if nSeg ~= 1 or nNodes < 0 then return asBefore("the engine's removal of segment " .. plan.E .. " (" .. (okr and (nSeg .. " segment(s)") or shortErr(rm)) .. ")") end
	-- (the engine also removes the free end of a dead-end segment, the tool kept it: the tool's removed nodes are written instead,
	-- as replayNativeStreet does)
	local toolNodes = nNodes ~= #(m.proposal.removedNodes or {})
	local nObj = #(plan.objs or {})
	local nGone = 0
	for _ in pairs(plan.removeIdx or {}) do nGone = nGone + 1 end
	local kind = "type " .. tostring(c.type) .. "/" .. tostring(c.typeIndex)
	-- (0.8.17, #406: alexg's game crashed at 00:09:28 on Havoc181:1424, a stop on track segment 150586, between the dry run's answer
	-- and the build: build() read c.roadTemplate in the dry run's callback, frames after getComponent gave c, a view into the
	-- engine's storage of segments; meanwhile an industry of the game had added its streets, the storage moved, and the read went
	-- into freed memory (access violation at TransportFever3.exe+0x2ffd19b, the getter of a component's field). What build() needs
	-- of the segment is read now. MPFEVER_STOPSNAP=0: read in the callback, as before)
	local cRoad, cObjN = c.roadTemplate, #c.objects
	local snap = os.getenv("MPFEVER_STOPSNAP") ~= "0"
	if snap then c = nil end
	local function build(eo, keep)
		local ctx = sContext(a)
		local pi = not G.stopNoTown(a)
		if not pi then log("NATIVE REPLAY " .. uid .. " native stop: the builder's build left the towns alike: replayed as a script's build (the towns ignore it)") end
		-- (priced like the tool's build, as replayStop: the replaced segment free)
		local free = G.toolCosts(a, plan) and (sc.roadTemplate == nil or sc.roadTemplate == (snap and cRoad or c.roadTemplate))
		local ign = G.toolIgnoresErrors(a)
		local okk, cmd, label = false, nil, nil
		for _, variant in ipairs({ {}, { noConfigs = true }, { noConfigs = true, noMaps = true } }) do
			C.errors = {}
			variant.toolNodes = toolNodes
			if eo then variant.withObjects = eo; variant.eoByRank = true; variant.eoMaps = os.getenv("MPFEVER_EOMAPS") ~= "0" end
			label = (variant.noMaps and "without node configurations and id maps") or (variant.noConfigs and "without node configurations") or "complete"
			local okp, P = pcall(C.rebuildNativeWithConstruction, m, nil, rm, variant)
			if okp and P then
				if free then okk, cmd = pcall(function() return api.cmd.makeWorldBuildProposalCmd(P, ctx, ign, pi, true) end) end
				if not (okk and cmd) then
					free = false
					okk, cmd = pcall(function() return api.cmd.makeWorldBuildProposalCmd(P, ctx, ign, pi) end)
				end
				log("NATIVE REPLAY " .. uid .. " native stop (" .. label .. "): " .. ((okk and cmd) and "command made" or shortErr(cmd))
					.. (#C.errors > 0 and (" [" .. table.concat(C.errors, " ; "):sub(1, 200) .. "]") or ""))
			else
				log("NATIVE REPLAY " .. uid .. " native stop (" .. label .. "): not rebuilt (" .. shortErr(P) .. ")")
			end
			if okk and cmd then break end
		end
		if not okk or not cmd then return asBefore("no command") end
		local before = G.eoCount()
		toSim("replaying", { tok = a.tsTok })
		-- (0.8: the last command, its dry run went before, see G.gateSingle)
		pcall(G.gateSingle)
		replaySend(cmd, function(res, success)
			if not success then
				local why = ""
				pcall(function() why = C.ser(C.marshal(res.resultProposalData.errorState.messages)) end)
				log("NATIVE REPLAY " .. uid .. " native stop on segment " .. plan.E .. ": refused " .. why)
				logRefusal(a, res)
				-- (refused, it changed nothing)
				return asBefore("refused")
			end
			log("NATIVE REPLAY " .. uid .. " native stop BUILT on segment " .. plan.E .. " (" .. kind .. ", " .. label .. ")" .. (free and ", priced like the tool's build" or ""))
			local expected = before + nObj - nGone
			G.waits[#G.waits + 1] = { at = G.frames + 10, fn = function()
				local after = G.eoCount()
				if keep then keep.res = nil end
				log("NATIVE REPLAY " .. uid .. " stops on the map " .. before .. " -> " .. after .. ((after == expected) and "" or (" (EXPECTED " .. expected .. "): resynchronisation")))
				pcall(G.groundProbe, a.args and a.args[1], uid, "replay")
				if after ~= expected then replayFailed(a, "native stop: stops differ") end
			end }
			G.eoCheckHold()
		end)
	end
	-- the bulldozer on a stop: nothing new, the tool's removal of the objects is written by their rank on the segment
	if nObj == 0 then
		log("NATIVE REPLAY " .. uid .. " native stop: " .. nGone .. " object(s) removed from segment " .. plan.E .. " (" .. kind .. ")")
		return build(nil, nil)
	end
	-- the engine's own edge objects first (a dry run it refuses, nothing built); the old segment removed in it only when it carries
	-- nothing yet (the shape of test 111)
	local okd, dry, n = pcall(G.eoDryRun, m, { removeE = ((snap and cObjN or #c.objects) == 0) and { plan.E } or nil })
	if not okd or not dry then return asBefore("dry run not made (" .. shortErr(dry) .. ")") end
	log("NATIVE REPLAY " .. uid .. " native stop: " .. n .. " new object(s) on segment " .. plan.E .. " (" .. kind .. "): their conversion by the engine (dry run)")
	toSim("replaying", { tok = a.tsTok })
	G.gateDryNext = true; replaySend(dry, function(res, success)
		if success then
			log("NATIVE REPLAY " .. uid .. " native stop: the dry run was built instead of refused (desync)")
			replayFailed(a, "stop conversion built")
			return
		end
		local eo = {}
		pcall(function() local l = res.proposal.proposal.edgeObjectsToAdd; for i = 1, #l do eo[i] = l[i] end end)
		log("NATIVE REPLAY " .. uid .. " native stop: the engine's conversion has " .. #eo .. " edge object(s), the tool's build " .. n .. " (dry run: twice)")
		if #eo ~= 2 * n then return asBefore("the engine's conversion has " .. #eo .. " edge object(s)") end
		local first = {}
		for i = 1, n do first[i] = eo[i] end
		-- (the converted objects live in that result: kept until the build is applied)
		return build(first, { res = res })
	end)
end

-- (diagnostic, MPFEVER_STOPALIGNPROBE=1 for the stops on a bridge or in a tunnel, =all for every stop; H.bridgestopprobe) Which
-- form of a stop's replay shapes the ground: the engine's proposal data of each form, made without building anything, and the
-- terrain alignment the towns would count for it (api.engine.util.town.getTerrainAlignmentImpact, as the game's towns script does
-- with every player's build). The stop tool's own build aligned nothing; replayStop's script proposal aligned 77.517/117.783 on a
-- street bridge (2026-10-25). The forms: (a) replayStop's script proposal with its context, (b) the same with the terrain alignment
-- asked for, (c) the tool's native proposal rebuilt with its replacement maps (C.rebuildNativeWithConstruction, without the new
-- stops: the pure replacement of the segment), (d) the same without the maps, (e) (c) with the terrain alignment asked for.
G.stopAlignProbe = function(a, plan, sp, mkCtx)
	local uid = tostring(a.uid)
	local function say(t)
		log("STOPALIGNPROBE " .. uid .. " " .. t)
		if plan.probeSink then pcall(plan.probeSink, uid .. " " .. t) end
	end
	local membersShown = false
	local function stats(label, form, ctx)
		local okd, pd = pcall(function() return api.engine.util.proposal.makeProposalData(form, ctx) end)
		if not okd or not pd then say(label .. ": no proposal data (" .. shortErr(pd) .. ")") return end
		local al, ar, an = 0, 0, 0
		local okI, t = pcall(function() return api.engine.util.town.getTerrainAlignmentImpact(pd) end)
		local where = {}
		if okI and type(t) == "table" then
			for k, v in pairs(t) do
				al = al + (tonumber(v[1]) or 0); ar = ar + (tonumber(v[2]) or 0); an = an + 1
				-- (0.8.9 research, #261: whose numbers they are: the engine gives them by town, not by segment or node)
				local a1, r1 = tonumber(v[1]) or 0, tonumber(v[2]) or 0
				if (a1 ~= 0 or r1 ~= 0) and #where < 12 then
					local kind = "?"
					pcall(function()
						if api.engine.getComponent(k, api.type.ComponentType.TOWN) then kind = "town"
						elseif api.engine.getComponent(k, api.type.ComponentType.BASE_NODE) then kind = "node"
						elseif api.engine.getComponent(k, api.type.ComponentType.BASE_EDGE) then kind = "edge"
						elseif api.engine.getComponent(k, api.type.ComponentType.CONSTRUCTION) then kind = "construction" end
					end)
					where[#where + 1] = tostring(k) .. ":" .. kind .. string.format("=%.3f/%.3f", a1, r1)
				end
			end
		end
		local pa, pr, costs, crit = "?", "?", "?", "?"
		pcall(function() pa = tostring(#pd.parallelProposal.toAdd) end)
		pcall(function() pr = tostring(#pd.parallelProposal.toRemove) end)
		pcall(function() costs = tostring(pd.costs) end)
		pcall(function() crit = tostring(pd.errorState.critical) end)
		say(label .. ": terrain alignment " .. (okI and string.format("%.3f/%.3f/%d", al, ar, an) or ("unreadable (" .. shortErr(t) .. ")"))
			.. ", parallel strips +" .. pa .. " -" .. pr .. ", costs " .. costs .. ", critical " .. crit .. (#where > 0 and (" | moved at " .. table.concat(where, " ")) or ""))
		if not membersShown then
			membersShown = true
			pcall(function() say("proposal data members: " .. table.concat(C.members(pd) or {}, ",")) end)
		end
	end
	local c = api.engine.getComponent(plan.E, api.type.ComponentType.BASE_EDGE)
	say("segment " .. tostring(plan.E) .. " type " .. tostring(c and c.type) .. "/" .. tostring(c and c.typeIndex) .. ", " .. #(plan.objs or {}) .. " new object(s)"
		.. ((type(a.ts) == "table") and string.format(", the builder's terrain alignment %.3f/%.3f", tonumber(a.ts.al) or -1, tonumber(a.ts.ar) or -1) or ""))
	stats("(a) script proposal, the replay's context", sp, mkCtx())
	local cb = mkCtx()
	cb.checkTerrainAlignment = true
	stats("(b) script proposal, terrain alignment asked for", sp, cb)
	-- the tool's native proposal: the act's, its references translated; for H.bridgestopprobe (no act) and for the stops placed
	-- again after a street build (the act is the street's), made from the script proposal as the stop tool makes it (the new
	-- segment -1 replacing the old one, the maps saying so)
	local m
	if type(a.args) == "table" and not plan.after then
		local cArgs = C.copy(a.args)
		local miss = R.translateIn(cArgs, G.bind)
		if #miss > 0 then say("(c)-(e): unresolved " .. table.concat(miss, ",")) return end
		m = cArgs[1]
	else
		local ssp = sp.streetProposal
		local live = api.engine.getComponent(plan.E, api.type.ComponentType.BASE_EDGE)
		m = { toAdd = {}, toRemove = {}, proposal = {
			addedNodes = {}, removedNodes = {}, addedSegments = { C.marshal(ssp.edgesToAdd[1]) },
			removedSegments = { { entity = plan.E, type = plan.segType or 0, comp = C.marshal(live) } },
			edgeObjectsToAdd = {}, edgeObjectsToRemove = {}, nodeConfigsToAdd = {}, nodeConfigsToRemove = C.marshal(ssp.nodeConfigsToRemove) or {},
			new2oldSegments = { [-1] = { plan.E } }, old2newSegments = { [plan.E] = { -1 } } } }
	end
	local okr, rm = pcall(function() return api.engine.util.proposal.makeSegmentsRemoveProposal({ plan.E }) end)
	if not okr or not rm then say("(c)-(e): removal proposal " .. shortErr(rm)) return end
	local nNodes = -1
	pcall(function() nNodes = #rm.proposal.removedNodes end)
	local toolNodes = nNodes ~= #(m.proposal.removedNodes or {})
	for _, f in ipairs({ { "(c) native proposal with the tool's maps", {}, false }, { "(d) native proposal without maps", { noMaps = true }, false },
		{ "(e) native proposal with the tool's maps, terrain alignment asked for", {}, true } }) do
		C.errors = {}
		local opts = f[2]
		opts.toolNodes = toolNodes
		local okp, P = pcall(C.rebuildNativeWithConstruction, m, nil, rm, opts)
		if okp and P then
			local ctx = mkCtx()
			if f[3] then ctx.checkTerrainAlignment = true end
			stats(f[1] .. (#C.errors > 0 and (" [" .. table.concat(C.errors, " ; "):sub(1, 160) .. "]") or ""), P, ctx)
		else
			say(f[1] .. ": not rebuilt (" .. shortErr(P) .. ")")
		end
	end
end

-- (see SIM.townStats) The builder's town statistics of a build this game is about to replay, to the simulation, which adds up its
-- own replay's and compares them once the replay is applied. Each announcement carries a mark of its own: only the differences
-- of replays announced since this game started ask for a resynchronisation (the simulation's list is kept in the savegame, a
-- reloaded game must not ask for one again). The mark goes with the replay (a.tsTok): each of its "replaying" events carries it,
-- and only the proposals they count are added up (see SIM.townTag).
-- The marks are forgotten one at a time, the oldest first, once 64 are kept: the record of the replay announced before stays open
-- until this announcement closes it (in a pause, or at the same step), and a difference found then is still acted on. Before, the
-- 65th announcement emptied the whole list first, and that replay's difference asked for nothing (the towns then drifted until
-- the next checks). MPFEVER_TSWAITWIPE=1: as before (the list emptied every 64 announcements)
G.townExpect = function(a)
	G.tsSeq = (G.tsSeq or 0) + 1
	local tok = string.format("%.4f-%d", os.clock(), G.tsSeq)
	if os.getenv("MPFEVER_TSWAITWIPE") == "1" then
		G.tsWaitN = (G.tsWaitN or 0) + 1
		if not G.tsWait or G.tsWaitN > 64 then G.tsWait, G.tsWaitN = {}, 1 end
		G.tsWait[tok] = tostring(a.uid)
	else
		G.tsWait = G.tsWait or {}
		G.tsOrder = G.tsOrder or {}
		G.tsWait[tok] = tostring(a.uid)
		G.tsOrder[#G.tsOrder + 1] = tok
		while #G.tsOrder > 64 do G.tsWait[table.remove(G.tsOrder, 1)] = nil end
	end
	a.tsTok = tok
	toSim("replay_stats", { uid = tostring(a.uid), ts = a.ts, tok = tok })
end

G.townDiffs = function(st)
	for _, d in ipairs(st.townDiffs or {}) do
		local uid = G.tsWait and d.tok and G.tsWait[d.tok]
		if uid then
			G.tsWait[d.tok] = nil
			log("NATIVE REPLAY " .. uid .. ": TOWN STATS DIFFER from the builder's (" .. tostring(d.why) .. "): resynchronisation asked for")
			replayFailed({ uid = uid }, tostring(d.why))
		end
	end
end

function replayTwoStep(a)
	pcall(G.gateGroup, "a build in two steps")
	local m0 = a.args[1]
	if type(m0) ~= "table" or #(m0.toAdd or {}) == 0 or type(m0.proposal) ~= "table" then return false end
	if editsConstruction(m0) then log("NATIVE REPLAY " .. tostring(a.uid) .. " two steps: not for the edit of an existing station (the engine asserts)") return false end
	local cArgs = C.copy(a.args)
	local miss = R.translateIn(cArgs, G.bind)
	if #miss > 0 then log("NATIVE REPLAY " .. tostring(a.uid) .. " two steps: unresolved " .. table.concat(miss, ",")) return false end
	-- (the street part alone would take away the own tracks of the construction it replaces: never built apart, see
	-- G.ownTracksRemoved; tried only with the construction in the same proposal)
	local ownTracks = a.ownTracks or G.ownTracksRemoved(cArgs[1])

	local function buildConstruction()
		local okr, args, n = pcall(C.rebuildArgs, a.fn, C.copy(cArgs), { seed = 7919, variant = "minimal", raw = true, ctx = "terrainNoCleanup", noStreet = true })
		if not okr then log("NATIVE REPLAY " .. tostring(a.uid) .. " two steps: construction not rebuilt (" .. shortErr(args) .. ")") replayFailed(a, "construction not rebuilt") return end
		args[3] = true args[4] = false   -- (non-critical collision with its own street connection: ignored)
		local okk, cmd2 = pcall(function() return api.cmd[a.fn](table.unpack(args, 1, n)) end)
		if not okk or not cmd2 then log("NATIVE REPLAY " .. tostring(a.uid) .. " two steps: construction command " .. shortErr(cmd2)) replayFailed(a, "construction command") return end
		toSim("replaying", { tok = a.tsTok })
		replaySend(cmd2, function(res2, success2)
			local why = ""
			if not success2 then pcall(function() why = C.ser(C.marshal(res2.resultProposalData.errorState.messages)) end) end
			log("NATIVE REPLAY " .. tostring(a.uid) .. " two steps: construction " .. (success2 and "BUILT" or ("refused " .. why .. " (desync)")))
			if success2 then pcall(function()
				local st2 = res2.proposal.proposal
				log("NATIVE REPLAY " .. tostring(a.uid) .. " construction engine applied: +nodes " .. #st2.addedNodes .. " -nodes " .. #st2.removedNodes .. " +segments " .. #st2.addedSegments .. " -segments " .. #st2.removedSegments .. " +constructions " .. #res2.proposal.toAdd)
			end) end
			if not success2 then logRefusal(a, res2) replayFailed(a, "construction refused " .. why) end
		end)
	end

	-- the street part without the construction's own entrance (see above); `together`: with the construction in the same
	-- proposal (the engine then connects the construction's free node to the street node itself)
	local edgesBefore = #R.allEdges()
	local function streetStep(k, together)
		local form = STREET_FORMS[k]
		if not form then
			if together and ownTracks then
				log("NATIVE REPLAY " .. tostring(a.uid) .. " two steps: not the street part alone, it would take away the tracks of the construction it replaces (desync)")
				replayFailed(a, "station edit not replayed")
				return
			end
			if together then return streetStep(1, false) end
			log("NATIVE REPLAY " .. tostring(a.uid) .. " two steps: street part refused by every form (desync)")
			replayFailed(a, "street part refused")
			return
		end
		local sArgs = C.copy(cArgs)
		if not together then
			sArgs[1].toAdd = {}
			sArgs[1].toRemove = {}
		end
		local dropped = {}
		pcall(function()
			local st = sArgs[1].proposal
			local keepSeg, usedNode = {}, {}
			for _, sg in ipairs(st.addedSegments or {}) do
				if isConstructionSegment(sg) then dropped[#dropped + 1] = sg.entity else keepSeg[#keepSeg + 1] = sg end
			end
			if #dropped > 0 then
				for _, sg in ipairs(keepSeg) do usedNode[sg.comp.node0] = true usedNode[sg.comp.node1] = true end
				local keepNodes = {}
				for _, nd in ipairs(st.addedNodes or {}) do if usedNode[nd.entity] then keepNodes[#keepNodes + 1] = nd end end
				st.addedSegments = keepSeg
				st.addedNodes = keepNodes
				-- (the lane connections this tool computed around the entrance are left to the engine: sending them back
				-- makes the command factory throw)
				st.nodeConfigsToAdd = {}
			end
		end)
		local label = (together and "with the construction, " or "") .. form.v .. "/" .. form.ctx
		local okr, args, n = pcall(C.rebuildArgs, a.fn, sArgs, { seed = 7919, variant = form.v, ctx = form.ctx, raw = form.raw, refund = G.refund })
		if not okr then log("NATIVE REPLAY " .. tostring(a.uid) .. " two steps: street " .. label .. " rebuild " .. shortErr(args)) return streetStep(k + 1, together) end
		-- with the construction: the collisions the engine reports are the construction against its own street connection
		-- (non-critical errors): the build goes on, as the game's own scripts do (ignoreErrors = true)
		if together then args[3] = true args[4] = false end
		local okc, cmd = pcall(function() return api.cmd[a.fn](table.unpack(args, 1, n)) end)
		if not okc or not cmd then log("NATIVE REPLAY " .. tostring(a.uid) .. " two steps: street " .. label .. " command " .. shortErr(cmd)) return streetStep(k + 1, together) end
		toSim("replaying", { tok = a.tsTok })
		replaySend(cmd, function(res, success)
			if not success then
				local why = ""
				pcall(function() why = C.ser(C.marshal(res.resultProposalData.errorState.messages)) end)
				log("NATIVE REPLAY " .. tostring(a.uid) .. " two steps: street " .. label .. " refused " .. why)
				logRefusal(a, res)
				G.waits[#G.waits + 1] = { at = G.frames + 1, fn = function() streetStep(k + 1, together) end }
				return
			end
			if together then
				log("NATIVE REPLAY " .. tostring(a.uid) .. " BUILT street part and construction together with " .. label)
				pcall(function()
					local st = res.proposal.proposal
					log("NATIVE REPLAY " .. tostring(a.uid) .. " engine applied: +nodes " .. #st.addedNodes .. " -nodes " .. #st.removedNodes .. " +segments " .. #st.addedSegments .. " -segments " .. #st.removedSegments .. " +constructions " .. #res.proposal.toAdd)
				end)
				local expected = #(m0.proposal.addedSegments or {}) - #(m0.proposal.removedSegments or {})
				local since = G.frames
				G.waits[#G.waits + 1] = { at = G.frames + 10, fn = function()
					local got = #R.allEdges() - edgesBefore
					log("NATIVE REPLAY " .. tostring(a.uid) .. " edges here " .. got .. ", originator " .. expected .. G.countLine(a.uid, got, expected, since))
				end }
				return
			end
			log("NATIVE REPLAY " .. tostring(a.uid) .. " two steps: street part BUILT with " .. label)
			-- (0.7.13, #161 #166: the frames after this answer (G.replayQuiet, see replaySend) ended in the very frame the
			-- construction's command is sent, and a held own build (runNativeRelease) or the next replay (runNativeReplays), both run
			-- before G.waits in that frame, went between the two parts: other ids here. The window now lasts one frame past it, see
			-- G.ownWaitsReplay. MPFEVER_OWNAFTERREPLAY=0: as before)
			if os.getenv("MPFEVER_OWNAFTERREPLAY") ~= "0" then G.replayQuiet = math.max(G.replayQuiet or 0, G.frames + 4) end
			G.waits[#G.waits + 1] = { at = G.frames + 3, fn = buildConstruction }
		end)
	end
	streetStep(1, true)
	return true
end

local function replayNative(a, formIndex)
	G.replayForms = G.replayForms or replayNative
	if formIndex == 1 then
		pcall(function()
			local m = a.args[1]
			local st = m.proposal or {}
			log("NATIVE REPLAY " .. tostring(a.uid) .. " shape: +nodes " .. #(st.addedNodes or {}) .. " -nodes " .. #(st.removedNodes or {})
				.. " +segments " .. #(st.addedSegments or {}) .. " -segments " .. #(st.removedSegments or {}) .. " stops " .. #(st.edgeObjectsToAdd or {})
				.. " +constructions " .. #(m.toAdd or {}) .. " -constructions " .. #(m.toRemove or {}))
			-- what exactly is built (for bug reports: station models, underground segments, heights)
			local names, zmin, zmax, kinds = {}, nil, nil, {}
			for _, ce in ipairs(m.toAdd or {}) do names[#names + 1] = tostring(ce.fileName) end
			for _, nd in ipairs(st.addedNodes or {}) do
				local z = nd.comp and nd.comp.position and nd.comp.position.z
				if type(z) == "number" then zmin = math.min(zmin or z, z) zmax = math.max(zmax or z, z) end
			end
			for _, sg in ipairs(st.addedSegments or {}) do
				-- ((0.8.5) the segment's kind first, street or track (sg.type); comp.type is its bridge/tunnel kind, 0 for both)
				kinds[#kinds + 1] = (sg.type == 1 and "track " or (sg.type == 0 and "street " or "")) .. tostring(sg.comp and sg.comp.type) .. "/" .. tostring(sg.comp and sg.comp.typeIndex)
			end
			do
				local at = {}
				for _, ce in ipairs(m.toAdd or {}) do
					local t = ce.transf
					at[#at + 1] = tostring(ce.fileName):match("[^/]+$") .. "@" .. string.format("%.1f,%.1f", t and t[13] or 0, t and t[14] or 0)
				end
				if #at > 0 then log("NATIVE REPLAY " .. tostring(a.uid) .. " originator's constructions: " .. table.concat(at, " ") .. "; removed " .. #(m.toRemove or {})) end
			end
			log("NATIVE REPLAY " .. tostring(a.uid) .. " detail: constructions {" .. table.concat(names, ", ") .. "} node heights " ..
				tostring(zmin) .. ".." .. tostring(zmax) .. " segment type/index {" .. table.concat(kinds, ", ") .. "}")
		end)
		if G.lagMark then G.lagMark("described") end
		local probe = C.copy(a.args)
		if G.lagMark then G.lagMark("copied") end
		local missing = R.translateIn(probe, G.bind)
		if G.lagMark then G.lagMark("translated") end
		-- (0.7.3: a copy shipped at the click is the builder's very proposal: applied as the tool made it, the same proposal the
		-- same way, never made again here from its shape as an upgrade (the engine's upgrade made here at its time gave other new
		-- segments and nodes than the builder's tool command, the ids parted: the stress test t2c of 2026-11-06), see G.preship;
		-- MPFEVER_PRERAW=0: by its shape as a capture)
		-- (0.7.4: a copy that adds or replaces constructions - a station, a depot, a module - goes the way of a capture below: the
		-- engine's conversion of its constructions, then the build with them; as a street proposal its constructions were lost)
		local preCon = a.pre and type(a.args[1]) == "table" and (#(a.args[1].toAdd or {}) > 0 or #(a.args[1].toRemove or {}) > 0)
		if a.pre and preCon then log("NATIVE REPLAY " .. tostring(a.uid) .. ": a copy shipped at the click, with constructions: replayed as a capture") end
		-- ((0.7.5) and a copy with stops or signals: applied as a street proposal, its stop was lost (see G.preship);
		-- MPFEVER_PRESHIPOBJ=1: as 0.7.4)
		if a.pre and not preCon and G.preHasObjects(a.args[1]) and os.getenv("MPFEVER_PRESHIPOBJ") ~= "1" then
			preCon = true
			log("NATIVE REPLAY " .. tostring(a.uid) .. ": a copy shipped at the click, with stops or signals: replayed as a capture")
		end
		if a.pre and not preCon and os.getenv("MPFEVER_PRERAW") ~= "0" then
			log("NATIVE REPLAY " .. tostring(a.uid) .. ": a copy shipped at the click, applied as the tool made it")
			return replayNativeStreet(a)
		end
		-- the edit of a construction sent by a window (a warehouse's goods with the Drive-in Warehouses mod, see G.uiEdit): the
		-- engine's own replacement with the new settings, made the same way on every game
		local e1 = probe[1]
		if a.uiEdit and #missing == 0 and e1 and type((e1.toRemove or {})[1]) == "number" and type(((e1.toAdd or {})[1] or {}).params) == "table" then
			local ctxArg = probe[2]
			if type(ctxArg) == "table" then
				a.ctx = 32 + (ctxArg.gatherBuildings and 1 or 0) + (ctxArg.checkTerrainAlignment and 2 or 0) + (ctxArg.cleanupStreetGraph and 4 or 0)
			end
			-- (0.7.0) an edit that changes the construction's file too (Advanced Station Configuration Tool widens a station into
			-- another file, Simply Relocate turns a building into its stand-in): the engine's replacement takes the new file as its
			-- third argument. Without it every game rebuilt the old file with the new settings: the station was not widened, and
			-- Simply Relocate's move stopped halfway on the builder's game. MPFEVER_REPLACEFILE=0: the old file, as before
			local newFile = G.replaceNewFile(e1.toRemove[1], e1.toAdd[1].fileName)
			return engineReplay(a, "edit of the construction " .. e1.toRemove[1] .. " (" .. tostring(e1.toAdd[1].fileName):match("[^/]*$") .. ")"
				.. (newFile and " into a new file" or ""), function()
				if newFile then return api.engine.util.proposal.createProposalReplaceConstruction(e1.toRemove[1], C.plain(e1.toAdd[1].params), newFile) end
				return api.engine.util.proposal.createProposalReplaceConstruction(e1.toRemove[1], C.plain(e1.toAdd[1].params))
			end)
		end
		-- town buildings the build moved (a street upgrade in a town: nobody's constructions added, town buildings removed). Rebuilt
		-- as plain constructions they were no town buildings any more (two fewer in the town, which then drifted): the street is
		-- sent without them, and this game's engine takes the same buildings away and puts the same ones back, as the
		-- builder's did (the game's random numbers are the same on every game)
		if #missing == 0 and probe[1] and (#(probe[1].toAdd or {}) > 0 or #(probe[1].toRemove or {}) > 0) then
			local town = true
			for _, ce in ipairs(probe[1].toAdd or {}) do if ce.playerEntity ~= -1 then town = false end end
			for _, e in ipairs(probe[1].toRemove or {}) do
				local okc, c = pcall(function() return api.engine.getComponent(e, api.type.ComponentType.CONSTRUCTION) end)
				if not (okc and c and #c.townBuildings > 0) then town = false end
			end
			-- (only with a street: town buildings bulldozed by a player are no street build, the engine takes nothing away by
			-- itself then; taken for one, the replay sent an empty build and the houses stayed on the other games, a session of
			-- the friends. MPFEVER_HOUSEBULLDOZE=0: as before)
			local pst = probe[1].proposal or {}
			local street = #(pst.addedSegments or {}) + #(pst.removedSegments or {}) + #(pst.addedNodes or {}) + #(pst.removedNodes or {}) > 0
			if not street and os.getenv("MPFEVER_HOUSEBULLDOZE") ~= "0" then
				town = false
				log("NATIVE REPLAY " .. tostring(a.uid) .. ": " .. #(probe[1].toRemove or {}) .. " town building(s) bulldozed, no street")
			end
			if town and not hasConstructionSegments(a.args[1]) then
				a.townAuto = true
				log("NATIVE REPLAY " .. tostring(a.uid) .. ": " .. #(probe[1].toAdd or {}) .. " town building(s) put back and " .. #(probe[1].toRemove or {})
					.. " taken away by the engine itself")
			end
		end
		G.upgradeWhy = nil
		local plan = (#missing == 0) and upgradePlan(probe, a.townAuto) or nil
		-- an upgrade of several segments of a town street is ONE build of the tool: replayed one segment after the other, the
		-- terrain was aligned and the town buildings taken away segment by segment, other ones than the builder's (a manual
		-- test: 926311 for the builder, 489787 + 441524 here; 17 buildings taken away there, 10 + 7 here). The tool's own
		-- proposal is replayed instead, every segment at once (17 buildings, 929986: closer, not yet exact, the town buildings
		-- the tool put back are placed by this game's engine). MPFEVER_UPGRADEMERGE=0: as before
		if plan and (#plan > 1 or os.getenv("MPFEVER_MERGEONE") == "1") and os.getenv("MPFEVER_UPGRADEMERGE") ~= "0" and os.getenv("MPFEVER_UPGRADEMERGE") ~= "native" then
			if G.replayMergedUpgrade(a, plan, probe) then return end
		end
		if plan and #plan > 1 and a.townAuto and os.getenv("MPFEVER_UPGRADEMERGE") ~= "0" and os.getenv("MPFEVER_TOWNNATIVE") ~= "0" then
			log("NATIVE REPLAY " .. tostring(a.uid) .. ": an upgrade of " .. #plan .. " town street segments at once: native street proposal")
			return replayNativeStreet(a)
		end
		if G.townOneNative(a, plan) then
			log("NATIVE REPLAY " .. tostring(a.uid) .. ": an upgrade of one town street segment that moves town buildings: native street proposal")
			return replayNativeStreet(a)
		end
		if plan then return replayUpgrade(a, plan, 1) end
		if a.townAuto then log("NATIVE REPLAY " .. tostring(a.uid) .. ": no street upgrade (" .. tostring(G.upgradeWhy or (#missing > 0 and "unresolved" or "?")) .. ")") end
		-- a street through a town that moves town buildings: never by the script forms, whose lanes the engine asserted on while
		-- making the command (the host's game crashed, issue #75), nor given up when the street carries stops (every form refused):
		-- the tool's own native proposal, without the town buildings, which this game's engine moves itself.
		-- MPFEVER_TOWNNATIVE=0: as before
		if a.townAuto and #missing == 0 and os.getenv("MPFEVER_TOWNNATIVE") ~= "0" then
			log("NATIVE REPLAY " .. tostring(a.uid) .. ": a street through a town" .. C.mapSizes(a.args[1]) .. ": native street proposal")
			return replayNativeStreet(a)
		end
		-- stops: the stop tool replaces one existing segment between the same nodes and adds edge objects
		local stp = probe[1] and probe[1].proposal
		-- (the signs of an airport are edge objects on its own taxiways: the airport goes the construction's way below)
		if stp and (#(stp.edgeObjectsToAdd or {}) > 0 or #(stp.edgeObjectsToRemove or {}) > 0) and not hasConstructionSegments(a.args[1]) then
			if #missing > 0 then
				log("NATIVE REPLAY " .. tostring(a.uid) .. " (stop) SKIPPED, unresolved: " .. table.concat(missing, ","))
				replayFailed(a, "unresolved references")
				return
			end
			local okp, plan = pcall(function() return stopPlan(probe) end)
			-- (a stop on a bridge or in a tunnel: the tool's own native proposal, see G.replayNativeStop; MPFEVER_NATIVESTOP=0: as
			-- before)
			if okp and plan and G.nativeStopWanted(a, plan) then return G.replayNativeStop(a, plan) end
			if okp and plan then
				-- (0.8.4, #253: a removal by rank on a segment whose objects differ here, see G.stopObjsDiffer)
				local c0 = api.engine.getComponent(plan.E, api.type.ComponentType.BASE_EDGE)
				local differ = c0 and G.stopObjsDiffer(plan, c0)
				if differ then
					log("NATIVE REPLAY " .. tostring(a.uid) .. " stop: segment " .. plan.E .. " " .. differ .. ": not built (resynchronisation)")
					return replayFailed(a, "stop: the segment's objects differ")
				end
				local noModel = G.missingEdgeModel(plan)
				if noModel then
					log("NATIVE REPLAY " .. tostring(a.uid) .. " stop: model " .. noModel .. " not in this game (a mod it does not run): not built (resynchronisation)")
					return replayFailed(a, "stop: model of a mod not run here")
				end
				return replayStop(a, plan)
			end
			-- a street with stops on it taken away with the bulldozer: the engine's own removal proposal removes the stops with it
			local removal0 = (#(stp.edgeObjectsToAdd or {}) == 0) and removalPlan(probe) or nil
			if removal0 and G.trackMergeNative(probe) then
				log("NATIVE REPLAY " .. tostring(a.uid) .. ": a removal of tracks or streets the tool joined again (signals included): native street proposal")
				return replayNativeStreet(a)
			end
			if removal0 then
				return engineReplay(a, "removal (stops included) of " .. table.concat(removal0, ","), function()
					return api.engine.util.proposal.makeSegmentsRemoveProposal(removal0)
				end, R.removedConstructions(probe))
			end
			-- a road joined to a street with stops: the tool removes the stops and places them again on the new pieces of street
			-- (edgeObjectsToRemove / edgeObjectsToAdd). Rebuilt by the script forms below, which do both; before, it was
			-- given up here and the road existed on its builder's game only (C:12 in the 0.3.6 tests).
			-- (a script proposal cannot place them in the same build: refused "Construction impossible", and without their
			-- placeholders the engine asserts): the street build is rebuilt without them, then each new segment that carries
			-- stops gets them back as a stop build (replayStop), which is what the tool's build amounts to.
			-- That is 1 + N builds where the builder made one: every later entity was numbered differently here (a track upgrade
			-- of a signalled line, 2026-10-24: 3 ids off from then on). Now ONE native street proposal that carries the engine's
			-- own stops and signals (G.replayStreetWithObjects, see G.eoInlineOk); if it cannot be made, the way below (a.eoTried).
			-- MPFEVER_EOINLINE=0: as before
			if not a.eoTried and G.eoInlineOk(probe[1]) then
				a.eoRoute = "stop"
				log("NATIVE REPLAY " .. tostring(a.uid) .. ": " .. #(stp.edgeObjectsToAdd or {}) .. " stop(s)/signal(s) re-created on the new segments: one native street proposal with them")
				return replayNativeStreet(a)
			end
			local groups = {}
			for _, o in ipairs(stp.edgeObjectsToAdd or {}) do
				for j, src in ipairs(stp.addedSegments or {}) do
					if type(src) == "table" and src.entity == o.segmentEntity then
						groups[j] = groups[j] or { seg = src, objs = {} }
						groups[j].objs[#groups[j].objs + 1] = o
					end
				end
			end
			a.stopsAfter = {}
			for _, g in pairs(groups) do a.stopsAfter[#a.stopsAfter + 1] = g end
			a.noStops = true
			log("NATIVE REPLAY " .. tostring(a.uid) .. ": stops placed again on a street build (" .. tostring(plan) .. "): the street first, then "
				.. #(stp.edgeObjectsToAdd or {}) .. " stop(s) on " .. #a.stopsAfter .. " new segment(s)")
		end
		-- an industry edited alone (a fishing net or a farm's field taken away with the bulldozer): the engine's replacement of
		-- the existing industry with the tool's parameters. Rebuilt by the script forms as a new industry, its slots filled
		-- themselves again (the nets came back on the replaying game, and the games differed: conParams, a manual test on
		-- 2026-10-22). MPFEVER_REPLACECON=0: as before
		local m1 = probe[1]
		if #missing == 0 and stp and m1 and #(m1.toAdd or {}) == 1 and #(m1.toRemove or {}) == 1 and #(stp.addedSegments or {}) == 0
			and #(stp.removedSegments or {}) == 0 and #(stp.addedNodes or {}) == 0 and type(m1.toAdd[1].params) == "table"
			and tostring(m1.toAdd[1].fileName):find("/industries/", 1, true) and type(m1.toRemove[1]) == "number"
			and os.getenv("MPFEVER_REPLACECON") ~= "0" then
			return engineReplay(a, "edit of the industry " .. m1.toRemove[1] .. " (" .. tostring(m1.toAdd[1].fileName):match("[^/]*$") .. ")", function()
				return api.engine.util.proposal.createProposalReplaceConstruction(m1.toRemove[1], C.plain(m1.toAdd[1].params))
			end)
		end
		-- a street build that reshapes an industry (a road through a farm's field or a forest): the industry is replaced as the
		-- engine replaces it, in the tool's proposal (see C.rebuildNativeWithConstruction). By the script forms, it was built as a
		-- new industry whose slots filled themselves again
		if #missing == 0 and m1 and #(m1.toAdd or {}) > 0 and type(m1.old2newByRank) == "table" and os.getenv("MPFEVER_REPLACECON") ~= "0" then
			for _, v in pairs(m1.old2newByRank) do
				local ce = type(v) == "number" and m1.toAdd[v + 1]
				if type(ce) == "table" and tostring(ce.fileName):find("/industries/", 1, true) then a.industryEdit = true end
			end
			if a.industryEdit and not hasConstructionSegments(a.args[1]) then
				log("NATIVE REPLAY " .. tostring(a.uid) .. ": the build reshapes an industry: the tool's proposal with the industry replaced")
				if replayNativeConstruction(a) then return end
			end
		end
		-- a construction with its street connection: not replayable as one rebuilt proposal (see replayTwoStep)
		-- (and the edit of a station that takes some of its own tracks away and adds none: the script forms always fail there, a
		-- segment removed twice; the tool's proposal as for any other edit of it, see G.ownTracksRemoved. MPFEVER_OWNTRACKS=0: the
		-- script forms first, as before, but never the street part alone)
		if #missing == 0 and not hasConstructionSegments(a.args[1]) and os.getenv("MPFEVER_OWNTRACKS") ~= "0" and G.ownTracksRemoved(m1) then
			a.ownTracks = true
			a.ownTracksAll = select(2, G.ownTracksRemoved(m1)) == true
			log("NATIVE REPLAY " .. tostring(a.uid) .. ": the edit takes away " .. (a.ownTracksAll and "all the" or "some")
				.. " tracks of the construction it replaces: the tool's proposal")
		end
		if hasConstructionSegments(a.args[1]) or a.ownTracks then
			if replayNativeConstruction(a) then return end
			-- (0.6: a computer company's garage that keeps the town buildings, a.keepBuildings: no other form, they all gather the
			-- buildings in their way; the host's game is reloaded instead)
			if a.keepBuildings == true then
				log("NATIVE REPLAY " .. tostring(a.uid) .. ": a computer company's build not replayed as the tool's proposal: no other form (they take buildings down)")
				replayFailed(a, "computer company's build not replayed")
				return
			end
			if replayTwoStep(a) then return end
			if editsConstruction(a.args[1]) or a.ownTracks then
				log("NATIVE REPLAY " .. tostring(a.uid) .. ": the edit of an existing station could not be replayed as the tool's proposal: not rebuilt otherwise")
				replayFailed(a, "station edit not replayed")
				return
			end
		end
		local removal = (#missing == 0) and removalPlan(probe) or nil
		if removal and G.trackMergeNative(probe) then
			log("NATIVE REPLAY " .. tostring(a.uid) .. ": a removal of tracks or streets the tool joined again: native street proposal")
			return replayNativeStreet(a)
		end
		if removal then
			return engineReplay(a, "removal of " .. table.concat(removal, ","), function()
				return api.engine.util.proposal.makeSegmentsRemoveProposal(removal)
			end, R.removedConstructions(probe))
		end
		if C.movesObjects(stp) and #(a.args[1].toAdd or {}) == 0 and #(a.args[1].toRemove or {}) == 0 then
			log("NATIVE REPLAY " .. tostring(a.uid) .. ": the build cuts a segment with stops or signals: native street proposal")
			return replayNativeStreet(a)
		end
		-- the tool said which new segments and nodes replace which old ones (a track joined to another, a curve reshaped, a
		-- junction node moved): only a native proposal carries that. Rebuilt without it, the replaced parts were paid again and
		-- built as new ones on the other games, which then numbered their next entities differently and drifted apart
		-- (a street through a town moves town buildings: the native proposal without them, this game's engine takes the same
		-- ones away. Rebuilt by the script forms instead, the street was laid otherwise: 44 town buildings taken away instead of
		-- 35 and the towns drifted, a manual test on Leawood)
		if stp and C.hasReplaceMaps(stp) and (#(a.args[1].toAdd or {}) == 0 or a.townAuto)
			and #(stp.edgeObjectsToAdd or {}) == 0 and os.getenv("MPFEVER_MAPREPLAY") ~= "0" then
			log("NATIVE REPLAY " .. tostring(a.uid) .. ": the tool's replacement maps" .. C.mapSizes(a.args[1]) .. ": native street proposal")
			return replayNativeStreet(a)
		end
		-- a new street of the street tool (nothing replaced, no station, no stop): the tool's own proposal too. Rebuilt by the
		-- script forms, a street laid with the slope tool cost a quarter less on the other game and its segments differed
		-- (a manual test with mods, 2026-10-22: edges differed after three roads). MPFEVER_NATIVEROAD=0: as before
		if stp and a.natId ~= nil and not a.noNativeStreet and #(a.args[1].toAdd or {}) == 0 and #(a.args[1].toRemove or {}) == 0
			and #(stp.edgeObjectsToAdd or {}) == 0 and #(stp.edgeObjectsToRemove or {}) == 0 and #(stp.addedSegments or {}) > 0
			and not C.movesObjects(stp) and os.getenv("MPFEVER_NATIVEROAD") ~= "0" then
			a.plainStreet = true
			log("NATIVE REPLAY " .. tostring(a.uid) .. ": a new street of the tool: native street proposal")
			return replayNativeStreet(a)
		end
		if C.movesObjects(stp) then
			a.objectForms = true
			log("NATIVE REPLAY " .. tostring(a.uid) .. ": the build cuts a segment with stops or signals: native forms only")
		end
	end
	local form = (a.objectForms and OBJECT_FORMS or REPLAY_FORMS)[formIndex]
	if not form then
		if not a.objectForms and replayTwoStep(a) then return end
		-- (diagnostic, MPFEVER_EXP set: which part of the proposal the factory refuses; only commands are made, nothing is sent)
		if os.getenv("MPFEVER_EXP") then
			local exps = { "noph", "noeor", "oneside", "oneside,noph", "noeo," }
			local function try(k)
				local ex = exps[k]
				if not ex then return end
				local mx = C.copy(a.args)
				R.translateIn(mx, G.bind)
				local okr, args, n = pcall(C.rebuildArgs, a.fn, mx, { seed = 7919, variant = "minimal", ctx = (ex == "plain") and "plain" or "terrainNoCleanup", raw = true, exp = ex })
				local okc, cmd = false, args
				if okr then okc, cmd = pcall(function() return api.cmd[a.fn](table.unpack(args, 1, n)) end) end
				if #(C.errors or {}) > 0 then log("NATIVE REPLAY " .. tostring(a.uid) .. " experiment '" .. ex .. "' notes: " .. table.concat(C.errors, " ; "):sub(1, 300)) end
				if not (okr and okc and cmd) then
					log("NATIVE REPLAY " .. tostring(a.uid) .. " experiment '" .. ex .. "': factory " .. shortErr(cmd))
					return try(k + 1)
				end
				replaySend(cmd, function(res, success)
					log("NATIVE REPLAY " .. tostring(a.uid) .. " experiment '" .. ex .. "': " .. (success and "BUILT" or "refused"))
					if success then return end
					logRefusal(a, res)
					G.waits[#G.waits + 1] = { at = G.frames + 2, fn = function() try(k + 1) end }
				end)
			end
			try(1)
		end
		log("NATIVE REPLAY " .. tostring(a.uid) .. ": every form refused (desync)")
		replayFailed(a, "every form refused")
		return
	end
	local margs = C.copy(a.args)
	local missing = R.translateIn(margs, G.bind)
	if #missing > 0 then
		log("NATIVE REPLAY " .. tostring(a.uid) .. " SKIPPED, unresolved: " .. table.concat(missing, ","))
		replayFailed(a, "unresolved references")
		return
	end
	if form.ie ~= nil then margs[3] = form.ie end
	if form.pi ~= nil then margs[4] = form.pi end
	if a.townAuto and type(margs[1]) == "table" then
		margs[1].toAdd = {}
		margs[1].toRemove = {}
		margs[1].old2new = nil
		margs[1].old2newByRank = nil
	end
	local okr, args, n = pcall(C.rebuildArgs, a.fn, margs, { seed = 7919, variant = form.v, ctx = form.ctx, raw = form.raw, rm = form.rm, exp = a.noStops and "noeo," or nil, refund = G.refund })
	local label = form.v .. (form.raw and "/raw" or "") .. "/" .. form.ctx .. (form.ie and "/ie" or "") .. (form.pi == false and "/pi0" or "")
		.. (form.rm and ("/rm-" .. form.rm) or "")
	if not okr then
		log("NATIVE REPLAY " .. tostring(a.uid) .. " form " .. label .. ": rebuild " .. shortErr(args))
		return replayNative(a, formIndex + 1)
	end
	local okc, cmd = pcall(function() return api.cmd[a.fn](table.unpack(args, 1, n)) end)
	if not okc or not cmd then
		log("NATIVE REPLAY " .. tostring(a.uid) .. " form " .. label .. ": factory " .. shortErr(cmd)
			.. (#(C.errors or {}) > 0 and (" [" .. table.concat(C.errors, " ; "):sub(1, 200) .. "]") or ""))
		return replayNative(a, formIndex + 1)
	end
	do
		local okg, sig = pcall(C.buildSig, type(a.args) == "table" and a.args[1] or nil)
		toSim("replaying", { sig = okg and sig or nil, tok = a.tsTok })
	end
	local expected = nil
	pcall(function()
		local st = a.args[1].proposal
		expected = #(st.addedSegments or {}) - #(st.removedSegments or {})
	end)
	local edgesBefore = #R.allEdges()
	-- (0.8: one command, unless the stops are placed again after it, see G.gateSingle)
	if not (a.stopsAfter and #a.stopsAfter > 0) then pcall(G.gateSingle) end
	replaySend(cmd, function(res, success)
		if success then
			log("NATIVE REPLAY " .. tostring(a.uid) .. " BUILT with form " .. label); pcall(G.groundProbe, a.args and a.args[1], a.uid, "replay")  -- ((0.8.11) the ground, see G.groundProbe)
			pcall(function()
				local st = res.proposal.proposal
				log("NATIVE REPLAY " .. tostring(a.uid) .. " engine applied: +nodes " .. #st.addedNodes .. " -nodes " .. #st.removedNodes
					.. " +segments " .. #st.addedSegments .. " -segments " .. #st.removedSegments)
				if expected and #st.addedSegments - #st.removedSegments ~= expected then
					local d = {}
					for i = 1, #st.addedNodes do
						local q = st.addedNodes[i].comp.position
						d[#d + 1] = "node " .. st.addedNodes[i].entity .. string.format(" (%.1f %.1f %.1f)", q.x, q.y, q.z)
					end
					for i = 1, #st.addedSegments do
						local s = st.addedSegments[i]
						d[#d + 1] = "seg " .. s.entity .. " " .. s.comp.node0 .. "-" .. s.comp.node1 .. " " .. tostring(s.comp.roadTemplate):match("[^/]+$")
					end
					for i = 1, #st.removedSegments do d[#d + 1] = "rm " .. st.removedSegments[i].entity end
					log("NATIVE REPLAY " .. tostring(a.uid) .. " engine detail: " .. table.concat(d, "; "))
					local o = {}
					local ost = a.args[1].proposal
					for _, n in ipairs(ost.addedNodes or {}) do
						local q = n.comp and n.comp.position or {}
						o[#o + 1] = "node " .. tostring(n.entity) .. string.format(" (%.1f %.1f %.1f)", q.x or 0, q.y or 0, q.z or 0)
					end
					for _, s in ipairs(ost.addedSegments or {}) do
						o[#o + 1] = "seg " .. tostring(s.entity) .. " " .. C.ser(s.comp.node0) .. "-" .. C.ser(s.comp.node1)
					end
					log("NATIVE REPLAY " .. tostring(a.uid) .. " originator detail: " .. table.concat(o, "; "))
				end
			end)
			-- ((0.8.17, the review) its stops placed again just below go to the engine in the frames after: counted with it)
			local since = G.frames + 10 + 30 * #(a.stopsAfter or {})
			G.waits[#G.waits + 1] = { at = G.frames + 5, fn = function()
				local got = #R.allEdges() - edgesBefore
				if expected and got ~= expected then
					log("NATIVE REPLAY " .. tostring(a.uid) .. (G.countSince(since) and " SEGMENT COUNT DIFFERS" or " segment count not compared (another build went to the engine since)") .. ": originator " .. expected .. ", here " .. got)
				end
			end }
			-- the stops the tool placed again on the new segments (see the stop branch above)
			G.placeStopsAfter(a)
		else
			local why = ""
			pcall(function() why = C.ser(C.marshal(res.resultProposalData.errorState.messages)) end)
			log("NATIVE REPLAY " .. tostring(a.uid) .. " form " .. label .. ": refused " .. why)
			pcall(G.gateLate, "a refused form, the next one tried")
			G.waits[#G.waits + 1] = { at = G.frames + 1, fn = function() replayNative(a, formIndex + 1) end }
		end
	end)
end

-- (0.7.3) « Several players building without stopping » (MPFEVER_NOSTOP=1) turns on the five parts of that work: MPFEVER_NOWAIT
-- (below), MPFEVER_PRESHIP (a held build shipped at the click and checked at its time on every game, see G.preship; it needs
-- NOWAIT), MPFEVER_LEADACK (a game that leads takes its lead only once the others' stamps leave it room, see G.leadRoom),
-- MPFEVER_HELDNOTPAUSED (see G.reallyPaused) and MPFEVER_ACTLEAD (see G.ACT_LEAD_FNS). Each one can still be set alone: =1 on,
-- =0 off. Read at every start of a session (see resumeAfterLoad: the settings are not known yet when this file is loaded).
-- (0.7.13: a stop the engine refused once and built on its second try at its step, r161, would have come several steps late
-- without waiting, then a reload) NOWAIT and NOSTOP were the host's settings in the launcher until 0.7.13, then research switches.
-- (0.7.14, the user's choice of 2026-11-09) ON by default for every game, the host's settings again (« Other players' builds
-- without waiting », « Several players building without stopping »: "0" in settings.txt turns them off, for the whole session).
-- Four parts now: NOWAIT, PRESHIP, LEADACK, HELDNOTPAUSED. ACTLEAD (the vehicle and line windows lead) is no longer one of them:
-- in the field (#150, beule and Erik, 2026-11-08) its leads moved the stands onto the other game (the share of the time stood
-- per load 4.7 % -> 7.8 % on the host); MPFEVER_ACTLEAD=1 alone: on, as before
G.nostopOn = false
G.featureOn = function(name)
	local v = os.getenv(name)
	if v == "1" then return true end
	if v == "0" then return false end
	return G.nostopOn == true
end

-- ================================================================== no wait for the answer (0.8, MPFEVER_NOWAIT=1)
-- Another player's build is replayed at its step: the replay goes to the engine as the simulation comes to that step (the
-- batch that ends there has started, see G.nstopWillStand), and the engine applies it at the start of the next batch, at that
-- step. Then this game stood there until the engine's answer came back, a handshake later: about 0.4 s for every build of
-- every other player (the "LAG" lines: "443 ms of replay, 1 command(s)"; 85 % of the replays are one command), and the time grew
-- with the number of players building. The interface and the engine's handshake (CGame::Sync, which swaps the commands to the
-- simulation) run on the same thread: a command sent in this frame is in the next swap, before any later batch, wherever the
-- stop point is moved meanwhile. So once the replay's build is handed to the engine, nothing has to hold the game at the step.
-- Only the replays known to end with that one command skip the wait (G.gateSingle, called just before it is sent): a street or a
-- track by the script forms or as the tool's proposal (but one whose stops are placed again after it), an engine's removal or
-- replacement, a construction or a stop on a bridge (their conversions, refused on purpose, go before), a stop, an upgrade of
-- one segment or of several at once. The real sessions' logs of 2026-11-06 back it: 1970 replays by the script forms, all built
-- with their first form (10 more had every form refused and reloaded anyway), 322 stop replays, none tried again. Every other
-- replay waits for its answers as before (a street upgrade segment by segment, two-step builds, stops placed again after a
-- street: their next command needs the answer, at the same step). A refused form or stop, whose next try comes after the
-- step, is logged (G.gateLate); the checks then tell whether the games differ.
G.gateWanted = false
G.gateCap = true
G.gateStats = { handed = 0, group = 0, replays = 0 }
G.gateOn = function() return G.gateWanted and C.ACTIVE end
-- (called by the replays made of several commands that follow each other: the game stays at the step until they are done)
G.gateGroup = function(why)
	local g = G.gateCur
	if g and not g.group and G.gateOn() then
		g.group = why or "several commands"
		G.gateStats.group = G.gateStats.group + 1
		log("NOWAIT " .. tostring(g.uid) .. ": " .. tostring(g.group) .. ": this game stays at t=" .. tostring(g.at) .. " until it is done")
	end
end
-- (the replay's next command is its last one: once handed, the game need not wait for its answer)
G.gateSingle = function()
	local g = G.gateCur
	if g and G.gateOn() then g.single = true end
end
-- the time this game must not pass for the replay under way (nativeHoldAt): its step while its last command is not handed to
-- the engine yet, and for every replay not known to end with one command (as before); false: nothing to hold (the last command
-- is in the engine's hands, applied at the step); nil: no such replay
G.gateHolds = function()
	local g = G.gateCur
	if not g or not G.gateOn() then return nil end
	if g.group or not g.single or (g.handed or 0) == 0 then return g.at end
	return false
end
-- (a follow-up of a replay after its step: a refused form's next one, logged once per replay)
G.gateLate = function(why)
	local g = G.gateCur
	-- ((0.7.14) only a replay that did not hold the game (single, see G.gateHolds) can have a follow-up after its step: a held
	-- one's retry comes at the step, and the log said otherwise)
	if g and G.gateOn() and not g.group and g.single and (g.handed or 0) > 0 and not g.lateTold then
		g.lateTold = true
		log("NOWAIT " .. tostring(g.uid) .. ": " .. tostring(why) .. " after the build's step (the game did not wait for the answer)")
	end
end

-- ================================================================== native deferral (with mpfever_native.dll)
-- The DLL holds a build issued by a UI tool and reports it in native_events.log. This game announces it to the others
-- (nat_pending: "a build of mine happens at T"), every game holds at T, this game releases the held command at T (its
-- simulation applies it then, the capture ships it), the others apply it while held at T: same step everywhere.
G.natOff = 0
G.natRelease = {}       -- this game's held builds: { id, at }
G.natWait = {}          -- builds announced by others: { origin, at, since }
G.natReleased = 0
G.natEnabled = false

local function nativeCtl(line)
	C.appendFile(C.DIR .. BS .. "native_ctl.txt", line .. NL)
end

-- Players announcing themselves at the same game time (every game announces itself again after a reload) must be taken in the same
-- order everywhere (a new company gets the next number): an announcement is kept this many frames, so that those of the others arrive
-- too, then they are taken in a fixed order (see before)
K.JOIN_GATHER = 120
-- The engine has really stopped: its speed is 0 AND its clock has not moved for a while (the speed component reads 0 while the
-- simulation thread still finishes the steps it had started)
-- (in real time: the interface sees the simulation's clock only at the 200 ms handshake, so a clock still for a few frames
-- may still be running; asking for exact steps then adds them to the steps it is still making)
-- Every stop round of a hold waits for this, 0.45 s at least. MPFEVER_FASTSTILL=1 proves it from the counters of the game time
-- component instead (G.stillWatch), one handshake after the last step.
-- (either proof is enough: the new one can only make this sooner, never leave a hold waiting for a proof it cannot make)
-- (not the new one once a speed above 0 was asked for since its proof: a step may be under way that no copy shows yet; the old
-- rule decides until the next proof)
G.simStill = function()
	if G.nstopStanding() then return true end
	local S = G.stillS
	if G.fastStill and S and S.usable and S.proven and not S.askedSince and gameSpeed() == 0 then return true end
	return G.stillOldRule()
end

-- Native stop point (0.5.10, MPFEVER_STOPPOINT=0: off). Every stop point of this game (another player's build, its own held build,
-- the barrier of the other games' clocks, the session's pause) is written to native_stop.txt ("<step> <sequence>", step = game
-- time / STEP), and the native module makes the engine's batches end there exactly (see InstallNativeStop in mpfever_native.cpp):
-- the game runs at its speed up to the stop point and stands there at once. Before, it paused short of the point and asked the
-- engine for the exact steps left, a handshake round trip each (STEPS), and waited for the proof that the engine stood still:
-- every build of another player slowed the game for one to three seconds. The module answers in native_stop_state.txt ("<sequence>
-- <step at the start of the latest batch> <steps it made> <stop point>"): standing at the stop point is the latest batch at that
-- step, making none, for the stop point written last. Used once the module has answered (G.nstop.ok).
G.nstop = { on = os.getenv("MPFEVER_STOPPOINT") ~= "0", L = false, seq = (os.time() % 100000) * 1000, ok = false, readFrame = -1 }
G.nstopKeptOn = os.getenv("MPFEVER_NSTOPKEPT") ~= "0"
G.nstopRead = function()
	local N = G.nstop
	if N.readFrame == G.frames then return N.st end
	N.readFrame = G.frames
	N.st = nil
	-- ((0.8.17, speed) through a handle kept open (C.keptOpen), read again from its start: the native module rewrites this file
	-- in place at every batch (one handle, never deleted), and an open after its write waited for the antivirus at every frame,
	-- 0.42 to 0.64 ms a frame on average (MPFEVER_GUIPROF "stand", 2026-11-17). MPFEVER_NSTOPKEPT=0: opened at each frame, as before)
	local line
	if G.nstopKeptOn then
		local f = C.keptOpen(C.DIR .. BS .. "native_stop_state.txt")
		if not f then return nil end
		local okR, l = pcall(function() f:seek("set", 0); return f:read("*l") end)
		line = okR and l or nil
	else
		local f = C.IO.open(C.DIR .. BS .. "native_stop_state.txt", "rb")
		if not f then return nil end
		line = f:read("*l")
		f:close()
	end
	local seq, S, n, L = tostring(line or ""):match("^(%-?%d+) (%d+) (%d+) (%-?%d+)")
	if not seq then return nil end
	N.st = { seq = tonumber(seq), S = tonumber(S), n = tonumber(n), L = tonumber(L) }
	if not N.ok and N.st.seq == N.seq and N.L ~= false then
		N.ok = true
		log("stop point: the native module keeps this game's stop points (no exact steps before them any more)")
	end
	return N.st
end
G.nstopOk = function() return G.nstop.on and G.nstop.ok end
G.nstopWrite = function(stopAt)
	local N = G.nstop
	if not N.on or not C.ACTIVE then return end
	local L = stopAt and math.floor(stopAt / STEP) or -1
	if L ~= N.L then
		N.seq, N.L = N.seq + 1, L
		local f = C.IO.open(C.DIR .. BS .. "native_stop.txt", "wb")
		if f then f:write(tostring(L) .. " " .. tostring(N.seq) .. NL); f:close() end
	end
	if not N.ok then G.nstopRead() end
end
-- the simulation stands at the stop point written last, kept by the native module (and this interface sees that time)
G.nstopStanding = function()
	local N = G.nstop
	if not (N.on and N.ok) or N.L == false or N.L < 0 then return false end
	local st = G.nstopRead()
	if st == nil or st.seq ~= N.seq or st.L ~= N.L or st.n ~= 0 or st.S ~= N.L then return false end
	local ok, now = pcall(gameTime)
	return ok and now == N.L * STEP
end

-- The simulation is about to stand at the stop point 'at' (or stands there): the module answered for the stop point written last,
-- and its latest batch ends there. A build sent now goes into the engine's next batch, which starts at that step whichever batch
-- that is (the stop point keeps every batch there at no step), before its steps: it lands exactly at 'at', without waiting for
-- this interface to see that time (one or two handshakes sooner). MPFEVER_STOPEARLY=0: only once the interface sees it.
G.nstopEarly = os.getenv("MPFEVER_STOPEARLY") ~= "0"
G.nstopWillStand = function(at)
	local N = G.nstop
	if not (G.nstopEarly and N.on and N.ok) or N.L == false or N.L < 0 or N.L * STEP ~= at then return false end
	local st = G.nstopRead()
	return st ~= nil and st.seq == N.seq and st.L == N.L and (st.S == N.L or st.S + st.n == N.L)
end

-- the old rule (with MPFEVER_STEPLOG also timed next to the new one)
G.stillOldRule = function()
	return gameSpeed() == 0 and G.frames - (G.clockMovedAt or 0) >= 12 and os.clock() - (G.clockMovedClock or 0) >= 0.45
end

-- A shorter proof that the engine stands still (MPFEVER_FASTSTILL=1; with MPFEVER_STEPLOG=1 both proofs are timed and the new one
-- is checked, in either mode). The interface sees the simulation only at the handshake (every 200 ms of real time, one copy of the
-- world's components), so a clock still for a few frames proves nothing and the old rule waits 0.45 s. The game time component
-- has two counters (engine.d.tl): tickCount, one per frame of the simulation, also when it is paused, and updateCount, one per
-- update (step). Seen from the interface both change only with a handshake. The proof: the latest copy reads speed 0, and its
-- updateCount is the one of the copy before it. No step was made between the two handshakes, and from the latest one on the
-- simulation runs at speed 0: it makes no step until the interface asks for one. (A first version also wanted the copy before to
-- read speed 0: one handshake later, 0.4 s instead of 0.2 s when the game has just stopped for a build.)
-- Measured with two games on one PC (autotests newroad and dsplit at 1x, 2x and 4x, upgrade and dnodemove at 1x and 4x): for
-- the interface tickCount changes about 5 times a second while the game stands still (once per handshake), the clock and
-- updateCount always changed together, the speed only with a new copy, and the clock never moved after this proof without a step
-- request. Safety: never trusted until the counters were watched for 120 frames and tickCount changed in some of them but not
-- more than half (checked again every 120 frames: a counter moving with every frame of the interface proves nothing about a
-- handshake, one that does not move proves nothing either); not used when the fields cannot be read; and the old rule still
-- counts.
-- (the functions hang on G: this chunk is a few locals short of the 200 a Lua function may have)
G.STILL_WINDOW = 120
G.stillCounters = function()
	local okG, gt = pcall(function() return api.engine.getComponent(api.engine.util.getWorld(), api.type.ComponentType.GAME_TIME) end)
	if not okG or gt == nil then return nil end
	local okF, tick, upd = pcall(function() return gt.tickCount, gt.updateCount end)
	if okF and type(tick) == "number" and type(upd) == "number" then return tick, upd end
	return nil
end

G.stillEpisodeLog = function(S, ended)
	local function part(f, s) return f and (f .. " frames / " .. string.format("%.2f", s) .. " s") or "not before the clock moved again" end
	S.logs = (S.logs or 0) + 1
	if S.logs > 3000 then return end
	log("STILL since the clock last moved (t=" .. tostring(S.epT) .. ", frame " .. tostring(S.epAt) .. "): old rule " .. part(S.oldF, S.oldS)
		.. ", new rule " .. (S.usable and part(S.newF, S.newS) or ("not usable (" .. tostring(S.why) .. ")"))
		.. ((S.usable and S.newF and S.oldF) and (", " .. (S.oldF - S.newF) .. " frames / " .. string.format("%.2f", S.oldS - S.newS) .. " s sooner") or "")
		.. ((S.proofText and S.newF) and (", proof: " .. S.proofText) or "")
		.. " (wrong so far: " .. (S.wrong or 0) .. ")"
		.. " [decides: " .. ((G.fastStill and S.usable) and "the earlier of the two" or "the old rule") .. "]" .. (ended and " [episode over]" or ""))
end

G.stillWatch = function()
	local S = G.stillS
	if not S then
		S = { usable = false, why = "watching the counters", win = 0, changes = 0 }
		G.stillS = S
	end
	local tick, upd = G.stillCounters()
	local speed = gameSpeed()
	-- (MPFEVER_STEPLOG: checks of the premise, logged only) the clock moved while the proof stood, with nothing asked of the engine
	-- since (no exact steps, no speed above 0): the proof was wrong. The clock and updateCount should change together, and the speed
	-- only with a new copy. Exact steps that pass their target were added to steps the engine was still making.
	if G.stillLog and tick ~= nil then
		local moved = G.clockMovedAt == G.frames
		if S.lastUpd ~= nil then
			if moved and S.proven and not S.askedSince and (G.stepSince or -1) < (S.provenAt or 0) then
				S.wrong = (S.wrong or 0) + 1
				log("STILL CHECK: the clock moved to t=" .. tostring(G.clockSeen) .. " " .. (G.frames - (S.provenAt or 0)) .. " frames after the new rule's proof, with no step request and no speed above 0 since: the proof was WRONG (" .. S.wrong .. ") [frame " .. G.frames .. "]")
			end
			if moved ~= (upd ~= S.lastUpd) then
				S.apart = (S.apart or 0) + 1
				if S.apart <= 20 then
					log("STILL CHECK: " .. (moved and "the clock moved, updateCount did not" or "updateCount moved, the clock did not") .. " (t=" .. tostring(G.clockSeen) .. ", updateCount " .. upd .. ", speed " .. tostring(speed) .. ", " .. S.apart .. " so far) [frame " .. G.frames .. "]")
				end
			end
			if speed ~= S.lastSpeed and tick == S.lastTickSeen then
				S.speedApart = (S.speedApart or 0) + 1
				if S.speedApart <= 20 then
					log("STILL CHECK: the speed changed from " .. tostring(S.lastSpeed) .. " to " .. tostring(speed) .. " without a new copy (tickCount " .. tick .. ", " .. S.speedApart .. " so far) [frame " .. G.frames .. "]")
				end
			end
		end
		S.lastUpd, S.lastSpeed, S.lastTickSeen = upd, speed, tick
	end
	-- (always: two replays of 2026-10-25 were built two steps after their time, see "REPLAY SEND")
	if G.stepTarget and type(G.clockSeen) == "number" and G.clockSeen > G.stepTarget and S.overAt ~= G.stepTarget then
		S.overAt = G.stepTarget
		S.over = (S.over or 0) + 1
		log("STILL CHECK: exact steps passed their target: t=" .. G.clockSeen .. " for " .. G.stepTarget .. " (" .. S.over .. " so far, hold "
			.. tostring(G.holdAt) .. ", still proof " .. tostring(S.proven) .. ") [frame " .. G.frames .. "]")
	end
	if tick == nil then
		if S.why ~= "fields not readable" then
			S.why = "fields not readable"
			log("STILL: GameTime.tickCount / updateCount cannot be read from the interface: the old rule decides" .. (G.fastStill and " (MPFEVER_FASTSTILL has no effect)" or ""))
		end
		S.usable, S.proven, S.cpTick, S.cpUpd, S.cpPrevUpd = false, false, nil, nil, nil
	else
		-- is tickCount a handshake counter (it changes in a fraction of the frames) or a frame counter (it changes in all)?
		S.win = S.win + 1
		if S.lastTick ~= nil and tick ~= S.lastTick then S.changes = S.changes + 1 end
		S.lastTick = tick
		if S.win >= G.STILL_WINDOW then
			local frameCounter = S.changes * 2 > S.win
			local was = S.calibrated and S.usable
			S.usable = not frameCounter and S.changes > 0
			S.why = frameCounter and "tickCount changes with nearly every frame" or (S.changes == 0 and "tickCount does not change" or "ok")
			if S.calibrated == nil or was ~= S.usable then
				log("STILL: tickCount changed in " .. S.changes .. " of " .. S.win .. " frames (" .. (speed == 0 and "stopped" or "running") .. "): "
					.. (S.usable and "it follows the handshakes, the new rule can be used" or ("the new rule is not used (" .. S.why .. "), the old rule decides")))
			end
			S.calibrated = true
			S.win, S.changes = 0, 0
		end
		-- the proof (see above): the latest copy and the one before it
		if tick ~= S.cpTick then S.cpPrevTick, S.cpPrevUpd, S.cpTick, S.cpUpd = S.cpTick, S.cpUpd, tick, upd end
		local proven = speed == 0 and S.cpPrevUpd ~= nil and S.cpUpd == S.cpPrevUpd
		if proven and not S.proven then
			S.provenAt, S.askedSince = G.frames, false
			S.proofText = "updateCount " .. upd .. " in the copies with tickCount " .. tostring(S.cpPrevTick) .. " and " .. tick .. ", speed 0"
		end
		S.proven = proven
		-- (for the check above: a speed other than 0 asked of the engine since the proof; -1 = to be sent again, counted too)
		if S.proven and G.lastSet ~= 0 then S.askedSince = true end
	end
	-- timing, per time the clock stood still: the frames and seconds after its last move that each rule needed
	if G.stillLog then
		if S.epAt ~= G.clockMovedAt then
			if S.epAt ~= nil and not S.logged and (S.oldF or S.newF) then G.stillEpisodeLog(S, true) end
			S.epAt, S.epT, S.oldF, S.oldS, S.newF, S.newS, S.logged = G.clockMovedAt, G.clockSeen, nil, nil, nil, nil, false
		end
		local sinceF, sinceS = G.frames - (G.clockMovedAt or 0), os.clock() - (G.clockMovedClock or 0)
		if not S.oldF and G.stillOldRule() then S.oldF, S.oldS = sinceF, sinceS end
		if not S.newF and S.usable and S.proven then S.newF, S.newS = sinceF, sinceS end
		if not S.logged and S.oldF and (S.newF or not S.usable) then
			S.logged = true
			G.stillEpisodeLog(S, false)
		end
	end
end

-- (a due company join holds the game until it is applied, see nativeHoldAt)
G.joinHoldDue = os.getenv("MPFEVER_JOINHOLD") ~= "0"

-- (0.7.3, MPFEVER_HELDNOTPAUSED, part of MPFEVER_NOSTOP=1, the host's setting until 0.7.13) A held build is captured when its
-- game stands at its time, and the simulation half takes that stop for a pause (its pause_at is the hold's time): the capture
-- came marked "paused" though the session was not. The other games then took it for a build of a pause: never sent as the
-- simulation came to its time (it waited until the game stood there), and the game stood there until the engine's answer
-- (no MPFEVER_NOWAIT for a paused build): 0.4 to 0.6 s for every build of a player whose builds were held, the two-builder
-- stress test of 2026-11-06 (the diagnostic MPFEVER_STANDLOG: "GATE Host:4: false (... paused true, seq nil ...)"). A build
-- is taken as one of a pause only when it has its turn of a pause, or the session is paused here.
G.heldNotPausedOn = false
G.reallyPaused = function(a, seq)
	if not a.paused then return false end
	if not G.heldNotPausedOn then return true end
	return seq ~= nil or a.pseq ~= nil or G.session.pauseAt ~= nil
end
-- (diagnostic, MPFEVER_STANDLOG=1, tests: read at every start) the game stands at the stop point: why
G.standLog = function()
	local okT, now = pcall(gameTime)
	local parts = { "t=" .. tostring(okT and now or "?"), "stop=" .. tostring(G.lastStopAt), "hold=" .. tostring(G.holdAt), "barrier=" .. tostring(G.lastBarrier),
		"replayOut=" .. tostring(G.replayOut or 0), "quiet=" .. tostring((G.replayQuiet or 0) - G.frames) }
	if G.gateCur then parts[#parts + 1] = "gate=" .. tostring(G.gateCur.uid) .. (G.gateCur.single and "/single" or "") .. (G.gateCur.group and ("/group:" .. tostring(G.gateCur.group)) or "") .. "/handed" .. tostring(G.gateCur.handed or 0) end
	local r = {}
	for _, x in ipairs(G.natRelease or {}) do r[#r + 1] = tostring(x.id) .. "@" .. tostring(x.at) end
	if #r > 0 then parts[#parts + 1] = "own=" .. table.concat(r, ",") end
	local w = {}
	for _, x in ipairs(G.natWait or {}) do w[#w + 1] = tostring(x.origin) .. ":" .. tostring(x.id) .. "@" .. tostring(x.at) .. (x.arrived and "+" or "-") end
	if #w > 0 then parts[#parts + 1] = "wait=" .. table.concat(w, ",") end
	local q = {}
	for _, x in ipairs(G.nativeQueue or {}) do q[#q + 1] = tostring(x.uid) .. "@" .. tostring(x.at) .. (x.stillWait and "/still" or "") end
	if #q > 0 then parts[#parts + 1] = "queue=" .. table.concat(q, ",") end
	if G.terrainBusy then parts[#parts + 1] = "terrainBusy" end
	if G.coBusy then parts[#parts + 1] = "coBusy" end
	if G.stopsAfterBusy then parts[#parts + 1] = "stopsAfterBusy" end
	if G.qHold and #G.qHold > 0 then parts[#parts + 1] = "qHold=" .. #G.qHold end
	if G.leadCapAt then parts[#parts + 1] = "leadCap=" .. tostring(G.leadCapAt) end
	local line = table.concat(parts, " ")
	local key = line:gsub("quiet=%-?%d+", "")
	if key ~= G.standLogLast or G.frames - (G.standLogFrame or 0) >= 30 then
		G.standLogLast, G.standLogFrame = key, G.frames
		log("STAND " .. line .. " [frame " .. G.frames .. "]")
	end
end
local function nativeHoldAt()
	local m = nil
	local now = gameTime()
	-- A game running at speed passes a stop point by what it simulates before the speed change reaches the engine (up to a few
	-- steps at x4): a build would then land a step late here. So the game first stops a little BEFORE the build's time, then
	-- the engine performs exactly the steps left (exact once stopped, see pacing).
	-- (as far before it as a running game may overshoot a stop point: then it never passes the build's time)
	local early = overshootReserve() + 1
	local stopped = G.simStill()
	local function approach(at)
		-- (with exact steps, pacing already stops the game that far before a stop point and steps exactly from there: aimed
		-- at that early point as well, the two margins added up and the game stopped at the click, issue #34)
		if O.steps and not G.oldHolds then return at end
		local e = at - early * STEP
		if now < e or not stopped then return e end   -- (inside the margin while still running: stop where it is)
		return at
	end
	for _, r in ipairs(G.natRelease) do if not r.lead then local t = approach(r.at) if m == nil or t < m then m = t end end end
	for _, w in ipairs(G.natWait) do local t = approach(w.at) if m == nil or t < m then m = t end end
	-- other players' builds already received: this game must stop exactly at their time
	if (G.replayOut or 0) > 0 and G.frames - (G.replaySince or 0) > 600 then
		-- (0.9.3, #447: not while the engine makes no handshake, a save of the game: its answer comes after, see G.replayPendingBusy)
		if G.replayPendingBusy ~= nil and G.replayPendingBusy() then
			if not G.replayPend.holdTold then
				G.replayPend.holdTold = true
				log("replay without engine answer for 600 frames, the engine made " .. (G.replayPend.shakes or 0) .. " handshake(s) since (a save makes none): still held")
			end
		else
			log("replay without engine answer for 600 frames: hold released")
			G.replayOut = 0
		end
	end
	-- (stops and signals placed again after a build: all in its step, see G.placeStopsAfter; not more than a minute)
	if G.stopsAfterBusy and G.frames - G.stopsAfterBusy > 3600 then log("stops placed again: still busy after a minute, hold released"); G.stopsAfterBusy = nil end
	-- (at the time of the replay sent last when it was sent as the simulation came to it, see G.nstopWillStand)
	local gh = nil
	-- (only while the replay is under way: once its answers are back, nothing of it holds, as before)
	local replayBusy = (G.replayOut or 0) > 0 or G.frames < (G.replayQuiet or 0)
	if G.gateHolds and replayBusy and not (G.terrainBusy or G.coBusy or G.stopsAfterBusy) then gh = G.gateHolds() end
	if gh then
		-- (0.8, the gate: at the replay's step, not where the game is)
		if m == nil or gh < m then m = gh end
	elseif gh == nil and ((G.replayOut or 0) > 0 or G.frames < (G.replayQuiet or 0) or G.terrainBusy or G.coBusy or G.stopsAfterBusy) then
		if G.replayAt and G.replayAt > now and G.replayAt <= now + 8 * STEP then return G.replayAt end
		return now
	end
	-- (a player joining waits until the others announced at the same time have arrived too, see runNativeReplays; a replay due
	-- now waits until the engine is proven still, see G.sendStillWait)
	for _, a in ipairs(G.nativeQueue or {}) do
		if a.fn == "mpfCoJoin" and a.at <= now and (G.frames - (a.recvFrame or 0) < K.JOIN_GATHER or G.joinTurn(a) == false) then return now end
		-- A due join still waiting here is applied later in this frame (runNativeReplays, after this): released now, the "resume"
		-- of runPausedActions reached the simulation first and a batch of steps could run before G.coBusy held it again. The
		-- company was then created 4 or 5 steps late on that game, with other entity ids than on the others (0.5.13 night tests
		-- x2 and x4: company 5 entity 33903 on the host, 44955 on the client), and the games drifted later. MPFEVER_JOINHOLD=0: as before.
		if a.fn == "mpfCoJoin" and a.at <= now and G.joinHoldDue then
			if not a.dueHoldLogged then a.dueHoldLogged = true; log("companies: join " .. tostring(a.uid) .. " due at t=" .. tostring(a.at) .. " holds the game at t=" .. tostring(now) .. " until it is applied [frame " .. G.frames .. "]") end
			return now
		end
		if a.stillWait and a.at <= now then return now end
	end
	-- (0.8.3, #237: Wretched's warehouse edit pc:19, stamped t=28092200, was due on chris's game while the replay before it
	-- (dujuk#6:10) was still in the engine's hands; the action waited in the queue, but nothing held the game at its time any
	-- more (only actions still to come did, a.at > now): the game went on one step, released its own build there (t=28092400),
	-- then the edit came "1 step late after another build" and the host's game was reloaded. A due action not applied yet now
	-- holds the game where it is until it is applied, from the frame after it became due (that frame is as before: the
	-- action is sent later in it); not a paused one, which has its turns (see G.pt); not longer than 10 s each.
	-- MPFEVER_DUEHOLD=0: as before)
	-- (0.8.17: and a build held for the launcher's word on this game's refusal, see G.brokenWait: the game stands where it is)
	if G.replayBroken and G.brokenHolding and G.frames - G.brokenHolding <= 2 then return now end
	if os.getenv("MPFEVER_DUEHOLD") ~= "0" then
		for _, a in ipairs(G.nativeQueue or {}) do
			if a.at <= now and not a.paused and a.fn ~= "mpfCoJoin" then
				-- (the frame it becomes due, as before: it is sent later in this frame; kept past it, it holds)
				a.dueF = a.dueF or G.frames
				if G.frames > a.dueF and G.frames - a.dueF < 600 then
					if not a.dueHoldLogged then
						a.dueHoldLogged = true
						log("NATIVE REPLAY " .. tostring(a.uid) .. ": due at t=" .. tostring(a.at) .. ", the replay before it still under way: the game holds at t=" .. tostring(now) .. " [frame " .. G.frames .. "]")
					end
					return now
				end
			end
		end
	end
	for _, a in ipairs(G.nativeQueue or {}) do
		if a.at > now then local t = approach(a.at) if m == nil or t < m then m = t end end
	end
	return m
end

-- (0.7.1, issue #128) The host's mod commands that are not shipped: a mod that sends the same command again and again (it reads
-- the old value back until the command is applied, or forever when the command is refused) made one action per command for every
-- game. Improved Destination Displays names each vehicle after its destination every 2 s while the name differs: with the names
-- refused, 206000 commands for 60 vehicles in one session (176 different names), the logs above 100 MB, the game at half speed.
-- Left out: a name the entity already has on the host's game; the same command again within 10 s of game time (still on its
-- way); the same command a 4th time when the earlier ones changed nothing (refused on every game: a log line, then quiet until
-- the mod asks for something else on that entity). Another value for the same entity is always shipped (a vehicle's name going
-- back and forth between its two terminals). p: { fn, args, mod }; nameOf(entity): its name here (nil if none). Returns true to
-- leave it out. MPFEVER_MODDEDUP=0: every command shipped, as before
G.modSlots = {}
G.modSkip = function(p, now, nameOf)
	if os.getenv("MPFEVER_MODDEDUP") == "0" or type(p) ~= "table" or type(p.args) ~= "table" then return false end
	local e = p.args[1]
	if type(e) ~= "number" then return false end
	local okS, val = pcall(C.ser, { p.args[2], p.args[3], p.args[4] })
	val = okS and val or tostring(p.args[2])
	local key = tostring(p.fn) .. "|" .. e
	local slot = G.modSlots[key]
	if p.fn == "makeEntitySetNameCmd" and nameOf and type(p.args[2]) == "string" then
		local okN, cur = pcall(nameOf, e)
		if okN and cur == p.args[2] then
			if slot and slot.val == val then slot.fails = 0 end
			G.modSkipped = (G.modSkipped or 0) + 1
			return true
		end
	end
	now = tonumber(now) or 0
	if slot and slot.val == val then
		if now - slot.t < 10000 and now >= slot.t then G.modSkipped = (G.modSkipped or 0) + 1 return true end
		slot.fails = slot.fails + 1
		if slot.fails >= 3 then
			if not slot.told then
				slot.told = true
				log("mod command " .. tostring(p.fn) .. " of " .. tostring(p.mod) .. " on " .. e .. " changed nothing 3 times: no longer shipped until the mod asks for something else there")
			end
			G.modSkipped = (G.modSkipped or 0) + 1
			return true
		end
		slot.t = now
		return false
	end
	G.modSlots[key] = { val = val, t = now, fails = 0 }
	return false
end

-- (0.8.3, #232) Two mods that set the same entity's name in turn: Liniennamen (ln.script) names a bus "Bus 11", Betriebshof
-- (bh.script) names it "Bus 11 ... ~1~Hainichen ZOB" back, every 2 s of game time, forever (Florian's session of 2026-11-11: 72000
-- names shipped in 75 minutes, 147 vehicles; each value is new against the one before, so G.modSkip0 ships them all). Such a
-- back-and-forth (a value that comes back right after another one, 6 times within a minute each) is no longer shipped for 10
-- minutes of game time, then again until it goes on (2 more turns). Only the host ships these, so every game keeps the same
-- name; the name stays on one of the two mods' choices meanwhile, as it would flicker between them alone. MPFEVER_MODPINGPONG=0:
-- every turn shipped, as before
G.modPing = {}
G.modPingPong = function(p, now)
	if os.getenv("MPFEVER_MODPINGPONG") == "0" or type(p) ~= "table" or type(p.args) ~= "table" or type(p.args[1]) ~= "number" then return false end
	now = tonumber(now) or 0
	local okS, val = pcall(C.ser, { p.args[2], p.args[3], p.args[4] })
	val = okS and val or tostring(p.args[2])
	local key = tostring(p.fn) .. "|" .. p.args[1]
	local pp = G.modPing[key]
	if pp and pp.mute then
		if now >= pp.at and now < pp.mute then return true end
		pp.mute, pp.flips = nil, 4
	end
	if not pp then G.modPing[key] = { last = val, flips = 0, at = now } return false end
	if val == pp.last then return false end
	if val == pp.prev and now >= pp.at and now - pp.at < 60000 then pp.flips = pp.flips + 1 else pp.flips = 0 end
	pp.prev, pp.last, pp.at = pp.last, val, now
	if pp.flips >= 6 then
		pp.mute = now + 600000
		G.modPings = (G.modPings or 0) + 1
		if G.modPings <= 20 or G.modPings % 100 == 0 then
			log("mod command " .. tostring(p.fn) .. " of " .. tostring(p.mod) .. " on " .. p.args[1] .. ": two values in turn (two mods at odds?), "
				.. "not shipped for 10 minutes of game time [" .. G.modPings .. " so far]")
		end
		return true
	end
	return false
end


-- (0.7.1) The commands that the mods' GAME SCRIPTS send from their interface half (guiUpdate, guiHandleEvent of a *.gs.lua's
-- script). MPFever's interface hook (mpfever_ui.script.lua) wraps the commands of the interface's own state (windows, react
-- plugins), but a game script's interface half runs in the game scripts' interface state, with this bridge's: there nothing
-- was wrapped and such a command went to the engine of that game alone. Advanced Station Builder builds every station of
-- its anew after the player's build (links.unmark: without the setting that keeps it from snapping while it is placed), then
-- joins its throats and puts up their signals, all from its game script's guiUpdate on the builder's game: the player's
-- station lost the setting, the other games' kept it, and the checks found "conParams" apart 5 s after every station (the
-- user's dedicated server, 2026-11-05: 6 stations, every one). Such a command of a mod is now held here and shipped as the
-- interface's commands are (an "act_req" of ui.log, stamped and applied by every game at the same step), when
-- mpfever_modauto.lua says this game sends it (this player's own job within 15 s of their build, else the host's or the
-- owner company's game); else it is not sent here. Its callback is answered when the command is applied here, with the
-- engine's verdict (a mod that goes on with the next part of its job then sees the world with the first part in it). Only
-- commands from a mod's file are held: the game's own scripts and MPFever's are left as they are. In a session only.
-- MPFEVER_GSMODS=0: as before
G.gsHook = function()
	local okH, h = pcall(function()
		local t = package.loaded["mpfever_gs_hook"]
		if type(t) ~= "table" then t = { pending = {}, seq = 0 }; package.loaded["mpfever_gs_hook"] = t end
		return t
	end)
	return okH and h or nil
end
-- (0.9.4) A mod's command that another game sends (the host's, or the owner company's), or that a resynchronisation drops, was
-- never answered on this game: the mod waited for its callback in vain (Roadcraft Speed Limits, 2026-11-19/20, on the client
-- after its jobs: "Batch journal failed; reload the save to recover before further edits. Batch command callback did not
-- arrive"). Its callback is now called on the next frame: a success when another game sends the same command (applied on every
-- game, this one too), a failure when a resynchronisation drops it. MPFEVER_GSDROPCB=0: never answered, as before.
G.gsDropAnswer = function(h, cb, verdict, name, L)
	if type(cb) ~= "function" or os.getenv("MPFEVER_GSDROPCB") == "0" then return false end
	local ok = verdict == "drop"
	local function answer()
		local okc, errc = pcall(cb, nil, ok, {})
		if not okc and L then L("mods: the answer to " .. tostring(name) .. " (not sent from this game) failed in the mod: " .. tostring(errc):sub(1, 160)) end
	end
	if type(h) == "table" and type(h.later) == "function" then h.later(answer) else answer() end
	return true
end
-- the mods' files on the stack of a command being sent (getinfo: debug.getinfo; isMod(source): a mod's file)
G.gsSources = function(getinfo, isMod)
	local mods = {}
	for lv = 3, 40 do
		local info = getinfo(lv, "S")
		if not info then break end
		local src = tostring(info.source or "")
		if info.what ~= "C" and isMod(src) then mods[#mods + 1] = src end
	end
	return mods
end
-- the company a build command of a mod is made for (args: makeWorldBuildProposalCmd's (proposal, context, ...)), or nil
G.gsBuildOwner = function(args, reg)
	local function num(f) local ok, v = pcall(f); return (ok and type(v) == "number" and v >= 0) and v or nil end
	local p = num(function() return args[2].player end)
	if p then return CO.idOfEntity(reg, p) end
	p = num(function() return args[1].constructionsToAdd[1].playerEntity end)
	if p then return CO.idOfEntity(reg, p) end
	local e = num(function() return args[1].constructionsToRemove[1] end)
	if e then return CO.idOfEntity(reg, R.ownerOf(e)) end
	return nil
end
-- (test only, MPFEVER_ASBTEST=1: the autotest of 0.7.2) a minute after the start, the client calls Advanced Station Builder's
-- own links.unmark on a station of the savegame that still carries its marker, from this interface state as the mod's
-- guiUpdate does: the stack holds the mod's file by its game path only (MPFever's own frames are not a mod's). Half a minute
-- later every game logs how many stations still carry the marker (the same on every game when the command was shipped).
G.asbTest = function()
	if G.asbTestFin or os.getenv("MPFEVER_ASBTEST") ~= "1" or not G.session.started then return end
	G.asbTestAt = G.asbTestAt or (G.frames + 3600)
	if G.frames < G.asbTestAt then return end
	local links = ug_require("advanced_station_builder::/stations/advanced_station_builder/links.lua")
	local marked = links.markedStations(R.entitiesWith("CONSTRUCTION"))
	table.sort(marked)
	if not G.asbTestSent then
		G.asbTestSent = true
		log("ASBTEST: " .. #marked .. " stations with the marker: " .. C.ser(marked):sub(1, 200))
		if C.ROLE == "client" and #marked > 0 then
			package.loaded["mpfever_local_activity"] = os.clock()
			links.unmark({ marked[1] }, function(count, success) log("ASBTEST: unmark of " .. tostring(marked[1]) .. " answered: " .. tostring(count) .. " " .. tostring(success)) end)
		end
	elseif G.frames >= G.asbTestAt + 1800 then
		G.asbTestFin = true
		log("ASBTEST: after the test, " .. #marked .. " stations with the marker: " .. C.ser(marked):sub(1, 200))
	end
end
-- what to do with a game script's command (tag: { name, args }; mods: the mods' files on the stack; ctx: this bridge's facts;
-- MA: mpfever_modauto.lua; idle: seconds since this player's own last build): "send", "drop" or "resync", and why
-- (0.8.17) the public API in the game scripts' interface half (see SIM.installApi): this game's company, the host, the game that
-- should send a mod's automatic command
G.installApi = function()
	if G.api ~= nil or not SIM.MPAPI then return end
	G.api = false
	local okD, dbg = pcall(function() return debug end)
	G.api = SIM.MPAPI.install({
		half = "interface", version = C.MODVERSION, log = log,
		getinfo = okD and type(dbg) == "table" and dbg.getinfo or nil,
		role = function() return C.ACTIVE and C.ROLE or "solo" end,
		server = function() return C.SERVER end,
		mode = function() return type(R.CO) == "table" and R.CO.mode end,
		companyOf = function(e) return CO.idOfEntity(R.CO, e) end,
		entityOf = function(n) return CO.entityOf(R.CO, n) end,
		myCompany = function() return G.myCo end,
		ownerCompany = function(e) return CO.idOfEntity(R.CO, e) or CO.idOfEntity(R.CO, R.ownerOf(e)) end,
		gamePlayer = function() return api.engine.util.getPlayer() end,
	}) or false
end
G.gsVerdict = function(tag, mods, ctx, MA, idle)
	local facts = { auto = true, mod = true, role = ctx.role, separate = ctx.separate, strict = MA.strictOf(mods), idle = idle }
	-- (0.8.17) a mod that declared it decides itself which game sends (MPFever API, G.installApi)
	pcall(function() if SIM.MPAPI and G.api then facts.declared = SIM.MPAPI.declaredOf(G.api, mods) ~= nil end end)
	if ctx.separate and ctx.reg and ctx.myCo then
		pcall(function()
			local co = nil
			if type(tag.args[1]) == "number" then
				co = CO.idOfEntity(ctx.reg, R.ownerOf(tag.args[1]))
			elseif os.getenv("MPFEVER_GSOWNER") ~= "0" then
				-- (0.7.2) a build: the company it is made for (the Context's player, or its first construction's playerEntity, as
				-- Advanced Station Builder sets them to this game's player), else the owner of what it takes away
				co = G.gsBuildOwner(tag.args, ctx.reg)
			end
			if co then facts.owner = (co == ctx.myCo) and "mine" or "theirs" end
		end)
	end
	local verdict, why = MA.decide(facts)
	if verdict == "send" and ctx.resync then return "resync", "the resynchronisation is under way" end
	return verdict, why
end
G.installGsMods = function()
	local h = G.gsHook()
	if not h then return end
	-- (this bridge's facts for the wrapper, which a reload in the same state keeps: refreshed by every bridge)
	h.log = log
	h.ctx = function()
		local reg = R.CO
		return { role = C.ROLE, separate = type(reg) == "table" and reg.mode == "separate", myCo = G.myCo, reg = reg,
			resync = G.session and G.session.resync, rev = G.rev }
	end
	-- (0.9.4) the next frame of this state (G.gsDropAnswer)
	h.later = function(fn)
		if type(G.waits) == "table" and type(G.frames) == "number" then G.waits[#G.waits + 1] = { at = G.frames + 1, fn = fn } else fn() end
	end
	if h.installed or os.getenv("MPFEVER_GSMODS") == "0" or not C.ACTIVE then return end
	local okD, getinfo = pcall(function() return debug.getinfo end)
	if not okD or type(getinfo) ~= "function" then log("game scripts' interface commands: no debug library here, not watched"); h.installed = true; return end
	local okM, MA = pcall(ug_require, "mpfever_modauto.lua")
	if not (okM and type(MA) == "table") then okM, MA = pcall(ug_require, "mpfever_1::/mpfever_modauto.lua") end
	if not (okM and type(MA) == "table") then log("game scripts' interface commands: mpfever_modauto.lua not reachable, not watched"); h.installed = true; return end
	local orig = C.origCmds()
	if orig.sendCommand and api.cmd.sendCommand ~= orig.sendCommand then
		h.installed = true
		log("game scripts' interface commands: this state's commands are watched by the interface's hook already")
		return
	end
	local origSend = orig.sendCommand or api.cmd.sendCommand
	local tags = setmetatable({}, { __mode = "k" })
	local wrapped = 0
	for _, name in ipairs(C.FACTORIES) do
		local fn = nil
		pcall(function() fn = api.cmd[name] end)
		if fn ~= nil and name ~= "makeGameSetSpeedCmd" then
			local okW = pcall(function()
				api.cmd[name] = function(...)
					local cmd = fn(...)
					if cmd ~= nil then tags[cmd] = { name = name, args = { n = select("#", ...), ... } } end
					return cmd
				end
			end)
			if okW then wrapped = wrapped + 1 end
		end
	end
	h.tok = "gsmod-" .. tostring(os.time()) .. "-" .. C.NAME
	h.seen = {}
	local okS = pcall(function()
		api.cmd.sendCommand = function(cmd, cb, progress)
			local tag = cmd ~= nil and tags[cmd] or nil
			local ctx = tag and h.ctx and h.ctx() or nil
			if tag == nil or not ctx or (ctx.role ~= "host" and ctx.role ~= "client") then return origSend(cmd, cb, progress) end
			local mods = G.gsSources(getinfo, MA.isModSource)
			if #mods == 0 then return origSend(cmd, cb, progress) end
			local L = h.log or log
			local label = MA.label(mods[1])
			local okP, tb = pcall(function() return package.loaded["mpfever_local_activity"] end)
			local verdict, why = G.gsVerdict(tag, mods, ctx, MA, (okP and type(tb) == "number") and (os.clock() - tb) or nil)
			local key = label .. "/" .. tag.name .. "/" .. verdict
			h.seen[key] = (h.seen[key] or 0) + 1
			local n = h.seen[key]
			if verdict ~= "send" then
				if n <= 3 or n % 200 == 0 then L("mods: " .. tag.name .. " of the game script " .. label .. " not sent from this game: " .. tostring(why) .. " x" .. n) end
				pcall(G.gsDropAnswer, h, cb, verdict, tag.name, L)
				return
			end
			local okm, margs = pcall(function()
				local r = { n = tag.args.n }
				for i = 1, tag.args.n do r[i] = C.marshal(tag.args[i]) end
				return r
			end)
			if not okm then
				L("mods: " .. tag.name .. " of the game script " .. label .. " cannot be shipped (" .. tostring(margs):sub(1, 100) .. "): applied here only (desync risk)")
				return origSend(cmd, cb, progress)
			end
			pcall(R.translateOut, tag.name, margs, ctx.rev or {})
			h.seq = h.seq + 1
			C.appendFile(C.DIR .. BS .. "ui.log", C.line("act_req", { tok = h.tok, id = h.seq, fn = tag.name, args = margs }))
			if cb then h.pending[h.seq] = { cb = cb, at = os.clock(), name = tag.name } end
			if n <= 5 or n % 100 == 0 then L("mods: " .. tag.name .. " of the game script " .. label .. " shipped as " .. h.tok .. "#" .. h.seq .. " (" .. tostring(why) .. ") x" .. n) end
		end
	end)
	h.installed = true
	log("game scripts' interface commands: " .. (okS and ("watched (" .. wrapped .. " factories); a mod's command is shipped as the interface's") or "NOT watched (sendCommand could not be replaced)"))
end
-- the answer to a game script's command shipped above: its callback, when it was applied here (r: a result of the simulation)
G.gsAnswer = function(r)
	local h = package.loaded["mpfever_gs_hook"]
	if type(h) ~= "table" or type(r) ~= "table" or r.tok == nil or r.tok ~= h.tok then return end
	local w = h.pending[r.id]
	if not w then return end
	h.pending[r.id] = nil
	local ok, err = pcall(w.cb, nil, r.success == true, {})
	if not ok and h.log then h.log("mods: the answer to " .. tostring(w.name) .. " #" .. tostring(r.id) .. " failed in the mod: " .. tostring(err):sub(1, 160)) end
end

-- Builds made while the session is paused all have the same time: each game applied its own at once and the others' when they
-- came, so two players building within the network's delay built in a different order on each game (a session of the friends:
-- a station and a bulldozing, one segment more on one game, a resync). Each paused build now takes a turn from the host
-- (announced with "nat_ticket" to every game, in the order the host gave them) and every game applies them in that order: its
-- own builds wait for the turns before them to be applied here. A turn that never comes is skipped after 30 s (desync risk).
-- MPFEVER_PAUSEDORDER=0: as before.
G.pt = { next = 1, done = 0, of = {}, skip = {}, seen = false }
G.ptOn = os.getenv("MPFEVER_PAUSEDORDER") ~= "0"
-- (0.8.8, #296: this game's own build of a pause still waits for its turn once the pause is over, see runNativeRelease)
G.ptAfterPause = os.getenv("MPFEVER_PTAFTERPAUSE") ~= "0"
-- (0.8.8, #297) A build made as a pause begins: the session's pause time is known here, this game's clock is still before it,
-- and the build's stamp falls at it or past it. It was not a build of the pause (no turn), yet it was applied in the pause: the
-- games go to its time and stand there, and the builds the other players then make in the pause take that same time, with turns.
-- Nothing ordered the one against the others (the rank of the names is not used in a pause): dujuk's street, stamped 6385600
-- eight steps before the pause of 6384400, was built first on dujuk's game, second on chris's and last on the host's, among
-- chris's five builds of the pause (other ids on each game, a resynchronisation). Such a build is now a build of the pause: its
-- time is the pause's, it takes its turn from the host and is not shipped at the click. MPFEVER_PAUSEEDGE=0: as before.
G.pauseEdgeOn = os.getenv("MPFEVER_PAUSEEDGE") ~= "0"
G.pauseEdge = function(now, stamp)
	local p = G.session.pauseAt
	return G.pauseEdgeOn and G.ptOn and p ~= nil and now < p and stamp >= p
end
G.ptKey = function(origin, id) return tostring(origin) .. ":" .. tostring(id) end
G.ptTicket = function(origin, id, seq)
	-- (the first turn this game hears of: the ones before it were made before this game was loaded)
	if not G.pt.seen then G.pt.seen = true; if G.pt.done < seq - 1 then G.pt.done = seq - 1 end end
	G.pt.of[G.ptKey(origin, id)] = seq
	if seq >= G.pt.next then G.pt.next = seq + 1 end
	-- (0.8.17, see G.ptStray: its build already applied here as an ordinary one)
	if G.ptStrayOn() and G.pt.applied and G.pt.applied[G.ptKey(origin, id)] and seq > G.pt.done then
		G.pt.skip[seq] = true
		log("paused build " .. G.ptKey(origin, id) .. ": turn " .. seq .. " given after the build was applied here (not in a pause): not waited for")
	end
end
-- (0.8.17, #405: lulei's bulldozer, native build 138, made as a short pause began, took turn 3 from the host; released at its turn
-- on lulei's game it landed 2 steps late, after the pause, and was shipped as an ordinary build (lulei#1:58): the host applied it
-- as one, so turn 3 was never done there. 12 minutes later the next pause's turns 4 and 5 waited for it: the host stood 60 s, then
-- skipped it ("never applied here in 30 s").) A build that has a turn but is applied as an ordinary build (or its turn given
-- after) has its turn passed over, not waited for. MPFEVER_PTSTRAY=0: as before
G.ptStrayOn = function() return os.getenv("MPFEVER_PTSTRAY") ~= "0" end
G.ptStray = function(origin, natId)
	if not G.ptStrayOn() or natId == nil then return end
	local key = G.ptKey(origin, natId)
	G.pt.applied = G.pt.applied or {}
	G.pt.applied[key] = true
	local s = G.pt.of[key]
	if type(s) == "number" and s > G.pt.done and not G.pt.skip[s] then
		G.pt.skip[s] = true
		log("paused build " .. key .. ": its turn " .. s .. " passed over, the build applied here as an ordinary one (not in a pause)")
	end
end
G.ptIssue = function(origin, id)
	if C.ROLE ~= "host" or not G.ptOn then return end
	local seq = G.pt.next
	G.ptTicket(origin, id, seq)
	send("nat_ticket", { origin = origin, id = id, seq = seq })
	log((tostring(id):match("^a%d") and "paused action " or "paused build ") .. G.ptKey(origin, id) .. ": turn " .. seq)
end
G.ptAdvance = function()
	while G.pt.skip[G.pt.done + 1] do G.pt.skip[G.pt.done + 1] = nil; G.pt.done = G.pt.done + 1 end
end
G.ptMayGo = function(seq)
	if not seq then return true end
	G.ptAdvance()
	if G.pt.done >= seq - 1 then G.pt.waitSince = nil; return true end
	G.pt.waitSince = G.pt.waitSince or G.frames
	if G.frames - G.pt.waitSince > 1800 then
		log("paused build turn " .. (G.pt.done + 1) .. " never applied here in 30 s: skipped (desync risk)")
		G.pt.done = G.pt.done + 1
		G.pt.waitSince = nil
		return G.ptMayGo(seq)
	end
	return false
end
G.ptDone = function(seq)
	if seq and seq > G.pt.done then G.pt.done = seq end
	G.pt.waitSince = nil
end
H.nat_ticket = function(from, p)
	if type(p.seq) == "number" then G.ptTicket(p.origin, p.id, p.seq) end
end

-- The players' announcements made in a pause (the start of a session, a resynchronisation's load) all have the same time. Each
-- game applied them in its own order: the host its own at once, a player in the order of the names, and with two new players
-- each game gave them other company numbers (a session of 2026-10-25: the host made a company 6 for the client that the client
-- never made, its money and loans differed at every check). Every announcement made in a pause now takes a turn from the host,
-- among the paused builds (G.pt), and every game applies them in that order; one whose turn has not come in 10 s goes as before.
-- MPFEVER_JOINTURNS=0: as before.
G.joinTurns = G.ptOn and os.getenv("MPFEVER_JOINTURNS") ~= "0"
G.joinTurnId = function(a) return "co" .. tostring(a.oseq) end
-- the turn of a paused announcement: its number, false while it has none yet (wait), nil when it needs none
G.joinTurn = function(a)
	if a.fn ~= "mpfCoJoin" or not a.paused or not G.joinTurns then return nil end
	local seq = G.pt.of[G.ptKey(a.origin, G.joinTurnId(a))]
	if seq then return seq end
	if G.frames - (a.recvFrame or G.frames) > 600 then
		if not a.turnLogged then log("companies: no turn from the host for the announcement " .. tostring(a.uid) .. " in 10 s: applied as before") end
		a.turnLogged = true
		return nil
	end
	return false
end
-- (0.9.4, #437 #438: magnu's and williamcolberg's sessions of 2026-11-19, 18 s lost at every start) A checkpoint due while a company
-- join is under way here waits for it (MPFEVER_COHASHWAIT), and every paused action after it waited too, also one whose turn comes
-- before the join's: the host's options event of the session's start (turn 2) waited for the checkpoint, the checkpoint for
-- williamcolberg's join (turn 3), the join for turn 2. Nothing moved until turn 2 was skipped ("paused build turn 2 never applied
-- here in 30 s: skipped (desync risk)"), on every game. Such an action now goes: true when `turn` comes before the turn of every
-- join due here, none of them being applied yet. MPFEVER_JOINTURNFIRST=0: it waits, as before.
G.turnBeforeJoins = function(turn, now)
	if type(turn) ~= "number" or os.getenv("MPFEVER_JOINTURNFIRST") == "0" or G.coBusy ~= nil then return false end
	local any = false
	for _, q in ipairs(G.nativeQueue) do
		if q.fn == "mpfCoJoin" and (now == nil or q.at <= now) then
			local jt = G.joinTurn(q)
			if type(jt) ~= "number" or jt <= turn then return false end
			any = true
		end
	end
	return any
end

-- Every other action made in a pause (a line edited, a vehicle bought, a name) took no turn: each game applied its own at once and
-- the others' when they came, so an action and another player's build went in a different order on each game. A line edited on
-- the host just before a stop of the client's was built there, and just after it on the client's (a session of the friends,
-- 2026-10-25 22:10:47): the build took other free entity ids on each game, every vehicle bought after it got another id, and the
-- games were reloaded 3 minutes later. Each paused action now takes a turn from the host among the paused builds (G.pt), and every
-- game applies it in that order; one whose turn has not come in 10 s goes as before. MPFEVER_ACTTURNS=0: as before.
G.actTurns = G.ptOn and os.getenv("MPFEVER_ACTTURNS") ~= "0"
-- (with its time: a player's action counter starts again from 1 when its game loads, and a turn kept from an earlier pause would
-- let the new action go out of its turn)
G.actTurnId = function(a) return "a" .. tostring(a.oseq) .. "@" .. tostring(a.at) end
-- the turn of a paused action: its number, false while it has none yet (wait), nil when it needs none
G.actTurn = function(a)
	if not a.paused or not G.actTurns or a.kind == "hash" or a.fn == "mpfCoJoin" or a.oseq == nil then return nil end
	local seq = G.pt.of[G.ptKey(a.origin, G.actTurnId(a))]
	if seq then return seq end
	a.turnSince = a.turnSince or G.frames
	if G.frames - a.turnSince > 600 then
		if not a.turnLogged then log("paused action " .. tostring(a.uid) .. ": no turn from the host in 10 s, applied as before (desync risk)") end
		a.turnLogged = true
		return nil
	end
	return false
end

H.nat_pending = function(from, p)
	if p.origin == G.me then return end
	if p.paused then G.ptIssue(p.origin, p.id) end
	pcall(G.noteOthers, { origin = p.origin, at = p.at, native = true })
	logMargin("nat_pending", p.at, p.origin, p.lead)
	G.natWait[#G.natWait + 1] = { origin = p.origin, id = p.id, at = p.at, since = G.frames, sinceT = os.clock(), lead = p.lead }
	if p.lead then
		-- BUILDLEAD: the builder released it at once; the time is only the earliest the build can land at (its game's time when it
		-- was released), the real one comes with the build (nativeReceived). Holding there keeps this game from passing it.
		local okT, nowT = pcall(gameTime)
		log("BUILDLEAD native build of " .. tostring(p.origin) .. " released at once at t=" .. tostring(p.at) .. " (this game is at " .. tostring(okT and nowT or "?") .. "): holding there until it arrives")
		if okT and p.at < nowT then
			log("BUILDLEAD WARNING: this game is already past t=" .. tostring(p.at) .. ": the build will land late here (desync risk)")
			G.aheadLocked = true
		end
	else
		log("native build of " .. tostring(p.origin) .. " announced for t=" .. tostring(p.at) .. ": holding there")
	end
end

-- While the build waits for its game time (about two seconds), a translucent circle on the ground where the player
-- clicked shows that it is on its way (no interface element: the world's own zone drawing). Removed once shipped.
G.pendingMarks = {}
local function markPending(id, at)
	local ok, err = pcall(function()
		local pos = at
		if not pos then
			local m = api.gui.mouse
			if not (m and m.hasTerrainPosition and m.hasTerrainPosition()) then return end
			pos = m.getTerrainPosition()
		end
		api.gui.mission.setZoneCircle("mpfever_pending_" .. id, api.type.Vec2f.new(pos.x, pos.y), 14, true,
			api.type.Vec4f.new(1.0, 0.75, 0.1, 0.45), false, false)
		G.pendingMarks[id] = G.frames
	end)
	if not ok then log("pending mark failed: " .. tostring(err)) end
end

local function refreshPendingMarks()
	if next(G.pendingMarks) == nil then return end
	local live = {}
	for _, r in ipairs(G.natRelease) do live[r.id] = true end
	for _, e in ipairs(G.natShipIds or {}) do live[e.id] = true end
	for id, since in pairs(G.pendingMarks) do
		if not live[id] or G.frames - since > 900 then
			pcall(api.gui.mission.removeZone, "mpfever_pending_" .. id)
			G.pendingMarks[id] = nil
		end
	end
end

-- terrain edits: the cells the DLL copied when the engine applied an edit here (to ship), and the verdicts on the ones
-- received (injected into the empty grid the replay sends)
G.terrainBlobs = {}
G.terrainIn = {}
G.lastBlobId = 0
-- the ground under a patch of cells (a diagnostic: the same sum in two games means the same ground)
G.terrainSum = function(x0, y0, w, h)
	local sum, n = 0, 0
	for i = 0, math.min(w, 24) - 1 do
		for j = 0, math.min(h, 24) - 1 do
			local z = nil
			pcall(function() z = api.engine.terrain.getBaseHeightAt(api.type.Vec2f.new((x0 + i + 0.5) * 4, (y0 + j + 0.5) * 4)) end)
			if type(z) == "number" then sum = sum + z; n = n + 1 end
		end
	end
	return string.format("%.3f over %d points", sum, n)
end
local function pollNativeEvents()
	refreshPendingMarks()
	for _, line in ipairs(readLines("native_events.log", "natOff")) do
		local tid, tx0, ty0, tw, th, tlen, tfnv, textra = line:match("^terrain (%d+) (%-?%d+) (%-?%d+) (%d+) (%d+) (%d+) (%x+) (%d+)")
		if tid then
			terrainLead("edit")
			G.terrainBlobs[#G.terrainBlobs + 1] ={ id = tonumber(tid), x0 = tonumber(tx0), y0 = tonumber(ty0), w = tonumber(tw),
				h = tonumber(th), len = tonumber(tlen), fnv = tfnv, extra = tonumber(textra), frame = G.frames }
			while #G.terrainBlobs > 12 do table.remove(G.terrainBlobs, 1) end
		end
		local rid, rst = line:match("^terrain_in (%d+) (%a+)")
		if rid then G.terrainIn[tonumber(rid)] = rst end
		-- (0.8.9) a new stop or signal of a held build, as its command holds it (see G.preshipObjects)
		local eid, erank, ebits, emod, epath = line:match("^deferred_eo (%d+) (%d+) (%x+) ([^|]*)|(.*)$")
		if eid then pcall(G.noteEo, tonumber(eid), tonumber(erank), ebits, emod, epath) end
		local id = tonumber(line:match("^deferred (%d+)"))
		if id and G.resyncRefuse("native build " .. id) then
			-- (held by the DLL: dropped there, never given to the engine)
			nativeCtl("dropid " .. id)
			id = nil
		end
		-- (0.6) refused by a game option (a module's allow, with the build the tool applied when it is known: see G.featTool):
		-- dropped by the DLL as a build made during a resynchronisation, never announced to the others
		if id and G.featOn and G.featAllow and G.featRefuse({ fn = "nativeBuild", native = true, natId = id, proposal = G.featTakeTool() }) then
			nativeCtl("dropid " .. id)
			id = nil
		end
		if id then
			-- the tool's Context flags (1 gatherBuildings, 2 terrain alignment, 4 street graph cleanup; 32 = known), shipped with the build
			local cbits = tonumber(line:match("^deferred %d+ (%d+)"))
			if cbits then G.natCtx = G.natCtx or {}; G.natCtx[id] = cbits end
			-- and the interface's refundable entities as the tool had them (what this player just built, given back when
			-- demolished): read now, before the build is applied, and shipped with it (see refundInto)
			pcall(function()
				local rf = C.refundList(api.gui.construction.getRefundableEntities())
				G.natRefund = G.natRefund or {}
				G.natRefund[id] = rf
				G.refundLogged = (G.refundLogged or 0) + 1
				if G.refundLogged <= 3 then log("native build " .. id .. ": refundable entities " .. C.ser(rf):sub(1, 300)) end
			end)
			local now = gameTime()
			local paused = G.session.pauseAt ~= nil and now >= G.session.pauseAt
			-- (0.8.8, #297: or made as the pause begins, see G.pauseEdge)
			local edge = not paused and G.pauseEdge ~= nil and G.pauseEdge(now, stampFor(now) + STEP)
			if edge then
				paused = true
				log("native build " .. id .. " made as the pause begins (now " .. now .. ", the pause at " .. tostring(G.session.pauseAt) .. "): a build of the pause, in its turn")
			end
			-- BUILDLEAD: this game leads, and the others stay well behind it: no hold, no circle on the ground, the build goes to the
			-- engine in this very frame (runNativeRelease). It is announced for the time this game is at: the earliest it can land at.
			local lead, why = false, nil
			if G.buildLead then G.leadRefusedCheck(true) end
			if G.buildLead and not paused then lead, why = G.buildLeadState() end
			if G.buildLead and paused then why = leadLevel() > 0 and "the session is paused" or "no tool in hand" end
			if not paused then pcall(G.leadFromBuild, lead, why) end
			-- (sharing system) this company's own build, judged as the other games will judge it at its stamp: see G.ownerSelfClick
			local leftOut = false
			if C.ROLE and G.myCo and G.cmode == "separate" then
				local okL, resL = pcall(G.ownerSelfClick, id, lead and now or (paused and math.max(pausedStamp(now), edge and G.session.pauseAt or 0) or (stampFor(now) + STEP)))
				leftOut = okL and resL == true
			end
			if leftOut then
				-- (nothing to hold, announce or ship)
			elseif lead then
				G.natRelease[#G.natRelease + 1] = { id = id, at = now, lead = true }
				send("nat_pending", { origin = G.me, at = now, id = id, lead = true })
				G.leadStats.atOnce = G.leadStats.atOnce + 1
				log("BUILDLEAD native build " .. id .. " released at once at t=" .. now .. " (it lands at this step or a few later) [frame " .. G.frames .. "]")
			else
				markPending(id)
				local at = paused and math.max(pausedStamp(now), edge and G.session.pauseAt or 0) or (stampFor(now) + STEP)
				-- (paused: released in its turn, see G.pt)
				local pt = paused and G.ptOn or nil
				-- (t0, copy: see G.restale)
				G.natRelease[#G.natRelease + 1] = { id = id, at = at, paused = pt, frame0 = G.frames, t0 = now, copy = G.takeToolCopy() }
				-- (0.7.7, RESTALE v2: what the build names already standing, as this game has it at the click)
				do local okM, errM = pcall(G.restaleMark, G.natRelease[#G.natRelease]); if not okM then log("RESTALE mark: " .. tostring(errM):sub(1, 200)) end end
				if pt then G.ptIssue(G.me, id) end
				send("nat_pending", { origin = G.me, at = at, id = id, paused = pt })
				-- (0.8, no wait: its copy goes to the other games now, after its announcement, see G.preship)
				if not paused and G.preship then pcall(G.preship, G.natRelease[#G.natRelease]) end
				log("native build " .. id .. " held by the DLL, released at t=" .. at .. " (now " .. now .. ") [frame " .. G.frames .. "]")
				-- (with a tool in hand, the reason it is held the usual way: which test of G.buildLeadState failed)
				if G.buildLead and why ~= "no tool in hand" then
					G.leadStats.held = G.leadStats.held + 1
					log("BUILDLEAD native build " .. id .. " held the usual way: " .. tostring(why))
				end
			end
		end
	end
end

-- A tool's build is computed when the player clicks (the ground it aligns, the town buildings it takes away: the proposal itself
-- carries them), held about two seconds, then applied as it was computed. Another player's build landing in between (19 industry
-- extensions next to a track the player was taking away, 2026-10-25; two streets of one junction upgraded at once, the restale
-- scenario) changed the place: the builder applied its computation of the click, every other game computed the build again from
-- what was shipped, and the games went apart (town statistics, entity ids: a reload). Now the proposal the tool applied is kept
-- (its compact form, the one a capture ships), and when another player's build or world action was applied here since the click,
-- or is stamped between the click and the release, the held build is not given to the engine: it is shipped as it is and this
-- game replays it too, by the same way as the others (as the edits from a window, G.uiEdit): every game computes it at the same
-- moment from the same data. Not in the separate companies mode, where the tool's proposal names the savegame's company (the
-- native module gives its build this player's company, not a replay). MPFEVER_RESTALE=0: as before.
-- OFF by default since 0.5.12 (MPFEVER_RESTALE=1 turns it on): the tool's own command is then never given to the engine, and the
-- tool waits for its answer for ever. The stop tool, for one, marks itself busy when it sends a build and only that answer frees
-- it: the tool stayed dead until the next reload (issue #91, one company per player: "build cancelled" then no more stops,
-- bulldozer, modules, streets; in one report 2 of 6 builds were cancelled, by builds anywhere on the map). The answer cannot be
-- made up either: the tool reads the build's result from it and the engine asserts on a build that was not applied. A build
-- made where another player built in the same second is applied as the tool computed it, as before 0.5.7, and if the games then
-- differ, the host's game is reloaded everywhere.
G.restaleOn = os.getenv("MPFEVER_RESTALE") == "1"
-- (0.7.7, RESTALE v2) On by default, only with a native module that refuses a held build on purpose (failid, native_state.txt):
-- the tool's own command then still goes to the engine in its turn and is refused there as the engine refuses a command naming
-- an entity that is gone, so the tool gets its answer and is never left busy (#91). And only a real race: another player's build
-- applied or stamped since the click (G.restaleWhy) AND what the held build names already standing changed since the click (its
-- references' fingerprint, as PRESHIP takes it: nodes, segments, constructions; G.restaleNeed). In #133, 29 of 39 held builds had
-- another player's build land meanwhile, none of them on the same place: those are applied as the tool computed them, as before.
-- In a real race the builder ships the tool's copy and replays it as every other game does (it stands for its own replay, 0.3 to
-- 1.2 s): every game computes it on the same world. A build that names nothing already standing cannot go stale (a collision of
-- two new pieces: the engine checks it again at Apply on every game). A stop or a signal: as before (a copy replayed as a street
-- proposal lost its stop, 0.7.5). MPFEVER_RESTALE=0: off; MPFEVER_RESTALE=1: the old rule (any change since the click);
-- MPFEVER_RESTALEFORCE=1 (tests): every held build with a copy takes the replay path
G.failidOn = function()
	if G.failidState == nil then
		local f = C.IO and C.IO.open(C.DIR .. BS .. "native_state.txt", "rb")
		local t = f and f:read("*a") or ""
		if f then f:close() end
		G.failidState = t:find("failid=1", 1, true) ~= nil
	end
	return G.failidState
end
G.restaleV2 = function()
	return os.getenv("MPFEVER_RESTALE") ~= "0" and not G.restaleOn and G.failidOn()
end
G.othersAt = {}
G.worldFrame = 0
-- the tool's event when it applies a build ({proposal, data} by position or by name): its compact form, for G.restale
-- (0.7.4) The tool's events in the order a real tool sends them (a station, a depot, a street: the manual test x1 of 2026-11-07):
-- builder.proposalPrepareForApply, then the tool's command (held by the native module: "deferred", read a frame or two later),
-- and builder.proposalApply only once the engine has APPLIED the build (its new entities already have their ids), after the
-- held build was released. The copy taken at proposalApply (0.7.3) came after the held build had been announced: a real tool's
-- build was never shipped at the click (only the autotests' builds, whose copy is their command's proposal), and a copy left over
-- could be taken by the player's next build within 5 frames (shipped with the wrong copy: a reload). The copy is now taken at
-- proposalPrepareForApply, the very proposal the tool sends next. MPFEVER_TOOLCOPYAPPLY=1: at proposalApply, as before
G.toolCopyAtApply = function() return os.getenv("MPFEVER_TOOLCOPYAPPLY") == "1" end
G.toolPrepares = {}
G.toolPrepared = function(param, id)
	if id then G.toolPrepares[tostring(id)] = true end
	if os.getenv("MPFEVER_TOOLDUMP") == "1" then pcall(G.toolDump, param, "prepare") end
	if G.toolCopyAtApply() then return end
	G.toolCopyFrom(param)
	if G.toolCopy then G.toolCopy.at = "prepare"; G.toolCopy.tool = id and tostring(id) end
end
-- The street tool (and the tools like it) prepares nothing: it applies the proposal it shows, the last one of its
-- builder.proposalCreate events (its preview, sent again at every move of the mouse). That one is the copy of its build. Only for
-- the tools never seen preparing their builds (the construction tool's copy is its prepared proposal), only while builds are
-- shipped at the click, and never one that took more than 8 ms to read (then not for the next second: a big preview at every move
-- of the mouse would slow the interface down). Its builder compares its capture with it and reloads the host's game when they differ:
-- the share of copies alike is in the PRESHIP lines. MPFEVER_PRECREATE=0: none, as before
G.toolCreated = function(id, param)
	local tool = tostring(id)
	-- (0.8.9 research, MPFEVER_TOOLDUMP=1: the previews too, to see what a stop's preview holds before the click)
	if os.getenv("MPFEVER_TOOLDUMP") == "1" then pcall(G.toolDump, param, "create " .. tool) end
	G.lastCreate = { frame = G.frames, tool = tool }
	if G.toolPrepares[tool] or G.toolCopyAtApply() or os.getenv("MPFEVER_PRECREATE") == "0" then return end
	if not ((G.preshipOn and G.preshipOn()) or (G.restaleV2() and G.othersBusy())) or not G.session.started then return end
	if (G.createSlowUntil or 0) > os.clock() then return end
	local crit = false
	pcall(function() crit = param[2].errorState.critical == true end)
	if crit then return end
	local c0 = os.clock()
	G.toolCopyFrom(param)
	local dt = os.clock() - c0
	if dt > 0.008 then
		G.createSlowUntil = os.clock() + 1
		if (G.createSlowN or 0) < 5 then G.createSlowN = (G.createSlowN or 0) + 1; log("held builds: the " .. tool .. " tool's preview took " .. string.format("%.0f", dt * 1000) .. " ms to read: not read for a second") end
	end
	if G.toolCopy then G.toolCopy.at = "create"; G.toolCopy.tool = tool end
end
G.toolApplied = function(param)
	-- (0.7.4 research, MPFEVER_TOOLDUMP=1: the tool's proposal as the tool hands it over, to tool_builds.txt, see G.toolDump)
	if os.getenv("MPFEVER_TOOLDUMP") == "1" then pcall(G.toolDump, param, "apply") end
	if not G.toolCopyAtApply() then return end
	G.toolCopyFrom(param)
end
G.toolCopyFrom = function(param)
	local pre = G.preshipOn and G.preshipOn()
	-- (v2: only while another player builds, see G.othersBusy: the copy costs 1 to 40 ms at the click)
	local v2 = G.restaleV2() and G.othersBusy()
	if not (G.restaleOn or pre or v2) or not G.session.started or (G.cmode == "separate" and not pre and not v2) then return end
	local pr = type(param) == "table" and (param[1] or param.proposal) or nil
	if pr == nil then return end
	local ok, compact = pcall(C.compactProposal, pr)
	-- (a copy with nothing in it is never used: replayed, the player's build would be lost on every game)
	local function hasContent(m)
		if #(m.toAdd or {}) > 0 or #(m.toRemove or {}) > 0 then return true end
		for _, k in ipairs({ "addedNodes", "addedSegments", "removedNodes", "removedSegments", "edgeObjectsToAdd", "edgeObjectsToRemove" }) do
			if #((m.proposal or {})[k] or {}) > 0 then return true end
		end
		return false
	end
	if ok and type(compact) == "table" and hasContent(compact) then
		G.toolCopy = { frame = G.frames, compact = compact }
	else
		G.toolCopy = nil
		if not G.toolCopyErr then
			G.toolCopyErr = true
			log("held builds: the tool's proposal could not be read (" .. (ok and "nothing in it" or shortErr(compact)) .. "): not replayed here when another player builds meanwhile")
		end
	end
end
-- (research) the tool's proposal and its data, then a clone of it after makeProposalData (does the engine's computation fill the
-- constructions' frozen nodes, the street part of their tracks, the town buildings it takes away?)
G.toolDump = function(param, tag)
	G.toolDumps = (G.toolDumps or 0) + 1
	if G.toolDumps > 24 then return end
	local pr = type(param) == "table" and (param[1] or param.proposal) or nil
	local data = type(param) == "table" and (param[2] or param.data) or nil
	if pr == nil then return end
	local f = C.DIR .. BS .. "tool_builds.txt"
	local function sizes(p)
		local t = {}
		pcall(function() t[#t + 1] = "toAdd " .. #p.toAdd end)
		pcall(function() t[#t + 1] = "toRemove " .. #p.toRemove end)
		pcall(function()
			local sp = p.proposal
			t[#t + 1] = "+nodes " .. #sp.addedNodes .. " -nodes " .. #sp.removedNodes .. " +segs " .. #sp.addedSegments .. " -segs " .. #sp.removedSegments
				.. " +eo " .. #sp.edgeObjectsToAdd .. " cfg+ " .. #sp.nodeConfigsToAdd
		end)
		pcall(function()
			for i = 1, #p.toAdd do
				local ce = p.toAdd[i]
				local c = ce.construction
				local fz, fe, tb, ns = "?", "?", "?", "?"
				pcall(function() fz = #c.frozenNodes end)
				pcall(function() fe = #c.frozenEdges end)
				pcall(function() tb = #c.townBuildings end)
				pcall(function() ns = #c.subconstructions end)
				local direct = "?"
				pcall(function() direct = tostring(ce.frozenNodes and #ce.frozenNodes) end)
				t[#t + 1] = "con" .. i .. " " .. tostring(ce.fileName) .. " frozenNodes " .. fz .. " frozenEdges " .. fe .. " townBuildings " .. tb
					.. " subcons " .. ns .. " ce.frozenNodes " .. direct
			end
		end)
		return table.concat(t, "; ")
	end
	local out = { "==== tool build " .. G.toolDumps .. " (" .. tostring(tag) .. ") frame " .. G.frames .. " t=" .. tostring(gameTime()), "tool: " .. sizes(pr) }
	pcall(function()
		out[#out + 1] = "data: costs " .. tostring(data.costs) .. " old2new " .. C.ser(C.marshal(data.old2new)):sub(1, 200)
			.. " buildings " .. #data.collisionInfo.buildingEntities .. " collisions " .. #data.collisionInfo.collisionEntities
			.. " critical " .. tostring(data.errorState.critical)
	end)
	-- (0.8.9 research: what the tool's proposal holds for its new stops and signals, to ship them at the click: their construction
	-- and their place on the segment, see G.preship)
	pcall(function()
		local sp = pr.proposal
		local l = sp.edgeObjectsToAdd
		out[#out + 1] = "edge objects: " .. #l .. "; proposal members " .. table.concat(C.members(sp) or {}, ",")
		for i = 1, #l do
			local eo = l[i]
			out[#out + 1] = "eo" .. i .. " members " .. table.concat(C.members(eo) or {}, ",") .. " = " .. C.ser(C.marshal(eo)):sub(1, 3000)
			-- (its entity, already numbered at the click: does it stand already, with its construction and place?)
			pcall(function()
				local e = eo.resultEntity
				local okE, there = pcall(api.engine.entityExists, e)
				local okC, comp = pcall(api.engine.getComponent, e, api.type.ComponentType.EDGE_OBJECT)
				out[#out + 1] = "eo" .. i .. " entity " .. tostring(e) .. " exists " .. tostring(okE and there) .. " EDGE_OBJECT " .. (okC and comp and C.ser(C.marshal(comp)):sub(1, 1500) or tostring(comp))
				local okS, segc = pcall(api.engine.getComponent, eo.segmentEntity, api.type.ComponentType.BASE_EDGE)
				out[#out + 1] = "eo" .. i .. " segment " .. tostring(eo.segmentEntity) .. " BASE_EDGE " .. (okS and segc and ("objects " .. C.ser(C.marshal(segc.objects))) or tostring(segc))
			end)
			pcall(function()
				local mi = eo.modelInstance
				out[#out + 1] = "eo" .. i .. " modelInstance members " .. table.concat(C.members(mi) or {}, ",") .. " = " .. C.ser(C.marshal(mi)):sub(1, 3000)
			end)
		end
		for i = 1, #sp.addedSegments do
			local sg = sp.addedSegments[i]
			out[#out + 1] = "seg" .. i .. " entity " .. tostring(sg.entity) .. " objects " .. C.ser(C.marshal(sg.comp.objects))
				.. " p0 " .. C.ser(C.marshal(sg.comp.position0)) .. " p1 " .. C.ser(C.marshal(sg.comp.position1))
				.. " t0 " .. C.ser(C.marshal(sg.comp.tangent0)) .. " t1 " .. C.ser(C.marshal(sg.comp.tangent1))
		end
		pcall(function() out[#out + 1] = "new2oldEdgeObjects " .. C.ser(C.marshal(sp.new2oldEdgeObjects)) .. " old2newEdgeObjects " .. C.ser(C.marshal(sp.old2newEdgeObjects)) end)
	end)
	pcall(function() out[#out + 1] = "data members " .. table.concat(C.members(data) or {}, ",") end)
	local c0 = os.clock()
	local okc, compact = pcall(C.compactProposal, pr)
	out[#out + 1] = "compact (" .. string.format("%.3f", os.clock() - c0) .. " s): " .. (okc and C.ser(compact):sub(1, 12000) or tostring(compact))
	if okc then
		out[#out + 1] = "toAdd: " .. C.ser(compact.toAdd or {}):sub(1, 4000)
		out[#out + 1] = "toRemove: " .. C.ser(compact.toRemove or {}) .. " old2newByRank " .. C.ser(compact.old2newByRank or {})
		out[#out + 1] = "sig: " .. tostring(G.preStreetSig(compact))
	end
	C.appendFile(f, table.concat(out, NL) .. NL)
	log("TOOLDUMP " .. G.toolDumps .. " (" .. tostring(tag) .. ") [frame " .. G.frames .. "]: " .. sizes(pr))
end
-- the copy of the build the tool applied in this frame or just before (the native module reports a held build a frame or two
-- after the tool's event)
G.takeToolCopy = function()
	local t = G.toolCopy
	G.toolCopy = nil
	-- (0.7.6) A preview copy older than the tool's last preview is not the build: that preview was not read (it took more than 8
	-- ms, or one before it did: none read for a second; or it had a critical error), and the player moved the tool meanwhile.
	-- The user's upgrade of 15 segments on the server, 2026-11-07 20:32:29 (Knight-HD#2:57): the copy of 55 frames before was
	-- shipped at the click, the last preview 41 frames before had not been read, the build came out otherwise than shipped and the
	-- host's game was reloaded. Such a build is held and shipped the usual way. MPFEVER_PRECREATESTALE=0: taken, as before
	-- (0.8.17, #405: Flubi's station edit, 21:02: the copy of the tool's "prepare" 110 frames before the build, a newer preview
	-- 96 frames before: the build had 1 new street piece, the copy 2, and every game was reloaded. A "prepare" copy older than the
	-- last preview is not the build either: 1 of the 185 prepare copies of the reports of 2026-11-16. MPFEVER_PREPARESTALE=0: a
	-- prepare copy is always taken, as before)
	local staleKind = t and (t.at == "create" or (t.at == "prepare" and os.getenv("MPFEVER_PREPARESTALE") ~= "0"))
	if t and staleKind and G.lastCreate and G.lastCreate.frame > t.frame and os.getenv("MPFEVER_PRECREATESTALE") ~= "0" then
		log("held build: the tool's copy (" .. (G.frames - t.frame) .. " frame(s) before) is older than its last preview (" .. (G.frames - G.lastCreate.frame)
			.. " frame(s) before, not read): not taken, the build is shipped the usual way")
		return nil
	end
	-- (a copy taken when the tool prepares its build comes before its command, which the native module reports a few frames
	-- later: 6 frames in the manual test x2 of 2026-11-07; every build of a tool is prepared first, so the last one prepared is
	-- the one held now)
	if t and G.frames - t.frame <= ((t.at == "prepare" or t.at == "create") and 120 or 5) then
		G.lastCopyFrame = t.frame
		G.toolCopyN = (G.toolCopyN or 0) + 1
		if G.toolCopyN <= 40 then
			log("held build: the tool's copy taken (" .. tostring(t.at or "apply") .. " of " .. tostring(t.tool) .. ", " .. (G.frames - t.frame) .. " frame(s) before; the last preview "
				.. (G.lastCreate and ((G.frames - G.lastCreate.frame) .. " frame(s) before, " .. tostring(G.lastCreate.tool)) or "none") .. ")")
		end
		return t.compact
	end
	if t then log("held build: the tool's copy is " .. (G.frames - t.frame) .. " frames old: not taken") end
	return nil
end
-- an action of another player that changes the world (a build, an industry extension, a terrain edit, a mod's command), at its
-- game time: a build held here since before that time was computed without it
G.isWorldAct = function(p)
	if type(p) ~= "table" then return false end
	local fn = tostring(p.fn or "")
	return p.native == true or p.terrain == true or p.fn == nil or fn:find("Proposal", 1, true) ~= nil or fn:find("Terrain", 1, true) ~= nil
		or fn:find("^makeTown") ~= nil or fn:find("Bulldozable", 1, true) ~= nil or fn:find("^asset") ~= nil or fn == "makeScriptingSendEventCmd"
end
G.noteOthers = function(p)
	if not (G.restaleOn or G.restaleV2()) or type(p) ~= "table" or p.origin == G.me or type(p.at) ~= "number" or not G.isWorldAct(p) then return end
	G.othersAt[#G.othersAt + 1] = { at = p.at, origin = p.origin, frame = G.frames }
	while #G.othersAt > 64 do table.remove(G.othersAt, 1) end
end
-- whether the world changed here under a held build since the tool computed it: another player's build or action applied in a
-- frame after the click (G.worldFrame, the replays and the actions of a pause), or stamped between the click's time and the release
G.restaleWhy = function(r, at)
	if (G.worldFrame or 0) > (r.frame0 or math.huge) then return "another player's build applied here since the click" end
	-- (one at the release's own step counts when its player is ranked before this one: it is applied first, see G.sameStepWait)
	for _, o in ipairs(G.othersAt) do
		if r.t0 and o.at >= r.t0 and (o.at < at or (o.at == at and tostring(o.origin) < tostring(G.me))) then
			return "another player's build or action at t=" .. o.at .. " (clicked at t=" .. r.t0 .. ")"
		end
	end
	return nil
end
-- (v2) another player builds now or did in the last 20 s (an act of the world received, a replay applied or under way)
G.othersBusy = function()
	-- (tests: with MPFEVER_RESTALEFORCE=1 every tool's build keeps its copy, a real tool's included)
	if os.getenv("MPFEVER_RESTALEFORCE") == "1" then return true end
	local last = G.othersAt[#G.othersAt]
	if last and last.frame and G.frames - last.frame < 1200 then return true end
	if (G.worldFrame or 0) > 0 and G.frames - G.worldFrame < 1200 then return true end
	return #(G.nativeQueue or {}) > 0 or (G.replayOut or 0) > 0
end
-- (v2) at the click (the held build announced): the act its copy would ship, translated now as a capture does, and the
-- fingerprint of what it names already standing, as this game has it now
G.restaleMark = function(r)
	if not G.restaleV2() or r.lead or type(r.copy) ~= "table" then return end
	-- (a scripted build's copy is its own proposal, made when it was held: frame0)
	r.copyFrame = r.fn and r.frame0 or G.lastCopyFrame
	if G.preHasObjects(r.copy) then r.v2skip = "a stop or a signal"; return end
	if not G.preHasContent(r.copy) then r.v2skip = "its copy has nothing in it"; return end
	local args = { n = 4, [1] = C.copy(r.copy), [2] = { __player = true }, [3] = false, [4] = true }
	local aiCo = G.aiNatCo and G.aiNatCo[r.id] or nil
	if G.cmode == "separate" and not aiCo then pcall(G.preshipOwn, args[1]) end
	R.translateOut("makeWorldBuildProposalCmd", args, G.rev or {})
	r.v2args = C.copy(args)
	r.refs = G.preRefsOf(r.v2args)
	local okS, sig = pcall(G.refSigOf, r.refs)
	if not okS then r.refs = nil; r.v2skip = "what it names could not be read"; return end
	r.refSig = sig
	-- (a build of another player applied here after the tool's copy was made: the copy was computed before it, the fingerprint
	-- taken now already has it)
	r.sigUncertain = (r.copyFrame ~= nil and (G.worldFrame or 0) >= r.copyFrame) or (G.replayOut or 0) > 0 or nil
end
-- (v2) at the release: why the held build must be replayed here as on the others (nil: applied as the tool computed it)
G.restaleNeed = function(r, at)
	local why = G.restaleWhy(r, at)
	if not why and r.sigUncertain then why = "another player's build applied here between the tool's computation and the click" end
	-- (tests: a real tool's build alone takes the replay path, nobody else building)
	if os.getenv("MPFEVER_RESTALEFORCE") == "1" and r.v2args and not r.v2skip then return "forced (MPFEVER_RESTALEFORCE)" .. (why and (": " .. why) or "") end
	if not why then return nil end
	if r.v2skip or type(r.refs) ~= "table" or not r.v2args then return nil end
	-- (names nothing already standing: cannot be stale; a collision with a new piece is checked again by the engine everywhere)
	if #r.refs == 0 then return nil end
	if r.sigUncertain then return why .. "; the tool's copy was computed before it" end
	local okS, sig = pcall(G.refSigOf, r.refs)
	if not okS then return nil end
	if sig ~= r.refSig then return why .. "; what it names changed since the click (" .. G.refDiff(r.refSig, sig) .. ")" end
	return nil
end

-- at the release of the held build r: true when it was shipped and queued here as a replay instead (an error leaves the build as
-- the tool computed it)
G.restale = function(r, at)
	local ok, res = pcall(G.restaleBody, r, at)
	if not ok then log("native build " .. tostring(r.id) .. ": not replayed here (" .. tostring(res):sub(1, 200) .. ")") end
	return ok and res == true
end
-- the chat tells everybody that a player's build was left out (said by every game: only the host's game reaches the chat, the
-- launcher of a player's game does not pass it on)
G.sameSpotSay = function(origin)
	G.coSay(C.Tf("La construction de %s a été annulée : un autre joueur a construit au même endroit au même moment. Refaites-la.",
		"%s's build was cancelled: another player built at the same place at the same moment. Please make it again.", tostring(origin)))
end
G.restaleBody = function(r, at)
	-- (MPFEVER_RESTALELOG=1, tests: why a held build is or is not replayed here)
	if os.getenv("MPFEVER_RESTALELOG") == "1" then
		log("restale check " .. tostring(r.id) .. ": copy " .. tostring(r.copy ~= nil) .. ", t0 " .. tostring(r.t0) .. ", at " .. tostring(at)
			.. ", frame0 " .. tostring(r.frame0) .. ", world frame " .. tostring(G.worldFrame) .. ", others " .. C.ser(G.othersAt):sub(1, 200))
	end
	local v2 = G.restaleV2()
	if not (G.restaleOn or v2) or r.lead or r.preshipped then return false end
	-- (v2: the tool's command goes to the engine now, in its turn, and is refused there: the tool gets its answer)
	local function leaveOut()
		if r.fn then return end
		if G.failidOn() then
			nativeCtl("failid " .. r.id)
			nativeCtl("releaseid " .. r.id)
			O.sendCommand(O.event("mpfever", "mpfever", "nop", {}))
		else
			nativeCtl("dropid " .. r.id)
		end
	end
	-- One company per player: the tool's copy names the savegame's company (the native module gives the build this player's
	-- company at the tool's command only), so it cannot be replayed. The build is left out on every game instead, as a refused
	-- one (the others stop holding for it, its turn of a pause is skipped), and the chat tells its player to make it again:
	-- before, it was applied as computed and the games reloaded. MPFEVER_RESTALESEP=0: as before. (Only with MPFEVER_RESTALE=1
	-- since 0.5.12: the tool of the build left out stayed busy, see G.restaleOn)
	if G.cmode == "separate" and not (v2 and r.v2args) then
		if os.getenv("MPFEVER_RESTALESEP") == "0" then return false end
		local whyS = v2 and G.restaleNeed(r, at) or (not v2 and G.restaleWhy(r, at)) or nil
		if not whyS then return false end
		leaveOut()
		local seq = G.pt.of[G.ptKey(G.me, r.id)]
		send("nat_cancel", { origin = G.me, id = r.id, pseq = seq, samespot = true })
		if r.paused and seq then G.ptDone(seq) end
		G.restaled = (G.restaled or 0) + 1
		log("native build " .. r.id .. " left out on every game (one company per player, it cannot be replayed): " .. whyS)
		G.sameSpotSay(G.me)
		if r.cb then G.waits[#G.waits + 1] = { at = G.frames + 1, fn = function() pcall(r.cb, nil, false) end } end
		return true
	end
	if type(r.copy) ~= "table" then return false end
	-- (0.7.17, #191: liber's bulldozer on a part of a group of trees, 20:47, liber#13:46) Trees, plants or rocks (a construction
	-- without a file, R.isAssetFile): applied and captured the usual way, never replayed from the tool's copy. As at the click
	-- (#181, 0.7.16), no script command can make that copy: every form failed on both games (13 engine assertions on the host).
	-- MPFEVER_RESTALEASSET=1: replayed from the copy, as before
	if os.getenv("MPFEVER_RESTALEASSET") ~= "1" then
		for _, ce in ipairs(r.copy.toAdd or {}) do
			if type(ce) == "table" and type(ce.fileName) == "string" and R.isAssetFile(ce.fileName) then
				log("RESTALE native build " .. tostring(r.id) .. ": trees, plants or rocks (a construction without a file): applied and captured the usual way")
				return false
			end
		end
	end
	local why
	if v2 then why = G.restaleNeed(r, at) else why = G.restaleWhy(r, at) end
	if not why then return false end
	-- the act a capture of this build would have shipped (the compact proposal, its references translated as the capture does;
	-- v2: translated at the click, as the tool named them then)
	local args = r.v2args
	if not args then
		args = { n = 4, [1] = C.copy(r.copy), [2] = { __player = true }, [3] = false, [4] = true }
		R.translateOut("makeWorldBuildProposalCmd", args, G.rev or {})
	end
	args = C.copy(args)
	G.oseq = G.oseq + 1
	local a = { fn = "makeWorldBuildProposalCmd", args = args, at = at, origin = G.me, oseq = G.oseq, uid = G.me .. ":" .. G.oseq,
		native = true, natId = r.id, paused = r.paused and true or nil, co = G.myCo, lt = G.loadId,
		ctx = G.natCtx and G.natCtx[r.id] or nil, refund = G.natRefund and G.natRefund[r.id] or nil }
	if G.natCtx then G.natCtx[r.id] = nil end
	if G.natRefund then G.natRefund[r.id] = nil end
	if a.paused then a.pseq = G.pt.of[G.ptKey(G.me, r.id)] end
	-- (the tool's command, held by the native module: refused by the engine in its turn, v2; else dropped there at the next command)
	leaveOut()
	send("act", a)
	-- (here: in the replays' queue at once; in a pause it keeps its turn, which the queue takes when it applies it, so that no
	-- later turn goes before it here)
	local here = C.copy(a)
	here.recvFrame = G.frames
	G.nativeQueue[#G.nativeQueue + 1] = here
	G.restaled = (G.restaled or 0) + 1
	G.restaleN = (G.restaleN or 0) + 1
	log("RESTALE native build " .. r.id .. " shipped as " .. a.uid .. " and replayed here as the others replay it (" .. G.restaleN .. " so far"
		.. (G.failidOn() and ", the tool's command refused by the engine" or "") .. "): " .. why)
	-- (an autotest's build: its answer, as the replay's)
	if r.cb then G.waits[#G.waits + 1] = { at = G.frames + 30, fn = function() pcall(r.cb, nil, true) end } end
	return true
end

-- autotest: a scripted build follows the tools' path (announced, every game holds at its time, then it is sent)
G.autoBuildSeq = 0
-- (proposal: the native proposal the command was made from, kept as a tool's is with MPFEVER_RESTALETEST=1, see G.restale)
-- (0.6.4.1) A computer company's build checked again when it is released (still: a function, true when what the build removes is
-- still as it was made against, else why not): it is made from the interface's view of the world and goes to the engine a few
-- steps later, and what it removes may have been replaced meanwhile. A stop built on a segment that a stop of the same company had
-- just replaced: its segment rebuilt without the other stop, the engine asserted ('it != components.end()') and the host's game
-- stopped (o2 test, 2026-10-31). Not sent then: the others stop holding for it, as for a refused build. MPFEVER_AISTILL=0: as before
local function stillOk(id, still, cb)
	if type(still) ~= "function" or os.getenv("MPFEVER_AISTILL") == "0" then return true end
	local okS, res = pcall(still)
	-- (a check that cannot run never stops a build)
	if not okS or res == true then return true end
	log("autotest build " .. id .. " not sent: " .. tostring(res))
	for _, e in ipairs(G.natShipIds or {}) do
		if e.id == id then G.leadRefused(e, "changed since it was made: " .. tostring(res)); break end
	end
	if cb then pcall(cb, nil, false) end
	return false
end

-- (0.7.3, the autotests) a build command made of this proposal: the proposal is kept for the deferred build that takes it next
-- (see deferredSend)
-- (by the command itself: a scenario may make a command and hand it over later, after another one)
G.wbpOf = setmetatable({}, { __mode = "k" })
G.wbp = function(p, ctx, ...)
	-- (and its Context's flags, as the native module gives a tool's: 1 gatherBuildings, 2 terrain alignment, 4 street graph
	-- cleanup, 32 known; a copy shipped at the click is applied with them on the other games, see replayNativeStreet)
	local bits = nil
	pcall(function()
		if ctx ~= nil then
			bits = 32 + (ctx.gatherBuildings and 1 or 0) + (ctx.checkTerrainAlignment and 2 or 0) + (ctx.cleanupStreetGraph and 4 or 0)
		end
	end)
	local cmd = api.cmd.makeWorldBuildProposalCmd(p, ctx, ...)
	pcall(function() G.wbpOf[cmd] = { p = p, bits = bits } end)
	return cmd
end
local function deferredSend(cmd, cb, proposal, still)
	-- (0.7.13, the autotests: the step H.samestep chose for this build, the same on both games; taken by this build only)
	local stampAt = G.autoStampAt
	G.autoStampAt = nil
	-- (as a tool's build: refused during a resynchronisation, see G.resyncRefuse)
	if G.resyncRefuse("autotest build") then
		if cb then G.waits[#G.waits + 1] = { at = G.frames + 1, fn = function() pcall(cb, nil, false) end } end
		return
	end
	local now = gameTime()
	-- (sharing system) a scripted build judged at its stamp as a tool's is at its click (G.ownerSelfClick): the constructions its proposal
	-- removes and whether it adds any
	if G.myCo and G.cmode == "separate" and G.ownerSelf then
		local pr = proposal
		pcall(function() pr = pr or G.wbpOf[cmd].p end)
		local rem, adds = {}, false
		-- (the engine's Proposal: toRemove, toAdd; a script's simple one: constructionsToRemove, constructionsToAdd)
		pcall(function()
			for i = 1, #pr.toRemove do rem[#rem + 1] = pr.toRemove[i] end
			adds = #pr.toAdd > 0
		end)
		pcall(function()
			for i = 1, #pr.constructionsToRemove do rem[#rem + 1] = pr.constructionsToRemove[i] end
			adds = adds or #pr.constructionsToAdd > 0
		end)
		if #rem > 0 then
			local okO, whyO = pcall(G.ownerSelf, { toRemove = rem, toAdd = adds and { {} } or {} }, stampFor(now) + STEP)
			if okO and whyO then
				log("autotest build left out here before it was sent: " .. whyO)
				if cb then G.waits[#G.waits + 1] = { at = G.frames + 1, fn = function() pcall(cb, nil, false) end } end
				return
			end
		end
	end
	G.autoBuildSeq = G.autoBuildSeq + 1
	local id = 100000 + G.autoBuildSeq
	-- (the refundable entities, shipped with it as with a tool's build: see pollNativeEvents)
	pcall(function() G.natRefund = G.natRefund or {}; G.natRefund[id] = C.refundList(api.gui.construction.getRefundableEntities()) end)
	-- BUILDLEAD: as a real tool's build when this game leads (see pollNativeEvents)
	local lead, why = false, nil
	if G.buildLead then G.leadRefusedCheck(true) end
	-- (in a pause: as a tool's build, at the paused time, in its turn: see pollNativeEvents and G.pt)
	local paused = G.session.pauseAt ~= nil and now >= G.session.pauseAt
	-- (0.8.8, #297: or made as the pause begins, see G.pauseEdge)
	local edge = not paused and G.pauseEdge ~= nil and G.pauseEdge(now, stampFor(now) + STEP)
	if edge then
		paused = true
		log("autotest build " .. id .. " made as the pause begins (now " .. now .. ", the pause at " .. tostring(G.session.pauseAt) .. "): a build of the pause, in its turn")
	end
	if G.buildLead and not paused then lead, why = G.buildLeadState() end
	-- (MPFEVER_LEADHELDTEST=1, autotests: as a build of the module tool, see G.leadFromBuild)
	if not paused and os.getenv("MPFEVER_LEADHELDTEST") == "1" then pcall(G.leadFromBuild, lead, why) end
	if lead then
		-- (a scripted build hears the engine's answer: a refused one is cancelled at once. MPFEVER_BUILDLEAD_NOANSWER=1, tests:
		-- not used, as for a tool's build, whose answer only the tool hears: G.leadRefusedCheck must find it out)
		local answer = function(res, success, ...)
			if not success and os.getenv("MPFEVER_BUILDLEAD_NOANSWER") ~= "1" then
				for _, e in ipairs(G.natShipIds or {}) do
					if e.id == id then G.leadRefused(e, "refused: the engine's answer (BUILDLEAD autotest)"); break end
				end
			end
			if cb then return cb(res, success, ...) end
		end
		G.natRelease[#G.natRelease + 1] = { id = id, at = now, lead = true, fn = function() if stillOk(id, still, cb) then O.sendCommand(cmd, answer) end end }
		send("nat_pending", { origin = G.me, at = now, id = id, lead = true })
		G.leadStats.atOnce = G.leadStats.atOnce + 1
		log("BUILDLEAD autotest build " .. id .. " released at once at t=" .. now .. " [frame " .. G.frames .. "]")
		return
	end
	local at = paused and math.max(pausedStamp(now), edge and G.session.pauseAt or 0) or (stampFor(now) + STEP)
	if stampAt and not paused and stampAt > at then at = stampAt end
	local pt = paused and G.ptOn or nil
	-- (MPFEVER_RESTALETEST=1: kept like a tool's proposal, made again at its release when another player built meanwhile, see
	-- G.restale)
	G.natRelease[#G.natRelease + 1] = { id = id, at = at, fn = function() if stillOk(id, still, cb) then O.sendCommand(cmd, cb) end end, paused = pt, frame0 = G.frames,
		t0 = now, cb = cb, copy = ((os.getenv("MPFEVER_RESTALETEST") == "1" or (G.preshipOn and G.preshipOn())) and proposal ~= nil) and select(2, pcall(C.compactProposal, proposal)) or nil }
	-- (0.7.3, shipped at the click: a scripted build given without its proposal, the autotests' own: the proposal its command was
	-- made of (G.wbp), when it is the engine's (an upgrade, a station edit; a script's simple proposal has another form, its copy
	-- has nothing in it and is not shipped, see G.preship). MPFEVER_PRESHIPCMD=0: none, as before)
	local mk = nil
	pcall(function() mk = G.wbpOf[cmd] end)
	local made, madeCtx = mk and mk.p, mk and mk.bits
	G.natRelease[#G.natRelease].ctxBits = madeCtx
	if G.natRelease[#G.natRelease].copy == nil and made ~= nil and not pt and G.preshipOn and G.preshipOn() and os.getenv("MPFEVER_PRESHIPCMD") ~= "0" then
		local okC, cp = pcall(C.compactProposal, made)
		if okC and type(cp) == "table" then G.natRelease[#G.natRelease].copy = cp end
	end
	if pt then G.ptIssue(G.me, id) end
	markPending(id, { x = 0, y = 0 })
	log("autotest build " .. id .. " held, released at t=" .. at .. " (now " .. now .. ") [frame " .. G.frames .. "]")
	if G.buildLead then
		G.leadStats.held = G.leadStats.held + 1
		log("BUILDLEAD autotest build " .. id .. " held the usual way: " .. tostring(why))
	end
	send("nat_pending", { origin = G.me, at = at, id = id, paused = pt })
	-- (after its announcement, as a tool's build; a frame later: a computer company's build is given its company and its tool's
	-- flags by its caller once this function is done, see mpfever_ai.lua, G.aiNatCo)
	if not pt and G.preship then
		local held = G.natRelease[#G.natRelease]
		G.waits[#G.waits + 1] = { at = G.frames + 1, fn = function() pcall(G.preship, held) end }
	end
	-- (0.7.7, RESTALE v2 for a scripted build with a copy - MPFEVER_RESTALETEST=1, the autotests: what it names, a frame later as
	-- above; a computer company's build has no copy without PRESHIP, and a preshipped one is never replayed this way)
	if G.natRelease[#G.natRelease].copy ~= nil and G.restaleV2() then
		local held = G.natRelease[#G.natRelease]
		G.waits[#G.waits + 1] = { at = G.frames + 1, fn = function() if not held.preshipped then pcall(G.restaleMark, held) end end }
	end
end

-- A released build the engine refused is never shipped: the others, who hold for it, are told at once (they would
-- wait half a minute), and its id must not be taken by the next build that is shipped.
local function cancelNativeBuild(entry, why)
	-- (0.7.3: shipped at the click: the others are told; a game that built its copy reloads, one that refused it too agrees, see
	-- G.preCancelled)
	if entry.pre then
		log("PRESHIP " .. tostring(entry.pre) .. ": built nowhere here (" .. why .. "): the others are told")
		send("nat_cancel", { origin = G.me, id = entry.id, pre = entry.pre })
		return
	end
	-- (its turn, if it was made in a pause: the others skip it, see G.pt)
	send("nat_cancel", { origin = G.me, id = entry.id, pseq = G.pt.of[G.ptKey(G.me, entry.id)] })
	if entry.lead then toSim("lead_gone", {}) end   -- (BUILDLEAD: the simulation half no longer waits for its capture)
	log("native build " .. tostring(entry.id) .. " produced nothing (" .. why .. "): the others stop holding for it")
end

-- BUILDLEAD: a build released at once that the engine refused. It is never captured (a refused build does not reach
-- onPreBuildProposal), so the others are told as soon as that is sure, not 150 frames later: otherwise the capture of the next
-- build would take its number (it is paired with the first entry at or before its time), and this game would stop at the cap.
G.leadRefused = function(e, why)
	cancelNativeBuild(e, why)
	G.leadStats.refused = (G.leadStats.refused or 0) + 1
	local keep = {}
	for _, x in ipairs(G.natShipIds or {}) do if x ~= e then keep[#keep + 1] = x end end
	G.natShipIds = keep
end

-- Sure means: no capture of this game waits to be shipped (G.outPending), and the interface has seen 4 handshakes since the
-- release (applied at the next one, captured during it, seen here after it; counted by expireShipIds), or 5 frames have passed
-- since the tool placed its next build (a tool waits for the engine's answer to the previous one, and an applied build is
-- captured before that answer; the interface sees the capture a frame after the answer, and a tool's next click came 1 to 2
-- frames after that in a session: so not at once).
G.leadRefusedCheck = function(nextBuild)
	for _, e in ipairs(G.natShipIds or {}) do
		if e.lead and nextBuild and not e.nextSeen then e.nextSeen = G.frames end
	end
	if G.outPending then return end
	for _, e in ipairs(G.natShipIds or {}) do
		if e.lead then
			if e.nextSeen and G.frames - e.nextSeen >= 5 then
				G.leadRefused(e, "refused: not built 5 frames after the tool placed its next build (BUILDLEAD)")
				return G.leadRefusedCheck(false)
			elseif (e.handshakes or 0) >= 4 then
				G.leadRefused(e, "refused: not built " .. e.handshakes .. " handshakes after its release (BUILDLEAD)")
				return G.leadRefusedCheck(false)
			end
		end
	end
end

-- The interface's copy of GameTime.tickCount changes when the interface takes over a new copy of the simulation's state (in
-- our runs once per handshake, in a pause too; it counts the engine's frames, not steps, see docs/RESEARCH.md). While the
-- simulation half is still capturing a build no new copy comes, and a big build takes seconds (a street through a town: 1.7 s).
G.simTick = function()
	local ok, t = pcall(function() return api.engine.getComponent(api.engine.util.getWorld(), api.type.ComponentType.GAME_TIME).tickCount end)
	return (ok and type(t) == "number") and t or nil
end

-- A released build not shipped 150 frames and 4 handshakes after its release was refused (an applied build is applied at the
-- first handshake, captured during it and seen here at the next: 4 leave two to spare; counted at most once per frame), and
-- after 900 frames in any case (the others give up waiting after 1800). Counted in frames alone, a big build still being
-- captured was given up: the others stopped holding for it, ran on and built it a step late (and differently). Nothing is
-- given up while a capture waits to be shipped (shipNativeBuilds holds some back for a few frames).
local function expireShipIds()
	if G.buildLead then G.leadRefusedCheck(false) end
	if not G.natShipIds or #G.natShipIds == 0 or G.outWaiting then return end
	local keep = {}
	local tick = G.simTick()
	for _, e in ipairs(G.natShipIds) do
		if tick and e.simTick == nil then e.simTick = tick end
		if tick and tick ~= e.simTick then e.simTick, e.handshakes = tick, (e.handshakes or 0) + 1 end
		local age = G.frames - e.frame
		local sure = (e.handshakes or 0) >= 4 or (tick == nil and e.simTick == nil)
		if age > 150 and (sure or age > 900) then
			cancelNativeBuild(e, "refused or not built: " .. age .. " frames and " .. (e.handshakes or 0) .. " handshakes after its release")
		else
			if age > 150 and not e.waitTold then
				e.waitTold = true
				log("native build " .. tostring(e.id) .. " not shipped " .. age .. " frames after its release, after " .. (e.handshakes or 0)
					.. " handshake(s): the simulation is still busy, waiting for its capture")
			end
			keep[#keep + 1] = e
		end
	end
	G.natShipIds = keep
end

H.nat_cancel = function(from, p)
	-- (a build left out because another player built at the same place meanwhile, see G.restaleBody)
	if p.samespot then G.sameSpotSay(p.origin) end
	if p.origin == G.me then return end
	-- (0.7.3: a build shipped at the click, see G.preCancelled; its hold goes even though its copy came)
	if p.pre then pcall(G.preCancelled, p) end
	if type(p.pseq) == "number" and p.pseq > G.pt.done then G.pt.skip[p.pseq] = true end
	local keep = {}
	for _, w in ipairs(G.natWait) do
		if w.origin == p.origin and w.id == p.id and (not w.arrived or p.pre) then
			log("native build of " .. tostring(w.origin) .. " for t=" .. tostring(w.at) .. " cancelled by its originator: no longer holding")
		else
			keep[#keep + 1] = w
		end
	end
	G.natWait = keep
end

-- the held build goes to the engine; it is built at game time `at` (the time the game is at now, or the one the steps
-- queued just before it end at)
local function releaseOne(r, at, how)
	G.natReleased = G.natReleased + 1
	G.natShipIds = G.natShipIds or {}
	G.natShipIds[#G.natShipIds + 1] = { id = r.id, at = at, frame = G.frames, combined = how ~= nil, simTick = G.simTick(), handshakes = 0, lead = r.lead,
		pre = r.preshipped, preSig = r.preSig, preAt = r.at, preClean = r.preClean, relTick = G.simTick(), relNow = gameTime() }
	-- (BUILDLEAD: the simulation half is told first, see captureNativeBuild; this command enters the list before the build)
	if r.lead then toSim("lead_out", { at = at }) end
	if r.fn then
		-- a scripted build (autotest) deferred like the tools' ones: sent now, at its announced time
		G.natReleased = G.natReleased - 1
		pcall(r.fn)
	else
		-- (by the DLL's id of the build, not by a count: a count went one off after a dropped build, issue #18)
		nativeCtl("releaseid " .. r.id)
		-- any command reaching CommandList::Add lets the DLL release the held build just before it
		O.sendCommand(O.event("mpfever", "mpfever", "nop", {}))
	end
	log("native build " .. r.id .. " released at t=" .. at .. (how or "") .. (at > r.at and (" (" .. ((at - r.at) / STEP) .. " step(s) late)") or "") .. " [frame " .. G.frames .. "]")
end

local function runNativeRelease()
	expireShipIds()
	if #G.natRelease == 0 then return end
	local now = gameTime()
	local keep = {}
	for _, r in ipairs(G.natRelease) do
		if r.lead then
			-- (BUILDLEAD: at once, the game keeps running; r.at is the time it was announced for, the earliest it can land at)
			releaseOne(r, now, " at once (BUILDLEAD)")
		elseif now >= r.at and r.paused and (gameSpeed() == 0 or G.ptAfterPause) then
			-- (paused: in its turn, after the builds before it are applied here; no turn from the host within 10 s: at once)
			-- (0.8.8, #296: also once the pause is over. Eier's build of the save's pause, turn 7, was still held when the pause
			-- ended: this branch was left for the usual one, which ranks the builds of one step by their players' names, and it went
			-- before Kasper's turn 6, whose data came 9 s after its announcement; the host and every replay kept the turns. A build
			-- made in a pause keeps its turn until it goes, whatever the speed since. MPFEVER_PTAFTERPAUSE=0: as before)
			local seq = G.pt.of[G.ptKey(G.me, r.id)]
			-- (0.7.13, #161 #166: nor while the stops of a street replayed before it are placed again, as the replays and the paused
			-- actions wait for them; it went between the street and its stops here only, see G.ownWaitsReplay. MPFEVER_OWNAFTERREPLAY=0:
			-- as before)
			local busy = (G.replayOut or 0) > 0 or G.frames < (G.replayQuiet or 0) or (G.stopsAfterBusy ~= nil and os.getenv("MPFEVER_OWNAFTERREPLAY") ~= "0")
			if (seq and G.ptMayGo(seq) and not busy) or (not seq and G.frames - (r.frame0 or 0) > 600) then
				log("native build " .. r.id .. (seq and (": turn " .. seq) or ": no turn from the host in 10 s, released now (desync risk)"))
				-- (0.7.13, #168, a measure: its player's earlier actions still waiting for their step, see G.pullBuildLog)
				pcall(G.pullBuildLog, r, G.me, r.id, seq)
				-- (replayed here instead: its turn is taken by the replays' queue when it applies it, see G.restale)
				if not G.restale(r, now) then
					releaseOne(r, now)
					G.ptDone(seq)
				end
			else
				keep[#keep + 1] = r
			end
		-- ((0.8.14, #337: Peter's bulldozer as the pause began, 2026-11-15 10:46:16) A build of the pause (r.paused, a turn from the
		-- host) only goes in its turn, by the branch above. Made as the pause begins (G.pauseEdge), it is stamped at the pause's time
		-- while this game's clock is still before it, and this branch released it early, the simulation about to stand there
		-- (G.nstopWillStand), without marking its turn done: Peter's next two builds waited 30 s for turn 2 and the turn was skipped
		-- ("never applied here in 30 s: skipped (desync risk)"), the games applied the builds in other orders and Jakob's game could
		-- not reproduce Peter:93. MPFEVER_PTEDGETURN=0: as before)
		elseif not (r.paused and G.ptOn and now < r.at and os.getenv("MPFEVER_PTEDGETURN") ~= "0") and ((now >= r.at and (gameSpeed() == 0 or (now == r.at and G.nstopStanding()))) or (now < r.at and G.nstopWillStand(r.at))) and not (G.eoHoldOwn and G.frames < (G.replayQuiet or 0)) and not (not r.paused and G.terrainEarlyFirst and G.terrainEarlyFirst(r.at, G.me)) and not G.sameStepWait(r.at, G.me) and not G.ownWaitsReplay(r) then
			-- (0.7.13, #161 #166: not while a replay of another player's build is in the engine's hands, see G.ownWaitsReplay)
			-- (the simulation about to stand at its time: released for that time, see G.nstopWillStand)
			local at = math.max(now, r.at)
			-- (0.7.3, shipped at the click: what it was computed on is checked now, as every other game checks it, see G.preship)
			if r.preshipped then pcall(G.preCleanAt, r) end
			if not G.restale(r, at) then releaseOne(r, at) end
		else
			keep[#keep + 1] = r
		end
	end
	G.natRelease = keep
end

-- BUILDLEAD: the time this game does not run past while a build it released at once has not been shipped (pacing). The others
-- hold at the build's earliest step (nat_pending) so they cannot pass its real one, and they stay terrainLeadSteps behind this
-- game's clock; they come up to that hold only when this game's clock is the lead minus their overshoot past the build's time
-- (they stop at most their overshoot past the barrier). The cap keeps the clock short of that, so the shipped build is there
-- before any game could wait for it. (Normally the build is applied within the next command swap and seen by the interface
-- at the next handshake, that is two handshakes of simulation steps; the cap is the lead minus the overshoot, minus one.)
G.updateLeadCap = function()
	G.leadCapAt = nil
	local ref = nil
	for _, e in ipairs(G.natShipIds or {}) do
		if e.lead and (ref == nil or e.at < ref) then ref = e.at end
	end
	if ref then G.leadCapAt = ref + G.leadWindow() end
end

-- (0.6.9) an announced build is waited for 1800 frames and at least 60 s of real time: with small windows the frames ran
-- fast, 1800 of them were 12 s in the test fz1 of 2026-11-02, while the host, busy with a refused build, shipped its next one
-- 18 s after announcing it; the client had gone on and applied it 6 steps late (towns and vehicles apart, a reload). A build
-- that is not made still frees the others at once (nat_cancel). MPFEVER_NATWAITSECONDS: the seconds (60; 0: the frames only, as
-- before)
local function expireNativeWaits()
	local keep = {}
	local secs = tonumber(os.getenv("MPFEVER_NATWAITSECONDS") or "60") or 60
	-- (0.6.12, the lag line: the moment this game came to the build's time, see G.lagLine)
	local okN, nowN = pcall(gameTime)
	for _, w in ipairs(G.natWait) do
		if okN and not w.reachedT and type(w.at) == "number" and nowN >= w.at then w.reachedT = os.clock(); w.stand0 = G.standM and G.standM.t end
		if not w.arrived and G.frames - w.since > 1800 and (secs <= 0 or not w.sinceT or os.clock() - w.sinceT > secs) then
			log("NATIVE build of " .. tostring(w.origin) .. " for t=" .. tostring(w.at) .. " never arrived: no longer holding (desync risk)")
		else
			keep[#keep + 1] = w
		end
	end
	G.natWait = keep
end

local function matchesWait(w, a)
	if w.origin ~= a.origin then return false end
	if a.natId ~= nil and w.id ~= nil then return w.id == a.natId end
	return w.at == a.at
end

-- the data of an announced build is here: hold at its real time (the capture may come a step after the announce)
nativeReceived = function(a)
	for _, w in ipairs(G.natWait) do
		if matchesWait(w, a) then w.at = a.at; w.arrived = true; w.gotT = w.gotT or os.clock() end
	end
end

local function nativeArrived(a)
	local keep = {}
	for _, w in ipairs(G.natWait) do
		if not matchesWait(w, a) then keep[#keep + 1] = w else G.lagW = w end
	end
	G.natWait = keep
end

-- (0.6.12) The lag line of each build of another player replayed here: how long this game stood at the build's time, waiting
-- for its data and then for its replay, with the data's size. One line per build ("LAG ..."), the measure of the freezes the
-- players feel (big stations: the user's test of 2026-11-03 23:17). MPFEVER_LAGLINE=0: none.
G.lagStart = function(a)
	if os.getenv("MPFEVER_LAGLINE") == "0" then G.lagCur = nil; return end
	local w = G.lagW
	G.lagW = nil
	if w and not matchesWait(w, a) then w = nil end
	local bytes = nil
	pcall(function() bytes = a.lagBytes end)
	G.lagCur = { uid = a.uid, at = a.at, sentT = os.clock(), sentF = G.frames, w = w, bytes = bytes, cmds = 0, stand1 = G.standM and G.standM.t }
end
G.lagCommand = function()
	if G.lagCur then
		G.lagCur.cmds = G.lagCur.cmds + 1; G.lagCur.lastT = os.clock()
		G.lagCur.sends = G.lagCur.sends or {}
		G.lagCur.sends[#G.lagCur.sends + 1] = os.clock()
	end
end
-- (a step of the replay's own work, for the line: G.lagMark("name"))
G.lagMark = function(name)
	if G.lagCur then G.lagCur.marks = G.lagCur.marks or {}; G.lagCur.marks[#G.lagCur.marks + 1] = { name, os.clock() } end
end
-- (each command's answer, for the line: where the replay's time goes, the engine's round trips or this script's work)
G.lagAnswer = function()
	if G.lagCur then G.lagCur.answers = G.lagCur.answers or {}; G.lagCur.answers[#G.lagCur.answers + 1] = os.clock() end
end
-- (from the interface's frame: once the replay has nothing at the engine for 10 frames)
G.lagLine = function()
	local L = G.lagCur
	if not L or (G.replayOut or 0) > 0 or not L.lastT or G.frames - (L.doneF or G.frames) < 10 then
		if L and (G.replayOut or 0) == 0 and L.lastT and not L.doneF then L.doneF = G.frames; L.doneT = os.clock() end
		if L and (G.replayOut or 0) > 0 then L.doneF = nil end
		return
	end
	G.lagCur = nil
	local function ms(a, b) return (a and b) and string.format("%.0f", (b - a) * 1000) or "?" end
	local w = L.w or {}
	local from = w.reachedT or L.sentT
	log("LAG " .. tostring(L.uid) .. " for t=" .. tostring(L.at) .. ": this game stood " .. ms(math.min(from, L.sentT), L.doneT) .. " ms at its time ("
		.. ms(w.reachedT, w.gotT) .. " ms for its data, " .. ms(w.gotT or w.reachedT, L.sentT) .. " ms before its replay, " .. ms(L.sentT, L.doneT) .. " ms of replay, "
		.. L.cmds .. " command(s)); data " .. ms(w.sinceT, w.gotT) .. " ms after its announce" .. (L.bytes and (", " .. L.bytes .. " bytes") or "")
		.. (function()
			local t = {}
			for i, x in ipairs(L.sends or {}) do t[#t + 1] = "+" .. ms(L.sentT, x) .. ">" .. ms(L.sentT, (L.answers or {})[i]) end
			local mk = {}
			for _, x in ipairs(L.marks or {}) do mk[#mk + 1] = x[1] .. " +" .. ms(L.sentT, x[2]) end
			return (#t > 0 and ("; commands sent>answered at " .. table.concat(t, ", ") .. " ms") or "") .. (#mk > 0 and ("; " .. table.concat(mk, ", ")) or "")
		end)()
		-- (0.8: the real stand, frames where the session ran and the engine made no step, see G.standM: before the replay, while
		-- this game waited for its data or for the replay before it, and during the replay)
		.. (function()
			local now = G.standM and G.standM.t
			if not (now and L.stand1) then return "" end
			local before = (w.stand0 and L.stand1 >= w.stand0) and (L.stand1 - w.stand0) or 0
			return string.format("; really stood %.0f ms before the replay, %.0f ms during it", before * 1000, (now - L.stand1) * 1000)
		end)())
end

-- (0.5.14, issue #96) Whether another game's build that came too late here is left unbuilt: this game already built something
-- at a later step (its own build, G.builtAt, or another replay), so the two would land in the other order than on their
-- builders' games, their entities numbered otherwise. A late street replacement made the engine assert and the game crash
-- (AddComponent, the Real Track Cant mod's builds from the host's script, 15 steps late, after two builds of this game). The
-- host's game is reloaded instead (replay_failed). A late build with nothing built here since is built as before; the friends'
-- 4-hour session of 2026-10-29 had none late at all. MPFEVER_LATERESYNC=0: built as before
function G.lateSkip(a, now)
	if a.at >= now or a.fn == "mpfCoJoin" or os.getenv("MPFEVER_LATERESYNC") == "0" then return false end
	-- (0.8.3, #239: a terrain edit is shipped once made, so it always comes some steps late to the other games (Bence#16:51, 9 steps
	-- on YkeWoudstra's game, who had built in between: the host's game was reloaded). It makes no entity: built after another build
	-- here, no id is numbered otherwise; its cells are copied as its builder made them. Built late, as before 0.5.14.
	-- MPFEVER_LATETERRAIN=0: left out and reloaded, as 0.5.14 to 0.8.2)
	if a.fn == "terrainEdit" and os.getenv("MPFEVER_LATETERRAIN") ~= "0" then return false end
	local since = (G.builtAt or -1) > a.at and G.builtAt or nil
	-- (a build of this game released and not shipped yet stands here already, or will at the next step)
	for _, e in ipairs(G.natShipIds or {}) do
		if type(e.at) == "number" and e.at > a.at and e.at <= now then since = math.max(since or -1, e.at) end
	end
	if not since then return false end
	log("LATE native build " .. tostring(a.uid) .. ": this game built at t=" .. since .. " since its t=" .. a.at .. ": not built here, the host's game is reloaded")
	replayFailed(a, "late build after another build")
	-- (the host's game left it out: the host's game is the one reloaded everywhere, so the build is gone on every game, its
	-- builder's too; the chat says so. A player's game that left it out gets it back with the host's game)
	if C.ROLE == "host" then
		G.coSay(C.Tf("La construction de %s est arrivée trop tard sur la partie de l'hôte : elle n'a pas été gardée. Refaites-la.",
			"%s's build reached the host's game too late and was not kept. Please make it again.", tostring(a.origin)))
	end
	return true
end

-- (0.6.7, issue #113) Whether another game's build is left out because this game already failed to reproduce one: a player's game
-- (never the host's, whose game is the one every game reloads) that sent replay_failed differs from the host's from then on, and
-- the next build applied on that state can make the engine assert. HolderLord's game rebuilt a station extension without its two
-- signals (2026-10-31 23:35:41), applied the host's next build (two more signals) a second later and crashed on one of the
-- station's new nodes ('it != components.end()', UI::CSelector) before the resynchronisation could reload it. Left out, a build
-- comes back with the host's game, as a late one does (G.lateSkip). Only for HOLD seconds: when no resynchronisation comes (the
-- launcher waits 15 s between two), the builds are applied again, as before. MPFEVER_FAILHOLD=0: applied as before
-- (sharing system, docs/SHARING-MAP.md section 11) Whether a player's build, as the other games replay it, demolishes a construction of
-- another company that this company has no right to build on (mpfever_feat_share.lua): the simulation never checked who owns what
-- a build removes, only the tools' filter did, so a modified client could demolish another company's depot, station or warehouse.
-- The same answer on every game (the owners and the saved grants are the same); the builder's own game differs from then on, as a
-- game that cheats does. MPFEVER_BUILDGUARD=0 (the host's session setting, the same on every game) turns it off; MPFEVER_NOOWNERGUARD=1 turns off both owner guards
function G.ownerSkip(a)
	if not (a.co and type(a.args) == "table" and type(a.args[1]) == "table") then return false end
	local why = SIM.buildGuardWhy(a.co, a.args[1], a.at, G.bind)
	if not why then return false end
	log("NATIVE REPLAY " .. tostring(a.uid) .. " of company " .. tostring(a.co) .. " refused on every game: " .. why)
	return true
end

-- The builder's own game judges its build as the others will judge it, at the build's own stamp: a right that is not there (yet, or
-- any more) is a clean refusal here too (the build is not made, its player is told), not a build only this game has, which the others
-- refuse and a resynchronisation then undoes. Made at the click, on the tool's copy of the build (the held build and the one released at
-- once, BUILDLEAD, alike: G.ownerSelfClick).
G.ownerSelf = function(copy, at)
	if not (G.myCo and type(copy) == "table") then return nil end
	return SIM.buildGuardWhy(G.myCo, copy, at, nil)
end
-- true when the build the DLL reports (its id) was left out: the DLL drops it (or the engine refuses the tool's command, as for a held
-- build left out by G.restale), nothing is announced to the other games, the player is told
G.ownerSelfClick = function(id, at)
	local t = G.toolCopy
	if not (t and type(t.compact) == "table" and G.frames - t.frame <= ((t.at == "prepare" or t.at == "create") and 120 or 5)) then return false end
	local okO, whyO = pcall(G.ownerSelf, t.compact, at)
	if not (okO and whyO) then return false end
	if G.failidOn() then
		nativeCtl("failid " .. id)
		nativeCtl("releaseid " .. id)
		O.sendCommand(O.event("mpfever", "mpfever", "nop", {}))
	else
		nativeCtl("dropid " .. id)
	end
	G.toolCopy = nil
	log("native build " .. tostring(id) .. " left out here before it was sent: " .. whyO)
	G.coSay(C.Tf("Votre construction a Ã©tÃ© annulÃ©e : vous n'avez pas (ou plus) le droit d'intervenir sur la construction d'une autre entreprise.",
		"Your build was cancelled: you have no right (yet, or any more) to build on another company's construction."))
	return true
end

G.BROKEN_HOLD = 45
function G.brokenSkip(a)
	-- (0.8.9, #305: seaso's game, the host, 2026-11-14 15:49) Brumaren's edit of a modular station was rebuilt there without the
	-- 7 stops and signals on the station's own tracks (a resynchronisation asked for), and his next edit of the same station, applied
	-- on that state 3 s later, crashed the host's game ('it != components.end()', GetComponentDataIndex) before the
	-- resynchronisation. The host's game is the one every game reloads, so it leaves out only what can crash it: the next edits of
	-- constructions by the same player, for HOLD seconds; that player is told to make them again after the resynchronisation
	local hb = G.hostBroken
	if hb and C.ROLE == "host" then
		if os.clock() - hb.at > G.BROKEN_HOLD then
			G.hostBroken = nil
		-- ((0.8.14, #364 and #381: Holzi's rail depot rebuilt on the host without the signal on its own track, then his next build, a
		-- signal on that track, no construction in it, applied and the host's game crashed, 'it != components.end()'. Every native
		-- build of that player is left out now. MPFEVER_HOSTFAILHOLDALL=0: only his edits of constructions, as 0.8.9 to 0.8.13)
		elseif a.origin == hb.origin and a.native and type(a.args) == "table" and type(a.args[1]) == "table"
			and (os.getenv("MPFEVER_HOSTFAILHOLDALL") ~= "0" or #(a.args[1].toRemove or {}) > 0 or #(a.args[1].toAdd or {}) > 0) then
			log("NATIVE REPLAY " .. tostring(a.uid) .. ": an edit of a construction by the player whose " .. hb.uid .. " this game could not reproduce ("
				.. hb.why .. "): not built here before the resynchronisation")
			pcall(send, "replay_failed", { uid = tostring(a.uid), why = "construction edit after " .. hb.uid })
			pcall(G.coSay, C.Tf("La modification de %s n'a pas été gardée (la partie se resynchronise) : refaites-la ensuite.",
				"%s's edit was not kept (the game is resynchronising): please make it again afterwards.", tostring(a.origin)))
			return true
		end
	end
	local b = G.replayBroken
	if b == nil or a.fn == "mpfCoJoin" then return false end
	if os.clock() - b.at > G.BROKEN_HOLD then
		log("NATIVE REPLAY: no resynchronisation " .. G.BROKEN_HOLD .. " s after " .. b.uid .. " was not reproduced: the builds are applied again")
		G.replayBroken = nil
		return false
	end
	log("NATIVE REPLAY " .. tostring(a.uid) .. ": not built here, this game differs since " .. b.uid .. " (" .. b.why .. "): the host's game reloads it")
	return true
end

-- (0.8.17, #400) While the launcher has not said whether the action this game could not apply was refused on every game (it
-- waits for the other games' reports, up to 20 s since 0.8.17), another player's build due here is held, the game standing at
-- its step, instead of being left out (G.brokenSkip): refused everywhere ("replay_alike"), this game did not differ and the build
-- goes at its step; left out, it was lost on this game only, and the games parted although nobody differed before (a second
-- sale of the same vehicles, refused by every game, made every player's game but the host's drop the next build of another
-- player). Not longer than 25 s (then left out, as before); not a join. MPFEVER_BROKENWAIT=0: left out at once, as before
G.brokenWaitOn = os.getenv("MPFEVER_BROKENWAIT") ~= "0"
G.BROKEN_WAIT = 25
G.brokenWait = function(a)
	local b = G.replayBroken
	if not G.brokenWaitOn or b == nil or type(a) ~= "table" or a.fn == "mpfCoJoin" then return false end
	if os.clock() - b.at > G.BROKEN_WAIT then return false end
	-- ((0.8.17, the review of the night) the launcher's word came as a resynchronisation: the build is left out, as before, and the
	-- game goes on to the resynchronisation's pause instead of standing until the 25 s are over)
	if G.session and G.session.resync then return false end
	G.brokenHolding = G.frames
	if not a.brokenWaitLogged then
		a.brokenWaitLogged = true
		log("NATIVE REPLAY " .. tostring(a.uid) .. ": waits at t=" .. tostring(a.at) .. " for the launcher's word on " .. tostring(b.uid) .. ", which this game could not apply (refused everywhere or a resynchronisation)")
	end
	return true
end

-- (0.7.7) the host's launcher: that build was refused on every game, its builder's too (a computer company's garage refused
-- everywhere, 2026-11-08): this game does not differ, the next builds are applied (see "replay_failed" in the launcher)
H.replay_alike = function(from, p)
	if G.hostBroken and type(p) == "table" and tostring(p.uid) == G.hostBroken.uid then G.hostBroken = nil end
	local b = G.replayBroken
	if b and type(p) == "table" and tostring(p.uid) == b.uid then
		G.replayBroken = nil
		log("NATIVE REPLAY: " .. b.uid .. " was refused on every game, its builder's too: this game does not differ, the builds go on")
	end
end

-- Another game's terrain edit, in two phases so that a failure never reaches the engine: (1) the cells go to the DLL (a file and
-- a control line, read when the next command enters the command list: a nop event is sent for that) and the DLL says "ready";
-- (2) only then a command with an empty grid of the same size goes to the engine, and the DLL copies the cells into it as it
-- enters the command list ("injected"). An empty grid applied by itself would flatten the ground it covers.
local function terrainFail(a, why)
	G.terrainBusy = nil
	log("TERRAIN REPLAY " .. tostring(a.uid) .. ": " .. why)
	replayFailed(a, why)
end

local function replayTerrain(a)
	local t = a.args or {}
	if type(t.blob) ~= "string" or type(t.w) ~= "number" or type(t.h) ~= "number" then
		return terrainFail(a, "no cells received")
	end
	G.terrainInSeq = (G.terrainInSeq or 0) + 1
	local okT, tm = pcall(os.time)
	local id = ((okT and tm or 0) % 100000) * 1000 + G.terrainInSeq % 1000
	local f = C.IO.open(C.DIR .. BS .. "terrain_in_" .. id .. ".txt", "wb")
	if not f then return terrainFail(a, "cannot write the cells") end
	f:write(t.blob)
	f:close()
	G.terrainBusy = { id = id, frame = G.frames, a = a, phase = "load" }
	nativeCtl("tin " .. id)
	O.sendCommand(O.event("mpfever", "mpfever", "nop", {}))     -- the DLL reads the control line when this command enters the list
end

local function sendTerrainCarrier(busy)
	local a, id = busy.a, busy.id
	local t = a.args
	local okc, cmd = pcall(function()
		local prop = api.type.Proposal.new()
		prop.terrain.baseHeightMod = api.type.GridVec2f.new(t.x0, t.y0, t.w, t.h)
		local ctx = api.type.Context.new()
		ctx.player = api.engine.util.getPlayer()
		return api.cmd.makeWorldBuildProposalCmd(prop, ctx, false, true)
	end)
	if not okc or not cmd then return terrainFail(a, "command not made (" .. shortErr(cmd) .. ")") end
	busy.phase = "inject"
	busy.frame = G.frames
	-- (a replay without town statistics of its own: its brush volume is never added to another build's, see SIM.townTag)
	toSim("replaying", { nots = true })
	toSim("terrain_note", { v = tonumber(tostring(t.fnv):sub(-8), 16) or 0, at = a.at })
	local hx, hy = (t.x0 + math.floor(t.w / 2)) * 4 + 2, (t.y0 + math.floor(t.h / 2)) * 4 + 2
	local h0 = nil
	pcall(function() h0 = api.engine.terrain.getBaseHeightAt(api.type.Vec2f.new(hx, hy)) end)
	replaySend(cmd, function(res, success)
		local h1 = nil
		pcall(function() h1 = api.engine.terrain.getBaseHeightAt(api.type.Vec2f.new(hx, hy)) end)
		log("TERRAIN REPLAY " .. tostring(a.uid) .. (success and " applied" or " REFUSED") .. " (" .. t.w .. "x" .. t.h .. " cells at " .. t.x0 .. ","
			.. t.y0 .. "; DLL: " .. tostring(G.terrainIn[id]) .. "; height at the centre " .. tostring(h0) .. " -> " .. tostring(h1) .. ")")
		G.waits[#G.waits + 1] = { at = G.frames + 30, fn = function()
			log("TERRAIN REPLAY " .. tostring(a.uid) .. ": ground now sum " .. tostring(G.terrainSum(t.x0, t.y0, t.w, t.h)))
		end }
		if not success then replayFailed(a, "terrain refused") end
	end)
end

-- every frame: moves the edit being replayed from one phase to the next
local function pumpTerrain()
	local busy = G.terrainBusy
	if not busy then return end
	local st = G.terrainIn[busy.id]
	local age = G.frames - busy.frame
	if busy.phase == "load" then
		-- (a later frame than the replay's start: the edit is paid by the company of the player who made it, as there)
		if st == "ready" then
			local okc, errc = pcall(withActor, PL(busy.a), sendTerrainCarrier, busy)
			if not okc then terrainFail(busy.a, "carrier failed: " .. tostring(errc)) end
		elseif st == "failed" then terrainFail(busy.a, "the native module could not read the cells")
		elseif age > 180 then terrainFail(busy.a, "the native module did not answer (" .. tostring(st) .. ")") end
	else
		if st == "injected" then G.terrainBusy = nil
		elseif age > 300 then terrainFail(busy.a, "the cells were not injected (" .. tostring(st) .. ")") end
	end
end

-- A player joins the company game (act mpfCoJoin, applied by every game at the same game time while all are held there): the
-- registry in the simulation state takes the player in, then, for a new company, the engine creates its player entity (the
-- answer of that command gives the entity of THIS game), which is stored with the company, and the company gets its start money.
local function coCreate(b, c)
	local r, g, bl = CO.rgb(c.color)
	local okc, cmd = pcall(function() return api.cmd.makeGameAddPlayerCmd(tostring(c.name), api.type.Vec3f.new(r, g, bl)) end)
	if not okc or not cmd then log("companies: add player command " .. shortErr(cmd)); G.coBusy = nil; return end
	replaySend(cmd, function(res, success)
		local ent = nil
		pcall(function() ent = res.resultEntity end)
		if not success or type(ent) ~= "number" then
			log("companies: the engine refused the new company " .. tostring(c.id)); G.coBusy = nil; return
		end
		toSim("co_set", { id = c.id, ent = ent })
		-- (its own start money, from its join, 0.5.14; else the registry's)
		local start = tonumber(c.start) or (G.co and G.co.start) or 0
		if start > 0 then
			local entry = api.type.JournalEntry.new()
			entry.amount = math.floor(start + 0.5)
			entry.time = -1
			entry.category.type = api.type.JournalEntry.Type.OTHER
			replaySend(api.cmd.makeJournalBookAssetCmd(ent, entry), function() end)
		end
		log("companies: company " .. c.id .. " created (player entity " .. ent .. "), start money " .. tostring(start))
	end)
end

-- The join is sent to the simulation, then this game waits until its copy of the registry shows the company the join gave (the
-- simulation records it under this send's token, see coApply) and works from that company's number. It never decides in the
-- frame that sends: G.co is read once per frame, before the join is applied. A client that applied two joins on two frames in
-- a row found the player in its old company there (the registry before the join), took it as known and never created the
-- player entity of the new company the host created: their money and loans differed, another resynchronisation followed.
-- MPFEVER_COJOINSTALE=1: as before (the company matched by name and account in G.co, in the frame that sends too).
local function pumpCompanies()
	local b = G.coBusy
	if not b then return end
	local age = G.frames - b.frame
	if os.getenv("MPFEVER_COJOINSTALE") == "1" then
		local c = G.co and CO.match(G.co, b.a.args.key, b.a.args.sid, b.a.args.host == true)
		if b.phase == "apply" then
			if not b.sent then b.sent = true; toSim("co_apply", b.a) end
			if c then
				if c.ent then G.coBusy = nil
				else b.phase = "create"; b.frame = G.frames; coCreate(b, c) end
			elseif age > 240 then
				log("companies: the registry did not take the player in"); G.coBusy = nil
			end
		elseif b.phase == "create" then
			if c and c.ent then G.coBusy = nil
			elseif age > 600 then log("companies: the new company was not created"); G.coBusy = nil end
		end
		return
	end
	if b.phase == "apply" then
		if not b.sent then
			b.sent = true
			-- (the token of this send: unique on this game, across loads too, as an act's number and time may come again after
			-- a resynchronisation at the same game time)
			b.tok = tostring(G.me) .. ":" .. G.frames .. ":" .. math.floor(os.clock() * 1000)
			local a2 = {}
			for k, v in pairs(b.a) do a2[k] = v end
			a2.coTok = b.tok
			toSim("co_apply", a2)
			return
		end
		local j = nil
		for _, x in ipairs((G.co and G.co.joined) or {}) do if x.k == b.tok then j = x end end
		local c = j and CO.find(G.co, j.id)
		if c then
			if c.ent then G.coBusy = nil
			else b.id = c.id; b.phase = "create"; b.frame = G.frames; coCreate(b, c) end
		elseif age > 240 then
			log("companies: the registry did not take the player in"); G.coBusy = nil
		end
	elseif b.phase == "create" then
		local c = G.co and CO.find(G.co, b.id)
		if c and c.ent then G.coBusy = nil
		elseif age > 600 then log("companies: the new company was not created"); G.coBusy = nil end
	end
end

-- Trees, plants and rocks another player placed with the brush (see captureNativeBuild): the same models at the same places, in the
-- mod's own construction; what the brush removed is removed too.
-- (the name a mod's construction is known by: tried once)
K.ASSET_CON = "mpfever_1::/mpfever_asset.con"
local function assetConName()
	if G.assetConName == nil then
		G.assetConName = false
		for _, n in ipairs({ "mpfever_1::/mpfever_asset.con", "mpfever_asset.con", "::/mpfever_asset.con", "/mpfever_asset.con", "mpfever_1::mpfever_asset.con" }) do
			local ok, id = pcall(api.res.constructionRep.find, n)
			log("assets: construction name '" .. n .. "' -> " .. tostring(ok and id))
			if ok and type(id) == "number" and id >= 0 and not G.assetConName then G.assetConName = n end
		end
	end
	return G.assetConName or K.ASSET_CON
end

-- How many of an asset build's models already stand on this game: the same model less than 5 cm away (across), in a group of
-- trees or the mod's asset construction around them (one octree search around them all). Returns the number of models and the
-- number found here.
G.assetsStanding = function(assets)
	local pts = {}
	for _, as in ipairs(assets or {}) do
		local t = as.transf
		if type(t) == "table" and type(t[13]) == "number" then
			for _, m in ipairs(as.models or {}) do
				local mt = m.transf
				if type(mt) == "table" and type(mt[13]) == "number" then
					local x, y, z = mt[13], mt[14], mt[15]
					pts[#pts + 1] = { m = R.normModel(m.id), x = t[1] * x + t[5] * y + t[9] * z + t[13], y = t[2] * x + t[6] * y + t[10] * z + t[14] }
				end
			end
		end
	end
	if #pts == 0 then return 0, 0 end
	local cx, cy = 0, 0
	for _, q in ipairs(pts) do cx, cy = cx + q.x, cy + q.y end
	cx, cy = cx / #pts, cy / #pts
	local rad = 0
	for _, q in ipairs(pts) do rad = math.max(rad, math.sqrt((q.x - cx) ^ 2 + (q.y - cy) ^ 2)) end
	-- (the models around, in cells of 1 m)
	local grid, seen = {}, {}
	for _, compName in ipairs({ "ASSET_GROUP", "MODEL_INSTANCE_LIST" }) do
		for _, e in ipairs(R.assetsNear({ x = cx, y = cy }, math.min(rad + 50, 2000), compName)) do
			if not seen[e] then
				seen[e] = true
				local c = nil
				pcall(function() c = api.engine.getComponent(e, api.type.ComponentType.CONSTRUCTION) end)
				if not c or R.isAssetFile(c.fileName) then
					R.eachInstance(e, function(id, q)
						if q then
							local key = math.floor(q.x) .. ":" .. math.floor(q.y)
							local cell = grid[key]
							if not cell then cell = {}; grid[key] = cell end
							cell[#cell + 1] = { m = R.modelName(id), x = q.x, y = q.y }
						end
					end)
				end
			end
		end
	end
	local here = 0
	for _, q in ipairs(pts) do
		local found = false
		local fx, fy = math.floor(q.x), math.floor(q.y)
		for dx = -1, 1 do
			for dy = -1, 1 do
				for _, it in ipairs(grid[(fx + dx) .. ":" .. (fy + dy)] or {}) do
					if it.m == q.m and (it.x - q.x) ^ 2 + (it.y - q.y) ^ 2 < 0.0025 then found = true end
				end
			end
		end
		if found then here = here + 1 end
	end
	return #pts, here
end

-- Whether a replay of trees is sent as a player's build, as the builder's brush or bulldozer build was: the game's towns script
-- counts the trees of a player's build only (town_util.getProposalStats: the groups removed, less the trees built again). Sent as
-- a script's build before, the bulldozer on one tree near a town lowered that town's score on the builder's game only, and the games
-- were reloaded at the next checks of script:towns. Its town statistics are never added to another build's (its "replaying"
-- events say so, see SIM.townTag): a replay of trees carries none of its own. MPFEVER_ASSETPI=0: as before (a script's build)
G.assetPI = function() return os.getenv("MPFEVER_ASSETPI") ~= "0" end

-- (replayAssets) the tree groups removed one after the other by the engine's own removal proposal, then the trees the builder kept
-- (cons, the mod's constructions) in one build. The removals free their ids at the end of each build, as the builder's single
-- build did, so the trees built after them take the same ids from the queue of freed ids as on the builder's game (unless that
-- queue was empty). Player-initiated as replayAssets' build (G.assetPI): the towns count the groups removed, then the trees built
-- again, which adds up to the builder's one tree taken away (their penalty is linear in the trees).
-- The groups of trees rm removed and the kept trees cons (the mod's constructions) built in ONE native build, as the builder's
-- bulldozer did: the towns count that build once, the trees taken away less the trees built again (in two builds the towns' score
-- and penalty, kept within their bounds after each build, could end elsewhere than the builder's near a town of low score). A
-- script's proposal cannot name a group of trees to remove (the factory refuses it, and the engine's createProposalRemove too:
-- "Unknown exception", 2026-10-25), a native proposal can, as the game's reforestation does. The kept trees are converted by the
-- engine first: a dry run it refuses (the kept trees twice, colliding with themselves and with the group still standing), whose
-- result carries them as the native proposal wants them. dry(cmd, cb) sends the dry run; done(cmd, how, builtDry) gets the
-- command of the build, or nil and why (builtDry: the dry run was built, a desync on a replaying game)
G.treeProposal = function(rm, cons, ctx, pi, dry, done)
	local function native(conv)
		local okP, P = pcall(function()
			local P = api.type.Proposal.new()
			local l = {}
			for i, e in ipairs(rm) do l[i] = e end
			P.toRemove = l
			if conv then P.toAdd = conv end
			return P
		end)
		if not okP or not P then return nil, "native proposal " .. shortErr(P) end
		local okc, cmd = pcall(function() return api.cmd.makeWorldBuildProposalCmd(P, ctx, false, pi) end)
		if not okc or not cmd then return nil, "native command " .. shortErr(cmd) end
		return cmd
	end
	if #cons == 0 then
		local cmd, why = native(nil)
		return done(cmd, cmd and (#rm .. " tree group(s) removed in one native build") or why)
	end
	local sp = api.type.SimpleProposal.new()
	local l = {}
	for _, c in ipairs(cons) do l[#l + 1] = c end
	for _, c in ipairs(cons) do l[#l + 1] = c end
	local okd, dcmd = pcall(function()
		sp.constructionsToAdd = l
		return api.cmd.makeWorldBuildProposalCmd(sp, ctx, false, false)
	end)
	if not okd or not dcmd then return done(nil, "kept trees: dry run not made " .. shortErr(dcmd)) end
	dry(dcmd, function(res, success)
		if success then return done(nil, "kept trees: the dry run was built instead of refused", true) end
		local conv = {}
		pcall(function() local t = res.proposal.toAdd; for i = 1, #cons do conv[i] = t[i] end end)
		if #conv ~= #cons then return done(nil, "kept trees: the engine's conversion has " .. #conv .. " construction(s), " .. (2 * #cons) .. " expected") end
		local cmd, why = native(conv)
		-- (the converted constructions live in that result: kept until the command is made)
		G.treeDryRes = res
		done(cmd, cmd and (#rm .. " tree group(s) removed and " .. #conv .. " construction(s) of kept trees in one native build") or why)
	end)
end

G.assetEngineRemoval = function(a, uid, rm, cons, ctx, strict)
	local pi = G.assetPI()
	local function fail(why)
		log("ASSET REPLAY " .. uid .. ": " .. why)
		if strict then replayFailed(a, ("asset removal: " .. why):sub(1, 100)) end
	end
	-- one native build first (G.treeProposal); refused, or not made: the groups one after the other as below. MPFEVER_TREEONEBUILD=0:
	-- as before (the engine's removal of each group, then the kept trees)
	-- (the dry run is refused only because its copies collide: with the asset construction's flags of 0.5.1, skipCollision, every
	-- replaying game would build it, so the groups one after the other then)
	if os.getenv("MPFEVER_TREEONEBUILD") ~= "0" and os.getenv("MPFEVER_ASSETOLDFLAGS") ~= "1" and not a.treeOneTried then
		a.treeOneTried = true
		local function dry(cmd, cb)
			toSim("replaying", { nots = true })
			replaySend(cmd, cb)
		end
		return G.treeProposal(rm, cons, ctx, pi, dry, function(cmd, how, builtDry)
			if builtDry then return fail(how .. " (desync)") end
			if not cmd then
				log("ASSET REPLAY " .. uid .. ": " .. how .. ": the groups one after the other")
				return G.nowOrNext(function() G.assetEngineRemoval(a, uid, rm, cons, ctx, strict) end)
			end
			toSim("replaying", { nots = true })
			replaySend(cmd, function(res, success)
				G.treeDryRes = nil
				if success then log("ASSET REPLAY " .. uid .. ": " .. how .. ": BUILT") return end
				local why = ""
				pcall(function() why = C.ser(C.marshal(res.resultProposalData.errorState.messages)) end)
				log("ASSET REPLAY " .. uid .. ": " .. how .. ": refused " .. why .. ": the groups one after the other")
				G.nowOrNext(function() G.assetEngineRemoval(a, uid, rm, cons, ctx, strict) end)
			end)
		end)
	end
	local function step(i)
		if i > #rm then
			if #cons == 0 then log("ASSET REPLAY " .. uid .. ": " .. #rm .. " tree group(s) removed by the engine's removal: BUILT") return end
			local sp = api.type.SimpleProposal.new()
			sp.constructionsToAdd = cons
			local okc, cmd = pcall(function() return api.cmd.makeWorldBuildProposalCmd(sp, ctx, true, pi) end)
			if not okc or not cmd then fail("the kept trees: command " .. shortErr(cmd)) return end
			toSim("replaying", { nots = true })
			replaySend(cmd, function(res, success)
				local why = ""
				if not success then pcall(function() why = C.ser(C.marshal(res.resultProposalData.errorState.messages)) end) end
				if success then log("ASSET REPLAY " .. uid .. ": " .. #rm .. " tree group(s) removed by the engine's removal, " .. #cons .. " construction(s) of kept trees: BUILT")
				else fail("the kept trees refused " .. why) end
			end)
			return
		end
		local okP, P = pcall(api.engine.util.proposal.createProposalRemove, rm[i], ctx)
		-- (the engine's removal refuses a group of trees, "Unknown exception": a native proposal naming it, as G.treeProposal;
		-- MPFEVER_TREEONEBUILD=0: as before, not reproduced)
		if not okP or not P then
			local okN, PN = false, "off"
			if os.getenv("MPFEVER_TREEONEBUILD") ~= "0" then
				okN, PN = pcall(function()
					local q = api.type.Proposal.new()
					q.toRemove = { rm[i] }
					return q
				end)
			end
			if okN and PN then okP, P = true, PN
			else fail("no engine removal for group " .. rm[i] .. " (" .. shortErr(P) .. "; native " .. shortErr(PN) .. ")") return end
		end
		local okc, cmd = pcall(function() return api.cmd.makeWorldBuildProposalCmd(P, ctx, true, pi) end)
		if not okc or not cmd then fail("the engine's removal of group " .. rm[i] .. ": command " .. shortErr(cmd)) return end
		toSim("replaying", { nots = true })
		replaySend(cmd, function(res, success)
			if not success then
				local why = ""
				pcall(function() why = C.ser(C.marshal(res.resultProposalData.errorState.messages)) end)
				fail("the engine's removal of group " .. rm[i] .. " refused " .. why)
				return
			end
			step(i + 1)
		end)
	end
	step(1)
end

local function replayAssets(a)
	local args = C.copy(a.args or {})
	local miss = R.translateIn(args, G.bind)
	local uid = tostring(a.uid)
	local rm, unresolved = {}, 0
	for _, e in ipairs(args.toRemove or {}) do
		if type(e) == "number" and e >= 0 then rm[#rm + 1] = e else unresolved = unresolved + 1 end
	end
	-- A removal not found here, or one the builder could not describe (args.lost): the builder's game took away a group of trees
	-- this game would keep, so every entity made afterwards got another id here and the games drifted apart minutes later (the
	-- 22:30 resync of 0.5.1: "0 removed: BUILT"). The build is then reported as not reproduced, and the host's game is reloaded at
	-- once. Unless this game already has it: a savegame loaded during a resynchronisation holds it when the host applied it before
	-- saving; then none of its removals is here and every tree it adds already stands (a removal alone, with nothing to add and
	-- nothing lost: its group is not here, the same). MPFEVER_ASSETSTRICT=0: as before (built without the removals not found, and
	-- a refusal only logged)
	local strict = os.getenv("MPFEVER_ASSETSTRICT") ~= "0"
	local lost = tonumber(args.lost) or 0
	if strict and (unresolved > 0 or lost > 0) then
		local okS, nm, here = pcall(G.assetsStanding, args.assets)
		if not okS then log("ASSET REPLAY " .. uid .. ": models here not counted: " .. shortErr(nm)); nm, here = -1, 0 end
		local why = unresolved .. " removal(s) not found here, " .. lost .. " not described by the builder, " .. tostring(here) .. "/" .. tostring(nm) .. " model(s) already here"
		if #rm == 0 and ((nm > 0 and here == nm) or (nm == 0 and lost == 0)) then
			log("ASSET REPLAY " .. uid .. ": already built (loaded savegame): " .. why .. ": not built again")
			return
		end
		log("ASSET REPLAY " .. uid .. ": asset removal not found (" .. why .. "): not reproduced")
		replayFailed(a, "asset removal not found")
		return
	end
	-- (the removals and the trees added back in ONE build, as on the builder's game: the ids the engine frees and gives are then the same)
	local sp = api.type.SimpleProposal.new()
	local cons = {}
	for i, as in ipairs(args.assets or {}) do
		local ce = api.type.SimpleProposal.ConstructionEntity.new()
		ce.fileName = assetConName()
		ce.params = { mpfModels = as.models or {}, seed = 1 }
		ce.transf = C.plain(as.transf)
		ce.playerEntity = (type(as.player) == "number" and as.player >= 0) and as.player or -1
		pcall(function() ce.name = "" end)
		cons[#cons + 1] = ce
	end
	if #cons > 0 then sp.constructionsToAdd = cons end
	if #rm > 0 then sp.constructionsToRemove = rm end
	local ctx = api.type.Context.new()
	ctx.checkTerrainAlignment = false
	ctx.cleanupStreetGraph = false
	ctx.gatherBuildings = false
	ctx.gatherFields = false
	ctx.player = api.engine.util.getPlayer()
	-- (a player's build, as the builder's: see G.assetPI)
	local pi = G.assetPI()
	-- (the game's own groups of trees: the factory throws on them every time, after an engine assertion that writes a crash dump
	-- and holds the game a moment - four times in a 4-hour session of 2026-10-29. Straight to the engine's removal then; the mod's
	-- own asset constructions still go to the factory. MPFEVER_ASSETFACTORYFIRST=1: the factory first, as before)
	if #rm > 0 and os.getenv("MPFEVER_ASSETENGINERM") ~= "0" and os.getenv("MPFEVER_ASSETFACTORYFIRST") ~= "1" then
		local gameGroups = 0
		for _, e in ipairs(rm) do
			pcall(function()
				local c = api.engine.getComponent(e, api.type.ComponentType.CONSTRUCTION)
				if not c or tostring(c.fileName) ~= tostring(assetConName()) then gameGroups = gameGroups + 1 end
			end)
		end
		if gameGroups == #rm then
			log("ASSET REPLAY " .. uid .. ": " .. #rm .. " group(s) of the game's trees to remove (" .. table.concat(rm, ","):sub(1, 80) .. "): the engine's removal")
			return G.assetEngineRemoval(a, uid, rm, cons, ctx, strict)
		end
	end
	local okc, cmd = pcall(function() return api.cmd.makeWorldBuildProposalCmd(sp, ctx, true, pi) end)
	-- A script proposal with a group of trees in constructionsToRemove is refused by the factory ("Unknown exception", treeerase
	-- 2026-10-25): every group is then removed with the engine's own removal proposal (createProposalRemove, what the game's scripts
	-- use for an industry), one after the other, and the trees it keeps are built after them, all at the build's step.
	-- MPFEVER_ASSETENGINERM=0: as before (not reproduced, see below)
	if (not okc or not cmd) and #rm > 0 and os.getenv("MPFEVER_ASSETENGINERM") ~= "0" then
		log("ASSET REPLAY " .. uid .. ": the factory does not take the tree group(s) " .. table.concat(rm, ","):sub(1, 80) .. " for removal (" .. shortErr(cmd) .. "): the engine's removal instead")
		return G.assetEngineRemoval(a, uid, rm, cons, ctx, strict)
	end
	if not okc or not cmd then
		-- (a group of trees the factory does not take for removal: not reproduced. No native proposal with the removal alone: such
		-- partial native proposals have hung the engine's factory)
		log("ASSET REPLAY " .. uid .. ": command " .. shortErr(cmd) .. (#rm > 0 and (" (with " .. #rm .. " group(s) of trees to remove: " .. table.concat(rm, ",") .. ")") or ""))
		replayFailed(a, "assets not rebuilt")
		return
	end
	toSim("replaying", { nots = true })
	replaySend(cmd, function(res, success, ear)
		local why = ""
		if not success then pcall(function() why = C.ser(C.marshal(res.resultProposalData.errorState.messages)) end) end
		G.assetReplays = (G.assetReplays or 0) + 1
		if G.assetReplays <= 10 or not success or #rm > 0 then
			log("ASSET REPLAY " .. uid .. ": " .. #cons .. " construction(s), " .. #rm .. " removed" .. (#rm > 0 and (" (" .. table.concat(rm, ","):sub(1, 120) .. ")") or "")
				.. (#miss > 0 and (" (not found here: " .. #miss .. ")") or "") .. ": " .. (success and "BUILT" or ("refused " .. why)))
		end
		-- A refused asset replay: the builder's game removed and made entities this one did not, so every later id differs here (0.5.1
		-- took it for a difference of decoration only). MPFEVER_ASSETSTRICT=0: as before
		if not success and strict then
			replayFailed(a, #rm > 0 and "asset removal refused" or "assets refused")
			return
		end
		if not success then return end
		-- (what the engine made of the trees, for H.assetdescribe: an AssetGroup or not)
		local made, isMade = G.madeEntities(res, ear), {}
		for _, e in ipairs(made) do isMade[e] = true end
		G.assetReplayed = G.assetReplayed or {}
		for _, e in ipairs(made) do G.assetReplayed[#G.assetReplayed + 1] = e end
		while #G.assetReplayed > 20 do table.remove(G.assetReplayed, 1) end
		-- (the removed groups must be gone; an id the new trees took again counts as gone)
		if #rm > 0 then
			G.waits[#G.waits + 1] = { at = G.frames + 30, fn = function()
				local still, reused = {}, 0
				for _, e in ipairs(rm) do
					if isMade[e] then reused = reused + 1
					elseif R.isTreeGroup(e) then still[#still + 1] = e end
				end
				log("ASSET REPLAY " .. uid .. ": removed tree group(s) gone here: " .. (#still == 0 and "yes" or ("NO, still " .. table.concat(still, ",")))
					.. (reused > 0 and (" (" .. reused .. " id(s) taken again by the new trees)") or ""))
			end }
		end
	end)
end

-- A build of constructions only (a headquarters, a depot on its own...) whose every construction already stands here, the same file
-- at the same place: the savegame this game loaded had it (the host built it during the pause of a resynchronisation, saved it,
-- then shipped it to the game that was loading). Built again, it stood twice on this game only (the collision refused every form
-- but the last), then the companies got other entity ids here and the game stopped at the next load. MPFEVER_ALREADYBUILT=0: as before
-- Only an act that savegame can hold is looked at: one stamped at or before the game time this game loaded (G.loadT, the savegame's
-- time: the host applies an act at its time, so what it saved is stamped no later); a later act cannot be in it and is built as
-- usual. And the constructions are looked for around their place (R.conNear, the octree) instead of among every construction of
-- the map. Before, every construction-only build of another player was checked (a full read of the map's constructions in the
-- interface, about 0.1 s each on a large map), and the same mod construction placed twice at one spot was built once here and
-- twice on the builder's game (a resynchronisation). MPFEVER_ALREADYBUILT=all: as before (every act, the whole map)
-- The game time stands still in the pause after a load, so a build made in it is stamped the load's time too: a build whose
-- builder had loaded the same resynchronisation as this game (a.lt, G.loadId) was made after its savegame was taken and is not
-- looked at either. MPFEVER_ALREADYBUILT=time: the game time only
G.alreadyBuilt = function(a)
	local sw = os.getenv("MPFEVER_ALREADYBUILT")
	if a.fn ~= "makeWorldBuildProposalCmd" or sw == "0" then return false end
	if sw ~= "all" and not (type(G.loadT) == "number" and type(a.at) == "number" and a.at <= G.loadT) then return false end
	if sw ~= "all" and sw ~= "time" and a.lt ~= nil and a.lt == G.loadId then return false end
	local m = type(a.args) == "table" and a.args[1]
	if type(m) ~= "table" or #(m.toAdd or {}) == 0 or #(m.toRemove or {}) > 0 then return false end
	local st = m.proposal or {}
	if #(st.addedSegments or {}) + #(st.removedSegments or {}) + #(st.addedNodes or {}) + #(st.removedNodes or {}) > 0 then return false end
	for _, ce in ipairs(m.toAdd) do
		local t = ce.transf
		if type(t) ~= "table" or type(t[13]) ~= "number" then return false end
		local p = { x = t[13], y = t[14], z = t[15] }
		local e, listed = nil, false
		if sw ~= "all" then e, listed = R.conNear(ce.fileName, p, 0.1) end
		-- (the octree listed no construction around the place: looked for the old way, once in a while only, see above)
		if not e and not listed then e = R.resolve({ k = "con", id = -1, f = ce.fileName, p = p }) end
		local c = type(e) == "number" and api.engine.getComponent(e, api.type.ComponentType.CONSTRUCTION)
		local q = c and R.matPos(c.transf)
		if not q or (q.x - p.x) ^ 2 + (q.y - p.y) ^ 2 + (q.z - p.z) ^ 2 > 0.01 then return false end
	end
	return true
end

-- A replay due now waits while the engine may still be making a step: "now" is this interface's copy of the game time, and a
-- build sent while the engine finished one more step landed a step later on that game only, with no "LATE" (a replay of the
-- friends' session, 2026-10-26: theop#1:41 built at 105717600 on one game and 105717400 on the other, both games drifting from
-- then on; "REPLAY SEND ... still=false stepTarget=nil"). It goes once the engine is proven still, or at once when the exact
-- steps asked for end at this time (the engine applies the build after them); after 3 s it goes anyway (logged). The game is
-- held where it is meanwhile (nativeHoldAt). MPFEVER_SENDSTILL=0: as before.
G.sendStill = os.getenv("MPFEVER_SENDSTILL") ~= "0"
G.sendStillWait = function(a, now)
	if not G.sendStill then return false end
	if G.simStill() or (G.stepTarget ~= nil and G.stepTarget == now) or G.nstopWillStand(a.at) then a.stillWait = nil; return false end
	a.stillWait = a.stillWait or G.frames
	if G.frames - a.stillWait > 180 then
		log("NATIVE REPLAY " .. tostring(a.uid) .. ": the engine not proven still in 3 s, sent anyway (t=" .. tostring(now) .. ") [frame " .. G.frames .. "]")
		a.stillWait = nil
		return false
	end
	return true
end

-- Builds of several players stamped with the same step: every game applies them in one order, by player (the name), whatever
-- order they arrive in. A game applied its own build at once and the other's when it came, the other game the other way round:
-- two streets of one junction upgraded at once got other ids on each game and the towns went apart (the restale scenario,
-- 2026-10-26). A build at time t waits here while a build of a player ranked before its own is announced for t and not applied
-- yet (its announcement holds every game at t; a build cancelled or never sent stops holding as before). MPFEVER_SAMESTEP=0: as
-- before.
G.sameStepWait = function(at, origin)
	if os.getenv("MPFEVER_SAMESTEP") == "0" then return false end
	-- (in a pause every build has the pause's time: the host's turns give their order, see G.pt)
	if G.session.pauseAt ~= nil and at >= G.session.pauseAt then return false end
	for _, w in ipairs(G.natWait) do
		if w.at == at and w.origin ~= origin and tostring(w.origin) < tostring(origin) then return true end
	end
	return false
end

-- (0.8.6, #272) A terrain edit and a build at the same step, in one order on every game. yoyo's held build and Bence's terrain
-- edit were both at t=19676400: yoyo's game applied its build, then the edit; Bence's game, standing at t for that build (Bence led
-- with the terrain tool), had the edit first. The games took other free ids from there and drifted apart 20 minutes later.
--   - the usual order: the builds announced for a step first, then the terrain edits of that step. A terrain edit waits here while
--     a build announced for its step is not applied yet (another player's, not sent to the engine yet or in its hands, or this
--     game's own held build, not released yet);
--   - an edit its builder made while builds of that step were still to come there ("early", the builder standing at the step of
--     another's build, as Bence): it comes before them, as on its builder's game. It is applied at once here, and those builds
--     (this game's own held one too) wait for it. One already applied here when the edit comes: the games differ, said in the log
--     ("TERRAIN ORDER"), where the drift diagnostic will find it.
-- MPFEVER_TERRAINORDER=0: as before (the terrain edits as they come)
G.terrainOrderOn = function() return os.getenv("MPFEVER_TERRAINORDER") ~= "0" end
-- the builds announced for step t and not applied here yet: { origin = true }
G.buildsPendingAt = function(t)
	local p = {}
	for _, w in ipairs(G.natWait or {}) do if w.at == t then p[tostring(w.origin)] = true end end
	for _, r in ipairs(G.natRelease or {}) do if r.at == t then p[tostring(G.me)] = true end end
	return p
end
-- (the builder of a terrain edit, as it ships it) the players whose builds of that step are still to come here
G.terrainEarlyOf = function(t)
	if not G.terrainOrderOn() then return nil end
	local list = {}
	for o in pairs(G.buildsPendingAt(t)) do list[#list + 1] = o end
	table.sort(list)
	return #list > 0 and list or nil
end
-- whether a terrain edit due now waits for the builds of its step
G.terrainWaitsBuilds = function(a)
	if not G.terrainOrderOn() or type(a.at) ~= "number" then return false end
	-- (a real pause of the session keeps its turns; an edit marked "paused" only because its game stood at a held build's step,
	-- as Bence's at t=19676400, is the case at hand: the simulation counts that stand as a pause, see runPausedActions)
	if G.session.pauseAt ~= nil and a.at >= G.session.pauseAt then return false end
	if type(a.early) == "table" and #a.early > 0 then
		if not a.earlyChecked then
			a.earlyChecked = true
			local pend = G.buildsPendingAt(a.at)
			for _, o in ipairs(a.early) do
				if not pend[tostring(o)] then
					log("TERRAIN ORDER " .. tostring(a.uid) .. ": made on its builder's game before the build of " .. tostring(o) .. " at t=" .. a.at
						.. ", which this game applied before it: the games differ [frame " .. G.frames .. "]")
					G.terrainOrderMiss = (G.terrainOrderMiss or 0) + 1
				end
			end
		end
		return false
	end
	local busy = next(G.buildsPendingAt(a.at)) ~= nil
		or (G.replayAt == a.at and ((G.replayOut or 0) > 0 or G.frames < (G.replayQuiet or 0)))
	if not busy then a.orderWait = nil; return false end
	a.orderWait = a.orderWait or G.frames
	if G.frames - a.orderWait > 900 then
		if not a.orderGaveUp then a.orderGaveUp = true; log("TERRAIN ORDER " .. tostring(a.uid) .. ": the builds of t=" .. a.at .. " not applied in 15 s: the edit goes [frame " .. G.frames .. "]") end
		return false
	end
	if not a.orderLogged then a.orderLogged = true; log("terrain edit " .. tostring(a.uid) .. " for t=" .. a.at .. " waits: the builds announced for that step come first [frame " .. G.frames .. "]") end
	return true
end
-- whether a build of `origin` at step t waits for an early terrain edit of that step (queued here, not applied yet)
G.terrainEarlyFirst = function(t, origin)
	if not G.terrainOrderOn() then return false end
	local function names(q)
		if q and q.fn == "terrainEdit" and q.at == t and type(q.early) == "table" then
			for _, o in ipairs(q.early) do if tostring(o) == tostring(origin) then return true end end
		end
		return false
	end
	for _, q in ipairs(G.nativeQueue or {}) do if names(q) then return true end end
	return G.terrainBusy ~= nil and names(G.terrainBusy.a)
end

-- (0.7.13, #161 #166: two players' held builds announced for the same step. This game's, ranked second, waited for the other's
-- announcement (G.sameStepWait), which nativeArrived drops as soon as that replay's first command is sent: the own build was
-- released on the next frame. A stop or a signal replayed by the engine's conversion is two commands (a dry run, then the build,
-- see G.replayNativeStop), and the own build landed between them: the simulation took it for the replay. It was never shipped
-- ("produced nothing"), its town statistics were counted into the other player's ("TOWN STATS DIFFER", 2 proposals, a
-- resynchronisation), and the player's next build named entities only its game had ("unresolved references"): YkeWoudstra#11:62
-- on yoyo's game, 2026-11-08 19:59:33Z; Bence#11:160 on YkeWoudstra's.) Now this game's held build is not released while a replay
-- is in the engine's hands: its command sent and not answered, the few frames after its answer (room for its next command, longer
-- for a count of the stops, see G.eoCheckHold, and past the frame a construction replayed in two steps sends its second one, see
-- replayTwoStep), or the stops placed again after a street (G.stopsAfterBusy). It goes once the replay is applied, at the same
-- step (the game stands there meanwhile, see nativeHoldAt). The builds released at once (BUILDLEAD) are unchanged. Those of a
-- pause keep their own branch in runNativeRelease (in their turn); it waited for the command and the frames after its answer, not
-- for the stops placed again after a street, and now waits for them too. MPFEVER_OWNAFTERREPLAY=0: as before (released, and said
-- once: "OWN BUILD ... released while a replay is in the engine's hands"; a paused build not held by the stops placed again, the
-- frames after a two-step street part not lengthened).
-- (0.9.3, #447) A replay's command not answered yet: the next builds and paused actions wait for its answer while the engine
-- does not run (nativeHoldAt let the game go after 600 frames without an answer and set G.replayOut to 0, so the queue went on
-- after 10 s instead of the 20 s meant). yoyo's game, 2026-11-19 22:19:42: YkeWoudstra#6:1, a paused track with two signals, sent
-- its dry run as the game was saving (« The COOP game.sav », 11.2 s; tickCount did not move meanwhile); the hold went at
-- 22:19:50, YkeWoudstra#6:2 came, named the new tracks of #6:1 that were not built yet here and was SKIPPED ("unresolved"), then
-- #6:1 was built: edges 13519 here and 13522 on YkeWoudstra's game, a 5-minute resynchronisation.
-- Now the wait counts the engine's handshakes since the command: the new copies of GameTime the interface takes over (its
-- tickCount changes once per handshake, see G.simTick; read every frame while a command is out, G.replayPendSample). A game that
-- saves makes none, and neither the game's hold (nativeHoldAt) nor the queue's wait runs out then. Given up after
-- REPLAY_PEND_SHAKES handshakes (an engine that runs and does not answer: by the 600 frames of the hold it made far more, so
-- nothing changes there), after REPLAY_PEND_FRAMES frames in any case, after 600 frames as before when tickCount cannot be read.
-- MPFEVER_REPLAYORDER=0: as before (the hold released after 600 frames whatever the engine does, and the queue going once
-- G.replayOut is 0).
G.REPLAY_PEND_SHAKES = 25      -- about 5 s of an engine that runs (a handshake every 200 ms)
G.REPLAY_PEND_FRAMES = 3600    -- 60 s
G.replayPend = { n = 0 }
G.replayOrderOn = function() return os.getenv("MPFEVER_REPLAYORDER") ~= "0" end
-- (every frame while a command is out, see guiUpdateBody; asked again in the same frame it counts nothing more)
G.replayPendSample = function()
	local P = G.replayPend
	local tick = G.simTick and G.simTick() or nil
	if tick == nil then return end
	if P.tick == nil then P.tick = tick elseif tick ~= P.tick then P.tick, P.shakes = tick, (P.shakes or 0) + 1 end
end
-- a replay's command handed to the engine (replaySend), and its answer
G.replayPendSent = function()
	local P = G.replayPend
	P.n, P.since, P.tick, P.shakes, P.holdTold, P.waited = P.n + 1, G.frames, G.simTick and G.simTick() or nil, 0, nil, nil
end
G.replayPendAnswered = function()
	local P = G.replayPend
	P.n = math.max(0, P.n - 1)
	if P.n == 0 and P.waited then
		log("replay order: the answer came " .. (G.frames - (P.since or G.frames)) .. " frames after its command (" .. (P.shakes or 0)
			.. " handshake(s) of the engine since): the next builds go on [frame " .. G.frames .. "]")
		P.waited = nil
		-- (the few frames after the answer count as after any answer: the queue's 20 s are counted from it)
		G.replaySince = G.frames
	end
end
G.replayPendingBusy = function()
	local P = G.replayPend
	if P.n <= 0 or not G.replayOrderOn() then return false end
	G.replayPendSample()
	local age = G.frames - (P.since or G.frames)
	if age >= (P.tick == nil and 600 or G.REPLAY_PEND_FRAMES) or (P.shakes or 0) >= G.REPLAY_PEND_SHAKES then
		if age > 600 then
			log("replay order: no answer " .. age .. " frames and " .. (P.shakes or 0) .. " handshake(s) of the engine after a replay's command: the next builds go on (desync risk) [frame " .. G.frames .. "]")
		end
		P.n, P.waited = 0, nil
		return false
	end
	if age > 600 and not P.waited then
		P.waited = true
		log("replay order: a replay's command still unanswered after " .. age .. " frames (" .. (P.shakes or 0) .. " handshake(s) of the engine since, a save makes none): the next builds and paused actions wait for it [frame " .. G.frames .. "]")
	end
	return true
end
-- the queue of the other players' builds: busy while a replay is in the engine's hands (as before: its command sent, the few frames
-- after its answer, the stops placed again after a street; 20 s at most) or its command still unanswered (above)
G.replayQueueBusy = function()
	return (((G.replayOut or 0) > 0 or G.frames < (G.replayQuiet or 0)) and G.frames - (G.replaySince or 0) < 1200) or G.stopsAfterBusy ~= nil
		or G.replayPendingBusy()
end

G.ownWaitsReplay = function(r)
	local busy = (G.replayOut or 0) > 0 or G.frames < (G.replayQuiet or 0) or G.stopsAfterBusy ~= nil or (G.replayPendingBusy ~= nil and G.replayPendingBusy())
	if not busy then return false end
	if os.getenv("MPFEVER_OWNAFTERREPLAY") == "0" then
		if not r.ownRaceLogged then
			r.ownRaceLogged = true
			log("OWN BUILD " .. tostring(r.id) .. " released while a replay is in the engine's hands (t=" .. tostring(G.replayAt) .. "): it may be taken for that replay [frame " .. G.frames .. "]")
		end
		return false
	end
	if not r.replayWaitLogged then
		r.replayWaitLogged = true
		log("native build " .. tostring(r.id) .. " for t=" .. tostring(r.at) .. " waits: a replay is in the engine's hands (t=" .. tostring(G.replayAt) .. ") [frame " .. G.frames .. "]")
	end
	return true
end

local function runNativeReplays()
	pumpTerrain()
	pumpCompanies()
	if #G.nativeQueue == 0 then return end
	local now = gameTime()
	table.sort(G.nativeQueue, before)
	local keep = {}
	-- a native replay still in the engine's hands (its commands answer in callbacks, a form or a step after the other): the
	-- next build waits for it, as it may refer to what it makes (four quick edits of one station: the second was translated
	-- before the first was built, issue #19). Not forever: an engine that never answers lets the queue go after 20 s.
	-- (0.9.3, #447: also while its command is still unanswered, see G.replayQueueBusy)
	local function replayBusy() return G.replayQueueBusy() end
	for _, a in ipairs(G.nativeQueue) do
		-- (a paused build: in its turn, see G.pt)
		local seq = a.paused and (a.pseq or (a.natId ~= nil and G.pt.of[G.ptKey(a.origin, a.natId)])) or nil
		-- (a player's announcement in a pause: its turn from the host, see G.joinTurn)
		local jt = G.joinTurn(a)
		if jt then seq = jt end
		-- (a construction edited from a window in a pause: its turn among the paused actions, see G.actTurn)
		-- ((0.8.17, the review of the night) "a.uiEdit and G.actTurn(a) or nil" turned the "wait" (false) into nil: the edit went at
		-- once instead of in its turn. MPFEVER_UIEDITTURN=0: as before)
		local et = nil
		if a.uiEdit then et = G.actTurn(a); if et == false and os.getenv("MPFEVER_UIEDITTURN") == "0" then et = nil end end
		if et then seq = et end
		-- (a native build of the engine's own kind may go as the simulation is about to stand at its time, see G.nstopWillStand)
		local due = a.at <= now or (a.native and not G.reallyPaused(a, seq) and a.fn ~= "terrainEdit" and a.fn ~= "mpfCoJoin" and a.fn ~= "assetBuild" and G.nstopWillStand(a.at))
		if due and ((a.fn == "terrainEdit" and G.terrainBusy) or (a.fn == "mpfCoJoin" and (G.coBusy or jt == false or G.frames - (a.recvFrame or 0) < K.JOIN_GATHER))
			or (a.fn ~= "terrainEdit" and a.fn ~= "mpfCoJoin" and replayBusy()) or et == false
			-- (0.8.6, #272: a terrain edit and the builds of its step in one order, see G.terrainWaitsBuilds)
			or (a.fn == "terrainEdit" and not seq and G.terrainWaitsBuilds and G.terrainWaitsBuilds(a))
			or (a.native and a.fn ~= "terrainEdit" and not seq and G.terrainEarlyFirst and G.terrainEarlyFirst(a.at, a.origin))) then
			keep[#keep + 1] = a      -- the previous one is still being handed to the engine (or its turn has not been given yet)
		elseif due and seq and not G.ptMayGo(seq) then
			keep[#keep + 1] = a      -- a paused build whose turn has not come here yet
		elseif due and not seq and a.native and G.sameStepWait(a.at, a.origin) then
			keep[#keep + 1] = a      -- a build of a player ranked before this one, at this same step, comes first
		elseif due and a.fn ~= "mpfCoJoin" and G.sendStillWait(a, now) then
			keep[#keep + 1] = a      -- the engine may still be making a step (see G.sendStillWait)
		elseif due and a.pre and G.preUsable and not G.preUsable(a) then
			-- (0.7.3, shipped at the click: changed here since its builder's click, this game waits for its capture, see G.preship)
		elseif due and G.brokenWait(a) then
			keep[#keep + 1] = a      -- (0.8.17) the launcher's word on this game's refusal first, see G.brokenWait
		elseif due then
			G.replayAt = a.at
			-- (0.8, MPFEVER_NOWAIT: once its build is handed to the engine, the game does not wait for the answer, see G.gateHolds;
			-- not a terrain edit, an asset or a company join, which have their own holds, nor a paused build)
			local nw = G.gateOn() and a.native and not G.reallyPaused(a, seq) and not seq and a.fn ~= "terrainEdit" and a.fn ~= "assetBuild" and a.fn ~= "mpfCoJoin"
			G.gateCur = nw and { at = a.at, uid = a.uid, frame = G.frames } or nil
			if nw then G.gateStats.replays = G.gateStats.replays + 1 end
			if G.standLogOn then log("GATE " .. tostring(a.uid) .. ": " .. tostring(nw) .. " (on " .. tostring(G.gateOn()) .. ", native " .. tostring(a.native) .. ", paused " .. tostring(a.paused) .. ", seq " .. tostring(seq) .. ", fn " .. tostring(a.fn) .. ")") end
			if a.at > now then log("NATIVE REPLAY " .. tostring(a.uid) .. ": sent as the simulation comes to t=" .. a.at .. " (this interface at " .. now .. ") [frame " .. G.frames .. "]") end
			if seq then G.ptDone(seq); log("NATIVE REPLAY " .. tostring(a.uid) .. ": paused build, turn " .. seq) end
			-- (0.8.17, #405: a build with a turn applied as an ordinary one, see G.ptStray)
			if not seq and a.natId ~= nil and a.fn ~= "mpfCoJoin" then pcall(G.ptStray, a.origin, a.natId) end
			-- (0.7.13, #168, a measure: its player's earlier actions still waiting for their step, see G.pullBuildLog)
			if seq then pcall(G.pullBuildLog, a, a.origin, a.uid, seq) end
			if a.at < now then
				log("LATE native build " .. tostring(a.uid) .. " for t=" .. a.at .. " applied at " .. now .. " (" .. ((now - a.at) / STEP) .. " step(s) late)")
				G.aheadLocked = true
			end
			nativeArrived(a)
			-- (0.7.3: built here from its copy shipped at the click, see G.prePost and G.preCancelled)
			if a.pre then G.preUsed[tostring(a.uid)] = { sig = a.preSig, t = os.clock(), origin = a.origin, at = a.at } end
			-- (0.6: to the game options' modules that keep a copy of the players' builds, before the replay translates its references,
			-- see G.featNativeAct; nothing while no option is on)
			if G.featOn then pcall(G.featNativeAct, a) end
			local okr, errr
			local skip = G.brokenSkip(a) or G.lateSkip(a, now) or G.ownerSkip(a)
			if skip then okr = true
			elseif a.fn == "terrainEdit" then okr, errr = pcall(withActor, PL(a), replayTerrain, a)
			elseif a.fn == "assetBuild" then okr, errr = pcall(withActor, PL(a), replayAssets, a)
			elseif a.fn == "mpfCoJoin" then
				G.coBusy = { a = a, phase = "apply", frame = G.frames }; okr = true
				-- (test: MPFEVER_JOINGAPTEST=1 waits half a second here, the simulation running meanwhile if nothing holds it: see
				-- G.joinHoldDue)
				if os.getenv("MPFEVER_JOINGAPTEST") == "1" then local t0 = os.clock(); while os.clock() - t0 < 0.5 do end end
			elseif select(2, pcall(G.alreadyBuilt, a)) == true then
				log("NATIVE REPLAY " .. tostring(a.uid) .. ": its construction(s) already stand here (in the loaded savegame): not built again")
				okr = true
			else
				if type(a.cost) == "number" then toSim("replay_cost", { uid = a.uid, cost = a.cost, co = a.co, kind = G.costKind(a) })
				-- (0.7.3, a copy shipped at the click: its builder's cost comes with its confirmation, see H.pre_done and REFUND.book)
				elseif a.pre then toSim("replay_cost", { uid = a.uid, co = a.co, kind = G.costKind(a), late = true, at = a.at }) end
				-- (its builder's town statistics, compared with this replay's: see SIM.townStats; MPFEVER_ALIGNCHECK=0: off. The mark of
				-- the announcement, a.tsTok, goes with every "replaying" event of this replay; none without one)
				a.tsTok = nil
				if type(a.ts) == "table" and os.getenv("MPFEVER_ALIGNCHECK") ~= "0" then
					local okT, errT = pcall(G.townExpect, a)
					if not okT then log("town stats of " .. tostring(a.uid) .. " not announced: " .. tostring(errT)) end
				end
				G.refund = a.refund
				-- (diagnostic: how this game stands when the replay goes to the engine; two replays of 2026-10-25 were sent at their
				-- time and built two steps later, with no "LATE" here)
				pcall(function()
					log("REPLAY SEND " .. tostring(a.uid) .. " at=" .. tostring(a.at) .. " now=" .. tostring(now) .. " speed=" .. tostring(gameSpeed())
						.. " still=" .. tostring(G.simStill()) .. " hold=" .. tostring(G.holdAt) .. " stepTarget=" .. tostring(G.stepTarget)
						.. " wantSteps=" .. tostring(G.wantSteps) .. " barrier=" .. tostring(G.lastBarrier) .. " replayOut=" .. tostring(G.replayOut)
						.. " [frame " .. G.frames .. "]")
				end)
				pcall(G.lagStart, a)
				okr, errr = pcall(withActor, PL(a), replayNative, a, 1)
				G.refund = nil
			end
			-- (what this game built, at the step it has on its builder's game, see G.lateSkip: a late one keeps its place among the
			-- builds of the same step and after, as harry:110 and 111 of issue #96, both of one step)
			if not skip then G.builtAt = math.max(G.builtAt or -1, a.at) end
			if not okr then
				log("NATIVE REPLAY " .. tostring(a.uid) .. " failed: " .. tostring(errr))
				-- (the engine threw: this game did not build what the others did, issue #49)
				replayFailed(a, "error: " .. shortErr(errr))
			end
		else
			keep[#keep + 1] = a
		end
	end
	G.nativeQueue = keep
end

H.hash = function(from, p)
	-- (0.7.7: world, the launcher asks every game for the dump's world part at this check, see SDUMP.forceWorld)
	local w = p.world == true or nil
	if p.paused then
		G.pendingPaused[#G.pendingPaused + 1] = { kind = "hash", n = p.n, at = p.at, origin = "", oseq = -1, world = w }
	else
		toSim("queue", { kind = "hash", n = p.n, at = p.at, origin = "", oseq = -1, world = w })
	end
end

-- host authority: the host's values at checkpoint n (only the other games correct themselves)
H.auth = function(from, p)
	if C.ROLE == "host" or type(p.n) ~= "number" then return end
	local own = G.authOwn and G.authOwn[p.n]
	-- (a checkpoint of a pause the host took at another turn than this game: its money is another moment's, a correction from it
	-- was undone at the next checkpoint, and the money kept moving in a long paused building session. MPFEVER_TURNCHECK=0: as before)
	if own and type(p.ptd) == "number" and type(own.ptd) == "number" and p.ptd ~= own.ptd and os.getenv("MPFEVER_TURNCHECK") ~= "0" then
		if (G.authTurnLogged or 0) < 20 then
			G.authTurnLogged = (G.authTurnLogged or 0) + 1
			log("host authority: checkpoint " .. p.n .. " taken at turn " .. tostring(p.ptd) .. " on the host, " .. tostring(own.ptd) .. " here: no correction")
		end
		return
	end
	if own then
		-- checkpoint taken while paused, here in the GUI half
		local ok, err = pcall(correctMoney, own, p, p.n, O.sendCommand, G.co)
		if not ok then log("money correction failed: " .. tostring(err)) end
	else
		-- (0.7.11, #147) a paused checkpoint of the host before this game took it: kept, applied when it takes it (see the paused
		-- checkpoints). MPFEVER_AUTHEARLY=0: as before
		if type(p.ptd) == "number" and from ~= "early" and os.getenv("MPFEVER_AUTHEARLY") ~= "0" then
			G.authEarly = G.authEarly or {}
			G.authEarly[p.n] = p
		end
		toSim("auth", p)
	end
end

-- ---------------------------------------------------------------- resynchronisation by the host's savegame
-- resync_save (host): save the paused game; resync_load (others): load the host's savegame received by the launcher.
-- Handled here when the application functions are reachable from this state, otherwise by the UI hook (which waits
-- for a claim in resync_claims.txt before acting, so that only one of them does it).
local function claimResync(kind, id)
	if type(app) ~= "table" or not app.saveGame then return false end
	local f = C.IO.open(C.DIR .. BS .. "resync_claims.txt", "rb")
	local claims = f and (f:read("*a") or "") or ""
	if f then f:close() end
	local key = kind .. " " .. tostring(id) .. NL
	if claims:find(key, 1, true) then return false end
	C.appendFile(C.DIR .. BS .. "resync_claims.txt", key)
	return true
end

-- (0.8.17, #390: Kasper's host saved the session's autosave, its engine took 12 to 16 s and answered nothing meanwhile; Eier's
-- paused line and warehouse were applied on his game at once and handed to the host's engine, which applied them after the save.
-- The bridge's waits of 600 frames (the paused actions' answer, a native replay's answer) ran out in the middle of the save, and
-- the host's paused check was taken before its engine had applied them: "lines" 141/140, then "townBuildings" and money apart,
-- and the host's money correction moved Eier's money by 1 185 061 and back.) While the host's save runs (G.saveBusy, at most
-- 60 s), those waits do not run out, they start again once it is over; and a paused check waits for a native replay still in
-- the engine's hands. MPFEVER_SAVEBUSY=0: as before
G.saveBusyOn = function() return os.getenv("MPFEVER_SAVEBUSY") ~= "0" end
G.saveOver = function()
	if not G.saveBusy then return end
	log("resynchronisation: the save took " .. (G.frames - G.saveBusy.frame) .. " frames; the waits for the engine start again")
	G.saveBusy = nil
	G.saveRefresh()
end
-- the waits for the engine's answers start again now (during the save, and once it is over)
G.saveRefresh = function()
	if (G.replayOut or 0) > 0 then G.replaySince = G.frames end
	if G.pausedCreating then G.pausedCreating.frame = G.frames end
	if G.pausedOut then for uid in pairs(G.pausedOut) do G.pausedOut[uid] = G.frames end end
end
G.saveBusyNow = function()
	local b = G.saveBusy
	if not b then return false end
	if os.clock() - (b.clock or 0) > 60 then
		log("resynchronisation: no word of the save for 60 s: the waits for the engine run again")
		G.saveBusy = nil
		return false
	end
	G.saveRefresh()
	return true
end
H.resync_save = function(from, p)
	if not claimResync("resync_save", p.id) then return end
	-- Not while another player's build is being replayed here: a session of the friends saved in the very frame a replay was
	-- applied, and both games stopped on an engine assertion 40 steps after loading that save. The save waits until the replays
	-- due now are handed to the engine and answered (at most 10 s). MPFEVER_SAVEQUIET=0: at once, as before.
	local start = G.frames
	local function busy()
		if os.getenv("MPFEVER_SAVEQUIET") == "0" then return false end
		if (G.replayOut or 0) > 0 or G.frames < (G.replayQuiet or 0) or G.terrainBusy then return true end
		-- (0.7.13, #168: nor while a paused action's player's earlier actions are applied before it, see G.pullHold)
		if G.pull then return true end
		local now = gameTime()
		for _, a in ipairs(G.nativeQueue or {}) do if a.at <= now then return true end end
		return false
	end
	local function save()
		if busy() and G.frames - start < 600 then G.waits[#G.waits + 1] = { at = G.frames + 3, fn = save }; return end
		if G.frames > start then log("resynchronisation: the save waited " .. (G.frames - start) .. " frames for the replays under way" .. (busy() and " (still busy: saved anyway)" or "")) end
		log("resynchronisation: saving the game as '" .. tostring(p.name) .. "' at t=" .. tostring(gameTime()))
		-- (0.8.17, #390, see G.saveBusyOn)
		if G.saveBusyOn() then G.saveBusy = { frame = G.frames, clock = os.clock() } end
		local ok, err = pcall(app.saveGame, p.name, function()
			log("resynchronisation: game saved")
			pcall(G.saveOver)
			send("save_done", { id = p.id, name = p.name, ok = true, t = gameTime() })
		end, false, true)
		if not ok then
			pcall(G.saveOver)
			log("resynchronisation: save failed: " .. tostring(err))
			send("save_done", { id = p.id, name = p.name, ok = false, err = tostring(err) })
		end
	end
	save()
end

-- autotest "toshared": back to the game's main menu (the pause menu's "Return to Main Menu"), where mpfever_auto.lua loads the
-- test's savegame again in this same run of the game (auto_reload.txt)
-- ((0.7.13, #171) autotest "tomenustale", p.stale: "s<seq>", and mpfever_auto.lua says this game's last player lines of the
-- native module's control file again there, unread, as a client cut from its host left them; see its staleCtl)
H.tomenu = function(from, p)
	if os.getenv("MPFEVER_SAVE") == nil then return end
	-- ((0.7.13, test only) once per order: a session whose company mode is kept ("tomenustale") reads its messages again after
	-- the load, and the order sent the game back to the main menu every 14 s, the night's test of 2026-11-09)
	local seen, LF = "", string.char(10)
	pcall(function() local f = C.IO.open(C.DIR .. BS .. "auto_tomenu_seen.txt", "rb"); if f then seen = f:read("*a") or ""; f:close() end end)
	local mark = tostring(from) .. "#" .. tostring(p.seq or 1) .. (p.stale and "s" or "")
	if (LF .. seen .. LF):find(LF .. mark .. LF, 1, true) then log("AUTOTEST tomenu " .. mark .. ": done already (read again after the load)"); return end
	C.appendFile(C.DIR .. BS .. "auto_tomenu_seen.txt", mark .. LF)
	C.appendFile(C.DIR .. BS .. "auto_reload.txt", (p.stale and "s" or "") .. tostring(p.seq or 1))
	log("AUTOTEST tomenu: back to the main menu, the test savegame loaded again from there" .. (p.stale and " (this game's last control lines said again there, unread)" or ""))
	G.waits[#G.waits + 1] = { at = G.frames + 10, fn = function()
		local ok, err = pcall(app.stopGame)
		if not ok then log("AUTOTEST tomenu: " .. tostring(err)) end
	end }
end

H.resync_load = function(from, p)
	if not claimResync("resync_load", p.id) then return end
	local ns = app.SaveGameNamespace.getSavegame()
	local id = nil
	for _, s in ipairs(app.findAllSavegames(ns) or {}) do
		if s.saveName == p.name then
			id = api.type.SavegameId.new()
			id.path = s.path
			id.saveGameName = s.saveName
			id.saveGameNamespace = ns
		end
	end
	if not id then log("resynchronisation: savegame '" .. tostring(p.name) .. "' not found"); return end
	C.appendFile(C.DIR .. BS .. "resync_pending.txt", "1")
	log("resynchronisation: loading the host's game '" .. tostring(p.name) .. "'")
	-- the companies' entity ids of the game unloaded now mean nothing in the one loaded: the native module forgets them until
	-- this game says them again. Kept, the interface read the player of the old id at once, a group of trees in the host's
	-- game (the companies had other ids here), and the engine stopped the game. The native module reads its control file when a
	-- command is added: the event below makes it read it now. MPFEVER_LOADKEEPCO=1: as before
	if os.getenv("MPFEVER_LOADKEEPCO") ~= "1" then
		K.coCtlSeq = (K.coCtlSeq or 0) + 1
		local okT, tm = pcall(os.time)
		local tok = ((okT and tm or 0) % 1000000) * 100 + K.coCtlSeq % 100
		nativeCtl("setlocal 0 " .. tok)
		nativeCtl("setothers " .. tok)
		pcall(toSim, "native_ctl", {})
	end
	-- (with this player's personal mods: see C.loadWithPlan)
	C.loadWithPlan(id, log, function(fn) G.waits[#G.waits + 1] = { at = G.frames + 1, fn = fn } end)
end

-- Census (diagnostic, MPFEVER_CENSUS set): every component of every entity, written as text (census_<tag>.txt in the
-- session folder): "TYPE <tab> entity <tab> hash <tab> text". Two games' files compared entity by entity show every value
-- that differs between them (tools/census_diff.py).
local CENSUS_TYPES = { "AIRCRAFT", "ANIMAL", "ASSET_GROUP", "BASE_EDGE", "BASE_EDGE_STREET", "BASE_NODE", "BASE_PARALLEL_STRIP",
	"CUSTOM_STATE", "EMISSION_EMITTER", "FIELD", "GAME_TIME", "GAME_SPEED", "NAME", "LINE", "LOG_BOOK",
	"MOVE_PATH", "MOVE_PATH_AIRCRAFT", "STATION", "STATION_GROUP", "SIM_PERSON", "SIM_PERSON_AT_TERMINAL",
	"SIM_PERSON_AT_VEHICLE", "SIM_CARGO", "SIM_ENTITY_AT_BUILDING", "SIM_ENTITY_AT_VEHICLE", "SIM_ENTITY_AT_TERMINAL",
	"SIM_ENTITY_IDLE", "SIM_ENTITY_MOVING", "SIGNAL_LIST", "TOWN", "INDUSTRY", "STOCK_LIST", "TOWN_BUILDING", "TRANSPORT_VEHICLE",
	"TRAIN", "CARRIAGE", "CARRIAGE_LIST", "VEHICLE_DEPOT", "COLOR", "CONSTRUCTION", "SUBCONSTRUCTION",
	"PERSON_CAPACITY", "PLAYER_OWNED", "ACCOUNT", "GAME_SCRIPT", "WAREHOUSE", "TRANSPORT_NETWORK", "MAINTENANCE_COST",
	"RAILROAD_CROSSING", "PLAYER", "WORLD", "BRIDGE", "BASE_NODE_CONFIG", "LAND_VEHICLE", "BASE_NODE_TRAFFIC_LIGHT", "EDGE_OBJECT",
	"EMISSION_GRID", "SHIP", "TICK_EPOCH" }
-- (TICK_EPOCH: the step each street and track segment was added at, which the towns' parcels compare; not in the API's
-- documentation, read when the game has it)
-- (left out: what only the renderer uses - MODEL_INSTANCE_LIST, MODEL_PERSON, BOUNDING_VOLUME - and the terrain, compared by
-- its own signature)

local function census(tag)
	local c0 = os.clock()
	local f = C.IO.open(C.DIR .. BS .. "census_" .. tostring(tag) .. ".txt", "wb")
	if not f then return end
	local total, only = 0, os.getenv("MPFEVER_CENSUS")
	-- the entities to look at: those the engine lists per component (not every type can be listed), the street graph,
	-- the lines, the edges' objects, the players and the world
	local found, universe, useen = {}, {}, {}
	local function add(e) if type(e) == "number" and e >= 0 and not useen[e] then useen[e] = true; universe[#universe + 1] = e end end
	for _, name in ipairs(CENSUS_TYPES) do
		local list = {}
		pcall(function() api.engine.forEachEntityWithComponent(function(e) list[#list + 1] = e end, api.type.ComponentType[name]) end)
		found[name] = list
		-- (the trees and the emitters - over 100 000 - hold nothing else)
		if name ~= "ASSET_GROUP" and name ~= "EMISSION_EMITTER" then for _, e in ipairs(list) do add(e) end end
	end
	-- the entity groups a type can be on (asking an entity for a component it has not is slow: only plausible ones are asked)
	local G_ = { edges = R.allEdges(), nodes = R.allNodes(), lines = R.entitiesWith("LINE"), objs = {}, players = {}, world = {},
		vehicles = found.TRANSPORT_VEHICLE or {}, persons = found.SIM_PERSON or {}, cons = {} }
	for _, e in ipairs(G_.edges) do
		add(e)
		pcall(function()
			local be = api.engine.getComponent(e, api.type.ComponentType.BASE_EDGE)
			for _, o in ipairs(be and be.objects or {}) do add(o[1]); G_.objs[#G_.objs + 1] = o[1] end
		end)
	end
	for _, n in ipairs(G_.nodes) do add(n) end
	for _, l in ipairs(G_.lines) do add(l) end
	pcall(function() local w = api.engine.util.getWorld(); add(w); G_.world[1] = w end)
	local pseen = {}
	local function addPlayer(p) if type(p) == "number" and p >= 0 and not pseen[p] then pseen[p] = true; add(p); G_.players[#G_.players + 1] = p end end
	pcall(function() addPlayer(api.engine.util.getPlayer()) end)
	for _, e in ipairs(found.PLAYER_OWNED or {}) do pcall(function() addPlayer(api.engine.getComponent(e, api.type.ComponentType.PLAYER_OWNED).player) end) end
	for _, k in ipairs({ "CONSTRUCTION", "TOWN_BUILDING", "INDUSTRY", "STATION", "STATION_GROUP", "VEHICLE_DEPOT", "TOWN" }) do
		for _, e in ipairs(found[k] or {}) do G_.cons[#G_.cons + 1] = e end
	end
	table.sort(universe)
	-- (MPFEVER_CENSUS=IDS: only which entities each listable type has, fast: two games' entity sets compared)
	if only == "IDS" then
		for _, name in ipairs(CENSUS_TYPES) do
			local list = found[name] or {}
			table.sort(list)
			for _, e in ipairs(list) do f:write(name, "\t", tostring(e), "\t0\t-\n") end
		end
		f:close()
		log(string.format("census %s: entity ids of %d entities in %.1f s", tostring(tag), #universe, os.clock() - c0))
		return
	end
	local WHERE = {
		BASE_EDGE = { "edges" }, BASE_EDGE_STREET = { "edges" }, BRIDGE = { "edges" }, BASE_PARALLEL_STRIP = { "edges" }, SIGNAL_LIST = { "edges" },
		TICK_EPOCH = { "edges" }, BASE_NODE = { "nodes" }, BASE_NODE_CONFIG = { "nodes" }, BASE_NODE_TRAFFIC_LIGHT = { "nodes" }, RAILROAD_CROSSING = { "nodes" },
		TRANSPORT_NETWORK = { "edges", "nodes", "cons", "objs" }, LINE = { "lines" }, EDGE_OBJECT = { "objs" },
		NAME = { "lines", "vehicles", "cons", "players", "persons", "objs" }, COLOR = { "lines", "vehicles", "cons", "players" },
		LOG_BOOK = { "lines", "vehicles", "cons", "players", "persons" }, MOVE_PATH = { "vehicles", "persons" }, LAND_VEHICLE = { "vehicles", "persons" },
		MOVE_PATH_AIRCRAFT = { "vehicles" }, AIRCRAFT = { "vehicles" }, SHIP = { "vehicles" }, TRAIN = { "vehicles" }, CARRIAGE_LIST = { "vehicles" },
		SIM_PERSON_AT_TERMINAL = { "persons" }, SIM_PERSON_AT_VEHICLE = { "persons" }, SIM_ENTITY_AT_BUILDING = { "persons" },
		SIM_ENTITY_AT_VEHICLE = { "persons" }, SIM_ENTITY_AT_TERMINAL = { "persons" }, SIM_ENTITY_IDLE = { "persons" }, SIM_ENTITY_MOVING = { "persons" },
		SIM_CARGO = { "persons" }, STOCK_LIST = { "cons" }, PERSON_CAPACITY = { "cons" }, SUBCONSTRUCTION = { "cons" }, CUSTOM_STATE = { "cons" },
		FIELD = { "cons" }, WAREHOUSE = { "cons" }, MAINTENANCE_COST = { "cons", "vehicles", "edges" }, ACCOUNT = { "players", "cons", "lines", "vehicles" },
		PLAYER = { "players" }, WORLD = { "world" }, GAME_TIME = { "world" }, GAME_SPEED = { "world" }, EMISSION_GRID = { "world" }, GAME_SCRIPT = { "world" },
	}
	SIM.censusKnown = SIM.censusKnown or {}
	for _, name in ipairs(CENSUS_TYPES) do
		if only == "1" or only == "all" or only:find(name, 1, true) then
			local tType = os.clock()
			local ct = api.type.ComponentType[name]
			local list = found[name]
			if #list == 0 then
				local seen = {}
				local function try(e)
					if seen[e] then return end
					seen[e] = true
					local okc, comp = pcall(api.engine.getComponent, e, ct)
					if okc and comp ~= nil then list[#list + 1] = e end
				end
				local where = WHERE[name]
				if where then
					for _, g in ipairs(where) do for _, e in ipairs(G_[g] or {}) do try(e) end end
				else
					-- no known group: every entity the first time, then the entities that had it and the new ones
					local known = SIM.censusKnown[name]
					if not known then
						for _, e in ipairs(universe) do try(e) end
					else
						for e in pairs(known.has) do try(e) end
						for _, e in ipairs(universe) do if not known.scanned[e] then try(e) end end
					end
					local has, scanned = {}, {}
					for _, e in ipairs(list) do has[e] = true end
					for _, e in ipairs(universe) do scanned[e] = true end
					SIM.censusKnown[name] = { has = has, scanned = scanned }
				end
			end
			table.sort(list)
			local n = 0
			for _, e in ipairs(list) do
				local okc, comp = pcall(api.engine.getComponent, e, ct)
				local txt
				if okc and name == "TRANSPORT_NETWORK" then
					-- (its full text takes a quarter of a second: the lanes' connections and current speeds only)
					local okt, t = pcall(function()
						local parts = { "nodes = " .. #comp.nodes, "edges = " .. #comp.edges }
						for i = 1, #comp.edges do
							local ed = comp.edges[i]
							local c = ed.conns
							parts[#parts + 1] = string.format("e%d = %d.%d-%d.%d %.6g", i, c[1].entity, c[1].index, c[2].entity, c[2].index, ed.curSpeed)
						end
						return table.concat(parts, ", ")
					end)
					txt = okt and t or ("ERR " .. tostring(t))
				else
					txt = okc and C.dump(comp) or ("ERR " .. tostring(comp))
				end
				txt = txt:gsub("[%c]", " ")
				f:write(name, "\t", tostring(e), "\t", tostring(C.hashStr(0, txt)), "\t", (#txt > 2000 and name ~= "GAME_TIME") and txt:sub(1, 2000) or txt, "\n")
				n = n + 1
			end
			f:write("#COUNT\t", name, "\t", tostring(n), "\t", string.format("%.1f", os.clock() - tType), "\n")
			total = total + n
		end
	end
	f:close()
	log(string.format("census %s: %d components of %d entities in %.1f s", tostring(tag), total, #universe, os.clock() - c0))
end

H.census_now = function(from, p)
	if os.getenv("MPFEVER_CENSUS") then
		local ok, err = pcall(census, tostring(p.tag) .. "_t" .. tostring(gameTime()))
		if not ok then log("census failed: " .. tostring(err)) end
	end
end

H.det_run = function(from, p)
	local round, steps = p.round, p.steps or 0
	setSpeed(0)
	local target = gameTime() + steps * STEP
	if steps > 0 and O.steps then O.sendCommand(O.steps(steps)) end
	local stable, deadline = 0, G.frames + 60 * 300
	local function poll()
		local t = gameTime()
		if t >= target then stable = stable + 1 else stable = 0 end
		if stable >= 5 or G.frames > deadline then
			local parts = simHash(nil, G.co, nil, G.simBuildIds, t)
			parts.reached = (t >= target)
			send("det_hash", { round = round, steps = steps, parts = parts })
			-- (MPFEVER_CENSUS_FROM=n: no census before round n)
			if os.getenv("MPFEVER_CENSUS") and round >= (tonumber(os.getenv("MPFEVER_CENSUS_FROM") or "0") or 0) then
				pcall(census, "r" .. tostring(round) .. "_t" .. tostring(t))
			end
		else
			G.waits[#G.waits + 1] = { at = G.frames + 1, fn = poll }
		end
	end
	G.waits[#G.waits + 1] = { at = G.frames + 10, fn = poll }
end

-- A player's build during a resynchronisation is refused by its own game: the launcher keeps none (the others never get it),
-- and on a game that has already loaded the host's savegame nothing would undo it (issue #81: a station that stayed on one game
-- only, a resync right after). The player is told in the chat.
-- (0.9.0) A client whose company is not known here yet (its join not applied, the first seconds of a session or of a load, a
-- join held up to 30 s): the native module still makes its tools act as the savegame's company, the host's (see coGui, issue
-- #47). Its first stop in test X1 (2026-11-18, separate companies) was built here for the host's company and shipped as its
-- own: the other games booked its cost and its upkeep to the client's company, this game to the host's, and the host corrected
-- the money at every other check (15,000, then 616 again and again). Its actions are refused until its company is there.
-- MPFEVER_COBEFOREJOIN=1: as before
G.coUnknownHere = function()
	return G.cmode == "separate" and G.session.started == true and G.myEnt == nil and C.ROLE == "client"
		and os.getenv("MPFEVER_COBEFOREJOIN") ~= "1"
end

G.resyncRefuse = function(what)
	-- (a player between two companies, after leaving one or a bankruptcy: nothing of it is applied until its new company is
	-- there, a few seconds; see coGui)
	if G.coNone and G.cmode == "separate" and G.session.started then
		if G.frames - (G.coNoneToldAt or -1000) > 300 then G.coNoneToldAt = G.frames; log("companies: " .. tostring(what) .. " refused: this player has no company yet") end
		return true
	end
	if G.coUnknownHere() then
		G.coUnknownRefused = (G.coUnknownRefused or 0) + 1
		if G.frames - (G.coUnknownToldAt or -1000) > 300 then
			G.coUnknownToldAt = G.frames
			log("companies: " .. tostring(what) .. " refused: this game's company is not known yet (its join is under way), its tools would act as the savegame's company")
			pcall(G.featChat, C.T("Votre entreprise n'est pas encore prête : action annulée. Réessayez dans quelques secondes.",
				"Your company is not ready yet: action cancelled. Try again in a few seconds."))
		end
		return true
	end
	if not G.session.resync then return false end
	log("resynchronisation under way: " .. tostring(what) .. " refused here")
	if G.frames - (G.resyncToldAt or -1000) > 300 then
		G.resyncToldAt = G.frames
		pcall(send, "notice", { what = "resyncbuild" })
	end
	return true
end

-- an MPFever event sent by this game itself (the host closing an auction's lot, its rules), stamped and shipped as the
-- interface's events are: applied by every game at the same step (see mpfever_eco.lua)
G.coEvent = function(name, param)
	if G.session.resync then log("companies: event " .. name .. " not sent during the resynchronisation"); return false end
	local now = gameTime()
	G.oseq = G.oseq + 1
	local paused = G.session.pauseAt ~= nil and now >= G.session.pauseAt and gameSpeed() == 0
	local a = { fn = "makeScriptingSendEventCmd", args = { "mpfever", "mpfever", name, param or {} }, origin = G.me, oseq = G.oseq, co = G.myCo,
		uid = G.me .. ":" .. G.oseq, at = paused and pausedStamp(now) or stampFor(now), paused = paused or nil, ep = G.epoch }
	send("act", a)
	queueLocal(a)
	log("companies: event " .. name .. " sent")
end

-- commands held by the UI hook: stamp them (two steps ahead, or at the pause point) and ship them
-- (0.8.11, #331: Nitropc's session, 2026-11-15 00:16, the mod A Corporate World (industry_brands) took away 15,800 custom entities
-- in one go, each a command of its game script: 15,800 actions, every one in the simulation's queue at the same step; the queue's
-- state, made again at every update, held the simulation for 9 minutes, the resynchronisation failed and the game was closed) A run
-- of at least G.GSBATCH_MIN commands of the game scripts in a row (the same "gsmod-" token, none waiting for an answer, none a
-- build) read in one frame goes as one action, "mpfBatch", of at most G.GSBATCH_MAX commands, applied in the same order at the
-- same step on every game (see executeBatch). Fewer: one action each, as before. MPFEVER_GSBATCH=0: one action each, as before
G.GSBATCH_MIN, G.GSBATCH_MAX = 16, 2000
G.gsBatchable = function(p)
	if os.getenv("MPFEVER_GSBATCH") == "0" or type(p) ~= "table" or type(p.tok) ~= "string" or p.tok:sub(1, 6) ~= "gsmod-" then return false end
	if p.fn == "makeWorldBuildProposalCmd" or p.fn == "mpfBatch" or type(p.fn) ~= "string" then return false end
	-- ((0.8.16, #369) a command waiting for its answer goes in a batch too: the batch gives each command's answer back, see
	-- executeBatch and G.reportResult. Industry Brands sends thousands of them at a load, each with a callback: shipped one by one,
	-- 13137 actions froze Henrik's session and its resynchronisation. MPFEVER_GSBATCHCB=0: never in a batch, as in 0.8.11)
	local h = package.loaded["mpfever_gs_hook"]
	if os.getenv("MPFEVER_GSBATCHCB") == "0" and type(h) == "table" and type(h.pending) == "table" and h.pending[p.id] ~= nil then return false end
	return true
end
local function stampHeld()
	local entries = {}
	for _, line in ipairs(readLines("ui.log", "uiOff")) do
		local kind, _, payload = parseLine(line)
		entries[#entries + 1] = { kind = kind, p = payload and C.deser(payload) }
	end
	-- (the runs of a game script's commands that go as one action, see G.gsBatchable)
	local i = 1
	while i <= #entries do
		local e = entries[i]
		if e.kind == "act_req" and G.gsBatchable(e.p) then
			local j = i
			while j + 1 <= #entries and j + 1 - i < G.GSBATCH_MAX and entries[j + 1].kind == "act_req" and G.gsBatchable(entries[j + 1].p)
				and entries[j + 1].p.tok == e.p.tok do
				j = j + 1
			end
			if j - i + 1 >= G.GSBATCH_MIN then
				local list = {}
				for k = i, j do list[#list + 1] = { fn = entries[k].p.fn, args = entries[k].p.args, id = entries[k].p.id } end
				entries[i] = { kind = "act_req", p = { tok = e.p.tok, id = e.p.id, fn = "mpfBatch", args = { n = 1, list }, co = e.p.co } }
				for k = i + 1, j do entries[k] = { kind = "batched" } end
				log("mods: " .. #list .. " commands of a game script in a row (" .. tostring(e.p.fn) .. " first) shipped as one action")
			end
			i = j + 1
		else
			i = i + 1
		end
	end
	for _, ent in ipairs(entries) do
		local kind, p = ent.kind, ent.p
		-- (a batch: each of its commands checked as its own action would have been, once; the refused ones taken out)
		if p and kind == "act_req" and p.fn == "mpfBatch" then
			local keep = {}
			for _, item in ipairs(p.args[1]) do
				if not G.resyncRefuse(item.fn) and not (G.featOn and G.featAllow and G.featRefuse({ tok = p.tok, id = item.id, fn = item.fn, args = item.args, co = p.co })) then
					keep[#keep + 1] = item
				end
			end
			p.args[1] = keep
			if #keep == 0 then p = nil end
		end
		if p and kind == "act_req" and p.fn == "mpfBatch" then
			-- (checked above)
			local now = gameTime()
			G.oseq = G.oseq + 1
			local paused = G.session.pauseAt ~= nil and now >= G.session.pauseAt and gameSpeed() == 0
			local a = { tok = p.tok, id = p.id, fn = p.fn, args = p.args, origin = G.me, oseq = G.oseq, co = tonumber(p.co) or G.myCo,
				uid = G.me .. ":" .. G.oseq, at = paused and pausedStamp(now) or stampFor(now), paused = paused or nil, ep = G.epoch }
			send("act", a)
			queueLocal(a)
		elseif p and kind == "act_req" and G.resyncRefuse(p.fn) then
			-- (refused: never applied here, never sent)
		elseif p and kind == "act_req" and G.featOn and G.featAllow and G.featRefuse(p) then
			-- (0.6, refused by a game option: never applied here, never sent; the window's command gets its refusal, see G.featRefuse)
		elseif p and kind == "act_req" then
			local now = gameTime()
			G.oseq = G.oseq + 1
			local paused = G.session.pauseAt ~= nil and now >= G.session.pauseAt and gameSpeed() == 0
			local a = { tok = p.tok, id = p.id, fn = p.fn, args = p.args, origin = G.me, oseq = G.oseq, co = tonumber(p.co) or G.myCo,
				uid = G.me .. ":" .. G.oseq, at = paused and pausedStamp(now) or stampFor(now), paused = paused or nil, ep = G.epoch }
			if not paused and G.lineLeadStamp then G.lineLeadStamp(a, now) end
			-- (0.9.4: a railroad crossing's or a signal's window build, made again by every game from what it was made of, see
			-- C.winCommand: never replayed as a tool's build, G.uiEdit and G.uiObjBuild leave it out)
			local win = C.winOf and C.winOf(p)
			if win then a.win = win end
			-- (the edit of a construction from a window: replayed here too, as the others' builds are, see G.uiEdit)
			local edit = G.uiEdit(a)
			if edit then
				a.native, a.uiEdit = true, true
				log("action " .. a.uid .. ": the edit of a construction from a window, replayed by the engine's replacement on every game")
			elseif G.uiObjBuild and G.uiObjBuild(a) then
				-- (0.8.17, #398, see G.uiObjBuild)
				edit = true
				a.native, a.uiEdit = true, true
				log("action " .. a.uid .. ": a build of the interface that cuts segments with stops or signals, replayed as a tool's build on every game")
			end
			send("act", a)
			if edit then
				a.recvFrame = G.frames
				if a.paused and G.actTurns then G.ptIssue(a.origin, G.actTurnId(a)) end
				G.nativeQueue[#G.nativeQueue + 1] = a
			else
				queueLocal(a)
				if G.buildLead then G.leadNoteDue(a) end
			end
		elseif p and kind == "speed_req" and G.featOn and G.featAllow
			and G.featRefuse({ fn = "makeGameSetSpeedCmd", args = { n = 1, p.speed }, speed = true }) then
			-- (0.6, a speed or a pause refused by a game option: never asked of MPFever.exe; the buttons show the session's speed
			-- again after 2 s, see U.shownSpeed)
		elseif p and (kind == "speed_req" or kind == "act_fail" or kind == "save_done") then
			send(kind, p)
		elseif p and kind == "terrain_tool" then
			terrainLead("tool " .. tostring(p.tool))
		elseif p and kind == "ping_arm" then
			pcall(G.pingArm, p)
		elseif p and kind == "feat_req" and G.featOn then
			-- (0.6) a request of the MPFever window to a game option's module of this game (u.request, see G.featRequest)
			local okF, errF = pcall(G.featRequest, p)
			if not okF then log("options: request failed: " .. tostring(errF)) end
		end
	end
	-- the host's automatic mod commands, written by its simulation (see DET.installModCmds): shipped like a player's (but not
	-- those G.modSkip leaves out). Their
	-- line goes to the other games as a player's command names it: a line made during the session by its creation key (the
	-- ids of new entities differ between games; the command waits up to 30 frames for the simulation to bind it), a line of
	-- the savegame by its id, the same everywhere. (A wrong id is skipped by the other games, see executeActionOnce)
	G.modWait = G.modWait or {}
	for _, line in ipairs(readLines("sim_mods.log", "modOff")) do
		local kind, _, payload = parseLine(line)
		local p = payload and C.deser(payload)
		if p and kind == "mod_req" and C.ROLE == "host" then p.frame = G.frames; G.modWait[#G.modWait + 1] = p end
	end
	local waiting = G.modWait
	G.modWait = {}
	for _, p in ipairs(waiting) do
		local e = type(p.args) == "table" and p.args[1] or nil
		if type(e) == "number" and G.rev[e] == nil and G.frames - p.frame < 30 then
			G.modWait[#G.modWait + 1] = p
		elseif G.session.resync then
			-- (during a resynchronisation the launcher keeps no command: applied here only, the games would differ)
			log("resynchronisation under way: mod command " .. tostring(p.fn) .. " of " .. tostring(p.mod) .. " dropped")
		elseif G.modSkip(p, gameTime(), function(x) local n = api.engine.getComponent(x, api.type.ComponentType.NAME) return n and n.name end)
			or G.modPingPong(p, gameTime()) then
			-- (0.7.1, issue #128: a name it already has, the same command still on its way, or one that never takes, see G.modSkip;
			-- (0.8.3, #232) two mods setting it in turn, see G.modPingPong)
		else
			pcall(R.translateOut, p.fn, p.args, G.rev)
			local now = gameTime()
			G.oseq = G.oseq + 1
			G.modSeq = (G.modSeq or 0) + 1
			local paused = G.session.pauseAt ~= nil and now >= G.session.pauseAt and gameSpeed() == 0
			local a = { tok = "mod", id = G.modSeq, fn = p.fn, args = p.args, origin = G.me, oseq = G.oseq, co = G.myCo,
				uid = G.me .. ":" .. G.oseq, at = paused and pausedStamp(now) or stampFor(now), paused = paused or nil, mod = p.mod, ep = G.epoch }
			send("act", a)
			queueLocal(a)
			if G.modSeq <= 20 or G.modSeq % 100 == 0 then
				log("mod command #" .. G.modSeq .. " " .. tostring(p.fn) .. " of " .. tostring(p.mod) .. " on " .. tostring(e)
					.. (G.rev[e] and (" (" .. tostring(G.rev[e]) .. ")") or "") .. " (sent at t=" .. tostring(p.t) .. ") stamped " .. a.uid .. " for t=" .. tostring(a.at))
			end
		end
	end
end

-- native builds captured by the simulation half: ship them with their exact time
local function enrichEdgeObjects(compact)
	local st = compact and compact.proposal
	if type(st) ~= "table" or #(st.edgeObjectsToAdd or {}) == 0 then return end
	for _, seg in ipairs(st.addedSegments or {}) do
		local c = seg.comp or {}
		local objs = c.objects or {}
		if #objs > 0 and c.position0 and c.position1 then
			local edge = R.resolve({ k = "edge", id = -1, p0 = { x = c.position0.x, y = c.position0.y, z = c.position0.z },
				p1 = { x = c.position1.x, y = c.position1.y, z = c.position1.z } }, {})
			local be = edge and api.engine.getComponent(edge, api.type.ComponentType.BASE_EDGE)
			if be then
				for _, pair in ipairs(objs) do
					local placeholder, side = pair[1], pair[2]
					local idx = -(placeholder + 400000000) + 1
					local entry = st.edgeObjectsToAdd[idx]
					if entry then
						for i = 1, #be.objects do
							if be.objects[i][2] == side then
								local eo = api.engine.getComponent(be.objects[i][1], api.type.ComponentType.EDGE_OBJECT)
								if eo then
									entry.param = eo.param
									entry.model = eo.edgeObjectConstruction
									entry.params = C.marshal(eo.params)
								end
							end
						end
					end
				end
			else
				log("edge object enrichment: new edge not found")
			end
		end
	end
end

local function needsEnrich(compact)
	for _, e in ipairs(((compact or {}).proposal or {}).edgeObjectsToAdd or {}) do
		if type(e) == "table" and e.model == nil then return true end
	end
	return false
end

-- A terrain edit made here: the cells the DLL copied go to the others with the time the engine applied it. Without them
-- (no native module, cells not read) the games differ for sure: the host's game is reloaded everywhere.
local function shipTerrain(o)
	local d = o.args or {}
	local k = nil
	-- the edits are applied in the order the DLL copies them: the oldest copy of the right size that is not too old (an edit
	-- the engine refused leaves a copy no edit comes for), and never one older than the last used
	local first = G.outFirstSeen[o.n] or G.frames
	for i = 1, #G.terrainBlobs do
		local b = G.terrainBlobs[i]
		if b.id > (G.lastBlobId or 0) and first - b.frame < 240 and b.x0 == d.x0 and b.y0 == d.y0 and b.w == d.w and b.h == d.h then k = i; break end
	end
	local function fail(why)
		log("terrain edit made here at t=" .. tostring(o.at) .. " cannot be copied to the other games: " .. why .. " (the host's game will be reloaded)")
		send("replay_failed", { uid = "terrain", why = "terrain modification" })
		return "failed"
	end
	-- (a terrain tool edits the ground at once, it cannot be refused: made during a resynchronisation on a game that has already
	-- loaded the host's savegame, nothing undoes it there and the launcher keeps none: the host's game is reloaded once more.
	-- On a game still in the previous world its load undoes it.)
	if G.session.resync and G.resyncNewWorld then return fail("made during the resynchronisation") end
	if G.session.resync then log("terrain edit made during the resynchronisation: undone by the coming load"); return "failed" end
	if not k then
		if G.frames - (G.outFirstSeen[o.n] or G.frames) < 150 then return "wait" end
		return fail("the native module did not copy the cells")
	end
	local b = table.remove(G.terrainBlobs, k)
	G.lastBlobId = b.id
	local f = C.IO.open(C.DIR .. BS .. "terrain_out_" .. b.id .. ".txt", "rb")
	local txt = f and f:read("*a")
	if f then f:close() end
	if type(txt) ~= "string" or #txt ~= b.len then return fail("the file of the cells is missing or damaged") end
	if (b.extra or 0) > 0 then
		log("terrain edit at t=" .. tostring(o.at) .. " carries " .. b.extra .. " more grid(s) (ground paint?) that are not copied")
	end
	G.oseq = G.oseq + 1
	local a = { fn = "terrainEdit", args = { x0 = d.x0, y0 = d.y0, w = d.w, h = d.h, fnv = b.fnv, blob = txt }, at = o.at, origin = G.me,
		oseq = G.oseq, uid = G.me .. ":" .. G.oseq, native = true, paused = o.paused, co = G.myCo }
	-- (0.8.6, #272) made before builds of its step that are still to come here: the others apply it before them (see
	-- G.terrainWaitsBuilds)
	-- (an edit made while this game stood at a held build's step is marked paused: the case at hand; not in a real pause)
	if not (G.session.pauseAt ~= nil and o.at >= G.session.pauseAt) then
		local early = G.terrainEarlyOf(o.at)
		if early then
			a.early = early
			log("terrain edit " .. a.uid .. " made at t=" .. tostring(o.at) .. " before the build(s) of " .. table.concat(early, ", ") .. " at that step: it comes first on every game")
		end
	end
	send("act", a)
	-- (0.6: to the game options' modules that keep a copy of the players' builds, see G.featNativeAct)
	if G.featOn then pcall(G.featNativeAct, a) end
	toSim("terrain_note", { v = tonumber(b.fnv:sub(-8), 16) or 0, at = o.at })
	G.waits[#G.waits + 1] = { at = G.frames + 60, fn = function()
		log("terrain edit " .. a.uid .. ": ground here now sum " .. tostring(G.terrainSum(d.x0, d.y0, d.w, d.h)))
	end }
	log("terrain edit shipped " .. a.uid .. " (" .. d.w .. "x" .. d.h .. " cells, " .. #txt .. " bytes as text, made here at t=" .. tostring(o.at) .. ") [frame " .. G.frames .. "]")
	return "sent"
end

-- ================================================================== builds shipped at the click (0.7.3, MPFEVER_PRESHIP)
-- (on with MPFEVER_NOSTOP=1, the host's « several players building » setting until 0.7.13 and a research switch in the
-- environment since, or MPFEVER_PRESHIP=1 with MPFEVER_NOWAIT; off by default) When several players build at once, a build of
-- this game is held for a step ahead (another game leads, or this one
-- does not), goes to the engine at that step, and only then was it captured and shipped: the other games, at that step too,
-- stood until its data came (0.3 to 1 s for each build, "LAG ... ms for its data": most of the stand of the two-builder stress
-- tests of 2026-11-06). Now its copy, the tool's proposal as the tool applied it (the compact form a capture ships, see
-- G.toolApplied), goes to the others at once, for its step, with what it was computed on: every node, segment, construction it
-- names (G.preRefsOf) and how each one stood at the click (G.refSigOf: its place, the segments at a node, the ends and the objects
-- of a segment...). At that step every game, its builder too, looks at them again, at the same point of the same step:
--   - nothing changed (the usual case, even with several players building elsewhere): the others build the copy at once, without
--     standing, and its builder gives the tool's own command to the engine as before. Its capture is compared with the copy: the
--     same, a small confirmation goes (pre_done, with its cost for the books); otherwise its capture goes with it and the host's
--     game is reloaded everywhere;
--   - something changed (another player built at the very same place in the meantime, the case of 2026-11-06: the copy was
--     built on the client and the host's engine refused the tool's own command, computed before the client's build): every game
--     waits for its capture, as before, and builds what its builder's engine made of it.
-- A tool's command the engine refuses here: the others are told (nat_cancel); a game that built the copy reloads, one whose engine
-- refused it too agrees. Not in a pause (the turns), not for a build released at once (BUILDLEAD: the others are behind already).
-- One company per player: the copy names this player's company as the savegame's (the interface's), it is given this player's
-- (MPFEVER_PRESHIPSEP=0: not in that mode, as in 0.7.2).
G.preshipOn = function()
	if not (G.gateOn and G.gateOn()) or not G.preshipWanted then return false end
	if G.cmode == "separate" and os.getenv("MPFEVER_PRESHIPSEP") == "0" then return false end
	return true
end
-- (one company per player) the copy's constructions named for the savegame's company are this player's company's
G.preshipOwn = function(m)
	local reg = R.CO
	if type(reg) ~= "table" or not reg.canon or not G.myCo then return 0 end
	local mine = CO.entityOf(reg, G.myCo)
	if not mine or mine == reg.canon then return 0 end
	local n = 0
	for _, ce in ipairs(m.toAdd or {}) do
		if type(ce) == "table" and ce.playerEntity == reg.canon then ce.playerEntity = mine; n = n + 1 end
	end
	return n
end
-- (0.8.14, #372) the first town building a build's copy takes away (a construction whose file is a town's building), or nil
G.preTownBuildings = function(m)
	for _, e in ipairs(type(m) == "table" and (m.toRemove or m.constructionsToRemove) or {}) do
		local id = type(e) == "table" and e.id or e
		if type(id) == "number" and id >= 0 then
			local ok, c = pcall(api.engine.getComponent, id, api.type.ComponentType.CONSTRUCTION)
			local f = ok and c and tostring(c.fileName) or ""
			if f:find("^:*/*buildings/") or f:find("/buildings/", 1, true) then return id end
		end
	end
	return nil
end
-- the references a build's shipped arguments hold to what already stands (nodes, segments, constructions...; not the companies),
-- each once, sorted by kind and the builder's id: what its proposal was computed on
G.preRefsOf = function(args)
	local found, list = {}, {}
	local function walk(t, depth)
		if type(t) ~= "table" or depth > 14 then return end
		if t.__ref then
			if t.k ~= nil and t.k ~= "player" then
				local key = tostring(t.k) .. ":" .. tostring(t.id)
				if not found[key] then
					found[key] = true
					list[#list + 1] = { key = key, ref = C.copy(t) }
				end
			end
			return
		end
		for _, v in pairs(t) do walk(v, depth + 1) end
	end
	walk(args, 0)
	table.sort(list, function(x, y) return x.key < y.key end)
	return list
end
-- how one entity of this game stands: a node (its place, its segments), a segment (its ends, its objects, its kind), anything else
-- (there or not, and its construction file)
G.refFp = function(k, e)
	if type(e) ~= "number" or e < 0 then return "missing" end
	local function comp(ct)
		local ok, c = pcall(api.engine.getComponent, e, ct)
		if ok then return c end
		return nil
	end
	if k == "node" then
		local n = comp(api.type.ComponentType.BASE_NODE)
		if not n then return "gone" end
		local segs = {}
		pcall(function()
			local l = api.engine.system.streetSystem.getNodeSegments(e)
			for i = 1, #l do segs[#segs + 1] = l[i] end
		end)
		table.sort(segs)
		local p = n.position
		return string.format("%.1f,%.1f,%.1f", p.x, p.y, p.z) .. "|" .. table.concat(segs, ",")
	elseif k == "edge" then
		local b = comp(api.type.ComponentType.BASE_EDGE)
		if not b then return "gone" end
		local nobj, kind = 0, "?"
		pcall(function() nobj = #b.objects end)
		pcall(function() kind = tostring(b.type) .. "/" .. tostring(b.typeIndex) end)
		local stt = comp(api.type.ComponentType.BASE_EDGE_STREET)
		local sk = ""
		if stt then pcall(function() sk = tostring(stt.streetType) end) end
		return tostring(b.node0) .. "-" .. tostring(b.node1) .. "|" .. nobj .. "|" .. kind .. "|" .. sk
	end
	local okE, there = pcall(api.engine.entityExists, e)
	if okE and there == false then return "gone" end
	local c = comp(api.type.ComponentType.CONSTRUCTION)
	if c then
		local fe, fn = 0, 0
		pcall(function() fe = #c.frozenEdges end)
		pcall(function() fn = #c.frozenNodes end)
		return "con:" .. tostring(c.fileName) .. ":" .. fe .. ":" .. fn
	end
	return "there"
end
-- the references (G.preRefsOf) as they stand on this game now, one text (resolved as a replay resolves them, in one pass)
G.refSigOf = function(refs)
	local t = {}
	for i, r in ipairs(refs or {}) do t[i] = C.copy(r.ref) end
	if #t > 0 then R.translateIn(t, G.bind or {}) end
	local out = {}
	for i, r in ipairs(refs or {}) do
		local e = t[i]
		if type(e) ~= "number" or e == -999999999 then e = nil end
		out[#out + 1] = r.key .. "=" .. G.refFp(r.ref.k, e)
	end
	return table.concat(out, ";")
end
-- the first part that differs between two of those texts (for the logs)
G.refDiff = function(a, b)
	local la, lb = {}, {}
	for x in tostring(a):gmatch("[^;]+") do la[#la + 1] = x end
	for x in tostring(b):gmatch("[^;]+") do lb[#lb + 1] = x end
	for i = 1, math.max(#la, #lb) do
		if la[i] ~= lb[i] then return tostring(la[i]) .. " then, " .. tostring(lb[i]) .. " now" end
	end
	return "the same"
end
-- this game's held build r: its copy to the others now, for its time (false: held and shipped the usual way)
-- (a copy with nothing in it: never shipped, the others would build nothing and its builder something)
-- the street part of a build, for the comparison of a capture with its copy (the town buildings the engine moves when it
-- applies the build are constructions of the capture only, the same on every game that applies the same proposal)
G.preStreetSig = function(m)
	if type(m) ~= "table" then return nil end
	-- (0.7.4: and the players' constructions it adds, by file and place; not the town buildings the engine puts back, whose
	-- owner is -1: those are the capture's only. MPFEVER_PRECONSIG=0: the street part only, as in 0.7.3)
	local cons = {}
	if os.getenv("MPFEVER_PRECONSIG") ~= "0" then
		for _, ce in ipairs(type(m.toAdd) == "table" and m.toAdd or {}) do
			if type(ce) == "table" and ce.playerEntity ~= -1 then cons[#cons + 1] = ce end
		end
	end
	return C.buildSig({ proposal = m.proposal or m.streetProposal, toAdd = #cons > 0 and cons or nil })
end
G.preHasContent = function(m)
	if type(m) ~= "table" then return false end
	if #(m.toAdd or {}) > 0 or #(m.toRemove or {}) > 0 then return true end
	for _, k in ipairs({ "addedNodes", "addedSegments", "removedNodes", "removedSegments", "edgeObjectsToAdd", "edgeObjectsToRemove" }) do
		if #((m.proposal or {})[k] or {}) > 0 then return true end
	end
	return false
end
-- (0.7.5) whether a copy adds or removes edge objects (a stop, a signal, a waypoint on a segment)
G.preHasObjects = function(m)
	local st = type(m) == "table" and (m.proposal or m.streetProposal) or nil
	if type(st) ~= "table" then return false end
	return #(st.edgeObjectsToAdd or {}) > 0 or #(st.edgeObjectsToRemove or {}) > 0
end
-- (0.8.12) A copy that only puts stops or signals on segments, or takes them away: every segment it takes away put back by one
-- (the same segment with its objects), no node added or taken away, no construction. The stop and signal tools build so, and their
-- build moves no ground (#177-#180, the real-tool tests of 2026-11-14). Anything else that carries an object (a track laid or
-- changed with a signal on it, a segment demolished with its signal, a station demolished with its stops) does move ground.
G.preStopOnly = function(m)
	local st = type(m) == "table" and (m.proposal or m.streetProposal) or nil
	if type(st) ~= "table" then return false end
	if #(m.toAdd or {}) > 0 or #(m.toRemove or {}) > 0 then return false end
	if #(st.addedNodes or {}) > 0 or #(st.removedNodes or {}) > 0 then return false end
	local add, rem = #(st.addedSegments or {}), #(st.removedSegments or {})
	if add ~= rem then return false end
	return #(st.edgeObjectsToAdd or {}) > 0 or #(st.edgeObjectsToRemove or {}) > 0
end
-- (0.7.17, #186) the construction (its entity) one of the segments a copy takes away, or one of their nodes, belongs to; nil when
-- none. con(kind, id): the street connector's answer (the engine's by default)
G.preTouchesCon = function(copy, con)
	con = con or function(kind, id)
		local scs = api.engine.system.streetConnectorSystem
		if kind == "edge" then return scs.getConstructionEntityForEdge(id) end
		return scs.getConstructionEntityForNode(id)
	end
	local st = type(copy) == "table" and copy.proposal or nil
	if type(st) ~= "table" then return nil end
	local function check(kind, id)
		if type(id) ~= "number" or id < 0 then return nil end
		local ok, c = pcall(con, kind, id)
		if ok and type(c) == "number" and c >= 0 then return c end
		return nil
	end
	for _, sg in ipairs(st.removedSegments or {}) do
		if type(sg) == "table" then
			local c = check("edge", sg.entity)
			if c then return c end
			local cp = type(sg.comp) == "table" and sg.comp or {}
			c = check("node", cp.node0) or check("node", cp.node1)
			if c then return c end
		end
	end
	for _, sg in ipairs(st.addedSegments or {}) do
		local cp = type(sg) == "table" and type(sg.comp) == "table" and sg.comp or {}
		local c = check("node", cp.node0) or check("node", cp.node1)
		if c then return c end
	end
	return nil
end
-- (0.8.9) the new stops and signals of this game's held builds, as the native module read them in the tool's command at the click
-- ("deferred_eo <id> <rank> <bits> <mod>|<path>"): G.natEo[id][rank] = { bits, mod, path }; the 16 last builds kept
G.natEo = {}
G.natEoOrder = {}
G.noteEo = function(id, rank, bits, mod, path)
	if type(id) ~= "number" or type(rank) ~= "number" then return end
	if not G.natEo[id] then
		G.natEo[id] = {}
		G.natEoOrder[#G.natEoOrder + 1] = id
		while #G.natEoOrder > 16 do G.natEo[table.remove(G.natEoOrder, 1)] = nil end
	end
	G.natEo[id][rank] = { bits = bits, mod = mod or "", path = path or "" }
end
-- a float given by its 32 bits (hexadecimal), exactly as the engine holds it (a stop's place on its segment): the same number its
-- capture reads from the built stop (0.54151880741119385 for 3f0aa0fa)
G.f32 = function(hexbits)
	local b = tonumber(hexbits, 16)
	if type(b) ~= "number" or b < 0 or b > 0xffffffff then return nil end
	local sign = (b >= 0x80000000) and -1 or 1
	local e = math.floor(b / 0x800000) % 0x100
	local m = b % 0x800000
	if e == 0xff then return nil end
	if e == 0 then return sign * math.ldexp(m, -149) end
	return sign * math.ldexp(m + 0x800000, e - 150)
end
-- a construction's name from the command's two strings: the base game's "::/<path>", a mod's "<mod>::/<path>"
G.eoModelName = function(mod, path)
	if type(path) ~= "string" or path == "" then return nil end
	if path:sub(1, 1) == "/" then path = path:sub(2) end
	return (mod or "") .. "::/" .. path
end
-- (0.8.9) a copy with new stops or signals made complete for the click: each one's construction and
-- place from the tool's command (the tool's proposal does not show them to the scripts, and the stop is not built yet: the copies of
-- 0.7.4 had neither, and the other games' stop replays would ask for a resynchronisation). True when every one is filled and its
-- construction is known here; false and why otherwise (shipped the usual way)
G.preshipObjects = function(r)
	local st = type(r.copy) == "table" and r.copy.proposal or nil
	local list = type(st) == "table" and st.edgeObjectsToAdd or {}
	local got = G.natEo[r.id] or {}
	for i, entry in ipairs(list) do
		if type(entry) ~= "table" then return false, "object " .. i .. " unreadable" end
		local d = got[i - 1]
		if not d then return false, "object " .. i .. " not read in the command" end
		local model = G.eoModelName(d.mod, d.path)
		local param = G.f32(d.bits)
		if not model or type(param) ~= "number" or param < 0 or param > 1 then return false, "object " .. i .. " unreadable (" .. tostring(d.bits) .. " " .. tostring(d.path) .. ")" end
		local okF, rid = pcall(api.res.constructionRep.find, model)
		if not okF or type(rid) ~= "number" or rid < 0 then return false, "object " .. i .. ": construction " .. model .. " not known here" end
		-- ((0.9.7, #482 #483) A construction with parameters of its own needs the values the player chose in the tool (Traditional
		-- Bus Stops: "auswahl", which of its stops), and the click shows only its name and place: the copy had no params, the host's
		-- game built williamcolberg's stop without a model and stopped ("!mil.fatInstances.empty() || !mil.thinInstances.empty()",
		-- collision_util::CalcBoundingBox), twice in one evening. Such a stop goes the usual way (its capture, which carries them).
		-- A mod's construction only: the base game's own fill in what they are not given (its path signals have 5 parameters and the
		-- 86 copies of them at the click in the reports were built; its street stops have none), so they still go at the click. A mod's
		-- construction whose parameters cannot be read goes the usual way too. MPFEVER_PRESHIPPARAMS=0: at the click, as before)
		if type(entry.params) ~= "table" and model:sub(1, 3) ~= "::/" and os.getenv("MPFEVER_PRESHIPPARAMS") ~= "0" then
			local okP, np = pcall(function()
				local ps = api.res.constructionRep.get(rid).params
				local okN, n = pcall(function() return #ps end)
				if okN and type(n) == "number" then return n end
				return ps:size()
			end)
			if not okP or type(np) ~= "number" then
				return false, "object " .. i .. ": construction " .. model .. ", its parameters not read"
			elseif np > 0 then
				return false, "object " .. i .. ": construction " .. model .. " has " .. np .. " parameter(s) the click does not show"
			end
		end
		entry.model = model
		entry.param = param
	end
	return true
end
-- (0.8.9 research, #261, MPFEVER_GROUNDPROBE=1) the ground along and beside the new segments of a build (m: its compact proposal),
-- 30 frames after it stands: 21 points along each segment, at -6, -3, 0, 3, 6 m to its side, their heights summed and hashed, to
-- compare the builder's game with the replaying games ("GROUND <uid> <who> ...")
-- ((0.8.11, #150) on by default without the trees (their scan is the costly part): the animals, where the drift between two PCs now
-- begins, choose their way by the terrain's height among others, and the checks do not compare the ground; with every player's
-- report the GROUND lines of one build tell whether it left the ground otherwise on one game. MPFEVER_GROUNDPROBE=1: with the
-- trees, as in 0.8.9; =0: none)
G.groundProbe = function(m, uid, who)
	local mode = os.getenv("MPFEVER_GROUNDPROBE")
	if mode == "0" or type(m) ~= "table" then return end
	local segs = {}
	for _, sg in ipairs(((m.proposal or {}).addedSegments) or {}) do
		local c = type(sg) == "table" and sg.comp or nil
		-- ((0.8.11) at most 8 segments (840 points) on by default: a big build's probe stays a short pause of the interface)
		if type(c) == "table" and type(c.position0) == "table" and type(c.position1) == "table" and (mode == "1" or #segs < 8) then segs[#segs + 1] = c end
	end
	if #segs == 0 then return end
	G.waits[#G.waits + 1] = { at = G.frames + 30, fn = function()
		local sum, n, h = 0, 0, 5381
		for _, c in ipairs(segs) do
			local x0, y0, x1, y1 = c.position0.x, c.position0.y, c.position1.x, c.position1.y
			local dx, dy = x1 - x0, y1 - y0
			local len = math.sqrt(dx * dx + dy * dy)
			if len > 0 then
				local nx, ny = -dy / len, dx / len
				for k = 0, 20 do
					for _, off in ipairs({ -6, -3, 0, 3, 6 }) do
						local px, py = x0 + dx * k / 20 + nx * off, y0 + dy * k / 20 + ny * off
						local ok, z = pcall(function() return api.engine.terrain.getHeightAt(api.type.Vec2f.new(px, py)) end)
						if ok and type(z) == "number" then
							sum = sum + z
							n = n + 1
							h = (h * 33 + math.floor(z * 1000 + 0.5)) % 2147483647
						end
					end
				end
			end
		end
		-- and the trees, plants and rocks within 15 m of the segments: their groups and models (fat and thin; MPFEVER_GROUNDPROBE=1 only)
		local groups, models = 0, 0
		if mode == "1" then pcall(function()
			for _, c in ipairs(segs) do
				local x0, y0, x1, y1 = c.position0.x, c.position0.y, c.position1.x, c.position1.y
				local mid = { x = (x0 + x1) / 2, y = (y0 + y1) / 2 }
				local dx, dy = x1 - x0, y1 - y0
				local l2 = dx * dx + dy * dy
				for _, e in ipairs(R.assetsNear(mid, math.sqrt(l2) / 2 + 30, "MODEL_INSTANCE_LIST")) do
					if R.isTreeGroup(e) then
						local near = 0
						R.eachInstance(e, function(_, q)
							if q then
								local t = l2 > 0 and math.max(0, math.min(1, ((q.x - x0) * dx + (q.y - y0) * dy) / l2)) or 0
								local ex, ey = x0 + dx * t - q.x, y0 + dy * t - q.y
								if ex * ex + ey * ey <= 225 then near = near + 1 end
							end
						end)
						if near > 0 then groups = groups + 1; models = models + near end
					end
				end
			end
		end) end
		log(string.format("GROUND %s %s: %d points, sum %.4f, signature %d", tostring(uid), tostring(who), n, sum, h)
			.. (mode == "1" and string.format("; trees within 15 m: %d model(s) in %d group(s)", models, groups) or ""))
	end }
end
-- (0.8.11, #316) The id of another held build of this game (G.natRelease, not yet released) whose references (r2.preRefs, kept when it
-- was shipped at the click) share an entity with refs; nil when none. A held build shipped the usual way (no preRefs) counts when it
-- is released no later than r: what it changes is not known here
G.prePendingOverlap = function(r, refs)
	local mine = {}
	for _, x in ipairs(refs or {}) do
		local id = type(x) == "table" and type(x.ref) == "table" and x.ref.id or nil
		if type(id) == "number" then mine[id] = true end
	end
	if next(mine) == nil then return nil end
	for _, r2 in ipairs(G.natRelease or {}) do
		if r2 ~= r and r2.id ~= r.id and (tonumber(r2.at) or 0) <= (tonumber(r.at) or 0) then
			if type(r2.preRefs) == "table" then
				for _, x in ipairs(r2.preRefs) do
					local id = type(x) == "table" and type(x.ref) == "table" and x.ref.id or nil
					if id and mine[id] then return r2.id end
				end
			elseif r2.preshipped == nil and r2.copy ~= nil then
				return r2.id
			end
		end
	end
	return nil
end
G.preship = function(r)
	if not G.preshipOn() or r.lead or r.paused or type(r.copy) ~= "table" or type(r.at) ~= "number" then return false end
	if not G.preHasContent(r.copy) then log("PRESHIP native build " .. tostring(r.id) .. ": its copy has nothing in it: shipped the usual way") return false end
	-- (0.7.5) A stop or a signal: shipped the usual way. The other games applied such a copy as a street proposal, which
	-- rebuilt the segment without its stop (AMD and keviK, 2026-11-07, "several players building without stopping": keviK's
	-- first bus stop built on its game only, every line through it refused on the host, 6 reloads in 10 minutes); the stop
	-- replays of a capture build it. MPFEVER_PRESHIPOBJ=1: shipped at the click, as 0.7.4
	-- (0.8.9: shipped at the click when its copy is complete, see G.preshipObjects; MPFEVER_PRESHIPSTOP=0: always the usual
	-- way, as in 0.7.5 to 0.8.8) Shipped the usual way, a stop or a signal of the player who
	-- does not lead stands the leading game 1 to 5 s (#296, #297). The other games replay such a copy as a capture since 0.7.5, but
	-- the copy lacks what the stop replays need: the tool's proposal holds its objects' model instances, not their construction
	-- (model) nor their place on the segment (param), and at the click the new segment does not stand yet for enrichEdgeObjects to
	-- read them (the copies of 0.7.4 in the report of AMD and keviK, 2026-11-07: name, side and owner only). Replayed so, every stop
	-- would ask for a resynchronisation ("model nil not in this game"): G.preshipObjects now makes it complete from the tool's command
	if G.preHasObjects(r.copy) and os.getenv("MPFEVER_PRESHIPOBJ") ~= "1" and os.getenv("MPFEVER_PRESHIPSTOP") == "0" then
		log("PRESHIP native build " .. tostring(r.id) .. ": a stop or a signal: shipped the usual way")
		return false
	end
	-- ((0.8.12) Only a copy that puts stops or signals on segments as they are (G.preStopOnly) goes at the click: since 0.8.9 every
	-- copy with an object went, with the town numbers of a build that moves no ground, and a track laid or changed with a signal, a
	-- segment demolished with its signal or a station demolished with its stops moved ground on the replaying games: "town stats
	-- differ (builder 0 / here 0.2 to 1825)", every one of the 9 builds not reproduced of the 0.8.11 reports (2026-11-15: Eier, Peter,
	-- Sascha, From-Hellscream, marcu), and the smaller ones hidden from the towns. Such a build goes the usual way again, as in 0.8.8
	-- (its capture, with its builder's own numbers). MPFEVER_PRESHIPSTOPALL=1: every copy with an object at the click, as 0.8.9-0.8.11)
	if G.preHasObjects(r.copy) and os.getenv("MPFEVER_PRESHIPOBJ") ~= "1" and os.getenv("MPFEVER_PRESHIPSTOPALL") ~= "1" and not G.preStopOnly(r.copy) then
		log("PRESHIP native build " .. tostring(r.id) .. ": stops or signals with segments or nodes added or taken away, or a construction: shipped the usual way")
		return false
	end
	-- (0.8.9) its stops and signals made complete from the tool's command, or the usual way
	if G.preHasObjects(r.copy) and os.getenv("MPFEVER_PRESHIPOBJ") ~= "1" then
		local okO, done, why = pcall(G.preshipObjects, r)
		if not (okO and done) then
			log("PRESHIP native build " .. tostring(r.id) .. ": a stop or a signal not complete at the click (" .. tostring(okO and why or done) .. "): shipped the usual way")
			return false
		end
		log("PRESHIP native build " .. tostring(r.id) .. ": its stop(s)/signal(s) completed from the tool's command (" .. C.ser(r.copy.proposal.edgeObjectsToAdd):sub(1, 300) .. ")")
		-- the builder's town numbers are not known before its build: the stop tool's build moves no ground (#177-#180, the real-tool
		-- tests of 2026-11-14: al/ar 0 on the builder, 0.141/0.370 on the replaying game), so the copy says so, and the other games
		-- replay it as they replay such a capture (hidden from the towns, see G.stopNoTown). Its builder checks it against its own
		-- numbers once built (G.preshipSettle): a build that did move ground asks for a resynchronisation
		r.preTs = { al = 0, ar = 0, tr = 0, rk = 0, ba = 0, br = 0, tv = 0 }
	end
	-- (0.7.4: constructions too - stations, depots, modules. The tool's proposal it hands over at proposalPrepareForApply carries
	-- the station's own tracks and the construction's frozen nodes, as a capture does (the manual test x1 of 2026-11-07: a
	-- modular station, 25 nodes, 24 segments, 23 frozen nodes); the other games replay it as they replay a capture, see
	-- replayNative. 0.7.3 shipped streets and tracks only. MPFEVER_PRESHIPCON=0: streets and tracks only, as before)
	if (#(r.copy.toAdd or {}) > 0 or #(r.copy.toRemove or {}) > 0) and os.getenv("MPFEVER_PRESHIPCON") == "0" then
		log("PRESHIP native build " .. tostring(r.id) .. ": a construction: shipped the usual way")
		return false
	end
	-- (0.7.14, #172: CowboyPilot's bulldozer on his modular station, 2026-11-08 16:45 and 16:46, twice) A construction taken away
	-- (and none put in its place): shipped the usual way. The tool's copy listed the station's own nodes and segments it takes
	-- away, the capture of the build none ("built here otherwise than shipped at the click"), and the host's game was reloaded
	-- although every game had taken the station away. The field's copies built from the click (69 sessions): 24 such removals,
	-- the 2 of #172 failed; 168 replacements (a station's edit: one construction for another), none failed: those stay at the
	-- click. MPFEVER_PRESHIPREMOVE=1: shipped at the click, as in 0.7.12
	if #(r.copy.toRemove or {}) > 0 and #(r.copy.toAdd or {}) == 0 and os.getenv("MPFEVER_PRESHIPREMOVE") ~= "1" then
		log("PRESHIP native build " .. tostring(r.id) .. ": takes a construction away: shipped the usual way")
		return false
	end
	-- (0.7.16, issue #181: AndeasWurzel's bulldozer on a part of a group of trees, 2026-11-09 17:47) Trees, plants or rocks (a
	-- construction without a file, R.isAssetFile): shipped the usual way. The tool's copy took the group away and put the trees kept
	-- back as one construction without a file, which no script command can make: the other game's 7 forms of it all failed
	-- ("factory Unknown exception"), the engine asserted 12 times there (GetComponentDataIndex), and its capture, a tree build
	-- (assetBuild, its arguments by name), compared as nothing with the copy: "built here otherwise than shipped at the click",
	-- the host's game reloaded. The usual way replays a capture of trees through replayAssets. MPFEVER_PRESHIPASSET=1: shipped at
	-- the click, as in 0.7.15
	if os.getenv("MPFEVER_PRESHIPASSET") ~= "1" then
		for _, ce in ipairs(r.copy.toAdd or {}) do
			if type(ce) == "table" and type(ce.fileName) == "string" and R.isAssetFile(ce.fileName) then
				log("PRESHIP native build " .. tostring(r.id) .. ": trees, plants or rocks (a construction without a file): shipped the usual way")
				return false
			end
		end
	end
	-- (0.8.14, #372: Erik's modular harbour on beule's server, 2026-11-15 20:01) A copy that takes town buildings away: shipped the
	-- usual way. The towns rebuild their buildings by themselves at any step: the check at the release (G.preCleanAt, on the
	-- interface's state, a few steps behind the simulation) found the 3 buildings there, and at the build's step Erik's engine refused
	-- its own tool's command ("Apply: invalid entity: 223560", one of them), while beule's game, which bulldozes such buildings in a
	-- form of its own, built the harbour: a resynchronisation. The usual way ships what the builder's engine really did (nothing,
	-- there). MPFEVER_PRESHIPTOWN=1: at the click, as in 0.7.4 to 0.8.13
	if os.getenv("MPFEVER_PRESHIPTOWN") ~= "1" then
		local okT, tb = pcall(G.preTownBuildings, r.copy)
		if okT and tb then
			log("PRESHIP native build " .. tostring(r.id) .. ": takes town building " .. tostring(tb) .. " away (the town may rebuild it before the build's step): shipped the usual way")
			return false
		end
	end
	-- (0.7.17, the autotests x1/x6/b1 of 2026-11-10: a street upgrade made by a script, "built here otherwise than shipped at the
	-- click (1/1/3/3... / 0/0/1/1...)", the same in 0.7.16) A scripted build (fn: its command was made by a script, not by a tool)
	-- whose context cleans the street graph up: its copy is the proposal given to the engine, before its clean-up merged the
	-- segments around; the builder built the cleaned-up result. Shipped the usual way. MPFEVER_PRESHIPCLEANUP=1: at the click
	local bits = tonumber(r.ctxBits or (G.natCtx and G.natCtx[r.id]))
	if r.fn and bits and bits >= 32 and math.floor(bits / 4) % 2 == 1 and os.getenv("MPFEVER_PRESHIPCLEANUP") ~= "1" then
		log("PRESHIP native build " .. tostring(r.id) .. ": a script's build whose street graph the engine cleans up: shipped the usual way")
		return false
	end
	-- (0.7.17, #186: Erik's street next to his modular bus terminal, 20:33:52) A street edit with no construction in its copy that
	-- touches a construction's segment or node: shipped the usual way. The tool's copy changed one segment; applied, the engine
	-- rebuilt the terminal too (4 nodes, 5 segments, the construction again), so its capture was "built otherwise than shipped at
	-- the click" and the games were reloaded. MPFEVER_PRESHIPSTATIONEDIT=1: shipped at the click, as in 0.7.16
	if os.getenv("MPFEVER_PRESHIPSTATIONEDIT") ~= "1" and #(r.copy.toAdd or {}) == 0 and #(r.copy.toRemove or {}) == 0 then
		local okT, con = pcall(G.preTouchesCon, r.copy)
		if okT and con then
			log("PRESHIP native build " .. tostring(r.id) .. ": a street edit at construction " .. tostring(con) .. ": shipped the usual way")
			return false
		end
	end
	local args = { n = 4, [1] = C.copy(r.copy), [2] = { __player = true }, [3] = false, [4] = true }
	-- (a computer company's build: its company, see mpfever_ai.lua)
	local aiCo = G.aiNatCo and G.aiNatCo[r.id] or nil
	if G.cmode == "separate" and not aiCo then
		local okO, nO = pcall(G.preshipOwn, args[1])
		if okO and nO > 0 then log("PRESHIP: " .. nO .. " construction(s) of the copy named for this player's company (" .. tostring(G.myCo) .. ")") end
	end
	R.translateOut("makeWorldBuildProposalCmd", args, G.rev or {})
	args = C.copy(args)
	if needsEnrich(args[1]) then
		local oke, erre = pcall(enrichEdgeObjects, args[1])
		if not oke then log("PRESHIP: edge object enrichment failed: " .. tostring(erre)) return false end
	end
	local refs = G.preRefsOf(args)
	local okS, sig = pcall(G.refSigOf, refs)
	if not okS then log("PRESHIP native build " .. tostring(r.id) .. ": what it was computed on could not be read (" .. tostring(sig) .. "): shipped the usual way") return false end
	-- (0.8.11, #316: From-Hellscream's three roads of 2026-11-14 21:27, held while the game gave way to Sascha's demolition, all
	-- released at the same step) A build computed at the click while another build of this game, still held, names the same
	-- segments or nodes: the tool computed it without that one, and the engine, applying both at their step, built it otherwise
	-- than its copy ("built otherwise than shipped at the click", a resynchronisation). Such a build is shipped the usual way (its
	-- capture once built). A build that names nothing the held ones name is shipped at the click as before. MPFEVER_PREPENDING=0:
	-- as before
	if os.getenv("MPFEVER_PREPENDING") ~= "0" then
		local okP, other = pcall(G.prePendingOverlap, r, refs)
		if okP and other then
			log("PRESHIP native build " .. tostring(r.id) .. ": names what this game's held build " .. tostring(other) .. " names, not built yet: shipped the usual way")
			return false
		end
	end
	G.oseq = G.oseq + 1
	local a = { fn = "makeWorldBuildProposalCmd", args = args, at = r.at, origin = G.me, oseq = G.oseq, uid = G.me .. ":" .. G.oseq,
		native = true, natId = r.id, co = aiCo or G.myCo, lt = G.loadId, pre = true, refs = refs, refSig = sig, preSig = G.preStreetSig(r.copy),
		ctx = (G.natCtx and G.natCtx[r.id]) or r.ctxBits, refund = G.natRefund and G.natRefund[r.id] or nil, ts = r.preTs }
	send("act", a)
	r.preshipped = a.uid
	r.preSig = a.preSig
	r.preRefs = refs
	r.refSig = sig
	G.preStats = G.preStats or { shipped = 0, same = 0, differ = 0, changed = 0 }
	G.preStats.shipped = G.preStats.shipped + 1
	log("PRESHIP native build " .. tostring(r.id) .. " shipped at the click as " .. a.uid .. " for t=" .. r.at .. " (" .. #refs .. " reference(s)) [frame " .. G.frames .. "]")
	return true
end
-- the builder, at its time, just before the tool's command goes to the engine: the same look as every other game's (G.preUsable)
G.preCleanAt = function(r)
	local okS, sig = pcall(G.refSigOf, r.preRefs)
	r.preClean = okS and sig == r.refSig
	if r.preClean then
		log("PRESHIP " .. tostring(r.preshipped) .. ": nothing it was computed on changed since the click: the others build its copy at t=" .. tostring(r.at))
	else
		log("PRESHIP " .. tostring(r.preshipped) .. ": what it was computed on changed since the click (" .. G.refDiff(r.refSig, okS and sig or tostring(sig))
			.. "): built here as the tool made it, the others wait for its capture")
	end
end
-- the capture of a build shipped at the click (a: the act the capture would ship, a.preOf its release; o: the capture): true when
-- only a confirmation goes, false when the capture goes too (marked as the capture of that copy)
G.preshipSettle = function(a, o)
	local e = a.preOf
	pcall(G.groundProbe, type(o.args) == "table" and o.args[1] or nil, e.pre, "builder")
	-- (0.8.9) a stop shipped at the click with the town numbers of a build that moves no ground: its builder's own numbers
	if type(e.preTs) == "table" then
		local moved = nil
		for _, k in ipairs({ "al", "ar", "tr", "rk", "ba", "br", "tv" }) do
			local v = type(o.ts) == "table" and tonumber(o.ts[k]) or nil
			if v ~= nil and v ~= 0 then moved = (moved and (moved .. " ") or "") .. k .. " " .. v end
		end
		if moved then
			log("PRESHIP " .. tostring(e.pre) .. ": its stop moved ground on its builder's game (" .. moved .. "), shipped as moving none: resynchronisation")
			pcall(send, "replay_failed", { uid = tostring(e.pre), why = "stop shipped at the click moved ground on its builder" })
		end
	end
	local sig = G.preStreetSig(type(o.args) == "table" and o.args[1] or nil)
	G.preStats = G.preStats or { shipped = 0, same = 0, differ = 0, changed = 0 }
	local same = sig == e.preSig and o.at == e.preAt
	if e.preClean and same then
		G.preStats.same = G.preStats.same + 1
		send("pre_done", { uid = e.pre, origin = G.me, id = e.id, at = o.at, cost = o.cost })
		log("PRESHIP " .. tostring(e.pre) .. ": built here at t=" .. tostring(o.at) .. " as shipped at the click, confirmed to the others (" .. G.preStats.same
			.. " alike, " .. G.preStats.differ .. " not, " .. G.preStats.changed .. " changed since the click)")
		return true
	end
	a.post = e.pre
	a.preClean = e.preClean == true
	if e.preClean then
		G.preStats.differ = G.preStats.differ + 1
		-- (0.8.17, #405: Flubi's station edit came out otherwise than its copy; lulei's game had not built the copy yet, got the
		-- capture first and built it: "its capture came before its time here: built from the capture". The games were alike, yet
		-- this report reloaded them. Each game that built the copy now finds the difference itself when the capture comes (form
		-- and step, see G.prePost) and reports it; a game that built the capture has nothing to report. MPFEVER_PREVERIFY=0: the
		-- builder reports it, as before)
		if G.preVerifyOn() then
			log("PRESHIP " .. tostring(e.pre) .. ": built here at t=" .. tostring(o.at) .. " otherwise than shipped at the click for t=" .. tostring(e.preAt)
				.. " (" .. tostring(sig) .. " / " .. tostring(e.preSig) .. "): its capture shipped; a game that built the copy says so")
		else
			log("PRESHIP " .. tostring(e.pre) .. ": built here at t=" .. tostring(o.at) .. " otherwise than shipped at the click for t=" .. tostring(e.preAt)
				.. " (" .. tostring(sig) .. " / " .. tostring(e.preSig) .. "): its capture shipped, resynchronisation")
			pcall(send, "replay_failed", { uid = tostring(e.pre), why = "built otherwise than shipped at the click" })
		end
	else
		G.preStats.changed = G.preStats.changed + 1
		log("PRESHIP " .. tostring(e.pre) .. ": changed since the click, its capture shipped for the others, who waited for it")
	end
	return false
end
-- the others: the copies built here (uid -> { sig, t, refused }), the copies held for their capture, what their builders said
G.preUsed = {}
G.preHeld = {}
G.preVerdict = {}
-- a copy at its time here: true when it is built now, false when this game waits for its capture (it is dropped from the queue)
G.preUsable = function(a)
	local uid = tostring(a.uid)
	if G.preVerdict[uid] == "same" then
		log("PRESHIP " .. uid .. ": its builder built it as its copy already: built here from its copy at t=" .. tostring(a.at))
		return true
	end
	local okS, sig = pcall(G.refSigOf, a.refs)
	if okS and sig == a.refSig then
		log("PRESHIP " .. uid .. ": nothing it was computed on changed since its builder's click: built here from its copy at t=" .. tostring(a.at))
		return true
	end
	log("PRESHIP " .. uid .. ": what it was computed on changed since its builder's click (" .. G.refDiff(a.refSig, okS and sig or tostring(sig)) .. "): this game waits for its capture")
	G.preHeld[uid] = a
	a.heldT = os.clock()
	for _, w in ipairs(G.natWait) do
		if w.origin == a.origin and w.id == a.natId then w.arrived = false; w.since = G.frames; w.sinceT = os.clock() end
	end
	return false
end
-- the copies of a build still in the queue here (this game behind its time): dropped
G.preDrop = function(uid)
	local keep, n = {}, 0
	for _, q in ipairs(G.nativeQueue) do
		if q.pre and tostring(q.uid) == uid then n = n + 1 else keep[#keep + 1] = q end
	end
	if n > 0 then G.nativeQueue = keep end
	return n > 0
end
-- the capture of a copy shipped at the click (its builder's game saw a change since the click, or built otherwise): true to drop it
-- (0.8.17, #405) the games that built a copy shipped at the click find a difference with its capture themselves, see
-- G.preshipSettle. MPFEVER_PREVERIFY=0: the builder reports it, as before
G.preVerifyOn = function() return os.getenv("MPFEVER_PREVERIFY") ~= "0" end
G.prePost = function(p)
	local uid = tostring(p.post)
	G.preVerdict[uid] = "capture"
	local u = G.preUsed[uid]
	if u then
		G.preUsed[uid] = nil
		if u.refused then
			log("PRESHIP " .. uid .. ": refused here, built by its builder: resynchronisation")
			pcall(send, "replay_failed", { uid = uid, why = "copy refused here, built by its builder" })
		elseif (not p.preClean or G.preVerifyOn()) and (G.preStreetSig(type(p.args) == "table" and p.args[1] or nil) ~= u.sig
			or (G.preVerifyOn() and type(u.at) == "number" and type(p.at) == "number" and p.at ~= u.at)) then
			-- (0.8.17: also a capture of a build that was not changed since the click (preClean) but landed otherwise or at another
			-- step on its builder's game: this game reports it, the builder no longer does, see G.preshipSettle)
			log("PRESHIP " .. uid .. ": built here from its copy" .. (type(u.at) == "number" and (" at t=" .. u.at) or "") .. ", its builder built otherwise"
				.. (type(p.at) == "number" and (" at t=" .. p.at) or "") .. ": resynchronisation")
			pcall(send, "replay_failed", { uid = uid, why = "copy built here, its builder built otherwise" })
		else
			log("PRESHIP " .. uid .. ": its capture came, built here from its copy already: not built again")
		end
		return true
	end
	if G.preDrop(uid) then log("PRESHIP " .. uid .. ": its capture came before its time here: built from the capture") end
	if G.preHeld[uid] then
		G.preHeld[uid] = nil
		log("PRESHIP " .. uid .. ": its capture came: built from it")
	end
	return false
end
-- its builder's engine refused the tool's command (nat_cancel with pre)
G.preCancelled = function(p)
	local uid = tostring(p.pre)
	G.preVerdict[uid] = "none"
	if G.preDrop(uid) then log("PRESHIP " .. uid .. ": not built by its builder: its copy is not built here either") end
	G.preHeld[uid] = nil
	local u = G.preUsed[uid]
	if u then
		G.preUsed[uid] = nil
		if u.refused then
			log("PRESHIP " .. uid .. ": refused by its builder's engine as here: the games agree")
		else
			log("PRESHIP " .. uid .. ": built here from its copy, refused by its builder's engine: resynchronisation")
			pcall(send, "replay_failed", { uid = uid, why = "copy built here, refused by its builder" })
		end
	end
end
-- its builder built it as its copy (with its cost, for the books)
H.pre_done = function(from, p)
	if p.origin == G.me then return end
	local uid = tostring(p.uid)
	G.preVerdict[uid] = "same"
	if type(p.cost) == "number" then pcall(toSim, "replay_cost_set", { uid = uid, cost = p.cost, at = p.at }) end
	local u = G.preUsed[uid]
	if u then
		G.preUsed[uid] = nil
		if u.refused then
			log("PRESHIP " .. uid .. ": refused here, built by its builder as its copy: resynchronisation")
			pcall(send, "replay_failed", { uid = uid, why = "copy refused here, built by its builder" })
		end
		return
	end
	-- held here for its capture (this game saw a change its builder did not see: the games differ already): built from the copy,
	-- which is what its builder built
	local h = G.preHeld[uid]
	if h then
		G.preHeld[uid] = nil
		log("PRESHIP " .. uid .. ": built by its builder as its copy: built here from it after all (this game saw a change there was not on its builder's)")
		G.nativeQueue[#G.nativeQueue + 1] = h
		pcall(nativeReceived, h)
	end
end
-- (every second) the copies whose builder never said what its engine did: a refused one reloads after 30 s
G.preTick = function()
	local nowC = os.clock()
	for uid, u in pairs(G.preUsed) do
		if nowC - (u.t or nowC) > 30 then
			G.preUsed[uid] = nil
			if u.refused then
				log("PRESHIP " .. uid .. ": refused here, nothing came from its builder in 30 s: resynchronisation")
				pcall(send, "replay_failed", { uid = uid, why = "copy refused here, no word from its builder" })
			end
		end
	end
	for uid, h in pairs(G.preHeld) do
		if nowC - (h.heldT or nowC) > 90 then G.preHeld[uid] = nil end
	end
	local n = 0
	for _ in pairs(G.preVerdict) do n = n + 1 end
	if n > 400 then G.preVerdict = {} end
end

local function shipNativeBuilds(st)
	G.outFirstSeen = G.outFirstSeen or {}
	-- (a capture held back here is not shipped yet: see expireShipIds)
	G.outWaiting = false
	for _, o in ipairs(st.out or {}) do
		if o.n > G.outSent and o.terrain then
			G.outFirstSeen[o.n] = G.outFirstSeen[o.n] or G.frames
			local okT, r = pcall(shipTerrain, o)
			if not okT then log("terrain shipping failed: " .. tostring(r)); r = "failed" end
			if r == "wait" then G.outWaiting = true; return end
			G.outSent = o.n
		elseif o.n > G.outSent then
			G.outFirstSeen[o.n] = G.outFirstSeen[o.n] or G.frames
			if o.ready == false and G.frames - G.outFirstSeen[o.n] < 30 then G.outWaiting = true; return end
			G.outSent = o.n
			G.oseq = G.oseq + 1
			if needsEnrich(o.args and o.args[1]) then
				local oke, erre = pcall(enrichEdgeObjects, o.args and o.args[1])
				if not oke then log("edge object enrichment failed: " .. tostring(erre)) end
			end
			local a = { fn = o.fn, args = o.args, at = o.at, origin = G.me, oseq = G.oseq, uid = G.me .. ":" .. G.oseq,
				native = true, paused = o.paused, co = G.myCo, cost = o.cost, ts = o.ts, lt = G.loadId }
			if G.natShipIds and #G.natShipIds > 0 then
				-- the released build that was built at this time; the ones released before it and not shipped were refused
				-- (BUILDLEAD: a build released at once lands at some step at or after the time it was released at, the first of
				-- those released and not shipped is the one, builds are applied in the order they were released in)
				local k = nil
				-- (0.6.10) several released for this time, as a road of the host's player and a stop of a computer company in test
				-- dt1: the one of the company the captured build is for (o.oco). The first was taken: the player's road, refused
				-- by the engine, and the computer company's stop was shipped as the player's company's (its cost and refund
				-- booked there on the other games, money apart). The others of this time wait for their own capture.
				-- MPFEVER_SHIPCO=0: the first, as before
				local byCo = o.oco ~= nil and os.getenv("MPFEVER_SHIPCO") ~= "0"
				for i, e in ipairs(G.natShipIds) do
					if e.at == o.at or (e.lead and e.at <= o.at) then
						k = k or i
						if not byCo then break end
						if ((G.aiNatCo and G.aiNatCo[e.id]) or G.myCo) == o.oco then k = i; break end
					end
				end
				k = k or 1
				local ek = G.natShipIds[k]
				if ek.at ~= o.at and not (ek.lead and ek.at <= o.at) then
					log("WARNING: a native build landed at t=" .. tostring(o.at) .. " instead of t=" .. tostring(G.natShipIds[k].at) .. " (desync risk)")
				end
				local keep = {}
				for i = 1, k - 1 do
					local e = G.natShipIds[i]
					if byCo and (e.at == o.at or (e.lead and e.at <= o.at)) then keep[#keep + 1] = e
					else cancelNativeBuild(e, "refused before a later build") end
				end
				a.natId = G.natShipIds[k].id
				if ek.pre then a.preOf = ek end
				if a.paused then a.pseq = G.pt.of[G.ptKey(G.me, a.natId)] end
				if ek.lead then
					a.lead = true
					G.leadStats.shipped = G.leadStats.shipped + 1
					log("BUILDLEAD native build " .. tostring(ek.id) .. " landed at t=" .. tostring(o.at) .. " (released at once at t=" .. tostring(ek.at) .. ", "
						.. ((o.at - ek.at) / STEP) .. " step(s) later; this game is at t=" .. tostring(G.clockSeen) .. ", " .. (G.frames - ek.frame) .. " frames after the release)")
				end
			if G.natCtx and G.natCtx[a.natId] then a.ctx = G.natCtx[a.natId]; G.natCtx[a.natId] = nil end
			if G.natRefund and G.natRefund[a.natId] then a.refund = G.natRefund[a.natId]; G.natRefund[a.natId] = nil end
			-- (a build of a game company, see mpfever_ai.lua: the other games build it for that company)
			if G.aiNatCo and G.aiNatCo[a.natId] then a.co = G.aiNatCo[a.natId]; G.aiNatCo[a.natId] = nil end
				local rest = keep
				for i = k + 1, #G.natShipIds do rest[#rest + 1] = G.natShipIds[i] end
				G.natShipIds = rest
			end
			-- (0.7.3: a build shipped at the click: built as its copy, a confirmation goes instead of the capture, see G.preshipSettle)
			local preDone = false
			if a.preOf then
				local okP, r = pcall(G.preshipSettle, a, o)
				preDone = okP and r == true
				if not okP then log("PRESHIP: " .. tostring(r)) end
				a.preOf = nil
			end
			if not preDone then send("act", a) end
			-- (0.6: to the game options' modules that keep a copy of the players' builds, see G.featNativeAct)
			-- (a build shipped ahead too: this game's modules hear it once, here, from its capture)
			if G.featOn then pcall(G.featNativeAct, a) end
			G.builtAt = math.max(G.builtAt or -1, o.at)
			if not preDone then log("native build shipped " .. a.uid .. " (built here at t=" .. o.at .. ", the other games build it at the same time) [frame " .. G.frames .. "]") end
			-- ((0.8.11, #150) the builder's ground under a build shipped the usual way too, see G.groundProbe)
			if not preDone and a.post == nil then pcall(G.groundProbe, type(o.args) == "table" and o.args[1] or nil, a.uid, "builder") end
		end
	end
end

-- (0.7.13, #168: lukas' game, 2026-11-08 22:26) A player's action is stamped 10 steps ahead at x2 (22 while another game leads with
-- a tool), a pause comes 8 steps ahead (4 + 2 x speed): every action made in the last steps before a pause is for a step after the
-- pause point, and waits in the simulation's queue while the game stands. Philipp coloured 8 vehicles so, then sold them in the
-- pause: the paused sale was applied at once in its turn, before the colours; lukas' paused builds took the vehicles' ids, and after
-- the pause the colours went on track segments ("HasComponent(cmd.entity, Color)", the game stopped). The same on every game, no
-- desync: an order turned round. A paused action now first applies its player's earlier actions still waiting in the queue, in the
-- queue's order, in its own turn and at its time, on every game: a player's messages reach every game in the order it made them,
-- so every queue holds the same ones before its paused action and its turn. The simulation picks them (SIM.ptPull, after every
-- queue event this interface sent before), the interface applies them by the paused path, each out of the queue in the same command
-- list (SIM.unqueue). Nothing is asked when this game knows of no such action (G.pullNeeded: its copy of the simulation's queue and
-- the queue events not shown there yet, G.qLedger): every other paused action goes in the same frame as before.
-- MPFEVER_PTPULL=0: the paused action at once, its player's earlier actions at their step, as before (logged)
G.ptPullOn = os.getenv("MPFEVER_PTPULL") ~= "0"
-- a queue event sent to the simulation (queueLocal), noted until this interface's copy of its state shows it queued or applied
G.pullNote = function(a)
	local dk = doneKey(a)
	if dk and a.kind ~= "hash" and a.origin then
		G.qLedger[dk] = { uid = a.uid, origin = a.origin, ep = a.ep, oseq = a.oseq, kind = a.kind, fn = a.fn, native = a.native,
			args = (a.fn == "makeScriptingSendEventCmd" and type(a.args) == "table") and { [3] = a.args[3] } or nil }
	end
end
-- (every frame, with the copy of the simulation's state: by its word only, no time taken for granted)
G.pullPrune = function(st)
	if next(G.qLedger) == nil and next(G.pulledDk) == nil then return end
	local inQ, done = {}, (type(st) == "table" and st.doneUid) or {}
	for _, x in ipairs((type(st) == "table" and st.q) or {}) do local k = doneKey(x); if k then inQ[k] = true end end
	for k, _ in pairs(G.qLedger) do if inQ[k] or done[k] then G.qLedger[k] = nil end end
	for k, _ in pairs(G.pulledDk) do if done[k] and not inQ[k] then G.pulledDk[k] = nil end end
end
-- does p's player have an earlier action in this simulation's queue? (each one is in the copy of its queue, or still noted)
G.pullNeeded = function(p)
	for _, e in pairs(G.qLedger) do if SIM.pullable(e, p) then return true end end
	for _, x in ipairs(G.simQ or {}) do
		local k = doneKey(x)
		if not (k and G.pulledDk[k]) and SIM.pullable(x, p) then return true end
	end
	return false
end
-- true: the paused action a waits (its player's earlier actions first). Called when its turn has come (or it needs none): the
-- simulation is asked for them once (G.pull, one paused action at a time), they go first by the paused path in their order, then a
-- goes as before. A simulation that never answers: a goes after 600 frames without them (desync risk)
G.pullHold = function(a, now)
	if a.pullOf or a.pullDone or not a.paused or a.native or a.kind == "hash" or a.fn == "mpfCoJoin" or a.origin == nil then return false end
	if not G.ptPullOn then
		if not a.orderLogged and G.pullNeeded(a) then
			a.orderLogged = true
			log("ORDER: paused action " .. tostring(a.uid) .. " goes before earlier action(s) of " .. tostring(a.origin) .. " still waiting for their step (MPFEVER_PTPULL=0)")
		end
		return false
	end
	local P = G.pull
	if P == nil then
		-- (MPFEVER_PTPULLFAST=0, diagnostic: the simulation is asked every time)
		if os.getenv("MPFEVER_PTPULLFAST") ~= "0" and not G.pullNeeded(a) then a.pullDone = true; return false end
		G.pullN = (G.pullN or 0) + 1
		P = { uid = a.uid, tok = tostring(G.me) .. "/" .. tostring(G.epoch) .. "/" .. G.pullN, frame = G.frames, state = "asked", left = 0 }
		G.pull = P
		-- (the game stands at a's time from now on until a is applied, see runPausedActions: the session may be resumed meanwhile)
		if G.holdAt == nil or G.holdAt > a.at then G.holdAt = a.at; toSim("pause_at", { at = a.at }) end
		toSim("pt_pull", { origin = a.origin, uid = a.uid, ep = a.ep, oseq = a.oseq, tok = P.tok })
		return true
	end
	if P.uid ~= a.uid then return true end
	if P.state == "asked" then
		local s = G.simPulled
		if type(s) == "table" and s.tok == P.tok then
			local list = type(s.list) == "table" and s.list or {}
			toSim("pt_pull_done", { tok = P.tok })
			if #list == 0 then G.pull = nil; a.pullDone = true; return false end
			local names = {}
			-- (0.9.4: they go in a's turn, also past a checkpoint held by a later join, see G.turnBeforeJoins)
			local okT, turnA = pcall(G.actTurn, a)
			for i, x in ipairs(list) do
				local c = C.copy(x)
				c.pullDk, c.origAt, c.at, c.paused, c.pullOf = doneKey(x), x.at, a.at, true, a.uid
				c.pullTurn = okT and type(turnA) == "number" and turnA or nil
				-- (before a, in their order, see before)
				c.oseq = (tonumber(a.oseq) or 0) - 1 + i / (#list + 1)
				G.pullAdd[#G.pullAdd + 1] = c
				names[#names + 1] = tostring(x.uid) .. " " .. tostring(x.fn) .. " for t=" .. tostring(x.at)
			end
			P.left, P.state = #list, "applying"
			log("ORDER: paused action " .. tostring(a.uid) .. " of " .. tostring(a.origin) .. ": its " .. #list .. " earlier action(s) still waiting for their step go first, in its turn at t="
				.. tostring(a.at) .. ": " .. table.concat(names, ", "):sub(1, 400))
		elseif G.frames - P.frame > 600 then
			log("ORDER: no answer of the simulation for " .. tostring(a.uid) .. " in 600 frames: applied without its player's earlier actions (desync risk)")
			toSim("pt_pull_done", { tok = P.tok })
			G.pull = nil; a.pullDone = true
			return false
		end
		return true
	end
	if P.left > 0 or G.pausedCreating then return true end
	G.pull = nil; a.pullDone = true
	return false
end
-- an action taken out of the queue handed to the engine now (runPausedActions): out of the simulation's queue in the same command
-- list, with its own stamp again (its creation key stays V/L<uid>@<its stamp>, as without the pull, see executeActionOnce)
G.pullApplied = function(a)
	if a.pullDk then
		toSim("unqueue", { dk = a.pullDk })
		G.pulledDk[a.pullDk] = true
		G.qLedger[a.pullDk] = nil
	end
	a.at = a.origAt
	if G.pull and G.pull.uid == a.pullOf then G.pull.left = G.pull.left - 1 end
end
-- (a measure only) a paused build applied in its turn while its player has earlier actions waiting for their step: not reordered (a
-- build keeps its turn), logged once
G.pullBuildLog = function(b, origin, id, seq)
	if type(b) ~= "table" or b.orderLogged or origin == nil or b.fn == "mpfCoJoin" then return end
	if G.pullNeeded({ origin = origin, ep = math.huge, oseq = math.huge }) then
		b.orderLogged = true
		log("ORDER: paused build " .. tostring(id) .. " of " .. tostring(origin) .. " turn " .. tostring(seq) .. " while " .. tostring(origin)
			.. " has earlier action(s) waiting for their step (not reordered)")
	end
end

local function runPausedActions()
	-- (0.8.17, #390: the waits for the engine do not run out while the host's save runs, see G.saveBusyOn)
	local saving = G.saveBusyNow and G.saveBusyNow() or false
	local natAt = nativeHoldAt()
	if #G.pendingPaused == 0 and natAt == nil then
		if G.holdAt then
			G.holdAt = nil
			if not G.session.pauseAt then toSim("resume", {}) end
		end
		return
	end
	local now = gameTime()
	local minAt = natAt
	for _, a in ipairs(G.pendingPaused) do
		-- (an action waiting for its turn holds the game at its time too, as a paused build does: the session may be resumed meanwhile)
		-- (0.7.13, #168: and a paused action whose player's earlier actions are applied before it, and those actions, see G.pullHold)
		local pulling = a.pullOf ~= nil or (G.pull ~= nil and G.pull.uid == a.uid)
		if (a.at > now or (pulling and a.at <= now) or (a.at == now and G.actTurn(a) ~= nil)) and (minAt == nil or a.at < minAt) then minAt = a.at end
	end
	if minAt and G.holdAt ~= minAt then
		G.holdAt = minAt
		toSim("pause_at", { at = minAt })
	end
	-- (or standing at the native stop point: the game stands there at its speed, see pacing. Applied at speed 0 only, the paused
	-- actions waited for ever there: a session with companies, whose host's rules go in their turn at the start, never ran, 0.5.10)
	if gameSpeed() ~= 0 and not (G.nstopOk() and G.lastStopAt and now >= G.lastStopAt) then return end
	local keep = {}
	table.sort(G.pendingPaused, before)
	-- An action that creates something (a vehicle, a line) is known to the later actions only once the engine has answered,
	-- a frame later: until then the actions after it wait, in their order. A vehicle bought and assigned to a line at once in a
	-- pause had its assignment skipped on the other games, which then all reloaded (issue #36). (At most 600 frames.)
	local creating = G.pausedCreating ~= nil and G.frames - G.pausedCreating.frame < 600
	if not creating then G.pausedCreating = nil end
	-- A checkpoint waits while a player's join is under way here (G.coBusy) or due and still gathering in the native queue: its
	-- hash reads this game's copy of the registry, which shows the join only once the simulation applied it and the interface
	-- read it back. The first check after a resynchronisation was taken on one game before its registry showed the two joins and
	-- on the other after: a false "companies" difference. The actions after it wait with it (they would change what it reads).
	-- MPFEVER_COHASHWAIT=0: as before.
	local joining = false
	if os.getenv("MPFEVER_COHASHWAIT") ~= "0" then
		joining = G.coBusy ~= nil
		for _, q in ipairs(G.nativeQueue) do if q.fn == "mpfCoJoin" and q.at <= now then joining = true end end
	end
	-- (0.7.0) A checkpoint also waits for the engine's answer to every paused action this game handed it before: in a pause the
	-- engine applies a command at its next swap of the command list (every 200 ms), so a line renamed just before a checkpoint
	-- (by a player, or by Auto Line Namer's host-only renames) was already renamed in one game's hash and not yet in the other's:
	-- a "lines" difference that healed by itself at the next check (the 20:37 replay of 2026-11-04, twice). At most 600 frames.
	-- MPFEVER_PAUSEDANSWER=0: as before
	local answering = false
	if os.getenv("MPFEVER_PAUSEDANSWER") ~= "0" then
		G.pausedOut = G.pausedOut or {}
		for uid, fr in pairs(G.pausedOut) do
			if G.frames - fr < 600 then answering = true else G.pausedOut[uid] = nil end
		end
	end
	-- (0.7.13, #168) while a paused action's player's earlier actions are applied before it (G.pull, see G.pullHold), the actions
	-- after it, or after a checkpoint due meanwhile, wait; that action and those it applies first go on
	local pullWait = false
	-- (0.9.4, #437 #438: the actions after a checkpoint held by a company join only, see G.turnBeforeJoins)
	local joinOnly = false
	for _, a in ipairs(G.pendingPaused) do
		if a.kind == "hash" and joining and a.at <= now and not creating then
			creating = true
			joinOnly = true
			if G.coHashWaitLogged ~= a.n then G.coHashWaitLogged = a.n; log("checkpoint " .. tostring(a.n) .. " waits for a company join under way here") end
		end
		if a.kind == "hash" and answering and a.at <= now and not creating then
			creating = true
			if G.ansHashWaitLogged ~= a.n then G.ansHashWaitLogged = a.n; log("checkpoint " .. tostring(a.n) .. " waits for the engine's answer to the paused actions before it") end
		end
		-- (0.8.17, #390) nor while a native replay of the pause is still in the engine's hands, or this game's save runs: it would
		-- read the world without it (Eier's warehouse, replayed during the host's save: "townBuildings" apart). At most 3600 frames
		if a.kind == "hash" and a.at <= now and not creating and G.saveBusyOn and G.saveBusyOn() and (saving or (G.replayOut or 0) > 0 or G.frames < (G.replayQuiet or 0)) then
			a.engWait = a.engWait or G.frames
			if G.frames - a.engWait < 3600 then
				creating = true
				if G.engHashWaitLogged ~= a.n then G.engHashWaitLogged = a.n; log("checkpoint " .. tostring(a.n) .. " waits for the engine (" .. (saving and "the save under way" or "a replay in its hands") .. ")") end
			end
		end
		-- (0.7.13, #168) nor while a paused action's player's earlier actions are applied before it: it would read half of them
		if a.kind == "hash" and G.pull and a.at <= now and not creating and not pullWait then
			pullWait = true
			if G.pullHashLogged ~= a.n then G.pullHashLogged = a.n; log("checkpoint " .. tostring(a.n) .. " waits for the actions applied before a paused action, in their player's order") end
		end
		-- (in its turn among the paused builds and actions, see G.actTurn; not while a build before it is still being handed to the
		-- engine here, a stop's replay is several commands)
		-- (0.7.13: an action applied before a paused action of its player goes in that action's turn, which has come, see G.pullHold)
		local turn = nil
		if a.pullOf == nil then turn = G.actTurn(a) end
		-- (0.9.3, #447: nor while a replay's command is still unanswered, see G.replayPendingBusy)
		local busy = (turn or a.pullOf) and ((G.replayOut or 0) > 0 or G.frames < (G.replayQuiet or 0) or G.stopsAfterBusy ~= nil or (G.replayPendingBusy ~= nil and G.replayPendingBusy()))
		-- (0.9.4, #437 #438) a checkpoint held by a company join only: an action whose turn comes before every join's goes all the same
		local held = creating and not (joinOnly and G.turnBeforeJoins(turn or a.pullTurn, now))
		local go = a.at <= now and not held and turn ~= false and (turn == nil or (not busy and G.ptMayGo(turn))) and not (a.pullOf and busy)
			and not (pullWait and a.pullOf == nil and not (G.pull ~= nil and G.pull.uid == a.uid))
		-- (0.7.13, #168: its player's earlier actions still in the queue first, see G.pullHold; an error there: as before)
		if go then
			local okH, hold = pcall(G.pullHold, a, now)
			if not okH then
				if not G.pullErrLogged then G.pullErrLogged = true; log("ORDER: " .. tostring(hold) .. " (applied without its player's earlier actions)") end
				if G.pull and G.pull.uid == a.uid then G.pull = nil end
				a.pullDone = true
			elseif hold then
				go, pullWait = false, true
			end
		end
		if go then
			if turn then G.ptDone(turn) end
			if a.at < now then log("paused action " .. tostring(a.uid) .. " for t=" .. tostring(a.at) .. " applied at " .. now .. " (desync risk)") end
			if a.pullOf then
				local okP, errP = pcall(G.pullApplied, a)
				if not okP then log("ORDER: " .. tostring(errP)) end
			end
			if a.kind == "hash" then
				local okA, auth = pcall(authValues, G.co)
				-- (the turns of the pause applied here: a host's value taken at another turn is no correction, see H.auth)
				if okA and type(auth) == "table" and G.ptOn and G.pt.seen then auth.ptd = G.pt.done end
				G.authOwn = G.authOwn or {}
				G.authOwn[a.n] = okA and auth or nil
				-- (0.7.11, #147) the host's values for this paused checkpoint that came before it: applied now
				if G.authEarly then
					local e = G.authEarly[a.n]
					for k, _ in pairs(G.authEarly) do if k <= a.n then G.authEarly[k] = nil end end
					if e and okA then pcall(H.auth, "early", e) end
				end
				-- (with the turns this game has applied in the pause: a game a turn behind the others is not compared, see the launcher)
				local nameSync = K.nameSyncOn()
				if nameSync then R.nameCollect = {} end
				SDUMP.forceWorld = a.world == true
				send("sync_hash", { n = a.n, parts = simHash(G.simTerrainSig, G.co, a.n, G.simBuildIds, now), cost = 0, auth = okA and auth or nil,
					ptd = (G.ptOn and G.pt.seen) and G.pt.done or nil })
				SDUMP.forceWorld = nil
				if nameSync then
					local col = R.nameCollect
					R.nameCollect = nil
					local list = col and next(col) ~= nil and R.nameChanges(col) or nil
					if list then send("namesync", { n = a.n, list = list }) end
				end
			elseif a.fn == "mpfCoJoin" or coIsLoanEvent({ co = G.co }, a) then
				toSim("co_apply", a)
			else
				if C.makesProposal(a.fn) then
					local okg, sig = pcall(C.buildSig, a.fn == "makeWorldBuildProposalCmd" and type(a.args) == "table" and a.args[1] or nil)
					toSim("replaying", { sig = okg and sig or nil, nots = true })
				end
				-- paused: the engine answers in a callback, a frame later; the result is reported then
				-- (another player's change of the world: a build held here was computed before it, see G.restale)
				if a.origin ~= G.me and G.isWorldAct(a) then G.worldFrame = G.frames end
				local creates = (a.fn == "makeVehicleBuyCmd" or a.fn == "makeLineCreateCmd") and os.getenv("MPFEVER_OLDPAUSED") ~= "1"
			-- (0.8.17, #394: AndisPC's town transit mod replaced street pieces one after the other in a pause, each build made on
			-- his game once the one before it was applied: the engine gave the freed number of a removed piece to the new one, and
			-- the next build's node configurations named it. Replayed in one frame, the builds after the first were looked at before
			-- the first was applied (C.staleNodeConfig: "taken away by an earlier build at this time"): 9 refused on every game,
			-- AndisPC's included, and the games drifted after. A script's street build of a pause now waits for the engine's
			-- answer to the one before it, as a purchase does, and is looked at on the world as it is then. MPFEVER_PAUSEDBUILDSEQ=0:
			-- in one frame, as before)
			if not creates and a.fn == "makeWorldBuildProposalCmd" and type(a.args) == "table" and type(a.args[1]) == "table"
				and type(a.args[1].streetProposal) == "table" and os.getenv("MPFEVER_PAUSEDBUILDSEQ") ~= "0" then creates = true end
				if creates then
					G.pausedCreating = { uid = a.uid, frame = G.frames }
					creating = true
					joinOnly = false
				end
				-- (0.6) what the game options' modules keep of it, before its references are translated (see G.featPausedAct)
				local featDg = nil
				if G.featOn then
					local okD, dg = pcall(G.featDigests, a)
					if okD then featDg = dg end
				end
				if G.pausedOut then G.pausedOut[tostring(a.uid)] = G.frames end
				-- (0.7.7, issue #133: the rebuilt form's signature goes to the simulation before the command, see C.rebuiltSig)
				C.rebuiltSigHook = function(sig) toSim("replay_sig", { sig = sig }) end
				withActor(PL(a), executeAction, a, O.sendCommand, true, G.bind, function(r)
					if G.pausedOut then G.pausedOut[tostring(a.uid)] = nil end
					if G.pausedCreating and G.pausedCreating.uid == a.uid then G.pausedCreating = nil end
					-- (the replay counted above went to the engine by itself, not through replaySend: its count is used here. A
					-- refused or unreplayable one builds nothing, the simulation is told: else, in a pause (the same game time for
					-- minutes), the counts added up and the player's own next build was taken as a replay and never shipped, a
					-- station on one game only. MPFEVER_PAUSEDUNUSED=0: as before)
					if C.makesProposal(a.fn) and os.getenv("MPFEVER_PAUSEDUNUSED") ~= "0" then
						if (G.replayCounted or 0) > 0 then G.replayCounted = G.replayCounted - 1 end
						if not r.success then pcall(toSim, "replay_unused", {}) end
					end
					r.at = now
					r.answered, r.returned = nil, nil
					-- (0.7.13, #148: a refused purchase says whether the money was why, see C.buyWhy)
					log("paused action " .. tostring(r.uid) .. " " .. tostring(r.fn) .. " at t=" .. tostring(now) .. " -> " .. (r.success and "OK" or "REFUSED")
						.. ((a.fn == "makeVehicleBuyCmd" and not r.success and r.price) and C.buyNote(r) or ""))
					-- (0.6) the game options' modules hear it in the simulation as the actions it applies (every game applies the paused
					-- actions in the same turns, at the same game time; nothing while no option is on)
					if G.featOn then pcall(G.featPausedAct, a, r, featDg) end
					if r.created then G.rebind(r.created.key, r.created.e); toSim("bind", r.created) end
					-- (0.6.11, #122: a depot toll paid in a pause, kept by the simulation, see SIM.noteDepotToll)
					if r.toll then toSim("depot_toll", r.toll) end
					G.resultsSeen[tostring(r.uid) .. "@" .. tostring(r.at)] = true
					C.appendFile(C.DIR .. BS .. "results.log", C.line("result", r))
					if r.created then C.appendFile(C.DIR .. BS .. "bindings.log", r.created.key .. " " .. tostring(r.created.e) .. NL) end
					G.reportResult(r)
				end)
				C.rebuiltSigHook = nil
				-- (a checkpoint after it in this same frame waits too, see answering above)
				if G.pausedOut and G.pausedOut[tostring(a.uid)] ~= nil then answering = true end
			end
		else
			keep[#keep + 1] = a
		end
	end
	-- (0.7.13: the actions a paused action applies first, from the next frame on, see G.pullHold)
	if G.pullAdd and #G.pullAdd > 0 then
		for _, x in ipairs(G.pullAdd) do keep[#keep + 1] = x end
		G.pullAdd = {}
	end
	G.pendingPaused = keep
end

-- ================================================================== autotest scenario (MPFever.exe --autotest)
-- Builds like a player would (playerInitiated commands, the path the native tools take): a road from a dead end, a
-- second road from the new node, a bus stop on the second road. The other games must replicate everything.

local AUTO = { running = false, results = {}, points = {} }

local function vec(p) return api.type.Vec3f.new(p.x, p.y, p.z) end
local function pos3(v) return { x = v.x, y = v.y, z = v.z } end

local function groundZ(x, y, fallback)
	local z = nil
	pcall(function() z = api.engine.terrain.getBaseHeightAt(api.type.Vec2f.new(x, y)) end)
	if type(z) ~= "number" then pcall(function() z = api.engine.terrain.getHeightAt(api.type.Vec2f.new(x, y)) end) end
	return type(z) == "number" and z or fallback
end

-- dead ends of the street network, in a deterministic order (same save = same ids for these)
local function deadEnds()
	local list, edgeOf = {}, {}
	for n, segs in pairs(api.engine.system.streetSystem.getNode2SegmentMap() or {}) do
		local k = 0
		pcall(function() k = #segs end)
		if k == 1 then
			local e = segs[1]
			local c = api.engine.getComponent(e, api.type.ComponentType.BASE_EDGE)
			if c and c.type == 0 and c.roadTemplate and c.roadTemplate ~= "" then
				list[#list + 1] = n
				edgeOf[n] = { e = e, other = (c.node0 == n) and c.node1 or c.node0, c = c }
			end
		end
	end
	table.sort(list)
	return list, edgeOf
end

local function nodePosition(n)
	-- (0.8.9: a node an earlier build took away is no error: nil, the scenario goes on. The upgrade burst stopped on one,
	-- "Invalid entity", the full autotest run c89ub)
	local ok, c = pcall(api.engine.getComponent, n, api.type.ComponentType.BASE_NODE)
	return ok and c and pos3(c.position) or nil
end

local function autoFinish()
	-- (0.7.13, test: a scenario that goes on after a scenario it ran, see H.pauseorder; nil in every other one)
	if AUTO.chain then local f = AUTO.chain; AUTO.chain = nil; return f() end
	AUTO.running = false
	G.autoPoints = G.autoPoints or {}
	for _, q in ipairs(AUTO.points) do G.autoPoints[#G.autoPoints + 1] = q end
	send("autotest_done", { role = C.ROLE, results = AUTO.results, points = AUTO.points })
end

local function buildMatrixProposal(o, n, pn, a)
	local sp = api.type.SimpleProposal.new()
	local ssp = sp.streetProposal
	local nodeId = -1
	local edgeId = o.sharedIds and -2 or -1
	local ne = api.type.NodeAndEntity.new()
	ne.entity = nodeId
	local bn = ne.comp
	bn.position = vec(a)
	ne.comp = bn
	local list = {}
	if not o.noEdge then
		local e = api.type.SegmentAndEntity.new()
		e.entity = edgeId
		e.type = 0
		local c = e.comp
		if o.tlanes then
			local lanes = C.templateLanes(o.tmpl.roadTemplate)
			if not lanes then error("no template lanes for " .. tostring(o.tmpl.roadTemplate)) end
			c.laneConfigs = lanes
		elseif o.lanesWire then
			local src = api.engine.getComponent(o.cloneOf, api.type.ComponentType.BASE_EDGE)
			local wire = C.copy(C.marshal(src.laneConfigs))
			c.laneConfigs = C.rebuildLanes(wire)
		elseif o.lanes then
			local src = api.engine.getComponent(o.cloneOf, api.type.ComponentType.BASE_EDGE)
			c.laneConfigs = src.laneConfigs
			if o.decor then c.edgeDecorations = src.edgeDecorations end
			if o.dist then c.distance = src.distance end
		end
		c.node0 = n
		c.node1 = nodeId
		local t = { x = a.x - pn.x, y = a.y - pn.y, z = a.z - pn.z }
		c.tangent0 = vec(t)
		c.tangent1 = vec(t)
		c.type = 0
		c.typeIndex = -1
		if o.positions then
			c.position0 = vec(pn)
			c.position1 = vec(a)
		end
		if o.template then
			c.roadTemplate = o.tmpl.roadTemplate
			c.roadStyle = o.tmpl.roadStyle
		end
		if o.roadType then c.roadType = o.tmpl.roadType end
		e.comp = c
		if o.street then
			local se = e.streetEdge
			se.precedenceNode0 = 2
			se.precedenceNode1 = 2
			e.streetEdge = se
		end
		if o.owner then
			local po = e.playerOwned
			if po == nil then po = C.newOf("PlayerOwned") end
			po.player = api.engine.util.getPlayer()
			e.playerOwned = po
		end
		list[1] = e
	end
	if o.stop and #list > 0 then
		local sc = list[1].comp
		sc.objects = { { -400000000, o.stopLeft and 0 or 1 } }
		list[1].comp = sc
	end
	ssp.nodesToAdd = { ne }
	if #list > 0 then ssp.edgesToAdd = list end
	if o.stop then
		local so = api.type.SimpleStreetProposal.EdgeObject.new()
		so.edgeEntity = o.stopEdge
		so.param = 0.5
		so.oneWay = false
		so.left = false
		so.model = o.stop
		if o.stopNoOwner then so.playerEntity = -1 else so.playerEntity = api.engine.util.getPlayer() end
		if o.stopLeft then so.left = true end
		so.name = "MPF stop"
		ssp.edgeObjectsToAdd = { so }
	end
	sp.streetProposal = ssp
	return sp
end

local function matrixPlace(k)
	local ends, edgeOf = deadEnds()
	local n = ends[(k * 37) % #ends + 1]
	local info = edgeOf[n]
	local pn, po = nodePosition(n), nodePosition(info.other)
	local dx, dy = pn.x - po.x, pn.y - po.y
	local len = math.sqrt(dx * dx + dy * dy)
	dx, dy = dx / len, dy / len
	local a = { x = pn.x + dx * 40, y = pn.y + dy * 40 }
	a.z = groundZ(a.x, a.y, pn.z)
	return n, info, pn, a
end

-- Upgrade scenario: the ENGINE makes the proposal (replaceSegment = the street upgrade tool), the originator applies it
-- as a player build; the other games must rebuild it from what is shipped.
local function playerContext()
	local c = api.type.Context.new()
	c.checkTerrainAlignment = false
	-- (the tools' proposals are cleaned up before they are applied; a scripted one cleaned at apply time gets node configurations the
	-- replays cannot know of: MPFEVER_CLEANUP=1 to test that)
	c.cleanupStreetGraph = os.getenv("MPFEVER_CLEANUP") == "1"
	c.gatherBuildings = false
	if os.getenv("MPFEVER_CTXMATCH") then c.checkTerrainAlignment = true; c.gatherBuildings = true end
	c.gatherFields = true
	c.player = api.engine.util.getPlayer()
	return c
end

-- Line scenario: a new line with the stops of an existing line, then a vehicle bought and assigned to it
local function uiRequest(fn, margs)
	R.translateOut(fn, margs, G.rev)
	AUTO.reqId = (AUTO.reqId or 0) + 1
	C.appendFile(C.DIR .. BS .. "ui.log", C.line("act_req", { tok = "auto-" .. C.ROLE, id = AUTO.reqId, fn = fn, args = margs }))
end

local function neutraliseEmissions()
	-- (0.6.9) the towns' sensitivities to pollution, noise and traffic are the game's (the difficulty's: "on Very Hard my towns have
	-- no problem with fog and noise"), also in a savegame where an earlier MPFever had set them to 0: these ratings are now the
	-- same on every game (2 x 40 min at x4, shared and separate modes, ratings from 0.72 to 0.97, identical)
	-- MPFEVER_TOWNEMISSIONS=0: their effect on the growth of the towns removed, as before (they came from engine computations
	-- made in parallel, not the same on every game then)
	if os.getenv("MPFEVER_TOWNEMISSIONS") ~= "0" then
		local m = 0
		api.engine.forEachEntityWithComponent(function(town)
			m = m + 1
			O.sendCommand(O.event("", "Towns", "resetTownRatingSensitivity", { townEntity = town }))
		end, api.type.ComponentType.TOWN)
		log("pollution, noise and traffic sensitivity: the game's (difficulty) for " .. m .. " towns")
		return
	end
	local n = 0
	api.engine.forEachEntityWithComponent(function(town)
		n = n + 1
		for _, rating in ipairs({ "pollution", "noise", "traffic_congestion" }) do
			O.sendCommand(O.event("", "Towns", "setTownRatingSensitivity", { townEntity = town, rating = rating, sensitivity = 0 }))
		end
	end, api.type.ComponentType.TOWN)
	log("pollution, noise and traffic sensitivity set to 0 for " .. n .. " towns")
end

local function fileSize(name)
	local f = C.IO.open(C.DIR .. BS .. name, "rb")
	if not f then return 0 end
	local n = f:seek("end")
	f:close()
	return n or 0
end

-- This GUI half starts with the game, and again after a resynchronisation (the host's savegame loaded here): what the
-- files already hold belongs to the previous game state, and the savegame's script state holds the host's records.
local function resumeAfterLoad(state)
	-- (the names of the savegame as every game loaded it, for the checks made in a pause, see R.nameSeed)
	pcall(R.nameSeed, not K.nameSyncOn())
	-- (0.8, MPFEVER_NOWAIT, at every start: the settings are not known yet when this file is loaded; 0.7.3: and the other parts of
	-- « several players building », MPFEVER_NOSTOP, see G.featureOn; research switches of the environment since 0.7.13)
	G.nostopOn = os.getenv("MPFEVER_NOSTOP") ~= "0"
	G.gateWanted = G.featureOn("MPFEVER_NOWAIT")
	G.preshipWanted = G.featureOn("MPFEVER_PRESHIP")
	G.leadAckOn = G.featureOn("MPFEVER_LEADACK")
	G.standLogOn = os.getenv("MPFEVER_STANDLOG") == "1"
	G.heldNotPausedOn = G.featureOn("MPFEVER_HELDNOTPAUSED")
	-- (0.7.4: vehicles and lines at the click, see G.ACT_LEAD_FNS)
	G.actLeadOn = os.getenv("MPFEVER_ACTLEAD") == "1"
	if G.actLeadOn then log("vehicles and lines at the click: on (a player buying vehicles or editing a line leads, its commands are stamped close)") end
	if G.nostopOn then log("several players building without stopping: on (MPFEVER_NOSTOP)") end
	if G.gateWanted then log("no wait: on (once another player's build is handed to the engine, this game does not wait for its answer)") end
	if G.preshipWanted then log("builds shipped at the click: on (a held build goes to the others at once and is checked at its time on every game)") end
	if G.leadAckOn then log("lead acknowledged: on (a game that leads runs ahead of another only as far as that game's stamps leave room)") end
	-- (0.7.0, diagnostic: the models this game knows; a game of other DLCs or mods knows another number)
	pcall(function()
		local n = 0
		for _ in pairs(api.res.modelRep.getAll()) do n = n + 1 end
		log("models known to this game: " .. n)
	end)
	-- the game time of the savegame loaded now (the session's start, or the host's game of a resynchronisation): the acts stamped
	-- later cannot be in it (see G.alreadyBuilt)
	pcall(function() G.loadT = gameTime() end)
	-- (and the resynchronisation it came from, when it did: read below from the launcher's order to load)
	G.loadId = nil
	-- records of the savegame's script state (an earlier session, or the host's): never shipped or reported again
	local st = state:get() or {}
	for _, o in ipairs(st.out or {}) do if o.n > G.outSent then G.outSent = o.n end end
	G.outTold = nil
	-- (a savegame made without a lobby: its builds are kept again until the launcher says « solo », see H.solo)
	if st.solo then toSim("solo", { on = false }) end
	-- (keyed by uid and game time: uids start again at 1 in every session, an old record must not hide a new one)
	for _, r in ipairs(st.results or {}) do G.resultsSeen[tostring(r.uid) .. "@" .. tostring(r.at)] = true end
	if type(st.hash) == "table" then G.hashSent = st.hash.n end
	-- the native module keeps counting released builds as long as the game runs (also across a session left for the main menu)
	pcall(function()
		local f = C.IO.open(C.DIR .. BS .. "native_ctl.txt", "rb")
		if not f then return end
		local s = f:read("*a") or ""
		f:close()
		for n in s:gmatch("release (%d+)") do
			n = tonumber(n)
			if n and n > G.natReleased then G.natReleased = n end
		end
	end)
	-- first start of this game in the session: everything the launcher wrote so far is for it
	if fileSize("started.txt") == 0 then
		-- (loaded from the main menu by MPFever's order: the resynchronisation's or the lobby start's number, written by the
		-- launcher for this load only, see G.alreadyBuilt)
		pcall(function()
			local f = C.IO.open(C.DIR .. BS .. "load_id.txt", "rb")
			if not f then return end
			local s = f:read("*a") or ""
			f:close()
			G.loadId = tonumber(s:match("%d+"))
			if G.loadId then log("loaded from the main menu: savegame of resynchronisation " .. G.loadId) end
			-- (0.8.3: a player who joins starts a game of its own and reads everything its launcher received since it joined,
			-- builds made before the host saved included: LauchusMaximus, 2026-11-11, built Knight-HD's 13 streets of #64 and his
			-- street of #65 a second time after resynchronisation 3's load, new entity ids on that game only, then the people
			-- and the vehicles apart and resynchronisation 4. The first read leaves them out as after a resynchronisation's load,
			-- see G.staleDrop; MPFEVER_STALEJOIN=0: as before)
			if G.loadId and os.getenv("MPFEVER_STALEDROP") ~= "0" and os.getenv("MPFEVER_STALEJOIN") ~= "0" and type(G.loadT) == "number" then
				G.staleBefore, G.staleLid = G.loadT, G.loadId
			end
			local w = C.IO.open(C.DIR .. BS .. "load_id.txt", "wb")
			if w then w:close() end
		end)
		C.appendFile(C.DIR .. BS .. "started.txt", "1")
		return
	end
	G.inOff = fileSize("in.log")
	-- A resynchronisation: what the launcher wrote after its order to load (resync_load) is for the game loaded now, although it
	-- arrived while the game was loading (the companies other players announce, their first actions...): read from there.
	pcall(function()
		local f = C.IO.open(C.DIR .. BS .. "in.log", "rb")
		if not f then return end
		local s = f:read("*a") or ""
		f:close()
		local last, pos, lastAt = nil, 1, nil
		while true do
			local i = s:find("resync_load" .. TAB, pos, true)
			if not i then break end
			if i == 1 or s:sub(i - 1, i - 1) == NL then
				local e = s:find(NL, i, true)
				if e then last = e; lastAt = i end
			end
			pos = i + 1
		end
		-- (the host's number of that resynchronisation, the same on every game: "7" on the host's, "7-<ticks>" on the others')
		if lastAt then G.loadId = tonumber(s:sub(lastAt, last):match('%["id"%]="?(%d+)')) end
		if G.loadId then log("loaded: savegame of resynchronisation " .. G.loadId) end
		if last and last < #s then
			log("resynchronisation: " .. (#s - last) .. " bytes of messages received during the load are read")
			G.inOff = last
			-- (but not the builds and actions stamped before the time of the savegame loaded: they are in it. A game that loads
			-- again by itself, as AMD's quick save and load a minute after resynchronisation 4 on 2026-11-02, read everything
			-- since that resynchronisation's load and built keviK's 3 roads a second time, late: "every form refused", one more
			-- resynchronisation. The first read after the load drops them, see the reading of in.log. MPFEVER_STALEDROP=0: as before)
			if os.getenv("MPFEVER_STALEDROP") ~= "0" then
				local okT, tL = pcall(gameTime)
				if okT and type(tL) == "number" then G.staleBefore = tL end
			end
		end
		-- (loaded by a resynchronisation, which may still be under way for the others: builds refused until the launcher's
		-- session says it is over, see H.session)
		if last and os.getenv("MPFEVER_RESYNCBUILDS") ~= "1" then G.session.resync = true; G.resyncNewWorld = true end
	end)
	-- commands the UI hook held before the reload were already shipped and applied: never again
	G.uiOff = fileSize("ui.log")
	G.modOff = fileSize("sim_mods.log")
	G.natOff = fileSize("native_events.log")
	local f = C.IO.open(C.DIR .. BS .. "native_ctl.txt", "rb")
	if f then
		local s = f:read("*a") or ""
		f:close()
		-- the DLL keeps counting releases across loads
		for n in s:gmatch("release (%d+)") do
			n = tonumber(n)
			if n and n > G.natReleased then G.natReleased = n end
		end
	end
	-- entity bindings of a previous game state are void
	C.appendFile(C.DIR .. BS .. "bindings.log", "RESET 0" .. NL)
	if G.inOff > 0 then log("started over an existing session (" .. G.inOff .. " bytes of messages skipped): resynchronised game") end
end


-- (0.9.8) The autotest scenarios and the diagnostic probes (H.<scenario>: MPFever.exe --autotest, the determinism test...) are in
-- mpfever_autotest.lua: a player's game never parses them. Loaded at the first message the bridge has no handler for (see the
-- loop over in.log), with the bridge's locals that code uses. Whether it was loaded; nil: not tried yet.
-- Only for the kinds that file handles (G.AUTOTEST_KINDS: tests/test_autotestmodule098.py keeps the list equal to its H.<kind>
-- handlers): a message the bridge does not know (the host's "dlcoff", a dedicated server's "newworld_save", a kind of a newer MPFever)
-- never loads it in a player's game
G.AUTOTEST_KINDS = {}
for n in ("apiprobe area_dump assetdescribe assettest attach autotest autotest_done badui bridgestopprobe broke buildlead " ..
	"bulldoze buy buy2 buyline buymany buypoor buystorm camtour cfgjunction cmdlat cmds cobroke cocheck coeco cofeat " ..
	"company conbulldoze conedgeobj conedit conparams contract ctxprobe deferroad dnodemove dozenew dsigmulti dsignal dslip " ..
	"dsplit dsplitbusy dstop extend farmdraw farmnew featstats fees fincat flockspawn gsburst housebulldoze iterclock " ..
	"keepowner langnames leadhold line lineedit loan loanseq loantest logprobe maintshare matrix modwait newroad " ..
	"newroadstop notiftest observe ownertest pauseorder pickcheck pmix pprobe pubtest pvcam pvtest rcsig refundprobe " ..
	"replayfile restale roadtypes samestep samestep_at share sharemine skysync split splitstop stalecfg stationedit stopexp " ..
	"stoprule stops stops2 stops3 streetcon terrain terrainlead terrainlead_stop terrainsoak test_save tlphase towncross " ..
	"trackmerge trackmergeui tradetest tramstop treeerase treeprobe treeremove treescan uiedit upgburst upgowner upgrade " ..
	"wait waypoint wintabs " ):gmatch("%S+") do G.AUTOTEST_KINDS[n] = true end
G.loadAutotest = function()
	if G.autotestLoaded ~= nil then return G.autotestLoaded end
	G.autotestLoaded = false
	local ok, f = pcall(ug_require, "mpfever_autotest.lua")
	if not (ok and type(f) == "function") then ok, f = pcall(ug_require, "mpfever_1::/mpfever_autotest.lua") end
	if not (ok and type(f) == "function") then log("autotest: mpfever_autotest.lua not loaded: " .. tostring(f)); return false end
	local okR, errR = pcall(f, { AUTO = AUTO, BS = BS, C = C, CO = CO, DET = DET, G = G, H = H, K = K, NL = NL, O = O, R = R, STEP = STEP, TAB = TAB, assetConName = assetConName, autoFinish = autoFinish, buildMatrixProposal = buildMatrixProposal, deadEnds = deadEnds, deferredSend = deferredSend, gameSpeed = gameSpeed, gameTime = gameTime, groundZ = groundZ, log = log, matrixPlace = matrixPlace, nativeCtl = nativeCtl, nodePosition = nodePosition, otherLeads = otherLeads, overshootReserve = overshootReserve, playerContext = playerContext, replayNative = replayNative, replaySend = replaySend, replayStop = replayStop, send = send, shortErr = shortErr, stampFor = stampFor, terrainLead = terrainLead, terrainLeadSteps = terrainLeadSteps, toSim = toSim, uiRequest = uiRequest, vec = vec })
	if not okR then log("autotest: mpfever_autotest.lua failed: " .. tostring(errR)); return false end
	G.autotestLoaded = true
	log("autotest: the scenarios are loaded")
	return true
end
-- ================================================================== companies (GUI half)
-- A player is known by its name (what it types in the menu); the relay adds "#n" to the names of the players who join, which
-- changes at every connection, so the key is the name without it.
G.coMyName = function()
	local n = tostring(G.me or C.NAME or "player"):gsub("#.*$", "")
	return n
end

-- the colour this player picked in the menu (company_color.txt, a palette index), nil when none
G.coMyColor = function()
	local f = C.IO.open(C.DIR .. BS .. "company_color.txt", "rb")
	if not f then return nil end
	local n = tonumber((f:read("*a") or ""):match("%d+"))
	f:close()
	return n
end

-- (G.coMyName/coMyKey/coMySid are fields of G: the main chunk is at Lua's limit of 200 locals)
-- this player's key in the registry: its name in lower case; empty for a dedicated server, which plays no company of its own
G.coMyKey = function()
	if C.SERVER then return "" end
	return G.coMyName():lower()
end

-- this player's Steam account (steam_id.txt, written by the native module once Steam is up), nil while unknown (and never
-- used for a dedicated server: its account owns no company)
G.coMySid = function()
	if C.SERVER then return nil end
	if G.mySid == nil and G.frames - (G.sidTried or -1000) > 120 then
		G.sidTried = G.frames
		pcall(function()
			local f = C.IO.open(C.DIR .. BS .. "steam_id.txt", "rb")
			if f then G.mySid = (f:read("*a") or ""):match("%d+"); f:close() end
		end)
	end
	return G.mySid
end

-- The level of a company (rank, experience, permits) lives in a game script that only follows the savegame's company. The interface
-- reads it for the player it acts as: another company would find nothing (rank 0, most things locked). They share the savegame
-- company's progression: the reader maps any company of the registry to it.
local function coReq(name)
	for _, path in ipairs({ "/game_mechanics/company/" .. name, "::/game_mechanics/company/" .. name }) do
		local ok, m = pcall(ug_require, path)
		if ok and type(m) == "table" then return m end
	end
	return nil
end

local function coPatchProgression()
	if G.progPatched then return end
	G.progPatched = true
	local okP = CO.patchProgression(coReq, function(entity)
		if R.coIdOf and R.coIdOf(entity) and R.CO and R.CO.canon then return R.CO.canon end
		return nil
	end, log, function(entity)
		-- (each company's own rank, see mpfever_progression.lua)
		local PG = C.progression()
		local id = R.coIdOf and R.coIdOf(entity)
		if not (PG and id and R.CO and PG.multi(R.CO)) then return nil end
		return PG.view(G.prog, id)
	end)
	if not okP then log("companies: the progression module is not reachable from here (rank of other companies stays empty)") end
	if not CO.patchPermits(coReq, log) then log("companies: the permit modules are not reachable from here (unique buildings stay shared)") end
end

K.coCtlSeq = 0
local function coGui(st)
	if G.cmode ~= "separate" then
		-- ((0.7.5) one company for everybody: the interface's companies.txt says none, so that the file of a session of one
		-- company per player before, in the same game, goes (see the interface's pollCompanies). MPFEVER_COFILEOLD=1: as before)
		if os.getenv("MPFEVER_COFILEOLD") ~= "1" and G.coFile ~= "me	0" .. NL then
			G.coFile = "me	0" .. NL
			local f = C.IO.open(C.DIR .. BS .. "companies.txt", "wb")
			if f then f:write(G.coFile); f:close() end
		end
		return
	end
	R.CO = st.co
	G.prog = st.prog
	-- (0.6.8, #95: this game's interface unlocks its own company's achievements, see mpfever_co.lua's CO.installAchievements)
	if CO.installAchievements then
		G.achEnv = G.achEnv or { log = log, registry = function() return R.CO end }
		pcall(CO.installAchievements, G.achEnv)
	end
	if not G.gpWrapped then
		G.gpWrapped = true
		local real = api.engine.util.getPlayer
		api.engine.util.getPlayer = function() if G.actor then return G.actor end return real() end
		pcall(coPatchProgression)
	end
	-- the interface's own Lua state (tools, windows) maps player entities to company numbers through this file
	if st.co then
		local lines = { "me	" .. tostring((not G.coNone and G.myCo) or 0) }
		for _, c in ipairs(st.co.list) do if c.ent then lines[#lines + 1] = c.id .. "	" .. c.ent .. "	" .. tostring(c.name or ""):gsub("[%c]", " ") end end
		-- (each company's colour, a palette index: see CO.PALETTE)
		for _, c in ipairs(st.co.list) do lines[#lines + 1] = "color	" .. c.id .. "	" .. tostring(c.color or 1) end
		-- (each company's rank, when there is more than one company: see mpfever_progression.lua)
		for _, r in ipairs((st.prog and st.prog.records) or {}) do
			lines[#lines + 1] = "rank	" .. tostring(r.company) .. "	" .. tostring(r.experience) .. "	" .. tostring(r.level) .. "	" .. tostring(r.potential)
		end
		local txt = table.concat(lines, NL) .. NL
		if txt ~= G.coFile then
			G.coFile = txt
			local f = C.IO.open(C.DIR .. BS .. "companies.txt", "wb")
			if f then f:write(txt); f:close() end
		end
	elseif os.getenv("MPFEVER_COFILEOLD") ~= "1" then
		-- ((0.7.5) one company for everybody: no companies, written too, so that the file of a session of one company per
		-- player before, in the same game, goes, see the interface's pollCompanies)
		local txt = "me	0" .. NL
		if txt ~= G.coFile then
			G.coFile = txt
			local f = C.IO.open(C.DIR .. BS .. "companies.txt", "wb")
			if f then f:write(txt); f:close() end
		end
	end
	-- the stations with a setting of their own (the interface shows them in the station windows and the line tool): one line
	-- "key TAB rule TAB fee" each (0.5.2; before, "key TAB fee"), the fees of 0.5.1 (reg.shares) as the rules they now are
	do
		local t = {}
		local function clean(k) return (tostring(k):gsub("[%c]", " ")) end
		local sr = (st.co and st.co.stationRule) or {}
		for k, o in pairs(sr) do
			if type(o) == "table" then t[#t + 1] = clean(k) .. "\t" .. tostring(o.rule) .. "\t" .. tostring(math.floor(tonumber(o.fee) or 0)) end
		end
		for k, fee in pairs((st.co and st.co.shares) or {}) do
			local n = math.floor(tonumber(fee) or 0)
			if sr[k] == nil then t[#t + 1] = clean(k) .. "\t" .. (n > 0 and "toll" or "private") .. "\t" .. math.max(n, 0) end
		end
		table.sort(t)
		local txt = table.concat(t, NL)
		if txt ~= G.shareFile then
			G.shareFile = txt
			local f = C.IO.open(C.DIR .. BS .. "shares.txt", "wb")
			if f then f:write(txt); f:close() end
			-- (the map's icons and the counts of eco.txt follow at once, see G.hudShare)
			G.hudShareAt = nil
		end
	end
	-- the loans of this player's company when it is not the savegame's one (the game's loan window shows what this file says)
	do
		local lt = (G.myCo and G.myCo ~= 1 and st.co and st.co.loan) and st.co.loan[G.myCo] or nil
		local txt = lt and C.ser(lt) or ""
		if txt ~= G.loanFile then
			G.loanFile = txt
			local f = C.IO.open(C.DIR .. BS .. "loanview.txt", "wb")
			if f then f:write(txt); f:close() end
		end
	end
	-- this player announces itself once per loaded game: the company it already has (same name), or a new one
	if G.connected and G.session.started and not G.coAsked then
		G.coAsked = true
		local now = gameTime()
		local name = G.coMyName()
		G.oseq = G.oseq + 1
		local paused = G.session.pauseAt ~= nil and now >= G.session.pauseAt and gameSpeed() == 0
		-- the player's Steam account (written by the native module): the company follows the account, whatever name is typed
		local sid = G.coMySid()
		local a = { fn = "mpfCoJoin", origin = G.me, oseq = G.oseq, uid = G.me .. ":" .. G.oseq,
			at = paused and pausedStamp(now) or stampFor(now), paused = paused or nil,
			args = { key = G.coMyKey(), name = name, host = (C.ROLE == "host"), mode = "separate", start = G.coStart, sid = sid,
				color = G.coMyColor(),
				owner = C.SERVER and (G.coOwner or "") or nil,
				cname = C.Tf("Entreprise %s", "%s Company", name) } }
		a.native = true
		send("act", a)
		a.recvFrame = G.frames
		G.nativeQueue[#G.nativeQueue + 1] = a
		if paused and G.joinTurns then G.ptIssue(G.me, G.joinTurnId(a)) end
		log("companies: announced as '" .. name .. "' (company mode " .. tostring(G.cmode) .. ")")
	end
	-- which company is this game's: its interface and tools act as that company from now on
	local reg = st.co
	if reg then
		-- (a Steam account shared by two games of one PC finds no company by itself, here as in the simulation: a player who
		-- left a company where the other game's player still is plays none, and asks for a new one; see CO.sharedSid)
		local c = CO.match(reg, G.coMyKey(), G.coMySid(), C.ROLE == "host")
		-- (no company any more: this player left its company, or its company went bankrupt; it acts as nobody's until its new
		-- one is there, see G.coEco)
		-- (G.myCo stays the company it played: the native module still acts as it; its actions are refused meanwhile, see
		-- G.resyncRefuse)
		if not c and G.myCo and G.session.started and G.coAsked and not G.coNone then
			log("companies: this game plays no company any more (it was company " .. tostring(G.myCo) .. "): a new one is coming")
			G.coNone = true
		elseif c and G.coNone and c.ent then
			G.coNone = nil
		end
		-- the other companies' player entities (the native module empties their money popups, see ClearOthers)
		local others = {}
		for _, o in ipairs(reg.list) do if o.ent and not o.gone and c and o.ent ~= c.ent then others[#others + 1] = o.ent end end
		table.sort(others)
		local osig = table.concat(others, " ")
		-- (said again every few seconds: the native module forgets the value when a game is loaded, see ApplyLocalPlayer. Said
		-- right after a load, it was forgotten a second later when the new game state applied its first command, and the
		-- tools built for the savegame's company until the next time, 7 to 15 s later: a client's stop belonged to the host's
		-- company, issue #47. So every 30 frames during the first 1200 frames of a game)
		if c and c.ent and (G.myCo ~= c.id or G.myEnt ~= c.ent or osig ~= G.coOthers
			or G.frames - (G.coAsserted or 0) > (G.frames < 1200 and 30 or 400)) then
			if G.myCo ~= c.id or G.myEnt ~= c.ent then
				log("companies: this game plays company " .. c.id .. " (player entity " .. c.ent .. ")")
				G.waits[#G.waits + 1] = { at = G.frames + 90, fn = function()
					log("companies: the interface's getPlayer() answers " .. tostring(api.engine.util.getPlayer()) .. " (expected " .. tostring(c.ent) .. ")")
					pcall(function()
						local pm = ug_require("/game_mechanics/company/company_progression_util.tl")
						local ps = pm.getCompanyProgressionState(c.ent)
						log("companies: progression read for this company: " .. (ps and ("level " .. tostring(ps.level) .. ", experience " .. tostring(ps.experience)) or "nothing"))
						local cu = ug_require("/game_mechanics/company/company_util.tl")
						local okd, d = pcall(cu.getConstructionDisableCacheData, {})
						log("companies: construction cache for this company: " .. (okd and ("rank " .. tostring(d.companyRank)) or ("ERROR " .. tostring(d):sub(1, 160))))
						if okd and type(d) == "table" then
							local types, built = 0, 0
							for _, v in pairs(d.data or {}) do types = types + 1; built = built + (v.numBuilt or 0) end
							log("companies: permits count " .. types .. " type(s), " .. built .. " construction(s) for this company")
						end
					end)
				end }
			end
			G.myCo, G.myEnt = c.id, c.ent
			G.coAsserted = G.frames
			K.coCtlSeq = K.coCtlSeq + 1
			local okT, tm = pcall(os.time)
			local tok = ((okT and tm or 0) % 1000000) * 100 + K.coCtlSeq % 100
			-- ((0.9.0, #425) the savegame's company first: each line is its own write to the control file, and the native module can read
			-- it between two of them; this machine's company without the savegame's is written into the word the simulation then reads as
			-- it is. MPFEVER_NEWSTATEDROP=1: this machine's first, as before)
			local canonFirst = os.getenv("MPFEVER_NEWSTATEDROP") ~= "1"
			if canonFirst and reg.canon then nativeCtl("setcanon " .. tok .. " " .. reg.canon) end
			if not os.getenv("MPFEVER_NOSETLOCAL") then nativeCtl("setlocal " .. c.ent .. " " .. tok) end
			G.coOthers = osig
			if osig ~= "" and not os.getenv("MPFEVER_NOCLEAR") then nativeCtl("setothers " .. tok .. " " .. osig) end
			if not canonFirst and reg.canon then nativeCtl("setcanon " .. tok .. " " .. reg.canon) end
		end
		-- the stations of the other companies that are not private: the native module lets their icons through the map's owner
		-- filter (the line tool shows them, as this company's own), see HudShareSplice. Every 300 frames (at once when a rule
		-- changed), written only when the list changes; the count of each company's stations with a setting of their own (eco.txt)
		-- comes from the same look, MPFEVER_NOHUDSHARE=1 or not
		if c and c.ent and G.frames - (G.hudShareAt or -1000) >= 300 then
			G.hudShareAt = G.frames
			local okH, errH = pcall(G.hudShare, reg, c)
			if not okH and (G.hudShareErrs or 0) < 5 then G.hudShareErrs = (G.hudShareErrs or 0) + 1; log("companies: shared stations failed: " .. tostring(errH)) end
		end
		-- the tracks the other companies opened (their rule "open" or "toll", or gone companies'): this game's track tool may
		-- connect to them (see the native module's IsOwnedDetour). Every 300 frames (1800 when listing the tracks is slow, see
		-- G.openNet), written only when the list changes
		if c and c.ent and G.frames - (G.openNetAt or -1000) >= (G.openNetEvery or 300) then
			G.openNetAt = G.frames
			local okO, errO = pcall(G.openNet, reg, c)
			if not okO then log("companies: open tracks failed: " .. tostring(errO)) end
		end
		local okE, errE = pcall(G.coEco, st, reg, c)
		if not okE and G.frames - (G.coEcoErrAt or -10000) > 600 then G.coEcoErrAt = G.frames; log("companies: economy view failed: " .. tostring(errE)) end
	end
end

-- Mixed modes, bankruptcy, auctions, rules (mpfever_eco.lua), the interface's side, every frame:
--  * eco.txt for the interface (the MPFever window): this player's key, the members and chiefs, the companies gone, the months in
--    debt, the requests and offers, the rules, the fees and tolls, the auction under way;
--  * a player left without a company (it left one, its company went bankrupt) announces itself again: it gets a new one;
--  * the host: the bankruptcy rule of its session into the game, the auction's clock (a lot closes a minute after it opened,
--    and 15 s after its last bid), and what happens told in the chat.
G.coEco = function(st, reg, c)
	local E = C.eco()
	if not E then return end
	local function clean(t) return (tostring(t or ""):gsub("[%c]", " ")) end
	local L = { "mykey\t" .. G.coMyKey(), "rules\t" .. tostring((reg.rules or {}).bankrupt or E.BANKRUPT_DEFAULT),
		-- (0.5.14: the sharing rules on or off, the start money of a new company)
		"share\t" .. (E.sharingOff(reg) and "0" or "1"), "start\t" .. tostring(math.floor(tonumber((reg.rules or {}).start) or tonumber(reg.start) or 0)) }
	-- (0.7.4: the auction of a bankrupt company, "mode:minutes")
	if E.auctionRule then local m, mi = E.auctionRule(reg); L[#L + 1] = "auctionrule\t" .. m .. ":" .. mi end
	local function num(t, id) return math.floor(tonumber(t and t[tostring(id)]) or 0) end
	local rulesSig = {}
	for _, co in ipairs(reg.list) do
		if co.gone then L[#L + 1] = "gone\t" .. co.id .. "\t" .. tostring(co.gone) end
		-- (a computer company: its lines and its journal in the window, see H.aijournal)
		if tostring(co.key or ""):sub(1, 3) == "ai:" then L[#L + 1] = "ai\t" .. co.id end
		for _, m in ipairs(CO.members(co)) do L[#L + 1] = "member\t" .. co.id .. "\t" .. clean(m.key) end
		local ch = CO.chief(co)
		if ch and not co.gone then L[#L + 1] = "chief\t" .. co.id .. "\t" .. clean(ch) end
		if co.debt then L[#L + 1] = "debt\t" .. co.id .. "\t" .. co.debt end
		local r = E.trackRule(reg, co)
		L[#L + 1] = "track\t" .. co.id .. "\t" .. tostring(r.rule) .. "\t" .. tostring(r.toll or 0)
		-- (0.6.2: its rule for its roads)
		if E.roadRule then L[#L + 1] = "road\t" .. co.id .. "\t" .. tostring(E.roadRule(reg, co).rule) end
		-- (0.5.2: the company's rule for its stations and stops, with the number of its stations that have a setting of their
		-- own, counted by G.hudShare; its rule for its depots without a setting of their own)
		local s = E.stopRule(reg, co)
		L[#L + 1] = "stops\t" .. co.id .. "\t" .. tostring(s.rule) .. "\t" .. math.floor(tonumber(s.fee) or 0) .. "\t" .. ((G.stopOwn or {})[co.id] or 0)
		rulesSig[#rulesSig + 1] = co.id .. tostring(s.rule) .. tostring(s.fee)
		local d = E.depotCoRule(reg, co)
		L[#L + 1] = "depotco\t" .. co.id .. "\t" .. tostring(d.rule) .. "\t" .. math.floor(tonumber(d.toll) or 0)
		L[#L + 1] = "fees\t" .. co.id .. "\t" .. num(reg.shareIncome, co.id) .. "\t" .. num(reg.shareExpense, co.id) .. "\t" .. num(reg.tollIncome, co.id) .. "\t" .. num(reg.tollExpense, co.id)
		-- (0.6.8, #115) what this company paid to each other company, by kind (see mpfever_eco.lua's E.notePaid)
		for k, v in pairs(reg.paidTo or {}) do
			local f, t, kind = tostring(k):match("^(%d+)>(%d+):(%a)$")
			if f and tonumber(f) == co.id then L[#L + 1] = "paid\t" .. f .. "\t" .. t .. "\t" .. kind .. "\t" .. math.floor(tonumber(v) or 0) end
		end
	end
	-- (a company's rule for its stations changed: the map's icons and the line tool follow at once, see G.hudShare)
	local rs = table.concat(rulesSig, " ")
	if rs ~= G.stopRulesSig then G.stopRulesSig = rs; G.hudShareAt = nil end
	for _, r in ipairs(reg.requests or {}) do L[#L + 1] = "req\t" .. clean(r.key) .. "\t" .. clean(r.name) .. "\t" .. tostring(r.to) end
	for _, o in ipairs(reg.mergeOffers or {}) do L[#L + 1] = "merge\t" .. tostring(o.from) .. "\t" .. tostring(o.to) end
	-- (0.8.3) the loans' offers and the loans under way (mpfever_eco.lua: E.loanEvent), for the Company tab
	for _, o in ipairs(reg.loanOffers or {}) do
		L[#L + 1] = table.concat({ "loanoffer", tostring(o.id), tostring(o.borrower), tostring(o.lender), tostring(o.amount), tostring(o.months), tostring(o.rate), tostring(o.turn) }, "\t")
	end
	for _, l in ipairs(reg.loans or {}) do
		L[#L + 1] = table.concat({ "loan", tostring(l.id), tostring(l.borrower), tostring(l.lender), tostring(l.rest), tostring(l.monthly), tostring(l.total) }, "\t")
	end
	local au = reg.auction
	-- (when this game saw the lot open: the time left it shows)
	local nowT = G.auClock and G.auClock() or os.time()
	if au and au.v == 2 then
		-- (0.7.4) every lot at once: one clock, as this game sees it (the host's decides, see below), a bid in its last seconds
		-- gives everybody that much more; then each lot with its best bid and the next one it takes
		local S2 = G.coAuSeen2
		if not S2 or S2.seq ~= au.seq then S2 = { seq = au.seq, endT = nowT + G.auSeconds(au) }; G.coAuSeen2 = S2 end
		if au.lastBidAt and S2.bidAt ~= au.lastBidAt then
			S2.bidAt = au.lastBidAt
			if S2.endT - nowT < E.SNIPE_SECONDS then S2.endT = nowT + E.SNIPE_SECONDS end
		end
		L[#L + 1] = "auction2\t" .. au.seq .. "\t" .. au.co .. "\t" .. tostring(au.mode) .. "\t" .. tostring(au.minutes) .. "\t" .. math.max(0, S2.endT - nowT)
			.. "\t" .. #au.lots .. "\t" .. tostring(au.bids or 0)
		for i, lot in ipairs(au.lots) do
			L[#L + 1] = "lot\t" .. i .. "\t" .. tostring(lot.kind) .. "\t" .. clean(lot.label) .. "\t" .. tostring(lot.reserve or 0) .. "\t" .. tostring(lot.best or 0)
				.. "\t" .. tostring(lot.bidder or 0) .. "\t" .. E.minBid(lot) .. "\t" .. tostring(lot.vehicles or 0) .. "\t" .. tostring(lot.bids or 0)
				.. "\t" .. clean(lot.key) .. "\t" .. tostring(lot.lines or 0) .. "\t" .. tostring(lot.stations or 0) .. "\t" .. tostring(lot.depots or 0)
			-- (what exactly is for sale: the window's detail of the lot, read here where the lots' entities can be found)
			local okD, d = pcall(G.coLotDetail, reg, au, i, lot)
			if okD and d then L[#L + 1] = "lotd\t" .. i .. "\t" .. tostring(d.focus or -1) .. "\t" .. clean(table.concat(d.lines, "||")) end
		end
		G.coAuSeen = nil
	elseif au and au.lots[au.idx] then
		if not G.coAuSeen or G.coAuSeen.seq ~= au.seq or G.coAuSeen.idx ~= au.idx then G.coAuSeen = { seq = au.seq, idx = au.idx, t = nowT } end
		if au.lastBidAt and G.coAuSeen.bidAt ~= au.lastBidAt then G.coAuSeen.bidAt = au.lastBidAt; G.coAuSeen.bidT = nowT end
		local left = math.max(0, E.LOT_SECONDS - (nowT - G.coAuSeen.t))
		if G.coAuSeen.bidT then left = math.max(left, E.LAST_BID_SECONDS - (nowT - G.coAuSeen.bidT)) end
		local lot = au.lots[au.idx]
		local minBid = math.max(lot.reserve or 0, au.best and math.ceil(au.best * (1 + E.MIN_RAISE)) or 0)
		L[#L + 1] = "auction\t" .. au.seq .. "\t" .. au.co .. "\t" .. au.idx .. "\t" .. #au.lots .. "\t" .. tostring(lot.kind) .. "\t" .. clean(lot.label)
			.. "\t" .. tostring(lot.reserve or 0) .. "\t" .. tostring(au.best or 0) .. "\t" .. tostring(au.bidder or 0) .. "\t" .. left .. "\t" .. minBid
	else
		G.coAuSeen = nil
	end
	local dk = {}
	for k in pairs(reg.depots or {}) do dk[#dk + 1] = k end
	table.sort(dk)
	for _, k in ipairs(dk) do local d = reg.depots[k]; L[#L + 1] = "depot\t" .. clean(k) .. "\t" .. tostring(d.rule) .. "\t" .. tostring(d.toll or 0) .. "\t" .. tostring(d.co or 0) end
	local txt = table.concat(L, NL) .. NL
	if txt ~= G.ecoFile then
		G.ecoFile = txt
		local f = C.IO.open(C.DIR .. BS .. "eco.txt", "wb")
		if f then f:write(txt); f:close() end
	end
	-- a player without a company (it left its company, or its company went bankrupt): announced again two seconds later
	if G.session.started and G.coAsked and not G.coBusy and not c then
		G.coNoneSince = G.coNoneSince or G.frames
		if G.frames - G.coNoneSince > 120 and G.frames - (G.coReannAt or -100000) > 900 then
			G.coNoneSince = nil
			G.coReannAt = G.frames
			G.coAsked = false
			log("companies: this player has no company any more: it asks for a new one")
		end
	else
		G.coNoneSince = nil
	end
	-- (autotests, MPFEVER_COAUTO=1: this game's chief accepts the requests and offers to its company by itself)
	if os.getenv("MPFEVER_COAUTO") == "1" and c and CO.chief(c) == G.coMyKey() and G.frames - (G.coAutoAt or -1000) > 120 then
		for _, r in ipairs(reg.requests or {}) do
			if r.to == c.id then G.coAutoAt = G.frames; uiRequest("makeScriptingSendEventCmd", { n = 4, [1] = "mpfever", [2] = "mpfever", [3] = "co_join_answer", [4] = { key = r.key, accept = true } }) end
		end
		for _, o in ipairs(reg.mergeOffers or {}) do
			if o.to == c.id then G.coAutoAt = G.frames; uiRequest("makeScriptingSendEventCmd", { n = 4, [1] = "mpfever", [2] = "mpfever", [3] = "co_merge_answer", [4] = { from = o.from, accept = true } }) end
		end
	end
	if C.ROLE ~= "host" then return end
	-- the host's rules into the game (once, and again if the game did not take it): months in debt before a bankruptcy, the
	-- sharing rules on or off and the start money of a new company (0.5.14; kept in the savegame, MPFever.exe reads them back
	-- when the host opens a lobby on it. MPFEVER_SHARESWITCH=0: the bankruptcy only, as before)
	local want = tonumber(G.coBankrupt)
	local rules = reg.rules or {}
	local newRules = os.getenv("MPFEVER_SHARESWITCH") ~= "0"
	-- (not "newRules and x or nil": a false x would give nil, and the rules switched off never reached the game)
	local shareWant = nil
	if newRules then shareWant = G.coShare ~= false end
	local startWant = newRules and tonumber(G.coStart) or nil
	-- (as mpfever_eco.lua keeps it: 0 to 10 billion; another value was never kept, and co_rules went again every 10 s)
	if startWant and (startWant < 0 or startWant > 1e10) then startWant = nil end
	-- (the computer companies with their colour, level and start money, "n:colour:level[:money],...": a lobby on this savegame
	-- gives them their level and money again)
	local aiWant = newRules and type(G.coAi) == "string" and G.coAi or nil
	-- (0.7.4: the auction of a bankrupt company, "mode:minutes", see mpfever_eco.lua's E.auctionRule)
	local auWant = newRules and type(G.coAuction) == "string" and G.coAuction:match("^%a+:%d+$") and G.coAuction or nil
	local differs = (want and want ~= tonumber(rules.bankrupt))
		or (shareWant ~= nil and shareWant ~= (rules.share ~= false))
		or (startWant ~= nil and startWant ~= tonumber(rules.start))
		or (aiWant ~= nil and aiWant ~= (rules.ai or ""))
		or (auWant ~= nil and auWant ~= (rules.auction or E.AUCTION_DEFAULT))
	if differs and G.frames - (G.coRulesAt or -100000) > 600 then
		G.coRulesAt = G.frames
		G.coEvent("co_rules", { bankrupt = want or tonumber(rules.bankrupt) or E.BANKRUPT_DEFAULT, share = shareWant, start = startWant, ai = aiWant, auction = auWant })
	end
	-- each new month: the companies in debt on this game (the host's money is every game's), applied by all at the same step
	if reg.month and reg.month ~= (reg.monthSeen or -1) and (G.coMonthSent ~= reg.month or G.frames - (G.coMonthAt or 0) > 900) then
		G.coMonthSent = reg.month
		G.coMonthAt = G.frames
		local debt = {}
		for _, co in ipairs(reg.list) do
			if co.ent and not co.gone then
				local okB, b = pcall(api.engine.util.finance.getPlayersBalance, co.ent)
				if okB and type(b) == "number" and b < 0 then debt[#debt + 1] = co.id end
			end
		end
		G.coEvent("co_month", { month = reg.month, debt = debt })
	end
	-- the auction's clock (0.8.3: the game's time, see G.auClock; the host's real time before)
	if au and au.v == 2 then
		-- (0.7.4) one clock for every lot: the minutes of the host's rule, 30 s more after a bid in the last 30 s
		local A = G.coAu2
		if not A or A.seq ~= au.seq then
			A = { seq = au.seq, endT = nowT + G.auSeconds(au), sent = -1000 }
			G.coAu2 = A
			G.coNewsSay(reg)
			G.coSay(au.mode == "company"
				and C.Tf("Enchères : %s entière est à vendre (mise à prix %s), pendant %s min. Ouvrez la page Enchères de la fenêtre MPFever pour voir ce qu'elle possède et enchérir.",
					"Auction: the whole of %s is for sale (reserve %s), for %s min. Open the Auctions page of the MPFever window to see what it owns and bid.",
					G.coName(reg, au.co), G.coMoney(au.lots[1] and au.lots[1].reserve or 0), au.minutes)
				or C.Tf("Enchères de %s : %s lot(s) à vendre en même temps, pendant %s min. Ouvrez la page Enchères de la fenêtre MPFever pour les voir et enchérir.",
					"Auction of %s: %s lot(s) for sale at once, for %s min. Open the Auctions page of the MPFever window to see them and bid.",
					G.coName(reg, au.co), #au.lots, au.minutes))
		end
		if au.lastBidAt ~= A.bidAt then
			A.bidAt = au.lastBidAt
			if au.lastBidAt and A.endT - nowT < E.SNIPE_SECONDS then
				A.endT = nowT + E.SNIPE_SECONDS
				log("companies: auction " .. au.seq .. ": a bid in the last seconds, " .. E.SNIPE_SECONDS .. " s more")
			end
		end
		if not A.warned and A.endT - nowT <= 60 and A.endT - nowT > 0 then
			A.warned = true
			G.coSay(C.Tf("Enchères de %s : plus qu'une minute.", "Auction of %s: one minute left.", G.coName(reg, au.co)))
		end
		if nowT >= A.endT and nowT - A.sent >= 10 then
			A.sent = nowT
			G.coEvent("co_auction_close", { seq = au.seq })
		end
		G.coAu = nil
	elseif au and au.lots[au.idx] then
		local A = G.coAu
		if not A or A.seq ~= au.seq or A.idx ~= au.idx then
			A = { seq = au.seq, idx = au.idx, start = nowT, sent = -1000 }
			G.coAu = A
			local lot = au.lots[au.idx]
			-- (after what happened up to now: the bankruptcy is told before its first lot)
			G.coNewsSay(reg)
			G.coSay(C.Tf("Enchères de %s : lot %s/%s, %s (mise à prix %s). Enchérissez dans la fenêtre MPFever.", "Auction of %s: lot %s/%s, %s (reserve %s). Bid in the MPFever window.",
				G.coName(reg, au.co), au.idx, #au.lots, G.coLotText(lot), G.coMoney(lot.reserve)))
		end
		if au.lastBidAt ~= A.bidAt then A.bidAt = au.lastBidAt; A.bidT = nowT end
		if nowT - A.start >= E.LOT_SECONDS and (not A.bidT or nowT - A.bidT >= E.LAST_BID_SECONDS) and nowT - A.sent >= 10 then
			A.sent = nowT
			G.coEvent("co_lot_close", { seq = au.seq, lot = au.idx })
		end
	else
		G.coAu = nil
	end
	G.coNewsSay(reg)
end

-- (0.7.4) What a lot of an auction holds, for the window's detail: { focus = an entity the camera goes to, lines = { text... } }.
-- A line: its stops in order, its vehicles by model; a station: the lines of other companies that stop there; a depot: the
-- vehicles in it by model; the whole company: its lines, stations, depots and vehicles. Read again every 10 s at most.
G.coLotDetailCache = {}
G.coVehModel = function(v)
	local name = nil
	pcall(function()
		local tv = api.engine.getComponent(v, api.type.ComponentType.TRANSPORT_VEHICLE)
		local id = tv.transportVehicleConfig.vehicles[1].part.modelId
		local m = api.res.modelRep.get(id)
		name = m and m.metadata and m.metadata.description and m.metadata.description.name
		if type(name) ~= "string" or name == "" then name = tostring(api.res.modelRep.getName(id)):match("([^/]+)%.mdl$") end
	end)
	if type(name) ~= "string" or name == "" then return C.T("véhicule", "vehicle") end
	local okT, tr = pcall(function() return _(name) end)
	return (okT and type(tr) == "string" and tr ~= "") and tr or name
end
G.coByModel = function(vehicles)
	local n, order = {}, {}
	for _, v in ipairs(vehicles) do
		local m = G.coVehModel(v)
		if not n[m] then n[m] = 0; order[#order + 1] = m end
		n[m] = n[m] + 1
	end
	table.sort(order, function(a, b) if n[a] ~= n[b] then return n[a] > n[b] end return a < b end)
	local out = {}
	for i, m in ipairs(order) do
		if i > 6 then out[#out + 1] = C.Tf("… et %s autres modèles", "… and %s more models", #order - 6); break end
		out[#out + 1] = n[m] .. " × " .. m
	end
	return out
end
G.coLotDetail = function(reg, au, i, lot)
	local key = tostring(au.seq) .. ":" .. i
	local cached = G.coLotDetailCache[key]
	if cached and os.clock() - cached.t < 10 then return cached.d end
	local E = C.eco()
	local c = CO.find(reg, au.co)
	if not (E and E.lotEntities and c and c.ent) then return nil end
	local function nm(e)
		local n = nil
		pcall(function() n = api.engine.getComponent(e, api.type.ComponentType.NAME).name end)
		return type(n) == "string" and n ~= "" and n or C.T("(sans nom)", "(unnamed)")
	end
	local env = { R = R, CO = CO, log = log }
	local d = { lines = {} }
	if lot.kind == "company" then
		local lines, stations, depots = {}, 0, 0
		pcall(function() for _, l in ipairs(api.engine.system.lineSystem.getLinesForPlayer(c.ent)) do lines[#lines + 1] = l end end)
		for _, sub in ipairs(E.lotsOf(env, c)) do
			if sub.kind == "station" then stations = stations + 1 elseif sub.kind == "depot" then depots = depots + 1 end
		end
		local nv = 0
		pcall(function() nv = #api.engine.system.transportVehicleSystem.getVehiclesForPlayer(c.ent) end)
		d.lines[#d.lines + 1] = C.Tf("%s ligne(s), %s gare(s), %s dépôt(s), %s véhicule(s), ses voies et ses routes.", "%s line(s), %s station(s), %s depot(s), %s vehicle(s), its tracks and roads.", #lines, stations, depots, nv)
		for k, l in ipairs(lines) do
			if k > 8 then d.lines[#d.lines + 1] = C.Tf("… et %s autres lignes", "… and %s more lines", #lines - 8); break end
			local n = 0
			pcall(function() n = #api.engine.system.transportVehicleSystem.getLineVehicles(l) end)
			d.lines[#d.lines + 1] = C.Tf("Ligne « %s » : %s véhicule(s)", "Line « %s »: %s vehicle(s)", nm(l), n)
		end
		if lines[1] then d.focusLine = lines[1] end
	else
		local ents, vehicles = E.lotEntities(env, c, lot)
		if lot.kind == "line" then
			local l = ents[1]
			if l then
				local stops = {}
				-- (an unnamed stop of the company: the label of its own lot, as the page shows it)
				local function stopName(sg)
					local n = nm(sg)
					if n ~= C.T("(sans nom)", "(unnamed)") or os.getenv("MPFEVER_STOPLOTNAME") == "0" then return n end
					local okK, key = pcall(R.sgKey, sg)
					if okK and key then
						for j, lt in ipairs(au.lots or {}) do
							if lt.kind == "station" and lt.key == key then
								if lt.town and os.getenv("MPFEVER_LOTTOWN") ~= "0" then return C.Tf("Gare sans nom à %s (lot %s)", "Unnamed station in %s (lot %s)", lt.town, j) end
								return C.Tf("Gare sans nom (lot %s)", "Unnamed station (lot %s)", j)
							end
						end
					end
					return n
				end
				pcall(function()
					local lc = api.engine.getComponent(l, api.type.ComponentType.LINE)
					for s = 1, #lc.stops do stops[#stops + 1] = stopName(lc.stops[s].stationGroup) end
				end)
				d.lines[#d.lines + 1] = C.Tf("Arrêts (%s) : %s", "Stops (%s): %s", #stops, table.concat(stops, " → "))
				d.focusLine = l
			end
			d.lines[#d.lines + 1] = #vehicles > 0 and C.Tf("Véhicules (%s) : %s", "Vehicles (%s): %s", #vehicles, table.concat(G.coByModel(vehicles), ", "))
				or C.T("Aucun véhicule sur la ligne.", "No vehicle on the line.")
			d.lines[#d.lines + 1] = C.T("Les gares de ses arrêts ne sont pas comprises : chacune est un lot à part.", "The stations of its stops are not included: each one is a lot of its own.")
		elseif lot.kind == "station" then
			local sg = ents[1]
			if sg then
				local others = {}
				pcall(function()
					for _, l in ipairs(R.entitiesWith("LINE")) do
						local po = api.engine.getComponent(l, api.type.ComponentType.PLAYER_OWNED)
						if not (po and po.player == c.ent) then
							local lc = api.engine.getComponent(l, api.type.ComponentType.LINE)
							for s = 1, #lc.stops do if lc.stops[s].stationGroup == sg then others[#others + 1] = nm(l); break end end
						end
					end
				end)
				d.lines[#d.lines + 1] = #others > 0 and C.Tf("Lignes d'autres entreprises qui s'y arrêtent (%s) : %s", "Other companies' lines that stop there (%s): %s", #others, table.concat(others, ", "))
					or C.T("Aucune ligne d'une autre entreprise ne s'y arrête.", "No other company's line stops there.")
				pcall(function() d.focus = api.engine.getComponent(sg, api.type.ComponentType.STATION_GROUP).stations[1] end)
			end
			d.lines[#d.lines + 1] = C.T("Avec ses quais et ses voies.", "With its platforms and tracks.")
		elseif lot.kind == "depot" then
			d.lines[#d.lines + 1] = #vehicles > 0 and C.Tf("Véhicules dans le dépôt (%s) : %s", "Vehicles in the depot (%s): %s", #vehicles, table.concat(G.coByModel(vehicles), ", "))
				or C.T("Aucun véhicule dans le dépôt.", "No vehicle in the depot.")
			d.focus = ents[1]
		elseif lot.kind == "warehouse" then
			-- (0.8.3) a company's warehouse (mpfever_eco.lua: warehousesOf)
			d.lines[#d.lines + 1] = C.T("Un entrepôt de marchandises de l'entreprise.", "A goods warehouse of the company.")
			d.focus = ents[1]
		end
	end
	if d.focusLine and not d.focus then
		pcall(function()
			local lc = api.engine.getComponent(d.focusLine, api.type.ComponentType.LINE)
			d.focus = api.engine.getComponent(lc.stops[1].stationGroup, api.type.ComponentType.STATION_GROUP).stations[1]
		end)
	end
	G.coLotDetailCache[key] = { t = os.clock(), d = d }
	return d
end

-- (0.7.4) how long an auction of every lot at once lasts, in seconds of the clock G.auClock (real seconds before 0.8.3): its minutes (MPFEVER_AUCTIONSECONDS=s, tests: s seconds;
-- only the host's clock closes it, the other games show the time left)
-- (0.8.3, a player's suggestion: "the functions added to the game keep going while the simulation is paused") The auction's clock in
-- seconds of the game's time (the simulation's 1000 a second at x1): it stops while the session is paused and goes 4 times faster
-- at x4, as the game's own months do. Before, the host's real time (os.time): an auction ended during a pause. Every game shows
-- the time left by this clock; only the host's closes the auction. MPFEVER_AUCTIONREAL=1: the host's real time, as before
G.auClock = function()
	if os.getenv("MPFEVER_AUCTIONREAL") == "1" then return os.time() end
	local ok, t = pcall(gameTime)
	if ok and type(t) == "number" then return math.floor(t / 1000) end
	return os.time()
end

G.auSeconds = function(au)
	local s = tonumber(os.getenv("MPFEVER_AUCTIONSECONDS") or "")
	if s and s > 0 then return s end
	return (tonumber(au.minutes) or 5) * 60
end

-- what happened, in the chat (from the host only: one message for everybody)
G.coNewsSay = function(reg)
	if G.coNewsSeen == nil then G.coNewsSeen = reg.newsSeq or 0 end
	for _, n in ipairs(reg.news or {}) do
		if n.n > G.coNewsSeen then
			G.coNewsSeen = n.n
			local okT, t = pcall(G.coNewsText, reg, n)
			if okT and t then G.coSay(t) end
		end
	end
end

G.coMoney = function(n)
	local s = tostring(math.floor(tonumber(n) or 0))
	local out = s:reverse():gsub("(%d%d%d)", "%1 "):reverse():gsub("^ ", "")
	return "$" .. out
end

G.coLotText = function(lot)
	if lot.kind == "line" then return C.Tf("la ligne « %s » et ses %s véhicule(s)", "line « %s » and its %s vehicle(s)", lot.label, lot.vehicles or 0) end
	if lot.kind == "station" then return C.Tf("la gare « %s »", "station « %s »", lot.label) end
	return C.Tf("le dépôt « %s »", "depot « %s »", lot.label)
end

G.coSay = function(text)
	pcall(send, "notice", { what = "cochat", text = text })
	log("companies (chat): " .. text)
end

-- a company's name as the players see it: the game's (the savegame's company has none in the registry), else the registry's
G.coName = function(reg, id)
	local c = CO.find(reg, id)
	if not c then return "#" .. tostring(id) end
	local n = nil
	pcall(function() n = api.engine.getComponent(c.ent, api.type.ComponentType.NAME).name end)
	if type(n) == "string" and n ~= "" then return n end
	if c.name and c.name ~= "" then return c.name end
	return "#" .. tostring(id)
end

G.coNewsText = function(reg, n)
	local function nm(id) return G.coName(reg, id) end
	local k = n.kind
	-- (0.8.3) the loans between companies (mpfever_eco.lua: E.loanEvent, E.loanMonth)
	if k == "loan_ask" then return C.Tf("%s demande à %s un prêt de %s sur %s mois, à %s % d'intérêts.", "%s asks %s for a loan of %s over %s month(s), at %s % interest.", nm(n.co), nm(n.to), G.coMoney(n.amount), n.months, n.rate) end
	if k == "loan_counter" then return C.Tf("%s propose à %s : %s sur %s mois, à %s % d'intérêts.", "%s offers %s: %s over %s month(s), at %s % interest.", nm(n.co), nm(n.to), G.coMoney(n.amount), n.months, n.rate) end
	if k == "loan_ok" then return C.Tf("%s prête %s à %s sur %s mois, à %s % d'intérêts.", "%s lends %s to %s over %s month(s), at %s % interest.", nm(n.to), G.coMoney(n.amount), nm(n.co), n.months, n.rate) end
	if k == "loan_refused" then return C.Tf("Pas de prêt entre %s et %s.", "No loan between %s and %s.", nm(n.to), nm(n.co)) end
	if k == "loan_nomoney" then return C.Tf("%s n'a pas %s à prêter à %s : pas de prêt.", "%s has not got %s to lend to %s: no loan.", nm(n.to), G.coMoney(n.amount), nm(n.co)) end
	if k == "loan_done" then return C.Tf("%s a remboursé son prêt à %s (%s en tout).", "%s has paid back its loan to %s (%s in all).", nm(n.co), nm(n.to), G.coMoney(n.amount)) end
	if k == "loan_lost" then return C.Tf("%s ne remboursera pas les %s qu'elle devait à %s (faillite).", "%s will not pay back the %s it owed %s (bankruptcy).", nm(n.co), G.coMoney(n.amount), nm(n.to)) end
	if k == "loan_freed" then return C.Tf("%s n'a plus à rembourser les %s qu'elle devait à %s.", "%s no longer has to pay back the %s it owed %s.", nm(n.co), G.coMoney(n.amount), nm(n.to)) end
	if k == "bankrupt" then return C.Tf("%s fait faillite : %s lot(s) mis aux enchères. Ses joueurs reçoivent une nouvelle entreprise.", "%s goes bankrupt: %s lot(s) put up for auction. Its players get a new company.", nm(n.co), n.lots or 0) end
	if k == "debt" then
		if (n.limit or 0) <= 0 then return nil end
		return C.Tf("%s est endettée depuis %s mois (faillite à %s mois de dette).", "%s has been in debt for %s month(s) (bankruptcy after %s months).", nm(n.co), n.months, n.limit)
	end
	if k == "bid" then
		-- (0.7.4: the lot it is for, at an auction of every lot at once)
		if n.label then return C.Tf("%s offre %s pour « %s ».", "%s bids %s for « %s ».", nm(n.by), G.coMoney(n.amount), n.label) end
		return C.Tf("%s offre %s.", "%s bids %s.", nm(n.by), G.coMoney(n.amount))
	end
	-- (0.7.4: a station or a depot the game never named)
	if (k == "lot_sold" or k == "lot_unsold") and (n.label or "") == "" then
		n = C.copy(n)
		if n.lk == "station" and n.lot and n.town and os.getenv("MPFEVER_LOTTOWN") ~= "0" then n.label = C.Tf("Gare sans nom à %s (lot %s)", "Unnamed station in %s (lot %s)", n.town, n.lot)
		elseif n.lk == "station" and n.lot then n.label = C.Tf("Gare sans nom (lot %s)", "Unnamed station (lot %s)", n.lot)
		elseif n.lk == "depot" and n.lot then n.label = C.Tf("Dépôt sans nom (lot %s)", "Unnamed depot (lot %s)", n.lot)
		elseif n.lk == "warehouse" and n.lot then n.label = C.Tf("Entrepôt sans nom (lot %s)", "Unnamed warehouse (lot %s)", n.lot)
		else n.label = C.T("sans nom", "unnamed") end
	end
	if k == "lot_sold" then return C.Tf("Adjugé : « %s » à %s pour %s.", "Sold: « %s » to %s for %s.", n.label, nm(n.to), G.coMoney(n.amount)) end
	if k == "lot_unsold" and n.heir then return C.Tf("« %s » : aucune offre ; d'autres lignes s'y arrêtent, il revient à %s.", "« %s »: no bid; other lines stop there, it goes to %s.", n.label, nm(n.heir)) end
	if k == "lot_unsold" then return C.Tf("« %s » : aucune offre, démoli.", "« %s »: no bid, demolished.", n.label) end
	if k == "heir" then return C.Tf("Ce qui restait à %s (voies, routes...) revient à %s.", "What %s still had (tracks, roads...) goes to %s.", nm(n.co), nm(n.to)) end
	if k == "auction_end" then return C.Tf("Fin des enchères de %s.", "The auction of %s is over.", nm(n.co)) end
	if k == "ask" then return C.Tf("%s demande à rejoindre %s (son chef répond dans la fenêtre MPFever).", "%s asks to join %s (its chief answers in the MPFever window).", n.name or n.key, nm(n.co)) end
	if k == "joined" then return C.Tf("%s rejoint %s.", "%s joins %s.", n.key, nm(n.co)) end
	if k == "refused" then return C.Tf("%s refuse la demande de %s.", "%s refuses %s's request.", nm(n.co), n.key) end
	if k == "left" then return C.Tf("%s quitte %s et fonde sa propre entreprise.", "%s leaves %s and starts its own company.", n.key, nm(n.co)) end
	if k == "merge_ask" then return C.Tf("%s propose de fusionner avec %s.", "%s offers to merge with %s.", nm(n.co), nm(n.to)) end
	if k == "merged" then return C.Tf("%s fusionne avec %s : tous ses biens, son argent et ses joueurs passent à %s.", "%s merges with %s: all its assets, its money and its players go to %s.", nm(n.co), nm(n.into), nm(n.into)) end
	if k == "merge_refused" then return C.Tf("%s refuse de fusionner avec %s.", "%s refuses to merge with %s.", nm(n.to), nm(n.co)) end
	if k == "track_rule" then
		local what = n.rule == "open" and C.T("ouvertes à tous", "open to all") or n.rule == "toll" and C.Tf("ouvertes avec un péage de %s par passage", "open with a toll of %s per passage", G.coMoney(n.toll)) or C.T("privées", "private")
		return C.Tf("Voies de %s : %s.", "%s's tracks: %s.", nm(n.co), what)
	end
	if k == "road_rule" then
		return n.rule == "open" and C.Tf("Routes de %s : ouvertes à tous.", "%s's roads: open to all.", nm(n.co))
			or C.Tf("Routes de %s : privées.", "%s's roads: private.", nm(n.co))
	end
	-- (whole sentences: the words for open and private take the gender of stations or depots in other languages)
	if k == "stop_rule" then
		local t = n.rule == "open" and C.Tf("Gares et arrêts de %s : ouverts à tous.", "%s's stations and stops: open to all.", nm(n.co))
			or n.rule == "toll" and C.Tf("Gares et arrêts de %s : péage de %s par arrêt.", "%s's stations and stops: a toll of %s per stop.", nm(n.co), G.coMoney(n.fee))
			or C.Tf("Gares et arrêts de %s : privés.", "%s's stations and stops: private.", nm(n.co))
		return t .. (n.reset and C.T(" Pour toutes ses gares.", " For all its stations.") or "")
	end
	if k == "depot_rule" then
		return n.rule == "open" and C.Tf("Dépôts de %s : ouverts à tous.", "%s's depots: open to all.", nm(n.co))
			or n.rule == "toll" and C.Tf("Dépôts de %s : péage de %s par véhicule.", "%s's depots: a toll of %s per vehicle.", nm(n.co), G.coMoney(n.toll))
			or C.Tf("Dépôts de %s : privés.", "%s's depots: private.", nm(n.co))
	end
	return nil
end

-- (a field of G: the main chunk is at Lua's limit of 200 locals)
-- The other companies' stations that are not private (0.5.2: their rule, see mpfever_eco.lua's stationRule; before, their fee),
-- for the map (hud_share.txt), and the number of each company's stations that have a setting of their own (G.stopOwn, eco.txt).
-- The stations' keys are read only when some station has a setting of its own.
G.hudShare = function(reg, me)
	local E = C.eco()
	local ids, seen = {}, {}
	local own = {}
	local needKey = E == nil or next(reg.stationRule or {}) ~= nil or next(reg.shares or {}) ~= nil
	local function add(e) if type(e) == "number" and e >= 0 and not seen[e] then seen[e] = true; ids[#ids + 1] = e end end
	for _, sg in ipairs(R.entitiesWith("STATION_GROUP")) do
		local owner = R.ownerOf(sg)
		local oc = owner and CO.idOfEntity(reg, owner)
		if oc then
			local key = nil
			if needKey then
				local okk, k = pcall(R.sgKey, sg)
				key = okk and k or nil
			end
			local rule, isOwn = nil, false
			if E then
				local r, _, o = E.stationRule(reg, key, oc)
				rule, isOwn = r, o
			elseif key then
				rule = (C.shareFee(reg.shares, key) or 0) > 0 and "toll" or "private"
			end
			if isOwn then own[oc] = (own[oc] or 0) + 1 end
			if oc ~= me.id and rule and rule ~= "private" then
				add(sg)
				pcall(function()
					for _, stn in ipairs(api.engine.getComponent(sg, api.type.ComponentType.STATION_GROUP).stations) do
						add(stn)
						local okc, con = pcall(api.engine.system.streetConnectorSystem.getConstructionEntityForStation, stn)
						if okc then add(con) end
					end
				end)
			end
		end
	end
	G.stopOwn = own
	if os.getenv("MPFEVER_NOHUDSHARE") == "1" then return end
	table.sort(ids)
	local txt = table.concat(ids, " ")
	if txt == G.hudShareTxt then return end
	G.hudShareTxt = txt
	local f = C.IO.open(C.DIR .. BS .. "hud_share.txt", "wb")
	if not f then return end
	f:write(txt .. NL)
	f:close()
	K.coCtlSeq = K.coCtlSeq + 1
	local okT, tm = pcall(os.time)
	nativeCtl("hudshare " .. (((okT and tm or 0) % 1000000) * 100 + K.coCtlSeq % 100))
	log("companies: " .. #ids .. " entities of the stations the other companies share shown on the map")
end

-- The tracks the other companies opened, their segments and nodes (open_net.txt). 0.5.2: tracks are open by default, so the list
-- is in use in every companies game: only the track segments are looked at (R.entitiesWith("BASE_EDGE_TRACK"); before, every
-- segment of the map, streets included, with a component read each), and their owners are read again only when the number of
-- tracks or the open companies changed, or every 1800 frames (a sale or a merger changes owners without changing the number).
-- When the engine refuses to list the tracks, every segment as before; when listing them takes long, every 1800 frames instead of
-- 300 (G.openNetEvery). MPFEVER_OPENNETFAST=0: as before.
-- TF3 has no track component (api.type.ComponentType has BASE_EDGE and BASE_EDGE_STREET only): R.entitiesWith("BASE_EDGE_TRACK")
-- failed in every session and the component read of the fallback failed for every segment, so the list stayed empty and no company
-- could ever connect to another's open tracks (open_net.txt held nothing, "0 entities" in native.log). A track is a segment without
-- a street component, as the scenarios already tell them (see G.openTracks, which also keeps each segment's owner from one look to
-- the next instead of reading every segment again). MPFEVER_TRACKTYPE=0: as before (BASE_EDGE_TRACK, MPFEVER_OPENNETFAST read).
-- The objects other companies gave this company the right to build on (the right "b", mpfever_feat_share.lua), as the entities the
-- tools of this game let its player work on (the open_net.txt list, see IsOwnedByOtherPlayer in the native module): the
-- constructions of a station, a depot, a warehouse, and the companies that gave their network of tracks and roads. Returns the
-- entities, a signature of the grants (nil, "" when there is none) and the companies whose network it is. Made again when the
-- grants change, else every 3 minutes (it reads every construction of the map: on a big map, not every minute).
G.grantNet = function(me)
	local st = G.featSt
	local s = st and st.feat and st.feat.share
	if type(s) ~= "table" or type(s.grants) ~= "table" or #s.grants == 0 then return nil, "", {} end
	local want, nets, sig = {}, {}, {}
	for _, g in ipairs(s.grants) do
		if g.state == "active" and g.to == me.id and not g.unpaid and tostring(g.rights):find("b", 1, true) then
			if g.kind == "net" then nets[g.owner] = true
			elseif g.kind == "station" or g.kind == "depot" or g.kind == "warehouse" then want[g.kind .. "|" .. tostring(g.key)] = true end
			sig[#sig + 1] = g.id .. g.kind
		end
	end
	if #sig == 0 then return nil, "", {} end
	table.sort(sig)
	local gsig = table.concat(sig, ",")
	local C0 = G.grantNetCache
	if C0 and C0.sig == gsig and G.frames - C0.at < 10800 then return C0.ids, gsig, nets end
	local F = C.feat()
	local E = C.eco()
	local ids, seen = {}, {}
	local function add(e) if type(e) == "number" and e >= 0 and not seen[e] then seen[e] = true; ids[#ids + 1] = e end end
	if F and E and next(want) ~= nil then
		pcall(function()
			for _, sg in ipairs(R.entitiesWith("STATION_GROUP")) do
				local okk, key = pcall(R.sgKey, sg)
				if okk and want["station|" .. tostring(key)] then
					add(sg)
					for _, x in ipairs(E.stationEntities({ R = R }, sg)) do add(x) end
				end
			end
			for _, e in ipairs(R.entitiesWith("CONSTRUCTION")) do
				local okc, con = pcall(api.engine.getComponent, e, api.type.ComponentType.CONSTRUCTION)
				if okc and con then
					if con.depots and #con.depots > 0 then
						if want["depot|" .. tostring(E.depotKey(e))] then
							add(e)
							for i = 1, #con.depots do add(con.depots[i]) end
						end
					elseif E.isWarehouseFile(con.fileName) and want["warehouse|" .. tostring(E.warehouseKey(e))] then
						add(e)
					end
				end
			end
		end)
	end
	local changed = not C0 or C0.sig ~= gsig or C0.n ~= #ids
	G.grantNetCache = { sig = gsig, at = G.frames, ids = ids, n = #ids }
	if changed then log("share: " .. #ids .. " entity(ies) of the objects given to company " .. tostring(me.id) .. " are open to its tools") end
	return ids, gsig, nets
end

G.openNet = function(reg, me)
	local E = C.eco()
	if not E then return end
	local open, sig = {}, {}
	local grantIds, grantSig, grantNets = G.grantNet(me)
	if grantSig ~= "" then sig[#sig + 1] = "g" .. grantSig end
	-- (0.6.2: the roads of the companies whose road rule is open, see E.roadRule; roads[ent] = true)
	local roads = {}
	for _, co in ipairs(reg.list) do
		if co.ent and co.id ~= me.id then
			local r = E.trackRule(reg, co)
			if r.rule == "open" or r.rule == "toll" then open[co.ent] = true; sig[#sig + 1] = co.ent end
			if E.roadRule and E.roadRule(reg, co).rule == "open" then roads[co.ent] = true; sig[#sig + 1] = "r" .. co.ent end
			-- (a company that gave its network of tracks and roads to this one: all of it, whatever its rules)
			if grantNets[co.id] then open[co.ent] = true; roads[co.ent] = true; sig[#sig + 1] = "n" .. co.ent end
		end
	end
	-- ((0.8.17, speed) nothing built since the last look and the same open companies: the list is the same, the look is skipped)
	if os.getenv("MPFEVER_TRACKTYPE") ~= "0" and G.openNetSkip(me, sig) then return end
	local ids, seen = {}, {}
	local function add(e) if type(e) == "number" and e >= 0 and not seen[e] then seen[e] = true; ids[#ids + 1] = e end end
	if os.getenv("MPFEVER_TRACKTYPE") ~= "0" then
		G.openTracks(open, sig, me, add, roads)
	else
		local fast = os.getenv("MPFEVER_OPENNETFAST") ~= "0" and not G.openNetAll
		local edges = {}
		if #sig > 0 then
			if fast then
				local t0 = os.clock()
				edges = R.entitiesWith("BASE_EDGE_TRACK")
				local ms = math.floor((os.clock() - t0) * 1000 + 0.5)
				if #edges == 0 and R.loopErrors.BASE_EDGE_TRACK then
					G.openNetAll = true
					fast = false
					log("companies: open tracks: the engine does not list the tracks (" .. tostring(R.loopErrors.BASE_EDGE_TRACK) .. "): every segment is looked at")
					edges = R.allEdges()
				else
					G.openNetEvery = ms > 100 and 1800 or 300
					G.openNetLogs = (G.openNetLogs or 0) + 1
					if G.openNetLogs <= 5 then log("companies: open tracks: " .. #edges .. " track segment(s) listed in " .. ms .. " ms") end
				end
			else
				edges = R.allEdges()
			end
		end
		if fast then
			local key = me.id .. "|" .. table.concat(sig, " ") .. "|" .. #edges
			if key == G.openNetKey and G.frames - (G.openNetFull or -100000) < 1800 then return end
			G.openNetKey = key
			G.openNetFull = G.frames
		end
		for _, e in ipairs(edges) do
			local okc, po = pcall(api.engine.getComponent, e, api.type.ComponentType.PLAYER_OWNED)
			if okc and po and open[po.player] then
				local isTrack = fast
				if not isTrack then
					local okt, tr = pcall(api.engine.getComponent, e, api.type.ComponentType.BASE_EDGE_TRACK)
					isTrack = okt and tr ~= nil
				end
				if isTrack then
					add(e)
					pcall(function()
						local be = api.engine.getComponent(e, api.type.ComponentType.BASE_EDGE)
						add(be.node0)
						add(be.node1)
					end)
				end
			end
		end
	end
	for _, e in ipairs(grantIds or {}) do add(e) end
	G.openNetSkipKey, G.openNetSkipNext = G.openNetSkipNext, nil
	table.sort(ids)
	local txt = table.concat(ids, " ")
	if txt == G.openNetTxt then return end
	G.openNetTxt = txt
	local f = C.IO.open(C.DIR .. BS .. "open_net.txt", "wb")
	if not f then return end
	f:write(txt .. NL)
	f:close()
	K.coCtlSeq = K.coCtlSeq + 1
	local okT, tm = pcall(os.time)
	nativeCtl("opennet " .. (((okT and tm or 0) % 1000000) * 100 + K.coCtlSeq % 100))
	log("companies: " .. #ids .. " entities of the tracks the other companies opened")
end

-- (0.8.17, speed) Whether G.openNet may skip its look: the street graph's look (G.openTracks) took 30 to 40 ms every 300 frames on
-- the interface's thread on Andy's and berni1212's map (6 444 segments; up to 114 ms), a hitch every 5 s, though the list only
-- changes with a build or the companies' rules. Skipped when no build was made since the last look (the simulation's count of
-- builds, G.simBuildIds: every game's own, replayed and the computer companies' builds), the open companies are the same and
-- the last whole look is less than 1800 frames old (a sale or a merger changes owners without a build, as before).
-- MPFEVER_OPENNETSKIP=0: a look every time, as before
G.openNetSkip = function(me, sig)
	if os.getenv("MPFEVER_OPENNETSKIP") == "0" then return false end
	local b = G.simBuildIds
	local nb = -1
	if type(b) == "table" then nb = (tonumber(b.n0) or 0) + (type(b.list) == "table" and #b.list or 0) end
	local key = tostring(me and me.id) .. "|" .. table.concat(sig, " ") .. "|" .. nb
	if key == G.openNetSkipKey and G.openNetTxt ~= nil and G.frames - (G.openNetFull or -100000) < 1800 then return true end
	-- (kept by G.openNet once its look went through: a look that failed is made again at the next turn, the review)
	G.openNetSkipNext = key
	return false
end

-- (G.openNet) the track segments of the open companies (open: their player entities) and their nodes, through add. Every segment of
-- the street graph is listed by its map of nodes to segments, which also gives each segment's nodes (no segment is read for them).
-- Each segment's owner is read once and kept (G.openNetCache) while the segment has the same nodes (an id the engine gives again to
-- another segment has other nodes); every owner is read again when the open companies change and every 1800 frames (a sale or a
-- merger changes owners without changing the segments). Whether a segment is a track (no street component) is read only for the
-- segments of an open company, once. The whole look is timed: over 100 ms, G.openNet runs every 1800 frames instead of 300.
G.openTracks = function(open, sig, me, add, roads)
	roads = roads or {}
	local t0 = os.clock()
	if #sig == 0 then G.openNetCache = nil; return end
	local key = me.id .. "|" .. table.concat(sig, " ")
	if key ~= G.openNetSig or not G.openNetCache or G.frames - (G.openNetFull or -100000) >= 1800 then
		G.openNetSig, G.openNetFull, G.openNetCache = key, G.frames, {}
	end
	local cache = G.openNetCache
	local map = {}
	pcall(function() map = api.engine.system.streetSystem.getNode2SegmentMap() end)
	local ends, list = {}, {}
	for n, segs in pairs(map) do
		local k = 0
		pcall(function() k = #segs end)
		for i = 1, k do
			local e = segs[i]
			if type(e) == "number" and type(n) == "number" then
				local p = ends[e]
				if not p then p = {}; ends[e] = p; list[#list + 1] = e end
				p[#p + 1] = n
			end
		end
	end
	local PO, ST = api.type.ComponentType.PLAYER_OWNED, api.type.ComponentType.BASE_EDGE_STREET
	local reads, tracks = 0, 0
	for _, e in ipairs(list) do
		local p = ends[e]
		local a, b = p[1], p[2] or p[1]
		if a > b then a, b = b, a end
		local c = cache[e]
		if not c or c.a ~= a or c.b ~= b then
			reads = reads + 1
			local okc, po = pcall(api.engine.getComponent, e, PO)
			c = { a = a, b = b, o = (okc and po and po.player) or false }
			cache[e] = c
		end
		if c.o and (open[c.o] or roads[c.o]) then
			if c.t == nil then
				local okS, s = pcall(api.engine.getComponent, e, ST)
				c.t = okS and s == nil
			end
			-- (a track of a company with open tracks, a street of a company with open roads)
			if (c.t and open[c.o]) or (not c.t and roads[c.o]) then
				tracks = tracks + 1
				add(e)
				for _, n in ipairs(p) do add(n) end
			end
		end
	end
	for e in pairs(cache) do if not ends[e] then cache[e] = nil end end
	local ms = math.floor((os.clock() - t0) * 1000 + 0.5)
	G.openNetEvery = ms > 100 and 1800 or 300
	G.openNetLogs = (G.openNetLogs or 0) + 1
	if G.openNetLogs <= 5 then
		log("companies: open tracks: " .. tracks .. " track or road segment(s) of the open companies, " .. #list .. " segment(s) looked at, " .. reads .. " owner(s) read, " .. ms .. " ms")
	end
end

-- The finance window's line of a shipped native build (JournalEntry.Construction key), where its builder's game booked it and
-- where the difference its replay costs here is booked (REFUND.book): a construction (station, depot, warehouse), stops and
-- signals, tracks, streets, else a removal (bulldozer)
G.costKind = function(a)
	local m = type(a.args) == "table" and type(a.args[1]) == "table" and a.args[1] or {}
	local sp = type(m.proposal) == "table" and m.proposal or {}
	for _, ce in ipairs(m.toAdd or {}) do
		local f = tostring(type(ce) == "table" and ce.fileName or ""):lower()
		-- (the town buildings a street moves: not the build's)
		if f:find("building") or f:find("/town") or f:find("industry") then goto continue end
		if f:find("depot") then return "DEPOT" end
		if f:find("warehouse") then return "WAREHOUSE" end
		if f:find("station") or f:find("airport") or f:find("airfield") or f:find("harbor") or f:find("port") or f:find("stop") then return "STATION" end
		if f ~= "" then return "OTHER" end
		::continue::
	end
	local objs = sp.edgeObjectsToAdd or {}
	if #objs > 0 then
		for _, o in ipairs(objs) do if type(o) == "table" and (o.category == 0 or o.category == nil) then return "STATION" end end
		return "SIGNAL"
	end
	local segs = sp.addedSegments or {}
	if #segs > 0 then
		for _, sg in ipairs(segs) do if type(sg) == "table" and sg.type == 1 then return "TRACK" end end
		return "STREET"
	end
	if #(m.toRemove or {}) > 0 or #(sp.removedSegments or {}) > 0 then return "BULLDOZER" end
	return nil
end

-- ---------------------------------------------------------------- the others' build previews (0.5.0)
-- What a player's build tool shows before the click (a street, a track, a station, a stop), the others see on the ground in
-- their games while it shows: a chain of circles along its segments, a circle where a construction goes, in the builder's
-- company colour (the game's mission zones, as the pending builds' circles: nothing of it reaches the world). Sent at most four
-- times a second while the tool shows, and gone after its build or 1.5 s without a new proposal (the tool closed); a preview not
-- heard of again for 6 s is taken away. The host's setting (MPFEVER_PREVIEWS=0) turns them off on every game.
G.pv = { lastEv = -1000, sentAt = -1000, sending = false, shown = {}, out = 0, logged = {} }
G.PV_TOOLS = { streetBuilder = "street", trackBuilder = "track", constructionBuilder = "construction", streetTerminalBuilder = "stop" }
G.pvPoints = function(param)
	local pts, r = {}, 6
	-- the tool's event gives { Proposal, ProposalData } by position (as the game's missions read it: mission_sim.script)
	local pr = type(param) == "table" and (param[1] or param.proposal) or param
	local sp = pr and pr.proposal
	local nodes = {}
	local function V(v) if v == nil then return nil end return { x = v.x or v[1], y = v.y or v[2], z = v.z or v[3] } end
	if sp then
		pcall(function() for i = 1, #sp.addedNodes do local n = sp.addedNodes[i]; nodes[n.entity] = V(n.comp.position) end end)
		local function pos(e)
			if nodes[e] then return nodes[e] end
			local ok, bn = pcall(function() return api.engine.getComponent(e, api.type.ComponentType.BASE_NODE) end)
			return ok and bn and V(bn.position) or nil
		end
		local segs = {}
		pcall(function() for i = 1, #sp.addedSegments do segs[#segs + 1] = sp.addedSegments[i].comp end end)
		local total = 0
		local geo = {}
		for _, c in ipairs(segs) do
			local p0, p1 = pos(c.node0), pos(c.node1)
			if p0 and p1 then
				local t0, t1 = V(c.tangent0) or { x = 0, y = 0 }, V(c.tangent1) or { x = 0, y = 0 }
				local len = math.sqrt((p1.x - p0.x) ^ 2 + (p1.y - p0.y) ^ 2)
				total = total + len
				geo[#geo + 1] = { p0 = p0, p1 = p1, t0 = t0, t1 = t1, len = len }
			end
		end
		local step = math.max(10, total / 150)
		for _, g in ipairs(geo) do
			local n = math.max(1, math.ceil(g.len / step))
			for k = 0, n do
				local t = k / n
				local h00, h10, h01, h11 = 2 * t ^ 3 - 3 * t ^ 2 + 1, t ^ 3 - 2 * t ^ 2 + t, -2 * t ^ 3 + 3 * t ^ 2, t ^ 3 - t ^ 2
				pts[#pts + 1] = { math.floor((h00 * g.p0.x + h10 * g.t0.x + h01 * g.p1.x + h11 * g.t1.x) * 10 + 0.5) / 10,
					math.floor((h00 * g.p0.y + h10 * g.t0.y + h01 * g.p1.y + h11 * g.t1.y) * 10 + 0.5) / 10 }
			end
		end
	end
	-- the constructions it places: a circle each, where it goes
	pcall(function()
		for i = 1, #pr.toAdd do
			local tf = pr.toAdd[i].transf
			local x, y = tf[13], tf[14]
			if type(x) == "number" and type(y) == "number" then pts[#pts + 1] = { math.floor(x * 10 + 0.5) / 10, math.floor(y * 10 + 0.5) / 10, 30 } end
		end
	end)
	while #pts > 220 do table.remove(pts) end
	return pts, r
end
G.previewOut = function(tool, param)
	local kind = G.PV_TOOLS[tool]
	if not kind or not G.session.started then return end
	G.pv.lastEv = G.frames
	if G.frames - G.pv.sentAt < 15 then return end
	local okP, pts, r = pcall(G.pvPoints, param)
	local why = not okP and tostring(pts) or nil
	if not okP then pts, r = {}, 6 end
	-- (logged once per tool when it has points, and the first empty ones with what the event gave, to see why)
	local lk = tool .. (#pts > 0 and "" or ":empty")
	G.pv.logged[lk] = (G.pv.logged[lk] or 0) + 1
	if G.pv.logged[lk] == 1 then
		local shape = ""
		if #pts == 0 then
			pcall(function()
				local t = {}
				for k, v in pairs(type(param) == "table" and param or {}) do t[#t + 1] = tostring(k) .. "=" .. type(v) end
				shape = " (event " .. type(param) .. " {" .. table.concat(t, ",") .. "}" .. (why and (", " .. why) or "") .. ")"
			end)
		end
		log("build preview of the " .. kind .. " tool: " .. #pts .. " point(s) sent to the others" .. shape)
	end
	if #pts == 0 then return end
	G.pv.sentAt = G.frames
	G.pv.sending = true
	local color = nil
	pcall(function() for _, c in ipairs((R.CO or {}).list or {}) do if c.id == G.myCo then color = c.color end end end)
	send("preview", { k = kind, r = r, c = color or G.coMyColor(), pts = pts })
end
G.previewGone = function()
	if not G.pv.sending then return end
	G.pv.sending = false
	send("preview", { k = "", pts = {} })
end
G.previewClear = function(who)
	local s = G.pv.shown[who]
	if not s then return end
	for k = 1, s.n do pcall(api.gui.mission.removeZone, "mpfever_pv_" .. s.tag .. "_" .. k) end
	G.pv.shown[who] = nil
end
-- Signals on the map (0.5.14, idea G3 of 0.6): a player picks a kind in the MPFever window (here, watch out, build here), then
-- clicks the map; every game draws a circle there for 12 s, of the kind's colour with the player's colour in its middle, and
-- tells it in the chat (ping_journal.txt, read by the window). The interface only: nothing in the simulation, nothing replayed;
-- the launcher passes the message on as it does the build previews. A dedicated server's game shows none.
-- MPFEVER_PINGS=0: no signal.
G.pings = {}
G.PING_KINDS = { here = { 0.15, 0.7, 1.0 }, warn = { 1.0, 0.3, 0.1 }, build = { 0.25, 0.95, 0.3 } }
G.pingArm = function(p)
	if os.getenv("MPFEVER_PINGS") == "0" or type(p) ~= "table" or not G.PING_KINDS[p.k] then return end
	G.pingArmed = { k = p.k, till = os.clock() + 15 }
	log("map signal armed: " .. p.k .. " (the next click on the map places it)")
end
G.pingClick = function(name, param)
	local a = G.pingArmed
	G.pingArmed = nil
	if not a or os.clock() > a.till then return end
	local pos = nil
	if name == "select-world" and type(param) == "table" and type(param.pos) == "table" then pos = param.pos end
	if not pos then
		local m = api.gui.mouse
		if m and m.hasTerrainPosition and m.hasTerrainPosition() then pos = m.getTerrainPosition() end
	end
	local x, y, z = tonumber(pos and pos.x), tonumber(pos and pos.y), tonumber(pos and pos.z)
	if not (x and y) then log("map signal: no ground under the click"); return end
	-- (one signal every 2 s at most)
	if G.pingLast and G.frames - G.pingLast < 120 and G.frames >= G.pingLast then return end
	G.pingLast = G.frames
	local p = { x = x, y = y, z = z or 0, k = a.k, c = G.coMyColor and G.coMyColor() or nil, r = 60 }
	send("ping", p)
	H.ping(G.me, p, true)
end
H.ping = function(from, p, mine)
	if os.getenv("MPFEVER_PINGS") == "0" or C.SERVER or type(p) ~= "table" then return end
	if from == G.me and not mine then return end
	local x, y, z = tonumber(p.x), tonumber(p.y), tonumber(p.z) or 0
	local kind = G.PING_KINDS[p.k]
	-- (a number of the map: no NaN, no infinity)
	if not (kind and x and y and x == x and y == y and math.abs(x) < 1e6 and math.abs(y) < 1e6 and z == z and math.abs(z) < 1e5) then return end
	local who = tostring(from or "?"):gsub("%c", " ")
	-- (three signals of one player at most at a time: its oldest one goes)
	local mineN, oldest = 0, nil
	for key, s in pairs(G.pings) do
		if s.who == who then mineN = mineN + 1; if not oldest or s.till < G.pings[oldest].till then oldest = key end end
	end
	if mineN >= 3 and oldest then pcall(api.gui.mission.removeZone, oldest); pcall(api.gui.mission.removeZone, oldest .. "_c"); G.pings[oldest] = nil end
	G.pingN = (G.pingN or 0) + 1
	local key = "mpfever_ping_" .. G.pingN
	local r = math.max(25, math.min(200, tonumber(p.r) or 60))
	pcall(api.gui.mission.setZoneCircle, key, api.type.Vec2f.new(x, y), r, true, api.type.Vec4f.new(kind[1], kind[2], kind[3], 0.45), false, false)
	if type(p.c) == "number" then
		local cr, cg, cb = CO.rgb(p.c)
		pcall(api.gui.mission.setZoneCircle, key .. "_c", api.type.Vec2f.new(x, y), r / 3, true, api.type.Vec4f.new(cr, cg, cb, 0.7), false, false)
	end
	G.pings[key] = { till = G.frames + 720, who = who }
	C.appendFile(C.DIR .. BS .. "ping_journal.txt", table.concat({ tostring(os.time()), who, p.k, string.format("%.1f", x), string.format("%.1f", y), string.format("%.1f", z) }, "\t") .. NL)
	log("map signal of " .. who .. " (" .. p.k .. ") shown at " .. math.floor(x) .. "," .. math.floor(y))
end
-- Map signal scenario (MPFEVER_SCENARIO=pingtest): the host places a "watch out" signal at the middle of the map as a click
-- would; the client's mod.log must say "map signal of ... shown", and the circle goes after 12 s on both games
H.pingtest = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	if C.ROLE ~= "host" then AUTO.results[1] = "nothing placed here (the host places it)"; return autoFinish() end
	G.pingArm({ k = "warn" })
	local okc, errc = pcall(G.pingClick, "select-world", { pos = { x = 0, y = 0, z = 0 } })
	AUTO.results[1] = "signal placed at 0,0: " .. (okc and "sent" or tostring(errc))
	G.waits[#G.waits + 1] = { at = G.frames + 60 * 15, fn = function()
		local n = 0
		for _ in pairs(G.pings) do n = n + 1 end
		AUTO.results[#AUTO.results + 1] = n .. " signal(s) still drawn after 15 s (0 expected)"
		autoFinish()
	end }
end

-- (0.6) Tenders scenario (MPFEVER_SCENARIO=tenders, one company per player: MPFEVER_COMPANIES=separate; MPFEVER_TDGOAL=n on the
-- host advised, MPFEVER_SPEED=4 to let the months pass): the host switches the game option "tenders" on as its lobby would
-- (G.featOpts, the session's options: MPFEVER_TDOPTS, else "tenders=1;tenders.freq=3"), its game sends f_opts, every game applies
-- it, the host's module publishes tender 1 (f_tenders_new). The host's results say when the first tender came and what it is,
-- after MPFEVER_TDWAIT more seconds (20) each company's count; the client's say what its game holds (the same tenders, the same
-- signature, the window's file, the chat notice). Compare both games' "signature" lines and the final "sync:" line.
H.tenders = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	local function S() local st = G.featSt; return type(st) == "table" and type(st.feat) == "table" and st.feat.tenders or nil end
	local function report(prefix)
		local st, s = G.featSt or {}, S()
		AUTO.results[#AUTO.results + 1] = prefix .. "options '" .. tostring(st.optsText) .. "' (" .. tostring(st.optsMode) .. ")"
		if not s then AUTO.results[#AUTO.results + 1] = "no tenders state"; return end
		for _, t in ipairs(s.open or {}) do
			local pr = {}
			for k, n in pairs(t.prog or {}) do pr[#pr + 1] = "company " .. k .. "=" .. n end
			table.sort(pr)
			AUTO.results[#AUTO.results + 1] = "open #" .. tostring(t.id) .. " " .. tostring(t.kind) .. " " .. tostring(t.a and t.a.name) .. (t.b and (" - " .. tostring(t.b.name)) or "")
				.. (t.cargo and (" " .. t.cargo) or "") .. ", goal " .. tostring(t.goal) .. ", bonus " .. tostring(t.prize) .. ", until month " .. tostring(t.deadline)
				.. ": " .. (#pr > 0 and table.concat(pr, ", ") or "nobody counted yet")
		end
		local F = C.feat()
		local M = F and F.byId and F.byId.tenders
		AUTO.results[#AUTO.results + 1] = "signature " .. tostring(M and M.signature and M.signature(st))
		local f = C.IO.open(C.DIR .. BS .. "feat_tenders_list.txt", "rb")
		local n = 0
		if f then for _ in (f:read("*a") or ""):gmatch("[^\n]+") do n = n + 1 end f:close() end
		AUTO.results[#AUTO.results + 1] = "window file feat_tenders_list.txt: " .. (f and (n .. " lines") or "MISSING")
		local c = C.IO.open(C.DIR .. BS .. "chat.txt", "rb")
		local told = false
		if c then
			-- (the notice in French or English; another language's is not recognised here)
			local all = (c:read("*a") or ""):lower()
			c:close()
			told = all:find("tender #", 1, true) ~= nil or all:find("appel d'offres n", 1, true) ~= nil
		end
		AUTO.results[#AUTO.results + 1] = "chat notice of a tender: " .. (told and "yes" or "NO")
	end
	if G.cmode ~= "separate" then AUTO.results[1] = "the tenders need one company per player (MPFEVER_COMPANIES=separate)"; return autoFinish() end
	if C.ROLE ~= "host" then
		report("")
		return autoFinish()
	end
	G.featOpts = os.getenv("MPFEVER_TDOPTS") or "tenders=1;tenders.freq=3"
	G.featOptsAt = nil
	log("AUTOTEST tenders: the session's options are now " .. G.featOpts)
	local t0 = G.frames
	local function poll()
		local s = S()
		if s and (tonumber(s.seq) or 0) >= 1 then
			AUTO.results[#AUTO.results + 1] = "tender 1 published after " .. math.floor((G.frames - t0) / 60) .. " s"
			local secs = tonumber(os.getenv("MPFEVER_TDWAIT") or "") or 20
			G.waits[#G.waits + 1] = { at = G.frames + secs * 60, fn = function() report("after " .. secs .. " s more: ") autoFinish() end }
			return
		end
		if G.frames - t0 > 90 * 60 then
			report("NO tender within 90 s: ")
			return autoFinish()
		end
		G.waits[#G.waits + 1] = { at = G.frames + 120, fn = poll }
	end
	G.waits[#G.waits + 1] = { at = G.frames + 120, fn = poll }
end

-- (0.6) Competition scenario (MPFEVER_SCENARIO=markettest, one company per player with two companies at least): the host asks
-- its MPFever.exe for the game option "market" (the "opt" request of the window's Game tab), every game applies it (f_opts),
-- the host's game measures the market shares and sends them (f_market_snap, mpfever_feat_market.lua); each game says what it
-- applied (the month, its towns, industries and alerts: compare the two games' lines) and how many lines its window file has,
-- then shows the window's Competition tab (ui_tab_req.txt, as wintabs). 90 s after its part the host asks for the option off
-- again (the test profile's game options as before). Nothing of it runs without the scenario.
H.markettest = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	local t0 = G.frames
	local function say(line) AUTO.results[#AUTO.results + 1] = line; log("AUTOTEST markettest: " .. line) end
	if G.cmode ~= "separate" then say("skipped: one company per player only"); return autoFinish() end
	local function opt(arg)
		local f = C.IO.open(C.DIR .. BS .. "menu_req.txt", "wb")
		if f then f:write(tostring(os.time()) .. ".mkt" .. G.frames .. TAB .. "opt" .. TAB .. arg .. TAB .. tostring(C.NAME or "") .. TAB .. NL); f:close() end
		log("AUTOTEST markettest: opt " .. arg .. " asked to MPFever.exe")
	end
	if C.ROLE == "host" then opt("market=1") end
	local stage, tabSeq = "option", nil
	local function poll()
		local st = G.featSt or {}
		local S = type(st.feat) == "table" and st.feat.market or nil
		local secs = math.floor((G.frames - t0) / 60)
		if stage == "option" then
			if type(st.opts) == "table" and st.opts.market == "1" then
				say("option on in the game after " .. secs .. " s (" .. tostring(st.optsText) .. ")")
				stage = "measure"
			elseif secs > 60 then
				say("option NOT on after 60 s (the game has " .. tostring(st.optsText) .. ")")
				return autoFinish()
			end
		end
		if stage == "measure" then
			if type(S) == "table" and S.month ~= nil then
				local nco = 0
				for _, t in ipairs(type(S.towns) == "table" and S.towns or {}) do nco = nco + #(t.cos or {}) end
				say("measure of month " .. tostring(S.month) .. " applied after " .. secs .. " s: " .. #(S.towns or {}) .. " town(s), " .. nco
					.. " company share(s), " .. #(S.ind or {}) .. " industry(ies), alert number " .. tostring(S.seq))
				local n = 0
				local f = C.IO.open(C.DIR .. BS .. "feat_market_shares.txt", "rb")
				if f then for _ in (f:read("*a") or ""):gmatch("[^" .. NL .. "]+") do n = n + 1 end; f:close() end
				say("window file feat_market_shares.txt: " .. n .. " line(s)")
				tabSeq = tostring(900 + (G.frames % 90))
				local q = C.IO.open(C.DIR .. BS .. "ui_tab_req.txt", "wb")
				if q then q:write("f_market" .. TAB .. tabSeq .. NL); q:close() end
				stage, t0 = "tab", G.frames
			elseif secs > 120 then
				say("NO measure applied after 120 s (two companies at least? see 'feat market:' in mod.log)")
				return autoFinish()
			end
		elseif stage == "tab" then
			if G.frames - t0 < 240 then G.waits[#G.waits + 1] = { at = G.frames + 60, fn = poll }; return end
			local s = ""
			local fr = C.IO.open(C.DIR .. BS .. "ui_tab_shown.txt", "rb")
			if fr then s = fr:read("*a") or ""; fr:close() end
			local seq, asked, shown, result, rows = s:match("^(%d+)" .. TAB .. "([^" .. TAB .. "]*)" .. TAB .. "([^" .. TAB .. "]*)" .. TAB .. "([^" .. TAB .. "]*)" .. TAB .. "(%d+)")
			if seq ~= tabSeq then say("Competition tab NOT DRAWN (no answer from the interface)")
			else say("Competition tab drawn as " .. tostring(shown) .. ", " .. tostring(result) .. ", " .. tostring(rows) .. " rows") end
			if C.ROLE == "host" then G.waits[#G.waits + 1] = { at = G.frames + 90 * 60, fn = function() opt("market=0") end } end
			return autoFinish()
		end
		G.waits[#G.waits + 1] = { at = G.frames + 60, fn = poll }
	end
	G.waits[#G.waits + 1] = { at = G.frames + 60, fn = poll }
end

-- Territories scenario (0.6, MPFEVER_SCENARIO=terrtest, one company per player, the host then the client): the host's game puts
-- the game options "territory" and "handicap" into the game as its session's (MPFEVER_TERRTEST_OPTS, else every player at 50 %
-- of the start money and a 2 km territory for 5 years), then each game claims the biggest town its company may claim from the
-- module's own claim list, as the window's button does. Each game checks its claim in its state and its circle on the ground;
-- the client also checks that a station put at the host's town is turned down by the tool's hook (a proposal as the tool's
-- event gives it) and its own handicap. "AUTOTEST terrtest:" lines in mod.log; the sync check afterwards says whether both
-- games hold the same.
H.terrtest = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	local function note(t) AUTO.results[#AUTO.results + 1] = t; log("AUTOTEST terrtest: " .. t) end
	local F = C.feat()
	local M = F and (F.load(log) and F.byId.territory)
	if not (K.FEAT and M) then note("FAILED: no options host or no territory module here"); return autoFinish() end
	if G.cmode ~= "separate" then note("FAILED: one company per player needed (this session: " .. tostring(G.cmode) .. ")"); return autoFinish() end
	if C.ROLE == "host" then
		G.featOpts = os.getenv("MPFEVER_TERRTEST_OPTS") or "handicap=1;handicap.money=50;territory=1"
		G.featOptsAt = nil
		note("session options set to " .. G.featOpts)
	end
	local tries = 0
	local function claimed()
		local st = G.featSt or {}
		local s = type(st.feat) == "table" and st.feat.territory or nil
		local mine = s and s.terr and s.terr[tostring(G.myCo)]
		if not mine then
			if tries < 3 then tries = tries + 1; G.waits[#G.waits + 1] = { at = G.frames + 600, fn = claimed }; return end
			note("FAILED: no territory of company " .. tostring(G.myCo) .. " in the state after 40 s")
			return autoFinish()
		end
		note("territory of company " .. G.myCo .. ": " .. tostring(mine.name) .. " at " .. tostring(mine.x) .. "," .. tostring(mine.y) .. ", radius " .. tostring(mine.r)
			.. ", until " .. tostring(mine.untilT))
		note("its circle drawn here: " .. ((M.drawn or {})["mpfever_terr_" .. G.myCo] and "yes" or "NO"))
		local hc = s.hc and s.hc[tostring(G.myCo)]
		note("handicap of company " .. G.myCo .. ": " .. (hc and (hc.pct .. " %, " .. hc.amount) or "none") .. (G.myCo == 1 and " (the savegame's company: none expected)" or ""))
		-- (the client: a station at another company's town, as the station tool's event gives it, must be turned down)
		for k, t in pairs(s.terr or {}) do
			if tonumber(k) ~= G.myCo and not t.ended then
				local m = { __mat = true }
				for i = 1, 16 do m[i] = 0 end
				m[1], m[6], m[11], m[16], m[13], m[14] = 1, 1, 1, 1, t.x + 10, t.y + 10
				local prop = { toAdd = { { fileName = "station/rail/modular_station/modular_station.con", transf = m, construction = { stations = { 1 }, depots = {} } } },
					toRemove = {}, proposal = { edgeObjectsToAdd = {} } }
				local okv, r = pcall(F.guiVeto, "constructionBuilder", "builder.proposalCreate", { prop, { errorState = { critical = false } } }, G.featSt, G.featBridge())
				local said = nil
				if okv and type(r) == "table" then for text in pairs(r.errorMessages or {}) do said = text end end
				note("a station at " .. tostring(t.name) .. " (company " .. k .. "): " .. (said and ("turned down: " .. said) or ("NOT turned down" .. (okv and "" or (": " .. tostring(r))))))
				m[13], m[14] = mine.x, mine.y
				local okw, r2 = pcall(F.guiVeto, "constructionBuilder", "builder.proposalCreate", { prop, { errorState = { critical = false } } }, G.featSt, G.featBridge())
				note("a station at its own town: " .. ((okw and r2 == nil) and "allowed" or "TURNED DOWN"))
			end
		end
		autoFinish()
	end
	-- (the options in the game first: the host's f_opts, every game at the same step)
	local waited = 0
	local function claim()
		local st = G.featSt or {}
		if not (F.on(st.opts, "territory")) then
			waited = waited + 1
			if waited < 12 then G.waits[#G.waits + 1] = { at = G.frames + 300, fn = claim }; return end
			note("FAILED: the option territory not in the game after 60 s (its options: " .. tostring(st.optsText) .. ")")
			return autoFinish()
		end
		note("the game's options: " .. tostring(st.optsText))
		local B = G.featBridge()
		local _, env = F.moduleOn("territory", st, B)
		local town = nil
		for _, t in ipairs(M.towns()) do
			if M.canClaim(st, env, G.myCo, t.x, t.y) then town = t; break end
		end
		if not town then note("FAILED: no town this company may claim"); return autoFinish() end
		M.townList = M.townList or {}
		M.townList[#M.townList + 1] = town
		local okr, sent = pcall(F.request, "territory", "claim", tostring(town.e), st, B)
		note("claim of " .. town.name .. " (town " .. town.e .. "): " .. (okr and "asked" or tostring(sent)))
		G.waits[#G.waits + 1] = { at = G.frames + 600, fn = claimed }
	end
	G.waits[#G.waits + 1] = { at = G.frames + 120, fn = claim }
end

-- (0.6) Stock market scenario (MPFEVER_SCENARIO=stocktest on both games, one company per player, the game option "stock" on in the
-- host's lobby (or gameopts=stock=1 in its mpfever_settings.txt), MPFEVER_STOCKPROTECT=0 on both games for a savegame younger than
-- 2 game years, MPFEVER_TOGETHER=1 so that both games run it at once (the launcher waits 300 s), MPFEVER_SPEED=4 advised): once
-- the stock market opens (the game month after the option came), the client buys 2 shares of company MPFEVER_STOCKTARGET (1, the
-- host's, by default) and sells 1 back; with MPFEVER_STOCKTAKEOVER=1 it then buys up to 5 over the next months and takes the
-- company over (its players get a new company; a computer company is retired). Each game notes the stock market's state at every
-- change and its companies' money at the end: the two logs must show the same states, and the checks no resynchronisation.
-- Without MPFEVER_TOGETHER=1 the host only notes the state it has (the launcher runs the host's part first, then the client's).
H.stocktest = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	local function note(t) AUTO.results[#AUTO.results + 1] = t; log("AUTOTEST " .. t) end
	local function S() local st = G.featSt; return st and type(st.feat) == "table" and st.feat.stock or nil end
	if not (G.co and G.myCo) then
		-- (the client's company may come a moment after the scenario starts, MPFEVER_TOGETHER starts both at once: again in 2 s,
		-- for a minute)
		G.stockWaited = (G.stockWaited or 0) + 1
		if G.stockWaited <= 30 then
			AUTO.running = false
			G.waits[#G.waits + 1] = { at = G.frames + 120, fn = function() H.stocktest(from, p) end }
			return
		end
		note("stocktest: not in the companies mode"); return autoFinish()
	end
	local function sorted(t) local ks = {} for k in pairs(t or {}) do ks[#ks + 1] = k end table.sort(ks, function(a, b) return tostring(a) < tostring(b) end) return ks end
	-- (the state as both games must have it: the month, the prices, the holdings, the computer companies retired)
	local function sig()
		local s = S()
		if not s then return "none" end
		local t = { "month " .. tostring(s.month) }
		for _, k in ipairs(sorted(s.price)) do t[#t + 1] = "price" .. k .. "=" .. tostring(s.price[k]) end
		for _, k in ipairs(sorted(s.hold)) do
			for _, h in ipairs(sorted(s.hold[k])) do t[#t + 1] = "hold" .. k .. "/" .. h .. "=" .. tostring(s.hold[k][h]) end
		end
		local r = sorted(s.retired)
		if #r > 0 then t[#t + 1] = "retired " .. table.concat(r, ",") end
		return table.concat(t, " ")
	end
	local function moneyNote()
		for _, c in ipairs(G.co.list) do
			local b = nil
			if c.ent then pcall(function() b = api.engine.util.finance.getPlayersBalance(c.ent) end) end
			note("company " .. c.id .. " " .. tostring(c.gone or "playing") .. " money " .. tostring(b))
		end
	end
	local target = tonumber(os.getenv("MPFEVER_STOCKTARGET") or "") or 1
	local takeover = os.getenv("MPFEVER_STOCKTAKEOVER") == "1"
	local function held() local s = S(); return math.floor(tonumber(s and s.hold and s.hold[tostring(target)] and s.hold[tostring(target)][tostring(G.myCo)]) or 0) end
	local function ask(kind, payload) local okR, errR = pcall(G.featRequest, { m = "stock", kind = kind, payload = payload }); if not okR then note(kind .. " failed: " .. tostring(errR)) end end
	local since, lastSig, done = os.clock(), nil, false
	local mine = G.myCo
	local together = os.getenv("MPFEVER_TOGETHER") == "1"
	-- (each game: the state at every change, every 2 s; the host's part ends after 270 s, the launcher waits 300 s)
	local function watch()
		local s = sig()
		if s ~= lastSig then lastSig = s; note("stock state: " .. s) end
		if done or (C.ROLE == "host" and (not together or os.clock() - since > 270)) or os.clock() - since > 290 then
			moneyNote()
			return autoFinish()
		end
		G.waits[#G.waits + 1] = { at = G.frames + 120, fn = watch }
	end
	local okOn = G.featSt and type(G.featSt.opts) == "table" and G.featSt.opts.stock == "1"
	note(C.ROLE .. " plays company " .. tostring(mine) .. "; option stock " .. (okOn and "on" or "not on yet (the host's options come within 10 s)") .. ", protection " .. tostring(os.getenv("MPFEVER_STOCKPROTECT") or "24 months"))
	watch()
	if C.ROLE == "host" then return end
	-- the client's steps, each waiting for its condition (at most 120 s: several game months at MPFEVER_SPEED=4)
	local steps = {}
	local function step(what, start, ok) steps[#steps + 1] = { what = what, start = start, ok = ok } end
	step("the stock market opens", function() end, function() local s = S(); return s and s.month and s.price and s.price[tostring(target)] ~= nil end)
	step("buy 2 shares of company " .. target, function() ask("buy", { co = target, n = 2 }) end, function() return held() == 2 end)
	step("sell 1 back", function() ask("sell", { co = target, n = 1 }) end, function() return held() == 1 end)
	if takeover then
		-- (two shares a month at most: buy the month's, then wait for the next month, up to 5; the takeover's share is a next
		-- month's too)
		for _ = 1, 3 do
			step("buy up to 5 and wait for the next month", function()
				local s = S()
				local n = math.min(2, 5 - held())
				if n > 0 then ask("buy", { co = target, n = n }) end
				AUTO.points.stockMonth = s and s.month
			end, function() local s = S(); return s and s.month ~= AUTO.points.stockMonth end)
		end
		step("take company " .. target .. " over", function()
			local s = S()
			local P = s and s.price and tonumber(s.price[tostring(target)]) or 0
			local prem = 25
			pcall(function() prem = tonumber(C.feat().param(G.featSt.opts, "stock", "premium")) or 25 end)
			ask("takeover", { co = target, n = held() > 5 and 0 or 1, max = math.floor(P * (100 + prem) / 100) * (10 - held()) })
		end, function() local c = CO.find(G.co, target); return c and c.gone == "taken" end)
	end
	local i, at = 0, 0
	local function nextStep()
		i = i + 1
		local s = steps[i]
		if not s then
			note("client plays company " .. tostring(G.myCo) .. " (first " .. tostring(mine) .. "), holds " .. held() .. " of company " .. target)
			G.waits[#G.waits + 1] = { at = G.frames + 300, fn = function() done = true end }
			return
		end
		pcall(s.start)
		at = os.clock()
		local function poll()
			local okP, d = pcall(s.ok)
			if okP and d then note("step '" .. s.what .. "': done in " .. math.floor(os.clock() - at) .. " s"); return nextStep() end
			if os.clock() - at > 120 then note("step '" .. s.what .. "': NOT DONE within 120 s"); return nextStep() end
			G.waits[#G.waits + 1] = { at = G.frames + 60, fn = poll }
		end
		G.waits[#G.waits + 1] = { at = G.frames + 60, fn = poll }
	end
	nextStep()
end

-- (0.8.6) Commodity market scenario (MPFEVER_SCENARIO=cargotest on both games, the game option "cargo" on in the host's lobby (or
-- gameopts=cargo=1 in its mpfever_settings.txt), MPFEVER_TOGETHER=1, MPFEVER_SPEED=4 advised): once the market opens, the client buys
-- 2 lots of the first cargo listed and sells 1 back. Each game notes the market's state (the month, the prices, the lots held) at
-- every change: the two logs must show the same states, and the checks no resynchronisation.
H.cargotest = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	local function note(t) AUTO.results[#AUTO.results + 1] = t; log("AUTOTEST " .. t) end
	local function S() local st = G.featSt; return st and type(st.feat) == "table" and st.feat.cargo or nil end
	local function sorted(t) local ks = {} for k in pairs(t or {}) do ks[#ks + 1] = k end table.sort(ks, function(a, b) return tostring(a) < tostring(b) end) return ks end
	local me = tostring((G.co and G.myCo) or 1)
	local function first() local s = S(); return s and sorted(s.price)[1] end
	local function held(k) local s = S(); return math.floor(tonumber(k and s and s.hold and s.hold[k] and s.hold[k][me]) or 0) end
	local function sig()
		local s = S()
		if not s then return "none" end
		local t = { "month " .. tostring(s.month) }
		for _, k in ipairs(sorted(s.price)) do t[#t + 1] = tostring(k):match("([^/]+)%.cargo$") .. "=" .. tostring(s.price[k]) end
		for _, k in ipairs(sorted(s.hold)) do for _, h in ipairs(sorted(s.hold[k])) do t[#t + 1] = "hold " .. tostring(k):match("([^/]+)%.cargo$") .. "/" .. h .. "=" .. tostring(s.hold[k][h]) end end
		return table.concat(t, " ")
	end
	local function ask(kind, payload) local okR, errR = pcall(G.featRequest, { m = "cargo", kind = kind, payload = payload }); if not okR then note(kind .. " failed: " .. tostring(errR)) end end
	local since, lastSig, done = os.clock(), nil, false
	local together = os.getenv("MPFEVER_TOGETHER") == "1"
	local function watch()
		local s = sig()
		if s ~= lastSig then lastSig = s; note("cargo state: " .. s) end
		if done or (C.ROLE == "host" and (not together or os.clock() - since > 200)) or os.clock() - since > 220 then return autoFinish() end
		G.waits[#G.waits + 1] = { at = G.frames + 120, fn = watch }
	end
	local okOn = G.featSt and type(G.featSt.opts) == "table" and G.featSt.opts.cargo == "1"
	note(C.ROLE .. " plays company " .. me .. "; option cargo " .. (okOn and "on" or "not on yet"))
	watch()
	if C.ROLE == "host" then return end
	local key = nil
	local steps = {
		{ "the market opens", function() end, function() key = first(); return key ~= nil end },
		{ "buy 2 lots", function() ask("buy", { cargo = key, n = 2 }) end, function() return held(key) == 2 end },
		{ "sell 1 back", function() ask("sell", { cargo = key, n = 1 }) end, function() return held(key) == 1 end },
	}
	local i, at = 0, 0
	local function nextStep()
		i = i + 1
		local s = steps[i]
		if not s then
			note("client holds " .. held(key) .. " lot(s) of " .. tostring(key))
			G.waits[#G.waits + 1] = { at = G.frames + 300, fn = function() done = true end }
			return
		end
		pcall(s[2])
		at = os.clock()
		local function poll()
			local okP, d = pcall(s[3])
			if okP and d then note("step '" .. s[1] .. "': done in " .. math.floor(os.clock() - at) .. " s"); return nextStep() end
			if os.clock() - at > 150 then note("step '" .. s[1] .. "': NOT DONE within 150 s"); return nextStep() end
			G.waits[#G.waits + 1] = { at = G.frames + 60, fn = poll }
		end
		G.waits[#G.waits + 1] = { at = G.frames + 60, fn = poll }
	end
	nextStep()
end

G.pingTick = function()
	for key, s in pairs(G.pings) do
		if G.frames > s.till or G.frames < s.till - 2000 then
			pcall(api.gui.mission.removeZone, key)
			pcall(api.gui.mission.removeZone, key .. "_c")
			G.pings[key] = nil
		end
	end
	if G.pingArmed and os.clock() > G.pingArmed.till then G.pingArmed = nil; log("map signal: no click within 15 s") end
end

H.preview = function(from, p)
	if from == G.me or not from then return end
	if os.getenv("MPFEVER_PREVIEWS") == "0" then return end
	local old = G.pv.shown[from]
	G.pv.out = G.pv.out + 1
	local tag = old and old.tag or tostring(G.pv.out)
	local pts = type(p.pts) == "table" and p.pts or {}
	local n = 0
	local rr, gg, bb = 0.25, 0.6, 1.0
	if type(p.c) == "number" then rr, gg, bb = CO.rgb(p.c) end
	local col = api.type.Vec4f.new(rr, gg, bb, 0.45)
	for _, q in ipairs(pts) do
		if type(q) == "table" and type(q[1]) == "number" and type(q[2]) == "number" and n < 220 then
			n = n + 1
			pcall(api.gui.mission.setZoneCircle, "mpfever_pv_" .. tag .. "_" .. n, api.type.Vec2f.new(q[1], q[2]), (type(q[3]) == "number" and q[3]) or tonumber(p.r) or 6, true, col, false, false)
		end
	end
	-- (the circles the previous preview had beyond this one's)
	if old then for k = n + 1, old.n do pcall(api.gui.mission.removeZone, "mpfever_pv_" .. tag .. "_" .. k) end end
	if n == 0 then G.pv.shown[from] = nil; return end
	G.pv.shown[from] = { tag = tag, n = n, frame = G.frames }
	if not G.pv.logged["in:" .. from] then G.pv.logged["in:" .. from] = true; log("build preview of " .. tostring(from) .. " (" .. tostring(p.k) .. "): " .. n .. " circle(s) shown") end
end
G.previewTick = function()
	-- this player's tool closed (no proposal for 1.5 s): the others take its preview away
	if G.pv.sending and G.frames - G.pv.lastEv > 90 then G.previewGone() end
	for who, s in pairs(G.pv.shown) do
		if G.frames - s.frame > 360 then G.previewClear(who) end
	end
end

-- The computer companies' journal (the MPFever window's AI tab, and the chat): what they build and buy, and where. The host's
-- module (mpfever_ai.lua) sends each entry to every game and gives it to its own; each game appends it to ai_journal.txt
-- ("time co kind x y z a b", tab-separated), which the interface reads.
-- The host's names (issue #97, see R.nameChanges): taken here once the entity is there, through the engine (a name changes
-- nothing in the simulation, and it is no player's command to ship). A game in the host's language has them already.
G.nameQueue = {}
H.namesync = function(from, p)
	if C.ROLE == "host" or os.getenv("MPFEVER_NAMESYNC") == "0" or type(p) ~= "table" or type(p.list) ~= "table" then return end
	local till = G.frames + 1800
	for _, v in ipairs(p.list) do
		local e = type(v) == "table" and tonumber(v.e) or nil
		if e and (v.k == "STATION_GROUP" or v.k == "LINE" or v.k == "TRANSPORT_VEHICLE") and type(v.nm) == "string" and #v.nm <= 200 then
			G.nameQueue[e] = { k = v.k, nm = v.nm, till = till }
		end
	end
end
G.nameTick = function()
	if next(G.nameQueue) == nil then return end
	local seen = 0
	for e, v in pairs(G.nameQueue) do
		seen = seen + 1
		if seen > 60 then break end
		local okc, has = pcall(function() return api.engine.getComponent(e, api.type.ComponentType[v.k]) ~= nil end)
		if okc and has then
			if R.nameOf(e) ~= v.nm then
				local oks, err = pcall(function() O.sendCommand(api.cmd.makeEntitySetNameCmd(e, v.nm)) end)
				G.namesTaken = (G.namesTaken or 0) + 1
				if G.namesTaken <= 20 or G.namesTaken % 100 == 0 then
					log("names: " .. v.k .. " " .. e .. " takes the host's name " .. C.ser(v.nm):sub(1, 80) .. " (was " .. C.ser(R.nameOf(e)):sub(1, 80) .. ")"
						.. (oks and "" or (": " .. tostring(err))) .. " [" .. G.namesTaken .. " so far]")
				end
			end
			G.nameQueue[e] = nil
		elseif G.frames > v.till then
			G.nameQueue[e] = nil
		end
	end
end

H.aijournal = function(from, p)
	if type(p) ~= "table" then return end
	local function clean(v) return (tostring(v == nil and "" or v):gsub("%c", " "):sub(1, 120)) end
	C.appendFile(C.DIR .. BS .. "ai_journal.txt", table.concat({ clean(p.t), clean(p.co), clean(p.kind), clean(p.x), clean(p.y), clean(p.z),
		clean(p.a), clean(p.b) }, "\t") .. NL)
end

-- game companies (mpfever_ai.lua): what the module needs from here, then its step on the host. MPFEVER_AIDEV=<folder>: the module
-- is read again from that folder whenever it changes, and ai_probe.lua there runs once each time it changes (tests)
G.aiEnv = function()
	-- (0.8.7) the computer companies' log: to mod.log only, see C.fileLogger. MPFEVER_AILOGPRINT=1: the game's debugPrint too, as before
	G.aiFileLog = G.aiFileLog or C.fileLogger("mod.log")
	local aiLog = os.getenv("MPFEVER_AILOGPRINT") == "1" and log or G.aiFileLog
	local env = { api = api, G = G, C = C, R = R, CO = CO, log = aiLog, send = send, queueLocal = queueLocal, toSim = toSim,
		stampFor = stampFor, pausedStamp = pausedStamp, gameTime = gameTime, gameSpeed = gameSpeed, deferredSend = deferredSend,
		replaySend = replaySend, nodePosition = nodePosition, groundZ = groundZ, vec = vec, shortErr = shortErr, nativeCtl = nativeCtl,
		playerContext = playerContext, withActor = withActor, STEP = STEP, BS = BS, NL = NL, H = H }
	-- (0.8.7, test MPFEVER_AIPROF=1: every call of the game's api and of these functions timed, in G.aiProf and G.aiProfMax)
	if os.getenv("MPFEVER_AIPROF") == "1" then
		local function timed(name, f)
			return function(...)
				local t0 = os.clock()
				local r = table.pack(f(...))
				local dt = os.clock() - t0
				local P, X = G.aiProf, G.aiProfMax
				if P then P[name] = (P[name] or 0) + dt end
				if X then X[name] = math.max(X[name] or 0, dt) end
				return table.unpack(r, 1, r.n)
			end
		end
		G.aiProxyCache = G.aiProxyCache or {}
		local function proxy(orig, prefix)
			local c = G.aiProxyCache[prefix]
			if c then return c end
			local made = {}
			-- (some of the api's functions are callable tables, api.engine.getComponent: the proxy calls them as they are)
			local callT = timed("(" .. prefix:sub(1, -2) .. ")", function(...) return orig(...) end)
			c = setmetatable({}, { __call = function(_, ...) return callT(...) end, __index = function(_, k)
				if made[k] ~= nil then return made[k] end
				local v = orig[k]
				if type(v) == "function" then v = timed("(" .. prefix .. tostring(k) .. ")", v)
				elseif type(v) == "table" and type(k) == "string" and (prefix:gsub("[^.]", "")):len() < 4 then v = proxy(v, prefix .. k .. ".") end
				made[k] = v
				return v
			end })
			G.aiProxyCache[prefix] = c
			return c
		end
		env.api = proxy(api, "api.")
		-- (the log's two parts timed apart: the game's debugPrint, the line appended to mod.log)
		env.log = function(msg)
			local t0 = os.clock()
			if aiLog == log then pcall(debugPrint, "[MPFEVER] " .. msg) end
			local t1 = os.clock()
			if C.ACTIVE then pcall(C.appendFile, C.DIR .. BS .. "mod.log", os.date("%H:%M:%S") .. " " .. msg .. NL) end
			local t2 = os.clock()
			local P, X = G.aiProf, G.aiProfMax
			for _, kv in ipairs({ { "(log: debugPrint)", t1 - t0 }, { "(log: mod.log)", t2 - t1 } }) do
				if P then P[kv[1]] = (P[kv[1]] or 0) + kv[2] end
				if X then X[kv[1]] = math.max(X[kv[1]] or 0, kv[2]) end
			end
		end
		for _, k in ipairs({ "send", "queueLocal", "toSim", "gameTime", "nodePosition", "groundZ", "withActor", "deferredSend", "replaySend" }) do
			if type(env[k]) == "function" then env[k] = timed("(E." .. k .. ")", env[k]) end
		end
	end
	return env
end
-- (0.8.8) whether the session's options (their text, "id=1;id.param=v;...") allow the computer companies' passenger trains
G.aiTrainsWanted = function(opts)
	local F = C.feat and C.feat()
	if not (F and F.parse and F.on) then return false end
	return F.on(F.parse(opts or ""), "aitrains") == true
end
G.aiStep = function(st)
	local dev = os.getenv("MPFEVER_AIDEV")
	local function loadFile(path)
		local f = C.IO.open(path, "rb")
		if not f then return nil end
		local src = f:read("*a")
		f:close()
		return src
	end
	if dev and G.frames % 30 == 0 then
		for _, name in ipairs({ "mpfever_ai.lua", "ai_probe.lua" }) do
			local src = loadFile(dev .. BS .. name)
			local key = src and (#src .. ":" .. (src:sub(1, 64)) .. (src:sub(-64)))
			G.aiSrcSeen = G.aiSrcSeen or {}
			if src and G.aiSrcSeen[name] ~= key then
				G.aiSrcSeen[name] = key
				local chunk, err = load(src, "=" .. name, "t", _ENV)
				if not chunk then log("AI " .. name .. ": " .. tostring(err))
				elseif name == "mpfever_ai.lua" then
					local okm, m = pcall(chunk)
					if okm and type(m) == "table" then G.aiMod = m; log("AI module (re)loaded from " .. dev) else log("AI module: " .. tostring(m)) end
				else
					local okp, errp = pcall(chunk, G.aiEnv(), st)
					log("AI probe ran: " .. (okp and "ok" or tostring(errp)))
				end
			end
		end
	end
	if not G.aiMod and not dev and not G.aiTried then
		G.aiTried = true
		local okm, m = pcall(ug_require, "mpfever_ai.lua")
		if not okm then okm, m = pcall(ug_require, "mpfever_1::/mpfever_ai.lua") end
		if okm and type(m) == "table" then G.aiMod = m else log("AI module not loaded: " .. tostring(m)) end
	end
	if G.aiMod and G.aiMod.tick then
		local okt, errt
		local c0 = os.clock()
		-- (test MPFEVER_AIPROF=1: the step's phases and calls timed, see mpfever_ai.lua's ph and G.aiEnv, logged every minute)
		if os.getenv("MPFEVER_AIPROF") == "1" then G.aiProf = G.aiProf or {}; G.aiProfMax = G.aiProfMax or {} end
		-- (0.8.8) the session's game option « Computer companies' passenger trains » (mpfever_feat_ai.lua, "aitrains"; off by
		-- default): told to the module, which then plans in slices (M.slicingWanted). Read from the session's options once a
		-- second and whenever their text changes
		if G.aiMod.trains and (G.aiTrainsOpts ~= (G.featOpts or "") or G.frames - (G.aiTrainsAt or -1000) > 60) then
			G.aiTrainsOpts, G.aiTrainsAt = G.featOpts or "", G.frames
			local okT, on = pcall(G.aiTrainsWanted, G.aiTrainsOpts)
			on = okT and on == true
			if on ~= G.aiTrainsOn then
				G.aiTrainsOn = on
				log("AI: passenger trains " .. (on and "allowed (the session's game option)" or "not allowed (the game option is off)"))
			end
			pcall(G.aiMod.trains, on)
		end
		-- (0.8.7) the step in a coroutine: a long plan (a passenger railway between two towns) works in slices of a few ms and
		-- goes on at the next frame instead of holding the game (mpfever_ai.lua, RL.inTime); a step under way is resumed before
		-- any new one. Only while a plan needs it (M.slicingWanted: the passenger railway, off by default); else in one go, as in
		-- 0.8.6. MPFEVER_AISLICE=1: always, =0: never
		local sl = os.getenv("MPFEVER_AISLICE")
		if G.aiMod.slicing and (sl == "1" or (sl ~= "0" and G.aiMod.slicingWanted and G.aiMod.slicingWanted())) then
			-- (a step under way is left when the session paused, resynchronises or stopped meanwhile: the world it read may be another;
			-- each look starts from what it sees, the next one begins again)
			local S0 = G.session
			if G.aiCo and coroutine.status(G.aiCo) == "suspended" and not (G.connected and S0 and S0.started and not S0.resync and S0.pauseAt == nil and G.cmode == "separate") then
				pcall(G.aiMod.slicing, false)
				G.aiCo = nil
				log("AI step under way left: the session paused, resynchronises or stopped")
			end
			if G.aiCo and coroutine.status(G.aiCo) == "suspended" then
				okt, errt = coroutine.resume(G.aiCo)
			else
				G.aiCo = coroutine.create(function(env, st0) G.aiMod.slicing(true); local r = G.aiMod.tick(env, st0); G.aiMod.slicing(false); return r end)
				okt, errt = coroutine.resume(G.aiCo, G.aiEnv(), st)
			end
			if okt and coroutine.status(G.aiCo) == "suspended" then G.aiSlices = (G.aiSlices or 0) + 1 end
			if not okt then pcall(G.aiMod.slicing, false); G.aiCo = nil end
		else
			okt, errt = pcall(G.aiMod.tick, G.aiEnv(), st)
		end
		-- (what the step held this frame: the longest of each minute logged, with the slices taken)
		G.aiFrameMax = math.max(G.aiFrameMax or 0, os.clock() - c0)
		if G.frames - (G.aiSliceLogAt or 0) > 3600 then
			G.aiSliceLogAt = G.frames
			log(string.format("AI step: longest frame of the last minute %.0f ms, %d slice(s)", (G.aiFrameMax or 0) * 1000, G.aiSlices or 0))
			G.aiFrameMax, G.aiSlices = 0, 0
			for _, pr in ipairs({ { "aiProf", "time in all", 20 }, { "aiProfMax", "longest at once", 16 } }) do
				local T = G[pr[1]]
				if T then
					local l = {}
					for k, n in pairs(T) do l[#l + 1] = { k = k, n = n } end
					table.sort(l, function(x, y) return x.n > y.n end)
					local s = {}
					for i = 1, math.min(pr[3], #l) do s[i] = l[i].k .. "=" .. string.format("%.0fms", l[i].n * 1000) end
					log("AI profile (" .. pr[2] .. ", the last minute): " .. table.concat(s, " "))
					G[pr[1]] = {}
				end
			end
		end
		if not okt and G.frames - (G.aiErrAt or -10000) > 600 then G.aiErrAt = G.frames; log("AI step failed: " .. tostring(errt)) end
	end
end

-- (0.6) The game options (mpfever_feat.lua, docs/FEATURES-0.6.md), the interface's side. The session's options come with the
-- session (G.featOpts, see H.session); the game's are those every game applied from the host's f_opts (st.optsText, read here every
-- frame). Nothing below runs while the game has none on and the session asks for none (G.featOn false, G.featOpts empty).
-- what the modules' gui, request and allow get from here (the module's env is made of it, see F.guiEnv)
G.featBridge = function()
	local B = G.featB
	if not B then
		B = { log = log, gameTime = gameTime, R = R, CO = CO, T = C.T,
			-- (the calendar's date at a game time, now by default: what the host's game reads to date its figures, see stats)
			date = function(t)
				local ok, d = pcall(function()
					local x = api.engine.util.getCalendarDate(tonumber(t) or gameTime())
					return { year = x.year, month = x.month, day = x.day }
				end)
				return ok and d or nil
			end,
			-- (a company's name as the players see it, the chat's: the game's name of its player entity, else the registry's)
			coName = function(id) return G.coName(G.co, tonumber(id)) end,
			-- (an event of a module: stamped and applied by every game at the same step, as the host's events)
			send = function(name, param) return G.coEvent(name, param) ~= false end,
			chat = function(text) return G.featChat(text) end,
			-- (a file of the session folder for the window, written only when its text changed)
			write = function(file, text)
				G.featFiles = G.featFiles or {}
				if G.featFiles[file] == text then return true end
				local f = C.IO.open(C.DIR .. BS .. file, "wb")
				if not f then return false end
				f:write(text)
				f:close()
				G.featFiles[file] = text
				return true
			end,
			-- (0.6, T = C.T above: the player's language; the points of a tool's route; the other players this game hears from:
			-- their names, sorted, see F.guiEnv)
			pvPoints = function(param) return G.pvPoints(param) end,
			players = function()
				local out = {}
				for name in pairs(G.peers or {}) do if type(name) == "string" and name ~= G.me then out[#out + 1] = name end end
				table.sort(out)
				return out
			end,
			-- (a company's lots: mpfever_eco.lua's E.lotsOf, as the simulation's env.lots)
			lots = function(st, id)
				local E, reg = C.eco(), st and st.co
				local c = E and E.lotsOf and type(reg) == "table" and CO.find(reg, tonumber(id)) or nil
				if not (c and c.ent) then return nil end
				return E.lotsOf({ R = R, log = log, CO = CO }, c)
			end }
		G.featB = B
	end
	B.isHost, B.me, B.myCo = C.ROLE == "host", G.me, G.myCo
	B.mode = G.cmode == "separate" and "separate" or "shared"
	-- (a dedicated server's owner, its game only: the session's owner it names, see H.session)
	B.owner = C.SERVER and G.coOwner or nil
	return B
end
-- a notice in this game's chat only (the window's chat file, as MPFever.exe writes it: id 0, from « MPFever »)
G.featChat = function(text)
	-- (control bytes listed, not %c: under a code page locale %c may take a byte of a UTF-8 character, issue #30)
	text = tostring(text or ""):gsub("[" .. string.char(0) .. "-" .. string.char(31) .. string.char(127) .. "]", " ")
	log("options (chat here): " .. text)
	local okT, t = pcall(os.time)
	return C.appendFile(C.DIR .. BS .. "chat.txt", "0" .. TAB .. tostring(okT and t or 0) .. TAB .. "msg" .. TAB .. "MPFever" .. TAB .. text .. NL)
end
-- every frame (guiUpdate): the host's game sends the session's options when the game's differ (f_opts, at most every 10 s, not
-- during a resynchronisation: every game applies them at the same step), then the modules' gui about once a second
G.featGui = function(st)
	local have = type(st.optsText) == "string" and st.optsText or ""
	G.featOn = have ~= ""
	G.featSt = st
	if SIM then SIM.stGui = st end
	-- (G.featTestOpts: the options an autotest scenario puts into a test's session, see H.journaltest and H.permstest; never set
	-- otherwise)
	local want = G.featTestOpts or G.featOpts
	if not G.featOn and (want == nil or want == "") then G.featAllow, G.featVeto = false, false; return end
	local F = C.feat()
	if not F then return end
	F.load(log)
	G.featAllow = G.featOn and F.wantsAllow(have)
	G.featVeto = G.featOn and F.wantsVeto ~= nil and F.wantsVeto(have)
	if C.ROLE == "host" and want ~= nil and G.connected and G.session.started and not G.session.resync then
		local mode = G.cmode == "separate" and "separate" or "shared"
		-- (the canon of the session's text, kept while it is the same)
		if G.featCanonOf ~= mode .. "|" .. want then G.featCanonOf, G.featCanon = mode .. "|" .. want, F.canon(want, mode) end
		local s = G.featCanon
		-- (also when only the company mode differs: a savegame played in the other mode keeps the same text, and the modules'
		-- simulation half reads the mode it was sent with, see F.simMode)
		if (s ~= have or (have ~= "" and st.optsMode ~= nil and st.optsMode ~= mode)) and G.frames - (G.featOptsAt or -100000) > 600 then
			G.featOptsAt = G.frames
			log("options: the session's options (" .. (s ~= "" and s or "all off") .. ") into the game (it has " .. (have ~= "" and have or "none") .. ")")
			G.coEvent("f_opts", { s = s, mode = mode })
		end
	end
	if G.featOn then F.gui(st, G.featBridge(), os.clock()) end
	-- (this game's session name to its simulation, for its own builds: see SIM.featWho; again every 30 s, as a load starts the
	-- simulation's Lua state again)
	if G.featOn and G.connected and (G.featMeSent ~= G.me or G.frames - (G.featMeAt or -100000) > 1800) then
		G.featMeSent, G.featMeAt = G.me, G.frames
		pcall(toSim, "f_me", { name = G.me })
	end
end
-- A window's command (an "act_req" of ui.log, before it is stamped) or a tool's build held by the DLL (fn "nativeBuild"), checked by
-- the modules on (M.allow) before anything is sent: refused, it is never applied anywhere (no desync), the chat says why and a
-- window's command gets its refusal as a refused action does. A module that fails lets it through (see F.allow).
G.featRefuse = function(p)
	local ok, refused = pcall(function()
		local F = C.feat()
		if not F then return false end
		local a = { fn = p.fn, args = p.args, co = tonumber(p.co) or G.myCo, origin = G.me, native = p.native, natId = p.natId, proposal = p.proposal }
		local allowed, why, M = F.allow(a, G.featSt or {}, G.featBridge())
		if allowed then return false end
		local reason = (type(why) == "string" and why ~= "") and why or C.T("Refusé par une option de la partie.", "Refused by a game option.")
		log("options: " .. tostring(a.fn) .. (a.natId and (" " .. a.natId) or "") .. " refused here by " .. tostring(M and M.ID) .. ": " .. reason)
		G.featRefused = (G.featRefused or 0) + 1
		-- (a speed request comes again while the buttons wait: the same reason said once in 3 s)
		if not (p.speed and G.featSaid == reason and G.frames - (G.featSaidAt or -1000) < 180) then G.featChat(reason) end
		G.featSaid, G.featSaidAt = reason, G.frames
		if p.tok then C.appendFile(C.DIR .. BS .. "results.log", C.line("result", { tok = p.tok, id = p.id, fn = p.fn, success = false, err = "game option: " .. reason })) end
		return true
	end)
	if not ok then log("options: allow failed: " .. tostring(refused)) end
	return ok and refused == true
end
-- the build a tool applies (its event, a frame or two before the DLL reports it held), for the modules' allow
G.featTool = function(param)
	local pr = type(param) == "table" and (param[1] or param.proposal) or nil
	local ok, compact = pcall(C.compactProposal, pr)
	G.featToolCopy = (pr ~= nil and ok) and { frame = G.frames, compact = compact } or nil
end
G.featTakeTool = function()
	local t = G.featToolCopy
	G.featToolCopy = nil
	if t and G.frames - t.frame <= 5 then return t.compact end
	return nil
end
-- The game's interface events on this game (guiHandleEvent, only while G.featVeto), for the modules on that answer them (M.guiVeto:
-- a tool's proposal, the vehicle store's buy button, the line window's delete; every module on hears it, see F.guiVeto): the
-- answer guiHandleEvent returns, as company.script's permits ({ errorMessages, skipRender }: the tool shows the reasons in red and
-- does not build), nil for none (as before 0.6). Anything failing here answers nothing. The first answers of each kind are
-- logged (a tool turned down: by which module, and why), for the in-game check that the game heeds them alongside its own scripts.
G.featGuiVeto = function(id, name, param)
	local F = C.feat()
	if not (F and F.guiVeto and G.featSt) then return nil end
	local r, M = F.guiVeto(id, name, param, G.featSt, G.featBridge())
	if r ~= nil then
		G.featVetoLog = G.featVetoLog or {}
		local k = tostring(id) .. "/" .. tostring(name)
		local n = (G.featVetoLog[k] or 0) + 1
		G.featVetoLog[k] = n
		if n <= 3 or n % 500 == 0 then
			local okS, s = pcall(function()
				if type(r) ~= "table" then return tostring(r) end
				local why = {}
				for t in pairs(type(r.errorMessages) == "table" and r.errorMessages or {}) do why[#why + 1] = tostring(t) end
				table.sort(why)
				return "turned down by " .. tostring(M and M.ID) .. ": " .. table.concat(why, " | ")
			end)
			log("options: " .. k .. " answered by " .. tostring(M and M.ID) .. " (" .. n .. "): " .. (okS and s or "?"))
		end
	end
	return r
end
-- a request of the MPFever window (ui.log "feat_req": the module, its kind and payload) to that module of this game
G.featRequest = function(p)
	local F = C.feat()
	if F then F.request(p.m, p.kind, p.payload, G.featSt or {}, G.featBridge()) end
end
-- a paused action applied here (runPausedActions): to the simulation, whose modules hear it as the others (F.simAction); dg: the
-- modules' copies of it taken before it was applied (G.featDigests)
G.featPausedAct = function(a, r, dg)
	local args = nil
	if a.fn ~= "makeWorldBuildProposalCmd" and type(a.args) == "table" then args = a.args end
	toSim("f_act", { a = { fn = a.fn, args = args, co = a.co, origin = a.origin, uid = a.uid, at = a.at, tok = a.tok, paused = true }, ok = r.success == true, dg = dg })
end
-- what the modules on keep of an action before it is applied here (see F.digests); nil when none takes a copy
G.featDigests = function(a)
	local F = C.feat()
	local st = G.featSt
	if not (F and type(st) == "table") then return nil end
	return F.digests(st.optsText, a)
end
-- (0.6) A tool's build of a player as the games ship it, its references not translated yet: this game's own when it is shipped
-- (shipNativeBuilds, shipTerrain), another player's as this game replays it (runNativeReplays). The simulation does not know who
-- made a tool's build (SIM.featNative), so its copy for the modules that keep one (M.digest: the journal) goes to the simulation
-- from here (f_act, only to those modules: the others hear the build there). Not stamped: such a module keeps a state that every
-- game ends with whatever the order the builds come in (the journal sorts its entries by the build's own game time). Nothing
-- while no option is on, nor when no module on keeps copies.
G.featNativeAct = function(a)
	if type(a) ~= "table" or a.fn == "mpfCoJoin" then return end
	local dg = G.featDigests(a)
	if not dg then return end
	toSim("f_act", { a = { fn = a.fn, co = a.co, origin = a.origin, uid = a.uid, at = a.at, tok = a.tok, native = true, paused = a.paused }, ok = true, dg = dg, only = true })
end

-- Players' journal scenario (MPFEVER_SCENARIO=journaltest, 0.6, each game in its turn): the host's game puts the options journal,
-- builtby and playerview into the test's session (G.featTestOpts: MPFever.exe does not know them, so the MPFever window shows no
-- Journal tab in this test; the games apply them from the host's f_opts as in a real session), then this game lays a road as the
-- street tool does, demolishes it, and asks for the view of the other game's player. Its results: the journal's entries of this
-- game (its road, its demolition, the other player's entries when that game ran before), the view's answer and whether the camera
-- took it, the tab's file. Every game's mod.log says "feat journal: ..." for each entry it makes (the other game's too).
H.journaltest = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	local function say(t) log("AUTOTEST journaltest " .. t); AUTO.results[#AUTO.results + 1] = t end
	local F = C.feat()
	if F then F.load(log) end
	local M = F and F.byId.journal
	if not M then say("the options host or the journal module is not loaded"); return autoFinish() end
	if C.ROLE == "host" then
		G.featTestOpts = "builtby=1;journal=1;journal.details=1;playerview=1"
		G.featOptsAt = nil
		say("options put into the test's session: " .. G.featTestOpts)
	end
	local function J() local st = G.featSt; return type(st) == "table" and type(st.feat) == "table" and type(st.feat.journal) == "table" and st.feat.journal or nil end
	local function count(kind, own)
		local n, me = 0, M.key(G.me)
		for _, e in ipairs(J() and M.entries(J()) or {}) do
			if (kind == nil or e.kind == kind) and ((M.key(e.who) == me) == own) then n = n + 1 end
		end
		return n
	end
	local function later(frames, fn) G.waits[#G.waits + 1] = { at = G.frames + frames, fn = fn } end
	local function finish()
		local kinds = {}
		for _, e in ipairs(J() and M.entries(J()) or {}) do kinds[#kinds + 1] = tostring(e.who) .. ":" .. tostring(e.kind) end
		say("journal here: " .. #kinds .. " entr(y/ies): " .. table.concat(kinds, ", "):sub(1, 400))
		say("entries of the other player here: " .. count(nil, false))
		local f = C.IO.open(C.DIR .. BS .. "feat_journal_log.txt", "rb")
		local txt = f and f:read("*a") or nil
		if f then f:close() end
		local n = 0
		for _ in tostring(txt or ""):gmatch("[^\n]+") do n = n + 1 end
		say("the tab's file feat_journal_log.txt: " .. (txt and (n .. " line(s)") or "MISSING"))
		autoFinish()
	end
	-- 4. the view of the other game's player (as the tab's button: the module's request "view")
	local function view()
		local list = G.featBridge().players()
		local other = list[1]
		if not other then say("view: no other player"); return finish() end
		local g = M.guiState()
		g.status = nil
		F.request("journal", "view", M.key(other), G.featSt or {}, G.featBridge())
		local tries = 0
		local function poll()
			tries = tries + 1
			local s = g.status
			if s and s[1] ~= "ask" then
				local cam = nil
				pcall(function() cam = M.camGet() end)
				say("view of " .. tostring(other) .. ": " .. tostring(s[1]) .. " (view = the camera took it), camera now " .. (cam and string.format("%.0f,%.0f d=%.0f", cam[1], cam[2], cam[3]) or "?"))
				return finish()
			end
			if tries > 40 then say("view of " .. tostring(other) .. ": NO ANSWER in 20 s (status " .. tostring(s and s[1]) .. ")"); return finish() end
			later(30, poll)
		end
		later(30, poll)
	end
	-- 2. and 3. a road, then its demolition, each sent as the street tool's build
	local tries = 0
	local function road()
		tries = tries + 1
		if tries > 8 then say("no road could be built at 8 places"); return view() end
		local okp, err = pcall(function()
			local n, info, pn, a = matrixPlace((p.offset or 0) + (C.ROLE == "host" and 300 or 200) + tries * 5)
			local o = { tlanes = true, template = true, roadType = true, street = true, owner = true, positions = true, sharedIds = true,
				tmpl = { roadTemplate = info.c.roadTemplate, roadStyle = info.c.roadStyle, roadType = info.c.roadType } }
			local sp = buildMatrixProposal(o, n, pn, a)
			local before = {}
			for _, e in ipairs(R.allEdges()) do before[e] = true end
			deferredSend(G.wbp(sp, playerContext(), false, true), function(res, success)
				local new = {}
				for _, e in ipairs(R.allEdges()) do if not before[e] then new[#new + 1] = e end end
				if not success or #new == 0 then later(40, road); return end
				later(300, function()
					say("road built: journal entries 'road' of this player here: " .. count("road", true) .. " (1 expected)")
					local okr, P = pcall(function() return api.engine.util.proposal.makeSegmentsRemoveProposal(new) end)
					if not okr or not P then say("no removal proposal: " .. tostring(P)); return view() end
					deferredSend(G.wbp(P, playerContext(), false, true), function(res2, success2)
						later(300, function()
							say("road demolished (" .. tostring(success2) .. "): journal entries 'road_del' of this player here: " .. count("road_del", true) .. " (1 expected)")
							view()
						end)
					end)
				end)
			end)
		end)
		if not okp then say("road " .. tries .. " failed: " .. shortErr(err)); later(40, road) end
	end
	-- 1. the options on in the game (applied by every game from the host's f_opts, at most 10 s after they were asked)
	local waited = 0
	local function waitOn()
		local s = type(G.featSt) == "table" and G.featSt.optsText or ""
		if s:find("journal=1", 1, true) and s:find("playerview=1", 1, true) then say("options on in the game: " .. s); return road() end
		waited = waited + 1
		if waited > 80 then say("the options are not on in the game after 40 s (" .. tostring(s) .. ")"); return finish() end
		later(30, waitOn)
	end
	waitOn()
end

-- Team permissions scenario (0.6, MPFEVER_SCENARIO=permstest, a co-op session, any savegame; a vehicle with a depot lets the client
-- try a real purchase): the host switches the game options "perms" (budget 1 000 000) and "plans" on for this session (whatever
-- MPFever.exe's options), takes the client's Vehicles and Speed rights away and puts a note on the map; the client's game then
-- refuses its own purchase and its pause before anything is sent, its vehicle store's buy button says why, and it asks for an
-- approval, which every game must hold. "AUTOTEST permstest: ..." in both mod.log; the last check must stay in sync (nothing
-- refused was ever sent).
H.permstest = function(from, p)
	if p.role ~= C.ROLE or AUTO.running then return end
	AUTO.running = true
	AUTO.results = {}
	AUTO.points = {}
	local function say(line) log("AUTOTEST permstest: " .. line); AUTO.results[#AUTO.results + 1] = "permstest: " .. line end
	local function perms() local st = G.featSt or {}; return type(st.feat) == "table" and st.feat.perms or nil end
	local function on() local st = G.featSt or {}; return type(st.optsText) == "string" and st.optsText:find("perms=1", 1, true) ~= nil end
	-- (cond polled every 30 frames, then done(cond met) once it is or after that many frames)
	local function wait(cond, frames, done)
		local t0 = G.frames
		local function poll()
			local ok = cond()
			if ok or G.frames - t0 > frames then return done(ok) end
			G.waits[#G.waits + 1] = { at = G.frames + 30, fn = poll }
		end
		poll()
	end
	if G.cmode == "separate" then say("co-op only (the host leads the co-op's team): nothing tried"); return autoFinish() end
	if C.ROLE == "host" then
		G.featTestOpts = "perms=1;perms.budget=1000000;plans=1"
		G.featOpts = G.featTestOpts
		wait(on, 60 * 40, function(ok)
			say("options in the game: " .. tostring((G.featSt or {}).optsText) .. (ok and "" or " (NOT applied within 40 s)"))
			if not ok then return autoFinish() end
			local peer = nil
			for name in pairs(G.peers) do if not peer or name < peer then peer = name end end
			if not peer then say("no other player"); return autoFinish() end
			local key = peer:gsub("#.*$", ""):lower()
			pcall(G.featRequest, { m = "perms", kind = "right", payload = key .. "\tv" })
			pcall(G.featRequest, { m = "perms", kind = "right", payload = key .. "\ts" })
			pcall(G.featRequest, { m = "perms", kind = "note", payload = "permstest\tA note of the autotest" })
			wait(function() local s = perms(); local e = s and type(s.p) == "table" and s.p[key]; return type(e) == "table" and e.r == "bdlm" end, 60 * 20, function(ok2)
				local s = perms()
				local e = s and type(s.p) == "table" and s.p[key] or nil
				say(key .. "'s rights here: " .. tostring(e and e.r) .. (ok2 and " (bdlm expected)" or " (NOT bdlm)") .. ", plans "
					.. tostring(s and type(s.plans) == "table" and #s.plans or 0) .. " (1 expected)")
				autoFinish()
			end)
		end)
		return
	end
	local me = tostring(G.me):gsub("#.*$", ""):lower()
	wait(function() local s = perms(); local e = s and type(s.p) == "table" and s.p[me]; return on() and type(e) == "table" and e.r == "bdlm" end, 60 * 40, function(ok)
		if not ok then say("the host's rule did not come within 40 s (options " .. tostring((G.featSt or {}).optsText) .. ")"); return autoFinish() end
		say("this player's rights: bdlm (vehicles and speed taken)")
		local n0 = G.featRefused or 0
		-- a purchase as the depot window sends it (a copy of a vehicle with a depot), and a pause
		local bought = false
		pcall(function()
			local mePl = api.engine.util.getPlayer()
			for _, v in ipairs(R.entitiesWith("TRANSPORT_VEHICLE")) do
				local tv = api.engine.getComponent(v, api.type.ComponentType.TRANSPORT_VEHICLE)
				if not bought and tv and type(tv.depot) == "number" and tv.depot >= 0 and api.engine.entityExists(tv.depot) then
					bought = true
					uiRequest("makeVehicleBuyCmd", { n = 3, [1] = mePl, [2] = tv.depot, [3] = C.marshal(tv.transportVehicleConfig) })
				end
			end
		end)
		C.appendFile(C.DIR .. BS .. "ui.log", C.line("speed_req", { speed = 0 }))
		local okS, store = pcall(G.featGuiVeto, "vehicleStore", "mission.buyVehicle", { modelId2quantity = {} })
		say("the vehicle store's buy button: " .. tostring(okS and store or "error " .. tostring(store)))
		pcall(G.featRequest, { m = "perms", kind = "ask", payload = "500000\tpermstest" })
		G.waits[#G.waits + 1] = { at = G.frames + 600, fn = function()
			say("refused here: " .. ((G.featRefused or 0) - n0) .. " (" .. (bought and 2 or 1) .. " expected: " .. (bought and "the purchase and " or "") .. "the pause)")
			local s = perms()
			local asked = false
			for _, a in ipairs(s and type(s.asks) == "table" and s.asks or {}) do if a.key == me then asked = true end end
			say("the request for approval " .. (asked and "is in the game" or "is NOT in the game"))
			autoFinish()
		end }
	end)
end

-- (0.8.17, speed) The interface's copy of the simulation's state for this frame (see guiUpdateBody): the copy of the frame before
-- while the interface has the same copy of the simulation (the same tickCount) and for at most 30 frames; a new state:get()
-- otherwise. A failed read is never kept. With MPFEVER_GUIPROF=2, one kept copy in ten is compared with a new read (the
-- "cache" figures of the gui alive lines: compared/differed; a difference would mean the state changed between two handshakes).
-- The engine gives the same table at every state:get() (filled again): whether this frame's copy is a kept one is G.stKept,
-- never the identity of the table)
G.stateCacheOn = os.getenv("MPFEVER_STATECACHE") ~= "0"
G.stateCached = function(state, gp)
	local tk = G.stateCacheOn and G.simTick() or nil
	if tk ~= nil and G.stCache ~= nil and tk == G.stCacheTick and G.frames - (G.stCacheFrame or -1000) < 30 then
		if gp and G.gpCheck and G.frames % 10 == 0 then pcall(G.stateCacheCheck, state, G.stCache) end
		G.stKept = true
		return G.stCache
	end
	G.stKept = false
	local okh, st = pcall(function() return state:get() end)
	if not (okh and type(st) == "table") then G.stCache = nil; return {} end
	if tk ~= nil then G.stCache, G.stCacheTick, G.stCacheFrame = st, tk, G.frames else G.stCache = nil end
	-- (GUIPROF=2: the state's text as read now; the engine gives the same table at every state:get(), filled again, so a kept
	-- copy is compared with this text, never with itself)
	if gp and G.gpCheck then G.stSnap = G.stateCanon(st) end
	return st
end
G.stateCanon = function(v, depth)
	depth = depth or 0
	if type(v) ~= "table" or depth >= 40 then return C.ser(v) end
	local parts = {}
	for k, val in pairs(v) do parts[#parts + 1] = C.ser(k) .. "=" .. G.stateCanon(val, depth + 1) end
	table.sort(parts)
	return "{" .. table.concat(parts, ",") .. "}"
end
G.stateCacheCheck = function(state, cached)
	if G.stSnap == nil then return end
	local okN, fresh = pcall(function() return state:get() end)
	if not okN or type(fresh) ~= "table" then return end
	G.stcN = (G.stcN or 0) + 1
	local now = G.stateCanon(fresh)
	if now ~= G.stSnap then
		G.stcDiff = (G.stcDiff or 0) + 1
		if (G.stcDiffLogged or 0) < 5 then
			G.stcDiffLogged = (G.stcDiffLogged or 0) + 1
			log("GUIPROF state changed within one tick (frame " .. G.frames .. ", tick " .. tostring(G.stCacheTick) .. ")")
		end
		G.stSnap = now
	end
end

-- (0.8.17, diagnostic MPFEVER_GUIPROF=1: where the interface half's time goes each frame, by part, in the "gui alive" lines as
-- "prof <part>=<ms a frame>": the speed work's measure. Off: nothing measured)
-- (MPFEVER_GUIPROF=2: and one kept copy of the state in ten compared with a new read, see G.stateCached; it costs a lot)
G.gpOn = os.getenv("MPFEVER_GUIPROF") == "1" or os.getenv("MPFEVER_GUIPROF") == "2"
G.gpCheck = os.getenv("MPFEVER_GUIPROF") == "2"
G.gpMark = function(name)
	local now = os.clock()
	local P = G.gpT or {}
	G.gpT = P
	P[name] = (P[name] or 0) + (now - (G.gpLast or now))
	G.gpLast = now
end
G.guiUpdateBody = function(userParams, state, guiState)
	if G.api == nil then pcall(G.installApi) end
	if not C.ACTIVE then return end
	G.frames = G.frames + 1
	-- (0.9.3, #447: the engine's handshakes while a replay's command is out, see G.replayPendingBusy)
	if G.replayPend and G.replayPend.n > 0 then pcall(G.replayPendSample) end
	local gp = G.gpOn
	if gp then G.gpLast = os.clock() end
	-- ((0.7.15, #174) this frame, for the builds an interface sends in one frame, see executeActionOnce)
	C.uiFrame = G.frames
	G.stateObj = state
	if G.frames % 15 == 0 then pcall(G.previewTick); pcall(G.pingTick) end
	if G.frames % 30 == 7 then pcall(G.nameTick) end
	if G.frames % 60 == 11 then local okA, errA = pcall(G.asbTest); if not okA then log("ASBTEST: " .. tostring(errA)) end end
	if G.frames % 60 == 23 and G.preTick then local okP, errP = pcall(G.preTick); if not okP then log("PRESHIP: " .. tostring(errP)) end end
	if gp then G.gpMark("ticks") end
	-- (0.8, the measure of the stands: the session running, the engine making no step at the stop point, this frame's time)
	pcall(function()
		local now = os.clock()
		local S = G.standM or { t = 0, last = now }
		G.standM = S
		local st = G.nstopRead and G.nstopRead()
		if st and st.n == 0 and (G.session.speed or 0) > 0 and G.session.started and not G.session.pauseAt then
			S.t = S.t + (now - S.last)
			-- (diagnostic, MPFEVER_STANDLOG=1: what holds the game while it stands, when that changes or every 30 frames)
			if G.standLogOn then pcall(G.standLog) end
		end
		S.last = now
	end)
	if gp then G.gpMark("stand") end
	if G.frames % 600 == 0 then
		local ps = G.pstat
		log("gui alive frame " .. G.frames .. " t=" .. tostring(gameTime()) .. " | slowed by other clocks " .. ps.barrier .. "/" .. ps.frames .. " frames, by held actions " .. ps.hold
			.. string.format(" | stood %.1f s so far", G.standM and G.standM.t or 0)
			.. string.format(" | bridge %.2f ms a frame, %.1f ms at most", (G.guiCost or 0) * 1000 / math.max(1, G.guiCostN or 0), (G.guiMax or 0) * 1000)
			.. (gp and G.gpT and (function()
				local t = {}
				for k, v in pairs(G.gpT) do t[#t + 1] = string.format("%s=%.3f", k, v * 1000 / math.max(1, G.guiCostN or 0)) end
				table.sort(t)
				return " | prof " .. table.concat(t, " ") .. " | cache " .. tostring(G.stcN or 0) .. "/" .. tostring(G.stcDiff or 0)
			end)() or ""))
		G.guiCost, G.guiCostN, G.guiMax = 0, 0, 0
		G.gpT = nil
		ps.frames, ps.barrier, ps.hold = 0, 0, 0
	end
	if not G.started then
		G.started = true
		-- the game's own functions, even if the UI hook already wrapped this api table (shared after a reload)
		local orig = C.origCmds()
		if not orig.sendCommand then
			orig.sendCommand, orig.setSpeed, orig.event = api.cmd.sendCommand, api.cmd.makeGameSetSpeedCmd, api.cmd.makeScriptingSendEventCmd
		end
		O.sendCommand, O.setSpeed, O.event = orig.sendCommand, orig.setSpeed, orig.event
		O.steps = api.cmd.debug and api.cmd.debug.makeGamePerformSimulationStepsCmd
		-- (0.7.1: the mods' game scripts' commands from this interface state, see G.installGsMods)
		local okGs, errGs = pcall(G.installGsMods)
		if not okGs then log("game scripts' interface commands: " .. tostring(errGs)) end
		-- (0.9.6, #475 #476: the game's notification popups live in this state: see C.installFocusGuard)
		local okF, fg = pcall(C.installFocusGuard, log)
		log("camera guard (game scripts' interface): " .. tostring(okF and fg or ("failed: " .. tostring(fg))))
		pcall(function() guiState:subscribeToAllEvents() end)
		log("bridge v0.17 started: name=" .. C.NAME .. " role=" .. C.ROLE .. " dir=" .. C.DIR)
		local okr, errr = pcall(resumeAfterLoad, state)
		if not okr then log("resume after load failed: " .. tostring(errr)) end
		setSpeed(0)
		local okn, errn = pcall(neutraliseEmissions)
		if not okn then log("emissions: " .. tostring(errn)) end
		-- ((0.7.13) and the test switches of the persons and the vehicles in one piece (the native module's InstallPersonSerial),
		-- when set: the host's log shows every game's with its "game ready" line. Unset: the hello as before)
		-- ((0.8.4, #268) and whether this game's native module runs: "on" (it wrote native_state.txt when its fixes went in),
		-- "off" (it started but found nothing: an old winhttp.dll left in the game's folder, MPFever.exe started away from its
		-- archive's folder), "none" (no native module at all). Arne's game ran with it off and the towns drifted every 3 minutes:
		-- the host now says it in the chat. MPFEVER_NATIVECHECK=0 (on the host): not said)
		local nat = "none"
		pcall(function()
			local f = C.IO.open(C.DIR .. BS .. "native_state.txt", "rb")
			if f then f:close(); nat = "on" return end
			local l = C.IO.open(C.DIR .. BS .. "native.log", "rb")
			if l then l:close(); nat = "off" end
		end)
		-- ((0.8.16) and the native fixes that change the simulation, in place on this game (native_fx.txt, see the native module's
		-- g_fx): the host compares every game's with its own, see MainForm.WarnNativeFx)
		local fx, natver = nil, nil
		pcall(function()
			local f = C.IO.open(C.DIR .. BS .. "native_fx.txt", "rb")
			if f then
				local t = f:read("*a") or ""
				f:close()
				natver = t:match("^version=([^%s]+)")
				fx = natver and (t:match("^version=[^" .. NL .. "]*" .. NL .. "(.*)$") or "") or t
			end
		end)
		-- ((0.8.16, #385) a native module older than this mod: MPFever updated itself while the game was running, the game's
		-- winhttp.dll could not be replaced, and the game went on with the old one (CowboyPilot's host: no shared maintenance,
		-- the vehicles drifted every 3 minutes). Said here in the chat, and to the host (natold). A module before 0.8.16 writes no
		-- native_fx.txt: its version is unknown, it is older)
		local natold = nat == "on" and natver ~= C.MODVERSION and os.getenv("MPFEVER_NATVERCHECK") ~= "0"
		if natold then
			log("native module: version " .. tostring(natver or "older than 0.8.16") .. ", this mod " .. tostring(C.MODVERSION) .. ": the game kept an old one")
			pcall(G.featChat, C.T("Ce jeu tourne avec l'ancien module natif de MPFever (le jeu était ouvert pendant la mise à jour) : il va dériver des autres. Fermez le jeu, puis relancez MPFever.",
				"This game runs MPFever's old native module (the game was open during the update): it will drift from the others. Close the game, then start MPFever again."))
		end
		send("hello", { name = C.NAME, role = C.ROLE, build = getBuildVersion and getBuildVersion() or "?", time = gameTime(), mv = C.MODVERSION,
			personserial = os.getenv("MPFEVER_PERSONSERIAL") == "1" or nil, vehserial = os.getenv("MPFEVER_VEHSERIAL") == "1" or nil, nat = nat, fx = fx,
			natver = natver, natold = natold or nil })
	end
	-- the native module holds the tools' builds while this script runs, and hears from it here from its first frame on
	-- (bridge_alive.txt, a counter rewritten every 2 s). A game loaded with MPFever disabled while a lobby was open has no such
	-- script: the module stops holding after a minute of silence instead of keeping every build forever.
	if os.getenv("MPFEVER_NOHEARTBEAT") ~= "1" and os.clock() - (G.aliveAt or -10) >= 2 then
		G.aliveAt = os.clock(); G.aliveN = (G.aliveN or 0) + 1
		local hb = C.IO.open(C.DIR .. BS .. "bridge_alive.txt", "wb")
		if hb then hb:write(tostring(G.aliveN)); hb:close() end
	end
	if gp then G.gpMark("head") end
	G.staleNow, G.staleBefore = G.staleBefore, nil
	for _, line in ipairs(readLines("in.log", "inOff")) do
		local kind, from, payload = parseLine(line)
		if kind then
			local h = H[kind]
			-- (0.9.8: a scenario or a probe, in mpfever_autotest.lua: loaded at the first such message, see G.loadAutotest)
			if not h and G.autotestLoaded == nil and G.loadAutotest and G.AUTOTEST_KINDS[kind] then
				G.loadAutotest()
				h = H[kind]
			end
			if h then
				local nb = #payload
				payload = C.deser(payload) or {}
				-- (the size of an action, for its lag line, see G.lagLine)
				if kind == "act" and nb > 20000 then payload.lagBytes = nb end
				if G.staleNow and G.staleDrop(kind, payload, G.staleNow) then h = nil end
				-- (0.8.17, #395: the host's values of a checkpoint left out after the load, see G.staleDrop)
				if h and kind == "auth" and G.staleAuth(payload) then h = nil end
				if h then
					local ok, err = pcall(h, from, payload)
					if not ok then log("handler " .. kind .. " failed: " .. tostring(err)) end
				end
			end
		end
	end
	G.staleNow, G.staleLid = nil, nil
	if gp then G.gpMark("inlog") end

	do
		local okT, tNow = pcall(gameTime)
		if okT and tNow ~= G.clockSeen then G.clockSeen = tNow; G.clockMovedAt = G.frames; G.clockMovedClock = os.clock() end
	end
	-- the counters of the game time component (MPFEVER_FASTSTILL decides with them; MPFEVER_STEPLOG times both rules)
	if (G.fastStill or G.stillLog) and not G.stillFailed then
		local okS, errS = pcall(G.stillWatch)
		if not okS and not G.stillFailed then G.stillFailed = true; G.stillS = nil; log("stillness watch failed: " .. tostring(errS)) end
	end
	if gp then G.gpMark("still") end
	-- ((0.8.17, speed) the simulation's state, read again only when the interface took over a new copy of the simulation
	-- (GameTime.tickCount changed: once per handshake, in a pause too, see G.simTick), and at least every 30 frames: state:get()
	-- copies the whole state (90 kB, 1.2 to 2 ms in the autotest stationedit of 2026-11-17) at every frame, 60 times a second,
	-- for a state that changes about 5 times a second. Nothing of the interface writes into that table (see the test).
	-- MPFEVER_STATECACHE=0: read at every frame, as before)
	local st = G.stateCached(state, gp)
	if gp then G.gpMark("stateget") end
	-- ((0.8.17, MPFEVER_GUIPROF=1) and every 600 frames the size of each part of the simulation's state, which state:get() copies
	-- each frame: what weighs)
	if gp and G.frames % 600 == 300 then
		pcall(function()
			local t, total = {}, 0
			for k, v in pairs(st) do
				local okS, txt = pcall(C.ser, v)
				local n = okS and #txt or -1
				total = total + math.max(n, 0)
				t[#t + 1] = { k = tostring(k), n = n }
			end
			table.sort(t, function(a, b) return a.n > b.n end)
			local l = {}
			for i = 1, math.min(12, #t) do l[#l + 1] = t[i].k .. "=" .. t[i].n end
			log("GUIPROF state " .. total .. " bytes: " .. table.concat(l, " "))
		end)
		G.gpLast = os.clock()
	end
	G.simTerrainSig = st.terrainSig
	G.simBuildIds = st.buildIds
	-- (0.7.13, #168: the simulation's queue and its answer to a pull, as this interface sees them, see G.pullHold)
	G.simQ, G.simPulled = st.q, st.pulled
	pcall(G.pullPrune, st)
	G.co = st.co
	REFUND.list = st.rcost
	if gp then G.gpMark("prune") end
	local okco, errco = pcall(coGui, st)
	if not okco then log("companies (gui): " .. tostring(errco)) end
	if gp then G.gpMark("cogui") end
	-- (0.6) the game options: the host's options into the game (f_opts), the modules' gui (mpfever_feat.lua); nothing while no option
	-- is on or asked. MPFEVER_FEAT=0: never
	if K.FEAT then
		local okf, errf = pcall(G.featGui, st)
		if not okf and G.frames - (G.featErrAt or -10000) > 600 then G.featErrAt = G.frames; log("options (gui): " .. tostring(errf)) end
	end
	-- the computer companies (the host's game only: the host chose them in its lobby; MPFEVER_AI=1 / MPFEVER_AIDEV for the tests)
	if C.ROLE == "host" and ((G.coAi and G.coAi ~= "") or os.getenv("MPFEVER_AI") or os.getenv("MPFEVER_AIDEV")) then pcall(G.aiStep, st) end
	if gp then G.gpMark("featai") end
	if st.late and st.late > (G.lateSeen or 0) then
		G.lateSeen = st.late
		G.aheadLocked = true
		log("an action arrived late: the full stamp distance is kept for the rest of the session")
	end

	-- outgoing actions BEFORE the clock: a peer must receive an action before it may pass its time
	if G.connected then
		local oks, errs = pcall(stampHeld)
		if not oks then log("stamping failed: " .. tostring(errs)) end
		local okb, errb = pcall(shipNativeBuilds, st)
		if not okb then log("shipping native builds failed: " .. tostring(errb)) end
		-- (the simulation forgets the proposals of the captures sent, and those of the savegame's: see out_shipped)
		if G.outSent > (G.outTold or 0) and os.getenv("MPFEVER_KEEPOUT") ~= "1" then
			for _, o in ipairs(st.out or {}) do
				if o.n <= G.outSent and o.args then toSim("out_shipped", { n = G.outSent }); break end
			end
			G.outTold = G.outSent
		end
		if G.buildLead then
			-- (BUILDLEAD: a capture of this game still waits to be shipped, see G.leadRefusedCheck)
			G.outPending = false
			for _, o in ipairs(st.out or {}) do if (o.n or 0) > G.outSent then G.outPending = true end end
		end
	elseif G.solo then
		-- (no lobby, see H.solo: the captures made before the launcher said so are forgotten as if sent)
		for _, o in ipairs(st.out or {}) do if o.n > G.outSent then G.outSent = o.n end end
		if G.outSent > (G.outTold or 0) then
			for _, o in ipairs(st.out or {}) do
				if o.n <= G.outSent and o.args then toSim("out_shipped", { n = G.outSent }); break end
			end
			G.outTold = G.outSent
		end
	end

	if gp then G.gpMark("ship") end
	if G.connected then
		local okv, errv = pcall(function()
			if G.session.started and not G.natEnabled then G.natEnabled = true; nativeCtl("enable 1") end
			pollNativeEvents()
			runNativeRelease()
			expireNativeWaits()
			if G.lagCur then pcall(G.lagLine) end
		end)
		if not okv then log("native deferral failed: " .. tostring(errv)) end
	end
	if gp then G.gpMark("native") end
	pcall(runPausedActions)
	if gp then G.gpMark("paused") end
	local okn, errn = pcall(runNativeReplays)
	if not okn then log("native replays failed: " .. tostring(errn)) end
	if gp then G.gpMark("replays") end

	-- (no session: no stop point, see G.nstop)
	if not G.connected then pcall(G.nstopWrite, nil) end
	if G.connected then
		if G.buildLead then G.updateLeadCap() end
		local okp, sp = pcall(pacing)
		if okp then
			if gameSpeed() ~= sp then G.lastSet = -1 end
			setSpeed(sp)
			pcall(G.smoothPace, sp)
			pcall(G.nstopWrite, G.lastStopAt)
			-- exact steps up to the stop point (once the engine is stopped, one request at a time)
			local now = gameTime()
			-- (the engine may take seconds for many steps, in batches: a request is given up only when the clock stopped moving,
			-- else a second one would add its steps to what is left of the first and pass the stop point)
			-- (a request is given up while the clock stands still only once the engine is proven idle SINCE it: two handshakes after
			-- it with the same updateCount, see G.stillWatch; without such a proof, after 30 s. The interface sees no handshake while
			-- the simulation is busy: friends' sessions of 2026-10-25 asked for the same 3 steps 3 and 5 times while the engine stood
			-- in a 10 s step, ran 11 and 15 steps, and the builds held there landed 4 to 8 steps late: reloads)
			if G.stepTarget and now < G.stepTarget and G.frames - G.stepSince > 120 and G.frames - (G.clockMovedAt or 0) > 120 then
				local S = G.stillS
				-- (MPFEVER_OLDSTEPGIVEUP=1, tests: given up after the 120 frames, as before 0.5.6)
				local idle = os.getenv("MPFEVER_OLDSTEPGIVEUP") == "1" or (S and S.usable and S.proven and (S.provenAt or -1) > G.stepSince)
				if idle or os.clock() - (G.stepSinceClock or 0) > 30 then
					log("STEPS to " .. G.stepTarget .. " given up at t=" .. now .. " (" .. (idle and "the engine is idle since the request" or "30 s without the engine's answer") .. ") [frame " .. G.frames .. "]")
					G.stepTarget = nil
				end
			end
			if G.stepTarget and now >= G.stepTarget then G.stepTarget = nil end
			if sp == 0 and G.wantSteps and G.wantSteps > 0 and not G.stepTarget and G.simStill() then
				G.stepTarget, G.stepSince, G.stepSinceClock = now + G.wantSteps * STEP, G.frames, os.clock()
				-- (also while another game's build is awaited here: see "REPLAY SEND")
				if os.getenv("MPFEVER_STEPLOG") or #(G.nativeQueue or {}) > 0 or #(G.natWait or {}) > 0 then log("STEPS " .. G.wantSteps .. " from t=" .. now .. " to " .. G.stepTarget .. " (hold " .. tostring(G.holdAt) .. ", barrier " .. tostring(G.lastBarrier) .. ", pause " .. tostring(G.session.pauseAt) .. ") [frame " .. G.frames .. "]"
					.. (G.stillS and (" [still: old rule " .. (G.stillOldRule() and "yes" or "no") .. ", new rule " .. ((G.stillS.usable and G.stillS.proven) and "yes" or (G.stillS.usable and "no" or "n/a")) .. ", " .. ((G.fastStill and G.stillS.usable) and "the earlier of the two decides" or "the old rule decides") .. "]") or "")) end
				O.sendCommand(O.steps(G.wantSteps))
				-- (tests, MPFEVER_TESTSTALL=<seconds>: the simulation stands that long inside these steps, as the friends' engine did for
				-- 10 to 13 s, while another game's build is awaited; at most 3 times)
				local stall = tonumber(os.getenv("MPFEVER_TESTSTALL") or "")
				if stall and stall > 0 and (#(G.nativeQueue or {}) > 0 or #(G.natWait or {}) > 0) and (G.testStalls or 0) < 3 then
					G.testStalls = (G.testStalls or 0) + 1
					log("TESTSTALL " .. G.testStalls .. ": the simulation stands " .. stall .. " s inside the steps to " .. G.stepTarget)
					toSim("teststall", { s = stall })
				end
			end
		end
		-- stamp distance = barrier window + overshoot reserve + 1. The engine runs the simulation on its own thread,
		-- driven by real time: a game passes a stop point by what it simulates before its interface reacts (a frame,
		-- or a hiccup of a few hundred milliseconds). The reserve covers about half a second of simulation.
		local spd = math.max(1, math.min(4, G.session.speed or 1))
		G.window = spd + 2
		if G.lastSpd ~= spd then G.lastSpd = spd; G.consumed = {} end
		-- (MPFEVER_SHORTSTAMP=1, tests: with every game keeping its stop points natively and exactly at the barrier, one step of room
		-- instead of the overshoot reserve. Off: the barrier keeps its reserve, see pacing)
		local reserve = 2 * spd + 1
		if G.nstopOk() and os.getenv("MPFEVER_SHORTSTAMP") == "1" then
			local all = true
			for _, pc in pairs(G.peers) do if not pc.ns then all = false end end
			if all then reserve = 1 end
		end
		G.ahead = adaptAhead(G.window + reserve + 1)
		-- (another player leads with a terrain tool: it may be that much further ahead of this game)
		if otherLeads() then G.ahead = G.ahead + terrainLeadSteps() end
		local okt, t = pcall(gameTime)
		local tl = leadLevel()
		if tl == 0 then tl = nil end
		-- BUILDLEAD: this game takes part (1), and follows another game's lead (2): the leader releases its builds at once only
		-- when every other game says 2 (nothing is sent without the switch)
		local bl = nil
		if G.buildLead then bl = otherLeads() and 2 or 1 end
		local ns = G.nstopOk() and 1 or nil
		if okt and (t ~= G.lastClock or G.frames % 30 == 0 or tl ~= G.lastTl or bl ~= G.lastBl or ns ~= G.lastNs) then
			G.lastClock = t
			G.lastTl = tl
			G.lastBl = bl
			G.lastNs = ns
			G.stampFloor = math.max(G.stampFloor, t + G.ahead * STEP)
			send("clock", { t = t, sp = gameSpeed(), ah = G.ahead, tl = tl, bl = bl, ns = ns })
		end
		pcall(G.perfTick)
	end

	if gp then G.gpMark("pacing") end
	-- bindings, results and hashes produced by the simulation half
	-- ((0.8.17, speed) the copy of the state kept from the frame before (G.stKept, see G.stateCached): its bindings, check and
	-- results were all taken then (each is taken once: G.bind, G.hashSent, G.resultsSeen); a new read is looked through as before.
	-- MPFEVER_STATECACHE=0: every frame, as before)
	if not G.stKept then
	for key, e in pairs(st.bind or {}) do
		if G.bind[key] ~= e then
			G.rebind(key, e)
			C.appendFile(C.DIR .. BS .. "bindings.log", key .. " " .. tostring(e) .. NL)
		end
	end
	if type(st.hash) == "table" and st.hash.n ~= G.hashSent then
		G.hashSent = st.hash.n
		send("sync_hash", { n = st.hash.n, parts = st.hash.parts, cost = st.hash.cost, auth = st.hash.auth })
		-- (the host's names for the games of the other languages, see R.nameChanges)
		if type(st.hash.names) == "table" and C.ROLE == "host" then send("namesync", { n = st.hash.n, list = st.hash.names }) end
	end
	for _, r in ipairs(st.results or {}) do
		local key = tostring(r.uid) .. "@" .. tostring(r.at)
		if not G.resultsSeen[key] then
			G.resultsSeen[key] = true
			C.appendFile(C.DIR .. BS .. "results.log", C.line("result", r))
			G.reportResult(r)
		end
	end
	end
	-- replays of this game whose town statistics differ from their builders' (see SIM.townStats)
	if st.townDiffs and G.tsWait then pcall(G.townDiffs, st) end

	if gp then G.gpMark("bind") end
	if #G.waits > 0 then
		local current = G.waits
		G.waits = setmetatable({}, WAITS_MT)
		for _, w in ipairs(current) do
			if G.frames >= w.at then
				local prevRf = G.refund
				G.refund = w.refund
				local ok, err = pcall(withActor, w.actor, w.fn)
				G.refund = prevRf
				if not ok then log("deferred action failed: " .. tostring(err)) end
			else
				G.waits[#G.waits + 1] = w
			end
		end
	end
	if gp then G.gpMark("waits") end
end

-- (0.8.17, a measure for the speed work: how long this bridge's interface half takes each frame, in the "gui alive" lines every
-- 600 frames: "bridge <average> ms a frame, <longest> ms at most")
local function guiUpdate(userParams, state, guiState)
	local t0 = os.clock()
	G.guiUpdateBody(userParams, state, guiState)
	local dt = os.clock() - t0
	G.guiCost = (G.guiCost or 0) + dt
	G.guiCostN = (G.guiCostN or 0) + 1
	if dt > (G.guiMax or 0) then G.guiMax = dt end
end

-- (0.6.8) One company per player: a tool's build that takes away a street of another company whose roads are not shared (its
-- road rule private, see mpfever_eco.lua's E.roadRule) is turned down before the click, with the reason in the tool, as the game's
-- permits do: a station or depot put on it made its pieces the builder's (the game's own rule; "the street no longer belongs to
-- me", 2026-11-01). A shared street is built on, see G.keepStreetOwner. Only this player's interface: nothing is sent.
-- MPFEVER_STREETVETO=0: no answer, as before
G.streetVeto = function(id, name, param)
	if os.getenv("MPFEVER_STREETVETO") == "0" or name ~= "builder.proposalCreate" then return nil end
	local reg = R.CO
	if type(reg) ~= "table" or reg.mode ~= "separate" or G.myCo == nil then return nil end
	local E = C.eco()
	if not (E and E.roadRule) then return nil end
	local p = param and param[1]
	local crit = false
	pcall(function() crit = param[2].errorState.critical == true end)
	if p == nil or crit then return nil end
	local removed = nil
	pcall(function() removed = p.proposal.removedSegments end)
	if removed == nil then return nil end
	local CT = api.type.ComponentType
	for i = 1, #removed do
		local e = nil
		pcall(function() e = removed[i].entity end)
		if type(e) == "number" and e >= 0 then
			local street = false
			pcall(function() street = api.engine.getComponent(e, CT.BASE_EDGE_STREET) ~= nil end)
			local owner = street and R.ownerOf(e) or nil
			local co = type(owner) == "number" and CO.idOfEntity(reg, owner) or nil
			local c = co and co ~= G.myCo and CO.find(reg, co) or nil
			if c and E.roadRule(reg, c).rule ~= "open" then
				local why = (C.Tf("Cette rue appartient à %s et n'est pas partagée : vous ne pouvez pas construire dessus.",
					"This street belongs to %s and is not shared: you cannot build on it.", tostring(c.name or ("#" .. tostring(c.id)))))
				G.streetVetoN = (G.streetVetoN or 0) + 1
				if G.streetVetoN <= 3 or G.streetVetoN % 100 == 0 then log("companies: the " .. tostring(id) .. " tool's proposal turned down here: street " .. e .. " of company " .. c.id .. " not shared") end
				return { errorMessages = { [why] = true }, skipRender = false }
			end
		end
	end
	return nil
end

local function guiHandleEvent(userParams, state, guiState, src, id, name, param)
	if not C.ACTIVE then return end
	-- (a map signal armed in the MPFever window: the next click on the map places it, see G.pingArm)
	if G.pingArmed and id == "mainView" and (name == "select-world" or name == "select") then pcall(G.pingClick, name, param) end
	-- (what this player's tool shows, for the others' games: see G.previewOut)
	if name == "builder.proposalCreate" then
		pcall(G.previewOut, tostring(id), param)
		-- (0.7.4: a tool that applies its preview, the street tool: its copy, see G.toolCreated)
		pcall(G.toolCreated, id, param)
	elseif name == "builder.proposalPrepareForApply" then
		-- (0.7.4: the copy of a build shipped at the click, the proposal the tool sends next, see G.toolPrepared)
		pcall(G.toolPrepared, param, id)
		-- (0.7.5: the copy for the game options' allow, taken here: proposalApply comes after the engine applied the build, so the
		-- copy taken there came too late for the DLL's "deferred" and G.featTakeTool gave nothing. MPFEVER_FEATTOOLAPPLY=1: as before)
		if G.featOn and G.featAllow and os.getenv("MPFEVER_FEATTOOLAPPLY") ~= "1" then pcall(G.featTool, param) end
	elseif name == "builder.proposalApply" then
		pcall(G.previewGone); pcall(G.toolApplied, param)
		-- (0.7.0: this player's own build, for the mods that finish it from their guiUpdate, see mpfever_modauto.lua)
		pcall(function() package.loaded["mpfever_local_activity"] = os.clock() end)
		-- (0.6: the build the tool applies, for a game option that checks this player's builds, see G.featRefuse)
		if G.featOn and G.featAllow and os.getenv("MPFEVER_FEATTOOLAPPLY") == "1" then pcall(G.featTool, param) end
	end
	-- (research, MPFEVER_EVLOG=1: every interface event of this game, its first time and then every 50th, with its parameter's kind)
	if os.getenv("MPFEVER_EVLOG") == "1" then
		G.evAll = G.evAll or {}
		local key = tostring(id) .. "/" .. tostring(name)
		G.evAll[key] = (G.evAll[key] or 0) + 1
		if G.evAll[key] == 1 or G.evAll[key] % 50 == 0 then
			local pk = type(param)
			pcall(function() if pk == "table" then pk = "table{" .. tostring(type(param[1])) .. "," .. tostring(type(param[2])) .. "}" end end)
			log("EVLOG " .. key .. " #" .. G.evAll[key] .. " " .. pk .. " [frame " .. G.frames .. "]")
		end
	end
	-- (0.7.4, ACTLEAD: the vehicle store open, its buy button shown: this game leads before the first purchase)
	if G.actLeadOn and id == "vehicleStore" then pcall(G.actLeadWindow, "vehicle store") end
	if type(name) == "string" and name:find("^builder%.") then
		G.evSeen = G.evSeen or {}
		local key = tostring(id) .. "/" .. name
		if not G.evSeen[key] then G.evSeen[key] = true; log("tool event: " .. key) end
		-- BUILDLEAD: a construction tool is in hand (it sends these while the player aims, as well as when it builds)
		if G.buildLead then G.buildToolSeen(tostring(id)) end
	end
	-- (0.6) the game options' answer to this event (M.guiVeto of every module on, see F.guiVeto: a tool turned down before the
	-- click, a station, stop or depot in another company's territory, the vehicle store's buy button off, a line kept), returned
	-- as the game's own scripts return theirs. Only while a module on answers (G.featVeto); nothing while no option is on: no
	-- answer, as before. MPFEVER_FEATVETO=0 (K.FEATVETO false) or MPFEVER_FEAT=0: never
	do
		local okS, rs = pcall(G.streetVeto, id, name, param)
		if okS and rs ~= nil then return rs end
	end
	if K.FEATVETO ~= false and G.featVeto and G.featOn then
		local okv, r = pcall(G.featGuiVeto, id, name, param)
		if okv and r ~= nil then return r end
	end
end

function data()
	return {
		update = update,
		handleEvent = handleEvent,
		guiUpdate = guiUpdate,
		guiHandleEvent = guiHandleEvent,
	}
end
