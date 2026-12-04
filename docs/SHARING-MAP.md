# Sharing between companies: map of what exists (branch feature/sharing-system, from upstream 0.9.7)

Read-only survey, no code changed. Files are in `mod/mpfever_1/content/`.

## 1. The ownership guard (what is refused)

- `mpfever_bridge.script.lua` ~1358-1400: in "separate" mode (`R.CO.mode == "separate"`), every replayed action `a` with a company
  `a.co` is checked, the same on every game, **in the simulation** (so it cannot make games differ).
- `mpfever_common.lua:2467` `C.OWNER_ARGS`: the fixed list of commands and the argument positions that carry an entity:
  vehicle sell / set line / send to depot / reverse / replace / stop / manual departure / try to depart / modifiers,
  vehicle buy (arg 2 = depot), line update / destroy, entity set name / colour.
- Owner = `R.ownerOf(e)` (`mpfever_refs.lua:763`): the PLAYER_OWNED component, else the first station of a STATION_GROUP.
  Nothing owned (town streets) = everyone's.
- The only exception: `makeVehicleBuyCmd` (arg 2) and `makeVehicleSendToDepotCmd` (arg 3) go through `E.depotUse` and can pass
  with a toll. Every other command on another company's entity is refused, naming its owner. `MPFEVER_NOOWNERGUARD=1` = all off.
- Not in the list: construction proposals (build / demolish of stations, depots, tracks, roads). Their owner rules live elsewhere
  (territories in `mpfever_feat_territory.lua`, open-network tools in the bridge: `G.openNet`). Still to trace.

## 2. The rules that already exist (`mpfever_eco.lua`, state in the savegame registry `reg`)

| Object | Function | Setting storage | Values |
|---|---|---|---|
| Tracks | `E.trackRule` (890) | `reg.track[co]` | private / open / toll per passage |
| Roads | `E.roadRule` (904) | `reg.road[co]` | private / open |
| Depots | `E.depotRule` (925), `E.depotCoRule` (915), `E.depotUse` (1214) | `reg.depots[key]`, `reg.depotCo[co]` | private / open / toll |
| Stations and stops | `E.stationRule` (961), `E.stopRule` (937), `E.stopFee` (983) | `reg.stationRule[key]`, `reg.stops[co]`, `reg.shares[key]` | private / open / toll per stop |
| Everything | `E.sharingOff` (884) | `reg.rules.share == false` | the host turns all rules off: open and free |

Defaults: open and free (`E.OPEN_DEFAULT`, `MPFEVER_OPENDEFAULT=0` = old behaviour). A gone (bankrupt) company's assets are open.
Fees are booked by the bridge (`chargeShares`, `E.tolls`, `E.maintTolls`). Shared maintenance is a native table
(`mpfever_native.cpp` `InstallSharedMaint`, built by `E.maintTable`): a rule of the simulation that must be identical everywhere.

## 3. Trade (`mpfever_feat_trade.lua`)

- Sale of a line (with its stations), station or depot between chiefs, supply contracts (cargo per month, price, penalty).
- State `st.feat.trade` (offers, contracts, news). Events `f_trade_*`, stamped, run at the same step on every game.
- Transfer of ownership reuses the auction's `M.rt.transfer` (and the game's `makeEntitySetPlayerCmd`, see RESEARCH.md:313).
- No lease, no rent, no revocable grant, no vehicle on its own, no tracks for sale.

## 4. Team permissions (`mpfever_feat_perms.lua`)

- Rights letters b build, d bulldoze, v vehicles, l lines, m loans, s speed and pause, **inside one team** (co-op, or several
  players in one company). Budgets and approvals. Nothing between two companies.
- Design lesson to keep: "nothing is ever refused in the simulation": the player's own game refuses before sending (`M.allow`,
  `M.guiVeto`), and the simulation only keeps the data. Here it is the opposite: the owner guard refuses inside the simulation.
  A sharing grant must live in the saved registry and be read by the guard on every game at the same step.

## 5. Where the in-game UI lives

- Feature modules are listed in `mpfever_feat.lua` (`MODULES`), contract in `docs/FEATURES-0.6.md`: options in the lobby,
  events `f_<id>_*`, state `st.feat.<id>`, window tab `M.TAB`, `M.ui(u)` / `M.uiRich(u, m, T)` for the Hub page.
