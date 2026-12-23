# NOTES-diag (branch fix0913-diag) — reports that can always be read

Source: `release/reports/_stats1222/PROJECTION-0912.md`, 11 of 38 resyncs "inconnu": 5 with the host's logs only, 6 with no
drift file of both sides.

## 1. Why the 5 reports held the host's logs only

The 5 resyncs are in 2 reports: **#637** (Tali, resyncs 1, 2, 4) and **#641** (nicoh, resyncs 3, 4). Both report.txt say
`Report made ... after a crash of the game` and `session left when the game closed`; the launcher logs show the order:

    16:20:05.630 The game closed: MPFever leaves the session.
    16:20:05.765 Transport Fever 3 crashed (a crash dump was written).

`LeaveOnGameExit` closes the relay and every connection BEFORE the crash question and `Report(true)`. `GatherOthers` then finds
neither a relay nor a client (`isHost` false, `c` null), returns nothing and writes no note: the report silently holds one
side. Not a timeout, not a size cap, not a version mismatch. The same holds for a player whose game crashed (#263, already
half covered by the 0.8.4 "game_crashed" notice) and for anybody who makes the report after leaving.

## 2. What changed

- **launcher/DriftShare.cs (new)**, `ReportShare.cs`, `MainForm.cs`: when the host names a check to keep it broadcasts
  `drift_req {check}`; each player's MPFever waits for its game's files of that check (60 s at most), zips them (text cleaned
  as in a report, 8 MB at most, `left.txt` names what did not fit) and sends `drift_bin` parts to the host; the host sends
  its own to every player. Stored in the session folder: `players_drift/<name>/c<check>/` (first check + last 3 per player),
  which `Reporter.Collect` takes with the folder. A report made with the session left now says so in `players.txt` and names
  the drift files it holds. Switch `MPFEVER_DRIFTSHARE=0` (also off with `reportshare=0` / `MPFEVER_REPORTSHARE=0`).
- **The same check on every game**: `MainForm.DriftKeepField` adds `dkeep=1/0` to the forced "hash" messages (1: first forced
  check of a run of differing checks, or first after a resynchronisation). The mod (`SDUMP.keepDrift`) writes the kept one as
  `sdump_drift_c<check>.txt` (+ `sdump_epochs_c<check>.txt`), no slot, no "first"; budget in `SDUMP.keepBudget`: the session's
  first + the last 3 (`MPFEVER_DRIFTKEEPN=4`), list in `sdump_drift_kept.txt` (outlives a reload). Size: a dump is 4-5 MB on a
  middle-sized world (Leawood: 5.0 MB, 1.0 MB zipped) -> 20 MB on disk, 4 MB in a report at most. Switch `MPFEVER_DRIFTSAME=0`
  (launcher: nothing said; mod: ignores dkeep) = slots as before. An older host (no dkeep) = slots as before.
