-- (0.9.14, #684) The long texts of MPFever's window and of its page in the main menu go on to a second line: the game no longer
-- wraps a text by the "width" given to it (TextView), it does by the style "textAutoWrap", which only a style sheet file can
-- give (api.gui.StyleSheet, the inline style, has no such field). One class per width, "mpfw-<width>", from 40 to 1700 by 10;
-- the class of a width is written the same way in mpfever_menu.lua (wrapClass) and mpfever_ui.script.lua (K.wrap).
-- maxSize, not size: a short text keeps its own width, as before. MPFEVER_TEXTWRAP=0: no text asks for these classes.
local ssu = require "::/gui/main/stylesheetutil.lua"

function data()
	local result = {}
	local a = ssu.makeAdder(result)
	for w = 40, 1700, 10 do
		a("TextView!mpfw-" .. w, { maxSize = { w, -1 }, textAutoWrap = true })
	end
	return result
end
