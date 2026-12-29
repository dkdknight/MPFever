"""Offline test: the long texts of MPFever's window and of its main menu page go on to a second line (0.9.14, #684;
mpfever_wrap.css.lua and K.wrap in mpfever_ui.script.lua, longText and text in mpfever_menu.lua, switch MPFEVER_TEXTWRAP).

#684 (2026-12): the descriptions of the game options stayed on one line, cut at the edge of their card, in the lobby and in the
Hub: the game no longer wraps a text by the "width" given to it. It does by the style "textAutoWrap", which only a style sheet
file can give.
In a game, the mod's own style sheet has a class per width ("mpfw-<width>", by 10), asked for by every text given a width:
  - a rule for each width from 40 to 1700 by 10, that wraps, with the width as the largest one;
  - K.wrap: always a class that the style sheet has, never wider than asked; none without a width, for a heading, or with
    MPFEVER_TEXTWRAP=0; K.text, K.muted and K.colored use it.
In the main menu, where the game does not load a mod's style sheets (seen on 2026-12-29), the menu's own rule for the release
notes is used ("!main-menu-notice !release-note TextView", "left"):
  - a text that may be longer than its width is put in two boxes of these names, at its width, with the whole text as a tooltip;
  - a shorter one, one without a width, and every one with MPFEVER_TEXTWRAP=0: drawn as before;
  - the letters of the Asian scripts count double.
The descriptions of the options are given a width, in the lobby and in the Hub.
Needs lupa (pip install lupa). Run: python tests/test_textwrap0914.py
"""
import os
import re
import sys

try:
    import lupa.lua52 as lupa
except ImportError:
    print("lupa is not installed (pip install lupa): test skipped")
    sys.exit(0)

HERE = os.path.dirname(os.path.abspath(__file__))
CONTENT = os.path.join(HERE, "..", "mod", "mpfever_1", "content")


def read(name):
    return open(os.path.join(CONTENT, name), encoding="utf-8").read().replace("\r\n", "\n")


css, menu, ui = read("mpfever_wrap.css.lua"), read("mpfever_menu.lua"), read("mpfever_ui.script.lua")
fails = []


def check(cond, name, got=""):
    print(("ok   " if cond else "FAIL ") + name + (f" ({got})" if got != "" and not cond else ""))
    if not cond:
        fails.append(name)


print("the style sheet")
L = lupa.LuaRuntime(unpack_returned_tuples=True)
L.execute('''
RULES = {}
function require(p) assert(p == "::/gui/main/stylesheetutil.lua", p)
  return { makeAdder = function(res) return function(sel, st) RULES[sel] = st; res[#res + 1] = sel end end } end
''')
L.execute(css)
n = L.eval("#data()")
rules = {k: (v["maxSize"][1], v["maxSize"][2], v["textAutoWrap"]) for k, v in L.eval("RULES").items()}
check(n == 167 and len(rules) == 167, "167 rules, one per width from 40 to 1700", n)
check(all(re.fullmatch(r"TextView!mpfw-\d+", k) and v == (int(k.rsplit("-", 1)[1]), -1, True) for k, v in rules.items()),
      "each wraps a text at its own width, of any height")


def cut(src, start, end):
    i = src.find(start)
    j = src.find(end, i)
    assert 0 <= i < j, start
    return src[i:j + len(end)]


wu = cut(ui, '\tK.wrapOff = os.getenv("MPFEVER_TEXTWRAP") == "0"\n', "\n\tend\n")


def runtime(off):
    R = lupa.LuaRuntime(unpack_returned_tuples=True)
    R.execute("os = { getenv = function(k) if k == 'MPFEVER_TEXTWRAP' then return %s end end }" % ("'0'" if off else "nil"))
    R.execute("local K = {}\n" + wu + "\nUI = K.wrap")
    wm = menu[menu.index('\tlocal wrapOff = os.getenv("MPFEVER_TEXTWRAP") == "0"\n'):menu.index("\t-- (some of the game's icons are large pictures: always a fixed size)")]
    R.execute("""local V = "V"
local builtin = {}
for _, k in ipairs({ "TextView", "Component", "BoxLayout" }) do builtin[k] = function(p) p.kind = k; return p end end
local function style(t) return t end
""" + wm + "\nMENU = text")
    return R.eval("UI"), R.eval("MENU")


