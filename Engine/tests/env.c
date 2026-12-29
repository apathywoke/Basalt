// console
// Доходят ли настройки скорости до игры. Ждёт переменные, которые дописывает metalbridge.c.
// import: kernel32.dll GetStdHandle WriteFile ExitProcess QueryPerformanceCounter QueryPerformanceFrequency GetModuleHandleA GetEnvironmentVariableA
// import: user32.dll wsprintfA
#include "win.h"
API u32 W GetEnvironmentVariableA(const char *, char *, u32);
void start(void) {
    char a[200] = "-", b[40] = "-", c[200] = "-";
    (void)now;
    GetEnvironmentVariableA("DXMT_CONFIG", a, 200), GetEnvironmentVariableA("DXMT_METALFX_SPATIAL_SWAPCHAIN", b, 40), GetEnvironmentVariableA("PATH", c, 200);
    PRINT("config %s metalfx %s path %d\r\n", a, b, c[0] != '-');
    ExitProcess(0);
}
