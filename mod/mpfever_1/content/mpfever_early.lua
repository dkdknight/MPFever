-- (0.9.15, #700) Loaded by the native module (winhttp.dll) with the first game script that the game updates in a step of the
-- simulation (game_mechanics/achievements/achievements.script), when the game was started by MPFever.
--
-- The engine throws a Lua state of the simulation away and makes a new one in the middle of a game, each game at its own
-- moment. The game's scripts are updated in the order of their paths, the towns' before MPFever's: in the first step of a new
-- state the towns drew from the game's own math.random, while the other games drew from MPFever's (see installRandom in
-- mpfever_bridge.script.lua). town_growth.script.tl decides with one draw whether a town builds: a town built on one game only,
-- and every number given after it differed. Now that first script's first update in a state has MPFever's script put its
-- shared draws in place, before the step's first draw. (Not when the file is loaded: a new state's scripts are loaded ahead,
-- when the game's loader is not there yet.) MPFEVER_EARLYRNG=0: at MPFever's own first update, as before.
-- No backslash characters on purpose.
if package.loaded["mpfever_early_wrap"] then return {} end
local PATH = "mpfever_1::/mpfever_bridge.script"
local done = false
local function install()
	if type(os) ~= "table" or os.getenv("MPFEVER_EARLYRNG") == "0" or os.getenv("MPFEVER_DIR") == nil then return end
	if game[PATH] == nil and loaderHelper then loaderHelper:useFn(PATH .. "@early") end
	if game[PATH] then game[PATH].early() end
end
-- script: what the game's file gives (its functions); its update alone is changed, and only for its first call in this state
package.loaded["mpfever_early_wrap"] = function(script)
	if type(script) ~= "table" or type(script.update) ~= "function" then return script end
	local update = script.update
	script.update = function(...)
		if not done then
			done = true
			local ok, err = pcall(install)
			if not ok then pcall(print, "[MPFEVER-EARLY] " .. tostring(err)) end
		end
		return update(...)
	end
	return script
end
return {}
