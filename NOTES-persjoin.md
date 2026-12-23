# fix0913-persjoin: a host's personal mod the joiner lacks (#645 #648)

## Sequence (report #648, lukas host + Philipp, 0.9.11, two evenings; #645 is the same pair)

1. lukas's savegame has "Grid Build Menu" (grid_build_menu, mod.io 6428725). Its files are interface only, so the host's list
   marks it `ui|auto` (personal, res 0): `host_mods.txt`.
2. Philipp's PC does NOT have the mod (no "ModHubMod was installed ... grid_build_menu" in his game log; the mods table says
   `notfound ... host`). He did not turn it off. `Mods.LoadPlan` writes `drop grid_build_menu` ("persönliche Mods: drop
   grid_build_menu", 14:39:06 and at every reload).
3. His load makes another world. `load_diag_1.txt` of the two games, same step 276179, same 194861 entities:
   - lukas: free-id queue 252, no removal at the load.
   - Philipp: queue 362; `- 2 1191066 110`: 110 entities removed at the load (old ids 2884, 4077, 4319 ... 72238), by caller
     rva 4ffc1c7 on a loader thread.
4. First step after the load (276180): Philipp's `StockListSystem` makes its new entity at a freed number (`+10992`), lukas's
   at a new one. Ids are apart from then on; a reload every 5 minutes, the whole evening, both evenings.
5. No DLC difference (`dlc_drop.txt` empty on both), no other mod difference.

## Cause

Leaving this mod out of one game's load changes the load itself. What in the mod makes the engine remove those 110 entities is
NOT established: the mod is not on this PC and its files were not read. Other personal mods left out or added did not part the
loads in the reports since 0.9.8 (bobdike_achievements_unbound, zhenya_*, auto_line_namer_1 ...: no persistent "loadDigest"
difference), so this is not a general defect of personal mods.

The 0.9.12 fallback (MPFEVER_NOPERSONALOFF) does not apply to this report: it reloads a mod the player TURNED OFF and HAS;
Philipp did not have it, `PlanWithoutDrops` keeps the drop, so with 0.9.12 the loop of #648 would go on (not only the first
resynchronisation). Its chat text ("a player had turned a mod off") is also wrong for this case.

## Change

- `Mods.IsLoadUnsafe(id)`: grid_build_menu (known list) and the mods a session proved. `Mods.Info` gives such a mod a reason
  not to be personal, so: the host's list sends it without the "auto" mark, every player needs it like any mod of the savegame
  (the existing "missing mod" flow gets it), no plan leaves it out, and nobody adds their own copy to a game without it.
  A mod taken for personal by hand (Forced) stays the player's choice.
- Learning: when the loads are proven apart with a mod left out (`OnLoadSplit`), the host notes the left-out ids
  (settings `personal.unsafe`), names them in "plandropsoff" (`ids="-a,-b"`), every player's launcher notes them too, and a
  chat line says the mod counts as a mod of the savegame from the next session. An older launcher ignores the new field.
- Switch: `MPFEVER_PERSONALUNSAFE=0` (nothing is load-unsafe, nothing noted: 0.9.12).
- Limit: for a mod not yet known, the session that proves it still resyncs (the joiner cannot get a mod in the middle of a
  session); the next session is right. With an older host (0.9.12 or before) that still marks the mod "auto", the joiner
  leaves it out as before: the host's list decides.

## Files

- launcher/Mods.cs (Info, LoadUnsafeKnown, LoadUnsafeLearned, IsLoadUnsafe, DroppedIds, LearnLoadUnsafe)
- launcher/MainForm.cs (LoadPersonalMods, "plandropsoff" handler, OnLoadSplit, NoteLoadUnsafe)
- launcher/SelfTest.cs (RunLoadUnsafe0913)
- launcher/lang.json (1 text, 11 languages)
- tests/test_persjoin0913.py

## CHANGELOG entry (section 0.9.13)

  - FIX (#645 #648): a mod with interface files only ("Grid Build Menu") was left out of the game of a player who did not
    have it, and that game then loaded the savegame differently (110 entities removed at the load, every new entity under
    another number): a resynchronisation every 5 minutes. Such a mod is no longer a personal mod: every player loads it, as
    any mod of the savegame. A session that proves another mod of the kind notes it for the next sessions, on every PC, and
    says so. MPFEVER_PERSONALUNSAFE=0: as before.

## REGRESSIONS row (Behaviours that must stay)

| A **mod whose absence changes how the savegame loads is not personal** (grid_build_menu, and the mods a proven load split named: settings personal.unsafe, carried by "plandropsoff"): the host's list sends it without the personal mark, no plan leaves it out or adds it; a mod taken for personal by hand stays so; the other personal mods are left out and added as since 0.5.0, and the 0.9.12 fallbacks (planaddsoff, plandropsoff) stay. MPFEVER_PERSONALUNSAFE=0: as in 0.9.12. | 0.9.13 | Mods.Info, Mods.IsLoadUnsafe, MainForm.NoteLoadUnsafe, OnLoadSplit | test_persjoin0913.py, self-test "0.9.13 mod that changes the load when left out" |

## Not verified

- In a game: nothing was launched. To check: host with grid_build_menu in the savegame, a joiner without it: the joiner's
  mods table must ask for the mod (not "the host's personal mod"), and after the join no "(diagnostic) loadDigest" line.
- That loading the mod on Philipp's game makes the loads alike (inferred: it is the only difference of the two loads).
- Why the engine removes 110 entities without the mod (the mod's files were not read).
- PROJECTION-0912.md says the 0.9.12 fix reloads the mod at the next resync for #648: it does not (mod absent on the PC).
