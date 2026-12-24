"""0.9.13: the scenarios' dead-end list keeps Lua values, not the engine's BASE_EDGE component.
A two-PC townburst of 2026-12-24 closed the client's game (access violation in the roadTemplate getter,
TransportFever3.exe+0x29673f0 -> 0x543a082): makers.r read info.c.roadTemplate about 500 frames and 6 builds after
deadEnds() had stored the component. Same for the roadtypes scenario's line written in the build's callback."""
import os, re, sys
root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
def rd(n): return open(os.path.join(root, "mod", "mpfever_1", "content", n), encoding="utf-8").read()
b, a = rd("mpfever_bridge.script.lua"), rd("mpfever_autotest.lua")
fails = []
def check(name, cond):
    if not cond: fails.append(name)
i = b.index("local function deadEnds()")
body = b[i:b.index("local function nodePosition", i)]
check("deadEnds: no component stored", "c = c }" not in body)
check("deadEnds: three fields copied", "c = { roadTemplate = c.roadTemplate, roadStyle = c.roadStyle, roadType = c.roadType }" in body)
# every reader of a dead end's kept table uses only the copied fields
for src in (a, b):
    for m in re.finditer(r"\binfo2?\.c\.(\w+)", src):
        check("reader uses a copied field: " + m.group(1), m.group(1) in ("roadTemplate", "roadStyle", "roadType"))
check("roadtypes: template copied before the send", a.index("local pickTpl = tostring(pick.c.roadTemplate)") < a.index('" on " .. pickTpl:match'))
check("roadtypes: no late read", '" on " .. tostring(pick.c.roadTemplate)' not in a)
if fails:
    print("FAILED: " + ", ".join(fails)); sys.exit(1)
print("all passed")
