# fix0913-flood: notes for the merge (delete after merging)

Branch `fix0913-flood` (worktree MPFever-wt-flood), from main decf3f1. Nothing was run in the game.

## Proposed CHANGELOG entry (next version)

  - FIX (#657, CF and Domenik, 111 mods): the MI2N pack's destination signs colour every vehicle about 40 times a second. A
    vehicle has no colour a script can set, so every game skipped every one of these commands, but each was still stamped,
    relayed, skipped and written down on every game: 146,907 commands in two hours, 125,000 lines in each game's mod.log, a
    58 MB launcher log, "refused 249,576" in the report. The host no longer ships a mod's colour for an entity that has no
    colour to set (one in 10 minutes of game time still goes, as the proof); a mod's command skipped on every game is said 3
    times, then once in 500, and counted apart from the refusals ("mod commands skipped on every game" in the report's
    header); the launcher writes a mod's first 20 actions, then one in 500. What the games apply is unchanged.
    MPFEVER_MODNOTARGET=0: every command shipped; MPFEVER_MODSKIPLOG=1: every line and one refusal each, as before.

## Proposed docs/REGRESSIONS.md row ("Behaviours that must stay")

| A **simulation mod's command that every game skips** (tok "mod": a colour or a name on an entity without one the scripts can set, a line update on something that is no line) changes no game and is not a refusal: said 3 times per mod and command then once in 500 (C.modSkipNote), told to the launcher by the lot ("act_modskip", counted apart in the report's header), and a mod's COLOUR on an entity that exists on the host's game without a readable Color component is shipped once per 10 minutes of game time only (G.modNoTarget; only the host ships a mod's commands, so one not shipped is applied nowhere, as its skip was). A player's or a game script's command, a skip with a DESYNC reason, an entity with a colour, a missing entity: as before. MPFEVER_MODNOTARGET=0 / MPFEVER_MODSKIPLOG=1: as in 0.9.12. | 0.9.13 | C.modSkipNote, G.reportResult, G.modNoTarget; MainForm "act_modskip", ModActLogged, ModSkippedText | test_modflood0913.py, selftest RunModFlood0913 |

## Is the flood a drift source? Not that the logs show

- Both games skipped the SAME commands: 116,196 distinct "action CF:<n> makeEntitySetColorCmd SKIPPED" lines on Domenik's game,
  every one of them also on CF's (0 on Domenik's only). CF's has 1,547 more: commands stamped across the 6 loads of the
  session ("N action(s) of the savegame's session past their time, not applied" on the reloaded game), applied on no game.
- No makeEntitySetColorCmd was APPLIED on either game: every line with that command is a skip, the host's "mod command #n"
  shipping line, or the client's "dropped here, the host's game sends it". So no colour landed on one game only.
- The skip is decided by `api.engine.getComponent(entity, COLOR)`, nil for a vehicle on every game (a vehicle's Color
  component is not readable by scripts, see the 0.7.13 note in executeActionOnce): no local input.
- The drift rings of the three "vehicles" resyncs show identical entity operations on both games (triage of #657): the
  commands made no entity operation.
- Not excluded: an indirect effect of the load itself (40 stamped actions a second through the lockstep, each game standing
  a little at their steps), which the logs kept cannot show. After this change the load is gone, so a session of the same
  players on the next version answers it.

## Found on the way (NOT changed: it would change what the games apply)

- A simulation mod's colour on a VEHICLE never applies in a session: the mod path of executeActionOnce asks for a readable
  COLOR component (which a vehicle never has), while a player's or a game script's colour uses C.notColourable since 0.7.13
  (skipped only on what surely has no colour). So the MI2N signs' colours do nothing in multiplayer. Letting them through
  (C.notColourable on the mod path too) would apply 40 colour commands a second on every game: to decide separately.

## Not verified without the game

- That api.engine.getComponent(vehicle, COLOR) is nil in the interface half's state as it is in the simulation's (same API;
  the name check of G.modSkip reads NAME there the same way). If it were not nil there, nothing changes (shipped as before).
- The launcher's "act_modskip" end to end (the bridge's `send` reaching HandleMsg's switch from the host's game and from a
  client): the wiring is tested by text, the counting by the selftest.
- On a dedicated server (no host game) every client's lots are added up: the header's count is then N times the real one.
- The remainder of a lot (fewer than 200 skips in the last minute before the session ends) is not told to the launcher.
