// Ускоритель DirectX 9 в 32-битных играх: память видеокарты без лишнего копирования.
//
// Игры на DirectX 9 идут через OpenGL. Буферы OpenGL лежат выше 4 ГБ, а 32-битная игра такие адреса не видит,
// поэтому Wine при каждом обращении копирует весь буфер вниз, а потом обратно, даже если меняются 20 байт.
// Здесь те же самые страницы памяти показываются ещё и по адресу ниже 4 ГБ (mach_vm_remap). Wine видит низкий
// адрес и ничего не копирует.
//
// BASALT_LOWGL=0 выключает.
#include <OpenGL/gltypes.h>
#include <dlfcn.h>
#include <mach/mach.h>
#include <mach/mach_vm.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define PAGE 0x4000ull               // настоящий размер страницы у Apple silicon
#define SMALLEST 0x1000              // мелкие буферы дешевле скопировать
#define MOST_MEMORY 0x10000000ull    // не больше 256 МБ адресов игры

struct window {
    uint64_t host, low, size, offset;
    uint64_t object;                 // какая память сейчас за адресом host: драйвер мог её сменить
};

static struct window windows[512];
static uint64_t total;
static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
static void *(*real_map_range)(GLenum, intptr_t, intptr_t, GLbitfield);
static void *(*real_map)(GLenum, GLenum);
static void (*real_parameter)(GLenum, GLenum, GLint *);

typedef int32_t (*allocate_fn)(void *, void **, uintptr_t, size_t *, uint32_t, uint32_t);
typedef int32_t (*free_fn)(void *, void **, size_t *, uint32_t);

static int identify(uint64_t at, uint64_t *object, uint64_t *offset) {
    mach_vm_address_t address = at;
    mach_vm_size_t size = 0;
    natural_t depth = 8;
    vm_region_submap_info_data_64_t info;
    mach_msg_type_number_t count = VM_REGION_SUBMAP_INFO_COUNT_64;
    if (mach_vm_region_recurse(mach_task_self(), &address, &size, &depth, (vm_region_recurse_info_t)&info, &count) || address > at) return 0;
    *object = info.object_id_full ? info.object_id_full : info.object_id;
    *offset = info.offset + (at - address);
    return *object != 0;
}

static int show(struct window *w) {
    mach_vm_address_t low = w->low;
    vm_prot_t now = 0, most = 0;
    return !mach_vm_remap(mach_task_self(), &low, w->size, 0, VM_FLAGS_FIXED | VM_FLAGS_OVERWRITE, mach_task_self(), w->host, FALSE, &now, &most, VM_INHERIT_NONE) &&
           low == w->low && (now & (VM_PROT_READ | VM_PROT_WRITE)) == (VM_PROT_READ | VM_PROT_WRITE);
}

static void drop(struct window *w) {
    static free_fn release;
    if (!release) release = (free_fn)dlsym(RTLD_DEFAULT, "NtFreeVirtualMemory");
    // Сначала возвращаем на место обычную память, потом отдаём адреса Wine.
    mach_vm_address_t low = w->low;
    mach_vm_map(mach_task_self(), &low, w->size, 0, VM_FLAGS_FIXED | VM_FLAGS_OVERWRITE, 0, 0, FALSE, VM_PROT_NONE, VM_PROT_ALL, VM_INHERIT_COPY);
    void *base = (void *)w->low;
    size_t size = 0;
    if (release) release((void *)-1, &base, &size, 0x8000 /* MEM_RELEASE */);
    total -= w->size;
    memset(w, 0, sizeof(*w));
}

