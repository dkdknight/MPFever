# NOTES: module editor guard 2 (branch fix0912-modguard)

Not merged into docs/REGRESSIONS.md nor docs/CHANGELOG.txt: the two texts below are proposals for the merge.

## docs/REGRESSIONS.md, table "Behaviours that must stay" (one row, at the end)

| The **station module editor never stops the game because another build passed its held click** (#635, #642, #655, #659: GetComponentDataIndex, BaseParallelStrip, "EmergencyCleanupRC() for action class action-modulebuilder", in UI::ModuleBuilder::Step): while a build of the module editor is held, every other world build given to the engine through the interface's command list (another player's replay, a mod's window, another held build of this player released), or given less than a second before the click, makes the tool let its station go at its next read (its "no construction" state, the 0.7.11 guard's places), and the chat says so. The held build itself goes its usual way (its step, RESTALE). A tool nobody builds around keeps its station click after click. On the builds with a list of tool sites only (40464; none on a build found by signatures). MPFEVER_NOMODGUARD2=1: off, as in 0.9.11. | 0.9.12 | native/mb_guard2.h, Mg2NoteBuild / Mg2LetGo, ModuleBuilderGuard464; G.mbStale, H.mb_stale | test_modguard2_0912.py |

## docs/CHANGELOG.txt, under "0.9.12 - (in progress)"

  - FIX (#635, #642, #655, #659): the game stopped in the station module editor ("GetComponentDataIndex: Assertion 'it !=
    components.end()' failed", BaseParallelStrip, 4 reports on 0.9.11, two of them on games without any mod). A click in the
    module window is held until its step like every tool's build; when another build went to the engine meanwhile (the
    player's own bulldozer released just then, another player's station, signal or street), the tool's next look at its
    station read track strips that were gone. The native module now counts the builds given to the engine while a click of
    the module editor is held (and the one given less than a second before it): the tool then lets its station go, as it
    does since 0.7.11 when the station itself is gone, and the chat tells the player to select the station again. The held
    click itself is applied or left out as before. Nothing changes while nobody else builds. MPFEVER_NOMODGUARD2=1: off.

## What is NOT verified (no game was started)

- That letting the station go (-1 at +0x4b0) while the tool's own build is still held is accepted by the tool when the
  build's answer comes back (the 0.7.11 guard uses the same state, but for a tool with nothing pending).
- That Step's early exit on "no construction" really comes before the read that crashed (0x741abe is inside Step,
  0x73eb50..0x743800, and the guarded read is at Step's start, 0x73ebd0: checked on the executable, not run).
- That another player's replays reach the engine through CommandList::Add with the world-build kind (they are sent with
  api.cmd.sendCommand from the interface's script: expected, not traced here).
- How often the tool lets go in a busy session: any build of any player anywhere counts (the entities a build touches are
  not known in the native module). Follow-up if it annoys: count only builds near the station.

## In-game validation (two games, autotest kit from a full build.bat)

1. Log line at start (native.log): "module builder guard: 4 of 4 reads of its construction checked (40464...)".
2. Manual, 2 games (tools\two_games.ps1 -KeepOpen 900, a save with a modular station, shared company):
   player A opens the station's module window and clicks a module; within the second player B places a signal on a
   track of that station (the #659 order), then B rebuilds a module of the same station while the session is paused and A
   clicks a module (the #642 order). Expected: no crash; native.log of A "module builder: another build went to the
   engine while its click (held build N) waits for its step"; mod.log "native build N (module editor): ..."; the chat line;
   A's station deselected; A can select it again and edit; both games in sync ("lua: clean").
3. Same with MPFEVER_NOMODGUARD2=1 on A: the 0.9.11 behaviour (the crash should come back: that proves the repro).
4. Control: A alone clicks 10 modules in a row while B builds nothing: the station stays selected, no "mbstale" line.
