// Мостик между DXMT и оконным драйвером Wine.
//
// DXMT ищет в процессе таблицу `macdrv_functions`, чтобы получить слой Metal окна Windows.
// Готовые сборки Wine эту таблицу скрывают, и игра рисует в никуда: окно остаётся пустым.
// Здесь та же таблица собрана заново на методах, которые есть у самих окон Wine (WineWindow,
// WineContentView). AppKit не подключается напрямую, чтобы не грузить его в служебные процессы.
//
// Вторая задача: картинка от другого процесса. Браузер внутри Steam рисует из отдельного процесса
// в собственном окне: создаёт его внутри скрытого временного, а потом переносит в окно Steam. Wine 11.23
// умеет передавать картинку между процессами (CAContextSwapChain), но только для окна верхнего уровня,
// а такое вложенное рисует в слой, который ни к чему не прикреплён, и окно Steam остаётся чёрным.
// Здесь для вложенных окон включается тот же механизм Wine и отслеживаются перенос, место и размер.
//
// Подключение: DYLD_INSERT_LIBRARIES. Проверено с Wine 11.23 и DXMT 0.81.
#include <dirent.h>
#include <dispatch/dispatch.h>
#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <stdarg.h>
#include <mach-o/dyld.h>
#include <mach-o/loader.h>
#include <mach-o/nlist.h>
#include <libproc.h>
#include <mach/mach.h>
#include <mach/mach_time.h>
#include <CoreGraphics/CGGeometry.h>
#include <notify.h>
#include <objc/message.h>
#include <objc/runtime.h>
#include <pthread.h>
#include <signal.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/resource.h>
#include <sys/stat.h>
#include <sys/sysctl.h>
#include <sys/ucontext.h>
#include <time.h>
#include <unistd.h>

typedef void *HWND;

// Начало структуры повторяет `macdrv_win_data` из DXMT.
struct win_data {
    HWND hwnd;
    void *cocoa_window;
    void *cocoa_view;
    void *client_cocoa_view;
};

struct functions {
    void (*init_display_devices)(int);
    struct win_data *(*get_win_data)(HWND);
    void (*release_win_data)(struct win_data *);
    void *(*get_cocoa_window)(HWND, int);
    void *(*create_metal_device)(void);
    void (*release_metal_device)(void *);
    void *(*create_metal_view)(void *view, void *device);
    void *(*get_metal_layer)(void *view);
    void (*release_metal_view)(void *view);
    void (*on_main_thread)(dispatch_block_t);
};

void fast_x87(void);                            // fastx87.c
void fast_x87_frame(void);
void fast_x87_metal(void);
void *low_gl_symbol(void *library, const char *name);  // lowgl.c
int quick_calls(void);                                 // quickcalls.c
extern int quick_calls_on;

#define SEND(type, ...) ((type (*)(id, SEL, ##__VA_ARGS__))objc_msgSend)

static int verbose(void) {
    static int value = -1;
    if (value < 0) value = getenv("BASALT_BRIDGE_LOG") != NULL;
    return value;
}

static void on_main(dispatch_block_t block) {
    if (pthread_main_np()) block();
    else dispatch_sync(dispatch_get_main_queue(), block);
}

// Окно Windows верхнего уровня, которому принадлежит `hwnd`.
static HWND top_level(HWND hwnd) {
    static HWND (*get_ancestor)(HWND, unsigned);
    if (!get_ancestor) get_ancestor = dlsym(RTLD_DEFAULT, "NtUserGetAncestor");
    HWND root = get_ancestor ? get_ancestor(hwnd, 2 /* GA_ROOT */) : NULL;
    return root ? root : hwnd;
}

// Вызывается только в главном потоке.
static id content_view(HWND hwnd) {
    Class app_class = objc_getClass("NSApplication"), window_class = objc_getClass("WineWindow");
    if (!app_class || !window_class) return NULL;
    id app = SEND(id)((id)app_class, sel_registerName("sharedApplication"));
    id windows = SEND(id)(app, sel_registerName("windows"));
    unsigned long count = SEND(unsigned long)(windows, sel_registerName("count"));
    for (unsigned long i = 0; i < count; i++) {
        id window = SEND(id, unsigned long)(windows, sel_registerName("objectAtIndex:"), i);
        if (!SEND(signed char, Class)(window, sel_registerName("isKindOfClass:"), window_class)) continue;
        if (SEND(void *)(window, sel_registerName("hwnd")) == hwnd) return SEND(id)(window, sel_registerName("contentView"));
    }
    return NULL;
}

static struct win_data *get_win_data(HWND hwnd) {
    struct win_data *data = calloc(1, sizeof(*data));
    data->hwnd = hwnd;
    // Настоящий вид ищем позже, в главном потоке. D3DMetal и DXMT только передают его обратно нам.
    data->cocoa_window = data->cocoa_view = data->client_cocoa_view = top_level(hwnd);
    return data;
}

static void release_win_data(struct win_data *data) { free(data); }

// Эти функции нужны только D3DMetal (DirectX 12).
static void init_display_devices(int force) {}
static void *get_cocoa_window(HWND hwnd, int on_screen) { return top_level(hwnd); }

static void *create_metal_device(void) {
    void *metal = dlopen("/System/Library/Frameworks/Metal.framework/Metal", RTLD_LAZY);
    void *(*create)(void) = metal ? dlsym(metal, "MTLCreateSystemDefaultDevice") : NULL;
    return create ? create() : NULL;
}

static void release_metal_device(void *device) { if (device) SEND(void)((id)device, sel_registerName("release")); }

static void *create_metal_view(void *root, void *device) {
    fast_x87_metal();
    __block id view = NULL;
    on_main(^{
        id content = content_view(root);
        SEL create = sel_registerName("newMetalViewWithDevice:");
        if (content && SEND(signed char, SEL)(content, sel_registerName("respondsToSelector:"), create))
            view = SEND(id, id)(content, create, device);
    });
    if (verbose()) fprintf(stderr, "metalbridge: hwnd %p -> view %p\n", root, (void *)view);
    return view;
}

static void *get_metal_layer(void *view) {
    __block id layer = NULL;
    on_main(^{ layer = SEND(id)((id)view, sel_registerName("layer")); });
    return layer;
}

static void release_metal_view(void *view) {
    on_main(^{
        SEND(void)((id)view, sel_registerName("removeFromSuperview"));
        SEND(void)((id)view, sel_registerName("release"));
    });
}

__attribute__((visibility("default"))) struct functions macdrv_functions = {
    .init_display_devices = init_display_devices,
    .get_cocoa_window = get_cocoa_window,
    .create_metal_device = create_metal_device,
    .release_metal_device = release_metal_device,
    .get_win_data = get_win_data,
    .release_win_data = release_win_data,
    .create_metal_view = create_metal_view,
    .get_metal_layer = get_metal_layer,
    .release_metal_view = release_metal_view,
    .on_main_thread = on_main,
};

// ---------- Картинка от другого процесса ----------

typedef struct { int32_t left, top, right, bottom; } rect_t;

// Повторяет `client_surface` из wine/gdi_driver.h (Wine 11.23).
struct client_surface {
    struct surface_funcs *funcs;
    void *entry[2];
    int32_t ref;
    HWND hwnd;
    int32_t format, updated;
    HWND toplevel;
    int32_t offscreen;
    rect_t virtual_rect, monitor_rect;
    int32_t raw;
};

struct surface_funcs {
    uint32_t size;
    void (*destroy)(struct client_surface *);
    void (*detach)(struct client_surface *);
    void (*update)(struct client_surface *);
};

// Поверхность, которую показывает окно другого процесса.
struct remote {
    struct remote *next;
    struct client_surface *surface;
    id swapchain, layer;
    HWND host;  // окно, в котором картинка сейчас показана
    rect_t rect;
    int hidden;
};

enum { create_remote_layer = 0x80001002, release_remote_layer = 0x80001003 };  // сообщения winemac

static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
static struct remote *remotes;
static _Thread_local struct client_surface *last_surface;  // для неё Wine сейчас готовит вывод
static _Thread_local HWND last_hwnd;
static struct client_surface *(*original_create)(struct surface_funcs *, HWND, int, int);
static void (*original_update)(struct client_surface *);
static id (*original_init)(id, SEL, id);

static void *window_process(HWND hwnd) {
    static void *(*query)(HWND, int);
    if (!query) query = dlsym(RTLD_DEFAULT, "NtUserQueryWindow");
    return query ? query(hwnd, 0 /* WindowProcess */) : NULL;
}

static int is_visible(HWND hwnd) {
    static uintptr_t (*call)(HWND, uint32_t);
    if (!call) call = dlsym(RTLD_DEFAULT, "NtUserCallHwnd");
    return call && (int)call(hwnd, 13 /* IsWindowVisible */);
}

static void post(HWND hwnd, uint32_t message, uint32_t context) {
    static int (*post_message)(HWND, uint32_t, uintptr_t, intptr_t);
    if (!post_message) post_message = dlsym(RTLD_DEFAULT, "NtUserPostMessage");
    if (post_message) post_message(hwnd, message, 0, context);
}

