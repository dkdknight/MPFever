"""GOG's and Epic's build 40464 (0.9.20, found on #723): the native module's places for the copies of the game GOG and Epic sell.

The game's update of 2026-12-17 (build 40464) is made with another compiler, and the module's places in it are fixed addresses, read
in Steam's executable (link stamp 6b226566). GOG's executable of the same build (stamp 6b226695) is compiled from the same code 5
minutes later: the same functions, most of them at another address. To the module it was an unknown build: every hook off, and the main
menu without its Multiplayer card, for every player of GOG's copy.

The module is not edited for it: this makes a second copy of mpfever_native.cpp, its "twin", in which every place is GOG's, compiled
next to the first into the same winhttp.dll. DllMain of the first hands the whole module over to the twin when the game's stamp is GOG's.
Epic's executable (stamp 6b22663a) is a third one, compiled between the two: a twin of its own, made the same way from a map of its own.
For a player of Steam's copy nothing changes: not one address, not one byte of the first copy.

    python tools/gog464.py gog|epic <out.cpp>   (native/build.bat) makes the twin from native/<store>464_map.txt; no game file needed.
                                                Stops when a place of the module has no twin in the map: run --make again
    python tools/gog464.py --make <Steam's TransportFever3.exe> <the other store's>      makes its map (needs capstone, numpy)

A map, native/gog464_map.txt or epic464_map.txt: "P <steam> <the other's>" a place; "N <number>" a number that is no place of 40464 (a size, another build's
place); "B <bytes> = <bytes>" the bytes the module expects at a place, where the other's differ (an address is part of the instruction).
"""
import bisect, collections, hashlib, os, re, struct, sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
NATIVE = os.path.join(ROOT, "native")
STEAM_STAMP = "0x6b226566"
# each store: its executable's stamp, the head of its twin's shared names
STORES = {"gog": ("0x6b226695", "Gog464_"), "epic": ("0x6b22663a", "Epic464_")}
STAMPS = {int(STEAM_STAMP, 16)} | {int(x[0], 16) for x in STORES.values()}


def map_of(store):
    return os.path.join(NATIVE, store + "464_map.txt")


LOW, HIGH = 0x10000, 0x7720000
HEX = re.compile(r"\b0x([0-9a-fA-F]{5,8})(u?)\b")
ARRAY = re.compile(r"\{\s*((?:0x[0-9a-fA-F]{1,2}\s*,\s*){4,}0x[0-9a-fA-F]{1,2})\s*,?\s*\}", re.S)
# (a long signature is written as several strings one after the other: one pattern)
SIG = re.compile(r'"(?:(?:[0-9A-F]{2}|\?\?) ){4,}(?:[0-9A-F]{2}|\?\?)? ?"(?:\s*"(?:(?:[0-9A-F]{2}|\?\?) ?)+")*')
# the headers that hold places of 40464, or are needed by nothing else: put into the twin's text
INLINE = ("sites20c_464.h", "sandbox_town.h", "near_alloc.h", "mb_guard2.h", "mb_guard3.h")


def read(p):
    return open(p, encoding="utf-8").read().replace("\r\n", "\n")


def source():
    s = read(os.path.join(NATIVE, "mpfever_native.cpp"))
    for h in INLINE:
        line = '#include "%s"\n' % h
        if s.count(line) != 1:
            sys.exit("gog464: mpfever_native.cpp does not include %s once" % h)
        s = s.replace(line, "// (%s)\n" % h + read(os.path.join(NATIVE, h)).replace("#pragma once\n", ""))
    return s


def no_comments(s):
    """the code without its comments, the same length (// inside a string is kept: none of the module's strings holds one)"""
    return re.sub(r"//[^\n]*", lambda m: " " * len(m.group(0)), s)


def numbers(s):
    return sorted({int(m.group(1), 16) for m in HEX.finditer(no_comments(s))} - STAMPS)


def patterns(s):
    """the byte arrays and signatures of the code: {normal text: bytes, None for any}"""
    c, out = no_comments(s), {}
    for m in ARRAY.finditer(c):
        b = tuple(int(x, 16) for x in re.findall(r"0x([0-9a-fA-F]{1,2})", m.group(1)))
        out[text_of(b)] = b
    for m in SIG.finditer(c):
        b = tuple(None if x == "??" else int(x, 16) for x in m.group(0).replace('"', " ").split())
        out[text_of(b)] = b
    return out


def text_of(b):
    return " ".join("??" if x is None else "%02X" % x for x in b)