print("the class of a width, in the Hub")
u, m = runtime(False)
got = [(w, u(w)) for w in (40, 41, 49.9, 100, 290, 299, 300, 785.5, 1614, 1700, 1701, 4000)]
check(all(a.startswith(", mpfw-") and ("TextView!" + a[2:]) in rules for _, a in got), "always one of the style sheet's", got)
check(all(int(a.rsplit("-", 1)[1]) <= w and (w > 1700 or w - int(a.rsplit("-", 1)[1]) < 10) for w, a in got), "never wider than asked, less than 10 under", got)
check(all(u(w) == "" for w in (None, 0, 39, "300")), "no width, too small, not a number: no class")
check(u(300, "font-scale-title-4") == "" and u(300, "font-scale-headline") == "" and u(300, "font-scale-body") == ", mpfw-300", "a heading: no class")

print("a text of the main menu")
LONG = "Every cargo has a price that follows the map's supply and demand: buy lots where they are cheap."


def shape(n):
    """The names of the boxes around the text, then the text's own."""
    out = []
    while n["kind"] != "TextView":
        out.append(n["meta"]["class"])
        n = n["layout"]["children"][1]
    return out, n


boxes, view = shape(m(LONG, "font-scale-body", 300.6))
check(boxes == ["main-menu-notice", "release-note"] and view["meta"]["class"] == "font-scale-body, left", "a long one: in the two boxes of the release notes' rule, on the left", (boxes, view["meta"]["class"]))
check(view["meta"]["styleSheet"]["size"][1] == 300 and view["meta"]["styleSheet"]["size"][2] == -1 and view["text"] == LONG and view["tooltipWhenClipped"] == LONG,
      "  at its width (a whole number), of any height, the whole text as a tooltip if it is cut")
for what, args in (("a short one", ("Rules", "font-scale-body", 300)), ("one without a width", (LONG,)), ("one with a width it fits in", (LONG, None, 1600))):
    boxes, view = shape(m(*args))
    check(boxes == [] and view["meta"]["styleSheet"] is None and view["meta"]["class"] == "font-scale-body" and view["width"] == (args[2] if len(args) > 2 else None), what + ": as before", (boxes, view["width"]))
check(shape(m("\u8d44\u6e90" * 8, None, 300))[0] and not shape(m("ab" * 8, None, 300))[0], "16 Chinese letters are longer than 300, 16 Latin ones are not")
u, m = runtime(True)
check(u(300) == "" and shape(m(LONG, "font-scale-body", 300))[0] == [], "MPFEVER_TEXTWRAP=0: as before, in both")

print("the texts that use it")
for name, piece in (("K.text", '(", " .. cls) or "") .. K.wrap(width, class) }'), ("K.muted", 'class = "font-scale-body" .. K.wrap(width), styleSheet = cached("muted"'),
                    ("K.colored", 'class = (class or "font-scale-body") .. K.wrap(width, class), styleSheet = K.style { color = c }')):
    check(piece in cut(ui, "\tfunction " + name + "(", "\n\tend\n"), name)
kt = wu + cut(ui, "\tfunction K.text(", "\n\tend\n")
R = lupa.LuaRuntime(unpack_returned_tuples=True)
R.execute("os = { getenv = function() end } K = {} builtin = { TextView = function(p) return p.meta.class end }\n" + kt)
f = R.eval("K.text")
check(f("t", None, None, 300) == "font-scale-body, mpfw-300" and f("t", "font-scale-annotation", "warning", 300) == "font-scale-annotation, warning, mpfw-300",
      "  a text of the body or a note, in a state's colour too", f("t", None, None, 300))
check(f("t", "font-scale-title-4", None, 300) == "font-scale-title-4" and f("t", "font-scale-headline", None, 300) == "font-scale-headline"
      and f("t") == "font-scale-body", "  a heading stays on its line, a text without a width too")
check(menu.count("text(FEAT.text(e.opt.desc, T), \"font-scale-body\", ") == 2 and "K.muted(F.text(e.opt.desc, T), W)" in ui,
      "the descriptions of the options are given a width, in the lobby and in the Hub")

print(f"\n{len(fails)} failure(s)" if fails else "\nall passed")
sys.exit(1 if fails else 0)