static void *field(id object, const char *name) {
    Ivar ivar = class_getInstanceVariable(object_getClass(object), name);
    return ivar ? (char *)object + ivar_getOffset(ivar) : NULL;
}

static void place(struct remote *remote, rect_t rect, int hidden) {
    double scale = ((double (*)(id, SEL))objc_msgSend)(remote->layer, sel_registerName("contentsScale"));
    id transaction = (id)objc_getClass("CATransaction");
    SEND(void)(transaction, sel_registerName("begin"));
    SEND(void, signed char)(transaction, sel_registerName("setDisableActions:"), 1);
    SEND(void, CGPoint)(remote->layer, sel_registerName("setPosition:"), CGPointMake(rect.left / scale, rect.top / scale));
    SEND(void, CGRect)(remote->layer, sel_registerName("setBounds:"),
                       CGRectMake(0, 0, (rect.right - rect.left) / scale, (rect.bottom - rect.top) / scale));
    SEND(void, signed char)(remote->layer, sel_registerName("setHidden:"), hidden != 0);
    SEND(void)(transaction, sel_registerName("commit"));
    SEND(void)(transaction, sel_registerName("flush"));
    remote->rect = rect;
    remote->hidden = hidden;
}

// Wine зовёт это при каждом кадре, а также когда окно двигают, меняют или переносят в другое.
static void surface_update(struct client_surface *surface) {
    original_update(surface);
    pthread_mutex_lock(&lock);
    struct remote *remote = remotes;
    while (remote && remote->surface != surface) remote = remote->next;
    if (remote) {
        uint32_t *context = field(remote->swapchain, "context_id");
        HWND *owner = field(remote->swapchain, "hwnd");
        if (context && owner && surface->toplevel && surface->toplevel != remote->host) {
            if (verbose()) fprintf(stderr, "metalbridge: hwnd %p moves %p -> %p\n", surface->hwnd, remote->host, surface->toplevel);
            post(remote->host, release_remote_layer, *context);
            post(surface->toplevel, create_remote_layer, *context);
            remote->host = *owner = surface->toplevel;
        }
        int hidden = !is_visible(surface->hwnd);
        if (verbose() && (hidden != remote->hidden || memcmp(&surface->monitor_rect, &remote->rect, sizeof(rect_t))))
            fprintf(stderr, "metalbridge: %.3f hwnd %p rect %d,%d %dx%d hidden %d\n", clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1e9, surface->hwnd, surface->monitor_rect.left, surface->monitor_rect.top,
                    surface->monitor_rect.right - surface->monitor_rect.left, surface->monitor_rect.bottom - surface->monitor_rect.top, hidden);
        if (hidden != remote->hidden || memcmp(&surface->monitor_rect, &remote->rect, sizeof(rect_t)))
            place(remote, surface->monitor_rect, hidden);
    }
    pthread_mutex_unlock(&lock);
}

static id init_with_view(id self, SEL command, id view) {
    HWND hwnd = last_hwnd, root = hwnd ? top_level(hwnd) : NULL;
    struct client_surface *surface = last_surface;
    // Обычные вложенные окна игр Wine показывает сам. Нужны только те, чьё окно верхнего уровня
    // принадлежит другому процессу или ещё спрятано, то есть временное.
    if (!root || root == hwnd || (window_process(root) == window_process(hwnd) && is_visible(root)))
        return original_init(self, command, view);

    id swapchain = SEND(id)((id)objc_getClass("CAContextSwapChain"), sel_registerName("alloc"));
    swapchain = SEND(id, void *, CGRect)(swapchain, sel_registerName("initWithHwnd:bounds:"), root, CGRectMake(0, 0, 1, 1));
    if (verbose()) fprintf(stderr, "metalbridge: remote hwnd %p root %p -> %p\n", hwnd, root, (void *)swapchain);
    if (!swapchain) return original_init(self, command, view);
    SEND(void)(self, sel_registerName("release"));

    struct remote *remote = calloc(1, sizeof(*remote));
    remote->surface = surface;
    remote->swapchain = swapchain;
    remote->layer = SEND(id)(swapchain, sel_registerName("layer"));
    remote->host = root;
    pthread_mutex_lock(&lock);
    place(remote, surface->monitor_rect, 0);
    remote->next = remotes;
    remotes = remote;
    pthread_mutex_unlock(&lock);
    return swapchain;
}

static void install(struct surface_funcs *funcs) {
    Class swapchain = objc_getClass("MetalViewSwapChain");
    Method init = swapchain ? class_getInstanceMethod(swapchain, sel_registerName("initWithView:")) : NULL;
    if (!init || !objc_getClass("CAContextSwapChain")) return;
    // Таблица функций лежит в памяти только для чтения.
    uintptr_t page = (uintptr_t)&funcs->update & ~(uintptr_t)(getpagesize() - 1);
    if (mprotect((void *)page, getpagesize(), PROT_READ | PROT_WRITE)) return;
    original_update = funcs->update;
    funcs->update = surface_update;
    original_init = (id (*)(id, SEL, id))method_setImplementation(init, (IMP)init_with_view);
    if (verbose()) fprintf(stderr, "metalbridge: pid %d remote windows on\n", getpid());
}

static struct client_surface *surface_create(struct surface_funcs *funcs, HWND hwnd, int format, int raw) {
    struct client_surface *surface = original_create(funcs, hwnd, format, raw);
    pthread_mutex_lock(&lock);
    if (!original_update) install(funcs);
    // Адрес мог достаться новой поверхности от уже удалённой.
    for (struct remote **link = &remotes; *link; link = &(*link)->next) {
        if ((*link)->surface != surface) continue;
        struct remote *stale = *link;
        *link = stale->next;
        free(stale);
        break;
    }
    pthread_mutex_unlock(&lock);
    fast_x87();
    last_surface = surface;
    last_hwnd = hwnd;
    return surface;
}

static void hide_icon(void);
static void count_frames(void);

// Браузер Steam должен рисовать через Vulkan: только такую картинку Wine передаёт между процессами. Ключ
// -cef-use-vulkan Steam теряет, когда перезапускает себя сам, и окно становится чёрным. Поэтому дописываем
// параметры прямо в командную строку браузера. Системные библиотеки Windows запоминают её при загрузке, поэтому
// успеть надо до них: первый же open() или pread() в ntdll.so после разбора параметров процесса. Одного open() мало: программу,
// которую открыла другая, Wine успевает загрузить без него, и 32-битные игры из Steam оставались без своих настроек.
// Предел падений графики снят: после третьего браузер перешёл бы на обычную отрисовку, а она у Wine чёрная.
// Частичная перерисовка выключена: изображений у окна несколько, в части из них оставался старый фон, и всё окно мигало.
static int vulkan_checked, wants_quick;

// Windows-часть Wine загружается чуть позже самой игры, поэтому пробуем на каждом следующем файле, пока не выйдет.
static void try_quick(void) {
    int done = quick_calls();
    if (done < 0) return;
    wants_quick = 0;
    if (verbose()) fprintf(stderr, "metalbridge: pid %d quick calls %s\n", getpid(), done ? "on" : "refused");
}
static void apply_options(char *parameters, const char *command);

static void force_vulkan(void) {
    struct text { uint16_t length, capacity; uint16_t *buffer; } *line;
    static const char extra[] = " --ui-disable-partial-swap --disable-gpu-process-crash-limit --use-angle=vulkan --enable-features=Vulkan,DefaultANGLEVulkan,VulkanFromANGLE,PlatformHEVCDecoderSupport,NetworkServiceInProcess2";
    char *(*current_teb)(void) = (char *(*)(void))dlsym(RTLD_DEFAULT, "NtCurrentTeb");
    char *teb = current_teb ? current_teb() : NULL, *peb = teb ? *(char **)(teb + 0x60) : NULL, *parameters = peb ? *(char **)(peb + 0x20) : NULL;
    if (!parameters) return;
    vulkan_checked = 1;
    line = (struct text *)(parameters + 0x70);
    size_t count = line->length / 2, added = sizeof(extra) - 1;
    char *plain = line->buffer && count ? malloc(count + 1) : NULL;
    if (!plain) return;
    for (size_t i = 0; i < count; i++) plain[i] = line->buffer[i] < 128 ? (char)line->buffer[i] : '?';
    plain[count] = 0;
    apply_options(parameters, plain);
    // Дочерним процессам (--type=...) браузер передаст режим сам.
    int needed = strcasestr(plain, "\\steamwebhelper.exe") && !strstr(plain, "--type=") && !strstr(plain, "--ui-disable-partial-swap");
    free(plain);
    if (!needed || (count + added + 1) * 2 > 0xFFFE) return;
    uint16_t *longer = malloc((count + added + 1) * 2);
    if (!longer) return;
    memcpy(longer, line->buffer, count * 2);
    for (size_t i = 0; i <= added; i++) longer[count + i] = (uint16_t)extra[i];
    line->buffer = longer;
    line->length = (uint16_t)((count + added) * 2);
    line->capacity = line->length + 2;
    if (verbose()) fprintf(stderr, "metalbridge: pid %d vulkan forced\n", getpid());
}

