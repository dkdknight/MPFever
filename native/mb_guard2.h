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
// (0.9.14) Two holes of that guard:
//  - #679 (beule, 2026-12-26 23:11:00) and #682 (thoma, 2026-12-26 21:38:19), the same stop (0x83ec3e under 0x741abe) with the
//    guard in place and no other build around: the player clicked again soon after the module editor's own previous build
//    was given to the engine (#679: "released build 107 (tool site 73e76a)" 23:10:57, shipped 23:10:58.332, "deferred build
//    108 from tool site 73e76a" 23:10:59.543, the game still at the step 107 was applied at). The tool's own build ends its
//    watch and is not counted, so the next click is never "passed". The rule written here: the module editor's own build
//    counts for the next click as any other build does: given to the engine less than `ownMs` before that click is held,
//    the tool lets its station go (Mg2Released, Mg2Held).
//    OFF BY DEFAULT (MG2_OWN_DEFAULT_MS = 0), on purpose: the click of #679 came about 1.9 s after its previous build was
//    given to the engine (62 frames), so one second would not have covered it, and in the reports kept so far (1510 clicks of
//    the module editor) about a quarter of the clicks come less than a second after the previous one's release, more than
//    half less than three seconds: the station would be deselected that often, against 2 stops known. What the two stops
//    have in common is not proven (the game had not moved a step since the previous build's application in #679, was paused
//    in #682). So the native module writes, at each click, how long and how many iterations of the simulation after its own
//    previous build it comes (whatever the switch): the next reports give the measure a rule can be built on.
//    MPFEVER_MG2OWN=1: counted for MG2_WINDOW_MS; MPFEVER_MG2OWN=<milliseconds> (100 to 10000): for that long; 0 or
//    not set: not counted, as in 0.9.13.
//  - (read in the code, seen in no report) two held builds of this player released in one loop of AddDetour, the other one
//    first: the other build made the watch stale, then the module editor's own release ended the watch before the tool had
//    looked once, and the tool kept its station (#635's own case, the bulldozer and the click, when both are due in one
//    frame). Now a watch that ends passed and unseen is remembered (the latch) for the tool's next look, once, and for
//    MG2_LATCH_MS at most (a tool closed meanwhile must not drop the next station). MPFEVER_MG2LATCH=0: forgotten, as in 0.9.13.
//
// (0.9.16) #706 (janni, 2026-12-30 04:05:29, in a pause): the same stop with the guard armed (it had let the station go 14 times
// in that session). The replay of the player's own bulldozer build on the harbour was given to the engine at 04:05:25, and the
// engine had finished applying it only at 04:05:29 ("engine: post build", five terrain edits on the way); the click came in
// between, 4 seconds after the build was given: more than MG2_WINDOW_MS, so not counted, and the tool then read parallel strips
// the build had replaced. Now a build counts for the next click from the moment it is given to the engine until MG2_WINDOW_MS
// after the engine has finished applying it, however long that takes: each build given is noted by its payload (Mg2Pend, the
// pointer goes with the command from Add to Apply, as the refused builds' does) and taken off the list when Apply returns
// (Mg2Applied, on the simulation's thread). One the engine never applied is forgotten after MG2_PEND_MS; until one build has been
// seen applied, the rule says nothing (a game build where the two pointers differ: as in 0.9.15, no station let go for nothing).
// The module editor's own previous build is noted too, but only for the click's line (#679 #682: was it applied by then?).
// MPFEVER_MG2PEND=0: a fixed second after the build was given, as in 0.9.15.
//
// Before including: win.h (its types).
#pragma once

static const u64 MG2_WINDOW_MS = 1000;
static const u64 MG2_LATCH_MS = 2000;
static const u64 MG2_PEND_MS = 20000;       // (0.9.16, #706) a build given and never seen applied is forgotten after that
static const int MG2_PEND_N = 32;
static const u64 MG2_OWN_DEFAULT_MS = 0;    // (0.9.14, #679 #682) the own-build rule without MPFEVER_MG2OWN: off (see above)

