# Notes of the launcher fixes for 0.9.12 (branch fix0912-launcher)

To merge by hand into docs/REGRESSIONS.md and docs/CHANGELOG.txt (not edited on this branch). Delete this file after the merge.

## docs/REGRESSIONS.md, table "Behaviours that must stay"

| A **mod of the savegame a player turned off for themselves** (a personal mod left out of that game's loads) is loaded again on that game for the rest of the session once the loads are proven apart (every game's "loadDigest" a measure, and they differ) and a game's personal mods name a mod left out: the host says so in the chat and sends "plandropsoff"; the player's next load plans lose the "drop" lines of the mods that PC has (a mod it does not have stays left out, "add" lines are the 0.9.8 fallback's). The choice on the Multiplayer page is not changed, and a personal mod is still not compared with the host's before that (#645, #648). MPFEVER_NOPERSONALOFF=1: told only, as in 0.9.11. | 0.9.12 | MainForm.OnLoadSplit, LoadSplitDrops, PlanWithoutDrops, "plandropsoff" | test_personaloff0912.py, selftest RunPersonalOff0912 |
| **"The games loaded the savegame differently"** is said (and the players' own personal mods left out, planaddsoff) only when every game measured its load ("step/digest") and the measures differ: "off" against "absent", or a measure against either, is no alarm (#647, #583, #638, #644). MPFEVER_LOADCHKSTRICT=1: any two different texts, as before. | 0.9.8 / 0.9.12 | MainForm.LoadSplitProven, OnSyncHash | test_loadchk0912.py, selftest RunLoadChk0912 |

## docs/CHANGELOG.txt, section 0.9.12

- A mod of the savegame that one player had turned off for themselves made that player's game load the savegame differently:
  the games resynchronised every few minutes, the whole evening (#645, #648). MPFever now says so in the chat and loads that
  mod again on that player's game at the next resynchronisation of the session. (MPFEVER_NOPERSONALOFF=1: told only.)
- The chat no longer says "the games loaded the savegame differently" when no game had measured its load: it was a false alarm
  on games that stayed in sync (#647). (MPFEVER_LOADCHKSTRICT=1: as before.)

## Not verified in a game

- Nothing here was run in a real session. The behaviour is covered by the self-test (pure functions) and the wiring by the two
  Python tests.
- The mod loaded again is only loaded at the NEXT load (the next resynchronisation, which the split itself brings within
  minutes): no reload is forced at once.
- A player who joins after "plandropsoff" was sent does not get it (same as "planaddsoff" since 0.9.8): the next split tells
  it again (loadSplitTold is reset at every load).
- Whether the game really loads a mod that is "off" in MPFever's personal list once its drop line is gone: expected (the drop
  line is what leaves it out, mpfever_auto.lua), not checked in game.

## How to check in a real lobby (2 PCs or the autotest's two games)

1. P2: host a savegame that uses a script mod creating something at load (grid_build_menu in #648). On the second PC, on the
   Multiplayer page, take that mod for personal and turn it off; join. Expected: the client's launcher logs
   "personal mods: drop <mod>"; at the first check the chat says the loads differ, then the new line "a player had turned a mod
   of the savegame off..."; at the next resynchronisation the client's log says "Mods of the savegame turned off here, loaded
   again for this session: <mod>", its load_mods.txt has no drop line for it, and the (diagnostic) loadDigest line is gone.
   With MPFEVER_NOPERSONALOFF=1 on the host: only the first message, and the split repeats.
2. P3: start any session where a game has no native_load.txt at the first check (in #647: the host's first check after romol
   joined, loadDigest off / absent). Expected: the log may show "(diagnostic) loadDigest: A=off | B=absent" but no chat message
   and no "planaddsoff". With MPFEVER_LOADCHKSTRICT=1 on the host: the old message.
