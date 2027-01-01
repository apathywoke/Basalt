// console
// Проверка быстрых переходов (quickcalls.c): потоки рождаются и умирают, ловят ошибки памяти, стоят на паузе, шлют сообщения окну.
// import: kernel32.dll GetStdHandle WriteFile ExitProcess GetModuleHandleA CreateThread WaitForSingleObject CloseHandle AddVectoredExceptionHandler Sleep SuspendThread ResumeThread GetThreadContext GetTickCount QueryPerformanceCounter QueryPerformanceFrequency TlsAlloc TlsSetValue TlsGetValue GetLocalTime GetCurrentThreadId HeapAlloc HeapFree GetProcessHeap RaiseException
// import: user32.dll wsprintfA CreateWindowExA DefWindowProcA PeekMessageA DispatchMessageA RegisterClassA SendMessageA
#include "win.h"
typedef struct { ptr hwnd; u32 msg; uptr w; iptr l; u32 t; int x, y, z; } MSG;
typedef struct { u32 style; ptr proc; int a, b; ptr inst, icon, cursor, brush; const char *menu, *name; } CLASS;
typedef struct { u32 code, flags; ptr next, address; u32 count; uptr info[15]; } RECORD;
API ptr W CreateThread(ptr, uptr, ptr, ptr, u32, ptr); API u32 W WaitForSingleObject(ptr, u32); API int W CloseHandle(ptr); API ptr W AddVectoredExceptionHandler(u32, ptr); API void W Sleep(u32);
API u32 W SuspendThread(ptr); API u32 W ResumeThread(ptr); API int W GetThreadContext(ptr, ptr); API u32 W GetTickCount(void); API u32 W TlsAlloc(void); API int W TlsSetValue(u32, ptr); API ptr W TlsGetValue(u32);
API void W GetLocalTime(ptr); API u32 W GetCurrentThreadId(void); API ptr W HeapAlloc(ptr, u32, uptr); API int W HeapFree(ptr, u32, ptr); API ptr W GetProcessHeap(void); API void W RaiseException(u32, u32, u32, const uptr *);
API ptr W CreateWindowExA(u32, const char *, const char *, u32, int, int, int, int, ptr, ptr, ptr, ptr); API iptr W DefWindowProcA(ptr, u32, uptr, iptr);
API int W PeekMessageA(MSG *, ptr, u32, u32, u32); API iptr W DispatchMessageA(const MSG *); API unsigned short W RegisterClassA(const CLASS *); API iptr W SendMessageA(ptr, u32, uptr, iptr);
static volatile int faults, raised, answers, wrong, finished;
static u32 slot; static ptr window;

// Поток читает по плохому адресу в известной переменной. Обработчик пропускает команду чтения: она всегда из шести байт.
static int W handler(ptr *pointers) {
    RECORD *record = pointers[0]; u32 *context = pointers[1];
    if (record->code == 0xe0001234) { __sync_fetch_and_add(&raised, 1); return -1; }
    if (record->code != 0xc0000005) return 0;
    __sync_fetch_and_add(&faults, 1);
    context[0xb8 / 4] += 6;                                     // Eip
    return -1;
}
static iptr W proc(ptr h, u32 m, uptr w, iptr l) { if (m == 0x8001) return (iptr)(w * 3 + 1); return DefWindowProcA(h, m, w, l); }

static u32 W worker(ptr number) {
    u32 id = GetCurrentThreadId();
    TlsSetValue(slot, (ptr)(uptr)id);
    for (int i = 0; i < 40; i++) {
        u32 value = 7;
        __asm__ volatile(".byte 0x8b, 0x05, 0x10, 0, 0, 0" : "=a"(value) :: "memory");   // mov eax, [0x10]
        if (i % 8 == 0) RaiseException(0xe0001234, 0, 0, 0);
        ptr block = HeapAlloc(GetProcessHeap(), 0, 100 + (uptr)i * 50);
        if (!block) wrong++;
        HeapFree(GetProcessHeap(), 0, block);
        unsigned short time[8]; GetLocalTime(time);
        if (time[0] < 2026) wrong++;
        if (SendMessageA(window, 0x8001, (uptr)number + (uptr)i, 0) == (iptr)(((uptr)number + (uptr)i) * 3 + 1)) __sync_fetch_and_add(&answers, 1); else wrong++;
        if (TlsGetValue(slot) != (ptr)(uptr)id || GetCurrentThreadId() != id) wrong++;
    }
    __sync_fetch_and_add(&finished, 1);
    return 0;
}
static void pump(void) { MSG m; while (PeekMessageA(&m, 0, 0, 0, 1)) DispatchMessageA(&m); }
void start(void) {
    CLASS class = {0, (ptr)proc, 0, 0, GetModuleHandleA(0), 0, 0, 0, 0, "stress"};
    RegisterClassA(&class);
    window = CreateWindowExA(0, "stress", "Basalt stress", 0, 0, 0, 10, 10, 0, 0, class.inst, 0);
    AddVectoredExceptionHandler(1, (ptr)handler);
    slot = TlsAlloc();
    static u32 context[300];
    int rounds = 25, each = 8, stops = 0;
    for (int r = 0; r < rounds; r++) {
        ptr threads[8];
        for (int i = 0; i < each; i++) threads[i] = CreateThread(0, 0, (ptr)worker, (ptr)(uptr)(r * 100 + i), 0, 0);
        for (int i = 0; i < each; i++) while (WaitForSingleObject(threads[i], 0) == 258) {
            pump();
            if (SuspendThread(threads[i]) != ~0u) { context[0] = 0x10007; if (GetThreadContext(threads[i], context)) stops++; ResumeThread(threads[i]); }
        }
        for (int i = 0; i < each; i++) CloseHandle(threads[i]);
    }
    int all = rounds * each, good = !wrong && finished == all && faults == all * 40 && raised == all * 5 && answers == all * 40;
    PRINT("threads %d, faults %d, raised %d, messages %d, pauses %d, wrong %d\r\n", finished, faults, raised, answers, stops, wrong);
    ExitProcess(good ? 0 : 1);
}