// (0.9.14) MPFEVER_MG2OWN's value (its text, 0-ended; null or empty: not set) as the window of the own-build rule
static u64 Mg2OwnWindow(const char* v)
{
    if (!v || !v[0]) return MG2_OWN_DEFAULT_MS;
    u64 ms = 0;
    int n = 0;
    for (; v[n]; n++) {
        if (v[n] < '0' || v[n] > '9' || n >= 6) return MG2_OWN_DEFAULT_MS;
        ms = ms * 10 + (u64)(v[n] - '0');
    }
    if (ms == 0) return 0;
    if (ms == 1) return MG2_WINDOW_MS;
    return (ms >= 100 && ms <= 10000) ? ms : MG2_OWN_DEFAULT_MS;
}

// (0.9.16, #706) a build given to the engine, not applied yet
struct Mg2Given {
    void* volatile pay; // its payload, 0: free
    u64 tick;           // when it was given
    bool own;           // the module editor's own build
};

struct Mg2State {
    long heldId;        // the module editor's build held now (the native module's id of it), 0: none
    long world;         // the other builds given to the engine so far
    long heldWorld;     // `world` when that build was held (one less when a build was given just before the click)
    long toldId;        // the held build whose player was told already
    u64 worldTick;      // when the last of the other builds was given (milliseconds), 0: none yet
    // (0.9.14, #679 #682) the module editor's own previous build
    u64 ownMs;          // how long it counts for the next click after it was given to the engine, 0: never (see Mg2OwnWindow)
    u64 ownTick;        // when the module editor's own last build was given to the engine, 0: none yet
    long ownId;         // that build
    long why;           // why the held build is passed from its click on: 0 it is not, 1 another build just before, 2 its own,
                        // (0.9.16) 3 another build given earlier, not applied yet or only just
    // (0.9.14) the latch: a watch that ended passed, before the tool looked
    u64 latchMs;        // how long it is remembered, 0: not at all (MPFEVER_MG2LATCH=0)
    long latchId;       // the held build that left so, 0: none
    u64 latchTick;      // when it left
    // (0.9.16, #706) the builds given and not applied yet. Given on the interface's thread, taken off on the simulation's:
    // Mg2Applied writes the time before it frees the place, Mg2Waiting reads the places before the time
    bool pendOn;        // MPFEVER_MG2PEND (0: off)
    Mg2Given pend[MG2_PEND_N];
    volatile u64 appliedTick;   // when the engine finished the last of the other builds, 0: none yet
    volatile long applied;      // the builds seen applied so far
};

// another build goes to the engine (not the module editor's own held build)
static void Mg2Build(Mg2State* s, u64 nowMs)
{
    s->world++;
    s->worldTick = nowMs ? nowMs : 1;
}

// (0.9.16, #706) a build is about to be given to the engine
static void Mg2Pend(Mg2State* s, void* pay, u64 nowMs, bool own)
{
    if (!s->pendOn || !pay) return;
    int at = 0;
    for (int i = 0; i < MG2_PEND_N; i++) {
        if (s->pend[i].pay == pay) { at = i; break; }       // (the same memory again: the earlier one was never seen applied)
        if (s->pend[at].pay && (!s->pend[i].pay || s->pend[i].tick < s->pend[at].tick)) at = i;     // free, or the oldest
    }
    s->pend[at].pay = 0;
    s->pend[at].tick = nowMs;
    s->pend[at].own = own;
    s->pend[at].pay = pay;
}

// (0.9.16) the engine finished applying (or refused) the build with that payload
static void Mg2Applied(Mg2State* s, void* pay, u64 nowMs)
{
    if (!s->pendOn || !pay) return;
    for (int i = 0; i < MG2_PEND_N; i++) {
        if (s->pend[i].pay != pay) continue;
        if (!s->pend[i].own) s->appliedTick = nowMs ? nowMs : 1;
        s->applied = s->applied + 1;
        s->pend[i].pay = 0;
        return;
    }
}

