// console
// Проверка Direct3D 11: устройство, шейдеры, константы, вывод в окно. Печатает видеокарту и кадры в секунду.
// import: kernel32.dll GetStdHandle WriteFile ExitProcess QueryPerformanceCounter QueryPerformanceFrequency GetModuleHandleA Sleep CreateFileA ReadFile VirtualAlloc
// import: user32.dll wsprintfA RegisterClassA CreateWindowExA DefWindowProcA PeekMessageA DispatchMessageA AdjustWindowRect
// С ключом FREEZE картинка четыре раза замирает, каждый раз по своей причине: счёт, диск, новые шейдеры, ожидание.
// import: d3d11.dll D3D11CreateDeviceAndSwapChain
// import: d3dcompiler_47.dll D3DCompile
#include "win.h"
typedef struct { u32 style; ptr proc; int a, b; ptr inst, icon, cursor, brush; const char *menu, *name; } WNDCLASS;
typedef struct { ptr hwnd; u32 msg; uptr w; iptr l; u32 t; int x, y, z; } MSG;
API u32 W RegisterClassA(const WNDCLASS *); API iptr W DefWindowProcA(ptr, u32, uptr, iptr); API int W AdjustWindowRect(int *, u32, int);
API ptr W CreateWindowExA(u32, const char *, const char *, u32, int, int, int, int, ptr, ptr, ptr, ptr);
API int W PeekMessageA(MSG *, ptr, u32, u32, u32); API iptr W DispatchMessageA(const MSG *);
typedef struct { u32 w, h, num, den, format, order, scaling, samples, quality, usage, buffers; ptr window; int windowed; u32 effect, flags; } SWAPDESC;
API int W D3D11CreateDeviceAndSwapChain(ptr, u32, ptr, u32, const u32 *, u32, u32, const SWAPDESC *, ptr *, ptr *, u32 *, ptr *);
API int W D3DCompile(const char *, uptr, const char *, ptr, ptr, const char *, const char *, u32, u32, ptr *, ptr *);
#define CALL(object, index, ret, ...) ((ret (W *)(ptr, ##__VA_ARGS__))(*(ptr **)(object))[index])
#ifndef LENGTH
#define LENGTH 9
#endif
#define CHECK(what, expr) do { int hr_ = (expr); if (hr_ < 0) { PRINT("FAIL %s 0x%08x\r\n", what, hr_); ExitProcess(1); } } while (0)

static const char shader[] =
    "cbuffer C : register(b0) { float time; float aspect; float2 pad; };"
    "struct V { float4 pos : SV_Position; float3 color : COLOR; };"
    "V vs(uint v : SV_VertexID, uint i : SV_InstanceID) {"
    "  float a = time * (0.5 + (i % 7) * 0.2) - v * 2.0944 + i; float r = 0.035;"
    "  float2 c = float2((i % 40) / 20.0 - 0.975, (i / 40) / 12.5 - 0.96);"
    "  V o; o.pos = float4(c.x + cos(a) * r, c.y + sin(a) * r * aspect, 0, 1);"
    "  o.color = 0.5 + 0.5 * cos(float3(0, 2, 4) + i * 0.05 + time); return o; }"
    "float4 ps(V i) : SV_Target { float n = frac(sin(dot(i.pos.xy, float2(12.99, 78.23))) * 43758.5); return float4(i.color * (0.8 + 0.2 * n), 1); }";

#ifdef FREEZE
API void W Sleep(u32); API ptr W CreateFileA(const char *, u32, u32, ptr, u32, u32, ptr); API int W ReadFile(ptr, ptr, u32, u32 *, ptr); API ptr W VirtualAlloc(ptr, uptr, u32, u32);
#define MANY 50
static ptr fresh[MANY];
// Каждый раз новые: готовые лежали бы в кеше.
static void prepare(void) {
    static char text[3000];
    i64 salt; QueryPerformanceCounter(&salt);
    for (int i = 0; i < MANY; i++) {
        ptr errors = 0;
        wsprintfA(text, "float4 ps(float4 p : SV_Position, float3 c : COLOR) : SV_Target { float s = %u.0 + %d; float3 v = c; for (int i = 0; i < 24; i++) { v = frac(sin(v * s + i) * (43.5 + i)); if (v.x > 0.5) v = v.yzx * %d.5; else v += cos(v.zxy * i); } return float4(v, 1); }", (u32)salt % 100000, i, i + 2);
        uptr length = 0; while (text[length]) length++;
        if (D3DCompile(text, length, "fresh", 0, 0, "ps", "ps_5_0", 0, 0, &fresh[i], &errors) < 0) { PRINT("FAIL fresh %s\r\n", errors ? CALL(errors, 3, const char *)(errors) : "?"); ExitProcess(1); }
    }
}
static void freeze(int kind, ptr device, ptr context) {
    double since = now();
    if (kind == 0) { volatile double x = 1; while (now() - since < 0.7) for (int i = 0; i < 1000; i++) x = x * 1.0000001; }
    if (kind == 1) {
        ptr file = CreateFileA("C:\\steamapps\\common\\BasaltTest\\big.bin", 0x80000000, 1, 0, 3, 0, 0), space = VirtualAlloc(0, 1 << 24, 0x3000, 4);
        u32 got = 1; u64 all = 0;
        while (got && ReadFile(file, space, 1 << 24, &got, 0)) all += got;
        PRINT("read %u MB\r\n", (u32)(all >> 20));
    }
    if (kind == 2) for (int i = 0; i < MANY; i++) {
        ptr ps = 0;
        CALL(device, 15, int, ptr, uptr, ptr, ptr *)(device, CALL(fresh[i], 3, ptr)(fresh[i]), CALL(fresh[i], 4, uptr)(fresh[i]), 0, &ps);
        CALL(context, 9, void, ptr, ptr, u32)(context, ps, 0, 0);
        CALL(context, 21, void, u32, u32, u32, u32)(context, 3, 1, 0, 0);
    }
    if (kind == 3) Sleep(700);
    PRINT("freeze %d: %d ms\r\n", kind, (int)((now() - since) * 1000));
}
#endif

