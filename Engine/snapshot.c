// Отладочный снимок собственных окон движка. В обычной работе не подключается.
//
// BASALT_KEYS="12:36,15:124" нажимает клавиши в этих же окнах: секунда от запуска и код клавиши macOS.
//
// Процесс Wine раз в две секунды (или в BASALT_SNAPSHOT_EVERY) сохраняет картинку своих же окон в папку BASALT_SNAPSHOT,
// чтобы видеть, что реально попало на экран. Чужие окна не трогает.
#include <CoreGraphics/CoreGraphics.h>
#include <ImageIO/ImageIO.h>
#include <dispatch/dispatch.h>
#include <dlfcn.h>
#include <objc/message.h>
#include <objc/runtime.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

typedef CGImageRef (*capture_fn)(CGRect, uint32_t, uint32_t, uint32_t);

static int frame;  // номер кадра в быстрой серии

static void save(CGImageRef image, const char *folder, int window) {
    char path[1024];
    snprintf(path, sizeof(path), "%s/%d-%d-%02d.png", folder, getpid(), window, frame);
    CFURLRef url = CFURLCreateFromFileSystemRepresentation(NULL, (const UInt8 *)path, strlen(path), false);
    CGImageDestinationRef file = CGImageDestinationCreateWithURL(url, CFSTR("public.png"), 1, NULL);
    if (file) {
        CGImageDestinationAddImage(file, image, NULL);
        CGImageDestinationFinalize(file);
        CFRelease(file);
    }
    CFRelease(url);
}

static void *watch(void *folder) {
    capture_fn capture = (capture_fn)dlsym(RTLD_DEFAULT, "CGWindowListCreateImage");
    if (!capture) return NULL;
    for (;;) {
        // Файл burst в папке снимков просит 24 кадра подряд без пауз: так ловится мигание.
        char burst[1024];
        snprintf(burst, sizeof(burst), "%s/burst", (char *)folder);
        const char *every = getenv("BASALT_SNAPSHOT_EVERY");
        if (frame) frame = (frame + 1) % 24;
        if (!frame) {
            sleep(every ? atoi(every) : 2);
            if (!access(burst, F_OK)) frame = 1;
        }
        if (access(folder, W_OK)) return NULL;     // папку убрали: проверка закончена
        CFArrayRef windows = CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly, kCGNullWindowID);
        for (CFIndex i = 0; windows && i < CFArrayGetCount(windows); i++) {
            CFDictionaryRef info = CFArrayGetValueAtIndex(windows, i);
            int owner = 0, window = 0;
            CGRect bounds = CGRectZero;
            CFNumberGetValue(CFDictionaryGetValue(info, kCGWindowOwnerPID), kCFNumberIntType, &owner);
            if (owner != getpid()) continue;
            CFNumberGetValue(CFDictionaryGetValue(info, kCGWindowNumber), kCFNumberIntType, &window);
            CGRectMakeWithDictionaryRepresentation(CFDictionaryGetValue(info, kCGWindowBounds), &bounds);
            if (bounds.size.width < 200 || bounds.size.height < 100) continue;
            CGImageRef image = capture(CGRectNull, 1 << 3 /* только это окно */, window, 1 /* без рамки */);
            if (image) { save(image, folder, window); CGImageRelease(image); }
        }
        if (windows) CFRelease(windows);
    }
}

#define SEND(type, ...) ((type (*)(id, SEL, ##__VA_ARGS__))objc_msgSend)

static id find_window(int number) {
    id app = SEND(id)((id)objc_getClass("NSApplication"), sel_registerName("sharedApplication"));
    if (!number) return SEND(id)(app, sel_registerName("keyWindow"));
    return SEND(id, long)(app, sel_registerName("windowWithWindowNumber:"), number);
}

static void send_event(id event) {
    id app = SEND(id)((id)objc_getClass("NSApplication"), sel_registerName("sharedApplication"));
    if (event) SEND(void, id, signed char)(app, sel_registerName("postEvent:atStart:"), event, 0);
}

