// Быстрые переходы между Windows- и Mac-частью Wine для 32-битных игр.
//
// У Windows и macOS служебная область потока доступна через один и тот же регистр gs. Поэтому Wine 11.23 при каждом переходе
// переключает его дважды, а на Mac это системный вызов. Старые игры на DirectX 9 делают тысячи переходов за кадр, и в GTA: San
// Andreas на переключения уходила треть рабочего времени.
//
// В 32-битной игре своего 64-битного кода нет: из Windows-части через gs читают только модули самого Wine, и только два поля,
// gs:0x30 (адрес TEB) и gs:0x60 (PEB). Ячейку gs:0x30 Apple держит свободной для Windows (__TSD_RESERVED_WIN64). Поэтому gs
// всегда остаётся у macOS, адрес TEB кладём в эту ячейку, а остальные чтения идут через него. 64-битным играм так нельзя: они
// читают gs сами.
//
// Файлы Wine не меняются, правка живёт в памяти игры. Сначала проверяем, что все места найдены и их ровно столько, сколько
// в Wine 11.23; если нет, не трогаем ничего.
#include <dlfcn.h>
#include <mach-o/loader.h>
#include <mach/mach.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <unistd.h>

int quick_calls_on;

static const uint8_t switch_base[9] = {0x31, 0xf6, 0xb8, 3, 0, 0, 3, 0x0f, 0x05};               // xorl esi; movl $0x3000003,eax; syscall
static const uint8_t keep_base[9] = {0x66, 0x0f, 0x1f, 0x84, 0, 0, 0, 0, 0};                      // ничего не делать
static const uint8_t store_teb[9] = {0x65, 0x4c, 0x89, 0x2c, 0x25, 0x30, 0, 0, 0};                // movq %r13,%gs:0x30
static const uint8_t from_r13[3] = {0x4c, 0x89, 0xef}, from_thread[7] = {0x49, 0x8b, 0xbd, 0x20, 3, 0, 0};

struct change { uint8_t *at; uint8_t code[9]; };

static uint32_t field(const uint8_t *at) { uint32_t value; memcpy(&value, at + 5, 4); return value; }

static int writable(uint8_t *at, size_t size, int on) {
    vm_address_t page = (vm_address_t)at & ~(vm_address_t)(vm_page_size - 1);
    return vm_protect(mach_task_self(), page, (vm_address_t)at + size - page, 0, on ? VM_PROT_READ | VM_PROT_WRITE | VM_PROT_COPY : VM_PROT_READ | VM_PROT_EXECUTE) == KERN_SUCCESS;
}

static void put_jump(uint8_t *at, const uint8_t *from, const uint8_t *to) {
    int32_t distance = (int32_t)(to - from - 5);
    at[0] = 0xe9;
    memcpy(at + 1, &distance, 4);
}

// movq %gs:<поле>,<регистр> превращаем в прыжок на movq %gs:0x30,<регистр>; movq <поле>(<регистр>),<регистр>; обратно.
static int reroute(struct change *change, uint8_t *at, uint8_t *stub) {
    uint8_t rex = at[1], reg = (at[3] >> 3) & 7;
    int size = 0;
    memcpy(stub, at, 9), stub[5] = 0x30, memset(stub + 6, 0, 3), size = 9;
    stub[size++] = rex == 0x4c ? 0x4d : 0x48, stub[size++] = 0x8b, stub[size++] = (uint8_t)(0x80 | reg << 3 | reg);
    memcpy(stub + size, at + 5, 4), size += 4;
    put_jump(stub + size, stub + size, at + 9), size += 5;
    change->at = at;
    memset(change->code, 0x90, 9);
    put_jump(change->code, at, stub);
    return size;
}

// Код Windows-части ntdll. Спрашиваем у самого процесса: TEB, PEB, список загруженных модулей. NULL: ещё не загружена.
static uint8_t *windows_ntdll(size_t *size, size_t *used) {
    char *(*current_teb)(void) = (char *(*)(void))dlsym(RTLD_DEFAULT, "NtCurrentTeb");
    char *teb = current_teb ? current_teb() : NULL, *peb = teb ? *(char **)(teb + 0x60) : NULL, *loader = peb ? *(char **)(peb + 0x18) : NULL;
    if (!loader) return NULL;
    char *head = loader + 0x10, *entry = *(char **)head;
    for (int i = 0; entry && entry != head && i < 16; i++, entry = *(char **)entry) {
        static const char wanted[] = "ntdll.dll";
        uint8_t *base = *(uint8_t **)(entry + 0x30);
        uint16_t length = *(uint16_t *)(entry + 0x58), *name = *(uint16_t **)(entry + 0x60);
        int same = base && name && length == 18;
        for (int k = 0; same && k < 9; k++) same = (name[k] | 0x20) == (wanted[k] | 0x20);
        // Раздел кода первый: его место и размер записаны в заголовке файла.
        if (!same) continue;
        uint8_t *header = base + *(uint32_t *)(base + 0x3c), *section = header + 24 + *(uint16_t *)(header + 20);
        if (memcmp(section, ".text", 6)) return NULL;
        *used = *(uint32_t *)(section + 8);
        *size = (*used + 4095) & ~(size_t)4095;
        return base + *(uint32_t *)(section + 12);
    }
    return NULL;
}

