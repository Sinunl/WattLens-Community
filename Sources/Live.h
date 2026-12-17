#pragma once
#include <stdint.h>
typedef struct {
    int32_t pid, parent;
    char name[64];
    uint64_t birth, started, cpu, mem, energy, written, read, wakeups;
} WLProc;
typedef struct {
    uint64_t busy, idle, mem, wired, compressed, total, swapUsed, swapTotal, swapOut;
    int32_t pressure, links;
    uint64_t rx, tx, linkMask;
    double gpuMHz,tickNS, perfMHz, effMHz, maxMHz, wattsCPU, wattsGPU, wattsRAM, wattsANE;
} WLHost;
int WLProcesses(WLProc *items,int capacity);
void WLReadHost(WLHost *out,double seconds);
void WLStopReports(void);

// Decode little-endian frequency and voltage pairs. An interior missing state
// must never shift later indexes. Exported for deterministic fixture tests.
int WLDecodeDVFS(const uint32_t *pairs,int count,double *out,int capacity,int skipOff);
int WLStateIndex(const char *name,int gpu);
