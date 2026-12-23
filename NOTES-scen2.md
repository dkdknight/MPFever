# Autotest scenarios `tutorial` (#633) and `modguard` (#635) - branch fix0912-scen2

Two fixes of 0.9.12 that no autotest could try in a game. Nothing here changes a player's game: two scenarios in
mpfever_autotest.lua and one test line in the native module, taken only with MPFEVER_MG2TEST=1.

## Proposed CHANGELOG lines (section 0.9.12)

  - AUTOTEST: scenario "tutorial" (#633): the host's game starts the tutorial in the savegame loaded (the game's own new-game
    event, applied by every game at the same step), lets it run MPFEVER_TUTORIAL_RUN seconds (45), arms the session's check
    again as after a load and looks whether the tutorial is ended on every game ("TUTORIAL state <phase>" lines in each
    game's mod.log). With MPFEVER_TUTORIALKEEP=1 it must stay.
  - AUTOTEST: scenario "modguard" (#635): the native module is told that a click of the module editor is held (control line
    "mg2test <n>", taken only with MPFEVER_MG2TEST=1), the other game lays a road, and the module must write "mbstale", the
    chat and the other game must be told ("MODGUARD" lines). With MPFEVER_NOMODGUARD2=1 nothing must come. It proves the
    counting of the builds on the real engine and the way of the event; the tool's own click still needs a player.

## Commands (from a kit, by the terminal tool, lock taken)

tutorial (host's turn drives; ~2 min; any Test save):
    $env:MPFEVER_SCENARIO="tutorial"; $env:MPFEVER_SCENARIO_SECONDS="150"; .\MPFever.exe --autotest "Test Gameplay"
  counter-test: add $env:MPFEVER_TUTORIALKEEP="1"
modguard (~1 min a turn):
    $env:MPFEVER_SCENARIO="modguard"; $env:MPFEVER_MG2TEST="1"; .\MPFever.exe --autotest "Test Gameplay"
  counter-test: add $env:MPFEVER_NOMODGUARD2="1"

## Expected lines

tutorial, fix on:
  Host mod.log   TUTORIAL state started host: active=true complete=nil tasks=N guiTimeSeconds=...
                 tutorial in this game: true (mentions: mission.isTutorialActive=true ...)
                 tutorial in this game: ended for the session on every game ...
                 TUTORIAL state ended host: active=nil complete=true tasks=0 ...
  Client mod.log TUTORIAL state ended client: active=nil complete=true tasks=0 ...
  result         "tutorial: host: the session's check ended the tutorial (request 1) ..." and "-> ended on this game"; sync SYNCHRONE
tutorial, MPFEVER_TUTORIALKEEP=1: "kept running, as asked"; the two games' guiTimeSeconds of the "running" and "ended" lines
  may differ and the verdict may name script:mission (that is #633).
If the result says "the tutorial did NOT start in this savegame": the event was not taken (see below), nothing was tested.

modguard, fix on:
  native.log (game with the click)  module builder TEST (MPFEVER_MG2TEST): a click held under 900001, builds given ... so far N
                                    module builder: another build went to the engine while its click (held build 900001) waits ...
  mod.log                           MODGUARD host: 5 s with no build: 0 event(s) (as it must)
                                    native build 900001 (module editor): another build went to the engine ...
                                    MODGUARD host: after the other game's build: 1 mbstale event(s) in N s -> the tool would have let ...
  other game's mod.log              MODGUARD client (other game) road from node ...: built
                                    MODGUARD client (other game): told 1 time(s) by the game with the held click
  chat.txt                          "...'s module editor: another build arrived during the click..."
modguard, MPFEVER_NOMODGUARD2=1: "0 mbstale event(s) ... none, as asked".

## Not verified without the game

- tutorial: that a script event ("", "", "initNewGame") reaches the mission script of a game that was not started with the
  tutorial (the script subscribes to all events only once it runs; the API says an event is broadcast to all scripts), and
  what the tutorial's first tasks do on a map that is not the tutorial's (its mail/task scripts may write Lua errors of the
  game: "lua: clean" could then fail for a reason that is not MPFever's). The mission state's field names are those of #633's log.
- modguard: the test line makes Mg2Held / Mg2NoteBuild / Mg2LetGo / "mbstale" / G.mbStale / H.mb_stale run for real, but not
  IsModuleBuilderSite (which held build is the module editor's: site 0x73e76a on 40464) nor the tool's own read (the write of
  -1 at tool+0x4b0 and what UI::ModuleBuilder::Step does then).

## By hand (what no scenario replaces)

tutorial (2 PCs or 2 games, 5 min): host a NEW game with the tutorial option on, a client joins. Expect on the host's mod.log
"tutorial in this game: true" then "ended for the session on every game", the chat line of the launcher, the tutorial window
gone on both games, and no "script:mission" in the launcher's sync lines for 10 minutes.
module editor (2 games, 5 min): A opens a station's module editor and keeps the mouse button DOWN on a module place; B builds
anything (a road). Expect no crash on A, native.log "module builder: another build went to the engine while its click", the
chat line, the station deselected on A. With MPFEVER_NOMODGUARD2=1 on A the game may stop as in #635.
