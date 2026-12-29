// Минимум объявлений Windows для тестов.
typedef unsigned int u32; typedef unsigned long long u64; typedef long long i64; typedef void *ptr;
typedef __UINTPTR_TYPE__ uptr; typedef __INTPTR_TYPE__ iptr;
#define API __declspec(dllimport)
#define W __stdcall
API ptr W GetStdHandle(int); API int W WriteFile(ptr, const void *, u32, u32 *, ptr); API void W ExitProcess(u32);
API int W QueryPerformanceCounter(i64 *); API int W QueryPerformanceFrequency(i64 *); API ptr W GetModuleHandleA(const char *);
API int __cdecl wsprintfA(char *, const char *, ...);
int _fltused;
void *memset(void *to, int c, uptr n) { volatile char *p = to; while (n--) *p++ = (char)c; return to; }
void *memcpy(void *to, const void *from, uptr n) { volatile char *p = to; const char *q = from; while (n--) *p++ = *q++; return to; }
static double now(void) { i64 t, f; QueryPerformanceCounter(&t); QueryPerformanceFrequency(&f); return (double)t / (double)f; }
static void say(const char *s) { u32 n = 0, d; while (s[n]) n++; WriteFile(GetStdHandle(-11), s, n, &d, 0); }
#define PRINT(...) do { char line_[512]; wsprintfA(line_, __VA_ARGS__); say(line_); } while (0)
