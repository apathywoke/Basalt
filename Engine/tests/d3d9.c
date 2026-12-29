// console
// Скорость Direct3D 9: тысяча отдельных вызовов рисования в кадре, как в играх 2005–2012 годов.
// import: kernel32.dll GetStdHandle WriteFile ExitProcess QueryPerformanceCounter QueryPerformanceFrequency GetModuleHandleA
// import: user32.dll wsprintfA CreateWindowExA PeekMessageA DispatchMessageA
// import: d3d9.dll Direct3DCreate9
#include "win.h"
typedef struct { ptr hwnd; u32 msg; uptr w; iptr l; u32 t; int x, y, z; } MSG;
API ptr W CreateWindowExA(u32, const char *, const char *, u32, int, int, int, int, ptr, ptr, ptr, ptr); API int W PeekMessageA(MSG *, ptr, u32, u32, u32); API iptr W DispatchMessageA(const MSG *);
API ptr W Direct3DCreate9(u32);
typedef struct { u32 w, h, format, buffers, samples, quality, effect; ptr window; int windowed, depth; u32 depth_format, flags, refresh, interval; } PRESENT;
typedef struct { float x, y, z, w; u32 color; } VERTEX;
#define CALL(object, index, ret, ...) ((ret (W *)(ptr, ##__VA_ARGS__))(*(ptr **)(object))[index])
void start(void) {
    ptr window = CreateWindowExA(0, "static", "Basalt D3D9 test", 0x10CF0000, 120, 60, 1280, 760, 0, 0, GetModuleHandleA(0), 0), d3d = Direct3DCreate9(32), device = 0;
    PRESENT p = {1280, 720, 22, 1, 0, 0, 1, window, 1, 1, 75, 0, 0, 0x80000000};
    int hr = d3d ? CALL(d3d, 16, int, u32, u32, ptr, u32, PRESENT *, ptr *)(d3d, 0, 1, window, 0x40, &p, &device) : -1;
    if (hr < 0) { PRINT("FAIL device 0x%08x\r\n", hr); ExitProcess(1); }
    double begin = now(), mark = begin; int frames = 0;
    for (;;) {
        MSG m; while (PeekMessageA(&m, 0, 0, 0, 1)) DispatchMessageA(&m);
        double t = now();
        if (t - mark >= 1) { PRINT("fps %d\r\n", (int)(frames / (t - mark) + 0.5)); mark = t, frames = 0; if (t - begin > 7) break; }
        CALL(device, 43, int, u32, ptr, u32, u32, float, u32)(device, 0, 0, 3, 0xFF101018, 1, 0);
        CALL(device, 41, int)(device);
        CALL(device, 89, int, u32)(device, 0x44);
        CALL(device, 57, int, u32, u32)(device, 22, 1);
        for (int i = 0; i < 1000; i++) {
            float x = (float)(i % 40) * 32 + 4, y = (float)(i / 40) * 28 + 4, k = (float)((frames + i) % 24);
            u32 c = 0xFF000000 | (u32)(i * 7919 & 0xFFFFFF);
            VERTEX v[4] = {{x, y, 0.5f, 1, c}, {x + k, y, 0.5f, 1, c}, {x, y + k, 0.5f, 1, ~c | 0xFF000000}, {x + k, y + k, 0.5f, 1, c}};
            CALL(device, 57, int, u32, u32)(device, 27, i & 1);
            CALL(device, 83, int, u32, u32, const void *, u32)(device, 5, 2, v, sizeof(VERTEX));
        }
        CALL(device, 42, int)(device);
        CALL(device, 17, int, ptr, ptr, ptr, ptr)(device, 0, 0, 0, 0);
        frames++;
    }
    ExitProcess(0);
}
