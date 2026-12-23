# NOTES-townpen (branch fix0913-townpen) — #658, "cause B" of PLAN-1.0

Task: find the build(s) the two games' towns counted differently in #658 (town 7: 0.0035 / 0.0181), explain it in the bridge, fix it.

## Result: cause B does not exist as written. No build was counted differently.

Logs read: `release/reports/658/x/session/Samu-215650-a9d150/` (host) and `.../players/Holzi/session/Holzi-215930-b5b415/` (client, clock +3 min 12 s).

1. **Every build of the session, both games.** The "build stats t=..." line is written on each game for each proposal it applies
   (builder and replay). Host 277 lines, client 282. Compared as (game time, terrain alignment added/removed, auto removal,
   removed, town buildings), in order: **the same builds, the same numbers, the same order**. The only one-sided lines are
   11 builds whose numbers are all 0 (3 before the client joined, 2 at t=110510000/110517800, 6 signals Holzi#1:128-133 at
   t=112067800 that the host replays "as a script's build": the builder's own numbers are 0 too, nothing to count).
   In the paused window t=112058600..112067800: 82 builds on the host, 82 + those 6 on the client. No "TOWN STATS DIFFER",
   no build applied twice, none refused on one side only.
2. **The gap of town 7 (0.003519 / 0.018087) is two moments of one pause.** `sdump_ring_<n>.txt` slots are each game's own
   count, not the check's number. Host ring 5 and client ring 11 both read t=112067800 (the pause), but are 6 builds apart.
   The rings of the same slot (4, 5, 6, 7, 8) are **identical on the two games for every town line**. Town 7's
   TerrainModification over the pause, on both games: 0.002979 → 0.003292 → 0.003519 → 0.004108 → 0.017881 (→ 0.017889 →
   0.018087 on the client, whose ring goes further). Each step is one build's (al + ar) x 2.5e-7 (config
   impactPerTerrainAlignmentVolume*): +1252.03 m3 = the build of 22:55:09 (client clock), +909.57 = 22:55:19, +2355.83 =
   22:55:34/35; town 18's last step +1088.56 = the build of 22:58:10. Builds both games applied.
3. **Check 149** (t=112067800: money, script:towns, stations 448/449, town buildings 9378/9377) is a check taken while a
   paused build was applied on one game and not yet on the other; checks 150-170 are equal again.
4. **The last drift (checks 171-175, reload of 22:56)** read with the new line on the two `sdump_drift_1.txt` (check 175):
   towns penalties 1704287369 on both; **happiness 1081363485 / 160791457**; other ratings and the rest equal; town
   buildings 9376 equal; **persons 17254/2120189800 against 17254/2929525280**. 14 persons have other destinations; their
   `lastDestinationUpdate` are 112069200..112076400, i.e. 1.4 s to 8.6 s of game time after the pause ended (112067800).
   The first ones, at 112069200: the one place at building 77767 went to person 210252 on the host and to person 224800 on
   the client; at 112069600 person 171685 took 179583 on the host, 152340 on the client; the place at 144311 went to 226384
   (host, 112070400) or 180162 (client, 112069600). The happiness of towns 16 and 7 followed (0.9456360 / 0.9455209,
   0.9989527 / 0.9989534). The native rings of that check (3 898 common steps) have the same entity additions and removals
   until the last 9 steps: no entity was made or freed otherwise, the persons chose otherwise.
   → the cause is in the engine's choice of destinations after town buildings were demolished in a pause (32 town buildings demolished
   in that pause), **not in the bridge's town statistics**. Not found further from the logs.
5. **The earlier towns drifts** (checks 20-23 at 22:04, 46-49 at 22:13, 87-90 at 22:29): no dump left (three slots, the
   last drift only). From mod.log: the builds before each have the same numbers on both games (check 20 comes 400 ms after
   Holzi#1:6, a station edit that removed 3 houses, al 1360.964 ar 110.909 tr 0.235 "as the builder's"; check 46 after two
   street changes without houses, 81 376 and 20 573 of costs; check 87 with no build nor journal action in the 26 s before). Which part of the
   towns' state went apart cannot be told. What the bridge does not compare: the demolished share of a district
   (DemolishedTownBuilding, from `proposal.old2new`) and the trees a construction adds. Not shown wrong anywhere (townburst
   of 12-23 02:42: same lines on both games with DemolishedTownBuilding penalties and street upgrades that move houses).

## What I changed (no fix of the towns: nothing to fix there)

