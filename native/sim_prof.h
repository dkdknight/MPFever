#pragma once
// (0.9.17, #710) Where the simulation's time goes: MPFEVER_SIMPROF=1, one block of lines in native.log each 10 seconds: the steps
// made, the time of each of the engine's systems in a step (the scripts are one of them), the copy of the state for the interface,
// the frames. With MPFEVER_PROFDIR and no MPFEVER_DIR the same is measured in the game without MPFever. Off by default.
static bool g_simProf = false;
static volatile long g_spFrames = 0, g_spCopies = 0;
static volatile i64 g_spSync = 0, g_spCopy = 0;
static i64 g_spT[256], g_spMax[256];
static i64 g_spLast = 0, g_spFrom = 0, g_spFirst = 0, g_spWork = 0;
static int g_spCur = 0;
static long g_spSteps = 0;
static const char* SpName(int i);
// before system i (0: after the last one of the step)
static void SpSystem(int i)
{
    i64 now = NowUs();
    if (g_spCur > 0) { i64 d = now - g_spLast; g_spT[g_spCur] += d; if (d > g_spMax[g_spCur]) g_spMax[g_spCur] = d; }
    else if (i > 0) g_spFirst = now;
    g_spCur = i & 255;
    g_spLast = now;
    if (i) return;
    g_spSteps++;
    g_spWork += now - g_spFirst;
    if (!g_spFrom) { g_spFrom = now; g_spSteps = 0; g_spWork = 0; g_spFrames = 0; g_spCopies = 0; g_spCopy = 0; g_spSync = 0; for (int k = 0; k < 256; k++) g_spT[k] = g_spMax[k] = 0; return; }
    if (now - g_spFrom < 10000000) return;
    i64 wall = now - g_spFrom;
    long n = g_spSteps ? g_spSteps : 1;
    Buf b; b.str("simprof wall_ms ").dec((long)(wall / 1000)).str(" steps ").dec(g_spSteps).str(" step_us ").dec((long)(g_spWork / n))
        .str(" copy_us ").dec((long)(g_spCopy / n)).str(" copies ").dec(g_spCopies).str(" frames ").dec(g_spFrames).str(" sync_us ").dec((long)(g_spSync / (g_spFrames ? g_spFrames : 1)));
    LogLine(b);
    for (int r = 0; r < 14; r++) {
        int m = 0;
        for (int k = 1; k < 256; k++) if (g_spT[k] > g_spT[m]) m = k;
        if (!m || g_spT[m] <= 0) break;
        Buf l; l.str("simprof   ").dec((long)(g_spT[m] / n)).str(" us max ").dec((long)g_spMax[m]).str(" ").str(SpName(m)); LogLine(l);
        g_spT[m] = 0;
    }
    g_spFrom = now; g_spSteps = 0; g_spWork = 0; g_spFrames = 0; g_spCopies = 0; g_spCopy = 0; g_spSync = 0;
    for (int k = 0; k < 256; k++) g_spT[k] = g_spMax[k] = 0;
}
