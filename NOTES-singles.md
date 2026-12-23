# 0.9.13 - three single-case resyncs of the 0.9.11 reports (branch fix0913-singles)

Source: release/reports/_stats1222/BUILDS-0912.md (M4, M5, M6), reports release/reports/644/x and release/reports/646/x.
None of the three is what its one-line summary said: in all three the two games were alike and the reload was needless.

## M4 - #644 resync 3 (Sven:129, 19:13:46) : a batch of mod commands counted as a build

Sequence (host session/Sven-182111-2df527/mod.log 13048-13226, client players/Gregory/.../mod.log 14584-14733):
- 19:13:46 host: track of 11 segments shipped at the click, "PRESHIP native build 28 shipped at the click as Sven:129 for t=1371800".
- 19:13:50 client: builds its copy at t=1371800 ("native street BUILT (complete)", edges here 11, originator 11).
- 19:13:53 host: release at t=1371800. At that same step two bursts of Gregory's Movable Switch Blades mod are applied
  ("action Gregory#3:112 / :113 mpfBatch of 48 command(s) (makeCustomEntityCreateCmd x48)"), each counted as one replay to come.
  The host's own build is captured next: "build at t=1371800 taken as a replay (1 more expected at this time)", then
  "(0 more expected)". It IS built ("build ids t=1371800: segments 341308...341318", 11 segments, 11 nodes).
- 19:13:59 host: never acknowledged as its own, "PRESHIP Sven:129: built nowhere here (refused or not built: 151 frames...)".
- 19:14:00 client: "built here from its copy, refused by its builder's engine: resynchronisation".

Defect (a regression of 0.8.11 on the 0.7.11 rule): C.makesProposal("mpfBatch") is true, so a burst of custom entity commands
(which build nothing, not counted one by one since 0.7.11 / #156) left one replay expected at its game time. 936 bursts in that
session, 338 "taken as a replay" lines. The builder's engine refused nothing; both games had the track.

Change: C.actionMakesProposal(a) (mpfever_common.lua): a batch counts only when one of its commands can build. The six places of
the bridge that count, take back or announce a replay use it. Switch MPFEVER_BATCHCOUNT=1 (as before).
Test: tests/test_batchcount0913.py. tests/test_refusedsig0912.py and tests/test_removeonce096.py: their guarded text renamed.

Not verified: no game run. The same mechanism without PRESHIP (a held build eaten as a replay, never shipped, built on one game
only) is likely behind other resyncs of sessions with that mod (Gregory's "BUILDLEAD WARNING ... taken as a replay" at 19:04:24),
not checked one by one.

## M5 - #646 resync 5 (t=2403000, 20:43:52) : not two street tools, one mod build made by both games

Sequence (session/Bryvi-193019-faa8aa/out.log 15803-15832, in.log 15165, mod.log, launcher log 700-702):
- The host uses the mod Network Build Tools ("insert a node" in road segment 89345). Its window sends the script event
  "network_build_tools.apply", shipped as Bryvi:84 and applied by both games at t=2403000.
- The mod's worker script (simulation) builds from its handleEvent, on BOTH games: 1 node, 2 segments for 1.
- Each game captures that build as its own player's and ships it: host "native build shipped Bryvi:85", client
  "zombified#1:1". Same cost 4144, same town statistics (ar=34.857742309570312) in both.
- Host, 12 steps late: "NATIVE REPLAY zombified#1:1 native street: unresolved edge#89345" (already replaced by its own build).
  Client: "native street refused {}" for Bryvi:85. "build not reproduced", resynchronisation #5 (62 s).

Defect: a build a mod's simulation script makes while handling an event that every game applies was shipped by every game.

Change (bridge): SIM.modEvNote (an event applied as an action is noted for its game time: simulation path, batch items, paused
path through "mod_event"), DET.wrapModEvents runs the mod's handler for such an event through SIM.modEvRun (its
makeWorldBuildProposalCmd / sendCommand watched, put back after), SIM.modEvBuilt keeps the signature of each build sent
(SIM.modEvSigs, this Lua state), captureNativeBuild asks SIM.modEvTake: same signature or same shape (C.sigShape: nodes and segments added and
removed, constructions added and removed) at that game time, once: "made by a mod's script (...) for an event every game applies
at this time: each game builds it, not shipped". The engine's build events (onPreBuildProposal, onPostBuildProposal: Auto
Signals) never go that way. Switch MPFEVER_MODEVBUILD=0 (as before).
Test: tests/test_modevbuild0913.py.

