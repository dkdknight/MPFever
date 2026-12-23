"""Offline test: a replay removes a build's nodes and segments in its tool's order (0.9.13, issue #658; C.orderAsTool and
C.rebuildNativeWithConstruction in mpfever_common.lua).

#658 (Samu and Holzi, two PCs): in the native rings of check 175, 43 of 265 groups of removals made by builds held the same
entities in another order on the two games; 38 of them at caller 0x45f4bfa (build 40464), the loop of the street part's apply
over the proposal's removed nodes. The builder's game removed them in its tool's order (Holzi#1:9, a station edited by its tool:
"nodes tool {215089,313996,199464,...}"), the replaying game in the order of the engine's own removal proposal ("engine
{199464,203854,205636,...}", ascending ids). Each removal calls the component stores at once (ecs::Engine::RemoveEntity,
0x4ff0bf0), so what the engine keeps by order of removal was no longer alike on the two games.
Now the replay's lists are put in the tool's order; MPFEVER_RMORDER=0: the engine's order, as before.
Needs lupa (pip install lupa). Run: python tests/test_rmorder0913.py
"""
import os, sys

try:
    import lupa.lua52 as lupa
except ImportError:
    print("lupa is not installed (pip install lupa): test skipped")
    sys.exit(0)

HERE = os.path.dirname(os.path.abspath(__file__))
CONTENT = os.path.join(HERE, "..", "mod", "mpfever_1", "content")
fails = []


def check(cond, name, got=""):
    print(("ok   " if cond else "FAIL ") + name + (f" ({got})" if got != "" and not cond else ""))
    if not cond:
        fails.append(name)


br = open(os.path.join(CONTENT, "mpfever_bridge.script.lua"), encoding="utf-8").read().replace("\r\n", "\n")
co = open(os.path.join(CONTENT, "mpfever_common.lua"), encoding="utf-8").read().replace("\r\n", "\n")

# static
rb = co[co.index("function C.rebuildNativeWithConstruction("):]
rb = rb[:rb.index("\nfunction C.", 10)]
check('if os.getenv("MPFEVER_RMORDER") ~= "0" then' in rb, "MPFEVER_RMORDER=0: as before")
check("if not opts.toolNodes then" in rb and "C.orderAsTool(rsp.removedNodes, st.removedNodes)" in rb,
      "the engine's removed nodes take the tool's order (the tool's own nodes have it already)")
check("C.orderAsTool(segs, st.removedSegments)" in rb and "if opts.rmOnly[sg.entity] then segs[#segs + 1] = sg end" in rb,
      "the removed segments too, the tool's only when the engine's removal took more")
check(rb.index("sp.removedNodes = rsp.removedNodes") < rb.index("C.orderAsTool(rsp.removedNodes"), "after the lists of before are written")
check("C.rmOrder = nil" in rb and 'removed in the tool\'s order: " .. C.rmOrder' in br, "the replay says so in its log")

# C.orderAsTool, run on the lists of #658 (Holzi#1:9 as the host replayed it)
a = co.index("function C.orderAsTool(list, tool)")
b = co.index("\nend\n", a) + 5
L = lupa.LuaRuntime(unpack_returned_tuples=True)
L.execute("C = {}\n" + co[a:b])
L.execute('''
function ents(t) local o = {} for i, v in ipairs(t) do o[i] = { entity = v, tag = "engine" } end return o end
function ids(t) if t == nil then return "nil" end local o = {} for i = 1, #t do o[i] = tostring(t[i].entity) end return table.concat(o, ",") end
ENGINE = { 199464, 203854, 205636, 206133, 215089, 218119, 224150, 232800, 309721, 312682, 313007, 313996 }
TOOL = { 215089, 313996, 199464, 206133, 313007, 312682, 203854, 309721, 205636, 232800, 224150, 218119 }
''')
out = L.eval("C.orderAsTool(ents(ENGINE), ents(TOOL))")
check(L.eval("ids")(out) == "215089,313996,199464,206133,313007,312682,203854,309721,205636,232800,224150,218119",
      "#658: the engine's nodes in the tool's order", L.eval("ids")(out))
check(out is not None and out[1].tag == "engine", "the engine's own objects are kept, only their order changes")
check(L.eval("C.orderAsTool(ents(ENGINE), TOOL)") is not None, "the tool's list as plain ids")
check(L.eval("C.orderAsTool(ents(ENGINE), ents(ENGINE))") is None, "same order already: nothing to change")
check(L.eval("C.orderAsTool(ents({1, 2, 3}), ents({3, 2, 9}))") is None, "another set of entities: left as the engine's")
check(L.eval("C.orderAsTool(ents({1, 2, 3}), ents({3, 2}))") is None, "another count: left as the engine's")
check(L.eval("C.orderAsTool(ents({1, 2, 3}), ents({3, 3, 1}))") is None, "an entity named twice by the tool: left as the engine's")
check(L.eval("C.orderAsTool(ents({1, 1, 3}), ents({3, 1, 1}))") is None, "an entity twice in the engine's list: left as the engine's")
check(L.eval("C.orderAsTool(ents({7}), ents({7}))") is None and L.eval("C.orderAsTool(ents({1, 2}), nil)") is None
      and L.eval("C.orderAsTool(nil, ents({1, 2}))") is None, "one entity, no tool list, no engine list: nothing")

# the block of the rebuild, run
blk = rb[rb.index("\t\tC.rmOrder = nil\n"):]
blk = blk[:blk.index("\t\t-- the stops and signals the tool removed")]
L.execute("function run(opts, st, rsp) local sp = { removedNodes = rsp.removedNodes, removedSegments = rsp.removedSegments } C.errors = {}\n"
          + blk + "\n return sp end")
L.execute('''
ST = { removedNodes = ents(TOOL), removedSegments = ents({ 30, 10, 20 }) }
function RSP() return { removedNodes = ents(ENGINE), removedSegments = ents({ 10, 20, 30, 40 }) } end
''')
os.environ.pop("MPFEVER_RMORDER", None)
sp = L.eval("run({}, ST, RSP())")
check(L.eval("ids")(sp.removedNodes).startswith("215089,313996,199464") and L.eval("C.rmOrder") == "12 node(s) and 0 segment(s)",
      "run: the nodes in the tool's order, the segments of another count left alone", str(L.eval("C.rmOrder")))
sp = L.eval("run({ rmOnly = { [10] = true, [20] = true, [30] = true } }, ST, RSP())")
check(L.eval("ids")(sp.removedSegments) == "30,10,20" and L.eval("C.rmOrder") == "12 node(s) and 3 segment(s)",
      "run: with the tool's segments only, they take its order too", L.eval("ids")(sp.removedSegments))
sp = L.eval("run({ toolNodes = true }, ST, RSP())")
check(L.eval("ids")(sp.removedNodes).startswith("199464,203854") and L.eval("C.rmOrder") is None,
      "run: the tool's own nodes (written before) are not touched here")
L.execute('''os.getenv = function(k) if k == "MPFEVER_RMORDER" then return "0" end return nil end''')
sp = L.eval("run({}, ST, RSP())")
check(L.eval("ids")(sp.removedNodes).startswith("199464,203854,205636") and L.eval("C.rmOrder") is None, "run: MPFEVER_RMORDER=0, the engine's order as before")

print()
if fails:
    print(f"{len(fails)} FAILED: " + "; ".join(fails))
    sys.exit(1)
print("all passed")
