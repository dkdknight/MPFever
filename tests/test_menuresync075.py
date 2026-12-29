"""The Multiplayer page's « Host » tab keeps its title row (« New game… » and the filter) when the resynchronisation box shows
(0.7.5, mpfever_menu.lua).

0.7.4 added a row « Show the resynchronisation savegames » between the title row and the savegames' list, but the list kept its
height (500): the page was taller than the game's card, and the game squeezed the title row out, « New game… » with it
(players reported the button gone; checked on screen 2026-11-07, then by the user after the fix). The list now gives that row
its room (64 less) when the row is shown; MPFEVER_RESYNCROWOLD=1: as 0.7.4.
Run: python tests/test_menuresync075.py
"""
import os, re, sys

HERE = os.path.dirname(os.path.abspath(__file__))
src = open(os.path.join(HERE, "..", "mod", "mpfever_1", "content", "mpfever_menu.lua"), encoding="utf-8").read()
fails = []


def check(cond, name):
    print(("ok   " if cond else "FAIL ") + name)
    if not cond:
        fails.append(name)


i = src.find('elseif tab:old() == "host" then')
j = src.find('elseif tab:old() == "servers"', i)
host = src[i:j]
check(i > 0 and j > i, "the Host tab found")
title = host.find('T("Choisissez la sauvegarde à partager"')
newgame = host.find('T("Nouvelle partie…"')
row = host.find("local resyncRow = nResync > 0 or showResync:old()")
scroll = host.find("builtin.ScrollArea{")
check(0 < title < newgame < row < scroll, "title row with « New game… », then the resynchronisation row, then the list")
check("if resyncRow then" in host, "the resynchronisation row shown on the same condition")
m = re.search(r"\(hasError and 440 or 500\)\s*-\s*\(\(resyncRow and os\.getenv\(\"MPFEVER_RESYNCROWOLD\"\) ~= \"1\"\) and 64 or 0\)", host)
check(m is not None and m.start() > scroll, "the list gives the row 64 of its height (MPFEVER_RESYNCROWOLD=1: as 0.7.4)")

# (0.9.15, #701) the resynchronisation's copy shown without the box when it is the newest savegame
check("(showResync:old() or s == newest or not (isResyncSave(s.saveName) or isAutosave(s.saveName)))" in host and "local newest = newestResync(saves:old())" in host,
      "the newest « MPFever resync » is in the list without the box")
try:
    import lupa.lua52 as lupa
    L = lupa.LuaRuntime()
    a = src.index("local function isResyncSave(name)")
    L.execute("ENVV = {} os.getenv = function(k) return ENVV[k] end\n" + src[a:src.index("local function listSaves()", a)].replace("\r\n", "\n") + """
      function Q(...) local l = {} for i, n in ipairs({ ... }) do l[i] = { saveName = n } end local s = newestResync(l) return s and s.saveName end""")
    q = L.eval("Q")
    check(q("MPFever resync", "My map") == "MPFever resync", "  newer than the save made by hand: shown")
    check(q("My map", "MPFever resync") is None, "  older: under the box")
    check(q("MPFever resync Anna", "MPFever resync", "My map") == "MPFever resync", "  a player's copy does not hide it")
    check(q("MPFever resync Anna", "My map") is None and q() is None, "  a player's copy alone, no savegame: nothing")
    check(q("autosave_My map_1950", "MPFever resync", "My map") == "MPFever resync", "  an automatic savegame, under the box too, does not hide it")
    ls = src[src.index("local function listSaves()"):src.index("-- The mods of a savegame (MPFever left out)")]
    check('not (isAutosave(name) and os.getenv("MPFEVER_MENU_AUTOSAVES") == "0")' in ls and 'name:find("^crash_")' in ls,
          "automatic savegames listed under the box (MPFEVER_MENU_AUTOSAVES=0: not listed), the crash ones never")
    L.execute('ENVV.MPFEVER_MENU_RESYNCNEW = "0"')
    check(q("MPFever resync", "My map") is None, "  MPFEVER_MENU_RESYNCNEW=0: under the box, as before")
except ImportError:
    print("lupa is not installed: newestResync not run")

print(f"\n{len(fails)} failure(s)" if fails else "\nall passed")
sys.exit(1 if fails else 0)
