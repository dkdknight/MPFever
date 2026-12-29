"""Offline test: the long texts of MPFever's window and of its main menu page go on to a second line (0.9.14, #684;
mpfever_wrap.css.lua, wrapClass in mpfever_menu.lua, K.wrap in mpfever_ui.script.lua, switch MPFEVER_TEXTWRAP).

#684 (2026-12): the descriptions of the game options stayed on one line, cut at the edge of their card, in the lobby and in the
Hub: the game no longer wraps a text by the "width" given to it. It does by the style "textAutoWrap", which only a style sheet
file can give. The mod has one, with a class per width ("mpfw-<width>", by 10), and every text that is given a width asks for
its class.
  - the style sheet gives a rule for each width from 40 to 1700 by 10, that wraps, with the width as the largest one;
  - wrapClass and K.wrap: the same class for the same width, always one that the style sheet has, never wider than asked;
  - no width, a width too small, MPFEVER_TEXTWRAP=0: no class (as before);
  - the four text makers use it, and the descriptions of the options are given a width.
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


wm = cut(menu, "\tlocal function wrapClass(width)\n", "\n\tend\n")
wu = cut(ui, '\tK.wrapOff = os.getenv("MPFEVER_TEXTWRAP") == "0"\n', "\n\tend\n")


def runtime(off):
    R = lupa.LuaRuntime(unpack_returned_tuples=True)
    R.execute("os = { getenv = function(k) if k == 'MPFEVER_TEXTWRAP' then return %s end end }" % ("'0'" if off else "nil"))
    R.execute(wm + "\nMENU = wrapClass\nlocal K = {}\n" + wu + "\nUI = K.wrap")
    return R.eval("MENU"), R.eval("UI")


print("the class of a width")
m, u = runtime(False)
widths = [40, 41, 49.9, 100, 290, 299, 300, 785.5, 1614, 1700, 1701, 4000]
got = [(w, m(w), u(w)) for w in widths]
check(all(a == b for _, a, b in got), "the menu and the window give the same class", got)
check(all(a.startswith(", mpfw-") and ("TextView!" + a[2:]) in rules for _, a, _ in got), "always one of the style sheet's", got)
check(all(int(a.rsplit("-", 1)[1]) <= w and (w > 1700 or w - int(a.rsplit("-", 1)[1]) < 10) for w, a, _ in got), "never wider than asked, less than 10 under", got)
check(all(f(w) == "" for f in (m, u) for w in (None, 0, 39, "300")), "no width, too small, not a number: no class")
m, u = runtime(True)
check(m(300) == "" and u(300) == "", "MPFEVER_TEXTWRAP=0: no class")

print("the texts that use it")
check('class = (class or "font-scale-body") .. wrapClass(width) }, text = s, width =' in menu, "the menu's text")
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
