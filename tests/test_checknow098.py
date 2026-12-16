"""« Check now » (0.9.8, after Dan1el-19's SwiftFever): the host's Hub asks MPFever.exe to compare the games at once.

Run: python tests/test_checknow098.py
"""
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(HERE, "..")
UI = open(os.path.join(ROOT, "mod", "mpfever_1", "content", "mpfever_ui.script.lua"), encoding="utf-8").read().replace("\r\n", "\n")
FORM = open(os.path.join(ROOT, "launcher", "MainForm.cs"), encoding="utf-8-sig").read().replace("\r\n", "\n")
fails = []


def check(cond, what):
    print(("ok    " if cond else "FAIL  ") + what)
    if not cond:
        fails.append(what)


check('U.menuRequest("checknow")' in UI, "the Hub's button asks MPFever.exe (menu_req.txt)")
i = FORM.find('else if (cmd == "checknow")')
check(i > 0, "MPFever.exe takes the request")
body = FORM[i:FORM.find('else if (cmd == "resync")', i)]
check("hostGame != null && started && !resyncing && !detRunning" in body and "checkNowAsked = true" in body,
      "  only the host's, while a session runs and nothing reloads")
loop = FORM[FORM.find("void HostLoop(int gen)"):]
loop = loop[:loop.find("\n        }\n")]
check("bool askedNow = checkNowAsked;" in loop and "(askedNow || Now - lastHash >" in loop and "checkNowAsked = false;" in loop,
      "the host's loop asks for a check at its next turn, then forgets the request")

if fails:
    print("\n%d failure(s)" % len(fails))
    sys.exit(1)
print("\nall passed")
