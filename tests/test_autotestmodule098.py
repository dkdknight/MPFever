"""The boundary between the bridge and mpfever_autotest.lua (0.9.8).

The scenarios and probes moved out of mpfever_bridge.script.lua are loaded by G.loadAutotest with the bridge's locals they use, handed over
by name. A scenario that uses a bridge local missing from that list gets nil and only fails in a game. Checked here, without a game:
  - every E.<name> the module reads is in the table the bridge hands over, and every name handed over is a local the bridge has;
  - every name the module uses without declaring it is a Lua standard name, a game global, or a global the bridge makes;
  - G.AUTOTEST_KINDS (the message kinds that load the module, and no others: a player's game never parses it) is the module's H.<kind>
    handlers, no more, no less.
Run: python tests/test_autotestmodule098.py
"""
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
CONTENT = os.path.join(HERE, "..", "mod", "mpfever_1", "content")


def read(name):
    with open(os.path.join(CONTENT, name), encoding="utf-8") as f:
        return f.read().replace("\r\n", "\n")


bridge = read("mpfever_bridge.script.lua")
auto = read("mpfever_autotest.lua")
failures = []


def check(what, cond, extra=""):
    print(("  ok    " if cond else "  FAIL  ") + what + ("" if cond or not extra else "  [" + extra + "]"))
    if not cond:
        failures.append(what)


COMMENT, LONG = re.compile(r"--\[(=*)\["), re.compile(r"\[(=*)\[")


def strip(src):
    """The source without comments and strings (long or short), line structure kept."""
    out, i, n = [], 0, len(src)
    while i < n:
        c = src[i]
        if src.startswith("--", i):
            m = COMMENT.match(src, i)   # (from i, without a copy of the rest of the file for each character: 280 s before)
            if m:
                end = src.find("]" + m.group(1) + "]", m.end())
                end = n if end < 0 else end + len(m.group(1)) + 2
                out.append("\n" * src.count("\n", i, end))
                i = end
            else:
                j = src.find("\n", i)
                i = n if j < 0 else j
            continue
        if c in "\"'":
            j = i + 1
            while j < n and src[j] != c:
                j += 2 if src[j] == "\\" else 1
            out.append('""')
            i = j + 1
            continue
        m = LONG.match(src, i) if c == "[" else None
        if m:
            end = src.find("]" + m.group(1) + "]", m.end())
            end = n if end < 0 else end + len(m.group(1)) + 2
            out.append('""' + "\n" * src.count("\n", i, end))
            i = end
            continue
        out.append(c)
        i += 1
    return "".join(out)


KEYWORDS = set("and break do else elseif end false for function goto if in local nil not or repeat return then true until while".split())
STANDARD = set("""_G _VERSION assert collectgarbage dofile error getmetatable ipairs load loadstring next pairs pcall print rawequal rawget rawset
require select setmetatable tonumber tostring type unpack xpcall math string table os io debug coroutine bit32 package utf8 jit""".split())
GAME = set("api app game gcs gui ug_require".split())

# ---- what the bridge hands over
call = re.search(r"pcall\(f, \{ (.*?) \}\)", bridge, re.S)
check("the bridge's call of the module found", call is not None)
handed = set(re.findall(r"(\w+) = \1\b", call.group(1))) if call else set()
head = auto[auto.index("local function scenarios(E)"):]
head = head[:head.index("\n\n")]   # (the locals taken from E; further down E is the economy, a local of its own)
read_from_e = set(re.findall(r"\bE\.(\w+)", head))
check("every E.<name> the module reads is handed over", read_from_e <= handed, ", ".join(sorted(read_from_e - handed)))
check("every name handed over is read by the module", handed <= read_from_e, ", ".join(sorted(handed - read_from_e)))
bridge_code = strip(bridge)
missing = []
for name in sorted(handed):
    if not re.search(r"(?m)^\s*local\s+(?:function\s+%s\b|(?:\w+\s*,\s*)*%s\b)" % (name, name), bridge_code) and not re.search(r"(?m)^(?:function\s+|)%s\b" % name, bridge_code):
        missing.append(name)
