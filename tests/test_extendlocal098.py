"""The industry window's expansion preview (makeCreateIndustryExtendProposalCmd) is answered by the player's own game (0.9.8,
mpfever_ui.script.lua's api.cmd.sendCommand hook). Sent to every game as an action, its answer came back as plain data without the
proposal's native parts and the window's callback failed (reports #492 #506 #509 #510 #514 #518 #523 #535 #539).

Run: python tests/test_extendlocal098.py
"""
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
UI = open(os.path.join(HERE, "..", "mod", "mpfever_1", "content", "mpfever_ui.script.lua"), encoding="utf-8").read().replace("\r\n", "\n")
COMMON = open(os.path.join(HERE, "..", "mod", "mpfever_1", "content", "mpfever_common.lua"), encoding="utf-8").read().replace("\r\n", "\n")
fails = []


def check(cond, what):
    print(("ok    " if cond else "FAIL  ") + what)
    if not cond:
        fails.append(what)


hook = UI.find("api.cmd.sendCommand = function(cmd, cb, progress)")
check(hook > 0, "the sendCommand hook is there")
branch = UI.find('if tag.name == "makeCreateIndustryExtendProposalCmd" and os.getenv("MPFEVER_EXTENDLOCAL") ~= "0" then', hook)
check(branch > hook, "the expansion preview has a branch of its own in the hook")
body = UI[branch:UI.find("\n\t\tend\n", branch)]
check("return O.sendCommand(cmd, cb, progress)" in body, "  it goes to this game's engine with its own callback")
act = UI.find('sendLine("act_req"', hook)
auto = UI.find("if U.modAutoOn then", hook)
check(0 < branch < act and branch < auto, "  before a mod's automatic commands are looked at and before an action is sent to the other games")
check("makeCreateIndustryExtendProposalCmd" in COMMON[COMMON.find("NO_PROPOSAL_PREFIXES"):COMMON.find("function C.makesProposal")],
      "the command is still not taken for a build (C.makesProposal)")

if fails:
    print("\n%d failure(s)" % len(fails))
    sys.exit(1)
print("\nall passed")
