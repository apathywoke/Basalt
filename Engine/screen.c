// console
// screen.exe <ширина> <высота>: какой размер экрана увидят программы Windows; 0 0 возвращает настоящий. Разрешение Mac не меняется:
// EmulateModeset. Basalt зовёт её перед игрой на «Балансе» и «Быстро»: игра рисует во весь этот экран, а MetalFX увеличивает.
// import: kernel32.dll GetStdHandle WriteFile ExitProcess GetCommandLineA QueryPerformanceCounter QueryPerformanceFrequency GetModuleHandleA
// import: user32.dll wsprintfA ChangeDisplaySettingsA GetSystemMetrics
#include "win.h"
API const char *W GetCommandLineA(void); API int W ChangeDisplaySettingsA(ptr, u32); API int W GetSystemMetrics(int);
// DEVMODEA: важны только поля с размером.
typedef struct { char name[32]; unsigned short version, driver, size, extra; u32 fields; unsigned char skipped[60]; u32 bits, width, height, flags, rate; unsigned char rest[32]; } MODE;
_Static_assert(sizeof(MODE) == 156, "DEVMODEA");

// Последние два числа командной строки.
static void numbers(int *width, int *height) {
    const char *begin = GetCommandLineA(), *end = begin;
    int *to[2] = {height, width};
    while (*end) end++;
    for (int i = 0; i < 2; i++) {
        while (end > begin && end[-1] == ' ') end--;
        const char *from = end;
        while (from > begin && from[-1] >= '0' && from[-1] <= '9') from--;
        for (const char *c = from; c < end; c++) *to[i] = *to[i] * 10 + *c - '0';
        end = from;
    }
}

void start(void) {
    int width = 0, height = 0;
    numbers(&width, &height);
    static MODE mode = {.size = sizeof(MODE), .fields = 0x180000 /* ширина и высота */};
    mode.width = (u32)width, mode.height = (u32)height;
    int answer = ChangeDisplaySettingsA(width ? &mode : 0, 0);
    PRINT("screen %dx%d answer %d\r\n", GetSystemMetrics(0), GetSystemMetrics(1), answer);
    ExitProcess(answer || (width && GetSystemMetrics(0) != width) ? 1 : 0);
}
