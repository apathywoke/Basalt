// console
// Проверка Direct3D 12: устройство, шейдеры, чтение пикселя обратно, вывод в окно.
// import: kernel32.dll GetStdHandle WriteFile ExitProcess QueryPerformanceCounter QueryPerformanceFrequency GetModuleHandleA CreateEventA WaitForSingleObject
// import: user32.dll wsprintfA RegisterClassA CreateWindowExA DefWindowProcA PeekMessageA DispatchMessageA AdjustWindowRect
// import: d3d12.dll D3D12CreateDevice D3D12SerializeRootSignature
// import: dxgi.dll CreateDXGIFactory2
// import: d3dcompiler_47.dll D3DCompile
#include "win.h"
typedef unsigned short u16; typedef unsigned char u8;
typedef struct { u32 a; u16 b, c; u8 d[8]; } GUID;
typedef struct { u32 style; ptr proc; int a, b; ptr inst, icon, cursor, brush; const char *menu, *name; } WNDCLASS;
typedef struct { ptr hwnd; u32 msg; uptr w; iptr l; u32 t; int x, y, z; } MSG;
API u32 W RegisterClassA(const WNDCLASS *); API iptr W DefWindowProcA(ptr, u32, uptr, iptr); API int W AdjustWindowRect(int *, u32, int);
API ptr W CreateWindowExA(u32, const char *, const char *, u32, int, int, int, int, ptr, ptr, ptr, ptr);
API int W PeekMessageA(MSG *, ptr, u32, u32, u32); API iptr W DispatchMessageA(const MSG *);
API ptr W CreateEventA(ptr, int, int, const char *); API u32 W WaitForSingleObject(ptr, u32);
API int W D3D12CreateDevice(ptr, u32, const GUID *, ptr *); API int W D3D12SerializeRootSignature(const void *, u32, ptr *, ptr *);
API int W CreateDXGIFactory2(u32, const GUID *, ptr *);
API int W D3DCompile(const char *, uptr, const char *, ptr, ptr, const char *, const char *, u32, u32, ptr *, ptr *);
#define CALL(object, index, ret, ...) ((ret (W *)(ptr, ##__VA_ARGS__))(*(ptr **)(object))[index])
#define CHECK(what, expr) do { int hr_ = (expr); if (hr_ < 0) { PRINT("FAIL %s 0x%08x\r\n", what, hr_); ExitProcess(1); } } while (0)

static const GUID device_id = {0x189819f1, 0x1db6, 0x4b57, {0xbe, 0x54, 0x18, 0x21, 0x33, 0x9b, 0x85, 0xf7}};
static const GUID queue_id = {0x0ec870a6, 0x5d7e, 0x4c22, {0x8c, 0xfc, 0x5b, 0xaa, 0xe0, 0x76, 0x16, 0xed}};
static const GUID allocator_id = {0x6102dee4, 0xaf59, 0x4b09, {0xb9, 0x99, 0xb4, 0x4d, 0x73, 0xf0, 0x9b, 0x24}};
static const GUID list_id = {0x5b160d0f, 0xac1b, 0x4185, {0x8b, 0xa8, 0xb3, 0xae, 0x42, 0xa5, 0xa4, 0x55}};
static const GUID fence_id = {0x0a753dcf, 0xc4d8, 0x4b91, {0xad, 0xf6, 0xbe, 0x5a, 0x60, 0xd9, 0x5a, 0x76}};
static const GUID heap_id = {0x8efb471d, 0x616c, 0x4f49, {0x90, 0xf7, 0x12, 0x7b, 0xb7, 0x63, 0xfa, 0x51}};
static const GUID resource_id = {0x696442be, 0xa72e, 0x4059, {0xbc, 0x79, 0x5b, 0x5c, 0x98, 0x04, 0x0f, 0xad}};
static const GUID signature_id = {0xc54a6b66, 0x72df, 0x4ee8, {0x8b, 0xe5, 0xa9, 0x46, 0xa1, 0x42, 0x92, 0x14}};
static const GUID pipeline_id = {0x765a30f3, 0xf624, 0x4c6f, {0xa8, 0x28, 0xac, 0xe9, 0x48, 0x62, 0x24, 0x45}};
static const GUID factory_id = {0x50c83a1c, 0xe072, 0x4c48, {0x87, 0xb0, 0x36, 0x30, 0xfa, 0x36, 0xa6, 0xd0}};

