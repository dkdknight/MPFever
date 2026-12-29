// The sandbox mod's town tools (0.9.14, #694 #664): which of the engine's commands they are, kept apart so that
// tests/test_sandboxtown0914.py builds this file and runs it.
//
// The game's sandbox mode (the mod urbangames_sandbox_1: baseConfig.sandboxMode) gives every game of a session the map
// editor's town builder and its "remove a town". Both are tools of the game's own code: they put a TownCreate or a TownDestroy
// command into the interface's command list themselves, never through a script's api.cmd.sendCommand, so the mod's script sees
// nothing and nothing is sent to the other games. The town then exists (or is gone) on one game only:
//   - #694 (Lang, the host): his game applies a TownCreate at step 61243 (535 entities made) and a TownDestroy at step 61287
//     ("61243 c34 loop -", "61287 c35 loop -" in its drift ring), the other game neither; his next street, laid where the
//     removed town stood, collides on the other game with that town's streets, still there, and that game's replay then stops
//     on street_util::CreateShapes;
//   - #664: a town removed with the same tool on the host's game only, whose game stopped.
// The native module reads every command's kind already (the byte at +0x9b8 of its payload: the drift rings, the audit). A
// TownCreate or TownDestroy applied by the simulation loop from the interface's command list is told to the mod's script
// ("sbtown create|destroy <kind> <n>" in native_events.log), which knows the town commands it gave to the engine itself (an
// action of a pause, applied by every game), tells the players and asks for a resynchronisation (G.sbTown in the bridge).
//
// The kinds, per game build. On 40464: ScriptingSendEvent 28 and WorldBuildProposal 53 (in the module since 0.9.11), VehicleBuy
// 43 (its visitor in Apply's jump table); the 26 kinds from 28 to 53 are the 26 commands the game's api/tealdef/api/cmd.d.tl
// lists from ScriptingSendEvent to WorldBuildProposal, in its order: TownCreate 34, TownDestroy 35, TownDevelopAt 36,
// TownUpdateSize 41 (below 28 that list does not follow the engine's order everywhere).
// Checked on the audits of the reports received until 2026-12-29 (native.log, "audit kind": 162 runs of the game on 40464): 34
// and 35 were applied by the loop only, in #664 and #694 only (the two sandbox reports), never by a script; 36 never by the
// loop, by scripts in 6 runs (mods that make towns grow: TownDevelopAt); 41 never by the loop, by scripts in 108 runs
// (the towns' growth script sends TownUpdateSize). The builds before 40464 have one kind less: every kind from 22 on is one
// lower there (27 and 52 in the module; in their audits 40 is the frequent one and 35 comes with mods).
// No sandbox report came from those builds: their 33 and 34 follow that rule and were never seen applied by the loop (598
// runs). A build this file has no table for: nothing is watched there, and the module says so once.
// MPFEVER_SANDBOXTOWN=0: nothing is told (the module) and nothing is done (the mod's script).
//
// Before including: win.h (its types).
#pragma once

struct SbTownKinds {
    u32 create;     // the kind of TownCreate
    u32 destroy;    // the kind of TownDestroy
};

// The kinds of the build whose exe has this TimeDateStamp. false: no table for it, nothing is watched.
static bool SbTownKindsOf(u32 stamp, SbTownKinds* k)
{
    k->create = 0; k->destroy = 0;
    switch (stamp) {
    case 0x6b226566u:       // 40464 (#664, #694)
        k->create = 34; k->destroy = 35;
        return true;
    case 0x6ab69fe5u:       // 40408
    case 0x6ac50427u:       // 40420
    case 0x6ad9ce10u:       // 40425
    case 0x6af6fd97u:       // 40444
        k->create = 33; k->destroy = 34;
        return true;
    }
    return false;
}

// Whether a table agrees with the two kinds the module itself reads on the running game (ScriptingSendEvent and
// WorldBuildProposal): TownCreate is the 6th kind after ScriptingSendEvent, TownDestroy the 7th, WorldBuildProposal the 25th.
// A game taken for another build than it is (its places found by their signatures, MPFEVER_SIGTEST) does not pass.
static bool SbTownFits(const SbTownKinds* k, u32 kindScript, u32 kindBuild)
{
    return k->create != 0 && k->create == kindScript + 6 && k->destroy == kindScript + 7 && kindBuild == kindScript + 25;
}

// What a command applied by the simulation loop is for the watch: 1 a town created, 2 a town removed, 0 anything else.
static int SbTownWhat(const SbTownKinds* k, u32 kind)
{
    if (!k->create || !k->destroy) return 0;
    if (kind == k->create) return 1;
    if (kind == k->destroy) return 2;
    return 0;
}
