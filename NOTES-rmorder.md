# Removal order of builds (#658) - branch fix0913-rmorder

No game was started. Disassembly: capstone on the game's exe (build 40464, .text is not encrypted), function bounds from .pdata.
Work files: scratchpad `rm658/` (d.py, big.txt = 0xee9100, f45.txt = 0x45f3810, ord2.py).

## 1. The four sites

All four call `ecs::Engine::RemoveEntity(engine, id, true)` at 0x4ff0bf0. That function calls every component store of the
entity at once (virtual calls at 0x4ff0cc5, 0x4ff0d6d, 0x4ff0d8c, 0x4ff0dad), so the order of removal is the order in which the
stores drop their entries. The freed ids are not the matter: MPFever already puts them in id order (freed ids 0x4fefeba, free id
queue 0x4ff013e).

| return address | function | loop | list |
|---|---|---|---|
| 0x45f4bfa | 0x45f3810..0x45fa2fa, the street part's apply (arg 4 = street proposal, kept at [rbp+0x1a0]) | 0x45f4be0..0x45f4c69, stride 0x350 | proposal +0x30 .. +0x38: the removed nodes (each id is then replaced by ~id) |
| (0x45f4b2a, same order on both games) | same | 0x45f4b10..0x45f4b9c, stride 0x350 | proposal +0x48 .. +0x50: the removed segments |
| 0xeee7a4 | 0xee9100..0xf06835, the build command's apply (arg 4 = proposal, kept at [rbp+0x1be0]) | 0xeee790..0xeee7ab | vector<int> at [[rbp+0x1e40]+0x4a8 .. +0x4b0] |
| 0xefd9f3 | same | 0xefd9c0..0xefd9f9 | local std::deque<int> at [rbp+0x1a00] (map +8, map size +0x10, offset 0x1a18, size 0x1a20), filled at 0xeec0d0..0xeec107 from the proposal's vector<int> at +0x240 .. +0x248 |
| 0xf022b3 | same | 0xf02280..0xf022b9 | local std::deque<int> at [rbp+0x18b0], filled at 0xeed71e (same pattern); its neighbours 0xf0212e..0xf0236e are the other deques |

No container keyed by a pointer and no thread pool is involved at these sites: each loop walks a list of the proposal in its order.

## 2. Where the order comes from: builder against replay, not PC against PC

Rings of check 175 of #658 (`ord2.py`), groups of removals of one step and one site with the same entities on both games:

| site | same order | other order |
|---|---|---|
| 0x45f4bfa (removed nodes) | 18 | 38 |
| 0xeee7a4 | 142 | 1 |
| 0xefd9f3 | 48 | 2 |
| 0xf022b3 | 14 | 2 |

At 0x45f4bfa, in 37 of the 38 groups one game removes in ascending id order and the other does not. Step 557902 is Holzi#1:9, a
station edited with its tool by Holzi. The host's log of its replay has both lists:
`removal ... nodes tool {215089,313996,199464,206133,313007,312682,203854,309721,...} engine {199464,203854,205636,206133,215089,...}`.
Holzi's game (the builder, its tool's own command) removed 215089, 313996, 199464... ; the host (the replay) removed 199464,
203854, 205636... The replay writes `sp.removedNodes = rsp.removedNodes`, the list of the engine's own removal proposal
(`makeSegmentsRemoveProposal`), which is in ascending ids; the tool's list is in the construction's own order.

So the order differs between the game that built with a tool and every game that replays, on any PC. The one-PC runs agreed
because their builds are made by a script on the builder's game too (same conversion on both games), or have one removed node.

## 3. Change (commit on this branch)

- `C.orderAsTool(list, tool)` in mpfever_common.lua: the engine's objects, in the order the tool's capture names them; nothing
  when the entities differ, are named twice, or the order is the same already.
- `C.rebuildNativeWithConstruction`: after the removed segments and nodes are written as before, both lists take the tool's order
  (the nodes unless the tool's own nodes were written, `toolNodes`; the segments, the tool's only with `rmOnly`).
  `MPFEVER_RMORDER=0`: the engine's order, as before.
- Bridge: `NATIVE REPLAY <uid> native construction: removed in the tool's order: N node(s) and M segment(s)`.
- Test: tests/test_rmorder0913.py (18 checks, the lists of Holzi#1:9).

## 4. Not proven, not done

- Not run in a game. One PC is enough: a modular station with several tracks edited with the real tool (mouse harness), then
  `tools/drift_diff.py` / `ord2.py` on rings dumped with `MPFEVER_RINGDUMPAT`: the groups at 0x45f4bfa must have the same order,
  and the log line above must appear on the replaying game. With `MPFEVER_RMORDER=0` the order must differ again.
- That this order is what sends the 13 persons of #658 elsewhere is not proven; it is the only difference found before them.
- That the engine accepts the removed nodes in the tool's order in this proposal: the `toolNodes` branch has written the tool's
  nodes in that order since 0.6, and the builder's own command has it, but this exact assignment (the engine's objects reordered)
  was not run in a game.
- Sites 0xeee7a4, 0xefd9f3, 0xf022b3 (5 groups of 209): lists of the proposal the bridge does not write (proposal +0x240 and the
  apply's data +0x4a8, made by the engine as it turns the proposal into a command, in the replaying game). Which fields they are
  was not identified. If they still differ after this fix, the native way is to sort the two local deques and the vector by id
  just before their loops, on every game (hooks at 0xefd996, 0xf0225b, 0xeee76f; signature bytes to take from `rm658/big.txt`).
- Replays that do not go through `C.rebuildNativeWithConstruction` (script forms) keep the order the engine's conversion gives.

## CHANGELOG entry (section 0.9.13)

  - FIX (#658): a game that replays a build removed its nodes in another order than the builder's game (ascending numbers
    instead of the tool's order: 98 nodes of a station edited with its tool, 38 builds of 43 compared in the report). What the
    engine keeps by order of removal was then no longer alike on the two games. The replay now removes them in the tool's
    order. MPFEVER_RMORDER=0: as before.

## REGRESSIONS row (Behaviours that must stay)

| A **replay removes a build's nodes and segments in its tool's order** (C.orderAsTool: the engine's own objects, reordered only when they are the same entities, each once), as the builder's game does; the tool's own nodes (`toolNodes`) and the tool's segments only (`rmOnly`) as before. MPFEVER_RMORDER=0: the engine's order, as before. | 0.9.13 | C.orderAsTool, C.rebuildNativeWithConstruction | test_rmorder0913.py |
