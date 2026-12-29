"""The ground sum of a terrain stroke says when it is not that stroke's (0.9.14, D4), without a game.

After a terrain stroke each game logs the sum of the ground under it: "terrain edit <uid>: ground here now sum ..." where the
stroke was made (read 60 frames after it was shipped), "TERRAIN REPLAY <uid>: ground now sum ..." on the others (30 frames
after its replay). In a drag the next strokes are in the ground by then, not the same number of them on each game: two sums
that differ, or that are alike, proved nothing. Reading the sum at the stroke's own step could not be proven without a game;
so each game counts the strokes it shipped or replayed, and the line says how many came before the read. Two games' sums of a
stroke are to be compared only when both lines say none.
Checked here, with the mod's real G.terrainSum and G.terrainSumNote (extracted from the bridge and run by lupa) on two
grounds that stand for two games:
  - a single stroke: both games say "no other terrain stroke" and give the same sum;
  - a drag of three strokes: the game that made them reads the first one's sum with two later strokes in the ground, the
    other game with one: the sums differ although the grounds end alike, and each line says so with its count;
  - the last stroke of the drag: none after it, the sums are alike and said comparable;
  - a refused replay is not counted; the two places count and read through the note; the sum's own text is unchanged.
Run: python tests/test_terrainsum0914.py
"""
import os
import re
import sys

try:
    from lupa import lua52 as lupa
except ImportError:
    import lupa

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(HERE, "..")
failures = []


def check(what, cond):
    print(("  ok    " if cond else "  FAIL  ") + what)
    if not cond:
        failures.append(what)


with open(os.path.join(ROOT, "mod", "mpfever_1", "content", "mpfever_bridge.script.lua"), encoding="utf-8-sig") as f:
    bridge = f.read().replace("\r\n", "\n")


def fn(name):
    m = re.search(r"^G\." + name + r" = function\(.*?^end\n", bridge, re.S | re.M)
    check("G." + name + " is there", m is not None)
    return m.group(0) if m else ""


src = fn("terrainSum") + "G.terrainStrokes = 0\n" + fn("terrainSumNote")
check("the count starts at 0 in the bridge", "\nG.terrainStrokes = 0\n" in bridge)
if failures:
    sys.exit(1)

PRE = r"""
G = {}
GROUND = {}
api = { type = { Vec2f = { new = function(x, y) return { x = x, y = y } end } },
	engine = { terrain = { getBaseHeightAt = function(p) return GROUND[math.floor(p.x / 4) .. "," .. math.floor(p.y / 4)] or 100 end } } }
-- a stroke: the cells of a patch raised
function STROKE(d, by)
	for i = 0, d.w - 1 do for j = 0, d.h - 1 do
		local k = (d.x0 + i) .. "," .. (d.y0 + j)
		GROUND[k] = (GROUND[k] or 100) + by
	end end
end
"""


def game():
    lua = lupa.LuaRuntime(unpack_returned_tuples=True)
    lua.execute(PRE + src)
    return lua


def made(lua, d, by):
    """The game where the stroke is made: the engine applies it, the mod ships it and counts it; the read comes later."""
    lua.execute("STROKE({x0=%d,y0=%d,w=%d,h=%d}, %s) G.terrainStrokes = G.terrainStrokes + 1" % (d + (by,)))
    return lua.eval("G.terrainStrokes")


def replayed(lua, d, by, success=True):
    if success:
        lua.execute("STROKE({x0=%d,y0=%d,w=%d,h=%d}, %s) G.terrainStrokes = G.terrainStrokes + 1" % (d + (by,)))
    return lua.eval("G.terrainStrokes")


def note(lua, d, n0):
    return lua.eval("G.terrainSumNote({x0=%d,y0=%d,w=%d,h=%d}, %d)" % (d + (n0,)))


NONE = " (no other terrain stroke shipped or replayed here before this read)"
A, B = game(), game()
p1, p2, p3 = (10, 10, 4, 4), (12, 10, 4, 4), (14, 10, 4, 4)