typedef struct { u32 type, page, pool, create, visible; } HEAPPROPS;
typedef struct { u32 dimension; u64 alignment, width; u32 height; u16 depth, mips; u32 format, samples, quality, layout, flags; } RESDESC;
typedef struct { u32 type, flags; ptr resource; u32 sub, before, after; } BARRIER;
typedef struct { ptr resource; u32 type; u64 offset; u32 format, width, height, depth, pitch; } LOCATION;
typedef struct { ptr code; uptr size; } CODE;
typedef struct { int on, logic; u32 src, dst, op, srca, dsta, opa, logicop; u8 mask; } BLEND;
typedef struct {
    ptr signature; CODE vs, ps, ds, hs, gs;
    struct { ptr decl; u32 count; ptr strides; u32 strides_count, raster; } stream;
    struct { int coverage, independent; BLEND target[8]; } blend;
    u32 sample_mask;
    struct { u32 fill, cull; int ccw, bias; float bias_clamp, slope; int clip, multisample, line; u32 forced, conservative; } raster;
    struct { int depth; u32 write, func; int stencil; u8 read, mask; u32 front[4], back[4]; } depth;
    struct { ptr elements; u32 count; } input;
    u32 strip, topology, targets, formats[8], depth_format, samples, quality, node; CODE cached; u32 flags;
} PIPELINE;
typedef struct { u32 type; u64 union_[2]; u32 visibility; } PARAMETER;
typedef struct { u32 count; const PARAMETER *parameters; u32 samplers; ptr sampler; u32 flags; } SIGNATURE;
typedef struct { u32 w, h, format; int stereo; u32 samples, quality, usage, buffers, scaling, effect, alpha, flags; } SWAPDESC1;

static const char shader[] =
    "cbuffer C : register(b0) { float time; float aspect; };"
    "struct V { float4 pos : SV_Position; float3 color : COLOR; };"
    "V vs(uint v : SV_VertexID, uint i : SV_InstanceID) {"
    "  V o; if (time < 0) { o.pos = float4(v == 1 ? 3 : -1, v == 2 ? 3 : -1, 0, 1); o.color = float3(1, 0.5, 0.25); return o; }"
    "  float a = time * (0.5 + (i % 7) * 0.2) - v * 2.0944 + i; float r = 0.035;"
    "  float2 c = float2((i % 40) / 20.0 - 0.975, (i / 40) / 12.5 - 0.96);"
    "  o.pos = float4(c.x + cos(a) * r, c.y + sin(a) * r * aspect, 0, 1);"
    "  o.color = 0.5 + 0.5 * cos(float3(0, 2, 4) + i * 0.05 + time); return o; }"
    "float4 ps(V i) : SV_Target { return float4(i.color, 1); }";
static ptr device, queue, allocator, list, fence, event, signature, pipeline; static u64 step;

