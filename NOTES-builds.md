# Builds not reproduced (0.9.11 reports, #261): what the 16 resyncs of the "build" classes were

Source: release/reports/_stats1222 (classes g "asked by a failed replay", 8, and d "a build part differs first", 8, of 42
resyncs), read again in both games' mod.log / in.log / out.log where the report has them.

## Table

| issue | resync (game time) | tool / what | paused | mechanism | evidence |
|---|---|---|---|---|---|
| #641 | r2 7143600 (constructions 1846/1792 at 6992000) | Real Track Cant's script build (54 devers_render.con) | no | M1 | host 22:54:02 "capture: build 0/.../54/0/... differs from the action(s) applied at this time (0/0/0/0/0/0/0/0/0/0)", "native build shipped nicoh:28", 22:54:05 "LATE native build Max#6:17 for t=6990400 applied at 6992800 (12 steps late) ... +constructions 54": 1846 - 1792 = 54 |
| #641 | r5 8898600 | same mod (1 piece), while both players bulldoze | no | M1 | "LATE native build Max#6:7 for t=8893800 applied at 8895600 (9 step(s) late) ... this game built at t=8894800 since: not built here, the host's game is reloaded" |
| #641 | r6 9135800 | same mod | no | M1 | "LATE native build Max#6:12 for t=9130400 ... 11 step(s) late ... not built here", then "nicoh:62 SKIPPED, DESYNC unresolved: node#124435,edge#133407" |
| #641 | r3 7911600 (buildIds 7361600), r4 8452200 (edges2 8153200) | same session, 24 such captures and 9 late copies in its log | r3 in a pause | M1 probable (host log only: not proven) | same lines between the reloads |
| #638 | r3 1685600 | same mod (7 pieces, action nikla:575) | pause begins 7 s later | M1 | both games: "capture: build 0/.../7/0/devers_render.con@... differs ... (0/0/0/0/0/0/0/0/0/0)", host ships nikla:576, client ships BigManni#1:152; client 19:14:05 "LATE native build nikla:576 ... 23 step(s) late ... this game built at t=1680200 since: not built here"; then nikla:577/579/580/581/585 "not built here, this game differs since nikla:576" |
| #638 | r1 11600 | module editor's station edit (BigManni#1:46), replayed on the host as a "native construction" (2 commands) | yes | M2 | "TOWN STATS DIFFER ... (2 proposal(s) here): al 0.000/78.774, ar 432.637/47111.524, ba 0.000/7478.329, br 0.000/3183702.250": the replay's first proposal gave the builder's 432.637 exactly; its second one (costs 11532, "terrain modification 51x74 cells", shipped by the host as its own "terrain edit nikla:46") was added to it |
| #637 | r3 143578200 | host's tool build 319 (costs 0, alignment 0/0) | no | M3 | launcher: "Tezla#1: a build could not be reproduced ... town stats differ (builder/here, 1 proposal(s)): al 0.000/0.186" (no client log) |
| #644 | r3 1383600 | host's tool build 28 shipped at the click (Sven:129) | no | M4 | "PRESHIP Sven:129: built nowhere here (refused or not built: 151 frames and 29 handshakes after its release)", "built here from its copy, refused by its builder's engine: resynchronisation"; one frame before: "native build of Gregory#3 for t=1371600 cancelled by its originator", and a mod's 48-command batches every step |
| #646 | r3 2408000 | both players' street tool on the same street piece at t=2403000 | no | M5 | host "native build shipped Bryvi:85 (built here at t=2403000)", "LATE native build zombified#1:1 for t=2403000 ... 12 step(s) late", launcher "unresolved references" / "native street refused {}" |
| #646 | r2 378000 | a mod's rename (Bryvi:122 makeEntitySetNameCmd) | no | M6 | client: "DESYNC unresolved: any#85893" (the entity does not exist there): a reload for a name |
| #638 | r2 366600 (buildIds 207800) | two big builds of the pause after a load (nikla:326, 230 segments + 2 constructions; nikla:325) | yes | M7 | same build, costs 1421217 on the builder / 938958 on the replaying game; the next new segment is numbered 251330 / 251332 |
| #631 | r1 4086200 (buildIds 3285400) | - | - | M8 | one new segment numbered 321215 / 321213: the ids were apart before that build (no build line differs before it) |
| #649 | r3 15882400 (buildIds 15696000) | - | - | M8 | new segment 139836 / 140781 |
| #637 | r1 138021400 (buildIds), r4 145364200 (nodeConfigs, stations, asked by the host) | bulldozes, line removals before r4 | ? | not determined (host log only) | - |

## Mechanisms, ranked

1. **M1, a mod's script build shipped again by every game: 3 proven + 2 probable of 16 (and of the 42).** Fixed here.
2. M8, ids already apart when the build is made (the build shows it, it is not the cause): 2. Belongs to #150.
3. M2, module editor edit replayed in a pause, its second proposal counted into the town statistics: 1.
4. M3 town statistics really other (0 / 0.186): 1. M4 builder's engine refuses its own shipped build: 1. M5 two players on the
   same street piece at the same step: 1. M6 a mod's rename of an entity the other game has not: 1. M7 a big station's replay
   that costs and numbers otherwise: 1. Not determined: 2.