// (0.9.16) is a build given to the engine still not applied (own: the module editor's own ones, else the others)?
static bool Mg2Pending(const Mg2State* s, u64 nowMs, bool own)
{
    if (!s->pendOn || !s->applied) return false;
    for (int i = 0; i < MG2_PEND_N; i++)
        if (s->pend[i].pay && s->pend[i].own == own && nowMs >= s->pend[i].tick && nowMs - s->pend[i].tick < MG2_PEND_MS) return true;
    return false;
}

// (0.9.16) another build is not applied yet, or was less than MG2_WINDOW_MS ago (the interface sees it some frames later)
static bool Mg2Waiting(const Mg2State* s, u64 nowMs)
{
    if (!s->pendOn) return false;
    if (Mg2Pending(s, nowMs, false)) return true;
    u64 at = s->appliedTick;
    return at && (nowMs < at || nowMs - at < MG2_WINDOW_MS);
}

// the module editor's click is held under `id`
static void Mg2Held(Mg2State* s, long id, u64 nowMs)
{
    if (id <= 0) return;
    s->heldId = id;
    s->heldWorld = s->world;
    s->why = 0;
    if (s->worldTick && nowMs >= s->worldTick && nowMs - s->worldTick < MG2_WINDOW_MS) { s->heldWorld = s->world - 1; s->why = 1; }
    // (0.9.16, #706) one given longer ago that the engine had not finished: computed on the world before it as well
    if (!s->why && Mg2Waiting(s, nowMs)) { s->heldWorld = s->world - 1; s->why = 3; }
    // (0.9.14, #679 #682) its own previous build, given to the engine just before this click: computed on the station before it too
    if (s->ownMs && s->ownTick && nowMs >= s->ownTick && nowMs - s->ownTick < s->ownMs) { s->heldWorld = s->world - 1; if (!s->why) s->why = 2; }
}

// (0.9.14) the module editor's own held build is given to the engine (released at its step, or to be refused there): its watch
// ends; it counts for the next click (ownTick), and a watch another build passed before the tool looked is remembered (latch)
static void Mg2Released(Mg2State* s, long id, u64 nowMs)
{
    if (id <= 0 || s->heldId != id) return;
    u64 now = nowMs ? nowMs : 1;
    if (s->latchMs && s->world != s->heldWorld && s->toldId != id) { s->latchId = id; s->latchTick = now; }
    if (s->ownMs) { s->ownTick = now; s->ownId = id; }
    s->heldId = 0;
}

// a held build left the native module's hands without going to the engine (dropped): the module editor's own ends the watch
static void Mg2Gone(Mg2State* s, long id)
{
    if (id > 0 && s->heldId == id) s->heldId = 0;
}

// every build held for a game that was unloaded since: nothing is watched any more, nothing remembered
static void Mg2Reset(Mg2State* s)
{
    s->heldId = 0;
    s->latchId = 0;
    s->ownTick = 0;
    for (int i = 0; i < MG2_PEND_N; i++) s->pend[i].pay = 0;
    s->appliedTick = 0;
}

// the held build of the module editor another build passed (the tool must let its station go), or 0
static long Mg2Stale(const Mg2State* s)
{
    return (s->heldId > 0 && s->world != s->heldWorld) ? s->heldId : 0;
}

// (0.9.14) the build whose watch ended passed before the tool looked, while it is remembered, or 0
static long Mg2Latched(const Mg2State* s, u64 nowMs)
{
    if (!s->latchMs || s->latchId <= 0) return 0;
    if (nowMs < s->latchTick || nowMs - s->latchTick >= s->latchMs) return 0;
    return s->latchId;
}

// (0.9.14) the tool looked (or the latch is too old): used up
static void Mg2Consume(Mg2State* s)
{
    s->latchId = 0;
}

// true once for that held build: its player is told
static bool Mg2TellFor(Mg2State* s, long id)
{
    if (id <= 0 || s->toldId == id) return false;
    s->toldId = id;
    return true;
}

// true once for each held build: its player is told (the tool lets go at every read until the build has left)
static bool Mg2Tell(Mg2State* s)
{
    return Mg2TellFor(s, Mg2Stale(s));
}
