// console
// Правильность и скорость ускорителя x87. Считает одно и то же до перевода и после и сравнивает.
// import: kernel32.dll GetStdHandle WriteFile ExitProcess QueryPerformanceCounter QueryPerformanceFrequency GetModuleHandleA
// import: user32.dll wsprintfA CreateWindowExA GetDC
// import: gdi32.dll ChoosePixelFormat SetPixelFormat
#include "win.h"
#include "math.h"
#include FUZZ
API ptr W CreateWindowExA(u32, const char *, const char *, u32, int, int, int, int, ptr, ptr, ptr, ptr); API ptr W GetDC(ptr);
typedef struct { unsigned short size, version; u32 flags; unsigned char rest[32]; } FORMAT;
API int W ChoosePixelFormat(ptr, const FORMAT *); API int W SetPixelFormat(ptr, int, const FORMAT *);
#define PROGRAMS (int)(sizeof(fuzz) / sizeof(*fuzz))
#define ROUNDS 4
static output before[PROGRAMS][ROUNDS], after[PROGRAMS][ROUNDS];
static body world[COUNT];
static double distance(double a, double b) { double d = a > b ? a - b : b - a, m = a < 0 ? -a : a; return m > 1 ? d / m : d; }
static void run_all(output to[][ROUNDS]) {
    for (int r = 0; r < ROUNDS; r++) {
        input in;
        for (int k = 0; k < 8; k++) in.f[k] = 1.25f + (float)k * 0.37f + (float)r * 0.21f, in.d[k] = (k & 1 ? -1.0 : 1.0) * (0.8 + k * 0.61 + r * 0.17), in.i[k] = 3 + k * 2 + r, in.s[k] = (short)(k & 1 ? -2 - k - r : 2 + k);
        for (int n = 0; n < PROGRAMS; n++) { memset(&to[n][r], 0, sizeof(output)); fuzz[n](&in, &to[n][r]); }
    }
}
static double timed(double *physics, double *math) {
    double t = now(), a = simulate(world, 60), m = now(), b = matrices(20000), e = now();
    *physics = m - t, *math = e - m;
    return a + b;
}
void start(void) {
    double p0, m0, p1, m1, r0, r1, short0, short1;
#ifdef SINGLE
    unsigned short word = 0x7f;                                        // как после создания устройства DirectX 9
    __asm__ volatile("fldcw %0" :: "m"(word));
#endif
    run_all(before);
    short0 = simulate(world, 3), r0 = timed(&p0, &m0);
    ptr window = CreateWindowExA(0, "static", "x87", 0x10CF0000, 100, 100, 320, 240, 0, 0, GetModuleHandleA(0), 0), dc = GetDC(window);
    FORMAT format = {40, 1, 0x25, {0, 32}};
    SetPixelFormat(dc, ChoosePixelFormat(dc, &format), &format);       // здесь включается ускоритель
    run_all(after);
    short1 = simulate(world, 3), r1 = timed(&p1, &m1);
    int wrong = 0, compared = 0, exact = 0;
    for (int n = 0; n < PROGRAMS; n++) for (int r = 0; r < ROUNDS; r++) {
        int bad = -1;
        for (int k = 0; k < 16; k++) {
            double a = before[n][r].d[k], b = after[n][r].d[k];
            compared += 2, exact += a == b || (a != a && b != b);
            if (!(distance(a, b) < 1e-5) && !(a != a && b != b) && !(a - a != 0 && b == a)) bad = k;
            if (before[n][r].i[k] != after[n][r].i[k]) bad = 100 + k;
        }
        if (bad >= 0 && wrong++ < 12) PRINT("WRONG program %d round %d value %d: %d -> %d\r\n", n, r, bad, bad < 100 ? (int)(before[n][r].d[bad] * 1e4) : before[n][r].i[bad - 100], bad < 100 ? (int)(after[n][r].d[bad] * 1e4) : after[n][r].i[bad - 100]);
    }
    PRINT("compared %d values, wrong runs %d of %d, bit-exact %d of %d\r\n", compared, wrong, PROGRAMS * ROUNDS, exact, compared / 2);
    PRINT("short physics %d -> %d, long %d -> %d\r\n", (int)(short0 * 1000), (int)(short1 * 1000), (int)(r0 * 1000), (int)(r1 * 1000));
    PRINT("physics %d us -> %d us, matrices %d us -> %d us\r\n", (int)(p0 * 1e6), (int)(p1 * 1e6), (int)(m0 * 1e6), (int)(m1 * 1e6));
    ExitProcess(wrong ? 1 : 0);
}