// Низкий адрес той же памяти или NULL, если не получилось: тогда Wine скопирует, как раньше.
static void *lower(void *pointer, uint64_t length) {
    static allocate_fn allocate;
    uint64_t at = (uint64_t)pointer, host = at & ~(PAGE - 1), size = ((at + length + PAGE - 1) & ~(PAGE - 1)) - host, object, offset;
    if (length < SMALLEST || size > MOST_MEMORY / 4 || !identify(host, &object, &offset)) return NULL;
    struct window *found = NULL, *spare = NULL;
    for (unsigned i = 0; i < sizeof(windows) / sizeof(*windows); i++) {
        struct window *w = &windows[i];
        if (!w->size) { if (!spare) spare = w; } else if (w->host == host && w->size >= size) found = w;
    }
    if (found) {
        if (found->object != object || found->offset != offset) {
            found->object = object, found->offset = offset;
            if (!show(found)) return drop(found), NULL;
        }
        return (void *)(found->low + (at - host));
    }
    if (total + size > MOST_MEMORY || !spare) {
        // Освобождать можно только окна, чью память драйвер уже сменил: остальные игра может держать открытыми.
        for (unsigned i = 0; i < sizeof(windows) / sizeof(*windows); i++) {
            struct window *w = &windows[i];
            uint64_t now, place;
            if (w->size && (!identify(w->host, &now, &place) || now != w->object || place != w->offset)) drop(w);
            if (!w->size && !spare) spare = w;
        }
    }
    if (total + size > MOST_MEMORY || !spare) return NULL;
    if (!allocate) allocate = (allocate_fn)dlsym(RTLD_DEFAULT, "NtAllocateVirtualMemory");
    void *base = NULL;
    size_t bytes = size;
    // Адреса просим у Wine, чтобы он не отдал их игре. Выдаёт он их кратно 64 КБ.
    if (!allocate || allocate((void *)-1, &base, 0x7FFFFFFF, &bytes, 0x2000 /* MEM_RESERVE */, 0x04 /* PAGE_READWRITE */)) return NULL;
    *spare = (struct window){.host = host, .low = (uint64_t)base, .size = size, .object = object, .offset = offset};
    total += size;
    if (!show(spare)) return drop(spare), NULL;
    return (void *)(spare->low + (at - host));
}

static int is_32bit(void) {
    static int answer = -1;
    if (answer >= 0) return answer;
    int32_t (*query)(void *, uint32_t, void *, uint32_t, uint32_t *) = (int32_t (*)(void *, uint32_t, void *, uint32_t, uint32_t *))dlsym(RTLD_DEFAULT, "NtQueryInformationProcess");
    uintptr_t wow64 = 0;
    const char *setting = getenv("BASALT_LOWGL");
    answer = !(setting && *setting == '0') && query && !query((void *)-1, 26 /* ProcessWow64Information */, &wow64, sizeof(wow64), NULL) && wow64;
    return answer;
}

static void *replace(void *pointer, uint64_t length) {
    if (!pointer || (uint64_t)pointer >> 32 == 0 || !is_32bit()) return pointer;
    pthread_mutex_lock(&lock);
    void *low = lower(pointer, length);
    pthread_mutex_unlock(&lock);
    static int told;
    if (!told++ && getenv("BASALT_BRIDGE_LOG")) fprintf(stderr, "lowgl: %p (%llu КБ) -> %p\n", pointer, length / 1024, low);
    return low ? low : pointer;
}

static void *map_range(GLenum target, intptr_t offset, intptr_t length, GLbitfield access) {
    return replace(real_map_range(target, offset, length, access), (uint64_t)length);
}

static void *map_buffer(GLenum target, GLenum access) {
    GLint size = 0;
    void *pointer = real_map(target, access);
    if (pointer) real_parameter(target, 0x8764 /* GL_BUFFER_SIZE */, &size);
    return size > 0 ? replace(pointer, (uint64_t)size) : pointer;
}

// winemac.so берёт функции OpenGL через dlsym: подменяем две из них.
void *low_gl_symbol(void *library, const char *name) {
    void *real = dlsym(library, name);
    if (!real || !name) return real;
    if (!strcmp(name, "glMapBufferRange")) return real_map_range = (void *(*)(GLenum, intptr_t, intptr_t, GLbitfield))real, (void *)map_range;
    if (!strcmp(name, "glMapBuffer")) {
        real_parameter = (void (*)(GLenum, GLenum, GLint *))dlsym(library, "glGetBufferParameteriv");
        if (real_parameter) return real_map = (void *(*)(GLenum, GLenum))real, (void *)map_buffer;
    }
    return real;
}