// Настройки скорости, которые Basalt задал этой игре. Файл BASALT_GAMES: папка игры, табуляция, ключи через пробел:
//   dx12  вторая копия движка с DirectX 12
//   max=1280x832  разрешений больше этого игре не показывать
//   quick 32-битным играм: переходы между Windows- и Mac-частью без системных вызовов (quickcalls.c)
//   calm  DirectX 9 без отдельного потока отрисовки (см. ниже)
//   fps=60  предел кадров с ровным ритмом     fx=1.5  чёткое увеличение MetalFX     hud  счётчик кадров     x87  см. fastx87.c
// DXMT читает переменные Windows, а их игра получает от Steam, поэтому дописываем прямо в её окружение.
static int game_folder(const char *exe, char *name, size_t size);

static int game_options(const char *exe, char *options, size_t size) {
    char folder[300], line[600];
    const char *list = getenv("BASALT_GAMES");
    FILE *file = list && game_folder(exe, folder, sizeof(folder)) ? fopen(list, "r") : NULL;
    if (!file) return 0;
    size_t length = strlen(folder);
    int found = 0;
    while (!found && fgets(line, sizeof(line), file)) {
        line[strcspn(line, "\r\n")] = 0;
        found = !strncasecmp(line, folder, length) && line[length] == '\t';
    }
    fclose(file);
    if (found) snprintf(options, size, " %s ", line + length + 1);
    return found;
}

// Папка игры в steamapps/common. У многих игр есть своё окно запуска, и саму игру оно открывает без полного пути, просто
// «cof.exe»: тогда смотрим, в какой папке она запущена.
static int game_folder(const char *exe, char *name, size_t size) {
    char current[1200];
    const char *start = strcasestr(exe, "\\steamapps\\common\\"), *end = "\\";
    if (start) start += 18;
    else if (!strstr(exe, ":\\") && *exe != '/' && *exe != '-' && strcasestr(exe, ".exe") && getcwd(current, sizeof(current))) {
        strncat(current, "/", sizeof(current) - strlen(current) - 1);
        start = strcasestr(current, "/steamapps/common/");
        if (start) start += 18, end = "/";
    }
    size_t length = start ? strcspn(start, end) : 0;
    if (!length || !start[length] || length >= size) return 0;
    memcpy(name, start, length);
    name[length] = 0;
    return 1;
}

// Длина вместе с завершающей пустой строкой, в символах. 0: конца не видно.
static size_t environment_length(const uint16_t *block) {
    size_t count = 0;
    while (block[count] || block[count + 1]) if (++count > 200000) return 0;
    return count + 2;
}

// Окружение 32-битной игры обязано лежать в нижних 4 ГБ, поэтому память просим у самого Wine. Аргументы его функции внутри
// ntdll.so принимают по правилам Mac, а не Windows.
static uint16_t *longer_environment(const uint16_t *old, const char *extra, size_t used, int is_low) {
    size_t count = old ? environment_length(old) : 0, size;
    if (!count) return NULL;
    count--, size = (count + used + 2) * 2;
    uint16_t *longer = NULL;
    if (is_low) {
        int (*allocate)(void *, void **, uintptr_t, size_t *, uint32_t, uint32_t) = dlsym(RTLD_DEFAULT, "NtAllocateVirtualMemory");
        void *place = NULL;
        if (!allocate || allocate((void *)-1, &place, 0x7fffffff, &size, 0x103000 /* сразу с памятью, сверху вниз: внизу место самой игры */, 4 /* чтение и запись */)) return NULL;
        longer = place;
    } else longer = calloc(1, size);
    if (!longer) return NULL;
    memcpy(longer, old, count * 2);
    for (size_t i = 0; i < used; i++) longer[count + i] = (uint16_t)(unsigned char)extra[i];
    longer[count + used] = 0;
    return longer;
}

// Параметры процесса, какими их видит 32-битная программа. NULL: программа 64-битная, до них ещё не дошло или уже поздно:
// Windows переложила их в свою кучу, и чужую память туда подставлять нельзя.
static char *narrow_parameters(void) {
    char *(*current_teb)(void) = (char *(*)(void))dlsym(RTLD_DEFAULT, "NtCurrentTeb");
    char *teb = current_teb ? current_teb() : NULL;
    int32_t offset = teb ? *(int32_t *)(teb + 0x180c) : 0;
    uint32_t peb = offset > 0 ? *(uint32_t *)(teb + offset + 0x30) : 0;
    char *place = (char *)(uintptr_t)peb;
    if (!place) return NULL;
    if (*(uint32_t *)(place + 0x18) /* куча уже есть */) {
        if (verbose()) fprintf(stderr, "metalbridge: pid %d options came too late\n", getpid());
        return NULL;
    }
    return (char *)(uintptr_t)*(uint32_t *)(place + 0x10);
}

static void apply_options(char *parameters, const char *command) {
    char options[600], extra[300] = "", config[200] = "";
    if (!game_options(command, options, sizeof(options))) return;
    wants_quick = strstr(options, " quick ") && narrow_parameters();
    const char *fps = strstr(options, " fps="), *fx = strstr(options, " fx=");
    double scale = fx ? strtod(fx + 4, NULL) : 0;
    int limit = fps ? atoi(fps + 5) : 0;
    if (scale > 1 && scale <= 3) snprintf(config, sizeof(config), "d3d11.metalSpatialUpscaleFactor=%.4f;", scale);
    if (limit >= 20 && limit <= 360) snprintf(config + strlen(config), sizeof(config) - strlen(config), "d3d11.preferredMaxFrameRate=%d;", limit);
    int used = 0;
    if (config[0]) used += snprintf(extra, sizeof(extra), "DXMT_CONFIG=%s", config) + 1;
    // Поток игры и поток отрисовки в wined3d ждут друг друга в пустом цикле и держат лишнее ядро целиком. В одном потоке та
    // же картинка в 60 кадров стоит 41% процессора вместо 140%, а тяжёлая сцена идёт не медленнее (Engine/README.md).
    if (strstr(options, " calm ")) used += snprintf(extra + used, sizeof(extra) - (size_t)used, "WINE_D3D_CONFIG=csmt=0x0") + 1;
    if (!used) return;
    if (scale > 1) used += snprintf(extra + used, sizeof(extra) - (size_t)used, "DXMT_METALFX_SPATIAL_SWAPCHAIN=1") + 1;

    uint16_t **block = (uint16_t **)(parameters + 0x80), *longer = longer_environment(*block, extra, (size_t)used, 0);
    if (!longer) return;
    *block = longer;
    *(uint64_t *)(parameters + 0x3F0) = environment_length(longer) * 2;
    // У 32-битной игры своя копия окружения, и к этому времени она уже готова. Меняем и её.
    char *narrow = narrow_parameters();
    if (narrow) {
        uint32_t *place = (uint32_t *)(narrow + 0x48);
        uint16_t *low = *place ? longer_environment((uint16_t *)(uintptr_t)*place, extra, (size_t)used, 1) : NULL;
        if (low) *place = (uint32_t)(uintptr_t)low, *(uint32_t *)(narrow + 0x290) = (uint32_t)(environment_length(low) * 2);
    }
    if (verbose()) fprintf(stderr, "metalbridge: pid %d options%s\n", getpid(), options);
}

static int early_open(const char *path, int flags, ...) {
    va_list list;
    va_start(list, flags);
    int mode = flags & O_CREAT ? va_arg(list, int) : 0;
    va_end(list);
    if (!vulkan_checked) force_vulkan();
    if (wants_quick) try_quick();
    return open(path, flags, mode);
}

// Браузер Steam держит шесть процессов, и в каждом движок Chromium, libcef.dll на 216 МБ. Разделы внутри файла выровнены на
// 512 байт, а не на страницу, поэтому Wine не может отобразить их и читает в память: у каждого процесса своя копия, вместе
// 1,3 ГБ одинаковых данных. Здесь большие разделы один раз сохраняются в Cache/pages уже выровненными, и все процессы
// отображают один и тот же файл: память общая, а при нехватке система просто выбросит её, ничего не записывая на диск.
// Сам libcef.dll не меняется. Слепок привязан к номеру, размеру и времени файла: после обновления Steam сделается новый.
// Если что-то не так, остаётся обычное чтение.
static int shares_pages;