static void press(int window, int key, int down) {
    dispatch_async(dispatch_get_main_queue(), ^{
        id target = find_window(window);
        if (!target) return;
        id text = SEND(id, const char *)((id)objc_getClass("NSString"), sel_registerName("stringWithUTF8String:"), "\r");
        send_event(SEND(id, unsigned long, CGPoint, unsigned long, double, long, id, id, id, signed char, unsigned short)(
            (id)objc_getClass("NSEvent"), sel_registerName("keyEventWithType:location:modifierFlags:timestamp:windowNumber:context:characters:charactersIgnoringModifiers:isARepeat:keyCode:"),
            down ? 10 : 11, CGPointZero, 0, clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1e9, SEND(long)(target, sel_registerName("windowNumber")), NULL, text, text, 0, key));
    });
}

// Точка в координатах окна, начало сверху слева, как на снимке без масштаба Retina.
static void mouse(int window, double x, double y, int type) {
    dispatch_async(dispatch_get_main_queue(), ^{
        id target = find_window(window);
        if (!target) return;
        id content = SEND(id)(target, sel_registerName("contentView"));
        CGRect bounds = ((CGRect (*)(id, SEL))objc_msgSend_stret)(content, sel_registerName("bounds"));
        send_event(SEND(id, unsigned long, CGPoint, unsigned long, double, long, id, long, long, float)(
            (id)objc_getClass("NSEvent"), sel_registerName("mouseEventWithType:location:modifierFlags:timestamp:windowNumber:context:eventNumber:clickCount:pressure:"),
            type, CGPointMake(x, bounds.size.height - y), 0, clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1e9, SEND(long)(target, sel_registerName("windowNumber")), NULL, 0, 1, type == 1 ? 1 : 0));
    });
}

static void run_command(const char *line) {
    int window = 0, key = 0, hold = 120;
    double x = 0, y = 0;
    if (!strncmp(line, "focus", 5)) {
        dispatch_async(dispatch_get_main_queue(), ^{
            id app = SEND(id)((id)objc_getClass("NSApplication"), sel_registerName("sharedApplication"));
            SEND(void, signed char)(app, sel_registerName("activateIgnoringOtherApps:"), 1);
            id windows = SEND(id)(app, sel_registerName("windows"));
            for (unsigned long i = 0, count = SEND(unsigned long)(windows, sel_registerName("count")); i < count; i++) {
                id window = SEND(id, unsigned long)(windows, sel_registerName("objectAtIndex:"), i);
                CGRect frame = ((CGRect (*)(id, SEL))objc_msgSend_stret)(window, sel_registerName("frame"));
                if (frame.size.width > 600) SEND(void, id)(window, sel_registerName("makeKeyAndOrderFront:"), NULL);
            }
        });
        usleep(700000);
    } else if (sscanf(line, "key %d %d %d", &window, &key, &hold) >= 2) {
        press(window, key, 1);
        usleep(hold * 1000);
        press(window, key, 0);
    } else if (sscanf(line, "click %d %lf %lf", &window, &x, &y) == 3) {
        mouse(window, x, y, 5);
        usleep(150000);
        mouse(window, x, y, 1);
        usleep(90000);
        mouse(window, x, y, 2);
    }
}

// Команды для окон этого процесса лежат в файле <папка>/<pid>.cmd, по одной в строке:
//   focus    key <окно или 0> <код клавиши macOS> [сколько мс держать]    click <окно> <x> <y>
static void *listen_commands(void *folder) {
    char path[1024], line[256];
    snprintf(path, sizeof(path), "%s/%d.cmd", (char *)folder, getpid());
    for (;;) {
        usleep(200000);
        FILE *file = fopen(path, "r");
        if (!file) continue;
        unlink(path);
        while (fgets(line, sizeof(line), file)) run_command(line);
        fclose(file);
    }
}

static void *type_keys(void *keys) {
    int passed = 0;
    for (char *next = strtok(keys, ","); next; next = strtok(NULL, ",")) {
        int at = 0, key = 0;
        if (sscanf(next, "%d:%d", &at, &key) != 2) continue;
        if (at > passed) sleep(at - passed);
        passed = at;
        press(0, key, 1);
        usleep(120000);
        press(0, key, 0);
    }
    return NULL;
}

__attribute__((constructor)) static void start(void) {
    const char *folder = getenv("BASALT_SNAPSHOT");
    pthread_t thread;
    const char *keys = getenv("BASALT_KEYS");
    if (keys && !pthread_create(&thread, NULL, type_keys, strdup(keys))) pthread_detach(thread);
    if (folder && !pthread_create(&thread, NULL, listen_commands, strdup(folder))) pthread_detach(thread);
    if (folder && !pthread_create(&thread, NULL, watch, strdup(folder))) pthread_detach(thread);
}