# --- a single stroke: comparable, alike
a0 = made(A, p1, 2)
b0 = replayed(B, p1, 2)
la, lb = note(A, p1, a0), note(B, p1, b0)
check("a single stroke: both games say none came in between, and the sums are alike (%s)" % la,
      la == lb == "1632.000 over 16 points" + NONE)

# --- a drag: three strokes; where they are made the first one's read comes after the three, on the other game after two
a1 = made(A, p1, 1); a2 = made(A, p2, 1); a3 = made(A, p3, 1)
b1 = replayed(B, p1, 1); b2 = replayed(B, p2, 1)
la, lb = note(A, p1, a1), note(B, p1, b1)       # B reads stroke 1's sum before it replayed stroke 3
b3 = replayed(B, p3, 1)
check("a drag: the first stroke's sum is read with later strokes in the ground, and each line says how many (%s | %s)" % (la, lb),
      la == "1656.000 over 16 points (NOT this stroke's ground alone: 2 later terrain stroke(s) shipped or replayed here before this read, not to be compared)"
      and lb == "1656.000 over 16 points (NOT this stroke's ground alone: 1 later terrain stroke(s) shipped or replayed here before this read, not to be compared)")
la2, lb2 = note(A, p2, a2), note(B, p2, b2 )
check("  the second stroke: one later stroke on each game, said", "1 later terrain stroke(s)" in la2 and "2 later" not in la2 and "1 later terrain stroke(s)" in lb2)
la3, lb3 = note(A, p3, a3), note(B, p3, b3)
check("  the last stroke of the drag: none after it, the sums are alike and said comparable (%s)" % la3, la3 == lb3 and la3.endswith(NONE))
# a read that came before the next stroke differs from one that came after it: the case the old line could not tell
C = game()
c1 = replayed(C, p1, 1)
early = note(C, p1, c1)
replayed(C, p2, 1)
late = note(C, p1, c1)
check("  the same stroke read before and after the next one: two sums, and the second says it is not the stroke's (%s | %s)" % (early.split(" (")[0], late.split(" (")[0]),
      early.split(" (")[0] != late.split(" (")[0] and early.endswith(NONE) and "NOT this stroke's ground alone: 1 later" in late)

# --- a refused replay changes no ground and is not counted
before = B.eval("G.terrainStrokes")
check("a refused replay is not counted", replayed(B, p1, 5, success=False) == before)
check("the sum's own text is unchanged (the autotest's lines read it)", A.eval("G.terrainSum(10, 10, 4, 4)") == "1656.000 over 16 points"
      and "G.terrainSum(" in open(os.path.join(ROOT, "mod", "mpfever_1", "content", "mpfever_autotest.lua"), encoding="utf-8-sig").read())

# --- the two places
rep = bridge[bridge.index('log("TERRAIN REPLAY " .. tostring(a.uid) .. (success and " applied" or " REFUSED")'):][:1200]
check("the replay: counted when applied, read through the note",
      rep.index("if success then G.terrainStrokes = G.terrainStrokes + 1 end") < rep.index("local n0 = G.terrainStrokes")
      < rep.index('log("TERRAIN REPLAY " .. tostring(a.uid) .. ": ground now sum " .. G.terrainSumNote(t, n0))'))
ship = bridge[bridge.index('toSim("terrain_note", { v = tonumber(b.fnv:sub(-8), 16) or 0, at = o.at })'):][:900]
check("the stroke made here: counted when shipped, read through the note",
      ship.index("G.terrainStrokes = G.terrainStrokes + 1") < ship.index("local n0 = G.terrainStrokes")
      < ship.index('log("terrain edit " .. a.uid .. ": ground here now sum " .. G.terrainSumNote(d, n0))'))
check("no sum is logged without its note any more", "ground now sum \" .. tostring(G.terrainSum(" not in bridge and "ground here now sum \" .. tostring(G.terrainSum(" not in bridge)

print("terrain sum: " + ("all passed" if not failures else "%d FAILED" % len(failures)))
sys.exit(1 if failures else 0)
