# NOTES fix0913-pausedstation (0.9.13) — #638, mechanisms M2 and M7 of BUILDS-0912.md

Report: release/reports/638/x (host nikla = session/nikla-175815-27ba43, client BigManni =
players/BigManni/session/BigManni-183214-b362c9), MPFever 0.9.11, TF3 40464, 120 mods.

## M2 — fixed (SIM.ownStroke, switch MPFEVER_OWNSTROKE=0)

Sequence (host mod.log, pause at t=10400, 18:08:21 to 18:09:35):
1. BigManni edits a modular station with the module editor (BigManni#1:43 .. 47). Each edit is replayed on the host by the
   engine's conversion: a dry run then the build, each announced to the simulation ("replaying", with the edit's town token).
2. nikla (the host) uses a terrain tool in the same pause: "terrain modification at t=10400: WxH cells", "terrain edit
   shipped nikla:NN ... made here". A stroke cannot be held: it is made at once.
3. 18:09:35, after "REPLAY SEND BigManni#1:46": a proposal "build stats t=10400: costs 265712, terrain alignment
   78.774/46678.887/79" is logged "build at t=10400 taken as a replay (0 more expected)", with no "terrain modification" and
   no "terrain edit shipped" line: nikla's stroke took the count of the dry run of #46 (no "replay refused here" follows).
4. The real proposal of #46 (costs 15000, alignment 0/432.637, removed 1) is taken as a replay too.
5. "TOWN STATS DIFFER for build BigManni#1:46 (2 proposal(s) here)": ar 432.637 (builder) / 47111.524 here
   (= 46678.887 + 432.637), al 0/78.774 -> resync asked.

Defect: captureNativeBuild took ANY proposal arriving at a replay's game time as that replay. In a pause every action has
the same game time, and the interface only holds this game's HELD builds while a replay is in the engine's hands (0.7.13);
a terrain stroke is not held. Two effects: the stroke was never shipped (the other game's ground stayed different until
the reload), and its numbers were counted into another player's build (alarm, reload).

Change (mod/mpfever_1/content/mpfever_bridge.script.lua):
- SIM.terrainOnly(proposal): the "height grid and nothing else" test the terrain capture already made, now shared.
- SIM.ownStroke(replay, proposal, playerInitiated): true for a player's ground-only proposal while every replay expected at
  this time was announced with town statistics (tok set, nt == 0).
- "replaying" handler: st.replay.nt counts the replays announced without statistics (a terrain edit's replay, a builder
  without statistics, the simulation's own replays); "replay_unused" and the capture keep nt within the count.
- captureNativeBuild: such a stroke leaves the replay's count alone, adds nothing to the town record, and goes on to the
  terrain capture (shipped as a terrainEdit). Log line:
  "build at t=T: a terrain stroke of this game while a replay is expected (N at this time): not taken as the replay, shipped as this game's".
- While a terrain edit's replay is expected at the same time (nt > 0): as before (a ground-only proposal may be that replay).

Test: tests/test_ownstroke0913.py (26 checks; the #638 sequence gives one proposal 432.637 with the fix, 2 proposals
47111.524 with MPFEVER_OWNSTROKE=0).

Not verified: in a game. No scenario added: the stroke must land between the dry run's announcement and its answer on the
replaying game (a few frames), which a script on two games cannot place reliably; a scripted terrain proposal's
"playerInitiated" value is not known either. By hand, 2 PCs: pause; player B edits a modular station's modules repeatedly;
player A drags a terrain brush without stopping. Look on A for the line above followed by "terrain edit shipped A:n", and
for "town stats of build B:n as the builder's (1 proposal(s) here)"; there must be no "TOWN STATS DIFFER ... (2 proposal(s) here)".

## M7 — not fixed: the cost line is not the defect, the split comes two steps later

Sequence (both logs, 18:52:33 to 18:52:42, pause at t=206200 after the reload of resync 1):
1. Host 18:52:33: "resynchronisation: saving the game ... at t=206200" (169 frames, until 18:52:38).
2. Host 18:52:35, during that save: nikla builds a modular station with Advanced Station Builder tracks ("native build 38
   held by the DLL", "no handshake seen 60 frames after its release, the stop point ... given up": the engine was saving).
3. Host 18:52:38: "build stats t=206200: costs 1421217, terrain alignment 92124.195/5.745/79, auto removal 28.319" ->
   shipped nikla:326 (393 kB). The mod's game script (advanced_station_builder:links.lua, "this player's own job") sends a
   build of its own, shipped as nikla:325 (paused action, 168 segments), then nikla:327 (t=207800) and one more.
4. Client 18:52:38-40: NATIVE REPLAY nikla:326 "costs 938958, terrain alignment 92124.195/5.745/79, auto removal 28.319",
   BUILT; then nikla:323/324 (pulled before 325) and nikla:325 BUILT.
   "town stats of build nikla:326 as the builder's (1 proposal(s) here)".
What is the same on both games: the town statistics of 326, its 230 segments 251489..251718 and 222 nodes, the 168
segments 251919..252086 and 172 nodes of 325 (the "build ids" lines compared id by id), the ground signature
(GROUND 672886618), the order 326 then 323, 324, 325. The cost alone differs (1421217 on the tool's own proposal, 938958
on the conversion's); the companies' money is equal at the check of t=206200 (20000000 both).
5. First divergence (tools/drift_diff.py on check 29): step 1033 (t=206600), free-id queue 338 on the host, 336 on the
   client. In that step the host's script system removes two entities the client does not (172913 and 142191, caller rva
   ef98ff) and creates two fewer new ones; after step 1031 the host had applied 3 commands of kind 28 from the loop, the
   client 1. From there the next free id differs: nikla:327 gets segment 251330 on the host and 251332 on the client, and
   check 28 shows company 1's money 20000000 / 19994143.
Reading: the two extra kind-28 commands on the builder's game after its own build are the lead (the builder's game is the
one whose mod script, links.lua, works; what those two commands are is not read from the report). It is not the cost
accounting of the replay, not the pulled order, not the town statistics. Not fixed here: the cause is not established.
Next step proposed: a run with the same mods (Advanced Station Builder) and MPFEVER_FINEDIAG on both games, a station
with ASB tracks built in a pause, then drift_diff with the command kinds named (kind 28 is not in the kinds table).
Side finding, same sequence: a build made while the host's resync save runs loses its stop point after 60 frames
("given up"); here the game was paused and stood anyway.

## CHANGELOG (section 0.9.13)

- Fixed: in a pause, a stroke of a terrain tool made while another player's build was being replayed could be taken for
  that replay: the stroke was not sent to the other games and its figures were counted into the other player's build
  ("TOWN STATS DIFFER ... (2 proposal(s) here)"), which reloaded every game (#638). A player's own terrain stroke is now
  always sent as theirs. MPFEVER_OWNSTROKE=0 restores the previous behaviour.

## REGRESSIONS rows

| Version | Area | What must stay true | Test | Switch |
|---|---|---|---|---|
| 0.9.13 | Terrain / native replay (#638) | A ground-only proposal made by a player while only builds with town statistics are expected as replays is this game's own stroke: never taken as the replay, never added to another build's town record, shipped as a terrain edit | tests/test_ownstroke0913.py | MPFEVER_OWNSTROKE=0 |
| 0.9.13 | Terrain replay (#638) | A terrain edit's replay (announced without statistics, nt > 0) is still taken as the replay and never shipped back; a real town difference of a build is still reported (#194): only this game's own stroke leaves the record | tests/test_ownstroke0913.py | MPFEVER_OWNSTROKE=0 |