static CODE compile(const char *entry, const char *profile) {
    ptr code = 0, errors = 0;
    if (D3DCompile(shader, sizeof(shader) - 1, "test", 0, 0, entry, profile, 0, 0, &code, &errors) < 0) { PRINT("FAIL %s: %s\r\n", entry, errors ? CALL(errors, 3, const char *)(errors) : "?"); ExitProcess(1); }
    return (CODE){CALL(code, 3, ptr)(code), CALL(code, 4, uptr)(code)};
}
static void barrier(ptr resource, u32 before, u32 after) { BARRIER b = {0, 0, resource, 0xffffffff, before, after}; CALL(list, 26, void, u32, const BARRIER *)(list, 1, &b); }
static void run(void) {
    CHECK("close", CALL(list, 9, int)(list));
    CALL(queue, 10, void, u32, ptr *)(queue, 1, &list);
    CHECK("signal", CALL(queue, 14, int, ptr, u64)(queue, fence, ++step));
    if (CALL(fence, 8, u64)(fence) < step) {
        CHECK("wait", CALL(fence, 9, int, u64, ptr)(fence, step, event));
        if (WaitForSingleObject(event, 10000)) { PRINT("FAIL fence\r\n"); ExitProcess(1); }
    }
}
static void begin(void) { CHECK("reset", CALL(allocator, 8, int)(allocator)); CHECK("list reset", CALL(list, 10, int, ptr, ptr)(list, allocator, pipeline)); }
static void draw(uptr target, float w, float h, float time, u32 instances) {
    float clear[4] = {0.05f, 0.05f, 0.08f, 1}, view[6] = {0, 0, w, h, 0, 1}, data[2] = {time, w / h}; int area[4] = {0, 0, (int)w, (int)h};
    CALL(list, 48, void, uptr, const float *, u32, ptr)(list, target, clear, 0, 0);
    CALL(list, 46, void, u32, const uptr *, int, ptr)(list, 1, &target, 0, 0);
    CALL(list, 30, void, ptr)(list, signature);
    CALL(list, 36, void, u32, u32, const void *, u32)(list, 0, 2, data, 0);
    CALL(list, 21, void, u32, const float *)(list, 1, view);
    CALL(list, 22, void, u32, const int *)(list, 1, area);
    CALL(list, 20, void, u32)(list, 4);
    CALL(list, 12, void, u32, u32, u32, u32)(list, 3, instances, 0, 0);
}