- The Hub (`mpfever_ui.script.lua`): groups Game / My company (Company, **Sharing rules** ~5210, Team, Trade, Stocks) / Competition.
- Object windows: depot and station windows already carry their own setting (`U.depotOpenToMe` 1048, `U.otherLinesAtMine` 2187).
- Lobby options: `mpfever_menu.lua` (~1089, 1760).
- Constraint: `mpfever_bridge.script.lua` is at Lua's limit of 200 top-level locals: add no `local` there, use fields of G/SIM/H/K.

## 6. Warehouses

- No sharing code. Only an auction lot (`E.warehousesOf`, `mpfever_eco.lua:346`) and the edit of a warehouse's goods sent by a
  window of the Drive-in Warehouses mod (`G.uiEdit`, bridge ~8754, 17839). The warehouse itself comes from that mod.
- Cargo access is the station rule (`stationRule`) for stops of lines, not for a warehouse's own loading.

## 7. Candidate design (to decide)

A new feature module `mpfever_feat_share.lua` (option "Grants between companies"), state `st.feat.share`:
`grants = { {id, owner, to, kind = "line"|"station"|"depot"|"warehouse"|"net", key, rights = "u"|"m"|"b", fee, rentPerMonth, untilMonth} }`,
events `f_share_offer / accept / revoke`, a Hub page and a button in each object window, and one hook in the bridge guard:
`if owner ~= a.co and grantAllows(reg, a.fn, e, a.co) then pass`. Monthly rent booked like the trade contracts.

## 8. Traced: building, demolishing and editing on another company's objects

- The decision is the **engine's own owner filter**, not MPFever's guard: `IsOwnedByOtherPlayer(engine, player, entity)`
  (`native/mpfever_native.cpp:5979`, builds 40420 / 40423). The track, street and stop tools ask it for every object they
  snap to, connect to or remove. A true answer = "not yours": the tool refuses.
- MPFever already hooks it (`IsOwnedDetour`, `InstallOpenNet`): for the entities in `open_net.txt` (written by the bridge,
  `G.openNet`, bridge ~23438, sorted entity ids, read by `LoadOpenNet`) it answers false, so another company can *connect* to
  an open track or road. Same idea for stops on other companies' roads (`InstallStopSnap`, `StopSnapAnyOwner`).
- Only the **interface thread** is hooked (`g_mainTid`): the list differs between machines and "every decision of the
  simulation must stay the engine's own". So a company's open network only changes what the tools let a player *propose*.
  What the replayed build does on every game (proposal made with the sender's player) is still the engine's.
- Consequence for grants: the cheapest route is to add the granted entities (a granted line's stops and stations, a granted
  depot, a granted warehouse) to the same list for the grantee. This lets the tools *propose* work on them. **Not known and to
  test with two PCs:** whether the replay on the other game also accepts a build/demolish by a non-owner (the engine's
  simulation may re-check ownership), and what a demolish of a granted object does to the owner's lines.
- Vehicle, line and naming commands are different: they go through `OWNER_ARGS` in the bridge (section 1), so a grant is one
  hook there, read from the saved registry, the same on every game.

## 9. Traced: warehouses

- The warehouse is a construction from the Drive-in Warehouses mod (not in this repo). MPFever only: auctions it
  (`warehousesOf`), replays its goods edit (`G.uiEdit`), and counts the stock around stations (`mpfever_feat_market.lua`).
- Loading and unloading is done by **vehicles at stops of lines**, so it is governed by the station rules (section 2) and by
  the line guard. A foreign company's trucks can stop at an *open* station today; a warehouse that is private refuses them.
- The mod's own owner checks (who may change a warehouse's goods) are in the mod; not readable here. To check on a game:
  open the other company's warehouse window, try the goods edit, read mod.log for "refused on every game".

## 10. Roles (decision of the owner)

The chief grants. Later: roles inside a company (they would extend `mpfever_feat_perms.lua`'s letters, b d v l m s, with
sharing letters, e.g. g = may grant). First version: chief only.

## 11. Measured: baseline of what a non-owner can do (scenario ownertest, 2 games on one PC, 2026-12-01)

`MPFEVER_SCENARIO=ownertest MPFEVER_COMPANIES=separate MPFEVER_COAUTO=1 MPFEVER_TOGETHER=1 MPFever.exe --autotest <save>` on a copy of
a save (company 1: 2 vehicles, 2 lines, 2 stations, 3 depots; company 2 empty). The client (company 2) acts on company 1's objects:

