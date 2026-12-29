// console
// Правильность буферов Direct3D 9: много буферов создаётся, заполняется, рисуется и удаляется, цвета сверяются.
// import: kernel32.dll GetStdHandle WriteFile ExitProcess QueryPerformanceCounter QueryPerformanceFrequency GetModuleHandleA
// import: user32.dll wsprintfA CreateWindowExA PeekMessageA DispatchMessageA
// import: d3d9.dll Direct3DCreate9
#include "win.h"
API ptr W CreateWindowExA(u32, const char *, const char *, u32, int, int, int, int, ptr, ptr, ptr, ptr); API ptr W Direct3DCreate9(u32);
typedef struct { u32 w, h, format, buffers, samples, quality, effect; ptr window; int windowed, depth; u32 depth_format, flags, refresh, interval; } PRESENT;
typedef struct { float x, y, z, w; u32 color; } VERTEX;
#define CALL(object, index, ret, ...) ((ret (W *)(ptr, ##__VA_ARGS__))(*(ptr **)(object))[index])
#define LIVE 48
#define ROUNDS 40
void start(void) {
    ptr window = CreateWindowExA(0, "static", "buffers", 0x10CF0000, 120, 60, 800, 500, 0, 0, GetModuleHandleA(0), 0), d3d = Direct3DCreate9(32), device = 0, target = 0, copy = 0, vb[LIVE] = {0};
    PRESENT p = {768, 64, 22, 1, 0, 0, 1, window, 1, 0, 0, 0, 0, 0x80000000};
    if (CALL(d3d, 16, int, u32, u32, ptr, u32, PRESENT *, ptr *)(d3d, 0, 1, window, 0x40, &p, &device) < 0) { say("FAIL device\r\n"); ExitProcess(1); }
    CALL(device, 38, int, u32, ptr *)(device, 0, &target);
    CALL(device, 36, int, u32, u32, u32, u32, ptr *, ptr)(device, 768, 64, 22, 2, &copy, 0);
    int wrong = 0, checked = 0, made = 0; u32 size[LIVE], where[LIVE]; double t = now();
    for (int r = 0; r < ROUNDS; r++) {
        CALL(device, 43, int, u32, ptr, u32, u32, float, u32)(device, 0, 0, 1, 0xFF000000, 1, 0);
        CALL(device, 41, int)(device); CALL(device, 89, int, u32)(device, 0x44); CALL(device, 57, int, u32, u32)(device, 22, 1);
        for (int i = 0; i < LIVE; i++) {
            if (!vb[i] || (r * 7 + i) % 5 == 0) {           // часть буферов живёт дальше, часть пересоздаётся
                if (vb[i]) CALL(vb[i], 2, u32)(vb[i]);
                size[i] = sizeof(VERTEX) * (u32)(64 + (r * 131 + i * 977) % 20000);
                CALL(device, 26, int, u32, u32, u32, u32, ptr *, ptr)(device, size[i], 0x208, 0x44, 0, &vb[i], 0);
                made++;
            }
            u32 color = 0xFF000000 | ((u32)(r * 48 + i + 1) * 2654435761u >> 8); float x = (float)(i * 16);
            where[i] = (u32)(r * 53 + i * 31) % (size[i] / sizeof(VERTEX) - 4);
            VERTEX v[4] = {{x, 0, 0.5f, 1, color}, {x + 16, 0, 0.5f, 1, color}, {x, 64, 0.5f, 1, color}, {x + 16, 64, 0.5f, 1, color}};
            ptr data = 0;
            CALL(vb[i], 11, int, u32, u32, ptr *, u32)(vb[i], where[i] * sizeof(VERTEX), sizeof(v), &data, i % 3 ? 0x1000 : 0);
            if (data) memcpy(data, v, sizeof(v));
            CALL(vb[i], 12, int)(vb[i]);
            CALL(device, 100, int, u32, ptr, u32, u32)(device, 0, vb[i], 0, sizeof(VERTEX));
            CALL(device, 81, int, u32, u32, u32)(device, 5, where[i], 2);
        }
        CALL(device, 42, int)(device);
        CALL(device, 32, int, ptr, ptr)(device, target, copy);
        struct { int pitch; unsigned char *bits; } lock = {0};
        CALL(copy, 13, int, ptr, ptr, u32)(copy, &lock, 0, 0x10);
        for (int i = 0; i < LIVE; i++) for (int y = 8; y < 64; y += 24) {
            u32 want = (u32)(r * 48 + i + 1) * 2654435761u >> 8 & 0xFFFFFF, got = *(u32 *)(lock.bits + y * lock.pitch + (i * 16 + 8) * 4) & 0xFFFFFF;
            checked++;
            if (want != got && wrong++ < 6) PRINT("WRONG round %d buffer %d: %06x -> %06x\r\n", r, i, want, got);
        }
        CALL(copy, 14, int)(copy);
        CALL(device, 17, int, ptr, ptr, ptr, ptr)(device, 0, 0, 0, 0);
    }
    PRINT("buffers %d, checked %d pixels, wrong %d, %d ms\r\n", made, checked, wrong, (int)((now() - t) * 1000));
    ExitProcess(wrong != 0);
}
