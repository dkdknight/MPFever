# MPFever and mods

Every player of a session needs **the same mods, in the same version** as the host. MPFever checks it:

- In a lobby, the multiplayer page lists the mods of the host's savegame. The ones to fix come first, in red:
  - **missing**: not installed on your PC (MPFever installs it from the game's Mod Hub);
  - **other version than the host's**: installed, but its files differ from the host's (update it, or ask the host to);
  - **incompatible**: known to break a session.
- In the host's lobby, a player whose mods differ shows as « (different mods) ».
- A player with a missing mod or another version cannot load the host's game. The page says which mods to install or update.

The version is compared from the mod's files (their paths, sizes and the contents of its scripts), found where the game installs mods: mod.io (`C:\Users\Public\mod.io`), the Steam Workshop and your own mods folder. A mod whose folder MPFever cannot find is not compared; the game still says whether it is installed.

**The game's DLCs are not mods but count the same way** (0.6.9): the Deluxe edition's upgrade pack and the pre-order pack put their animals, people and vehicles in the world of the PC that owns them only. Every player needs the same DLCs; the lobby shows a red warning when they differ.

> **TPF3-MP is incompatible with MPFever.** It is another multiplayer mod: turn it off in the mods of the savegame (when loading it) before hosting or joining with MPFever.

## Most mods just work

Vehicles, wagons, trams, buildings, stations, depots, bridges, streets, tracks, assets, maps, sounds and interface mods change nothing by themselves: they work as long as everybody has the same version.

A mod with a **script** can act on the game by itself. In November 2026 we read the scripts of the **83 most downloaded script mods on mod.io** (and of a few others seen in reports) to see what each one does in a session. The list below says what we found. "Checked by reading" means we read its code, not that we played with it for hours; the mods marked **seen working** were also played in sessions.

## The mods we checked

### Work in multiplayer

| Mod | Notes |
|---|---|
| Auto Line Namer | **Seen working** ([Discussion #118](https://github.com/dkdknight/MPFever/discussions/118)). Since 0.4.0 only the host's game renames, and the names apply on every game at the same step ([#58](https://github.com/dkdknight/MPFever/issues/58)). With one company per player, it names the lines of the savegame's first company only. |
| Auto Color Lines | Same as Auto Line Namer for colours. Since 0.7.0 its first sweep of the existing lines (option 3) is sent by one game only. |
| Auto Assign Terminals | Same mechanism for the terminals. If you edit a line while it is being updated, your edit may be undone (on every game alike, no desync). |
| Visual Auto Namer | Same mechanism (names from the host's game). |
| Auto Signals | **Fixed in 0.7.8**. Adds signals after you place one: the mod's build goes to every game and is built on each. From 0.7.1 to 0.7.6 those signals were refused on every game (no desync, but no extra signals). |
| Automatic Signal Spacing, Automatisches Gleisvorfeld | Same as Auto Signals: their signals are built on every game since 0.7.8. The same fix brings back the signals and stops other mods put up by script: Advanced Station Builder's throat signals, Advanced Track Patterns, Bus Loops, Express & Local, Undo!, Town Transit Planner and Auto City Bus Lines' stops. |
| Parallel Tracks, Parallel Roads | **Seen working** (Parallel Tracks). The parallel track is built by your game and replayed by the others. **Parallel Tracks: risky for now, see « To check, or to avoid » (0.9.14).** |
| Auto Bridges, Express & Local Rail Stations | Same. Express & Local: a station placed during a long pause (more than 10 s before the game runs again) may get no track fans. |
| Auto Track Connector | Works. With one company per player the new track belongs to the savegame's first company. Two players using the tool at the same moment share one selection (the mod keeps only one). |
| Overpass Builder, Move It, Roadform, MZ Gleisset 3.0, Undo! | **Seen working** (Overpass Builder). Tools: their builds are replayed on every game. Undo!, one company per player: undoing a town house's demolition is paid by the savegame's first company. |
| Road&Rail Station Expander, Underground Cargo Station, Industry Tram Access, Bus And Truck Bay | Window or tool edits, replayed on every game. |
| DB Class 450 / GT8-100C / 2S, Deutsche Bahn IC Cars, Deutsche Bahn IC Control Cars, Iveco Crossway LE, Railway Depot (From Dortmund), Siemens S70 Charlotte - 120 km/h, Koblenz Hauptbahnhof, Hamm (Westf) Hauptbahnhof, DB Regio Doppelstockwagen, Magdeburg Hauptbahnhof mit ZOB & ZOB Magdeburg, Sliding tarp car Shimmns-tu 720, Japanese Railway Girder Bridges Pack | **Seen working** (a player's sessions, Discord, 2026-11-09). Vehicles, stations and bridges. |
| BOStrab Signals | Signals with construction scripts only: the same on every game (checked by reading, 0.7.15). |
| DB Class 430 S-Bahn EMU [EA] | Its game script shows the stops left on the cab displays by setting each train's colour, from the host's game for every game. To confirm: the displays of the other players' games follow (checked by reading, 0.7.15). |
| Ultimate Light Rail | Its stations' scripts give the same result on every game; its one-time upkeep migration runs on every game at the same step. With one company per player, it lowers the upkeep of the savegame's first company's stations only (checked by reading, 0.7.15). |
| Import Hub, Era Industries: Oil Platform | Scripts read (0.8.6): their game scripts work from game time and shared state only, their builds are not a player's (made by every game). Oil Platform rebuilds its platforms at the 1950 and 1990 epochs and the first time it meets a savegame: the same on every game. Oil Platform also **played in a test session** (two games, one company per player, 8 minutes at x4, 2026-11-13): in sync. |
| Canadian Names (and other mods that keep their files outside their content folder) | Every player needs it: its names are part of the world. Since 0.8.6 MPFever counts its files outside `content/` too, so it is never taken for an interface mod ([#280](https://github.com/dkdknight/MPFever/issues/280): the player without it crashed at the first town name). |
| Hohenzollern Bridge (Cologne) | **Made compatible in 0.7.15** (checked by reading): the same clean-up as Sydney Harbour Bridge (the pieces of a bulldozed bridge), now sent by one game only. Before 0.7.15, bulldozing it from a player's game made two games send it: let the host bulldoze it. |
| Advanced Station Configuration Tool | Since 0.7.0 widening a station (it changes the station's file) is replayed as such; before, the other games kept the narrow station. |
| Simply Relocate | Since 0.7.0 its move (the building replaced by another file) is replayed as such; before, the move stopped halfway. Its "pick up" mode may still be refused on the other games when you place the building long after picking it up. |
| No Collision (Build Anyway) | Its builds are replayed with the same settings (errors ignored). To confirm in a session. |
| Auto City Bus Lines, Town Transit Planner | Every step is a click: works, a little slower (each stop waits for the others' games). Town Transit Planner's undo list is the host's after a reload. |
| Doubleclick To Edit, Easy Terminal Assignment, Where's the Problem? (Line Diagnostics), Timetables, Real Financial Statements, Supply Chain Manager, Better Minimap, Train Auto Horn, Dark UI, Track & Road Build Info | Interface, or game logic that is the same on every game. |
| Export Hub, Station CAPACITY, No Terraforming Reputation Loss, Industry Evolution, Realistic Seat Capacity, Vehicle Capacity Multiplier, All Available from 1900, Large Map Sizes, More Simulation Speeds | Game logic decided the same way on every game, or data changed at load. Industry Evolution, one company per player: the tasks are paid by the savegame's first company. |
| Station and vehicle mods with scripts (Rail Vehicle Assets, CRH EMU Maintenance Depot, Seaplane & Land-Water Hub, Land Fish Farm, Elevated Curved Train Station, Curved Railway Station, Bigger Stations, All Stations...) | Their construction scripts give the same result on every game. |
| cmf BB 27000 / BB 60000 packs, SNCF signals | The same on every game. With one company per player, the rebuilt locomotive assets belong to the savegame's first company. |

### Made compatible in 0.8.17 (to confirm in your sessions)

| Mod | Before 0.8.17 |
|---|---|
| Ultimate Light Rail | A light rail station built with a new tram street to it was refused on the other games (the street was built without its station): a resync. Its stations go the way of the game's own stations now ([#400](https://github.com/dkdknight/MPFever/issues/400)). |
| Narrow One-Way Tram Track | It was taken for an interface mod, so a player without it could join, and every tram street of it was refused on that player's game: a resync. Every player needs it now, as any mod of streets or tracks ([#403](https://github.com/dkdknight/MPFever/issues/403)). |
| Auto Signals | A signal path that kept a signal already there could make the other players' games crash (the signal named by its number on the builder's game). Its builds now name existing signals as the rest of the build ([#399](https://github.com/dkdknight/MPFever/issues/399)). |
| Town Transit Planner | In a pause, its street pieces replaced one after the other were refused on every game after the first (the game had given a removed piece's number to the new one): the games drifted after. Each one now waits for the one before ([#394](https://github.com/dkdknight/MPFever/issues/394)). |

### Made compatible in 0.7.0 (to confirm in your sessions)

These mods sent commands **from their interface by themselves** (a timer, a scan after a load). Each player's game sent the same command, and it was applied once per player: two sets of decorations, a toll paid twice, lines renamed back and forth. Since 0.7.0 such a command goes from **one game only**: the host's, or with one company per player the game of the company that owns the line or vehicle it changes.

| Mod | Before 0.7.0 |
|---|---|
| Line Roles (Auto Rename & Colors) | Every game renamed and recoloured the lines and their vehicles every 10 s (with one company for everybody). |
| Modern Bus Shelter | Every game added its own decorations to each stop. |
| Road Lighting | Every game sent the same lamp fixes after a load. |
| Sydney Harbour Bridge | Every game removed the pieces of a bulldozed bridge (the others' removals could crash the game). |
| Optimized Traffic Lights | Every game re-timed every optimized light after a load, each with its own traffic counts. |
| Smart Lanes | The map pass, the bus lights and the automatic re-timing ran on every game. A pass right after your own build may still be sent by two games. |
| PYT - Pay Your Tolls | The tolls were paid once per player. |
| PYT - Mega Warehouse | The camps were rebuilt and the cargo binned once per player. |
| Blueprint | Players' different libraries replaced each other for ever. The host's library is now the session's. |
| dévers | The monthly bonus was paid once per player. |
| Cargo & Passenger Station Range | During "apply to all", each game rebuilt its stations at other steps. |
| Just More Weather | Its people's life rhythm and snow paralysis changed people on one game only (debug commands): they are off in a session. Its clock is set by the host's game. |
| Organic Towns | Every game created its own towns and buildings. Now one game does. Its growth steps that use the game's town development command are skipped in a session (that command develops towns differently on every PC). **Risky for now, see « To check, or to avoid » (0.9.14).** |

### Made compatible in 0.7.1 and 0.7.2 (to confirm in your sessions)

| Mod | Before |
|---|---|
| Advanced Station Builder | After each station it builds the station anew (so that tracks can be joined to it by hand), then joins its throats and puts up their signals, from its game script's interface. Those builds were made on the builder's game only: the other games kept the station as first placed, and the checks reloaded the game a few seconds after every station. 0.7.1 shipped such builds to every game, but did not recognise the mod's own files (it loads them by their game path, `advanced_station_builder::/...`): on a server session of 2026-11-06 the game still reloaded after every station. **0.7.2** recognises them: its builds are shipped to every game like a player's. |
| Improved Destination Displays | Its vehicle names were refused on every game, so it sent them again every 2 s for ever: the game got slower and slower with many vehicles ([#128](https://github.com/dkdknight/MPFever/issues/128)). The names now apply, and a name a vehicle already has is no longer sent. With one company per player, it names the vehicles of the host's company only. |

### To check, or to avoid

| Mod | Status |
|---|---|
| Town Zoning | **To check.** It fills free plots with the game's town size command. If that command picks houses at random as the town development command does, the games' towns would differ. |
| Shopping Mall and Auto Dealership | **To check.** With its default efficiency, the production is drawn at random when the mall is built: the same on every game, but maybe not after a player joins (if the game draws it again at load). |
| Industry Upgrades | **Works, but** the deliveries of its last 2 seconds are lost on a player's game at a resynchronisation, and an order can then complete at another moment there. |
| [BÊTA] Script Signalisation SNCF | **To check.** Its script drives the trains' speed. Up to 0.9.14 a train could end up elsewhere on another player's game, and a resynchronisation followed. Since 0.9.15 these orders come from the host's game; tested with a stand-in for the mod only. |
| Passages à Niveau SNCF | **To check.** A player saw no 3D model after changing a crossing to one of its types in a session (0.9.14); not reproduced yet. Since 0.9.15 what is chosen in its window no longer waits behind the window's own messages. |
| Wind turbine assets (ingo) | Visual only: the rotor model can differ between games. |
| GCT Tram Loop, GCT Curved Station | **Works**: both seen working in a player's sessions (Discord, 2026-11-17, MPFever 0.8.16 and 0.8.17). Their scripts draw nothing at random. In one older session (0.7.7, [#133](https://github.com/dkdknight/MPFever/issues/133)) a station, placed once, was refused on the two other games and the game was reloaded twice; not seen again since. |
| Better Priority | **To check** (0.7.15: its automatic decisions now come from one game only). Every half second of its game's clock it changes line priorities and, in « Stellwerk mode » (on by default), holds and lets go trains: a hold lands a moment later than alone. |
| Deutsche Signale - Ks, Hv, Form- und Zwergsignale | **Made the same on every game in 0.8.6** (scripts read 2026-11-13): its clean-up of orphan lamps after every load stopped after 2 ms of the PC's clock, so each PC freed other ids at other steps; its clock is now the same on every game (MPFEVER_SIGNALECLOCK). Its signals brake the trains near a camera: the host's only now (MPFEVER_MODAUTO strict list). **Never as a personal mod**: a game with it and one without drift apart within seconds (#276). Its « Einfach / Simple » setting (no camera, no braking) is advised in multiplayer. |
| German Trafficlights | **To check.** It splits a placed preset into its parts every 15 calls of its script; since 0.7.15 those calls are the steps only (the same count on every game). With one company per player, the first company's presets only. |
| German Railroadcrossings, Signal Builder | **Risky.** They find the new crossings and lights at moments of their own (a count restarted at each load; Signal Builder: every 2 s of the PC's clock) and make entities for them then: other moments, other ids on each game, then a resync. |
| Parallel Tracks, Better Road Tools, Organic Towns | **Risky for now** (the lobby says so since 0.9.14). Until 0.9.13, a street or track these mods build by script with new junctions did not go through in a session, and the first such build has stopped the game several times ([#665](https://github.com/dkdknight/MPFever/issues/665), [#674](https://github.com/dkdknight/MPFever/issues/674), [#675](https://github.com/dkdknight/MPFever/issues/675)). Concerned: Parallel Tracks' parallel track, Better Road Tools' track tools, Organic Towns' town streets. Since 0.9.14 these builds are made on every game, in the mod's own form: tested between two games on one PC with the same kinds of builds, not yet with the mods themselves in a long session. Sessions with Organic Towns also resynchronise often ([#692](https://github.com/dkdknight/MPFever/issues/692)). Save before you try them. |
| Auto Road Upgrade | **Avoid in multiplayer.** Its script upgrades streets by itself, on each game at its own moments ([#119](https://github.com/dkdknight/MPFever/issues/119)). It is no longer listed on mod.io. |
| TPF3-MP | **Incompatible.** Another multiplayer mod: turn it off in the savegame's mods. |
| No costs (the game's own mod) | Works since 0.6.7. |

Something wrong with a mod in this list, or a mod missing? Tell us in the [issues](https://github.com/dkdknight/MPFever/issues) or on [Discord](https://discord.gg/DfMxFUQZCR).

## What MPFever shows in the lobby

| Shown as | Meaning |
|---|---|
| *(nothing)* | Models, vehicles, buildings, streets, interface, or game data changed at load. No risk known, as long as everybody has the same version. |
| **made compatible** (green) | A mod that used to break sessions; MPFever makes it work. |
| **untested script** (orange) | The mod has a script that acts on the game by itself. It may work, or make the games drift apart: MPFever then reloads the host's game for everybody. |
| **incompatible** (red) | Known to break a session. Turn it off for multiplayer. |

## How MPFever handles mods' scripts

- **Line names, colours and line updates sent by a mod's simulation script** are taken from the host's game only and applied on every game at the same step, like a player's command. The other games drop their own (0.4.0). Expert setting: « Mods' line names, colours and terminals sent by the host only ».
- **A build replayed for another player** is announced to the mods' scripts as not made by a player on that game, so a mod that answers a player's build (adds signals, fences...) does it once, on the builder's game (0.4.0). Expert setting: « Replayed builds shown to mods as made elsewhere ».
- **A command a mod's interface sends by itself** (from its guiUpdate, or from a window's step) goes from one game only: the host's, or the game of the company that owns what it changes. A command sent within 15 s of your own action is still sent by your game, for the mods that finish your own job (Auto Signals adds the signals after you placed one); the mods known to act on the whole world (the list above) never do (0.7.0, `MPFEVER_MODAUTO=0` to turn it off).
- **A command a mod's game script sends from its interface half** (the guiUpdate or guiHandleEvent of a `.gs.lua` script, which runs in another state than the windows) was applied on that game alone. It now follows the same rule as above and is shipped to every game; its callback is answered once it is applied (0.7.1, `MPFEVER_GSMODS=0` to turn it off).
- **A mod's file is recognised by its game path too** (`<mod>::/...`, as a mod loads its own files with `ug_require`), not only by its place on the disk; with one company per player, a mod's build belongs to the company it is made for (0.7.2, `MPFEVER_MODVIRTUAL=0`, `MPFEVER_GSOWNER=0`).
- **A mod's names and colours** go on any entity that has one (a vehicle, a station), not only on lines; a name an entity already has is not sent again, nor the same command while it is on its way, nor a command that changed nothing three times (0.7.1, `MPFEVER_MODANYTARGET=0`, `MPFEVER_MODDEDUP=0`).
- **A mod's debug command** (a person's state, a stock's cargo...) is refused in a session: the engine applies it on one game only (0.7.0).
- **A mod's game script is called at the game's steps only** in a session: the engine also calls it with a time of 0 while a game waits, as many times as that game draws frames (0.7.0, `MPFEVER_MODDT0=1` to turn it off).
- **A construction edited into another file** by a mod's window is replayed with that file (0.7.0, `MPFEVER_REPLACEFILE=0`).

## Mod authors

A few things help your mod work in multiplayer:

- Decide on the game time (`api.engine.getComponent(world, GAME_TIME)`) rather than `os.time` / `os.clock`, which differ on every PC.
- Send world changes from the simulation (`update` / `handleEvent`) when they follow the game, and from the interface only when a player asks for them. A timer in `guiUpdate` runs on every player's PC.
- With one company per player, `api.engine.util.getPlayer()` in the simulation is the savegame's first company on every PC: use the owner of the entity (`PLAYER_OWNED`) instead.
- Avoid the debug commands (`api.cmd.debug`) for game logic.

Since 0.8.17 your mod can also ask MPFever directly (is a session running, which company, which PC should send a command your interface sends by itself) and tell it that it handles this itself: see **[MOD-API.md](MOD-API.md)**.

Get in touch through the [issues](https://github.com/dkdknight/MPFever/issues).