| Attempt by company 2 on company 1's | Result | Who refused |
|---|---|---|
| sell a vehicle | still exists | the bridge's owner guard ("refused on every game: it belongs to company 1") |
| rename a station | name unchanged | the guard |
| destroy a line | still exists | the guard |
| remove a station (script proposal, as a build) | refused "Véhicule encombrant" | the engine, for a vehicle in the way (not an ownership refusal) |
| remove a depot (script proposal, as a build) | **accepted and replayed**: the host's log shows `NATIVE REPLAY Client#1:6 ... engine applied: -nodes 1 -segments 1` | **nobody**: not the guard, not the engine |

Conclusions:
- The simulation does **not** check the owner of a construction a build removes. Only the interface thread's tool filter
  (`IsOwnedByOtherPlayer`, section 8) stops a player from demolishing another company's depot. So a *granted* demolition needs
  no change in the simulation: the grantee's tool only has to be allowed to select the object (the open_net list extended).
- The same fact is a hole: a modified or scripted client can demolish another company's constructions today. The owner guard
  covers commands (section 1), not builds. A sharing system must close it (refuse a build whose removed constructions belong to
  another company with no grant) in the same place it adds the grants, otherwise a grant means nothing.
- The run was flagged DESYNCHRONISE (ages, edges2, nodeConfigs, owners, script:towns): the depot removal's terrain alignment
  differed between the builder and the replay ("TOWN STATS DIFFER"). That is the scenario's build context (checkTerrainAlignment
  set), not ownership; a real tool's build may behave differently. To redo with the context of a tool's build before relying on it.
- The existing trade test (tradetest) ran in sync on the same rig: the rig is reliable.

## 12. Built (branch feature/sharing-system, not yet released)

- `mpfever_feat_share.lua`: the option "grants" (game option, one company per player only). Rights `u` use, `m` manage, `b` build
  (demolish) on a line, station, depot or warehouse, free or for a monthly rent, for a number of months or until taken back. Only
  the owner's chief offers and takes back; only the grantee's chief accepts or gives back. Offers expire after two game months;
  a grant ends with its asset or a company that is gone. State `st.feat.share`, events `f_share_offer|answer|revoke`.
- The guard: `SIM.shareCheck` (bridge) lets a command of C.OWNER_ARGS through when a grant gives the right
  (`M.NEEDS`: set line, buy / send to a depot = `u`; update / destroy a line, rename, recolour = `m`).
