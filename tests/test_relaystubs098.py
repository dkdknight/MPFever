"""(0.9.8) The relay builds from the launcher's shared sources (relay/MPFeverRelay.csproj: Core.cs, RemoteRelay.cs,
CheckpointWire.cs) with relay/Stubs.cs standing in for the Windows-only classes. 0.9.8's first CI run failed on every relay
build: Core.cs called Mods.NoteLaunch (#557), which Stubs.cs did not have. Every member of Mods, Options and MainForm the
shared files use must be in Stubs.cs."""
import os, re, sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
fails = 0
def check(ok, what):
    global fails
    print(("ok   " if ok else "FAIL ") + what)
    if not ok: fails += 1

proj = open(os.path.join(ROOT, "relay", "MPFeverRelay.csproj"), encoding="utf-8").read()
shared = re.findall(r'<Compile Include="\.\.\\launcher\\([^"]+)"', proj)
check(len(shared) >= 1, "the relay's shared launcher files: " + ", ".join(shared))
stubs = open(os.path.join(ROOT, "relay", "Stubs.cs"), encoding="utf-8").read()

def stub_members(cls):
    m = re.search(r'static class ' + cls + r'\s*\{(.*?)\n    \}', stubs, re.S)
    if not m: return None
    return set(re.findall(r'\b(?:public|internal)\s+(?:static\s+)?(?:readonly\s+)?(?:const\s+)?[\w<>\[\],\s]+?\s(\w+)\s*(?:\(|=|\{|;)', m.group(1)))

for cls in ("Mods", "Options"):
    have = stub_members(cls)
    if have is None: continue
    used = set()
    for f in shared:
        src = open(os.path.join(ROOT, "launcher", f), encoding="utf-8").read()
        used |= set(re.findall(r'\b' + cls + r'\.(\w+)', src))
    missing = sorted(u for u in used if u not in have)
    check(not missing, cls + ": every member the shared files use is stubbed" + (" (missing: " + ", ".join(missing) + ")" if missing else ""))

check("NoteLaunch" in (stub_members("Mods") or set()), "Mods.NoteLaunch stubbed (#557, the 0.9.8 CI failure)")
print("all passed" if not fails else str(fails) + " failure(s)")
sys.exit(1 if fails else 0)
