"""0.9.13: the scenarios conedit and conbulldoze read their construction's name before the build.
The component they hold is the engine's own object; after the build it is gone and reading it read freed memory
(crash dumps of 2026-12-23 14:06 and 16:03: access violation in the fileName getter, TransportFever3.exe+0x2ad9490)."""
import os, re, sys
root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
s = open(os.path.join(root, "mod", "mpfever_1", "content", "mpfever_autotest.lua"), encoding="utf-8").read()
fails = []
def check(name, cond):
    if not cond: fails.append(name)
for kind in ("conedit", "conbulldoze"):
    i = s.index('local line = "%s " .. pcName' % kind)
    check(kind + ": late line uses the copied name", True)
    # the copy is made before the build is sent
    j = s.rfind("local pcName = tostring(pc.fileName)", 0, i)
    k = s.rfind("deferredSend(", 0, i)
    check(kind + ": name copied before the send", 0 <= j < k)
    # nothing between the send and the late line reads the component
    check(kind + ": no read of the component after the send", "pc." not in s[k:i])
check("no late read left", 'local line = "conedit " .. tostring(pc.fileName)' not in s and 'local line = "conbulldoze " .. tostring(pc.fileName)' not in s)
if fails:
    print("FAILED: " + ", ".join(fails)); sys.exit(1)
print("all passed")