static int page_file(int fd, off_t offset, size_t size, const void *data) {
    char path[1200], name[1400], fresh[1440], current[PATH_MAX];
    const char *games = getenv("BASALT_GAMES"), *slash = games ? strrchr(games, '/') : NULL, *base;
    struct stat file, page;
    if (!slash || fcntl(fd, F_GETPATH, current) || !(base = strrchr(current, '/')) || strcasecmp(base + 1, "libcef.dll") || fstat(fd, &file)) return -1;
    if (snprintf(path, sizeof(path), "%.*s/Cache", (int)(slash - games), games) >= (int)sizeof(path) - 8) return -1;
    mkdir(path, 0755);
    strcat(path, "/pages");
    mkdir(path, 0755);
    snprintf(name, sizeof(name), "%s/%llx-%llx-%lx%09lx-%lx%09lx-%llx-%zx", path, (unsigned long long)file.st_ino, (unsigned long long)file.st_size,
             file.st_mtimespec.tv_sec, file.st_mtimespec.tv_nsec, file.st_ctimespec.tv_sec, file.st_ctimespec.tv_nsec, (unsigned long long)offset, size);
    int own = open(name, O_RDONLY | O_CLOEXEC);
    if (own >= 0 && !fstat(own, &page) && (size_t)page.st_size == size) return own;
    if (own >= 0) close(own);
    // Пишем во временный и переименовываем: недописанный слепок никто не увидит.
    snprintf(fresh, sizeof(fresh), "%s.%d", name, getpid());
    own = open(fresh, O_RDWR | O_CREAT | O_TRUNC | O_CLOEXEC, 0644);
    if (own < 0) return -1;
    for (size_t done = 0; done < size;) {
        ssize_t part = write(own, (const char *)data + done, size - done > (64u << 20) ? 64u << 20 : size - done);
        if (part <= 0) { close(own); unlink(fresh); return -1; }
        done += (size_t)part;
    }
    // Сначала на диск, потом имя: иначе после сбоя питания остался бы слепок нужного размера с мусором внутри.
    fcntl(own, F_FULLFSYNC);
    if (rename(fresh, name)) { close(own); unlink(fresh); return -1; }
    // Слепки прежней версии Steam больше не нужны. Кто ещё работает с ними, тот их дочитает: удаляется только имя.
    char version[80], old[1500];
    int known = snprintf(version, sizeof(version), "%llx-%llx-%lx%09lx-%lx%09lx-", (unsigned long long)file.st_ino, (unsigned long long)file.st_size,
                         file.st_mtimespec.tv_sec, file.st_mtimespec.tv_nsec, file.st_ctimespec.tv_sec, file.st_ctimespec.tv_nsec);
    DIR *folder = opendir(path);
    for (struct dirent *entry; folder && (entry = readdir(folder));)
    {
        // Недописанный слепок кончается номером процесса. Если процесса уже нет, дописывать его некому.
        const char *writer = strchr(entry->d_name + 1, '.');
        int is_old = strncmp(entry->d_name, version, (size_t)known) != 0, is_lost = writer && atoi(writer + 1) > 0 && kill(atoi(writer + 1), 0) && errno == ESRCH;
        if (entry->d_name[0] != '.' && (is_lost || (is_old && !writer)) && snprintf(old, sizeof(old), "%s/%s", path, entry->d_name) < (int)sizeof(old)) unlink(old);
    }
    if (folder) closedir(folder);
    return own;
}

// Обработчики сигналов Wine сначала ставят gs для macOS, а в конце возвращают его программе. При быстрых переходах (quickcalls.c)
// второе не нужно. Первое оставляем: защита от копирования могла его испортить. Различаем по полю Self, оно есть только у TEB.
static void (*original_base)(uint64_t);
static void set_base(uint64_t base) { if (!quick_calls_on || *(uint64_t *)(base + 0x30) != base) original_base(base); }

// Поток ставят на паузу (SIGUSR1) ровно тогда, когда он ошибся адресом. macOS готовит вход в обработчик паузы и тут же доставляет
// ошибку, а Wine видит её в первой команде _sigtramp, считает сбоем внутри обработчика и убивает поток. Такую ошибку пропускаем:
// пауза кончится, команда выполнится ещё раз, и ошибка придёт уже на своём месте. Бывает и в обычном Wine (1 запуск tests/stress.c
// из 42), а с быстрыми переходами заметно чаще.
static void (*fault_handlers[32])(int, siginfo_t *, void *);
static uint64_t signal_entry;

__attribute__((no_stack_protector)) static void on_fault(int number, siginfo_t *info, void *context) {
    if (signal_entry && ((ucontext_t *)context)->uc_mcontext->__ss.__rip == signal_entry) return;
    fault_handlers[number](number, info, context);
}

static int early_sigaction(int number, const struct sigaction *new, struct sigaction *old) {
    if (!new || (number != SIGSEGV && number != SIGBUS) || !(new->sa_flags & SA_SIGINFO)) return sigaction(number, new, old);
    struct sigaction own = *new;
    signal_entry = (uint64_t)dlsym(RTLD_DEFAULT, "_sigtramp");
    fault_handlers[number] = new->sa_sigaction;
    own.sa_sigaction = on_fault;
    return sigaction(number, &own, old);
}

static ssize_t early_pread(int fd, void *to, size_t size, off_t offset) {
    if (!vulkan_checked) force_vulkan();
    if (wants_quick) try_quick();
    ssize_t result = pread(fd, to, size, offset);
    // Мелкие разделы и те, куда программа пишет, не стоят возни.
    if (!shares_pages || size < (4u << 20) || result != (ssize_t)size || (uintptr_t)to % 4096) return result;
    int saved = errno, own = page_file(fd, offset, size, to);
    if (own >= 0) {
        void *place = mmap(to, size & ~(size_t)4095, PROT_READ | PROT_WRITE, MAP_FIXED | MAP_PRIVATE, own, 0);
        // Прежнее содержимое MAP_FIXED при ошибке не трогает. Неполную последнюю страницу оставляем как прочитана.
        if (verbose()) fprintf(stderr, "metalbridge: pid %d shared %zu MB: %s\n", getpid(), size >> 20, place == to ? "yes" : strerror(errno));
        close(own);
    }
    errno = saved;
    return result;
}

// Видео в играх. winegstreamer разбирает ролик на очереди картинки и звука, и каждая держит не больше 2 МБ. В тяжёлых
// роликах (Resident Evil Village, 1080p) очередь картинки заполняется раньше, чем в файле попадётся звук: разбор
// встаёт, а игра ждёт звук и замирает навсегда. Поэтому по объёму очередь расширяем. Число кадров в ней GStreamer
// увеличивает сам и только когда соседняя очередь пуста, так что лишнюю память это не занимает.
static void *(*original_make)(const char *factory, const char *name);
static void (*set_properties)(void *object, const char *name, ...);

static void *make_element(const char *factory, const char *name) {
    void *element = original_make(factory, name);
    if (element && set_properties && !strcmp(factory, "decodebin")) {
        set_properties(element, "max-size-bytes", 96u << 20, NULL);
        if (verbose()) fprintf(stderr, "metalbridge: pid %d video queue widened\n", getpid());
    }
    return element;
}

// WASD при русской раскладке. Игра спрашивает Windows, какая буква на клавише W, и настоящая Windows при любой раскладке
// отвечает «W». Wine на Mac отвечает «Ц», и игры вроде GTA: San Andreas такую клавишу пропускают. Ответ он собирает в
// macdrv_MapVirtualKeyEx: UCKeyTranslate, затем RtlUpcaseUnicodeChar. Вторую функцию winemac.so больше нигде не зовёт, поэтому
// поправка в ней не задевает набор текста: в чате по-русски пишется как раньше.
static int (*original_translate)(const void *, uint16_t, uint16_t, uint32_t, uint32_t, uint32_t, uint32_t *, unsigned long, unsigned long *, uint16_t *);
static uint16_t (*original_upcase)(uint16_t);
static _Thread_local uint16_t asked_key = 0xffff;

static int translate_key(const void *layout, uint16_t key, uint16_t action, uint32_t modifiers, uint32_t type, uint32_t options, uint32_t *dead,
                         unsigned long size, unsigned long *length, uint16_t *text) {
    asked_key = key;
    return original_translate(layout, key, action, modifiers, type, options, dead, size, length, text);
}

static uint16_t upcase_key(uint16_t letter) {
    // Клавиши Mac по порядку номеров, как они подписаны на американской клавиатуре.
    static const char letters[] = "ASDFHGZXCV\0BQWERYT\0\0\0\0\0\0\0\0\0\0\0\0\0OU\0IP\0LJ\0K\0\0\0\0NM";
    // Только греческие, кириллические и дальше: у латинских раскладок вроде турецкой на этих местах свои буквы.
    if (letter >= 0x370 && asked_key < sizeof(letters) - 1 && letters[asked_key]) return (uint16_t)letters[asked_key];
    return original_upcase(letter);
}

// Подменяет в winemac.so вызовы client_surface_create, чтобы узнавать о новых поверхностях, dlsym (см. lowgl.c) и буквы клавиш.
// «Баланс» и «Быстро»: Basalt показывает игре экран поменьше, но игра с настоящим полноэкранным режимом может попросить разрешение
// побольше, и система его даст. Для такой игры (ключ max=1280x832) в списке разрешений нет ничего больше этого экрана, а просьба о
// большем становится просьбой о нём. Обе функции Windows-часть зовёт через таблицу в win32u.so, там их и подменяем.
static uint32_t most_width, most_height;
static int (*original_list)(void *, uint32_t, char *, uint32_t);
static int (*original_change)(void *, char *, void *, uint32_t, void *);