- The hole of section 11 is closed: `G.ownerSkip` (a player's native build, as the other games replay it) and the same check in
  `executeActionOnce` (a script build) leave out a build that demolishes another company's construction unless it holds `b` on it.
  Always on in the one company per player mode, with or without the option.
- The page: Hub, My company, "Sharing" (`f_share`): what I gave, what I received (accept, refuse, take back, give back), a form
  (asset, company, rights, rent, length) and the news; the news also go to the chat of the two companies.
- Tests: `tests/test_feat_share.py` (offline, two games), the scenario `H.ownertest` (`MPFEVER_OWNERGRANT=0|1`), translations in
  `launcher/lang.json` (11 languages), `launcher/gameopts.json` regenerated.
- Not done yet: the tools' filter for a grantee's own tools (open_net list), so a granted demolition is by command only; vehicles
  of the owner on a granted line; a station's stop rule when the station is private and the grantee has `u`; roles inside a
  company (the chief grants for now); the rent when the grantee cannot pay (it goes into debt, as the trade module).

## 13. Measured with the sharing system (scenario ownertest, MPFEVER_OWNERGRANT=1, two games on one PC, 2026-12-01)

The host's chief gives company 2: `b` on a depot, `m` on a station, `m` on a line; company 2's chief accepts (the three grants
active on both games, the same state). Then company 2 tries, on company 1's objects:

| Attempt | Result |
|---|---|
| sell a vehicle (no grant) | refused on every game |
| rename the station (`m`) | allowed: the name is now « OWNERTEST » on both games |
| destroy the line (`m`) | allowed by the guard (the command passed; the line was still there 4 s later on both games, with 2 vehicles still assigned to it: the engine refuses to destroy a line that still has vehicles, so this is not the guard) |
| demolish the station (only `m`, not `b`) | refused on the host's game ("a construction to demolish belongs to company 1"); the client's own game built it first, so the client diverges, as a cheating game does |
| demolish the depot (`b`) | allowed and applied on the host's game |

Without any grant (MPFEVER_OWNERGRANT=0) both demolitions are refused on the host's game and the host keeps its two stations and
three depots. A grant ends by itself when its asset is gone (the depot removed, the grant 1 ended "asset").

What the debugging taught (for the next change in this area):
- `state:get()` copies the whole state: a state captured at the top of an update is stale when the events of that update have run.
  The guard asks for a fresh copy only when it has to look at another company's object.
- The simulation's and the interface's Lua states are separate: the guard may run in either, so it reads a fresh state in the
  simulation's and the frame's state in the interface's.
- An autotest that needs options for more than ~25 s must set `G.featTestOpts` (as the other scenarios do), or the session's own
  options (none) come back and turn them off.

## 14. Use right in the access rules, and roles (second round)

- `mpfever_feat_share.lua` `sync` copies the running grants with the right `u` on a station, depot or warehouse into
  `reg.useGrants["<kind>|<key>"][<company>]` after every event and every month (the same on every game, saved with the registry).
- `mpfever_eco.lua` `E.useGranted(reg, kind, key, co)`: `E.stopFee` returns no fee, `E.depotUse` allows with no toll, and the bridge's
  line check (`makeLineCreateCmd` / `makeLineUpdateCmd`) no longer calls a granted station private.
- Not covered: a warehouse is matched by the key of its station group, which `E.warehouseKey` does not give: its `u` right is stored
  but only helps if the two keys agree (to check in game with the Drive-in Warehouses mod). Tracks have no grant kind.
- Roles: the chief and the team leads (`st.feat.perms.lead[key] == company id`, named by the chief in the Team page) give, answer and
  take back grants for their company (`mayAct`). No new right letter: a lead is the existing role.
- Tests: `tests/test_feat_share.py` (registry copy, revoke, leads). Not run in game.

### In game, two games on one PC (2026-12-01, scenario `ownertest`, `MPFEVER_OWNERGRANT=3|2`)

The host's company is made private (every station, every depot), the client's company then copies a host line and buys a vehicle at a
host depot.

| | no grant (3) | `u` on every stop and on the depot (2) |
|---|---|---|
| line through the host's stops | refused ("private") | created (lines 7 -> 8) |
| vehicle bought at the host's depot | refused | bought (vehicles 21 -> 22) |
| the two games | in sync | in sync, nothing refused |

The host's stops include street stops (key `e:...`) and industries' stations; each is its own `station` lot and needs its own grant.
Not run in game: the team leads (offline test only), a warehouse's `u` right.

## 15. Third round (the remaining list)

- **Build guard, constructions only.** `executeActionOnce` and `G.ownerSkip` looked at every entity a build removes. A connection to another company's open track removes (splits) that company's segment: it would have been refused. They now look at constructions only (a station, a depot, a warehouse). Track and street segments of another company are still not guarded against a modified client.
- **Tools of the receiving company.** `G.grantNet` (bridge) lists the entities of the objects other companies gave this company the right to build on (`b`): station groups and their stations, depots and their depot entities, warehouses; and, for a grant on the network (kind `net`), `G.openNet` puts that company in the `open` and `roads` maps, so all its tracks and streets are listed. They go into `open_net.txt`, which the native `IsOwnedByOtherPlayer` hook answers false for, on the interface thread (as for open tracks).
- **Kind `net`.** One lot a company, key `N:<company>`, the right `b` only.
- **A line's key without its name.** `M.normKey`: `L:<name>|<stops>` becomes `L|<stops>`; renaming a line keeps its grants; two lines with the same stops share a grant.
- **The right to use a line is the right to stop at its stops** (`sync` derives `station|<stop>` from the key); a warehouse lot carries its station group (`sg`) for the same reason.
- **Managers.** The chief names members of its company (`f_share_manager`, `s.mgr`) who give, accept and take back rights, as a team lead does; a list of the members on the first tab of the Hub page.
- **Rent.** A month's rent is always charged to the grantee and paid to the owner, the balance allowed to go negative (as loans and contracts do). It used to suspend the right when the grantee's balance was too low; the games' balances differ for a while, so one game could suspend and another pay (review of #544). Old saves: a `g.unpaid` left in one is cleared at the next rent.
- **An object of another company** with an offer or a right for this company on it shows a Sharing button of its own in its window (the game draws no action bar there).
- Tests: `tests/test_feat_share.py` (keys, stops, warehouses, network, managers, a rent always charged, the stamp's margin, a fixed-length grant not cancelled by a new offer), `tests/test_shareguard098.py` (the guard on the bridge's side); `ownertest` mode 1 now also reads the receiving game's `open_net.txt`.


## 16. Review of #544 (2026-12-04): what changed

- **The build guard is judged at the build's own stamp** (`a.at`, game time in ms). A replay is decided by each game's own state: the simulation's fresh copy, or the interface's snapshot of the last guiUpdate (`SIM.stGui`), which can be a few steps behind. A grant that starts or ends between two games' states made one game demolish and another refuse (a resync). Now a grant starts `M.MARGIN_MS` (2000 ms, 10 steps) after the event that accepted it (`g.from`), an ended one stays in `s.gone` with the time it ends at (event time + the margin, kept `M.GONE_MS`), and `M.has(..., at)` answers for the stamp: a game whose state lags by less than the margin answers as the others.
- **`b` is to demolish.** `SIM.buildGuardWhy` (one function for the script path, the native replay and the builder's own game) also refuses a build that adds something while it demolishes another company's construction: a rebuild would make the new construction its builder's and take the asset from its owner (the grant was then dropped as "asset gone").
- **The builder's own game** judges its build at the click (`G.ownerSelfClick`, on the tool's copy of the build, a held build and one released at once alike) and leaves it out before anything is announced, with a chat line to its player: a right that is not there yet (a grant starts a few steps after its acceptance) or any more is a refusal, not a build only this game has that the others refuse and a resynchronisation undoes. Measured: a demolition asked 1.6 s after the acceptance was built on the builder's game alone and the games went apart (conParams, constructions, money, owners, towns).
- **The host's switch.** `MPFEVER_BUILDGUARD=0` is a session setting (the host's lobby, the same on every game); the per-game `MPFEVER_NOBUILDGUARD` is gone. `MPFEVER_NOOWNERGUARD=1` (0.5) still turns off every owner guard. `MPFEVER_SHARELOG=1` adds the diagnostic lines (entity windows, action bars, what a check looked at).
- **A new offer on an asset with a running fixed-length grant is refused** (it cancelled the grant for the owner alone). A grant until taken back is replaced, and the old right ends at the margin.
- **The old combo.** A station's and a depot's "Other companies" list stays while the option `grants` is off (`U.oldShareCombo`), and the sharing page's file is read only while it is on (`U.shareGrantsOn`, from the session's options): a file left by an earlier session is not trusted.
- `G.grantNet` reads every construction of the map: every 3 minutes (and when the grants change) instead of every minute.
- Not changed: `U.shareBarParam` still runs the game's Manage Line / Manage Vehicles `onClick` once per draw to read its target, with `fireEvent` replaced so that nothing fires (the game gives the action bar no entity: the tealdef of `ActionButtonBarParams` has none, and a cache per closure does not hold, the game makes new ones at each draw).


