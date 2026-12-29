// console
// Скорость вычислений: одна и та же программа собирается для x87 (-mno-sse) и для SSE2.
// import: kernel32.dll GetStdHandle WriteFile ExitProcess QueryPerformanceCounter QueryPerformanceFrequency GetModuleHandleA
// import: user32.dll wsprintfA
#include "win.h"
#include "math.h"
void start(void) {
    static body world[COUNT];
    double t = now(), a = simulate(world, 60), mid = now(), b = matrices(20000), end = now();
    PRINT("physics %d us, matrices %d us, result %d %d\r\n", (int)((mid - t) * 1e6), (int)((end - mid) * 1e6), (int)(a * 1000), (int)(b * 1000));
    ExitProcess(0);
}
