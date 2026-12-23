// The station module editor while its own click is held (0.9.12, #635 #642 #655 #659): the decisions of mpfever_native.cpp's
// second module builder guard, kept apart so that tests/test_modguard2_0912.py builds them and runs them.
//
// A click in the module editor (UI::ModuleBuilder::MousePressed) makes a build the native module holds until its step, like
// every tool's build. In single player that build is applied before the tool looks at its station again. In a session another
// build can be given to the engine while it is held: this player's own bulldozer released just then (#635, ME, 2026-12-19
// 00:06:35), another player's station rebuilt in a pause (#642, david), another player's signal on a track (#659, Samu,
// 2026-12-22 23:17:31: "deferred build 218 from tool site 73e76a", then "NATIVE REPLAY Holzi#1:68 native stop BUILT" in the same
// second), a street (#655, rblei). The tool's next Step (0x73eb50 on build 40464; the crash summaries of #655 and #659 hold a
// return address inside it, 0x741abe, and the place of the crash in the function it calls, 0x83b3c0..0x840697) then reads the
// parallel strips of its station as it knew them at the click: "ecs::Engine::GetComponentDataIndex: Assertion 'it !=
// components.end()' failed", component BaseParallelStrip, "entity is not known", EmergencyCleanupRC() for action class
// action-modulebuilder, and the game stops. The station itself still exists (or exists again under the same id), so the first
// guard (0.7.11, #152: a construction that is gone) sees nothing.
//
// Now, while a build of the module editor is held, every other build given to the engine through the interface's command list
// (another player's replay, a build of a mod's window, another held build of this player released) is counted; a build given
// less than MG2_WINDOW_MS before the click counts too (the engine applies it and the interface sees it only some frames later:
// the click was computed on the world before it). At the tool's next read of its construction (the four places of the first
// guard, Step among them, which runs at every frame) the tool then lets its station go, as when the station is gone: its own
// "no construction" state, which every one of its checks accepts, and the player picks the station again. Which entities the
// other build touches is not known here, so any such build counts: the tool lets go more often than needed (never when nobody
// builds while a click of the module editor is held), and never stops the game. The held build itself is left to the mod's
// script as before (applied at its step, or replayed from its copy / left out when what it names changed: RESTALE).
// The towns' and the other simulation scripts' own builds do not go through the interface's command list: not counted.
// MPFEVER_NOMODGUARD2=1: off, as in 0.9.11.
//
// Before including: win.h (its types).
#pragma once

static const u64 MG2_WINDOW_MS = 1000;

struct Mg2State {
    long heldId;        // the module editor's build held now (the native module's id of it), 0: none
    long world;         // the other builds given to the engine so far
    long heldWorld;     // `world` when that build was held (one less when a build was given just before the click)
    long toldId;        // the held build whose player was told already
    u64 worldTick;      // when the last of the other builds was given (milliseconds), 0: none yet
};

// another build goes to the engine (not the module editor's own held build)
static void Mg2Build(Mg2State* s, u64 nowMs)
{
    s->world++;
    s->worldTick = nowMs ? nowMs : 1;
}

// the module editor's click is held under `id`
static void Mg2Held(Mg2State* s, long id, u64 nowMs)
{
    if (id <= 0) return;
    s->heldId = id;
    s->heldWorld = s->world;
    if (s->worldTick && nowMs >= s->worldTick && nowMs - s->worldTick < MG2_WINDOW_MS) s->heldWorld = s->world - 1;
}

// a held build left the native module's hands (released, refused on purpose, dropped): the module editor's own ends the watch
static void Mg2Gone(Mg2State* s, long id)
{
    if (id > 0 && s->heldId == id) s->heldId = 0;
}

// every build held for a game that was unloaded since: nothing is watched any more
static void Mg2Reset(Mg2State* s)
{
    s->heldId = 0;
}

// the held build of the module editor another build passed (the tool must let its station go), or 0
static long Mg2Stale(const Mg2State* s)
{
    return (s->heldId > 0 && s->world != s->heldWorld) ? s->heldId : 0;
}

// true once for each held build: its player is told (the tool lets go at every read until the build has left)
static bool Mg2Tell(Mg2State* s)
{
    long id = Mg2Stale(s);
    if (!id || s->toldId == id) return false;
    s->toldId = id;
    return true;
}
