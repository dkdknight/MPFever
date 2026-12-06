// (0.9.8, #502) What a game's load makes, up to its first step: the drift rings start again at the first step after a load
// (DriftStep), so the entities made while the game was loading, and between its load and that step, were in no report.
//
// Report #502 (2026-11-25, lulei's host and Niklas's game, a resynchronisation every 2 to 8 minutes): at the first step after
// every load the host's free-id queue held one id more than Niklas's (17 and 16 before step 3763), although both games had loaded
// byte-identical savegames. The native logs' counts of the entities made by the load ("entities of other engines ... other") give
// it at every load of the evening: 20930 on the host and 20931 on Niklas's game (20:06), 20966 / 20967, 20998 / 20999, 21040 /
// 21041, 21052 / 21053. Niklas's game was loaded with nine personal mods of his own added (load_mods.txt: auto_signals_1,
// bobdike_achievements_unbound, ...); the host's without. The game that loads more mods makes one entity more, takes a queue id
// for it, and from then on every new vehicle has another id there: the vehicles drift, the games are reloaded, and the same again.
//
// This header keeps every entity operation that is not the simulation's engine's own step (another engine, the loading thread,
// or any operation between a load and its first step) in a ring of its own, with its engine, thread and caller; at the first
// step after a load the module writes load_<n>.txt (see LoadDiagWrite in mpfever_native.cpp): the load's operations on the
// loaded engine counted by caller, the operations after it, and the engine's entity count and free-id queue at its copy and at
// the first step. Two games' files side by side tell which caller made the entity one of them has more.
//
// Before including: win.h (its types).
#pragma once

struct LdOp { void* eng; i32 id; u8 add; u8 kind; u16 pad; u32 caller; };   // kind: 0 interface thread, 1 simulation, 2 other

struct LoadDiag {
    LdOp* ring;          // cap entries
    long cap;            // a power of two
    volatile long n;     // operations recorded so far (the ring holds the last cap)
    int window;          // a load was seen (its copy into a fresh state) and its first step not made yet
    long mark;           // n at the load's copy
    void* eng;           // the loaded game's engine at its copy
};

static inline void LdRecord(LoadDiag* d, void* eng, i32 id, bool add, u8 kind, u32 caller)
{
    if (!d->ring || d->cap <= 0) return;
    long i = _InterlockedIncrement(&d->n) - 1;
    LdOp& o = d->ring[i & (d->cap - 1)];
    o.eng = eng; o.id = id; o.add = add ? 1 : 0; o.kind = kind; o.pad = 0; o.caller = caller;
}

// whether an operation is kept: any engine but the simulation's on its own thread, and every operation while a load is pending
static inline bool LdKeep(const LoadDiag* d, bool simEngine, long kind)
{
    return d->ring && (!simEngine || kind != 1 || d->window);
}

// a load seen: its engine and the place in the ring
static inline void LdLoadSeen(LoadDiag* d, void* eng)
{
    d->window = 1;
    d->mark = d->n;
    d->eng = eng;
}

struct LdHist { u32 caller; u8 add; u8 kind; u16 pad; u32 n; };

// the operations on engine eng among ring[from, to) (n counts, the ring holds the last cap), counted by (caller, add, kind):
// up to cap rows, in order of caller then add then kind; the number of rows
static int LdHistogram(const LoadDiag* d, const LdOp* ring, void* eng, long from, long to, LdHist* out, int cap)
{
    if (!ring || d->cap <= 0) return 0;
    if (from < to - d->cap) from = to - d->cap;
    if (from < 0) from = 0;
    int rows = 0;
    for (long i = from; i < to; i++) {
        const LdOp& o = ring[i & (d->cap - 1)];
        if (o.eng != eng) continue;
        int k = 0;
        for (; k < rows; k++) if (out[k].caller == o.caller && out[k].add == o.add && out[k].kind == o.kind) break;
        if (k == rows) {
            if (rows >= cap) continue;
            out[rows].caller = o.caller; out[rows].add = o.add; out[rows].kind = o.kind; out[rows].pad = 0; out[rows].n = 0;
            rows++;
        }
        out[k].n++;
    }
    // (insertion sort: a few hundred rows at most)
    for (int i = 1; i < rows; i++) {
        LdHist h = out[i];
        int j = i - 1;
        while (j >= 0 && (out[j].caller > h.caller || (out[j].caller == h.caller && (out[j].add > h.add || (out[j].add == h.add && out[j].kind > h.kind))))) {
            out[j + 1] = out[j];
            j--;
        }
        out[j + 1] = h;
    }
    return rows;
}

// the load digest the mod puts into its checks ("loadDigest"): the loaded game's entity count and free-id queue at its first step
static inline u32 LdDigest(i64 count, u32 qsize, u64 qsum, u32 qhash)
{
    u32 h = 2166136261u;
    u32 v[5] = { (u32)count, (u32)(count >> 32), qsize, (u32)qsum, qhash };
    for (int i = 0; i < 5; i++) { h = (h ^ v[i]) * 16777619u; h ^= h >> 13; }
    h ^= (u32)(qsum >> 32) * 2654435761u;
    return h;
}
