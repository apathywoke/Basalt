// console
// import: kernel32.dll GetStdHandle WriteFile ExitProcess QueryPerformanceCounter QueryPerformanceFrequency GetModuleHandleA CreateThread CreateEventA SetEvent ResetEvent PulseEvent CreateSemaphoreA ReleaseSemaphore CreateMutexA ReleaseMutex WaitForSingleObject WaitForSingleObjectEx WaitForMultipleObjects WaitForMultipleObjectsEx QueueUserAPC SignalObjectAndWait CloseHandle Sleep GetLastError GetCurrentProcess DuplicateHandle GetExitCodeThread
// import: user32.dll wsprintfA
// Ожидания Windows (события, семафоры, мьютексы): правильность и скорость обмена между потоками.
#include "win.h"
typedef u32 (W *thread_fn)(ptr);
API ptr W CreateThread(ptr, uptr, thread_fn, ptr, u32, u32 *); API ptr W CreateEventA(ptr, int, int, const char *); API int W SetEvent(ptr);
API int W ResetEvent(ptr); API int W PulseEvent(ptr); API ptr W CreateSemaphoreA(ptr, int, int, const char *); API int W ReleaseSemaphore(ptr, int, int *);
API ptr W CreateMutexA(ptr, int, const char *); API int W ReleaseMutex(ptr); API u32 W WaitForSingleObject(ptr, u32); API u32 W WaitForSingleObjectEx(ptr, u32, int);
API u32 W WaitForMultipleObjects(u32, const ptr *, int, u32); API u32 W WaitForMultipleObjectsEx(u32, const ptr *, int, u32, int);
API u32 W QueueUserAPC(void (W *)(uptr), ptr, uptr); API u32 W SignalObjectAndWait(ptr, ptr, u32, int); API int W CloseHandle(ptr); API void W Sleep(u32);
API u32 W GetLastError(void); API ptr W GetCurrentProcess(void); API int W DuplicateHandle(ptr, ptr, ptr, ptr *, u32, int, u32);
#define FOREVER 0xffffffffu
#define SAFE 15000
static int failed;
#define CHECK(x) do { if (!(x)) { PRINT("FAIL line %d: %s\r\n", __LINE__, #x); failed++; } } while (0)
static ptr go, back, mutex, jobs, done, quit; static volatile long counter, apcs, finished; static int rounds;
static u32 W pong(ptr p) { for (int i = 0; i < rounds; i++) { if (WaitForSingleObject(go, SAFE)) return 1; SetEvent(back); } return 0; }
static u32 W locker(ptr p) { for (int i = 0; i < 5000; i++) { if (WaitForSingleObject(mutex, SAFE)) return 1; counter = counter + 1; ReleaseMutex(mutex); } return 0; }
static u32 W worker(ptr p) { ptr both[2] = { quit, jobs }; for (;;) { u32 r = WaitForMultipleObjects(2, both, 0, SAFE); if (r != 1) return r; if (__sync_add_and_fetch(&finished, 1) % 8 == 0) SetEvent(done); } }
static u32 W abandoner(ptr p) { WaitForSingleObject(mutex, SAFE); return 0; }
static u32 W later(ptr e) { Sleep(100); SetEvent(e); return 0; }
static void W apc(uptr v) { apcs += (long)v; }
static u32 W alerted(ptr e) { u32 r = WaitForSingleObjectEx(e, SAFE, 1); return r == 0xc0 ? 0 : 1; }
static u32 W pulsed(ptr e) { return WaitForSingleObject(e, SAFE); }
API int W GetExitCodeThread(ptr, u32 *);
static u32 join(ptr t) { u32 c = 99; if (WaitForSingleObject(t, 20000)) return 98; GetExitCodeThread(t, &c); CloseHandle(t); return c; }
void start(void) {
    ptr a = CreateEventA(0, 0, 0, 0), m = CreateEventA(0, 1, 0, 0), s = CreateSemaphoreA(0, 1, 2, 0), t[8]; int prev;
    CHECK(WaitForSingleObject(a, 0) == 0x102); SetEvent(a); CHECK(WaitForSingleObject(a, 0) == 0); CHECK(WaitForSingleObject(a, 0) == 0x102);
    SetEvent(m); CHECK(!WaitForSingleObject(m, 0) && !WaitForSingleObject(m, 0)); ResetEvent(m); CHECK(WaitForSingleObject(m, 0) == 0x102);
    CHECK(ReleaseSemaphore(s, 1, &prev) && prev == 1); CHECK(!ReleaseSemaphore(s, 1, &prev) && GetLastError() == 298);
    { ptr all[3] = { a, m, s }; SetEvent(a); CHECK(WaitForMultipleObjects(3, all, 1, 30) == 0x102); CHECK(WaitForSingleObject(a, 0) == 0); // «все сразу» не съедает часть
      SetEvent(a); t[0] = CreateThread(0, 0, later, m, 0, 0); CHECK(WaitForMultipleObjects(3, all, 1, SAFE) == 0); join(t[0]); CHECK(WaitForSingleObject(a, 0) == 0x102); ResetEvent(m); }
    { double t0 = now(); CHECK(WaitForSingleObject(a, 50) == 0x102); double ms = (now() - t0) * 1000; CHECK(ms > 45 && ms < 120); }
    t[0] = CreateThread(0, 0, alerted, a, 0, 0); Sleep(100); QueueUserAPC(apc, t[0], 5); CHECK(join(t[0]) == 0); CHECK(apcs == 5);
    for (int i = 0; i < 4; i++) t[i] = CreateThread(0, 0, pulsed, m, 0, 0); Sleep(200); PulseEvent(m); for (int i = 0; i < 4; i++) CHECK(join(t[i]) == 0);
    { ptr copy = 0; CHECK(DuplicateHandle(GetCurrentProcess(), a, GetCurrentProcess(), &copy, 0, 0, 2)); SetEvent(copy); CHECK(WaitForSingleObject(a, 0) == 0); CloseHandle(copy); }
    { ptr n1 = CreateEventA(0, 0, 0, "BasaltSync"), n2 = CreateEventA(0, 0, 0, "BasaltSync"); SetEvent(n1); CHECK(WaitForSingleObject(n2, 0) == 0); CloseHandle(n1); CloseHandle(n2); }
    mutex = CreateMutexA(0, 0, 0); CHECK(!ReleaseMutex(mutex)); join(CreateThread(0, 0, abandoner, 0, 0, 0)); CHECK(WaitForSingleObject(mutex, 1000) == 0x80); CHECK(WaitForSingleObject(mutex, 0) == 0); ReleaseMutex(mutex); ReleaseMutex(mutex);
    CHECK(WaitForSingleObject(CreateThread(0, 0, pulsed, CreateEventA(0, 1, 1, 0), 0, 0), SAFE) == 0);
    for (int i = 0; i < 20000; i++) { ptr e = CreateEventA(0, 0, 1, 0); if (WaitForSingleObject(e, 0)) { failed++; break; } CloseHandle(e); }
    double t0 = now(); go = CreateEventA(0, 0, 0, 0); back = CreateEventA(0, 0, 0, 0); rounds = 20000; t[0] = CreateThread(0, 0, pong, 0, 0, 0);
    for (int i = 0; i < rounds; i++) if (SignalObjectAndWait(go, back, SAFE, 0)) { CHECK(!"ping"); break; }
    CHECK(join(t[0]) == 0); int ping = (int)((now() - t0) * 1e8 / rounds);
    t0 = now(); for (int i = 0; i < 4; i++) t[i] = CreateThread(0, 0, locker, 0, 0, 0); for (int i = 0; i < 4; i++) CHECK(join(t[i]) == 0); CHECK(counter == 20000); int lock = (int)((now() - t0) * 1e8 / 20000);
    t0 = now(); quit = CreateEventA(0, 1, 0, 0); jobs = CreateSemaphoreA(0, 0, 1000, 0); done = CreateEventA(0, 0, 0, 0); for (int i = 0; i < 4; i++) t[i] = CreateThread(0, 0, worker, 0, 0, 0);
    for (int i = 0; i < 2500; i++) { ReleaseSemaphore(jobs, 8, 0); if (WaitForSingleObject(done, SAFE)) { CHECK(!"jobs"); break; } }
    int job = (int)((now() - t0) * 1e8 / 20000); SetEvent(quit); for (int i = 0; i < 4; i++) CHECK(join(t[i]) == 0); CHECK(finished == 20000);
    PRINT("ping-pong %d.%02d us, mutex %d.%02d us, job %d.%02d us, failures %d\r\n", ping / 100, ping % 100, lock / 100, lock % 100, job / 100, job % 100, failed);
    ExitProcess(failed != 0);
}