All M1, M4, M6 sessions run mods. "late build after another build" (the plan's first item, 3 cases) is M1 every time: not two
players building 1 to 4 steps apart (the `latebuild` autotest stays in sync, rightly).

## M1: the defect

A mod's game script (Real Track Cant, devers_sync.script.lua) builds with makeWorldBuildProposalCmd in the game's own form
(api.type.SimpleProposal: streetProposal, constructionsToAdd, constructionsToRemove). Its interface half's command is shipped as a
"gsmod" action and applied by every game at the same step: correct. The engine then gives the build to onPreBuildProposal a
second time, on every game; the bridge recognises that by its signature (C.buildSig of the action against C.buildSig of the
capture). C.buildSig read the street part of both forms but the constructions only of the capture's (toAdd / toRemove): the
action's signature was "0/0/0/0/0/0/0/0/0/0", never the capture's. So every game shipped the mod's build once more as a tool's
build of its own; each got the other's copy 9 to 23 steps late and built the pieces a second time, or, having built since, left
it out ("late build after another build") and the host's game was reloaded. The same lines are in older reports (#313, #502,
#504, #528, #529, #561, #569): 7208 of the 7255 such captures in release/reports name devers_render.con.

Fix: mod/mpfever_1/content/mpfever_common.lua, C.buildSig reads constructionsToAdd / constructionsToRemove when toAdd / toRemove
are not given (same "file@x,y" parts, same order: checked on nikla:575 of #638). MPFEVER_SIGRAW=0: as before.
Test: tests/test_sigraw0912.py. Autotest: scenario `gscon` (mpfever_autotest.lua, G.AUTOTEST_KINDS).

## Proposed CHANGELOG entry (0.9.12)

  - FIX (#638, #641, umbrella #261; Real Track Cant and any mod whose game script builds constructions): such a build was
    applied by every game at the same step, then shipped AGAIN by each game as a build of its own, because its signature read as
    "a build of nothing" (the constructions of the game's own proposal form were not read). The other games got that copy 9 to
    23 steps late: the pieces were built twice, or, when the game had built since, the copy was left out ("X's build reached the
    host's game too late and was not kept") and the host's game was reloaded: 3 to 5 of the 5 reloads of #641 in 65 minutes, one
    of #638. The engine's second application of a mod's build is now recognised and not shipped. MPFEVER_SIGRAW=0: as before.
  - AUTOTEST: scenario "gscon" (a construction built as a mod's game script builds it, by one game or both at once).

## Proposed docs/REGRESSIONS.md row ("Behaviours that must stay")

| A **build in the game's own proposal form** (streetProposal / constructionsToAdd / constructionsToRemove: a mod's game script, shipped as a "gsmod" action) has the signature of its capture (C.buildSig: counts, "file@x,y" of each construction added, "\|rm\|" part of those removed): the engine's second application of it is "not shipped" on every game, never sent again as a tool's build. A build with toAdd / toRemove keeps its signature; two builds of other places stay apart (#102, #278). MPFEVER_SIGRAW=0: as before. | 0.9.12 | C.buildSig raw form | test_sigraw0912.py |

## Autotest

From a kit, by the terminal, lock taken:

    $env:MPFEVER_SCENARIO="gscon,soak"; $env:MPFEVER_TOGETHER="1"; $env:MPFEVER_SOAK_SECONDS="60"; .\MPFever.exe --autotest "Test Gameplay"

Expected: on both games "AUTOTEST gscon constructions at the places: ... (one each: OK)", mod.log "build at t=...: the same as the
action just applied here (the engine applies it again): not shipped", no "native build shipped" for these, SYNCHRONE.
Counter-test: add MPFEVER_SIGRAW=0: "capture: build 0/0/0/0/0/0/0/0/1/0/farm.con@... differs from the action(s) applied at this
time (0/0/0/0/0/0/0/0/0/0)", "native build shipped", two constructions at a place or a "LATE native build".
Settings: MPFEVER_GSCON_N (2), MPFEVER_GSCON_FILE ("industries/farm/farm.con": the savegame must hold one).

## Not verified without the game

- The scenario gscon itself (written from farmnew and gsburst; whether a farm without modules given this way is accepted by the
  engine with ignoreErrors, and whether the engine applies a script's construction build twice for it as it does for the mod's).
- That the capture lists the constructions in the action's order for every mod (it does for the 7 pieces of nikla:575). Another
  order would leave things as today (shipped again), not worse.
- M2 (module editor edit in a pause: the replay's second proposal and the host's "terrain edit ... made here") and M7 (big
  station's replay costing 938958 against 1421217) are real, separate defects of the native construction replay: not touched.
- #641 r3 / r4: host log only.
