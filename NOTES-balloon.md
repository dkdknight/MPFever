# The game's balloons made at each game's own step (0.9.12)

## Found (autotest of 2026-12-23 04:29, Test Leawood, two games, pause burst then soak x4)

tools/drift_diff.py Host-042938-1b050c Client-042946-53ab8a 16: first step whose entities differ 872063. The host applied
"c28 loop, c4 script, c6 script, c5 script" there and made entity 318702; the client applied the same group at step 872067.
ui_mod.log: holiday_balloon_notification t=174413000 on the host, t=174413800 on the client, entity 318702 on both. From that
step the free-id queue differs, then persons, vehicles, celebrations, towncargo, towns ("SYNC ~" at the end of the run).

## Cause (the game's scripts)

- base/content/game_mechanics.zip game_mechanics/fun_elements/holiday_balloon/holiday_balloon.script.tl:14-37 (guiUpdate) ->
  balloon_util.tl:139-180 updateBalloonSpawn -> balloon_util.tl:166
  `api.cmd.sendCommand(api.cmd.makeScriptingSendEventCmd("", "FunElements", "spawnHolidayBalloon", {}))`, only when the REAL
  date is 2026-12-17 .. 2027-01-06 (holiday_balloon.script.tl:22-24).
- dlcs/urbangames_deluxe_upgrade_pack/content/fun_elements.zip fun_elements/balloon.script.tl:13-33 (guiUpdate) -> the same
  balloon_util.tl:166 with "spawnBalloon", all year.
- These are the only two game scripts whose interface half sends a command (checked: every guiUpdateScript /
  guiHandleEventScript of base.zip, game_mechanics.zip, gui.zip, mission.zip, scripts.zip and the Deluxe pack: achievements,
  celebrations, exploration_plane, cargo_flow, greenification_display, happy_change_display, marketing_display send none
  from there; mission / guide_system are the tutorial's, ended in a session). The UFO, blimp, rocket and fireworks are
  decided in the simulation's update (fun_elements.script.tl:100-106).
- The interface half runs on each game on its own; its command goes to that game's engine alone (a "loop" command, kind 28
  on 40464), applied at the step that game's loop is at. The simulation's handler (balloon_util.tl:196-227) creates the
  custom entity, and draws its start (getRandomEdge, math.random twice, balloon_util.tl:19-52) in the callback of the create
  command.

## Fix

mod/mpfever_1/content/mpfever_bridge.script.lua, in the wrapper of the game scripts' interface commands (G.installGsMods,
there since 0.7.1 for the mods' game scripts): a "FunElements" event sent from that state (G.funEvent) is no longer left to
the game: the host's game ships it as an interface command (act_req, the hook's token: stamped, applied by every game at the
same step) with the balloon's start drawn on the host (G.funEdge = the game's getRandomEdge; the script takes
params.position as it is, so no state of the simulation draws); a client's game sends none; none during a
resynchronisation; a session without a host's game (relay server) has no balloon. If shipping fails the event goes to the
game as before, with a log line. Switch: MPFEVER_FUNLOCAL=1 (as before). MPFEVER_GSMODS=0 also turns the wrapper off.

Autotest scenario `funspawn` (mod/mpfever_1/content/mpfever_autotest.lua): each game sends the event from that state, the
client 45 frames after the host. Test: tests/test_funspawn0912.py.

## Proposed CHANGELOG entry (section 0.9.12)

  - FIX (drift, found with the autotest on Test Leawood): the game's balloons. The holiday balloon of the base game (only
    between 2026-12-17 and 2027-01-06 of the real calendar) and the Deluxe pack's balloon are decided by each game's own
    interface, which sent the event that makes the balloon to its own engine: each game made the balloon at its own step
    (4 steps apart at speed x4 in the test). From there the games' free ids differed and the vehicles and persons made
    next took other ids: "vehicles", "onboard", "script:towns" apart some minutes later. The host's game now ships that
    event as an interface command, with the place the balloon starts from: every game makes the balloon at the same step,
    and a client's game sends none. A session on a relay server (no host's game) has no balloon. MPFEVER_FUNLOCAL=1: as
    before.
  - AUTOTEST: scenario "funspawn" (each game sends the balloon's event from the game scripts' interface state, the client a
    little later; MPFEVER_FUNSPAWN_N, _EVENT, _SOAK).

## Proposed docs/REGRESSIONS.md row ("Behaviours that must stay")

| A **"FunElements" event sent by a game script's interface half** (the holiday balloon, the Deluxe pack's balloon) is shipped by the host's game alone, as an interface command with the balloon's start, and applied by every game at the same step; a client's game sends none, none during a resynchronisation. Other events and the mods' commands of that state keep their rules. MPFEVER_FUNLOCAL=1: left to each game. | 0.9.12 | G.funEvent / G.funShip | test_funspawn0912.py |

## Players' reports (0.9.11, release/reports/_stats1222/an.json, scratchpad balloon_stats.py)

37 resyncs that are not joins in the host sessions of 0.9.11. The balloon's notification (ui_mod.log "notification new ...
holiday_balloon_notification ... t=") is the only trace; the holiday balloon is notified at once, the Deluxe one only near a
town.
- 12 reports hold two games' logs: in ALL of them every holiday balloon has the SAME t on both games (#631 x1, #634, #647,
  #649 x4, #656, #657 x4, #658 x2). One (#631, t=4480600) has another entity id on each game (331659 / 331664): the ids were
  apart already, the resync of gt=4536200 was under way.
- A balloon within 120 s before a resync's first difference: #657 resync 1 (holiday 118 s before, Deluxe balloon sighted 4.8 s
  before, "vehicles"), #641 resync 5 (53 s before, "build", host's log only). #658 resync 3: balloon 9 s before the reload but
  20 s AFTER the first difference. The other four "hits" of the script are balloons after the first difference.
- So: no report proves the balloon as the cause of a resync; 2 of 37 are possible. At speed x1 the two interfaces see the
  time pass within the same step nearly always; at x4 (4 steps a batch), or when a game runs behind, they do not.

## Not verified without the game

- That api.engine.terrain.getBoundingBox and the emission grid's wind read in the interface state as in the simulation (if
  not: the event is shipped without a place and the simulation draws it, logged).
- The act_req of the event end to end (the same path as the mods' game-script commands and the tutorial's end).
- Why the two games draw the same delay (same t in the reports even after a client's reload): the interface state of the
  script is probably saved with the game; not checked.
- The scenario funspawn itself, with and without MPFEVER_FUNLOCAL=1.
