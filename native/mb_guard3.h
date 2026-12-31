// The station module editor's kept preview (0.9.17, #709 #706 #682 #679 #678 #686 #655, umbrella #635): the decision of
// mpfever_native.cpp's PreviewGuard464, kept apart so that tests/test_modguard3_0917.py builds it and runs it.
//
// Read in the game's code (build 40464). A click in the module editor (UI::ModuleBuilder::MousePressed, 0x73e300) keeps what it
// just built as a preview: the proposal at tool+0x790 (its "there is one" byte at +0xae8), drawn by every Step until the
// engine has applied the build (the build's callback, 0x74dbb0, takes it away). Step draws it with the tool's own proposal data,
// the pointer at tool+0x4a0, computed BEFORE the click. Those hold the ids of what the build takes away: the parallel strips at
// +0x1e8 (read at 0x83c400 with a function that asserts: "Component Type Index: 47") and the track and street links at +0x4a8
// (read at 0x83ec36; one that is gone gives a null pointer, read at 0x83ec3e: the place of the seven crash reports, all with
// Step's call, 0x741abe, on the stack). In single player the build is applied within a frame or two and nothing can happen in
// between. In a session the click waits for its step (two seconds and more), and whatever rebuilds the station meanwhile (this
// player's own previous click of the module editor for #679 and #709, a bulldozer, another player) takes those ids away.
// mb_guard2.h guesses from the order of the builds that this may have happened, and lets the station go; its own-build rule had
// to stay off, as it would let the station go for two clicks out of five.
//
// Now the ids themselves are looked at, right before the preview is drawn, in the engine it is drawn from: one that is gone, and
// the preview is not drawn in this frame (Step takes the way it takes when there is no preview). Nothing of the tool is changed:
// the station stays selected, the click stays held, the preview is back if the ids are (they are not: the build's callback
// takes it away as usual). MPFEVER_MG3=0: as in 0.9.16. MPFEVER_MG3TEST=1 (tests only): every preview counts as gone.
//
// Before including: win.h (its types).
#pragma once

static const u32 MG3_DATA = 0x4a0;       // tool: the pointer to its proposal data
static const u32 MG3_PENDING = 0xae8;    // tool: a preview is kept (a byte)
static const u32 MG3_STRIPS = 0x1e8;     // proposal data: the parallel strips taken away (begin, end)
static const u32 MG3_LINKS = 0x4a8;      // proposal data: the links taken away (begin, end)
static const u64 MG3_MAX = 200000;       // a longer list is not one

typedef bool (*Mg3Read)(const void* p, u64 n);              // may these bytes be read?
typedef bool (*Mg3Has)(u64 eng, i32 id, int kind);          // is that entity there, with its component? kind 0: a strip, 1: a link

// the first id of the list at `list` (begin, end) that is gone, 0: none (an unreadable list says nothing: 0). Negative ids are the
// proposal's own new pieces, not the engine's
static i32 Mg3ListGone(u64 list, u64 eng, int kind, Mg3Read rd, Mg3Has has)
{
    if (!rd((void*)list, 16)) return 0;
    u64 b = *(u64*)list, e = *(u64*)(list + 8);
    if (!b || e <= b || (b & 3) || ((e - b) & 3) || (e - b) / 4 > MG3_MAX || !rd((void*)b, e - b)) return 0;
    for (const i32* p = (const i32*)b; p < (const i32*)e; p++)
        if (*p > 0 && !has(eng, *p, kind)) return *p;
    return 0;
}

// the id that is gone in the kept preview of `tool`, 0: none, or no preview is kept. *kind: 0 a strip, 1 a link
static i32 Mg3Gone(u64 tool, u64 eng, Mg3Read rd, Mg3Has has, int* kind)
{
    *kind = 0;
    if (!tool || !eng || !rd((void*)(tool + MG3_PENDING), 1) || !*(u8*)(tool + MG3_PENDING)) return 0;
    if (!rd((void*)(tool + MG3_DATA), 8)) return 0;
    u64 data = *(u64*)(tool + MG3_DATA);
    if (!data) return 0;
    i32 id = Mg3ListGone(data + MG3_STRIPS, eng, 0, rd, has);
    if (id) return id;
    id = Mg3ListGone(data + MG3_LINKS, eng, 1, rd, has);
    if (id) *kind = 1;
    return id;
}