check("every name handed over is a local or a global of the bridge", not missing, ", ".join(missing))

# ---- the names the module uses without declaring them
code = strip(auto)
declared = set()
for m in re.finditer(r"\blocal\s+function\s+([A-Za-z_]\w*)", code):
    declared.add(m.group(1))
for m in re.finditer(r"\blocal\s+([A-Za-z_]\w*(?:\s*,\s*[A-Za-z_]\w*)*)", code):
    declared.update(re.findall(r"[A-Za-z_]\w*", m.group(1)))
for m in re.finditer(r"\bfunction\s*[\w.:]*\s*\(([^)]*)\)", code):
    declared.update(x for x in re.findall(r"[A-Za-z_]\w*", m.group(1)))
for m in re.finditer(r"\bfor\s+([A-Za-z_]\w*(?:\s*,\s*[A-Za-z_]\w*)*)\s+(?:in\b|=)", code):
    declared.update(re.findall(r"[A-Za-z_]\w*", m.group(1)))
bridge_globals = set(re.findall(r"(?m)^function\s+([A-Za-z_]\w*)\s*\(", bridge_code)) | set(re.findall(r"(?m)^([A-Za-z_]\w*)\s*=[^=]", bridge_code))
used = set()
for m in re.finditer(r"(?<![\w.:])([A-Za-z_]\w*)\b(?!\s*=[^=])", code):
    name = m.group(1)
    before = code[max(0, m.start() - 2):m.start()]
    if before == ".." or code[m.start() - 1:m.start()] != ".":
        used.add(name)
free = sorted(n for n in used if n not in KEYWORDS and n not in declared and n not in STANDARD and n not in GAME and n not in bridge_globals)
check("every name the module uses is declared in it, standard, a game global or a global of the bridge", not free, ", ".join(free))

# ---- the kinds that load the module
kinds_lit = re.search(r"G\.AUTOTEST_KINDS = \{\}\nfor n in \((.*?)\):gmatch", bridge, re.S)
check("G.AUTOTEST_KINDS found", kinds_lit is not None)
listed = set(re.findall(r"[A-Za-z0-9_]+", kinds_lit.group(1).replace('" ..', " ").replace('"', " "))) if kinds_lit else set()
handlers = set(re.findall(r"(?m)^\s*H\.([A-Za-z0-9_]+)\s*=", auto))
check("the kinds that load the module are its handlers, no more, no less", listed == handlers,
      "listed only: %s; handler only: %s" % (", ".join(sorted(listed - handlers)), ", ".join(sorted(handlers - listed))))
check("the bridge loads it only for those kinds", "G.loadAutotest and G.AUTOTEST_KINDS[kind] then" in bridge)
check("no handler of the module is also one of the bridge's own", not (handlers & set(re.findall(r"(?m)^\s*H\.([A-Za-z0-9_]+)\s*=", bridge))))

# ---- what the rest of the mod uses from G is not defined only in the module (it is not loaded in a player's game)
import glob
others = {}
for f in glob.glob(os.path.join(CONTENT, "*.lua")):
    if f.endswith("mpfever_autotest.lua"):
        continue
    others[os.path.basename(f)] = strip(open(f, encoding="utf-8").read().replace("\r\n", "\n"))
only_module = set(re.findall(r"(?m)^\s*G\.(\w+)\s*=\s*function", code))
defined_elsewhere = set()
for s in others.values():
    defined_elsewhere |= set(re.findall(r"\bG\.(\w+)\s*=[^=]", s))
leaks = sorted("%s uses G.%s" % (name, n) for name, s in others.items() for n in only_module - defined_elsewhere
               if re.search(r"\bG\.%s\b" % n, s))
check("no function the module alone defines is used by the rest of the mod (G.autoSegEnds: the computer companies' stops)", not leaks, "; ".join(leaks))
check("G.autoSegEnds is the bridge's", "G.autoSegEnds = function(c, rev)" in bridge and "G.autoSegEnds = function" not in auto)

print()
if failures:
    print("FAILED: %d check(s)" % len(failures))
    sys.exit(1)
print("all checks passed")
