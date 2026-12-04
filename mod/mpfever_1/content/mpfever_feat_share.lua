-- MPFever game option "grants": rights a company gives to another company on what it owns, in the "one company per player" mode.
-- A feature module of the options host (mpfever_feat.lua, contract docs/FEATURES-0.6.md). Study: docs/SHARING-MAP.md.
--
-- Without a grant, what belongs to another company is refused (the bridge's owner guard, mpfever_common.lua's C.OWNER_ARGS, and,
-- with this option on, a build that removes another company's construction). A grant lifts that for one asset and one company:
--   kinds   line, station, depot, warehouse (the keys of mpfever_eco.lua's E.lotsOf: the same on every game)
--   rights  u use     a line: the grantee's vehicles may be sent to it; a depot: its vehicles may be bought or sent there; a station or
--                     a warehouse: the grantee's lines may stop there (its own rule, mpfever_eco.lua, still decides the toll)
--           m manage  change or destroy the line, rename or recolour the asset
--           b build   demolish or replace the construction (a station, a depot, a warehouse)
--   rent    dollars a month the grantee pays the owner while the grant runs (0 = free)
--   months  0 = until it is taken back, else that many game months
-- Only the chief (or a team lead the chief named, see mpfever_feat_perms.lua) of the owner offers and takes back; only the same of the grantee accepts, or gives the grant back.
--
-- Events (sent by a game's GUI half; the bridge adds param.mpfCo, the sender's company, and param.mpfFrom, the sender's name):
--   f_share_offer   {to, kind, key, rights, rent, months}   the owner's chief offers a grant to company `to`
--   f_share_answer  {id, accept}                             the grantee's chief answers
--   f_share_endanswer {id, accept}                           the grantee's chief answers the owner's request to end a grant of fixed length
--   f_share_revoke  {id}                                     the owner's chief takes an offer or a grant back; the grantee's chief gives one back
--
-- The state (st.feat.share, saved with the game, plain data):
--   seq, grants = { {id, owner, to, kind, key, label, rights, rent, months, state = "offer"|"active", mon, start} }, news, newsSeq
--
-- Everything here that every game runs at the same step (M.event, M.month, M.allows*) is deterministic: no clock, no random, no
-- file. The guard reads the saved state only (and the keys of the world, the same on every game).

local M = {}
M.ID = "share"
M.FILE = "share"
M.OPTIONS = {
	{ id = "grants", title = { "Droits entre entreprises", "Rights between companies" },
		desc = { "Le chef d'une entreprise peut donner à une autre, gratuitement ou contre un loyer, le droit d'utiliser, de gérer ou de démolir une ligne, une gare, un dépôt ou un entrepôt. Sans droit donné, rien de ce qui appartient à une autre entreprise ne se touche.",
			"A company's chief can give another company, free or for a rent, the right to use, manage or demolish a line, a station, a depot or a warehouse. Without a grant, nothing that belongs to another company can be touched." },
		modes = "separate" },
}
M.EVENTS = { f_share_offer = true, f_share_answer = true, f_share_revoke = true, f_share_endanswer = true, f_share_manager = true }
M.TAB = { id = "share", title = { "Partages", "Sharing" } }

-- the rights each kind of asset may carry
M.KINDS = { line = "um", station = "umb", depot = "umb", warehouse = "umb", net = "b" }
M.RIGHT_ORDER = "umb"
M.MAX_RENT = 100000000
M.MARGIN_MS = 2000      -- game time, 10 simulation steps: a grant starts and ends this long after its event (see M.has)
M.GONE_MS = 120000      -- how long an ended grant is remembered, for the builds stamped just before its end
M.MAX_GONE = 200
M.MAX_OPEN = 20               -- offers and grants (running or not) a company is the owner of
M.OFFER_MONTHS = 2            -- an offer not answered within that many game months goes
M.MONTHS = { 0, 1, 3, 6, 12 }
M.NEWS_KEEP = 30

-- which right a command needs on the entity at that argument (mpfever_common.lua's C.OWNER_ARGS lists the arguments checked)
M.NEEDS = {
	makeVehicleSetLineCmd = { [2] = "u" },
	makeVehicleBuyCmd = { [2] = "u" },
	makeVehicleSendToDepotCmd = { [3] = "u" },
	makeLineUpdateCmd = { [1] = "m" },
	makeLineDestroyCmd = { [1] = "m" },
	makeEntitySetNameCmd = { [1] = "m" },
	makeEntitySetColorCmd = { [1] = "m" },
}

-- ---------------------------------------------------------------------------------------------------------------- helpers
local function keyOf(origin)
	local plain = tostring(origin or ""):gsub("#.*$", "")
	return plain:lower(), plain
end

local function findCo(reg, id)
	for _, c in ipairs(type(reg) == "table" and reg.list or {}) do if c.id == id then return c end end
	return nil
end

local function members(c)
	if not c then return {} end
	if type(c.members) == "table" then return c.members end
	if type(c.key) == "string" and c.key ~= "" then return { { key = c.key } } end
	return {}
end

local function chief(c)
	if not c then return nil end
	if c.chief then return c.chief end
	local m = members(c)[1]
	return m and m.key or nil
end

local function isAi(c)
	if not c then return false end
	if c.ai or tostring(c.key or ""):sub(1, 3) == "ai:" then return true end
	for _, m in ipairs(members(c)) do if tostring(m.key or ""):sub(1, 3) == "ai:" then return true end end
	return false
end

-- a company that may give or receive: playing (not bankrupt, merged or empty) and not a computer company
local function playing(c) return c ~= nil and not c.gone and not isAi(c) end
M.playing, M.chief, M.keyOf = playing, chief, keyOf

-- who acts for a company: its chief, and the team leads its chief named (mpfever_feat_perms.lua: st.feat.perms.lead[key] = the
-- company's id). The same answer on every game, read from the saved state.
local function mayAct(st, c, key)
	if not c or not key then return false end
	if chief(c) == key then return true end
	local f = type(st) == "table" and type(st.feat) == "table" and st.feat.perms or nil
	if type(f) == "table" and type(f.lead) == "table" and f.lead[key] == c.id then return true end
	local me = type(st) == "table" and type(st.feat) == "table" and st.feat[M.ID] or nil
	return type(me) == "table" and type(me.mgr) == "table" and me.mgr[key] == c.id or false
end
M.mayAct = mayAct

local function int(x)
	local n = tonumber(x)
	if not n or n ~= n or n == math.huge or n == -math.huge then return nil end
	return math.floor(n)
end

local function oneOf(x, list)
	for _, v in ipairs(list) do if v == x then return true end end
	return false
end

local function peek(st)
	return type(st) == "table" and type(st.feat) == "table" and st.feat[M.ID] or nil
end

local function state(st, env)
	local s = env.state(st)
	s.seq = s.seq or 0
	s.grants = s.grants or {}
	s.news = s.news or {}
	s.newsSeq = s.newsSeq or 0
	return s
end

local function monthNow(env, s)
	if env.month then
		local ok, m = pcall(env.month)
		if ok and tonumber(m) then return math.floor(tonumber(m)) end
	end
	return s and s.mon or 0
end

local function nowMs(env)
	if env.gameTime then
		local ok, t = pcall(env.gameTime)
		if ok and tonumber(t) then return math.floor(tonumber(t)) end
	end
	return 0
end

-- The end of a running grant. It stays in s.gone a while, with the game time it really ends at (the event's time and a margin), so that a
-- build stamped just before that time is judged the same by a game that has applied the event and by one that has not yet: an
-- interface reads a snapshot of the state that can be a few steps old, and a fast game has applied what a slow one has not.
local function endGrant(s, g, env)
	if g.state ~= "active" then return end
	local now = nowMs(env)
	s.gone = type(s.gone) == "table" and s.gone or {}
	s.gone[#s.gone + 1] = { owner = g.owner, to = g.to, kind = g.kind, key = g.key, rights = g.rights, from = g.from or 0, till = now + M.MARGIN_MS }
	local i = 1
	while i <= #s.gone do
		if s.gone[i].till + M.GONE_MS < now or #s.gone > M.MAX_GONE then table.remove(s.gone, i) else i = i + 1 end
	end
end

local function news(s, t)
	s.newsSeq = (s.newsSeq or 0) + 1
	t.n = s.newsSeq
	s.news[#s.news + 1] = t
	while #s.news > M.NEWS_KEEP do table.remove(s.news, 1) end
end

local function book(env, c, amount, kind)
	amount = math.floor(amount + 0.5)
	if amount == 0 or not (c and c.ent) then return end
	env.book(c.ent, amount, kind)
end

-- "ub" from any order of the letters, only those the kind may carry; nil when none
function M.normRights(kind, rights)
	local allowed = M.KINDS[kind]
	if not allowed then return nil end
	local have, out = {}, {}
	for ch in tostring(rights or ""):gmatch(".") do have[ch] = true end
	for ch in M.RIGHT_ORDER:gmatch(".") do
		if have[ch] then
			if not allowed:find(ch, 1, true) then return nil end
			out[#out + 1] = ch
		end
	end
	if #out == 0 then return nil end
	return table.concat(out)
end

local function countOf(s, id)
	local n = 0
	for _, g in ipairs(s and s.grants or {}) do if g.owner == id then n = n + 1 end end
	return n
end

local function byId(list, id)
	for i, x in ipairs(list or {}) do if x.id == id then return x, i end end
	return nil
end

-- ---------------------------------------------------------------------------------------------------------------- the world
-- Read through these functions, which the integration (or the offline test) may replace.
M.rt = {}
local loaded = {}
local function modFile(name)
	if loaded[name] == nil then
		loaded[name] = false
		if type(ug_require) == "function" then
			local ok, m = pcall(ug_require, name)
			if not (ok and type(m) == "table") then ok, m = pcall(ug_require, "mpfever_1::/" .. name) end
			if ok and type(m) == "table" then loaded[name] = m end
		end
	end
	return loaded[name] or nil
end

function M.rt.R(env) return (env and env.R) or modFile("mpfever_refs.lua") end

-- A line's key is "L:<name>|<its stops>": the grants name it by its stops ("L|<stops>"), so that renaming a line does not end them
-- (two lines with the same stops share a grant). The other kinds' keys are kept.
function M.normKey(kind, key)
	if kind == "line" and type(key) == "string" then
		local stops = key:match("^L:[^|]*|(.*)$")
		if stops then return "L|" .. stops end
	end
	return key
end

-- the assets a company owns: { {kind, key, label} } as mpfever_eco.lua's E.lotsOf (the same keys on every game)
function M.rt.lots(env, st, c)
	if not (c and c.ent) then return {} end
	local lots = nil
	if env.lots then
		local l = env.lots(c.id)
		if type(l) == "table" then lots = l end
	end
	local E = modFile("mpfever_eco.lua")
	if not lots and E and E.lotsOf then
		local ok, l = pcall(E.lotsOf, { R = M.rt.R(env), log = env.log }, c)
		if ok and type(l) == "table" then lots = l end
	end
	if not lots then return {} end
	-- (a warehouse's station group: the stops of lines are settled there, see E.useGranted; the network of tracks and roads. Added
	-- to the list whichever way it was made: the game's own list (env.lots) has neither, so the network could not be offered there)
	if E then
		pcall(function()
			local R = M.rt.R(env)
			local byKey = {}
			for _, w in ipairs(E.warehousesOf({ R = R }, c.ent)) do
				local okg, sg = pcall(R.stationGroupOf, w)
				if okg and sg then byKey[E.warehouseKey(w)] = R.sgKey(sg) end
			end
			for _, l in ipairs(lots) do if l.kind == "warehouse" and byKey[l.key] then l.sg = byKey[l.key] end end
		end)
	end
	local hasNet = false
	for _, l in ipairs(lots) do if l.kind == "net" then hasNet = true end end
	if not hasNet then lots[#lots + 1] = { kind = "net", key = "N:" .. tostring(c.id), label = "" } end
	return lots
end

-- What an entity of the world is, as the keys of the lots: kind, key (nil when it is none of them). A line, a station group, or a
-- construction (a depot, a warehouse, a station's).
function M.rt.describe(env, e)
	local E, R = (env and env.E) or modFile("mpfever_eco.lua"), M.rt.R(env)
	if not (E and R and type(e) == "number") then return nil end
	local function comp(name) local ok, c = pcall(function() return api.engine.getComponent(e, api.type.ComponentType[name]) end) return ok and c or nil end
	if comp("LINE") then return "line", M.normKey("line", E.lineKey({ R = R }, e)) end
	if comp("STATION_GROUP") then return "station", R.sgKey(e) end
	local con = comp("CONSTRUCTION")
	if con then
		if con.depots and #con.depots > 0 then return "depot", E.depotKey(e) end
		if E.isWarehouseFile(con.fileName) then return "warehouse", E.warehouseKey(e) end
		if con.stations and #con.stations > 0 then
			-- (a station's construction: its station group, found among the owner's)
			local owner = R.ownerOf(e)
			for _, sg in ipairs(R.entitiesWith("STATION_GROUP")) do
				if R.ownerOf(sg) == owner then
					for _, x in ipairs(E.stationEntities({ R = R }, sg)) do if x == e then return "station", R.sgKey(sg) end end
				end
			end
		end
	end
	return nil
end

-- ---------------------------------------------------------------------------------------------------------------- the rights
-- Whether company `to` holds an active grant from `owner` on that asset with that right. With `at` (the game time a build is stamped
-- with, in ms) it answers for that time, not for the state's: a grant counts from its start (the accepting event's time and the margin)
-- and an ended one until its end (the same), so a build is judged the same on every game whatever step each game's state stands at.
function M.has(st, owner, to, kind, key, right, at)
	local s = peek(st)
	if not s then return false end
	key = M.normKey(kind, key)
	local function same(g)
		return g.owner == owner and g.to == to and g.kind == kind and M.normKey(g.kind, g.key) == key and g.rights:find(right, 1, true)
	end
	local timed = type(at) == "number"
	for _, g in ipairs(s.grants or {}) do
		if g.state == "active" and not g.unpaid and same(g) and (not timed or (g.from or 0) <= at) then return true end
	end
	if timed then
		for _, g in ipairs(s.gone or {}) do
			if same(g) and (g.from or 0) <= at and at < g.till then return true end
		end
	end
	return false
end

-- The guard's question for a command (docs/SHARING-MAP.md section 1): may company `actor` do `fn` on entity `e` (argument `i`) of
-- company `owner`? env is the options host's (env.on, env.R). The same answer on every game.
function M.allows(st, env, fn, i, e, actor, owner, at)
	if not (env and env.on and env.on("grants")) then return false end
	local need = M.NEEDS[fn] and M.NEEDS[fn][i]
	if not need then return false end
	local kind, key = M.rt.describe(env, e)
	if not kind then return false end
	return M.has(st, owner, actor, kind, key, need, at)
end

-- A build by company `actor` that removes construction `e` of company `owner`: allowed with the right "b" on it
function M.allowsRemove(st, env, e, actor, owner, at)
	if not (env and env.on and env.on("grants")) then return false end
	local kind, key = M.rt.describe(env, e)
	if not kind then return false end
	return M.has(st, owner, actor, kind, key, "b", at)
end

-- ---------------------------------------------------------------------------------------------------------------- the events
local function eventImpl(st, name, param, env)
	if not M.EVENTS[name] then return false end
	param = type(param) == "table" and param or {}
	local function refuse(why)
		env.log("share: " .. name .. " of '" .. tostring(param.mpfFrom) .. "' refused: " .. why)
		return false
	end
	if env.mode ~= "separate" or type(env.co) ~= "table" then return refuse("not in the one company per player mode") end
	if not env.on("grants") then return refuse("the grants are off") end
	local reg = env.co
	local key = keyOf(param.mpfFrom)
	local mine = findCo(reg, int(param.mpfCo))
	local s = peek(st)
	if name == "f_share_offer" then
		if not playing(mine) then return refuse("company " .. tostring(param.mpfCo) .. " may not give rights") end
		if not mayAct(st, mine, key) then return refuse("not the chief nor a team lead of company " .. mine.id) end
		local to = findCo(reg, int(param.to))
		if not playing(to) or to.id == mine.id then return refuse("company " .. tostring(param.to)) end
		local kind, akey = tostring(param.kind), param.key
		akey = M.normKey(kind, akey)
		if not M.KINDS[kind] or type(akey) ~= "string" or akey == "" then return refuse("asset " .. kind) end
		local rights = M.normRights(kind, param.rights)
		if not rights then return refuse("rights " .. tostring(param.rights) .. " for a " .. kind) end
		local rent, months = int(param.rent) or 0, int(param.months)
		if rent ~= tonumber(param.rent or 0) or rent < 0 or rent > M.MAX_RENT then return refuse("rent " .. tostring(param.rent)) end
		if not oneOf(months, M.MONTHS) then return refuse("months " .. tostring(param.months)) end
		local found = nil
		for _, l in ipairs(M.rt.lots(env, st, mine)) do if l.kind == kind and M.normKey(l.kind, l.key) == akey then found = l end end
		if not found then return refuse("company " .. mine.id .. " has no such " .. kind) end
		-- (the same asset to the same company again: the new offer replaces the old one, a running grant included)
		local again = nil
		for i, g in ipairs(s and s.grants or {}) do if g.owner == mine.id and g.to == to.id and g.kind == kind and g.key == akey then again = i end end
		-- (a grant of a fixed length binds both companies: a new offer would end it for the owner alone)
		if again and s.grants[again].state == "active" and s.grants[again].months > 0 then
			return refuse("grant " .. s.grants[again].id .. " of a fixed length is running on it: it ends with its length, or when the grantee agrees")
		end
		if not again and countOf(s, mine.id) >= M.MAX_OPEN then return refuse("company " .. mine.id .. " has " .. M.MAX_OPEN .. " grants open") end
		s = state(st, env)
		if again then endGrant(s, s.grants[again], env); table.remove(s.grants, again) end
		s.seq = s.seq + 1
		local g = { id = s.seq, owner = mine.id, to = to.id, kind = kind, key = akey, label = tostring(found.label or ""), rights = rights,
			rent = rent, months = months, state = "offer", mon = monthNow(env, s), sg = found.sg }
		s.grants[#s.grants + 1] = g
		news(s, { kind = "offer", owner = g.owner, to = g.to, what = { kind = kind, label = g.label }, rights = rights, rent = rent, months = months })
		env.log("share: company " .. mine.id .. " offers " .. rights .. " on " .. kind .. " '" .. g.label .. "' to company " .. to.id .. " (rent " .. rent .. ", " .. months .. " months, grant " .. g.id .. ")")
		return true
	end
	if name == "f_share_manager" then
		-- the chief of a company names the members of its company who give and answer for it too (or takes that back)
		if not (playing(mine) and chief(mine) == key) then return refuse("not the chief of company " .. tostring(param.mpfCo)) end
		local target = keyOf(param.key)
		local isMember = false
		for _, m in ipairs(members(mine)) do if keyOf(m.key) == target then isMember = true end end
		if not isMember or target == key then return refuse("'" .. tostring(param.key) .. "' is not another member of company " .. mine.id) end
		s = state(st, env)
		s.mgr = type(s.mgr) == "table" and s.mgr or {}
		local on = param.on == true or param.on == 1 or param.on == "1"
		s.mgr[target] = on and mine.id or nil
		env.log("share: " .. target .. (on and " may give rights for company " or " no longer gives rights for company ") .. mine.id)
		return true
	end
	if not s then return refuse("no grant") end
	local g, i = byId(s.grants, int(param.id))
	if not g then return refuse("no grant " .. tostring(param.id)) end
	if name == "f_share_answer" then
		if g.state ~= "offer" then return refuse("grant " .. g.id .. " is not an offer") end
		if not (mine and mine.id == g.to and playing(mine) and mayAct(st, mine, key)) then return refuse("not the chief nor a team lead of the grantee") end
		if not param.accept then
			table.remove(s.grants, i)
			news(s, { kind = "refused", owner = g.owner, to = g.to, what = { kind = g.kind, label = g.label } })
			return true
		end
		local owner = findCo(reg, g.owner)
		if not playing(owner) then
			table.remove(s.grants, i)
			return refuse("the owner is gone")
		end
		-- (the asset must still be the owner's)
		local found = false
		for _, l in ipairs(M.rt.lots(env, st, owner)) do if l.kind == g.kind and M.normKey(l.kind, l.key) == M.normKey(g.kind, g.key) then found = true end end
		if not found then
			table.remove(s.grants, i)
			news(s, { kind = "changed", owner = g.owner, to = g.to, what = { kind = g.kind, label = g.label } })
			return refuse("the asset changed")
		end
		g.state, g.start = "active", monthNow(env, s)
		g.from = nowMs(env) + M.MARGIN_MS
		news(s, { kind = "start", owner = g.owner, to = g.to, what = { kind = g.kind, label = g.label }, rights = g.rights, rent = g.rent, months = g.months })
		env.log("share: grant " .. g.id .. " accepted by company " .. mine.id .. ", from month " .. g.start)
		return true
	end
	if name == "f_share_endanswer" then
		if g.state ~= "active" or not g.ask then return refuse("grant " .. g.id .. " has no end asked") end
		if not (mine and mine.id == g.to and mayAct(st, mine, key)) then return refuse("not the chief nor a team lead of the grantee") end
		if param.accept then
			endGrant(s, g, env)
			table.remove(s.grants, i)
			news(s, { kind = "revoked", owner = g.owner, to = g.to, what = { kind = g.kind, label = g.label } })
			env.log("share: grant " .. g.id .. " ended, company " .. mine.id .. " agrees")
		else
			g.ask = nil
			news(s, { kind = "end_refused", owner = g.owner, to = g.to, what = { kind = g.kind, label = g.label } })
			env.log("share: company " .. mine.id .. " refuses to end grant " .. g.id)
		end
		return true
	end
	-- f_share_revoke: the owner's chief takes an offer or a grant back; the grantee's chief gives a running grant back
	local byOwner = mine and mine.id == g.owner and mayAct(st, mine, key)
	local byGrantee = mine and mine.id == g.to and mayAct(st, mine, key) and g.state == "active"
	if not (byOwner or byGrantee) then return refuse("not the chief of a company of the grant") end
	-- (a grant of a fixed length binds both companies: the owner asks for its end, the grantee's chief answers; a grant until
	-- taken back, an offer, and the grantee giving a grant back need no one's answer)
	if byOwner and g.state == "active" and g.months > 0 then
		if g.ask then return refuse("the end of grant " .. g.id .. " is asked already") end
		g.ask = monthNow(env, s)
		news(s, { kind = "end_ask", owner = g.owner, to = g.to, what = { kind = g.kind, label = g.label } })
		env.log("share: company " .. g.owner .. " asks company " .. g.to .. " to end grant " .. g.id)
		return true
	end
	endGrant(s, g, env)
	table.remove(s.grants, i)
	news(s, { kind = g.state == "offer" and "cancelled" or (byOwner and "revoked" or "given_back"), owner = g.owner, to = g.to, what = { kind = g.kind, label = g.label } })
	env.log("share: grant " .. g.id .. " ended by company " .. mine.id)
	return true
end

-- The grants that let a company use another company's station or depot (the right "u"), copied into the registry as
-- reg.useGrants[kind .. "|" .. key][company] = true. mpfever_eco.lua reads them (E.useGranted): a station or depot the company was
-- given the use of is open and free for it, whatever its rule. Rebuilt after every event and every month, so the same on every game.
local function sync(st, env)
	local reg = env and env.co
	if type(reg) ~= "table" then return end
	local s = peek(st)
	local out, any = {}, false
	if s and env.on and env.on("grants") then
		for _, g in ipairs(s.grants or {}) do
			if g.state == "active" and not g.unpaid and g.rights:find("u", 1, true) then
				local function give(kind, key)
					local k = kind .. "|" .. tostring(key)
					out[k] = out[k] or {}
					out[k][tostring(g.to)] = true
					any = true
				end
				if g.kind == "station" or g.kind == "depot" or g.kind == "warehouse" then give(g.kind, g.key) end
				-- (a warehouse is a station group of lines' stops too)
				if g.kind == "warehouse" and g.sg then give("station", g.sg) end
				-- (the right to use a line is the right to stop at its stops)
				if g.kind == "line" then
					local stops = M.normKey("line", g.key):match("^L|(.*)$")
					for stop in tostring(stops or ""):gmatch("[^;]+") do give("station", stop) end
				end
			end
		end
	end
	reg.useGrants = any and out or nil
end
M.sync = sync

function M.event(st, name, param, env)
	local ok = eventImpl(st, name, param, env)
	if ok then sync(st, env) end
	return ok
end

-- At the start of every game month, on every game: the rents of the running grants (the grantee pays the owner), the ones that
-- reached their length, the offers not answered, and everything that involves a company gone or an asset that is no more.
local function monthImpl(st, env)
	if env.mode ~= "separate" or not env.on("grants") then return end
	local s = peek(st)
	if not (s and #s.grants > 0) then return end
	local reg = env.co
	local m = env.month and monthNow(env, nil) or ((s.mon or 0) + 1)
	s.mon = m
	local lotsOf = {}
	local function has(owner, kind, key)
		if not lotsOf[owner.id] then lotsOf[owner.id] = M.rt.lots(env, st, owner) end
		for _, l in ipairs(lotsOf[owner.id]) do if l.kind == kind and M.normKey(l.kind, l.key) == M.normKey(kind, key) then return true end end
		return false
	end
	local i = 1
	while i <= #s.grants do
		local g = s.grants[i]
		local owner, to = findCo(reg, g.owner), findCo(reg, g.to)
		local drop, why = false, nil
		if not (playing(owner) and playing(to)) then drop, why = true, "gone"
		elseif g.state == "offer" then
			if m - (g.mon or m) >= M.OFFER_MONTHS then drop, why = true, "expired" end
		else
			if g.ask and m - g.ask >= M.OFFER_MONTHS then
				g.ask = nil
				news(s, { kind = "end_expired", owner = g.owner, to = g.to, what = { kind = g.kind, label = g.label } })
			end
			if not has(owner, g.kind, g.key) then drop, why = true, "asset" end
			-- (the month's rent first: a grant of three months pays three rents, then ends)
			if not drop and g.rent > 0 and m > (g.start or m) then
				-- (always charged, the balance allowed to go negative as the loans and the contracts do: the games' balances can differ
				-- for a while, so a right suspended for a balance would be suspended on one game and not on another)
				book(env, to, -g.rent, "maintenance")
				book(env, owner, g.rent, "income")
				g.paid = (g.paid or 0) + g.rent
				g.unpaid = nil
			end
			if not drop and g.months > 0 and m - (g.start or m) >= g.months then drop, why = true, "done" end
		end
		if drop then
			endGrant(s, g, env)
			table.remove(s.grants, i)
			news(s, { kind = "ended", owner = g.owner, to = g.to, what = { kind = g.kind, label = g.label }, why = why })
			env.log("share: grant " .. g.id .. " ended (" .. tostring(why) .. ")")
		else
			i = i + 1
		end
	end
end

-- ---------------------------------------------------------------------------------------------------------------- texts
function M.month(st, env)
	monthImpl(st, env)
	sync(st, env)
end

M.TX = {
	only_chief = { "Seuls le chef de l'entreprise et ses chefs d'équipe donnent, acceptent ou reprennent un droit.", "Only the company's chief and its team leads give, accept or take back a right." },
	only_separate = { "Les droits entre entreprises demandent une partie « une entreprise par joueur ».", "Rights between companies need a game with one company per player." },
	no_company = { "Votre entreprise arrive dans un instant.", "Your company is arriving in a moment." },
	no_other = { "Aucune autre entreprise de joueur dans cette partie.", "No other player's company in this game." },
	given = { "Droits que vous avez donnés", "Rights you gave" },
	got = { "Droits reçus", "Rights you received" },
	none = { "Rien pour l'instant.", "Nothing yet." },
	offer_to = { "Proposé à %s : %s sur %s, %s, %s.", "Offered to %s: %s on %s, %s, %s." },
	offer_from = { "Proposé par %s : %s sur %s, %s, %s.", "Offered by %s: %s on %s, %s, %s." },
	run_given = { "%s a %s sur %s, %s, %s.", "%s has %s on %s, %s, %s." },
	run_got = { "%s vous donne %s sur %s, %s, %s.", "%s gives you %s on %s, %s, %s." },
	accept = { "Accepter", "Accept" },
	refuse = { "Refuser", "Refuse" },
	cancel = { "Reprendre", "Take back" },
	give_back = { "Rendre", "Give back" },
	new = { "Donner un droit", "Give a right" },
	to_co = { "À l'entreprise : %s", "To company: %s" },
	asset = { "Bien : %s", "Asset: %s" },
	rights = { "Droits : %s", "Rights: %s" },
	rent = { "Loyer : %s par mois", "Rent: %s a month" },
	rent_free = { "Loyer : gratuit", "Rent: free" },
	length = { "Durée : %s", "Length: %s" },
	propose = { "Proposer", "Offer" },
	none_assets = { "Votre entreprise n'a rien à partager.", "Your company has nothing to share." },
	r_u = { "utiliser", "use" },
	r_m = { "gérer", "manage" },
	r_b = { "démolir", "demolish" },
	free = { "gratuit", "free" },
	rent_n = { "%s par mois", "%s a month" },
	until_back = { "jusqu'à reprise", "until taken back" },
	months_n = { "%s mois", "%s months" },
	k_line = { "ligne « %s »", "line « %s »" },
	k_station = { "gare « %s »", "station « %s »" },
	k_depot = { "dépôt « %s »", "depot « %s »" },
	k_warehouse = { "entrepôt « %s »", "warehouse « %s »" },
	how = { "Utiliser : vos véhicules peuvent aller sur la ligne ou dans le dépôt ; gérer : modifier, renommer ; démolir : retirer la construction. Le loyer est payé chaque mois par celui qui reçoit.",
		"Use: your vehicles can go on the line or into the depot; manage: change, rename; demolish: remove the construction. The rent is paid every month by the one who receives." },
	news = { "Dernières nouvelles", "Latest news" },
	n_offer = { "%s propose à %s : %s sur %s.", "%s offers %s: %s on %s." },
	n_refused = { "%s refuse le droit de %s sur %s.", "%s refuses the right from %s on %s." },
	n_start = { "%s a maintenant %s sur %s de %s.", "%s now has %s on %s from %s." },
	n_cancelled = { "%s reprend son offre à %s sur %s.", "%s takes back its offer to %s on %s." },
	n_revoked = { "%s reprend ses droits à %s sur %s.", "%s takes back its rights from %s on %s." },
	n_given_back = { "%s rend ses droits à %s sur %s.", "%s gives its rights back to %s on %s." },
	n_changed = { "L'offre de %s sur %s n'est plus possible : le bien a changé.", "The offer from %s on %s is no longer possible: the asset changed." },
	k_net = { "voies et routes", "tracks and roads" },
	n_rent_unpaid = { "%s ne peut pas payer son loyer pour %s : le droit est suspendu.", "%s cannot pay its rent for %s: the right is suspended." },
	n_rent_paid = { "%s a payé son loyer pour %s : le droit reprend.", "%s paid its rent for %s: the right is back." },
	mgr_title = { "Qui donne des droits pour l'entreprise", "Who gives rights for the company" },
	mgr_none = { "Aucun autre membre dans votre entreprise.", "No other member in your company." },
	mgr_note = { "Le chef, ses chefs d'équipe et les membres choisis ici donnent, acceptent et reprennent les droits.", "The chief, its team leads and the members chosen here give, accept and take back the rights." },
	end_btn = { "Demander la fin", "Ask to end" },
	end_waiting = { "Fin demandée : la réponse de %s est attendue.", "End asked: the answer of %s is awaited." },
	end_from = { "%s demande la fin de ce droit.", "%s asks to end this right." },
	end_yes = { "Accepter la fin", "Accept the end" },
	n_end_ask = { "%s demande à %s la fin de son droit sur %s.", "%s asks %s to end its right on %s." },
	n_end_refused = { "%s refuse la fin du droit de %s sur %s.", "%s refuses to end the right from %s on %s." },
	n_end_expired = { "La demande de %s pour finir le droit de %s sur %s est restée sans réponse : le droit continue.", "The request of %s to end the right of %s on %s went unanswered: the right goes on." },
	n_ended = { "Le droit de %s sur %s de %s prend fin.", "%s's right on %s of %s ends." },
}

function M.tr(T, pair, ...)
	local values, i = { ... }, 0
	local s = T(pair[1], pair[2])
	return (s:gsub("%%s", function() i = i + 1; return tostring(values[i] == nil and "" or values[i]) end))
end

function M.T(env)
	if env and type(env.T) == "function" then return env.T end
	local C = modFile("mpfever_common.lua")
	if C and type(C.T) == "function" then return C.T end
	return function(fr, en) return en end
end

function M.money(n)
	local s = tostring(math.floor(tonumber(n) or 0))
	local neg = s:sub(1, 1) == "-"
	if neg then s = s:sub(2) end
	local out = s:reverse():gsub("(%d%d%d)", "%1 "):reverse():gsub("^ ", "")
	return (neg and "-$" or "$") .. out
end

function M.assetText(T, w)
	local pair = w and M.TX["k_" .. tostring(w.kind)] or nil
	if not pair then return "?" end
	return M.tr(T, pair, w.label or "")
end

function M.rightsText(T, rights)
	local out = {}
	for ch in tostring(rights or ""):gmatch(".") do
		local pair = M.TX["r_" .. ch]
		if pair then out[#out + 1] = T(pair[1], pair[2]) end
	end
	return table.concat(out, ", ")
end

function M.rentText(T, rent)
	if (tonumber(rent) or 0) <= 0 then return T(M.TX.free[1], M.TX.free[2]) end
	return M.tr(T, M.TX.rent_n, M.money(rent))
end

function M.lengthText(T, months)
	if (tonumber(months) or 0) <= 0 then return T(M.TX.until_back[1], M.TX.until_back[2]) end
	return M.tr(T, M.TX.months_n, months)
end

-- a news of the state as the players read it; name(id) = a company's name
function M.newsText(T, n, name)
	local k, X = n.kind, M.TX
	local tr = function(pair, ...) return M.tr(T, pair, ...) end
	local what = M.assetText(T, n.what)
	if k == "offer" then return tr(X.n_offer, name(n.owner), name(n.to), M.rightsText(T, n.rights), what) end
	if k == "refused" then return tr(X.n_refused, name(n.to), name(n.owner), what) end
	if k == "start" then return tr(X.n_start, name(n.to), M.rightsText(T, n.rights), what, name(n.owner)) end
	if k == "cancelled" then return tr(X.n_cancelled, name(n.owner), name(n.to), what) end
	if k == "revoked" then return tr(X.n_revoked, name(n.owner), name(n.to), what) end
	if k == "given_back" then return tr(X.n_given_back, name(n.to), name(n.owner), what) end
	if k == "changed" then return tr(X.n_changed, name(n.owner), what) end
	if k == "ended" then return tr(X.n_ended, name(n.to), what, name(n.owner)) end
	if k == "rent_unpaid" then return tr(X.n_rent_unpaid, name(n.to), what) end
	if k == "rent_paid" then return tr(X.n_rent_paid, name(n.to), what) end
	if k == "end_ask" then return tr(X.n_end_ask, name(n.owner), name(n.to), what) end
	if k == "end_refused" then return tr(X.n_end_refused, name(n.to), name(n.owner), what) end
	if k == "end_expired" then return tr(X.n_end_expired, name(n.owner), name(n.to), what) end
	return nil
end

-- ---------------------------------------------------------------------------------------------------------------- GUI half
M.g = { seen = nil, lookAt = nil, heavy = nil, heavyAt = nil }

function M.enc(s)
	return (tostring(s == nil and "" or s):gsub("[%%\t\r\n;=]", function(ch) return string.format("%%%02X", ch:byte()) end))
end
function M.dec(s)
	return (tostring(s or ""):gsub("%%(%x%x)", function(h) return string.char(tonumber(h, 16)) end))
end
function M.encode(t)
	local keys = {}
	for k in pairs(t) do keys[#keys + 1] = tostring(k) end
	table.sort(keys)
	local out = {}
	for _, k in ipairs(keys) do
		local v = t[k]
		if v == true then v = "1" elseif v == false then v = "0" end
		out[#out + 1] = M.enc(k) .. "=" .. M.enc(v)
	end
	return table.concat(out, ";")
end
function M.decode(s)
	local t = {}
	for part in tostring(s or ""):gmatch("[^;]+") do
		local k, v = part:match("^([^=]*)=(.*)$")
		if k then t[M.dec(k)] = M.dec(v) end
	end
	return t
end

-- a company's name: its own, else its player's name in the game (the savegame's company has none of its own), else its number
local function coName(st, c)
	if not c then return "?" end
	if c.name and c.name ~= "" then return c.name end
	local nm = nil
	pcall(function()
		local n = api.engine.getComponent(c.ent, api.type.ComponentType.NAME)
		nm = n and n.name
	end)
	if type(nm) == "string" and nm ~= "" then return nm end
	return "#" .. tostring(c.id)
end

local function sayNews(s, reg, st, env)
	local last = s and s.newsSeq or 0
	if M.g.seen == nil then M.g.seen = last; return end
	if last <= M.g.seen then
		if last < M.g.seen then M.g.seen = last end
		return
	end
	local T = M.T(env)
	local me = tonumber(env.myCo)
	local function name(id) return coName(st, findCo(reg, id)) end
	for _, n in ipairs(s.news or {}) do
		if n.n > M.g.seen and (n.owner == me or n.to == me) then
			local ok, t = pcall(M.newsText, T, n, name)
			if ok and t then env.chat(t) end
		end
	end
	M.g.seen = last
end

-- the window's file (M.FILE): what this player's company can do and sees
local function windowFile(st, s, reg, env)
	local mine = findCo(reg, tonumber(env.myCo))
	local isChief = mine ~= nil and mayAct(st, mine, keyOf(env.me))
	local L = { "me\t" .. tostring(mine and mine.id or 0) .. "\t" .. (isChief and 1 or 0) }
	local names = {}
	for _, c in ipairs(reg.list or {}) do
		names[c.id] = coName(st, c)
		L[#L + 1] = "co\t" .. c.id .. "\t" .. M.enc(names[c.id]) .. "\t" .. (playing(c) and 1 or 0)
	end
	-- (the assets, which look through the map: only while the player looks at the page, every 10 s of real time)
	local now = env.realTime and env.realTime() or 0
	local looking = M.g.lookAt ~= nil and now - M.g.lookAt < 60 and now >= M.g.lookAt
	if not M.g.heavy then M.g.heavy = { lots = {} } end
	if looking and isChief and mine and (now - (M.g.heavyAt or -1000) >= 10 or now < (M.g.heavyAt or 0)) then
		M.g.heavyAt = now
		M.g.heavy = { lots = M.rt.lots(env, st, mine) }
	end
	if isChief then
		for _, l in ipairs(M.g.heavy.lots) do
			if M.KINDS[l.kind] then L[#L + 1] = "lot\t" .. tostring(l.kind) .. "\t" .. M.enc(l.key) .. "\t" .. M.enc(l.label) end
		end
	end
	if mine and chief(mine) == keyOf(env.me) then
		local mgr = s and type(s.mgr) == "table" and s.mgr or {}
		for _, mm in ipairs(members(mine)) do
			local k = keyOf(mm.key)
			if k ~= keyOf(env.me) then L[#L + 1] = "member\t" .. M.enc(k) .. "\t" .. (mgr[k] == mine.id and 1 or 0) end
		end
	end
	local me = mine and mine.id or -1
	for _, g in ipairs(s and s.grants or {}) do
		if g.owner == me or g.to == me then
			L[#L + 1] = "grant\t" .. g.id .. "\t" .. g.state .. "\t" .. g.owner .. "\t" .. g.to .. "\t" .. g.kind .. "\t" .. M.enc(g.label) .. "\t" .. g.rights
				.. "\t" .. g.rent .. "\t" .. g.months .. "\t" .. M.enc(g.key) .. "\t" .. (g.ask and "1" or "0")
		end
	end
	local T = M.T(env)
	local function name(id) return names[id] or ("#" .. tostring(id)) end
	local list = s and s.news or {}
	for i = math.max(1, #list - 7), #list do
		local n = list[i]
		if n.owner == me or n.to == me then
			local ok, t = pcall(M.newsText, T, n, name)
			if ok and t then L[#L + 1] = "news\t" .. M.enc(t) end
		end
	end
	env.write(M.FILE, L)
end

function M.gui(st, env)
	if not env.on("grants") then return end
	local reg = type(st) == "table" and st.co or nil
	if not (type(reg) == "table" and reg.mode == "separate") then return end
	local s = peek(st)
	sayNews(s, reg, st, env)
	windowFile(st, s, reg, env)
end

function M.request(kind, payload, st, env)
	if kind == "look" then
		M.g.lookAt = env.realTime and env.realTime() or 0
		return false
	end
	local p = type(payload) == "table" and payload or M.decode(payload)
	local reg = type(st) == "table" and st.co or nil
	if not (type(reg) == "table" and reg.mode == "separate") or not env.on("grants") then return false end
	local T = M.T(env)
	local mine = findCo(reg, tonumber(env.myCo))
	if not (mine and mayAct(st, mine, keyOf(env.me))) then
		env.chat(T(M.TX.only_chief[1], M.TX.only_chief[2]))
		return false
	end
	local yes = p.accept == true or p.accept == "1"
	if kind == "manager" then
		if chief(mine) ~= keyOf(env.me) then env.chat(T(M.TX.only_chief[1], M.TX.only_chief[2])); return false end
		env.send("f_share_manager", { key = p.key, on = p.on == true or p.on == "1" })
		return true
	end
	if kind == "offer" then
		env.send("f_share_offer", { to = tonumber(p.to), kind = p.kind, key = p.key, rights = p.rights, rent = tonumber(p.rent) or 0, months = tonumber(p.months) or 0 })
	elseif kind == "answer" then
		env.send("f_share_answer", { id = tonumber(p.id), accept = yes })
	elseif kind == "revoke" then
		env.send("f_share_revoke", { id = tonumber(p.id) })
	elseif kind == "endanswer" then
		env.send("f_share_endanswer", { id = tonumber(p.id), accept = yes })
	else
		return false
	end
	return true
end

-- ---------------------------------------------------------------------------------------------------------------- the page
M.form = {}

function M.parse(lines)
	local m = { cos = {}, names = {}, lots = {}, grants = {}, news = {}, members = {} }
	for _, line in ipairs(lines or {}) do
		local f = {}
		for x in (tostring(line) .. "\t"):gmatch("([^\t]*)\t") do f[#f + 1] = x end
		local k = f[1]
		if k == "me" then
			m.known = true
			m.me = tonumber(f[2]); if m.me == 0 then m.me = nil end
			m.chief = f[3] == "1"
		elseif k == "co" then
			local c = { id = tonumber(f[2]), name = M.dec(f[3]), ok = f[4] == "1" }
			m.cos[#m.cos + 1] = c
			m.names[c.id] = c.name
		elseif k == "lot" then
			m.lots[#m.lots + 1] = { kind = f[2], key = M.dec(f[3]), label = M.dec(f[4]) }
		elseif k == "member" then
			m.members[#m.members + 1] = { key = M.dec(f[2]), mgr = f[3] == "1" }
		elseif k == "grant" then
			m.grants[#m.grants + 1] = { id = tonumber(f[2]), state = f[3], owner = tonumber(f[4]), to = tonumber(f[5]), kind = f[6], label = M.dec(f[7]),
				rights = f[8] or "", rent = tonumber(f[9]) or 0, months = tonumber(f[10]) or 0, key = f[11] and M.dec(f[11]) or "", ask = f[12] == "1" }
		elseif k == "news" then
			m.news[#m.news + 1] = M.dec(f[2])
		end
	end
	return m
end

local function step(list, field, cur, d)
	if #list == 0 then return nil end
	local at = nil
	for i, x in ipairs(list) do if x[field] == cur then at = i end end
	if not at then return list[1][field] end
	return list[(at - 1 + d) % #list + 1][field]
end

local function pick(list, field, cur)
	for _, x in ipairs(list) do if x[field] == cur then return x end end
	return list[1]
end

-- the page's rows: { { item, ... }, ... }, an item = { text, cls } or { button, req = { kind, payload }, off } or { button, set = { field = value } }
function M.view(m, T, f)
	f = f or {}
	local X = M.TX
	local rows = {}
	local function tr(pair, ...) return M.tr(T, pair, ...) end
	local function text(s, cls) rows[#rows + 1] = { { text = s, cls = cls } } end
	local function row(items) rows[#rows + 1] = items end
	if not m.me then text(tr(m.known and X.no_company or X.only_separate)); return rows end
	local function name(id) return m.names[id] or ("#" .. tostring(id)) end
	local others = {}
	for _, c in ipairs(m.cos) do if c.ok and c.id ~= m.me then others[#others + 1] = c end end
	local off = not m.chief
	if off then text(tr(X.only_chief), "warning") end
	if #others == 0 then text(tr(X.no_other)) end
	text(tr(X.given), "title")
	local any = false
	for _, g in ipairs(m.grants) do
		if g.owner == m.me then
			any = true
			local w = M.assetText(T, g)
			local key = g.state == "offer" and X.offer_to or X.run_given
			local sentence = { text = tr(key, name(g.to), M.rightsText(T, g.rights), w, M.rentText(T, g.rent), M.lengthText(T, g.months)) }
			if g.state == "active" and g.months > 0 and g.ask then
				row({ sentence }); text(tr(X.end_waiting, name(g.to)))
			elseif g.state == "active" and g.months > 0 then
				row({ sentence, { button = tr(X.end_btn), req = { "revoke", M.encode({ id = g.id }) }, off = off } })
			else
				row({ sentence, { button = tr(X.cancel), req = { "revoke", M.encode({ id = g.id }) }, off = off } })
			end
		end
	end
	if not any then text(tr(X.none)) end
	text(tr(X.got), "title")
	any = false
	for _, g in ipairs(m.grants) do
		if g.to == m.me then
			any = true
			local w = M.assetText(T, g)
			if g.state == "offer" then
				row({ { text = tr(X.offer_from, name(g.owner), M.rightsText(T, g.rights), w, M.rentText(T, g.rent), M.lengthText(T, g.months)) },
					{ button = tr(X.accept), req = { "answer", M.encode({ id = g.id, accept = true }) }, off = off },
					{ button = tr(X.refuse), req = { "answer", M.encode({ id = g.id, accept = false }) }, off = off } })
			else
				local sentence = { text = tr(X.run_got, name(g.owner), M.rightsText(T, g.rights), w, M.rentText(T, g.rent), M.lengthText(T, g.months)) }
				if g.ask then
					row({ sentence }); text(tr(X.end_from, name(g.owner)))
					row({ { button = tr(X.end_yes), req = { "endanswer", M.encode({ id = g.id, accept = true }) }, off = off },
						{ button = tr(X.refuse), req = { "endanswer", M.encode({ id = g.id, accept = false }) }, off = off } })
				else
					row({ sentence, { button = tr(X.give_back), req = { "revoke", M.encode({ id = g.id }) }, off = off } })
				end
			end
		end
	end
	if not any then text(tr(X.none)) end
	if m.chief and #others > 0 then
		text(tr(X.new), "title")
		if #m.lots == 0 then
			text(tr(X.none_assets))
		else
			local lot = pick(m.lots, "key", f.lot)
			local to = pick(others, "id", f.to)
			local allowed = M.KINDS[lot.kind] or "u"
			local want = {}
			for ch in tostring(f.rights or "u"):gmatch(".") do if allowed:find(ch, 1, true) then want[ch] = true end end
			if next(want) == nil then want.u = true end
			local rights = ""
			for ch in M.RIGHT_ORDER:gmatch(".") do if want[ch] then rights = rights .. ch end end
			local rent = math.max(0, math.min(M.MAX_RENT, math.floor(tonumber(f.rent) or 0)))
			local months = oneOf(tonumber(f.months), M.MONTHS) and tonumber(f.months) or 0
			row({ { text = tr(X.asset, M.assetText(T, lot)) }, { button = "<", set = { lot = step(m.lots, "key", lot.key, -1), rights = false } },
				{ button = ">", set = { lot = step(m.lots, "key", lot.key, 1), rights = false } } })
			row({ { text = tr(X.to_co, to.name) }, { button = "<", set = { to = step(others, "id", to.id, -1) } },
				{ button = ">", set = { to = step(others, "id", to.id, 1) } } })
			local items = { { text = tr(X.rights, M.rightsText(T, rights)) } }
			for ch in allowed:gmatch(".") do
				local on = want[ch] == true
				local nw = {}
				for c2 in M.RIGHT_ORDER:gmatch(".") do if (c2 == ch) ~= (want[c2] == true) then nw[#nw + 1] = c2 end end
				items[#items + 1] = { button = (on and "[x] " or "[ ] ") .. T(X["r_" .. ch][1], X["r_" .. ch][2]), set = { rights = #nw > 0 and table.concat(nw) or "u" } }
			end
			row(items)
			local ri = { { text = tr(X.rent, M.money(rent)) } }
			for _, d in ipairs({ -100000, -10000, 10000, 100000 }) do
				ri[#ri + 1] = { button = (d > 0 and "+" or "-") .. (math.abs(d) >= 100000 and "100 k" or "10 k"), set = { rent = math.max(0, math.min(M.RENT_CAP or M.MAX_RENT, rent + d)) } }
			end
			row(ri)
			local nextMonths = M.MONTHS[1]
			for i, x in ipairs(M.MONTHS) do if x == months then nextMonths = M.MONTHS[i % #M.MONTHS + 1] end end
			row({ { text = tr(X.length, M.lengthText(T, months)) }, { button = ">", set = { months = nextMonths } } })
			row({ { button = tr(X.propose), req = { "offer", M.encode({ to = to.id, kind = lot.kind, key = lot.key, rights = rights, rent = rent, months = months }) } } })
			text(tr(X.how))
		end
	end
	if #m.news > 0 then
		text(tr(X.news), "title")
		for _, t in ipairs(m.news) do text(t) end
	end
	return rows
end

function M.act(u, item)
	if item.off then return end
	if item.req then
		u.request(item.req[1], item.req[2])
	elseif item.set then
		for k, v in pairs(item.set) do
			if v == false then M.form[k] = nil else M.form[k] = v end
		end
	end
	if u.refresh then u.refresh() end
end

-- What an object's window (a station's, a depot's) shows: the grants on that one asset, and what the chief may do about them.
-- m = M.parse of the page's file; nil when this player has no company here.
--   mine    the asset is this player's company's   chief  this player acts for it
--   given   the grants the company gave on it (offers too)   got  the grants it was given on it
--   others  the companies it may give to ({ id, name })   rights  the letters a grant on this kind may carry
function M.forObject(m, kind, key, mine)
	if not (m and m.me and M.KINDS[kind]) then return nil end
	local o = { mine = mine == true, chief = m.chief == true, given = {}, got = {}, others = {}, rights = M.KINDS[kind] }
	for _, g in ipairs(m.grants) do
		if g.kind == kind and g.key == key then
			if g.owner == m.me then o.given[#o.given + 1] = g elseif g.to == m.me then o.got[#o.got + 1] = g end
		end
	end
	for _, c in ipairs(m.cos) do if c.ok and c.id ~= m.me then o.others[#o.others + 1] = c end end
	return o
end

-- (the Hub's page, drawn as the trade page is: two tabs, the rights as cards, a right given in three steps, a field for the rent)
M.TX2 = {
	tab_now = { "Droits en cours", "Current rights" },
	step1 = { "1. Ce que vous partagez", "1. What you share" },
	step2 = { "2. L'entreprise qui le reçoit", "2. The company that receives it" },
	step3 = { "3. Droits, loyer et durée", "3. Rights, rent and length" },
	pick = { "Choisir", "Pick" },
	change = { "Changer", "Change" },
	chosen = { "Vous partagez %s.", "You share %s." },
	h_asset = { "Bien", "Asset" },
	h_lines = { "Lignes", "Lines" },
	h_stations = { "Gares et arrêts", "Stations and stops" },
	h_depots = { "Dépôts", "Depots" },
	h_nets = { "Voies et routes", "Tracks and roads" },
	h_warehouses = { "Entrepôts", "Warehouses" },
	rent_field = { "Loyer par mois, en dollars (0 = gratuit)", "Rent a month, in dollars (0 = free)" },
	obj_row = { "Droits entre entreprises : %s donné(s), %s reçu(s)", "Rights between companies: %s given, %s received" },
	obj_manage = { "Gérer les droits…", "Manage rights…" },
	rent_bad = { "Tapez un loyer entre 0 et 100 millions de dollars.", "Type a rent between 0 and 100 million dollars." },
}

function M.uiRich(u, m, T)
	local X, Y = M.TX, M.TX2
	local f = M.form
	local function tr(pair, ...) return M.tr(T, pair, ...) end
	local function name(id) return m.names[id] or ("#" .. tostring(id)) end
	local function digits(s) return tonumber((tostring(s or ""):gsub("[^%d]", ""))) end
	local function req(kind, t) u.request(kind, M.encode(t)); for k in pairs(f) do if k ~= "tab" then f[k] = nil end end; if kind == "offer" then f.tab = "now" end end
	if not m.me then u.add(u.text(tr(m.known and X.no_company or X.only_separate))); return end
	local others = {}
	for _, c in ipairs(m.cos) do if c.ok and c.id ~= m.me then others[#others + 1] = c end end
	local off = not m.chief
	local tab = f.tab == "give" and "give" or "now"
	u.add(u.row({ u.button(tr(Y.tab_now), function() f.tab = "now" end, tab == "now"),
		u.button(tr(X.new), function() f.tab = "give" end, tab == "give") }))
	u.add(u.gap(8))
	if off then u.add(u.text(tr(X.only_chief), "warning")) end
	if #others == 0 then u.add(u.muted(tr(X.no_other))) end
	if tab == "now" then
		u.add(u.title(tr(X.got)))
		local any = false
		for _, g in ipairs(m.grants) do
			if g.to == m.me then
				any = true
				local gid = g.id
				local kids = { u.text(tr(g.state == "offer" and X.offer_from or X.run_got, name(g.owner), M.rightsText(T, g.rights), M.assetText(T, g), M.rentText(T, g.rent), M.lengthText(T, g.months))) }
				if g.state == "offer" then
					kids[#kids + 1] = u.row({ u.button(tr(X.accept), function() req("answer", { id = gid, accept = true }) end, true, not off),
						u.button(tr(X.refuse), function() req("answer", { id = gid, accept = false }) end, false, not off) })
				elseif g.ask then
					kids[#kids + 1] = u.muted(tr(X.end_from, name(g.owner)))
					kids[#kids + 1] = u.row({ u.button(tr(X.end_yes), function() req("endanswer", { id = gid, accept = true }) end, true, not off),
						u.button(tr(X.refuse), function() req("endanswer", { id = gid, accept = false }) end, false, not off) })
				else
					kids[#kids + 1] = u.row({ u.button(tr(X.give_back), function() req("revoke", { id = gid }) end, false, not off) })
				end
				u.add(u.card(M.assetText(T, g), kids, { color = u.coColor(g.owner) }))
				u.add(u.gap(6))
			end
		end
		if not any then u.add(u.muted(tr(X.none))) end
		u.add(u.title(tr(X.given)))
		any = false
		for _, g in ipairs(m.grants) do
			if g.owner == m.me then
				any = true
				local gid = g.id
				u.add(u.card(M.assetText(T, g), {
					u.text(tr(g.state == "offer" and X.offer_to or X.run_given, name(g.to), M.rightsText(T, g.rights), M.assetText(T, g), M.rentText(T, g.rent), M.lengthText(T, g.months))),
					(g.state == "active" and g.months > 0 and g.ask) and u.muted(tr(X.end_waiting, name(g.to)))
						or u.row({ u.button((g.state == "active" and g.months > 0) and tr(X.end_btn) or tr(X.cancel), function() req("revoke", { id = gid }) end, false, not off) }),
				}, { color = u.coColor(g.to) }))
				u.add(u.gap(6))
			end
		end
		if not any then u.add(u.muted(tr(X.none))) end
		-- who else gives rights for the company: the chief's own choice
		if m.chief then
			u.add(u.title(tr(X.mgr_title)))
			if #m.members == 0 then u.add(u.muted(tr(X.mgr_none))) end
			local bs = {}
			for _, mm in ipairs(m.members) do
				local k, on = mm.key, mm.mgr
				bs[#bs + 1] = u.button(k, function() req("manager", { key = k, on = not on }) end, on)
			end
			if #bs > 0 then u.add(u.row(bs)) end
			u.add(u.muted(tr(X.mgr_note)))
		end
	elseif m.chief and #others > 0 then
		u.add(u.title(tr(X.new)))
		local lot = nil
		for _, l in ipairs(m.lots) do if f.lot and l.key == f.lot and l.kind == f.lotKind then lot = l end end
		u.add(u.text(tr(Y.step1)))
		if not lot then
			if #m.lots == 0 then u.add(u.muted(tr(X.none_assets))) end
			for _, kind in ipairs({ "line", "station", "depot", "warehouse", "net" }) do
				local lines = {}
				for _, l in ipairs(m.lots) do
					if l.kind == kind then
						local key, k2 = l.key, l.kind
						lines[#lines + 1] = { (l.kind == "net") and tr(Y.h_nets) or (l.label ~= "" and l.label or key), u.button(tr(Y.pick), function() f.lot, f.lotKind, f.rights = key, k2, nil end, false, true) }
					end
				end
				if #lines > 0 then
					u.add(u.muted(tr(Y["h_" .. kind .. "s"])))
					table.insert(lines, 1, { tr(Y.h_asset), "" })
					u.add(u.table(lines, { 75, 25 }, true))
					u.add(u.gap(6))
				end
			end
		else
			u.add(u.row({ u.text(tr(Y.chosen, M.assetText(T, lot))), u.button(tr(Y.change), function() f.lot, f.lotKind, f.rights = nil, nil, nil end) }))
			u.add(u.gap(6))
			u.add(u.text(tr(Y.step2)))
			local to = pick(others, "id", f.to)
			local bs = {}
			for _, c in ipairs(others) do
				local cid = c.id
				bs[#bs + 1] = u.button(c.name, function() f.to = cid end, c.id == to.id)
			end
			u.add(u.row(bs))
			u.add(u.gap(6))
			u.add(u.text(tr(Y.step3)))
			local allowed = M.KINDS[lot.kind] or "u"
			local want = {}
			for ch in tostring(f.rights or "u"):gmatch(".") do if allowed:find(ch, 1, true) then want[ch] = true end end
			if next(want) == nil then want.u = true end
			local rights = ""
			for ch in M.RIGHT_ORDER:gmatch(".") do if want[ch] then rights = rights .. ch end end
			local rb = {}
			for ch in allowed:gmatch(".") do
				local nw = {}
				for c2 in M.RIGHT_ORDER:gmatch(".") do if (c2 == ch) ~= (want[c2] == true) then nw[#nw + 1] = c2 end end
				local nv = #nw > 0 and table.concat(nw) or "u"
				rb[#rb + 1] = u.button(T(M.TX["r_" .. ch][1], M.TX["r_" .. ch][2]), function() f.rights = nv end, want[ch] == true)
			end
			u.add(u.row(rb))
			u.add(u.input(tr(Y.rent_field), function(v) f.rent = digits(v) end, "share_rent", 260))
			local rent = math.floor(tonumber(f.rent) or 0)
			local ok = rent >= 0 and rent <= M.MAX_RENT
			local months = oneOf(tonumber(f.months), M.MONTHS) and tonumber(f.months) or 0
			local ms = {}
			for _, x in ipairs(M.MONTHS) do
				local v = x
				ms[#ms + 1] = u.button(M.lengthText(T, x), function() f.months = v end, x == months)
			end
			u.add(u.muted(tr(X.length, "")))
			u.add(u.row(ms))
			if not ok then u.add(u.text(tr(Y.rent_bad), "error")) end
			u.add(u.gap(4))
			u.add(u.muted(tr(X.offer_to, to.name, M.rightsText(T, rights), M.assetText(T, lot), M.rentText(T, rent), M.lengthText(T, months))))
			local kind, key, tid = lot.kind, lot.key, to.id
			u.add(u.row({ u.button(tr(X.propose), function() req("offer", { to = tid, kind = kind, key = key, rights = rights, rent = rent, months = months }) end, true, ok),
				u.button(tr(X.cancel), function() f.lot, f.lotKind, f.rights = nil, nil, nil end) }))
		end
	end
	if #m.news > 0 then
		u.add(u.title(tr(X.news)))
		for _, t in ipairs(m.news) do u.add(u.muted(t)) end
	end
	u.help("share", { X.how })
end

function M.ui(u)
	local T = u.T or function(fr, en) return en end
	local now = os.clock()
	if not M.lookAt or now - M.lookAt >= 15 or now < M.lookAt then
		M.lookAt = now
		u.request("look", "")
	end
	if u.rich and not u.oldMenus and u.choice and u.help and u.input and u.table and u.card then
		local okR, errR = pcall(M.uiRich, u, M.parse(u.read(M.FILE) or {}), T)
		if okR then return {} end
		if u.add then u.add(u.text("share: " .. tostring(errR), "error")) end
		return {}
	end
	local rows = M.view(M.parse(u.read(M.FILE) or {}), T, M.form)
	local nodes = {}
	local function add(n) if n ~= nil then if u.add then u.add(n) else nodes[#nodes + 1] = n end end end
	for _, r in ipairs(rows) do
		local buttons = {}
		for _, it in ipairs(r) do
			if it.button then
				local item = it
				buttons[#buttons + 1] = u.button(it.button, function() M.act(u, item) end, false, not it.off)
			elseif it.cls == "title" and u.title then
				add(u.gap and u.gap(6) or nil)
				add(u.title(it.text))
			else
				add(u.text(it.text, it.cls))
			end
		end
		if #buttons > 0 then add(u.row and u.row(buttons) or buttons[1]) end
	end
	return nodes
end

return M