## 17. Measured after the review of #544 (2026-12-04, scenario ownertest, two games on one PC, the `testpkg` savegame: company 1 has 3 depots)

Modes 6, 7 and 8 of `MPFEVER_OWNERGRANT` (in `mpfever_autotest.lua`): the answer to "does using the right `b` leave the games apart?".

| Mode | What it does | Result |
|---|---|---|
| 6 | the host gives `b` on its depot, the client accepts, waits 10 s, demolishes the depot (the rig's scripted build) | built on both games (3 depots, then 2), no refusal; the sync check says DESYNCHRONISED (ages, edges2, money, nodeConfigs, owners, script:towns; 15 desyncs) |
| 7 | the baseline of 6: the host demolishes **its own** depot with the same scripted build, no grant, nobody else involved | the same kinds of differences (ages, edges2, nodeConfigs, owners, script:towns, vehicles; 20 desyncs) |
| 8 | the host offers `b` and the client never answers: it has no right, and demolishes the depot | the client's game refuses its own build (the scripted one is judged at its stamp, `deferredSend`), the host's too: 3 depots on both, SYNCHRONE (0 desyncs). Before the builder judged its own build, the client's game built it alone (2 depots there, 3 on the host) and the games went apart |

So the drift of mode 6 is the one of the rig's scripted depot demolition (its build context: `checkTerrainAlignment` set, "town stats differ" on the replaying game), which the owner's own demolition shows as well; it is not caused by the right, nor by the demolition being another company's. A real tool's demolition (the maintainer's builds go through the tools) is **not measured**: it needs the tool in a window.
Not measured either: the builder's check at the click on a real tool's build (`G.ownerSelfClick`: tested with mocks only, `tests/test_shareguard098.py`), and a game whose state lags by more than the margin (`M.MARGIN_MS`).