- `mod/mpfever_1/content/mpfever_bridge.script.lua`: `SDUMP.parts(dump)` and one line of mod.log at each **forced** check
  (the checks after a difference, the same on every game): `drift parts check <n> t=<t>: towns penalties <d> | happiness <d>
  | other ratings <d> | rest <d> ; persons <n>/<d> ; town buildings <n>/<d> ; penalties by town 1:xxxx ... ; happiness by
  town 1:xxxx ...`. Order-free digests of the dump's own lines; reads nothing of the game; changes no hash, no message.
  Switch: `MPFEVER_DRIFTPARTS=0` (no line). With it a report says for **every** drift of a session whether the towns'
  penalties, the happiness or the persons went apart, which #658 could not tell for 4 drifts of 5.
- `mod/mpfever_1/content/mpfever_autotest.lua`, `H.townburst`:
  - no `MPFEVER_TOWNBURST_PI`: the builds already are a tool's (`G.wbp(P, ctx, false, true)`, playerInitiated true) and the
    towns do count them (run of 12-23 02:42: town 2 score 0.3599 with DemolishedTownBuilding, TerrainModification, Trees;
    "town stats of build Host:1 as the builder's" on the other game). A switch would do nothing.
  - `TOWNBURST1 town` lines: the towns at the burst's end (3 s after the other game's last build), before the soak's
    recovery of the reputation;
  - result line `TOWNBURST towns: a of n under a score of 1 before, b at the burst's end, c after the soak; the burst changed
    k town(s)' line, the soak j` — with "(THE BURST DID NOT REACH THE TOWNS)" when k = 0;
  - `TOWNBURST persons <n> digest <d>` at the end and `townburst_persons.txt` in the session's folder (one sorted line a
    person: destinations, place, last destination update), `MPFEVER_TOWNBURST_PERSONS=0`: not. The persons are what #658's
    last drift was; the hash checks read an eighth of them a check.
- `tests/test_driftparts0913.py` (25 checks).

## Proposed CHANGELOG entry (0.9.13)

    - Diagnostic (#658): each check that follows a difference now writes one line "drift parts check <n> ..." in mod.log, on
      every game: order-free digests of the towns' penalties, of the people's happiness, of the other ratings, of the rest of
      the towns' state, of the persons and of the town buildings, and one short digest per town. A report now tells for every
      drift of a session which part went apart (only the last drift's dump is kept). MPFEVER_DRIFTPARTS=0: no line.
      The report of #658 read again: the two games counted every build alike (277 builds, same numbers, same order); the
      towns' penalties never differed (two dumps of one game time, six paused builds apart, had been compared); the last
      reload came from persons that took other destinations after houses were demolished in a pause. No change of the towns'
      statistics.
    - Autotest "townburst": the towns' lines at the burst's end too (TOWNBURST1), a count line that says when the burst did
      not reach the towns, the persons' destinations (digest + townburst_persons.txt, MPFEVER_TOWNBURST_PERSONS=0).

## Proposed REGRESSIONS row

| 0.9.13 | "drift parts" line at forced checks (#658) | One more log line per forced check, made from the dump's lines already built: no game call, no hash, no message. Must stay order-free and must not read the game (a diagnostic that costs a check's time holds every game: 0.7.13 persons dumps). | tests/test_driftparts0913.py | MPFEVER_DRIFTPARTS=0 |

(No row for the towns: nothing changed there. The rule of #194 stands: do not hide a difference from the towns.)

## How to run the scenario

From a kit (copy of release/dist/MPFever), through the terminal tool, lock pc-jeux taken:

    MPFEVER_SCENARIO=townburst MPFEVER_TOGETHER=1 MPFEVER_TOWNBURST_N=30 MPFEVER_TOWNBURST_KINDS=h MPFEVER_TOWNBURST_SOAK=120
    MPFever.exe --autotest "Test Leawood"

(`KINDS=h`: houses only, as the 32 demolitions in the pause of #658; a big save with many persons: Test Leawood rather
than Test Gameplay.) Then compare on the two games: the `TOWNBURST1 town` and `TOWNBURST town` lines, the
`TOWNBURST persons` line, and `townburst_persons.txt` (diff: the persons whose destinations differ, with their update times).
A drift shows as a `drift parts check` line on each game.

## Not verified

- Nothing was run in the game (no launch allowed): the new lines are checked by the test on made-up dumps and on the two
  real dumps of #658 (check 175), the scenario's additions only compile.
- Why the persons choose otherwise is not known. Leads, none proven: the order in which the engine serves the persons that
  wait for a place after a demolition (the host never reloads at a resynchronisation, the client does: lists in another
  order); "platform candidates / platform visit / vehicles at stop" order fixes are OFF on 40464 (not ported), "decision
  flags" not ported either.
- The first four drifts of #658 stay unexplained (no dump).
- PLAN-1.0's cause B should be rewritten: "persons' destinations after paused demolitions (people_happiness follows)";
  the happiness quantisation of 0.9.12 (MPFEVER_HAPPINESSQ) hides the rating's last digits but not persons gone elsewhere.