static ptr compile(const char *entry, const char *profile) {
    ptr code = 0, errors = 0;
    if (D3DCompile(shader, sizeof(shader) - 1, "test", 0, 0, entry, profile, 0, 0, &code, &errors) < 0) {
        PRINT("FAIL %s: %s\r\n", entry, errors ? CALL(errors, 3, const char *)(errors) : "?");
        ExitProcess(1);
    }
    return code;
}

void start(void) {
    WNDCLASS cls = {.proc = DefWindowProcA, .inst = GetModuleHandleA(0), .name = "basalt"};
    RegisterClassA(&cls);
    int rect[4] = {0, 0, 1280, 720};
    AdjustWindowRect(rect, 0x00CA0000, 0);
    ptr window = CreateWindowExA(0, "basalt", "Basalt D3D11 test", 0x10CA0000, 120, 60, rect[2] - rect[0], rect[3] - rect[1], 0, 0, cls.inst, 0);
    SWAPDESC desc = {.w = 1280, .h = 720, .format = 28, .samples = 1, .usage = 0x20, .buffers = 2, .window = window, .windowed = 1, .effect = 4};
    ptr chain = 0, device = 0, context = 0, back = 0, target = 0, vs = 0, ps = 0, constants = 0;
    u32 level = 0;
    CHECK("device", D3D11CreateDeviceAndSwapChain(0, 1, 0, 0, 0, 0, 7, &desc, &chain, &device, &level, &context));
    static const unsigned char texture2d[16] = {0xf2, 0xaa, 0x15, 0x6f, 0x08, 0xd2, 0x89, 0x4e, 0x9a, 0xb4, 0x48, 0x95, 0x35, 0xd3, 0x4f, 0x9c};
    CHECK("buffer", CALL(chain, 9, int, u32, const void *, ptr *)(chain, 0, texture2d, &back));
    CHECK("target", CALL(device, 9, int, ptr, ptr, ptr *)(device, back, 0, &target));
    ptr code = compile("vs", "vs_5_0");
    CHECK("vs", CALL(device, 12, int, ptr, uptr, ptr, ptr *)(device, CALL(code, 3, ptr)(code), CALL(code, 4, uptr)(code), 0, &vs));
    code = compile("ps", "ps_5_0");
    CHECK("ps", CALL(device, 15, int, ptr, uptr, ptr, ptr *)(device, CALL(code, 3, ptr)(code), CALL(code, 4, uptr)(code), 0, &ps));
    u32 buffer[6] = {16, 0, 4, 0, 0, 0};
    CHECK("constants", CALL(device, 3, int, const u32 *, ptr, ptr *)(device, buffer, 0, &constants));
    PRINT("OK device, feature level 0x%x\r\n", level);

#ifdef FREEZE
    prepare();
    int frozen = 0;
#endif
    double begin = now(), mark = begin;
    int frames = 0, total = 0, vsync = 0;
    for (;;) {
        MSG message;
        while (PeekMessageA(&message, 0, 0, 0, 1)) DispatchMessageA(&message);
        double t = now();
        if (t - mark >= 1) {
            PRINT("fps %d vsync %d\r\n", (int)(frames / (t - mark) + 0.5), vsync);
            mark = t, frames = 0;
            if (t - begin > 5) vsync = 1;       // сначала без ограничения, потом с синхронизацией
            if (t - begin > LENGTH) break;
        }
        float data[4] = {(float)(t - begin), 1280.0f / 720.0f};
        CALL(context, 48, void, ptr, u32, ptr, const void *, u32, u32)(context, constants, 0, 0, data, 0, 0);
        float clear[4] = {0.05f, 0.05f, 0.08f, 1}, view[6] = {0, 0, 1280, 720, 0, 1};
        CALL(context, 50, void, ptr, const float *)(context, target, clear);
        CALL(context, 33, void, u32, ptr *, ptr)(context, 1, &target, 0);
        CALL(context, 44, void, u32, const float *)(context, 1, view);
        CALL(context, 24, void, u32)(context, 4);
        CALL(context, 11, void, ptr, ptr, u32)(context, vs, 0, 0);
        CALL(context, 9, void, ptr, ptr, u32)(context, ps, 0, 0);
        CALL(context, 7, void, u32, u32, ptr *)(context, 0, 1, &constants);
        CALL(context, 21, void, u32, u32, u32, u32)(context, 3, 1000, 0, 0);
#ifdef FREEZE
        if (frozen < 4 && t - begin > 2 + frozen * 1.5) freeze(frozen++, device, context);
        vsync = 1;
#endif
        CHECK("present", CALL(chain, 8, int, u32, u32)(chain, vsync, 0));
        frames++, total++;
    }
    PRINT("DONE %d frames\r\n", total);
    ExitProcess(0);
}
