# NOTES-diag2 (branch fix0913-diag2) — after the first game run of 12-23 11:51 (runs/115027-w-driftshare)

## What the run showed

- in.log of both games: `hash Host {["n"]=5,...,["world"]=true,["dkeep"]=1}`, then 8 = 1, 9 = 0, 10 = 0: the launcher's part works.
- mod.log of both games: `check 5 kept (sdump_drift_0.txt, ...)`, the host also kept 9 and 10 (dkeep=0), the client 11, 12, 15:
  the old per-game count. Cause: `H.hash` (GUI state) builds the action it hands to the simulation from 3 fields only
  (`n`, `at`, `world`); `dkeep` was dropped there, so `SDUMP.keepAsk` was always nil. My test loaded `SDUMP.keepDrift` with
  `driftNamed` already set and only checked the two places that READ `a.dkeep`, not the one that builds `a`.
- (2) follows from (1): the zip picks `sdump_drift_c<check>.txt`, which was never written (and the sender waited its 60 s for it).
- (3) `vdump_drift_<check % 8>` was the 0.9.12 naming (8 % 8 = 0), not a slot counter; now the check's number in named mode.

## Changes

- bridge `H.hash`: `dkeep` (1/0 only) carried in both forms of the action (paused and not).
- bridge `SDUMP.vehicles`: `vdump_drift_c<check>.txt` when the host named the check (else `<check % 8>` as in 0.9.12);
  `SDUMP.keepBudget` removes it with its dump.
- `launcher/DriftShare.cs`: the zip takes `vdump_drift_c<check>.txt` (no more `% 8`: a slot could hold another check).
- tests: `test_driftsame0913.py` (+2: H.hash carries dkeep in both forms; vehicles file named and removed),
  `test_driftshare0913.py` (+1: the names picked).

## What to look for at the next run (same scenario)

- both mod.log: `drift diagnostic: check N kept (sdump_drift_cN.txt, the check the host named, the native module's rings asked for)`
  for the SAME N on both games, only for the checks whose hash had `dkeep=1` (5 and 8 in the last run; none for 9, 10...);
  `N vehicle(s) written to vdump_drift_cN.txt`.
- both session folders: `sdump_drift_cN.txt`, `sdump_epochs_cN.txt`, `vdump_drift_cN.txt`, `ids_N.txt`, `sdump_drift_kept.txt`
  (the same list on both); no new `sdump_drift_0/1/2.txt`, no `sdump_drift_first.txt`.
- launcher log: "files of check N sent to the others (about 1 MB)" a few seconds after the check (not 60 s later), and
  "received from <name> (7 files ...)": sdump_drift_cN, drift_N_steps, drift_N_ops, ids_N, vdump_drift_cN, sdump_epochs_cN,
  mod_tail.log (+ left.txt only if something was over the 8 MB cap).
- persons in the kept dump: `~person` lines in sdump_drift_cN.txt on both games (dkeep=1 asks for them), none needed at dkeep=0.
- more than 4 kept checks in one session: the first and the last 3 remain (files of the others gone or empty).

## CHANGELOG (to fold into the existing 0.9.13 "same check kept on every game" entry)

    The vehicles' file of a kept check is named by the check too (vdump_drift_c<check>.txt), and it travels with the dump.

## REGRESSIONS (add to the existing row "Every game keeps the dump of the check the host names")

code: + `H.hash` (carries `dkeep`), `SDUMP.vehicles` (`vdump_drift_c<check>.txt`); test unchanged (`tests/test_driftsame0913.py`).