// DEVMODEW: ширина и высота лежат по смещениям 172 и 176, отметки, какие поля заполнены, по 72.
static int is_beyond(const char *mode) {
    uint32_t width, height;
    memcpy(&width, mode + 172, 4), memcpy(&height, mode + 176, 4);
    return width > most_width || height > most_height;
}
static void fit(char *mode) { memcpy(mode + 172, &most_width, 4), memcpy(mode + 176, &most_height, 4); }

static int list_mode(void *device, uint32_t number, char *mode, uint32_t flags) {
    int found = original_list(device, number, mode, flags);
    if (found && mode && is_beyond(mode)) fit(mode);
    return found;
}

static int change_mode(void *device, char *mode, void *window, uint32_t flags, void *extra) {
    uint32_t fields = 0;
    char own[220];
    if (mode) memcpy(&fields, mode + 72, 4);
    if (fields & 0x180000 && is_beyond(mode)) {
        memcpy(own, mode, sizeof(own)), fit(own);
        if (verbose()) fprintf(stderr, "metalbridge: pid %d bigger mode refused\n", getpid());
        return original_change(device, own, window, flags, extra);
    }
    return original_change(device, mode, window, flags, extra);
}

static void limit_modes(const struct mach_header *header, intptr_t slide, const char *path) {
    void *library = most_width ? dlopen(path, RTLD_NOLOAD | RTLD_LAZY) : NULL;
    original_list = library ? dlsym(library, "NtUserEnumDisplaySettings") : NULL;
    original_change = library ? dlsym(library, "NtUserChangeDisplaySettings") : NULL;
    if (!original_list || !original_change) return;
    const struct load_command *command = (const void *)((const struct mach_header_64 *)header + 1);
    for (uint32_t i = 0; i < header->ncmds; i++, command = (const void *)((const char *)command + command->cmdsize)) {
        const struct segment_command_64 *segment = (const void *)command;
        if (command->cmd != LC_SEGMENT_64 || strncmp(segment->segname, "__DATA", 6)) continue;
        void **place = (void **)(slide + segment->vmaddr), **end = (void **)(slide + segment->vmaddr + segment->vmsize);
        for (; place < end; place++) {
            if (*place != (void *)original_list && *place != (void *)original_change) continue;
            uintptr_t page = (uintptr_t)place & ~(uintptr_t)(getpagesize() - 1);
            if (vm_protect(mach_task_self(), page, (vm_size_t)getpagesize(), 0, VM_PROT_READ | VM_PROT_WRITE | VM_PROT_COPY)) continue;
            *place = *place == (void *)original_list ? (void *)list_mode : (void *)change_mode;
            if (verbose()) fprintf(stderr, "metalbridge: pid %d modes limited to %ux%u\n", getpid(), most_width, most_height);
        }
    }
}

static void image_added(const struct mach_header *header, intptr_t slide) {
    Dl_info info;
    if (!dladdr(header, &info) || !info.dli_fname) return;
    if (strstr(info.dli_fname, "/win32u.so")) return limit_modes(header, slide, info.dli_fname);
    int early = strstr(info.dli_fname, "/x86_64-unix/ntdll.so") != NULL;
    int video = strstr(info.dli_fname, "/winegstreamer.so") != NULL;
    if (!early && !video && !strstr(info.dli_fname, "/winemac.so")) return;
    if (!early && !video) hide_icon(), count_frames();
    const struct segment_command_64 *linkedit = NULL;
    const struct symtab_command *symtab = NULL;
    const struct dysymtab_command *dysymtab = NULL;
    const struct load_command *first = (const void *)((const struct mach_header_64 *)header + 1), *command = first;
    for (uint32_t i = 0; i < header->ncmds; i++, command = (const void *)((const char *)command + command->cmdsize)) {
        if (command->cmd == LC_SYMTAB) symtab = (const void *)command;
        if (command->cmd == LC_DYSYMTAB) dysymtab = (const void *)command;
        if (command->cmd == LC_SEGMENT_64 && !strcmp(((const struct segment_command_64 *)command)->segname, "__LINKEDIT")) linkedit = (const void *)command;
    }
    if (!linkedit || !symtab || !dysymtab) return;
    const char *base = (const char *)(slide + linkedit->vmaddr - linkedit->fileoff);
    const struct nlist_64 *symbols = (const void *)(base + symtab->symoff);
    const uint32_t *indirect = (const void *)(base + dysymtab->indirectsymoff);
    command = first;
    for (uint32_t i = 0; i < header->ncmds; i++, command = (const void *)((const char *)command + command->cmdsize)) {
        const struct segment_command_64 *segment = (const void *)command;
        if (command->cmd != LC_SEGMENT_64 || strcmp(segment->segname, "__DATA")) continue;
        const struct section_64 *section = (const void *)(segment + 1);
        for (uint32_t s = 0; s < segment->nsects; s++, section++) {
            if ((section->flags & SECTION_TYPE) != S_LAZY_SYMBOL_POINTERS) continue;
            void **pointers = (void **)(slide + section->addr);
            for (uint32_t p = 0; p < section->size / sizeof(void *); p++) {
                uint32_t symbol = indirect[section->reserved1 + p];
                if (symbol & (INDIRECT_SYMBOL_ABS | INDIRECT_SYMBOL_LOCAL)) continue;
                const char *name = base + symtab->stroff + symbols[symbol].n_un.n_strx;
                if (early) {
                    if (!strcmp(name, "_open")) pointers[p] = early_open;
                    if (!strcmp(name, "_pread")) pointers[p] = early_pread;
                    if (!strcmp(name, "_sigaction")) pointers[p] = early_sigaction;
                    if (!strcmp(name, "__thread_set_tsd_base")) original_base = pointers[p], pointers[p] = set_base;
                } else if (video) {
                    if (!strcmp(name, "_g_object_set")) set_properties = pointers[p];
                    if (!strcmp(name, "_gst_element_factory_make")) original_make = pointers[p], pointers[p] = make_element;
                } else if (!strcmp(name, "_client_surface_create")) original_create = pointers[p], pointers[p] = surface_create;
                else if (!strcmp(name, "_dlsym")) pointers[p] = low_gl_symbol;
                else if (!strcmp(name, "_UCKeyTranslate")) original_translate = pointers[p], pointers[p] = translate_key;
                else if (!strcmp(name, "_RtlUpcaseUnicodeChar")) original_upcase = pointers[p], pointers[p] = upcase_key;
            }
        }
    }
}

// DirectX 12. D3DMetal от Apple требует другого устройства ntdll, поэтому для таких игр рядом лежит вторая копия движка:
// Engine/dx12/wine. Процесс игры с ключом dx12 сразу после старта переходит туда, а всё, что игра запустит не из своей
// папки, возвращается обратно. Steam и остальные игры живут в обычном движке и ничего не замечают: wineserver общий.
static void choose_engine(int count, char **arguments) {
    static const char usual[] = "/Engine/wine/", special[] = "/Engine/dx12/wine/";
    char path[2048], other[2100], library[2200], options[600];
    uint32_t size = sizeof(path);
    if (count < 2 || _NSGetExecutablePath(path, &size)) return;
    const char *here = strstr(path, special);
    int is_special = here != NULL;
    if (!here) here = strstr(path, usual);
    int wanted = game_options(arguments[1], options, sizeof(options)) && strstr(options, " dx12 ");
    if (!here || wanted == is_special) return;
    const char *rest = here + strlen(is_special ? special : usual);
    int root = (int)(here - path);
    snprintf(other, sizeof(other), "%.*s%s%s", root, path, wanted ? special : usual, rest);
    snprintf(library, sizeof(library), "%.*s%slib/external/libd3dshared.dylib", root, path, special);
    if (access(other, X_OK) || (wanted && access(library, R_OK))) return;   // файлы Apple не подключены: играем как раньше
    if (wanted) setenv("BASALT_D3DSHARED", library, 1); else unsetenv("BASALT_D3DSHARED");
    if (verbose()) fprintf(stderr, "metalbridge: pid %d %s engine\n", getpid(), wanted ? "dx12" : "usual");
    char *first = arguments[0];
    arguments[0] = other;
    execv(other, arguments);
    arguments[0] = first;
}

// macOS хранит результат localtime() в ячейке потока 0x60, а в копии для DirectX 12 код Windows ждёт там адрес PEB.
static struct tm *own_localtime(const time_t *moment) {
    static _Thread_local struct tm result;
    return localtime_r(moment, &result);
}
__attribute__((used, section("__DATA,__interpose"))) static struct { void *replacement, *original; } time_pair = {(void *)own_localtime, (void *)localtime};

