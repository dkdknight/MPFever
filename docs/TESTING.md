# Testing MPFever

## Without the game

`python tests\run_all.py --exe launcher\bin\Release\MPFever.exe` runs every test that needs no game (see the README's Tests
section). It needs Python 3 and lupa (`pip install lupa`). `build.bat` and the CI run it; one failure fails the run.

## Two games on one PC

`MPFever.exe --autotest <savegame>` starts a host game and a client game on the same PC, joins them, runs scenarios, compares
the two games and writes `autotest_result.txt` next to `MPFever.exe`. It is the only way to check a change in real games
without a second PC.

`tools\two_games.ps1` wraps it:

```powershell
tools\two_games.ps1 -Package <folder with MPFever.exe> -Save <a .sav file> -Scenario ownertest -Env @{ MPFEVER_COMPANIES = 'separate' }
```

- **One copy of the game per Steam account.** Stop any other game or dedicated server on the account first.
- **The savegame** is copied into the game's save folder as `zz-two-games` and removed at the end; the autotest finds a
  savegame by its name there (a name with accents hangs its loader).
- **The game folder.** The package puts its own `winhttp.dll` and `mpfever_path.txt` into the game's folder; the script saves
  them before and puts them back at the end.
- **Keeping the games open for a person.** `-KeepOpen <seconds>` runs the launcher's `soak` scenario after yours: both games
  stay open that long, for someone to click through a feature or take screenshots. Without it, the launcher closes both games
  at the end of the scenarios.
- **The scenario's time.** The launcher gives a scenario played by both games 300 s, then writes `TIMEOUT` and goes on;
  `MPFEVER_SCENARIO_SECONDS` (10 to 86400) changes that.
- **The logs** of each game: `%TEMP%\mpfever\Host-<time>-<id>` and `Client-<time>-<id>` (`mod.log`: the simulation's half;
  `ui_mod.log`: the interface's).

## Scenarios

The scenarios and the diagnostic probes are in `mod\mpfever_1\content\mpfever_autotest.lua` (`H.<name> = function(from, p)`).
A player's game never loads that file: the bridge loads it at the first message it has no handler for (`G.loadAutotest`). They
use the bridge's own locals, which the bridge hands them by name when it loads the file; a new scenario that needs another one
adds it to `G.loadAutotest`'s list.

- `MPFEVER_SCENARIO=<a,b,...>`: the scenarios, in order. `MPFEVER_TOGETHER=1`: each scenario played by both games at once.
- `MPFEVER_COMPANIES=separate` and `MPFEVER_COAUTO=1`: one company per player, made at the start.
- A scenario's own settings are read from the environment of the games (for example `ownertest`: `MPFEVER_OWNERGRANT`,
  `MPFEVER_OWNERWATCH`).