# ---------------------------------------------------------------- the twin
def load_map(store):
    places, none, by = {}, set(), {}
    for l in read(map_of(store)).splitlines():
        if l.startswith("P "):
            _, a, b = l.split()
            places[int(a, 16)] = int(b, 16)
        elif l.startswith("N "):
            none.add(int(l.split()[1], 16))
        elif l.startswith("B "):
            a, b = l[2:].split(" = ")
            by[a] = b
    return places, none, by


def twin(store, out):
    s = source()
    stamp, prefix = STORES[store]
    places, none, by = load_map(store)
    new = [x for x in numbers(s) if LOW <= x < HIGH and x not in places and x not in none]
    if new:
        sys.exit("gog464: no twin for " + " ".join(hex(x) for x in new) + ": run tools/gog464.py --make (see its text)")
    c = no_comments(s)
    edits = []
    for m in HEX.finditer(c):
        v = int(m.group(1), 16)
        if v == int(STEAM_STAMP, 16):
            edits.append((m.start(), m.end(), stamp + m.group(2)))
        elif v in places and places[v] != v:
            edits.append((m.start(), m.end(), hex(places[v]) + m.group(2)))
    for m in ARRAY.finditer(c):
        t = by.get(text_of(tuple(int(x, 16) for x in re.findall(r"0x([0-9a-fA-F]{1,2})", m.group(1)))))
        if t:
            edits.append((m.start(1), m.end(1), ", ".join("0x" + x for x in t.split())))
    for m in SIG.finditer(c):
        t = by.get(" ".join(m.group(0).replace('"', " ").split()))
        if t:
            edits.append((m.start(), m.end(), '"%s"' % t))
    edits.sort()
    parts, pos = [], 0
    for a, b, t in edits:
        if a < pos:
            sys.exit("gog464: two changes at one place of the text")
        parts += [s[pos:a], t]
        pos = b
    s = "".join(parts) + s[pos:]
    # the names the first copy gives the linker too
    names = set()
    for m in re.finditer(r'^extern "C" (?!__declspec)[^;{\n(]*?\b(\w+)\s*\([^;\n]*?\)\s*(?:\{|\n\{)', s, re.M):
        names.add(m.group(1))
    names -= {"memcpy", "memset", "memcmp"}
    # its types too: the linker keeps one copy of a type's functions, which would work on the first copy's variables
    for t in [s] + [read(os.path.join(NATIVE, h)) for h in re.findall(r'^#include "([^"]+)"', s, re.M) if h != "win.h"]:
        names |= set(re.findall(r"^[ \t]*(?:template\s*<[^>]*>\s*)?(?:struct|class|union)\s+(\w+)\s*(?::[^{;\n]*)?(?:\{|\n\s*\{)", t, re.M))
        # (a function template's copies are shared by the linker too)
        names |= set(re.findall(r"^template\s*<[^>]*>\s*(?:static\s+|extern \"C\"\s+)?[^(;{=]*?\b(\w+)\s*\(", t, re.M))
    head = "// made by tools/gog464.py from mpfever_native.cpp: build 40464 of the store '%s'. Do not edit.\n#define MPF_TWIN 1\n" % store
    head += "".join("#define %s %s%s\n" % (n, prefix, n) for n in sorted(names))
    open(out, "w", encoding="utf-8", newline="\n").write(head + s)
    print("%s464: %%d places, %%d byte patterns, %%d names" % store % (sum(1 for e in edits if e[2].startswith("0x") and "," not in e[2]), len(by), len(names)))