// Счётчик кадров Apple включаем только играм: в окнах самого Steam он бы мешал.
static void enable_counter(int count, char **arguments) {
    char options[600];
    for (int i = 0; i < count; i++) if (game_options(arguments[i], options, sizeof(options)) && strstr(options, " hud ")) {
        setenv("MTL_HUD_ENABLED", "1", 1);
        if (verbose()) fprintf(stderr, "metalbridge: pid %d frame counter on\n", getpid());
        return;
    }
}

// Итог игры: сколько она шла и сколько кадров показала. Считаем там, где кадр берёт место на экране: у Metal это
// nextDrawable (DirectX 10, 11, 12 и Vulkan), у OpenGL flushBuffer (DirectX 9). Раз в 5 секунд пишем строку в
// Played/<номер процесса>.txt рядом со списком игр, читает её Basalt. Процессы без кадров ничего не пишут.
// Поля через табуляцию: папка игры, начало (unix), секунд всего, миллисекунд с картинкой, кадров, секунд медленнее 25 кадров.
static char played_folder[300], played_file[1200];
static _Atomic unsigned frames_shown;
static _Atomic uint64_t frame_moment, longest_gap;      // в тиках mach

static int traces;

// Отчего замерла картинка. Пока идёт запись, раз в 100 мс на кадре запоминаем счётчики. Если кадр держался дольше четверти секунды,
// разница между ними и есть всё, что случилось за это время. Строки пишет write_trace, разбирает Freeze.swift.
typedef struct { uint64_t moment, spent, graphics, read, unpacked, returned; int64_t memory; unsigned shaders; } STAGE;
#define FREEZES 32
static STAGE freezes[FREEZES];                   // moment здесь длина кадра в наносекундах
static _Atomic unsigned freezes_seen, freezes_told;
static _Atomic uint64_t graphics_spent, graphics_since;
static _Atomic unsigned graphics_busy, shaders_made;

// Сколько времени хоть один поток готовил шейдеры. Замков нет: игру могут остановить посреди вызова, и замок остался бы закрытым.
static void begin_graphics(void) {
    if (!atomic_fetch_add(&graphics_busy, 1)) atomic_store(&graphics_since, clock_gettime_nsec_np(CLOCK_UPTIME_RAW));
}
static void end_graphics(void) {
    uint64_t since = atomic_load(&graphics_since), now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    if (atomic_fetch_sub(&graphics_busy, 1) == 1 && now > since) atomic_fetch_add(&graphics_spent, now - since);
    atomic_fetch_add_explicit(&shaders_made, 1, memory_order_relaxed);
}

static id (*original_library)(id, SEL, id, id *), (*original_render)(id, SEL, id, unsigned long, id *, id *), (*original_compute)(id, SEL, id, unsigned long, id *, id *);
static id make_library(id self, SEL command, id data, id *error) {
    begin_graphics();
    id result = original_library(self, command, data, error);
    end_graphics();
    return result;
}
static id make_render(id self, SEL command, id about, unsigned long options, id *reflection, id *error) {
    begin_graphics();
    id result = original_render(self, command, about, options, reflection, error);
    end_graphics();
    return result;
}
static id make_compute(id self, SEL command, id about, unsigned long options, id *reflection, id *error) {
    begin_graphics();
    id result = original_compute(self, command, about, options, reflection, error);
    end_graphics();
    return result;
}

// Класс видеокарты у каждого Mac свой, поэтому узнаём его у первого кадра.
static void watch_shaders(id layer) {
    static _Atomic int done;
    if (atomic_exchange(&done, 1)) return;
    id device = ((id (*)(id, SEL))objc_msgSend)(layer, sel_registerName("device"));
    Class class = device ? object_getClass(device) : NULL;
    struct { const char *name; IMP new; void *original; } calls[] = {
        {"newLibraryWithData:error:", (IMP)make_library, &original_library},
        {"newRenderPipelineStateWithDescriptor:options:reflection:error:", (IMP)make_render, &original_render},
        {"newComputePipelineStateWithDescriptor:options:reflection:error:", (IMP)make_compute, &original_compute},
    };
    for (int i = 0; class && i < 3; i++) {
        Method method = class_getInstanceMethod(class, sel_registerName(calls[i].name));
        if (!method) continue;
        *(IMP *)calls[i].original = method_getImplementation(method);
        method_setImplementation(method, calls[i].new);
    }
}

static void read_stage(STAGE *stage) {
    static mach_port_t host;
    if (!host) host = mach_host_self();
    struct rusage_info_v2 own = {0};
    proc_pid_rusage(getpid(), RUSAGE_INFO_V2, (rusage_info_t *)&own);
    struct rusage use;
    getrusage(RUSAGE_SELF, &use);
    vm_statistics64_data_t pages = {0};
    mach_msg_type_number_t size = HOST_VM_INFO64_COUNT;
    host_statistics64(host, HOST_VM_INFO64, (host_info64_t)&pages, &size);
    uint64_t since = atomic_load(&graphics_since), now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW), running = atomic_load(&graphics_busy) && now > since ? now - since : 0;
    *stage = (STAGE){.moment = now, .spent = (use.ru_utime.tv_sec + use.ru_stime.tv_sec) * 1000000000ull + (use.ru_utime.tv_usec + use.ru_stime.tv_usec) * 1000ull,
        .graphics = atomic_load(&graphics_spent) + running, .read = own.ri_diskio_bytesread, .unpacked = pages.decompressions * vm_kernel_page_size,
        .returned = pages.swapins * vm_kernel_page_size, .memory = (int64_t)own.ri_phys_footprint, .shaders = atomic_load_explicit(&shaders_made, memory_order_relaxed)};
}

static void note_freeze(void) {
    static atomic_flag busy = ATOMIC_FLAG_INIT;
    static STAGE last;
    static uint64_t shown;
    if (atomic_flag_test_and_set(&busy)) return;
    uint64_t now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW), gap = shown ? now - shown : 0;
    shown = now;
    if (!last.moment || now - last.moment > 100000000) {
        STAGE fresh;
        read_stage(&fresh);
        unsigned seen = atomic_load(&freezes_seen);
        if (gap > 250000000 && last.moment && seen - atomic_load(&freezes_told) < FREEZES) {
            freezes[seen % FREEZES] = (STAGE){.moment = gap, .spent = fresh.spent - last.spent, .graphics = fresh.graphics > last.graphics ? fresh.graphics - last.graphics : 0,
                .read = fresh.read - last.read, .unpacked = fresh.unpacked - last.unpacked, .returned = fresh.returned - last.returned,
                .memory = fresh.memory - last.memory, .shaders = fresh.shaders - last.shaders};
            atomic_store(&freezes_seen, seen + 1);
        }
        last = fresh;
    }
    atomic_flag_clear(&busy);
}

static void note_frame(void) {
    if (traces) note_freeze();
    uint64_t now = mach_absolute_time(), before = atomic_exchange_explicit(&frame_moment, now, memory_order_relaxed);
    atomic_fetch_add_explicit(&frames_shown, 1, memory_order_relaxed);
    if (before && now > before && now - before > atomic_load_explicit(&longest_gap, memory_order_relaxed)) atomic_store_explicit(&longest_gap, now - before, memory_order_relaxed);
}
static id (*original_drawable)(id, SEL);
static void (*original_flush)(id, SEL);


// Предел кадров для DirectX 9: он идёт через OpenGL, и DXMT о нём не знает. Без предела игра рисует 120 кадров для экрана,
// который показывает 60, и только греет Mac. Кадр отдаём сразу, а ждём после него: управление не запаздывает.
static uint64_t frame_length;                    // в тиках mach, 0: без предела

static void flush_buffer(id self, SEL command) {
    static _Thread_local uint64_t next;
    fast_x87_frame();
    note_frame();
    original_flush(self, command);
    if (!frame_length) return;
    uint64_t now = mach_absolute_time();
    // Не успела к сроку: не ждём и отсчитываем заново, иначе игра на 50 кадрах упала бы до 30.
    if (now >= next + frame_length) { next = now; return; }
    next += frame_length;
    mach_wait_until(next);
}

static _Atomic uint64_t picture;                 // размер картинки, который уходит на экран: ширина << 32 | высота

// DirectX 10, 11 и Vulkan берут место для кадра здесь. DXMT предел знает, но только просит macOS показывать кадры реже, а та
// иногда перестаёт это делать, например когда окно закрыто другим: вместо 30 выходило 120. Поэтому ждём и сами, до того как
// взять место. Наш срок на 3% короче: пока просьба DXMT работает, ритм держит она и два ожидания не мешают друг другу.
static id next_drawable(id self, SEL command) {
    static _Thread_local uint64_t next;
    if (frame_length) {
        uint64_t now = mach_absolute_time(), length = frame_length - frame_length * 3 / 100;
        if (now < next) mach_wait_until(next), now = next;
        // Опоздала меньше чем на кадр: срок не сдвигаем, иначе в среднем кадров вышло бы меньше предела.
        next = next && now - next < length ? next + length : now + length;
    }
    if (traces) watch_shaders(self);
    note_frame();
    if (traces && atomic_load_explicit(&frames_shown, memory_order_relaxed) % 256 == 1) {
        CGSize size = ((CGSize (*)(id, SEL))objc_msgSend)(self, sel_registerName("drawableSize"));
        atomic_store_explicit(&picture, (uint64_t)size.width << 32 | (uint32_t)size.height, memory_order_relaxed);
    }
    return original_drawable(self, command);
}

