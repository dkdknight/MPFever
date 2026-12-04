"""A join password kept per server (0.9.8, after SwiftFever): the multiplayer page reads a typed address the way MPFever.exe's
JoinPasswords.Key does (the same cases are checked by MPFever.exe --selftest), says when a password is kept for it, can forget
it, and joins a server of the public list at once when its password is kept.

Needs lupa (pip install lupa). Run: python tests/test_joinpw098.py
"""
import os
import sys

try:
    import lupa.lua52 as lua52
except ImportError:
    print("lupa is not installed (pip install lupa): test skipped")
    sys.exit(0)

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(HERE, "..")
MENU = open(os.path.join(ROOT, "mod", "mpfever_1", "content", "mpfever_menu.lua"), encoding="utf-8").read().replace("\r\n", "\n")
FORM = open(os.path.join(ROOT, "launcher", "MainForm.cs"), encoding="utf-8-sig").read().replace("\r\n", "\n")
KEEP = open(os.path.join(ROOT, "launcher", "JoinPasswords.cs"), encoding="utf-8-sig").read().replace("\r\n", "\n")
fails = []


def check(cond, what):
    print(("ok    " if cond else "FAIL  ") + what)
    if not cond:
        fails.append(what)


L = lua52.LuaRuntime(unpack_returned_tuples=True)
i, j = MENU.index("local function pwKey"), MENU.index("local function readState")
pwKey, pwSaved = L.execute(MENU[i:j] + "\nreturn pwKey, pwSaved")
for spec, exp in [("1.2.3.4", "1.2.3.4:28090"), ("Example.com:28091", "example.com:28091"), ("[2a02::1]:28092", "[2a02::1]:28092"),
                  ("2a02::1", "[2a02::1]:28090"), ("a.b:1 , c.d", "a.b:1"), ("", None)]:
    check(pwKey(spec, 28090) == exp, "the page's key of %r is %r (as JoinPasswords.Key)" % (spec, exp))
st = L.eval('{ pwsaved = "1.2.3.4:28090 [2a02::1]:28092", joinport = "28090" }')
check(pwSaved(st, "1.2.3.4") and pwSaved(st, "[2a02::1]:28092") and not pwSaved(st, "1.2.3.4:28091") and not pwSaved(st, ""),
      "a kept password is found for its address only")

check('string.IsNullOrEmpty(option) ? JoinPasswords.Get(host, port) : option' in FORM, "the field left empty: the kept password is used")
check('JoinPasswords.Remember(host, port, password)' in FORM and FORM.index('JoinPasswords.Remember(host, port, password)') > FORM.index('if (hv != Version && Environment.GetEnvironmentVariable("MPFEVER_ANYVERSION") != "1")'),
      "kept once the host let the player in (its welcome, after the version check)")
check('== "password")' in FORM and 'JoinPasswords.Forget(host, port)' in FORM, "a password refused is forgotten")
check('var kept = JoinPasswords.Get(host, port); if (!string.IsNullOrEmpty(kept) && kept == password) JoinPasswords.Forget(host, port);' in FORM,
      "  but only when the password refused is the kept one (a typo over a kept password leaves it)")
check('if (cmd == "forgetpw")' in FORM and 'request("forgetpw", addr:old(), playerName())' in MENU, "the page's « Forget » reaches MPFever.exe")
check('ms["pwsaved"] = JoinPasswords.SavedKeys()' in FORM, "the page is told which addresses have one")
check('SecretStore.Protect(password)' in KEEP and 'MPFEVER_KEEPJOINPW' in KEEP, "kept protected by Windows; MPFEVER_KEEPJOINPW=0 turns it off")
check('if sPw == "1" and not pwSaved(state:old(), sAddr) then' in MENU, "the public list joins at once a server whose password is kept")

if fails:
    print("\n%d failure(s)" % len(fails))
    sys.exit(1)
print("\nall passed")