# ---------------------------------------------------------------- the map
class PE:
    def __init__(self, p):
        self.d = d = open(p, "rb").read()
        o = struct.unpack_from("<I", d, 0x3c)[0]
        self.stamp = struct.unpack_from("<I", d, o + 8)[0]
        n, so = struct.unpack_from("<H", d, o + 6)[0], struct.unpack_from("<H", d, o + 20)[0]
        self.sec = {}
        for i in range(n):
            h = d[o + 24 + so + 40 * i:][:40]
            self.sec[h[:8].rstrip(b"\0").decode("latin1")] = struct.unpack_from("<IIII", h, 8)
        vs, va, rs, ro = self.sec[".pdata"]
        self.f = sorted(x for x in (struct.unpack_from("<II", d, ro + 12 * i) for i in range(vs // 12)) if x[0])
        v, self.ta, r, o = self.sec[".text"]
        self.text = d[o:o + r]

    def off(self, r):
        for v, a, rs, ro in self.sec.values():
            if a <= r < a + rs:
                return ro + r - a

    def where(self, r):
        for n, (v, a, rs, ro) in self.sec.items():
            if a <= r < a + max(v, rs):
                return n

    def at(self, r, n):
        o = self.off(r)
        return self.d[o:o + n] if o is not None else b""


def masked(pe):
    """each function: (start, end, hash of its code without the addresses in it)"""
    out = []
    for a, b in pe.f:
        m = pe.text[a - pe.ta:b - pe.ta]
        c, i, n = bytearray(m), 0, len(m)
        while i < n - 4:
            x = m[i]
            if x in (0xE8, 0xE9):
                c[i + 1:i + 5] = b"\0\0\0\0"; i += 5; continue
            if x == 0x0F and i < n - 5 and 0x80 <= m[i + 1] <= 0x8F:
                c[i + 2:i + 6] = b"\0\0\0\0"; i += 6; continue
            if (x & 0xC7) == 0x05 and 0x5e40000 <= a + i + 5 + struct.unpack_from("<i", m, i + 1)[0] < HIGH:
                c[i + 1:i + 5] = b"\0\0\0\0"; i += 5; continue
            i += 1
        out.append((a, b, hashlib.md5(bytes(c)).digest()[:8]))
    return out


def pair(A, B):
    """Steam's function number -> GOG's: runs of 4 functions found once in each, in one order, then what lies between them"""
    from difflib import SequenceMatcher
    K = 4

    def grams(L):
        c = collections.defaultdict(list)
        for i in range(len(L) - K + 1):
            c[tuple(x[2] for x in L[i:i + K])].append(i)
        return c
    ga, gb = grams(A), grams(B)
    P = sorted((v[0], gb[k][0]) for k, v in ga.items() if len(v) == 1 and len(gb.get(k, ())) == 1)
    tails, idx, prev = [], [], [-1] * len(P)
    for i, (x, y) in enumerate(P):
        j = bisect.bisect_left(tails, y)
        if j == len(tails):
            tails.append(y); idx.append(i)
        else:
            tails[j] = y; idx[j] = i
        prev[i] = idx[j - 1] if j else -1
    m, i = {}, idx[-1]
    while i >= 0:
        for k in range(K):
            m[P[i][0] + k] = P[i][1] + k
        i = prev[i]
    px = py = -1
    for x in sorted(m) + [len(A)]:
        y = m.get(x, len(B))
        a0, b0 = px + 1, py + 1
        if x > a0 or y > b0:
            if x - a0 == y - b0:
                for k in range(x - a0):
                    m[a0 + k] = b0 + k
            else:
                sm = SequenceMatcher(None, [q[2] for q in A[a0:x]], [q[2] for q in B[b0:y]], autojunk=False)
                for i, j, n in sm.get_matching_blocks():
                    for k in range(n):
                        m[a0 + i + k] = b0 + j + k
        px, py = x, y
    return m


def make(steam, other_exe):
    import capstone, numpy as np
    S, G = PE(steam), PE(other_exe)
    store = next((n for n, x in STORES.items() if int(x[0], 16) == G.stamp), None)
    if S.stamp != int(STEAM_STAMP, 16) or not store:
        sys.exit("gog464: not the two executables of 40464 (%x, %x)" % (S.stamp, G.stamp))
    A, B = masked(S), masked(G)
    fm = pair(A, B)
    print("functions: %d and %d, %d paired" % (len(A), len(B), len(fm)))
    st = [x[0] for x in A]
    md = capstone.Cs(capstone.CS_ARCH_X86, capstone.CS_MODE_64)
    cache = {}

    def lines(pe, f):
        """a function's instructions: (address, size, text without addresses, the rip-relative target or None)"""
        out = []
        for i in md.disasm(pe.at(f[0], f[1] - f[0]), f[0]):
            t, tgt = i.op_str, None
            r = re.search(r"\[rip ([+-]) (0x[0-9a-f]+|\d+)\]", t)
            if r:
                tgt = i.address + i.size + (1 if r.group(1) == "+" else -1) * int(r.group(2), 0)
                t = t.replace(r.group(0), "[rip]")
            elif i.mnemonic[0] == "j" or i.mnemonic == "call":
                if t.startswith("0x"):
                    tgt = int(t, 16)
                    t = "+%x" % (tgt - f[0]) if f[0] <= tgt < f[1] else "far"
            out.append((i.address, i.size, i.mnemonic + " " + t, tgt))
        return out

    def body(k):
        if k not in cache:
            cache[k] = (lines(S, A[k]), lines(G, B[fm[k]]))
        return cache[k]

    def code(r):
        """(GOG's place, how sure) of a place in the code"""
        k = bisect.bisect_right(st, r) - 1
        if k < 0 or not A[k][0] <= r < A[k][1]:
            # a function too small to have unwind data: between two paired functions, the same distance apart, the same bytes around it
            if k >= 0 and k in fm and fm.get(k + 1) == fm[k] + 1:
                i, j = A[k], B[fm[k]]
                lo, hi = i[1], A[k + 1][0]
                if hi - lo == B[fm[k] + 1][0] - j[1]:
                    x, y = list(md.disasm(S.at(r, 24), r)), list(md.disasm(G.at(r + j[1] - i[1], 24), r + j[1] - i[1]))
                    t = lambda q: [(z.size, re.sub(r"0x[0-9a-f]{4,}", "", z.mnemonic + z.op_str)) for z in q][:-1]
                    if len(x) > 2 and t(x) == t(y):
                        return r + j[1] - i[1], "between two functions"
            return None, "in no function"
        if k not in fm:
            return None, "its function has no twin"
        a, b = body(k)
        d = B[fm[k]][0] - A[k][0]
        if len(a) == len(b) and all(x[1] == y[1] and x[2] == y[2] for x, y in zip(a, b)):
            return r + d, "same"
        # the same instructions around the place (the function differs elsewhere)
        from difflib import SequenceMatcher
        sm = SequenceMatcher(None, [x[2] for x in a], [x[2] for x in b], autojunk=False)
        for i, j, n in sm.get_matching_blocks():
            if n >= 6 and a[i][0] <= r < a[i + n - 1][0] + a[i + n - 1][1]:
                q = bisect.bisect_right([x[0] for x in a], r) - 1
                return b[j + q - i][0] + r - a[q][0], "same around it"
        return None, "other code around it"

    t4 = np.lib.stride_tricks.sliding_window_view(np.frombuffer(S.text, dtype=np.uint8), 4)
    disp = np.ascontiguousarray(t4).view("<i4")[:, 0].astype(np.int64) + np.arange(len(t4), dtype=np.int64) + S.ta + 4

    def data(r):
        """a place in the data: from the instructions that name it, whose twins name GOG's"""
        votes = collections.Counter()
        for p in np.nonzero(disp == r)[0][:40]:
            k = bisect.bisect_right(st, int(p) + S.ta) - 1
            if k < 0 or k not in fm:
                continue
            a, b = body(k)
            if len(a) != len(b):
                continue
            for x, y in zip(a, b):
                if x[3] == r and x[2] == y[2] and y[3]:
                    votes[y[3]] += 1
        if len(votes) == 1:
            return next(iter(votes)), "named by %d" % sum(votes.values())
        return None, "named by none" if not votes else "named twice"

    s = source()
    other = {int(x, 16) for h in ("sites_gen.h", "sites20c.h") for x in re.findall(r"0x([0-9a-fA-F]+)", read(os.path.join(NATIVE, h)))}
    out, places, hows = [], {}, collections.Counter()
    marks = no_comments(s)
    for v in numbers(s):
        if not LOW <= v < HIGH:
            continue
        w = S.where(v)
        g, how = code(v) if w == ".text" else data(v) if w in (".rdata", ".data") else (None, "outside")
        hows[how] += 1
        if g is None or v & (v - 1) == 0:
            out.append("N %x" % v)
            line = marks[marks.rfind("\n", 0, marks.find(hex(v)[2:])) + 1:][:150].split("\n")[0].strip()
            print("  no place: %-9x %-26s %s" % (v, how, line[:110]))
        else:
            places[v] = g
            out.append("P %x %x" % (v, g))
    print(dict(hows))
    nb = 0
    for t, b in sorted(patterns(s).items()):
        twins = set()
        for v, g in places.items():
            for k in range(0, 65):
                a = S.at(v + k, len(b))
                if len(a) == len(b) and all(x is None or x == y for x, y in zip(b, a)):
                    c = G.at(g + k, len(b))
                    twins.add(text_of(tuple(None if x is None else y for x, y in zip(b, c))))
        if twins == {t} or not twins:
            continue
        if len(twins) > 1:
            print("  bytes of several places, kept: " + t[:90])
            continue
        nb += 1
        out.append("B %s = %s" % (t, twins.pop()))
    open(map_of(store), "w", encoding="utf-8", newline="\n").write("# made by tools/gog464.py --make: the places of build 40464 of the store '%s' (stamp %x), see that file\n" % (store, G.stamp) + "\n".join(out) + "\n")
    print("%d places (%d moved), %d byte patterns that differ: %s" % (len(places), sum(1 for a, b in places.items() if a != b), nb, map_of(store)))


if __name__ == "__main__":
    if len(sys.argv) == 4 and sys.argv[1] == "--make":
        make(sys.argv[2], sys.argv[3])
    elif len(sys.argv) == 3 and sys.argv[1] in STORES:
        twin(sys.argv[1], sys.argv[2])
    else:
        sys.exit(__doc__)