Not verified: no game run and the mod's source is not on this PC. Assumed from the logs: the build is sent inside handleEvent
(same game time as the event), handleEvent's id and name are the action's 2nd and 3rd arguments, and api.cmd's functions can be
replaced in the simulation state (DET.installModCmds does it). Also assumed: the mod's handler and the capture of its build run in
the same Lua state (as SIM.replayBuildAt already assumes for DET.wrapModEvents). If one assumption fails the build is shipped as before.
Not covered: a mod that builds later from its update(); the event's own arguments name the host's ids (first=89345): on a game
whose ids differ the mod works on another segment, which is the mod's limit, not this fix's.
Autotest: no scenario can provoke it (it needs a mod whose simulation script builds on an event). The real two-tools case is the
existing one: MPFEVER_SCENARIO=samestep with MPFEVER_TOGETHER=1 (H.samestep / H.samestep_at), latebuild with
MPFEVER_LATEBUILD_K=0; expected "SYNCHRONE", both builds applied in rank order. In-game check of this fix: two PCs with Network
Build Tools, insert a node: one line "each game builds it, not shipped" on each game, no "native build shipped" for it.

## M6 - #646 resync 4 (Bryvi:122, 20:06:36) : a name sent by entity id

Sequence (out.log 2740-2751, mod.log 2597-2611, launcher log 412-521):
- 20:06:34 host: cargo stop by a road, Bryvi:120 at t=371400; its station group is 85893 on the host.
- 20:06:35 host: the Organic Towns mod's game script names it, "makeEntitySetNameCmd ... shipped as gsmod-...#85", action
  Bryvi:122 for t=373400 with args { k = "any", id = 85893 }, "Naabplatz".
- Since the first build after the load the two games number new things differently (launcher "buildIds: Bryvi=1/492808654 |
  zombified#1=1/4006319346", different at every check until this one; state checks IDENTICAL).
- 20:06:38 client: "DESYNC unresolved: any#85893", "build not reproduced", resynchronisation #4 (40 s).

Defect: the target of a name or colour ("any") travelled as its raw id. Not a local-only entity of the mod: the station exists
on both games under two ids.

Change (mpfever_refs.lua): R.describeAny, used by R.translateOut for the "any" arguments after the creation keys: a station group
goes as "sg" (its first station: road segment's ends and side, or construction and rank), a station, a depot and a construction
are described too; lines, vehicles, towns as before. R.resolve already knew these kinds. Switch MPFEVER_NAMEREF=0 (as before).
Test: tests/test_nameref0913.py.

Decided not to do: skipping a mod's name on a missing entity without calling it a desync. A name is part of the checks ("names"),
so a game that skips it differs at the next check anyway, and the host cannot know that an entity is local to it.
Not verified: no game run. Same family, not changed here: H.namesync (the host's names for the other languages) also names
entities by the host's id; with ids apart a station takes no name or another station's.
Root cause still open: the ids apart after a load (#502 / #150), which is what made the raw id wrong.

## CHANGELOG entries (section 0.9.13)

  - FIX (#644): a burst of a mod's commands (Movable Switch Blades: 48 custom entities at a time) was counted as a build to
    replay. The player's own track released at that step was taken for it, judged "built nowhere here" although it was built, and
    the other game, which had built its copy, was reloaded. A batch counts only when one of its commands can build.
    MPFEVER_BATCHCOUNT=1: as before.
  - FIX (#646): a mod whose simulation script builds when its window sends an event (Network Build Tools, "insert a node"): every
    game made the build and every game shipped it as its player's; each refused the other's copy and the games were reloaded
    although alike. Such a build is now left to each game. MPFEVER_MODEVBUILD=0: as before.
  - FIX (#646): a name or a colour given to a station, a stop, a depot or a construction went by its entity number, which is not
    the same on every game: a mod naming a new stop (Organic Towns) reloaded the games ("unresolved: any#..."). It now goes as
    the thing itself (its construction, or its road segment and side). MPFEVER_NAMEREF=0: as before.

## REGRESSIONS rows

| A **batch of a game script's commands** ("mpfBatch") is a build to replay only when one of its commands can build: a burst of custom entity commands leaves no replay expected at its game time, and the player's own build of that step is captured and shipped as his (#644; the rule of #156 for the commands one by one). MPFEVER_BATCHCOUNT=1: as before. | 0.9.13 | C.actionMakesProposal (common), its six uses in the bridge | test_batchcount0913.py, test_customcount0711.py |
| A **build a mod's simulation script sends while handling an event applied as an action of this game time** is each game's own: noted by its signature, its capture (same signature or same shape, once) is not shipped. A build for an engine's build event (onPostBuildProposal, Auto Signals), a build of another shape or of another game time is shipped as before; the mod's api.cmd functions are back in place after its handler, also when it fails (#646). MPFEVER_MODEVBUILD=0: as before. | 0.9.13 | SIM.modEvNote, modEvHit, modEvRun, modEvBuilt, modEvTake; DET.wrapModEvents; captureNativeBuild; C.sigShape; "mod_event" | test_modevbuild0913.py |
| The **target of a name or a colour** (makeEntitySetNameCmd, makeEntitySetColorCmd) that is a station group, a station, a depot or a construction travels as its description (construction file and place, or road segment ends and side), found by that on every game; a line or a vehicle keeps its creation key, anything else its id (#646). MPFEVER_NAMEREF=0: as before. | 0.9.13 | R.describeAny, R.translateOut (refs) | test_nameref0913.py |