void start(void) {
    CHECK("device", D3D12CreateDevice(0, 0xb000, &device_id, &device));
    PRINT("device ok\r\n");
    u32 queue_desc[4] = {0}, levels[3] = {0xb000, 0xb100, 0xc000}; struct { u32 count; ptr levels; u32 best; } feature = {3, levels, 0};
    CALL(device, 13, int, u32, ptr, u32)(device, 2, &feature, sizeof feature);
    CHECK("queue", CALL(device, 8, int, const u32 *, const GUID *, ptr *)(device, queue_desc, &queue_id, &queue));
    CHECK("allocator", CALL(device, 9, int, u32, const GUID *, ptr *)(device, 0, &allocator_id, &allocator));
    CHECK("fence", CALL(device, 36, int, u64, u32, const GUID *, ptr *)(device, 0, 0, &fence_id, &fence));
    event = CreateEventA(0, 0, 0, 0);
    PARAMETER parameter = {1, {0, 2}, 0}; SIGNATURE root = {1, &parameter, 0, 0, 0}; ptr blob = 0, errors = 0;
    CHECK("serialize", D3D12SerializeRootSignature(&root, 1, &blob, &errors));
    CHECK("signature", CALL(device, 16, int, u32, ptr, uptr, const GUID *, ptr *)(device, 0, CALL(blob, 3, ptr)(blob), CALL(blob, 4, uptr)(blob), &signature_id, &signature));
    static PIPELINE desc;
    desc.signature = signature; desc.vs = compile("vs", "vs_5_0"); desc.ps = compile("ps", "ps_5_0"); desc.sample_mask = 0xffffffff;
    for (int i = 0; i < 8; i++) desc.blend.target[i] = (BLEND){0, 0, 2, 1, 1, 2, 1, 1, 4, 15};
    desc.raster.fill = 3; desc.raster.cull = 1; desc.raster.clip = 1; desc.topology = 3; desc.targets = 1; desc.formats[0] = 28; desc.samples = 1;
    CHECK("pipeline", CALL(device, 10, int, const PIPELINE *, const GUID *, ptr *)(device, &desc, &pipeline_id, &pipeline));
    CHECK("list", CALL(device, 12, int, u32, u32, ptr, ptr, const GUID *, ptr *)(device, 0, 0, allocator, pipeline, &list_id, &list));
    u32 heap_desc[4] = {2, 3, 0, 0}; ptr heap = 0; uptr first = 0; u32 stride = CALL(device, 15, u32, u32)(device, 2);
    CHECK("heap", CALL(device, 14, int, const u32 *, const GUID *, ptr *)(device, heap_desc, &heap_id, &heap));
    CALL(heap, 9, ptr, uptr *)(heap, &first);

    // Закрашиваем картинку в памяти и читаем пиксель обратно.
    HEAPPROPS fast = {1, 0, 0, 1, 1}, readback = {3, 0, 0, 1, 1}; ptr image = 0, memory = 0; u8 *pixels = 0;
    RESDESC picture = {3, 0, 256, 256, 1, 1, 28, 1, 0, 0, 1}, buffer = {1, 0, 256 * 1024, 1, 1, 1, 0, 1, 0, 1, 0};
    CHECK("image", CALL(device, 27, int, const HEAPPROPS *, u32, const RESDESC *, u32, ptr, const GUID *, ptr *)(device, &fast, 0, &picture, 4, 0, &resource_id, &image));
    CHECK("memory", CALL(device, 27, int, const HEAPPROPS *, u32, const RESDESC *, u32, ptr, const GUID *, ptr *)(device, &readback, 0, &buffer, 0x400, 0, &resource_id, &memory));
    CALL(device, 20, void, ptr, ptr, uptr)(device, image, 0, first + 2 * stride);
    draw(first + 2 * stride, 256, 256, -1, 1);
    barrier(image, 4, 0x800);
    LOCATION to = {memory, 1, 0, 28, 256, 256, 1, 1024}, from = {image, 0, 0};
    CALL(list, 16, void, const LOCATION *, u32, u32, u32, const LOCATION *, ptr)(list, &to, 0, 0, 0, &from, 0);
    run();
    CHECK("map", CALL(memory, 8, int, u32, ptr, ptr *)(memory, 0, 0, (ptr *)&pixels));
    u8 *p = pixels + 128 * 1024 + 128 * 4;
    PRINT("feature level 0x%x, pixel %d %d %d %d\r\n", feature.best, p[0], p[1], p[2], p[3]);
    if (p[0] != 255 || p[1] < 127 || p[1] > 128 || p[2] < 63 || p[2] > 64 || p[3] != 255) { PRINT("FAIL pixel\r\n"); ExitProcess(1); }

    WNDCLASS cls = {.proc = DefWindowProcA, .inst = GetModuleHandleA(0), .name = "basalt12"};
    RegisterClassA(&cls);
    int rect[4] = {0, 0, 1280, 720}; AdjustWindowRect(rect, 0x00CA0000, 0);
    ptr window = CreateWindowExA(0, "basalt12", "Basalt D3D12 test", 0x10CA0000, 120, 60, rect[2] - rect[0], rect[3] - rect[1], 0, 0, cls.inst, 0), factory = 0, chain = 0, back[2] = {0};
    CHECK("factory", CreateDXGIFactory2(0, &factory_id, &factory));
    SWAPDESC1 swap = {1280, 720, 28, 0, 1, 0, 0x20, 2, 0, 4, 0, 0};
    CHECK("swapchain", CALL(factory, 15, int, ptr, ptr, const SWAPDESC1 *, ptr, ptr, ptr *)(factory, queue, window, &swap, 0, 0, &chain));
    for (int i = 0; i < 2; i++) {
        CHECK("back", CALL(chain, 9, int, u32, const GUID *, ptr *)(chain, i, &resource_id, &back[i]));
        CALL(device, 20, void, ptr, ptr, uptr)(device, back[i], 0, first + i * stride);
    }
    double begun = now(), mark = begun; int frames = 0, total = 0;
    for (;;) {
        MSG message; while (PeekMessageA(&message, 0, 0, 0, 1)) DispatchMessageA(&message);
        double t = now();
        if (t - mark >= 1) { PRINT("fps %d\r\n", (int)(frames / (t - mark) + 0.5)); mark = t, frames = 0; if (t - begun > 5) break; }
        int i = total & 1;
        begin(); barrier(back[i], 0, 4); draw(first + i * stride, 1280, 720, (float)(t - begun), 1000); barrier(back[i], 4, 0); run();
        CHECK("present", CALL(chain, 8, int, u32, u32)(chain, 0, 0));
        frames++, total++;
    }
    PRINT("DONE %d frames\r\n", total);
    ExitProcess(0);
}
