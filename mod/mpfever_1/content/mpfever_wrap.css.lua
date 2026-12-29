-- (0.9.14, #684) The long texts of MPFever's window (the Hub) go on to a second line: the game no longer wraps a text by the
-- "width" given to it (TextView), it does by the style "textAutoWrap", which only a style sheet file can give (api.gui.StyleSheet,
-- the inline style, has no such field). One class per width, "mpfw-<width>", from 40 to 1700 by 10, asked for by K.wrap in
-- mpfever_ui.script.lua. maxSize, not size: a short text keeps its own width, as before. The main menu does not load a mod's
-- style sheets: see longText in mpfever_menu.lua for the lobby. MPFEVER_TEXTWRAP=0: no text asks for these classes.
local ssu = require "::/gui/main/stylesheetutil.lua"

function data()
	local result = {}
	local a = ssu.makeAdder(result)
	for w = 40, 1700, 10 do
		a("TextView!mpfw-" .. w, { maxSize = { w, -1 }, textAutoWrap = true })
	end
	return result
end