// 1: включены, 0: отказались, -1: Windows-часть ещё не загружена, надо спросить позже.
int quick_calls(void) {
    Dl_info info;
    void *known = dlsym(RTLD_DEFAULT, "NtAllocateVirtualMemory");
    if (quick_calls_on || !known || !dladdr(known, &info)) return quick_calls_on;
    const struct mach_header_64 *header = info.dli_fbase;
    const struct load_command *command = (const void *)(header + 1);
    uint8_t *text = NULL;
    size_t length = 0;
    for (uint32_t i = 0; i < header->ncmds; i++, command = (const void *)((const char *)command + command->cmdsize)) {
        const struct segment_command_64 *segment = (const void *)command;
        if (command->cmd != LC_SEGMENT_64 || strcmp(segment->segname, "__TEXT")) continue;
        const struct section_64 *section = (const void *)(segment + 1);
        for (uint32_t s = 0; s < segment->nsects; s++, section++)
            if (!strcmp(section->sectname, "__text")) text = (uint8_t *)header + (section->addr - segment->vmaddr), length = section->size;
    }
    size_t dll_length = 0, dll_used = 0;
    uint8_t *dll = windows_ntdll(&dll_length, &dll_used);
    if (!text) return 0;
    if (!dll) return -1;

    struct change changes[12];
    int count = 0, enters = 0, leaves = 0, fields = 0, blocks = 0;
    // Место для прыжков не дальше 2 ГБ от кода.
    uint8_t *stubs = MAP_FAILED;
    for (int i = 1; i < 64 && stubs == MAP_FAILED; i++) {
        uint8_t *wish = (uint8_t *)(((uintptr_t)header & ~0xffffull) - (uintptr_t)i * 0x100000);
        stubs = mmap(wish, 4096, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0);
        if (stubs != MAP_FAILED && llabs((long long)(stubs - text)) > 0x70000000) munmap(stubs, 4096), stubs = MAP_FAILED;
    }
    if (stubs == MAP_FAILED) return 0;
    uint8_t *next = stubs;
    for (size_t i = 8; i + 9 < length; i++) {
        uint8_t *at = text + i;
        if (*at == 0x31 && !memcmp(at, switch_base, 9)) {
            if (count == 12) goto refuse;
            int leaves_here = !memcmp(at - 3, from_r13, 3);
            if (leaves_here) leaves++; else if (!memcmp(at - 7, from_thread, 7)) enters++; else goto refuse;
            changes[count].at = at;
            memcpy(changes[count++].code, leaves_here ? store_teb : keep_base, 9);
        } else if (*at == 0x65 && (at[1] == 0x48 || at[1] == 0x4c) && at[2] == 0x8b && (at[3] & 0xc7) == 4 && at[4] == 0x25 && field(at) != 0x30) {
            if (count == 12 || (field(at) != 0x378 && field(at) != 0x330)) goto refuse;
            next += reroute(&changes[count++], at, next), fields++;
        }
    }
    // В Windows-части прыжки помещаются в пустой конец последней страницы кода.
    uint8_t *tail = dll + ((dll_used + 15) & ~(size_t)15);
    uint8_t spare[100];
    struct change inside[3];
    int used = 0;
    for (size_t i = 0; i + 9 < dll_used; i++) {
        uint8_t *at = dll + i;
        if (*at != 0x65 || at[1] != 0x48 || at[2] != 0x8b || at[3] != 4 || at[4] != 0x25 || field(at) == 0x30) continue;
        if (blocks == 3 || field(at) != 0x60) goto refuse;
        uint8_t *own = tail + used;
        // Собираем в стороне, а расстояния считаем для настоящего места.
        memcpy(spare + used, at, 9), spare[used + 5] = 0x30;
        memcpy(spare + used + 9, (uint8_t[]){0x48, 0x8b, 0x40, 0x60}, 4);
        put_jump(spare + used + 13, own + 13, at + 9);
        inside[blocks].at = at;
        memset(inside[blocks].code, 0x90, 9);
        put_jump(inside[blocks++].code, at, own);
        used += 18;
    }
    if (enters != 2 || leaves != 3 || fields != 4 || blocks != 3 || tail + used > dll + dll_length) goto refuse;
    if (mprotect(stubs, 4096, PROT_READ | PROT_EXEC)) goto refuse;
    if (!writable(text, length, 1)) goto refuse;
    if (!writable(dll, dll_length, 1)) { writable(text, length, 0); goto refuse; }
    memcpy(tail, spare, (size_t)used);
    for (int i = 0; i < blocks; i++) memcpy(inside[i].at, inside[i].code, 9);
    for (int i = 0; i < count; i++) memcpy(changes[i].at, changes[i].code, 9);
    writable(dll, dll_length, 0), writable(text, length, 0);
    return quick_calls_on = 1;
refuse:
    munmap(stubs, 4096);
    return 0;
}
