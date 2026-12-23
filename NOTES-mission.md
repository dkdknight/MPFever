# fix0913-mission: notes for the merge (delete after merging)

Branch `fix0913-mission` (worktree MPFever-wt-mission), from main decf3f1. Nothing was run in the game.

## What differs (measured in the reports)

"script:mission" resyncs of 0.9.11 = games started WITH THE TUTORIAL (#633 gorik/Sentinel, #644 Sven/Gregory: both logs say
"tutorial in this game: true"). In a game without the tutorial the state is 4 constant lines (guiTimeSeconds 0, lastCompletedTime
0, nextUid 0, version 6) and never differs.

#633, both games' sdump_drift files of the same check, the only `mission.` lines apart:

| check | field | host (gorik) | client (Sentinel) |
|---|---|---|---|
| 35 | mission.guiTimeSeconds | 650.0000039 | 635.6000039 |
| 35 | mission.lastCompletedTime | 586.2000029 | 571.8000029 |
| 35 | mission.tasks.33/34.genericState.guiSpawnTime | 538.8000022 | 524.4000022 |
| 35 | mission.tasks.35/36.genericState.guiSpawnTime | 586.2000029 | 571.8000029 |
| 36 | mission.guiTimeSeconds | 680.6000039 | 655.6000039 |
| 36 | mission.lastCompletedTime | 680.0000039 | 655.4000039 |
| 36 | mission.tasks.37.genericState.guiSpawnTime | 680.0000039 | 655.4000039 |

The offset grows (14.4 s, then 25 s): a reload cannot clear it.

## Cause (the game's script, base/content/mission.zip, mission/mission_sim.script.tl, postUpdate, lines 623-625)

    local deltaGuiTimeSeconds = gameSpeedComponent.speedup > 0 and (dt / gameSpeedComponent.speedup) or 0.2
    missionState.guiTimeSeconds = missionState.guiTimeSeconds + deltaGuiTimeSeconds

The tutorial counts its own time from the game's engine speed, and 0.2 s per call while the speed is 0. In a session each game
has its own engine speed (MPFever's pacing sets it game by game: 0 to stand, 1 to 4 to run) and makes its own number of
postUpdate calls while it stands. The value is not display only: guide timers and waits fire on it (guide_timer.tl, wait.tl,
guideTimeoutTime), completed tasks are stamped with it, and tasks/subsidies/subsidies.tl draws from
`math.randomseed(math.floor(guiTimeSeconds))`. And the tutorial's tasks are validated by each game's own interface (the
launcher already said so in the chat since 0.4). So option (a), leaving the fields out of the digest, would hide a real split.

## Fix

The host's game ends the tutorial for the session with the game's own abort event, the one the tutorial's button sends
(mission_framework_react.tl:148: `makeScriptingSendEventCmd("", "MissionWindow", "abortMission", true)`), written as an
"act_req" of ui.log: stamped and applied by every game at the same step, right after the load, when every game still holds the
host's state. The game's script then (postUpdate, lines 822-838) gives the contracts and the industries' closures back
(Subvention setPause false, Industries setPauseIndustryClosure false), makes its buildings bulldozable again and keeps
`{ isComplete = true, tasks = {} }`: constant and the same on every game. The check comes back 30 s later (1800 frames) and
sends it again if the tutorial is still there (a command refused in the first seconds, company not ready), 3 sends at most;
after that the old "not supported" chat line.

- `mod/mpfever_1/content/mpfever_bridge.script.lua`: `G.tutorialOff` (before H.session), H.session's tutorial check.
- `launcher/MainForm.cs`: chat line for the notice "tutoff" (the old line stays for "tutorial"); `launcher/lang.json`: 11 languages.
- Switch: `MPFEVER_TUTORIALKEEP=1` on the host's game: tutorial left running, players told, as in 0.9.12.
- Test: `tests/test_tutorialoff0913.py`.

## Proposed CHANGELOG entry

  - FIX (#633, #644): a game started with the tutorial resynchronised again and again for "script:mission" (four times in the
    first ten minutes of #633), and a reload did not help. The tutorial's script counts its own time from each game's engine
    speed (0.2 s a call while a game stands), which the steps' pacing sets game by game: 650.0 s on one game and 635.6 s on the
    other after nine minutes, and its guides, waits and subsidies follow that time. Its tasks are also validated by each
    game's own interface. The host's game now ends the tutorial for the session, as the tutorial's own abort button does, at
    the same step on every game: contracts and industry closures come back, the tutorial's buildings can be bulldozed again,
    and the chat says so. MPFEVER_TUTORIALKEEP=1: the tutorial is left running (the players are told, as before).

## Proposed docs/REGRESSIONS.md row ("Behaviours that must stay")

| A **game with the tutorial running** has it ended for the session by the host's game, with the game's own abort event (MissionWindow / abortMission) sent as a window's command: applied at the same step on every game, once per load, sent again 30 s later if the tutorial is still there (3 sends at most), and told in the chat ("tutoff"). Never in a game without a tutorial, never alone. The tutorial's time (guiTimeSeconds: dt / each game's own speed, 0.2 s a call at speed 0) and its interface-validated tasks cannot be the same on two games (#633, #644). MPFEVER_TUTORIALKEEP=1: left running, players told. | 0.9.13 | G.tutorialOff, H.session; MainForm "tutoff" | test_tutorialoff0913.py |

## Not verified without the game

1. That an "act_req" with the token "tutorial" written from H.session goes the usual way (stamped, sent, applied by
   executeAction on every game) — the same form as the AI's (`tok = "ai"`) and the autotest's requests.
2. That the script's handleEvent and the postUpdate that finishes the abort run at the same step on every game (the event is
   applied at a common step; the postUpdate of the same update call follows). If a game finished it one step later, the
   three commands it sends (Subvention, Industries, bulldozable) would go a step apart: look at "script:subventions" and
   "script:industries" at the first checks.
3. The tutorial's window closing cleanly on every player's interface (the same path as the player's own abort button).
4. Separate companies: the event's company (a.co) is the host's; the mission script does not read it.

## In-game check

Start a NEW free game with the tutorial on (the new-game option), host it with a second game (autotest kit, any scenario such
as `soak` with MPFEVER_SOAK_SECONDS=300, or two PCs). Expected: host mod.log "tutorial in this game: true" then "tutorial in
this game: ended for the session on every game"; the chat line; on both games the tutorial window is gone; "script:mission"
equal at every check; a dump (MPFEVER_SDUMP) shows `mission.isComplete = true` only. With MPFEVER_TUTORIALKEEP=1 on the host:
the old chat line and "script:mission" apart within minutes (proves the repro).
