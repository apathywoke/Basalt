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
#include <dispatch/dispatch.h>
#include <dlfcn.h>
#include <fcntl.h>
#include <stdarg.h>
#include <mach-o/dyld.h>
#include <mach-o/loader.h>
#include <mach-o/nlist.h>
#include <CoreGraphics/CGGeometry.h>
#include <notify.h>
#include <objc/message.h>
#include <objc/runtime.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>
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
void *low_gl_symbol(void *library, const char *name);  // lowgl.c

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
    fast_x87();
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
// успеть надо до них: первый же open() в ntdll.so после разбора параметров процесса.
// Предел падений графики снят: после третьего браузер перешёл бы на обычную отрисовку, а она у Wine чёрная.
// Частичная перерисовка выключена: изображений у окна несколько, в части из них оставался старый фон, и всё окно мигало.
static int vulkan_checked;
static void apply_options(char *parameters, const char *command);

static void force_vulkan(void) {
    struct text { uint16_t length, capacity; uint16_t *buffer; } *line;
    static const char extra[] = " --ui-disable-partial-swap --disable-gpu-process-crash-limit --use-angle=vulkan --enable-features=Vulkan,DefaultANGLEVulkan,VulkanFromANGLE,PlatformHEVCDecoderSupport";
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

static void apply_options(char *parameters, const char *command) {
    char options[600], extra[300] = "", config[200] = "";
    if (!game_options(command, options, sizeof(options))) return;
    const char *fps = strstr(options, " fps="), *fx = strstr(options, " fx=");
    double scale = fx ? strtod(fx + 4, NULL) : 0;
    int limit = fps ? atoi(fps + 5) : 0;
    if (scale > 1 && scale <= 3) snprintf(config, sizeof(config), "d3d11.metalSpatialUpscaleFactor=%.2f;", scale);
    if (limit >= 20 && limit <= 240) snprintf(config + strlen(config), sizeof(config) - strlen(config), "d3d11.preferredMaxFrameRate=%d;", limit);
    if (!config[0]) return;
    int used = snprintf(extra, sizeof(extra), "DXMT_CONFIG=%s", config) + 1;
    if (scale > 1) used += snprintf(extra + used, sizeof(extra) - (size_t)used, "DXMT_METALFX_SPATIAL_SWAPCHAIN=1") + 1;

    uint16_t **block = (uint16_t **)(parameters + 0x80), *old = *block;
    uint64_t *block_size = (uint64_t *)(parameters + 0x3F0);
    if (!old) return;
    size_t count = 0;                           // строки до пустой
    while (old[count] || old[count + 1]) if (++count > 200000) return;
    count++;
    uint16_t *longer = malloc((count + (size_t)used + 2) * 2);
    if (!longer) return;
    memcpy(longer, old, count * 2);
    for (int i = 0; i < used; i++) longer[count + (size_t)i] = (uint16_t)extra[i];
    longer[count + (size_t)used] = 0;
    *block = longer;
    *block_size = (count + (size_t)used + 1) * 2;
    if (verbose()) fprintf(stderr, "metalbridge: pid %d options%s\n", getpid(), options);
}

static int early_open(const char *path, int flags, ...) {
    va_list list;
    va_start(list, flags);
    int mode = flags & O_CREAT ? va_arg(list, int) : 0;
    va_end(list);
    if (!vulkan_checked) force_vulkan();
    return open(path, flags, mode);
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

// Подменяет в winemac.so вызовы client_surface_create, чтобы узнавать о новых поверхностях, и dlsym (см. lowgl.c).
static void image_added(const struct mach_header *header, intptr_t slide) {
    Dl_info info;
    if (!dladdr(header, &info) || !info.dli_fname) return;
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
                } else if (video) {
                    if (!strcmp(name, "_g_object_set")) set_properties = pointers[p];
                    if (!strcmp(name, "_gst_element_factory_make")) original_make = pointers[p], pointers[p] = make_element;
                } else if (!strcmp(name, "_client_surface_create")) original_create = pointers[p], pointers[p] = surface_create;
                else if (!strcmp(name, "_dlsym")) pointers[p] = low_gl_symbol;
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
static id (*original_drawable)(id, SEL);
static void (*original_flush)(id, SEL);

static id next_drawable(id self, SEL command) {
    atomic_fetch_add_explicit(&frames_shown, 1, memory_order_relaxed);
    return original_drawable(self, command);
}

static void flush_buffer(id self, SEL command) {
    atomic_fetch_add_explicit(&frames_shown, 1, memory_order_relaxed);
    original_flush(self, command);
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
        return;                                  // первая секунда неполная, её не считаем
    }
    if (fresh) {                                 // свёрнутая или загружающаяся игра кадров не показывает
        total += fresh, active += passed;
        if (fresh * 1e9 < 25.0 * passed) slow++;
    }
    if (++ticks % 5) return;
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
    enable_counter(count, arguments);
    _dyld_register_func_for_add_image(image_added);
}