static void limit_frames(int count, char **arguments) {
    char options[600];
    const char *fps = count > 1 && game_options(arguments[1], options, sizeof(options)) ? strstr(options, " fps=") : NULL;
    int limit = fps ? atoi(fps + 5) : 0;
    mach_timebase_info_data_t base;
    if (limit < 20 || limit > 360 || mach_timebase_info(&base)) return;
    frame_length = 1000000000ull * base.denom / base.numer / (unsigned)limit;
}

// Почему падали кадры. Раз в 10 секунд добавляем строку в Played/<номер процесса>.trace, разбирает её FrameTrace.swift.
// Поля через табуляцию: секунда игры, кадров, миллисекунд с картинкой, самый долгий кадр (мс), процессор игры (% одного ядра),
// самый занятый поток (% ядра), весь Mac (% всех ядер), память игры (МБ), файл подкачки (МБ), нехватка памяти (1, 2, 4),
// нагрев (0–3), экономия энергии (0, 1), видеокарта (%, среднее за отрезок, -1 неизвестно). Кадры и время считает write_played, здесь только редкие вопросы к системе.

static long process_info(const char *name) {
    Class class = objc_getClass("NSProcessInfo");
    id info = class ? ((id (*)(id, SEL))objc_msgSend)((id)class, sel_registerName("processInfo")) : NULL;
    SEL question = sel_registerName(name);
    if (!info || !class_respondsToSelector(object_getClass(info), question)) return 0;
    return !strcmp(name, "thermalState") ? ((long (*)(id, SEL))objc_msgSend)(info, question) : ((signed char (*)(id, SEL))objc_msgSend)(info, question);
}

// Насколько занята видеокарта, в процентах. Общая для всего Mac, но во время игры это почти целиком она. -1: неизвестно.
static int graphics_load(void) {
    static uint32_t service;
    static const void *statistics, *busy;
    static const void *(*property)(uint32_t, const void *, const void *, uint32_t), *(*value)(const void *, const void *);
    static unsigned char (*number)(const void *, long, void *);
    static void (*release)(const void *);
    static int ready;
    if (!ready) {
        ready = -1;
        void *kit = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY);
        void *(*matching)(const char *) = kit ? dlsym(kit, "IOServiceMatching") : NULL;
        uint32_t (*find)(uint32_t, void *) = kit ? dlsym(kit, "IOServiceGetMatchingService") : NULL;
        const void *(*text)(const void *, const char *, uint32_t) = dlsym(RTLD_DEFAULT, "CFStringCreateWithCString");
        property = kit ? dlsym(kit, "IORegistryEntryCreateCFProperty") : NULL;
        value = dlsym(RTLD_DEFAULT, "CFDictionaryGetValue"), number = dlsym(RTLD_DEFAULT, "CFNumberGetValue"), release = dlsym(RTLD_DEFAULT, "CFRelease");
        if (!matching || !find || !text || !property || !value || !number || !release) return -1;
        service = find(0, matching("AGXAccelerator"));
        statistics = text(NULL, "PerformanceStatistics", 0x08000100), busy = text(NULL, "Device Utilization %", 0x08000100);
        if (service && statistics && busy) ready = 1;
    }
    const void *all = ready > 0 ? property(service, statistics, NULL, 0) : NULL, *found = all ? value(all, busy) : NULL;
    int load = -1;
    if (found) number(found, 9 /* int */, &load);
    if (all) release(all);
    return load;
}

static int busiest_thread(void) {
    thread_act_array_t threads;
    mach_msg_type_number_t count;
    int most = 0;
    if (task_threads(mach_task_self(), &threads, &count)) return 0;
    for (unsigned i = 0; i < count; i++) {
        thread_basic_info_data_t info;
        mach_msg_type_number_t size = THREAD_BASIC_INFO_COUNT;
        if (!thread_info(threads[i], THREAD_BASIC_INFO, (thread_info_t)&info, &size) && info.cpu_usage > most) most = info.cpu_usage;
        mach_port_deallocate(mach_task_self(), threads[i]);
    }
    vm_deallocate(mach_task_self(), (vm_address_t)threads, count * sizeof(*threads));
    return most * 100 / TH_USAGE_SCALE;
}

static void write_trace(uint64_t now, uint64_t second, unsigned frames, uint64_t active, int graphics) {
    static uint64_t before, spent, busy, all;
    static mach_timebase_info_data_t base;
    static mach_port_t host;
    static int lines;
    if (!host) host = mach_host_self(), mach_timebase_info(&base);
    uint64_t gap = atomic_exchange_explicit(&longest_gap, 0, memory_order_relaxed);
    struct rusage use;
    getrusage(RUSAGE_SELF, &use);
    uint64_t worked = (use.ru_utime.tv_sec + use.ru_stime.tv_sec) * 1000000000ull + (use.ru_utime.tv_usec + use.ru_stime.tv_usec) * 1000ull;
    host_cpu_load_info_data_t load = {0};
    mach_msg_type_number_t size = HOST_CPU_LOAD_INFO_COUNT;
    host_statistics(host, HOST_CPU_LOAD_INFO, (host_info_t)&load, &size);
    uint64_t idle = load.cpu_ticks[CPU_STATE_IDLE], ran = (uint64_t)load.cpu_ticks[CPU_STATE_USER] + load.cpu_ticks[CPU_STATE_SYSTEM] + load.cpu_ticks[CPU_STATE_NICE];
    task_vm_info_data_t memory = {0};
    size = TASK_VM_INFO_COUNT;
    task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&memory, &size);
    struct xsw_usage swap = {0};
    size_t length = sizeof(swap);
    sysctlbyname("vm.swapusage", &swap, &length, NULL, 0);
    int pressure = 1;
    length = sizeof(pressure);
    sysctlbyname("kern.memorystatus_vm_pressure_level", &pressure, &length, NULL, 0);
    // Первый вызов только запоминает точку отсчёта. Больше 12 часов подряд не записываем.
    if (before && lines++ < 4320) {
        char path[1220];
        snprintf(path, sizeof(path), "%.*s.trace", (int)(strlen(played_file) - 4), played_file);
        FILE *file = fopen(path, "a");
        if (file) {
            static uint64_t told;
            uint64_t size = atomic_load_explicit(&picture, memory_order_relaxed);
            if (size != told) fprintf(file, "size\t%u\t%u\n", (unsigned)(size >> 32), (unsigned)size), told = size;
            // Замирания: freeze, секунда (с точностью до отрезка), длина, процессор игры, подготовка шейдеров (всё в мс), сколько их было,
            // прочитано с диска, распаковано памяти, возвращено из файла подкачки, прибавила память игры (всё в МБ).
            for (unsigned told_freezes = atomic_load(&freezes_told); told_freezes != atomic_load(&freezes_seen); atomic_store(&freezes_told, ++told_freezes)) {
                STAGE f = freezes[told_freezes % FREEZES];
                fprintf(file, "freeze\t%llu\t%llu\t%llu\t%llu\t%u\t%llu\t%llu\t%llu\t%lld\n", second, f.moment / 1000000, f.spent / 1000000, f.graphics / 1000000,
                        f.shaders, f.read >> 20, f.unpacked >> 20, f.returned >> 20, f.memory / 1048576);
            }
            fprintf(file, "%llu\t%u\t%llu\t%llu\t%llu\t%d\t%llu\t%llu\t%llu\t%d\t%ld\t%d\t%d\n", second, frames, active / 1000000,
                    gap * base.numer / base.denom / 1000000, now > before ? (worked - spent) * 100 / (now - before) : 0, busiest_thread(),
                    ran + idle > all ? (ran - busy) * 100 / (ran + idle - all) : 0, (uint64_t)memory.phys_footprint >> 20, (uint64_t)swap.xsu_used >> 20,
                    pressure, process_info("thermalState"), process_info("isLowPowerModeEnabled") != 0, graphics);
            fclose(file);
        }
    }
    before = now, spent = worked, busy = ran, all = ran + idle;
}