- **ids_<check>.txt** (`SDUMP.idsOf / idLine / idsWrite / idsPoll`): once the native module's `drift_<check>_ops.txt` is whole
  (polled from the script's update, 30 s at most), one line per entity: those made/removed outside the systems ("-") and the
  game scripts' of the whole ring, the systems' own of the last 300 steps (`MPFEVER_IDSSTEPS`), 4000 at most
  (`MPFEVER_IDSMAX`); components among 31 telling ones, name, construction file, place, model, line, owner, last ops. Read
  calls only. Switch `MPFEVER_IDS=0`. `Reporter.DriftDump` / `EarlierFile` take `ids_*`; `tools/drift_diff.py` prints
  "A +318702 is: ..." for the entities of one game only.
- No hash, no command, nothing the games apply is changed. The native module is not touched (it still keeps the rings of the
  first check since the load + the last 3: with the host naming the checks these are the same checks on every game).

## 3. Tests

- `tests/test_driftsame0913.py` (21 checks, lupa: two games with different own counts write the same file; budget; reload)
- `tests/test_driftids0913.py` (25 checks, lupa with a made-up engine)
- `tests/test_driftshare0913.py` (15 checks, wiring) + `MPFever.exe --selftest` "drift share" block (pack, redaction, budget,
  refused names `../`, sub-folders, other extensions, first + last 3, the note, the order of DriftKeepField)
- `python tests/test_lang.py`: no new text to translate (the two log lines are English-only diagnostic lines).

## 4. Not verified (no game was started)

- Nothing was run in a game: that `api.engine.entityExists/getComponent` answer for every id of the ring inside `update`
  without an error line, the real cost of ids_<check>.txt (offline: 0.16 s to parse a 2.8 MB ring, 2878 entities; the
  component reads come on top, the cost is in mod.log "entities named in ids_N.txt in X s"), `os.remove` in the game's Lua
  (fallback: the file is emptied).
- The transfer between two real MPFevers during a resynchronisation (the parts travel while the savegame does): selftest
  covers pack/store only, not the wire. First 2-game autotest with a provoked drift should show in both launcher logs
  "drift diagnostic: the files of check N received from <name>" and `players_drift/` in both session folders.
- A dedicated server as host (DriftShareDir falls back to the first game folder).
- The 6 resyncs "no drift file of both sides" (#644 r2, #657 r1 r2, #658 r1 r2 r4): items 2 and 3 answer them by design
  (same check, kept per resync cycle, sent to the other PC); not replayed on those reports.
- Earlier sessions (`session-earlier/`) take top-level files only: `players_drift/` of an earlier session folder is not in a
  report.

## CHANGELOG entries (0.9.13)

  - DIAGNOSTIC (reports with one side only, #637 #641): 5 of the 38 resynchronisations of the 0.9.11 reports could not be read
    because the report held the host's logs only. Both were made after a crash of the host's game: MPFever leaves the session
    when the game closes, then makes the report, and had nobody left to ask (and said nothing). The files of a kept drift now
    travel when the drift is kept: every MPFever sends its game's files of that check to the others (8 MB at most, personal
    data taken out), kept in the session folder (players_drift\<name>\c<check>\, the first check and the last 3 of each
    player) and taken by any later report; a report made with the session left says so in players.txt. MPFEVER_DRIFTSHARE=0
    (or reportshare=0): not sent.
  - DIAGNOSTIC (the same check kept on every game): which check's dump was kept, in which slot, and which was "the first" was
    each game's own count, started again by a reload (night of 12-23: host first = check 23, client = check 22, check 16 on
    neither). The host now names the check in its "hash" message (the first of every run of differing checks and the first
    after a resynchronisation); every game writes it as sdump_drift_c<check>.txt, the session's first and the last 3 kept
    (MPFEVER_DRIFTKEEPN, about 20 MB on the disk, 4 MB in a report). MPFEVER_DRIFTSAME=0: the three slots as before.
  - DIAGNOSTIC (what an entity of the rings is, #150): ids_<check>.txt next to drift_<check>_ops.txt names the entities made or
    removed outside the engine's systems and by the game scripts ("-" until now): components, name, construction file, model,
    line, place. tools/drift_diff.py prints it for the entities one game alone has. MPFEVER_IDS=0: not written.

## REGRESSIONS rows (Behaviours that must stay)

| **The drift files of a kept check go to every PC when the drift is kept** (`drift_req` with the host's "hash", `drift_bin` parts, stored in `players_drift/<name>/c<check>/`, first + last 3, 8 MB a check, cleaned text; a report made after the session was left says so in players.txt). `MPFEVER_DRIFTSHARE=0` | 0.9.13 | `launcher/DriftShare.cs`, `ReportShare.cs` (OnReportMessage, OnHostReportMessage, ReportOnce), `MainForm.RequestHash` | `tests/test_driftshare0913.py`, selftest "drift share" |
| **Every game keeps the dump of the check the host names** (`dkeep` in the forced "hash" message: first of a run, first after a resynchronisation; `sdump_drift_c<check>.txt`, session's first + last 3, list in `sdump_drift_kept.txt`; no dkeep = the three slots). `MPFEVER_DRIFTSAME=0`, `MPFEVER_DRIFTKEEPN` | 0.9.13 | `MainForm.DriftKeepField`, bridge `SDUMP.keepDrift` / `keepBudget` / `keepList`, simHash (`SDUMP.keepAsk`) | `tests/test_driftsame0913.py`, selftest |
| **`ids_<check>.txt` names the entities of a kept drift's ring** ("-" and game scripts' of the whole ring, systems' own of the last 300 steps; read calls only, from the script's update once the native file is whole; in the reports). `MPFEVER_IDS=0`, `MPFEVER_IDSMAX`, `MPFEVER_IDSSTEPS` | 0.9.13 | bridge `SDUMP.idsOf` / `idLine` / `idsWrite` / `idsPoll`, `Reporter.DriftDump` / `EarlierFile`, `tools/drift_diff.py` | `tests/test_driftids0913.py` |

## Merge hints

- No edit of `launcher/lang.json`, none of `G.AUTOTEST_KINDS`, none of `docs/`.
- Bridge edits are in the SDUMP block (lines ~236-420 and the forced-check lines of simHash), the two `SDUMP.forceWorld = a.world`
  lines and one line at the top of `update`: nothing near captureNativeBuild / the same-step code.
- Existing tests that read `SDUMP.keepDrift` text still pass (signature and the slot lines unchanged).