static void write_played(void *unused) {
    static uint64_t first, last, active, slow;
    static unsigned seen, total, ticks;
    static long long started;
    uint64_t now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW), passed = last ? now - last : 0;
    unsigned shown = atomic_load_explicit(&frames_shown, memory_order_relaxed), fresh = shown - seen;
    (void)unused;
    last = now, seen = shown;
    if (!first) {
        if (!fresh) return;
        first = now, started = (long long)time(NULL);
        if (traces) write_trace(now, 0, 0, 0, -1);
        return;                                  // первая секунда неполная, её не считаем
    }
    if (fresh) {                                 // свёрнутая или загружающаяся игра кадров не показывает
        total += fresh, active += passed;
        if (fresh * 1e9 < 25.0 * passed) slow++;
    }
    ticks++;
    static int loads, load_count;
    int load = traces ? graphics_load() : -1;
    if (load >= 0) loads += load, load_count++;
    if (traces && ticks % 10 == 0) {
        static unsigned traced;
        static uint64_t shown_before;
        write_trace(now, (now - first) / 1000000000, total - traced, active - shown_before, load_count ? loads / load_count : -1);
        loads = load_count = 0;
        traced = total, shown_before = active;
    }
    if (ticks % 5) return;
    char temporary[1210];
    snprintf(temporary, sizeof(temporary), "%s.new", played_file);
    FILE *file = fopen(temporary, "w");
    if (!file) return;
    fprintf(file, "%s\t%lld\t%llu\t%llu\t%u\t%llu\n", played_folder, started, (now - first) / 1000000000, active / 1000000, total, slow);
    if (!fclose(file)) rename(temporary, played_file);
}

static void find_game(int count, char **arguments) {
    const char *games = getenv("BASALT_GAMES"), *slash = games ? strrchr(games, '/') : NULL;
    if (!slash || count < 2 || !game_folder(arguments[1], played_folder, sizeof(played_folder))) return;
    int root = (int)(slash - games);
    if (snprintf(played_file, sizeof(played_file), "%.*s/Played", root, games) >= (int)sizeof(played_file) - 20) { played_folder[0] = 0; return; }
    mkdir(played_file, 0755);
    snprintf(played_file + strlen(played_file), 20, "/%d.txt", getpid());
    char options[600];
    int known = game_options(arguments[1], options, sizeof(options));
    traces = known && strstr(options, " trace ");
    const char *most = known ? strstr(options, " max=") : NULL;
    if (most && sscanf(most, " max=%ux%u", &most_width, &most_height) != 2) most_width = most_height = 0;
}

static void *replace_method(const char *class_name, const char *name, IMP new) {
    Class class = objc_getClass(class_name);
    Method method = class ? class_getInstanceMethod(class, sel_registerName(name)) : NULL;
    return method ? (void *)method_setImplementation(method, new) : NULL;
}

static void count_frames(void) {
    if (!played_folder[0] || original_drawable) return;
    original_drawable = (id (*)(id, SEL))replace_method("CAMetalLayer", "nextDrawable", (IMP)next_drawable);
    original_flush = (void (*)(id, SEL))replace_method("NSOpenGLContext", "flushBuffer", (IMP)flush_buffer);
    dispatch_source_t timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_global_queue(QOS_CLASS_UTILITY, 0));
    dispatch_source_set_timer(timer, dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), NSEC_PER_SEC, NSEC_PER_SEC / 20);
    dispatch_source_set_event_handler_f(timer, write_played);
    dispatch_resume(timer);
    if (verbose()) fprintf(stderr, "metalbridge: pid %d counting frames: metal %d, opengl %d\n", getpid(), original_drawable != NULL, original_flush != NULL);
}

// Steam состоит из нескольких программ, и Wine даёт каждой с окном свой значок в Dock. Все рабочие окна
// показывает steamwebhelper, поэтому значок оставляем ему, а у самого steam.exe убираем.
static int hides_icon;
static signed char (*original_policy)(id, SEL, long);

static signed char set_policy(id self, SEL command, long policy) {
    return original_policy(self, command, policy == 0 /* обычная программа */ ? 1 /* без значка */ : policy);
}

static void find_steam(int count, char **arguments) {
    for (int i = 0; i < count; i++) {
        const char *name = strcasestr(arguments[i], ".exe");
        if (!name) continue;
        hides_icon = name - arguments[i] >= 6 && !strncasecmp(name - 6, "\\steam", 6);
        return;                                 // дальше идут параметры, там тоже бывают пути
    }
}

static void hide_icon(void) {
    Class app = hides_icon && !original_policy ? objc_getClass("NSApplication") : NULL;
    Method method = app ? class_getInstanceMethod(app, sel_registerName("setActivationPolicy:")) : NULL;
    if (method) original_policy = (signed char (*)(id, SEL, long))method_setImplementation(method, (IMP)set_policy);
    if (hides_icon && verbose()) fprintf(stderr, "metalbridge: pid %d dock icon %s\n", getpid(), original_policy ? "off" : "unchanged");
}

// Отладка без перезапуска Steam: если рядом со списком игр есть папка Debug, новые процессы игр сохраняют в неё
// снимки своих окон (snapshot.c), а при файле Debug/trace.txt со строкой WINEDEBUG ещё и журнал. Окна самого
// Steam снимаются, только если есть файл Debug/all.
static void enable_debug(int count, char **arguments) {
    const char *games = getenv("BASALT_GAMES"), *slash = games ? strrchr(games, '/') : NULL;
    char folder[1024], path[1100], options[600], trace[300] = "";
    if (!slash || snprintf(folder, sizeof(folder), "%.*s/Debug", (int)(slash - games), games) >= (int)sizeof(folder) || access(folder, W_OK)) return;
    int is_game = count > 1 && game_options(arguments[1], options, sizeof(options));
    snprintf(path, sizeof(path), "%s/all", folder);
    if (!is_game && access(path, F_OK)) return;
    setenv("BASALT_BRIDGE_LOG", "1", 1);
    setenv("BASALT_SNAPSHOT", folder, 0);
    snprintf(path, sizeof(path), "%s/trace.txt", folder);
    FILE *file = is_game ? fopen(path, "r") : NULL;
    if (file) {
        if (!fgets(trace, sizeof(trace), file)) trace[0] = 0;
        // Следующие строки вида ИМЯ=значение: переменные для опытов.
        char line[600];
        while (fgets(line, sizeof(line), file)) {
            line[strcspn(line, "\r\n")] = 0;
            char *value = strchr(line, '=');
            if (value) { *value = 0; setenv(line, value + 1, 1); }
        }
        fclose(file);
        trace[strcspn(trace, "\r\n")] = 0;
        setenv("WINEDEBUG", trace, 1);
        snprintf(path, sizeof(path), "%s/%d.log", folder, getpid());
        int log = open(path, O_WRONLY | O_CREAT | O_APPEND, 0644);
        if (log >= 0) { dup2(log, 1); dup2(log, 2); close(log); }
    }
    snprintf(path, sizeof(path), "%.*s/Engine/libsnapshot.dylib", (int)(slash - games), games);
    dlopen(path, RTLD_NOW);
}

// Basalt просит об этом, когда началась игра: большое окно Steam держит сотни мегабайт и рисует само себя.
// Закрываем так же, как крестиком: Steam остаётся работать в фоне.
static void close_windows(void) {
    Class window_class = objc_getClass("WineWindow");
    id app_class = (id)objc_getClass("NSApplication");
    if (!window_class || !app_class) return;
    id windows = SEND(id)(SEND(id)(app_class, sel_registerName("sharedApplication")), sel_registerName("windows"));
    for (unsigned long i = 0, count = SEND(unsigned long)(windows, sel_registerName("count")); i < count; i++) {
        id window = SEND(id, unsigned long)(windows, sel_registerName("objectAtIndex:"), i);
        if (!SEND(signed char, Class)(window, sel_registerName("isKindOfClass:"), window_class) || !SEND(signed char)(window, sel_registerName("isVisible"))) continue;
        CGRect frame = ((CGRect (*)(id, SEL))objc_msgSend_stret)(window, sel_registerName("frame"));
        if (frame.size.width < 800 || frame.size.height < 500) continue;     // вход и диалоги не трогаем
        SEND(signed char, id)(window, sel_registerName("windowShouldClose:"), window);
        if (verbose()) fprintf(stderr, "metalbridge: steam window closed\n");
    }
}

// В режиме argument buffers MoltenVK не всегда дожидается предыдущего шага рисования: размытые фоны в окне Steam
// в каждом кадре получались разными, и при движении курсора всё мерцало. Играм режим оставляем: многим он нужен.
static void steady_browser(int count, char **arguments) {
    for (int i = 0; i < count; i++) if (strcasestr(arguments[i], "\\steamwebhelper.exe")) {
        setenv("MVK_CONFIG_USE_METAL_ARGUMENT_BUFFERS", "0", 1);
        shares_pages = 1;
        int token;
        notify_register_dispatch("app.basalt.close-steam-window", &token, dispatch_get_main_queue(), ^(int t) { (void)t; close_windows(); });
        return;
    }
}

__attribute__((constructor)) static void start(int count, char **arguments) {
    enable_debug(count, arguments);
    choose_engine(count, arguments);
    steady_browser(count, arguments);
    find_steam(count, arguments);
    find_game(count, arguments);
    limit_frames(count, arguments);
    enable_counter(count, arguments);
    _dyld_register_func_for_add_image(image_added);
}
