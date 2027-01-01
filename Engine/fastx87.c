// Ускоритель старых 32-битных игр: переводит их вычисления с x87 на SSE2 прямо в памяти.
//
// Игры примерно до 2012 года часто считают на сопроцессоре x87. У процессоров Apple его нет, и Rosetta
// повторяет каждую такую операцию программно, примерно в сто раз медленнее обычной. SSE2 она переводит
// почти без потерь.
//
// Что делается: находим код игры, собираем для участков с x87 равноценный код SSE2 и ставим на место начала
// каждого участка прыжок на него. Остальные байты не меняются. Циклы переводятся целиком.
// Всё, что не распознано наверняка, остаётся как есть. Точность: double, как по умолчанию в Windows, или float, если так велел
// DirectX 9.
//
// Код игры в памяти меняется, поэтому для игр с античитом включать нельзя. Кому включать, решает Basalt (файл
// BASALT_GAMES); BASALT_X87=1 или 0 включает и выключает принудительно. BASALT_X87_LOG=1 печатает итог, BASALT_X87_LIMIT=N ограничивает число замен (для поиска ошибок),
// BASALT_X87_ALSO=начало_имени добавляет системный модуль.
#include <mach/mach.h>
#include <mach/mach_vm.h>
#include <dlfcn.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <time.h>

#ifdef BASALT_PROFILE
FILE *profile_list(void);
void profile_start(void);
#endif

typedef uint8_t u8;
typedef uint32_t u32;

// ---------- Разбор команд x86 ----------

enum kind { PLAIN, X87, SSE, BRANCH, JUMP, CALL, TABLE, STOP, BAD };

struct insn {
    u32 at, target;       // target: куда ведёт переход или адрес таблицы переходов
    u8 len, op, map;      // map: 0 — обычные команды, 1 — 0F, 2 — 0F38, 3 — 0F3A
    u8 modrm, has_modrm;
    u8 seg, op16, rep;    // префиксы
    u8 mem, mem_len;      // где лежит операнд ModRM и сколько байт занимает
    u8 kind;
};

static int one_byte_modrm(u8 op) {
    if (op < 0x40) return (op & 7) < 4;
    return op == 0x62 || op == 0x63 || op == 0x69 || op == 0x6B || (op >= 0x80 && op <= 0x8F) || op == 0xC0 || op == 0xC1 ||
           (op >= 0xC4 && op <= 0xC7) || (op >= 0xD0 && op <= 0xD3) || (op >= 0xD8 && op <= 0xDF) || op == 0xF6 || op == 0xF7 || op >= 0xFE;
}

static int one_byte_imm(u8 op, u8 modrm, int wide) {
    if (op < 0x40) return (op & 7) == 4 ? 1 : (op & 7) == 5 ? wide : 0;
    if (op >= 0x70 && op <= 0x7F) return 1;
    if (op >= 0xA0 && op <= 0xA3) return 4;
    if (op >= 0xB0 && op <= 0xB7) return 1;
    if (op >= 0xB8 && op <= 0xBF) return wide;
    if (op >= 0xE0 && op <= 0xE7) return 1;
    switch (op) {
    case 0x68: case 0x69: case 0x81: case 0xA9: case 0xC7: return wide;
    case 0x6A: case 0x6B: case 0x80: case 0x82: case 0x83: case 0xA8: case 0xC0: case 0xC1: case 0xC6: case 0xCD: case 0xD4: case 0xD5: case 0xEB: return 1;
    case 0xC2: case 0xCA: return 2;
    case 0xC8: return 3;
    case 0xE8: case 0xE9: return 4;
    case 0xF6: return (modrm >> 3 & 7) < 2 ? 1 : 0;
    case 0xF7: return (modrm >> 3 & 7) < 2 ? wide : 0;
    }
    return 0;
}

static int decode(u32 at, u32 end, struct insn *i) {
    u8 edge[24] = {0};
    const u8 *p = (const u8 *)(uintptr_t)at, *q;
    memset(i, 0, sizeof(*i));
    i->at = at;
    i->kind = BAD;
    if (at >= end) return 0;
    if (end - at < 16) memcpy(edge, p, end - at), p = edge;   // за концом секции памяти может не быть
    q = p;
    for (;; q++) {
        if (q - p > 4) return 0;
        if (*q == 0x66) i->op16 = 1;
        else if (*q == 0xF2 || *q == 0xF3) i->rep = *q;
        else if (*q == 0x64 || *q == 0x65 || *q == 0x2E || *q == 0x36 || *q == 0x3E || *q == 0x26) i->seg = *q;
        else if (*q == 0x67) return 0;
        else if (*q != 0xF0) break;
    }
    int imm = 0, wide = i->op16 ? 2 : 4;
    i->op = *q++;
    if (i->op == 0x0F) {
        i->map = 1;
        i->op = *q++;
        if (i->op == 0x38 || i->op == 0x3A) {
            i->map = i->op == 0x38 ? 2 : 3;
            i->op = *q++;
        }
    }
    if (i->map == 0) i->has_modrm = one_byte_modrm(i->op);
    else if (i->map == 1)
        i->has_modrm = !((i->op >= 0x05 && i->op <= 0x0B) || (i->op >= 0x30 && i->op <= 0x37) || i->op == 0x77 || (i->op >= 0x80 && i->op <= 0x8F) ||
                         (i->op >= 0xA0 && i->op <= 0xA2) || (i->op >= 0xA8 && i->op <= 0xAA) || (i->op >= 0xC8 && i->op <= 0xCF));
    else i->has_modrm = 1;
    if (i->has_modrm) {
        i->mem = (u8)(q - p);
        i->modrm = *q++;
        u8 mod = i->modrm >> 6, rm = i->modrm & 7;
        if (mod != 3) {
            if (rm == 4) {
                if (mod == 0 && (*q & 7) == 5) q += 4;
                q++;
            } else if (mod == 0 && rm == 5) q += 4;
            q += mod == 1 ? 1 : mod == 2 ? 4 : 0;
        }
        i->mem_len = (u8)(q - p - i->mem);
    }
    const u8 *imm_at = q;
    if (i->map == 0) imm = one_byte_imm(i->op, i->modrm, wide);
    else if (i->map == 1) {
        if (i->op >= 0x80 && i->op <= 0x8F) imm = 4;
        else if ((i->op >= 0x70 && i->op <= 0x73) || i->op == 0xA4 || i->op == 0xAC || i->op == 0xBA || i->op == 0xC2 || (i->op >= 0xC4 && i->op <= 0xC6) || i->op == 0x0F) imm = 1;
    } else if (i->map == 3) imm = 1;
    q += imm;
    i->len = (u8)(q - p);
    if (i->len > 15 || i->len > end - at) return 0;
    u32 next = at + i->len;

    u8 op = i->op, reg = i->modrm >> 3 & 7, memory = i->modrm >> 6 != 3;
    i->kind = PLAIN;
    if (i->map == 0) {
        if (op >= 0xD8 && op <= 0xDF) i->kind = X87;
        else if ((op >= 0x70 && op <= 0x7F) || (op >= 0xE0 && op <= 0xE3)) i->kind = BRANCH, i->target = next + (int8_t)*imm_at;
        else if (op == 0xEB) i->kind = JUMP, i->target = next + (int8_t)*imm_at;
        else if (op == 0xE9 || op == 0xE8) {
            if (i->op16) return i->kind = BAD, 0;
            i->kind = op == 0xE9 ? JUMP : CALL;
            i->target = next + *(const u32 *)imm_at;
        } else if (op == 0xC2 || op == 0xC3 || op == 0xCA || op == 0xCB || op == 0xCC || op == 0xF4 || op == 0xCF) i->kind = STOP;
        else if (op == 0xFF) {
            if (reg == 2) i->kind = CALL;
            else if (reg == 4) {
                i->kind = STOP;
                // jmp [регистр*4 + таблица]: оператор switch
                const u8 *m = p + i->mem;
                if (i->modrm == 0x24 && (m[1] >> 6) == 2 && (m[1] & 7) == 5 && (m[1] >> 3 & 7) != 4) i->kind = TABLE, i->target = *(const u32 *)(m + 2);
            } else if (reg == 3 || reg == 5 || reg == 7) i->kind = BAD;
        } else if (op == 0xFE && reg > 1) i->kind = BAD;
        else if ((op == 0xC4 || op == 0xC5 || op == 0x62) && !memory) i->kind = BAD;     // AVX
        else if (op == 0x8F && reg) i->kind = BAD;
        else if (op == 0x9A || op == 0xEA || op == 0x06 || op == 0x07 || op == 0x0E || op == 0x16 || op == 0x17 || op == 0x1E || op == 0x1F || op == 0x27 || op == 0x2F || op == 0x37 ||
                 op == 0x3F || (op >= 0x6C && op <= 0x6F) || (op >= 0xE4 && op <= 0xE7) || (op >= 0xEC && op <= 0xEF) || op == 0xD4 || op == 0xD5 || op == 0xD6 || op == 0xF1 ||
                 op == 0xFA || op == 0xFB || op == 0xCE || op == 0x82)
            i->kind = BAD;                             // в обычном коде игр не бывает: значит, это не код
    } else if (i->map == 1) {
        if (op >= 0x80 && op <= 0x8F) i->kind = BRANCH, i->target = next + *(const u32 *)imm_at;
        else if (op == 0x0B) i->kind = STOP;
        else if (op < 0x10 && op != 0x0D) i->kind = BAD;
        else if ((op >= 0x10 && op <= 0x17) || (op >= 0x28 && op <= 0x2F) || (op >= 0x50 && op <= 0x7F) || op == 0xC2 || (op >= 0xC4 && op <= 0xC6) || op >= 0xD0) i->kind = SSE;
        else if ((op >= 0x20 && op <= 0x27) || op == 0x30 || (op >= 0x32 && op <= 0x3F)) i->kind = BAD;
    } else i->kind = SSE;
    return i->kind != BAD;
}

// Что команда делает с флагами: 1 — записывает заново, 2 — читает, 0 — не важно.
static int flags_effect(const struct insn *i) {
    u8 op = i->op, reg = i->modrm >> 3 & 7;
    if (i->map == 1) {
        if ((op >= 0x40 && op <= 0x4F) || (op >= 0x80 && op <= 0x9F)) return 2;
        return op == 0xAF || op == 0xBC || op == 0xBD || op == 0xC0 || op == 0xC1 || op == 0xB0 || op == 0xB1 ? 1 : 0;
    }
    if (i->map) return 0;
    if (op < 0x40 && (op & 7) < 6) return (op >> 3) == 2 || (op >> 3) == 3 ? 2 : 1;
    if (op >= 0x70 && op <= 0x7F) return 2;
    if (op == 0x69 || op == 0x6B || op == 0x84 || op == 0x85 || op == 0xA8 || op == 0xA9 || op == 0x9E) return 1;
    if (op >= 0x80 && op <= 0x83) return reg == 2 || reg == 3 ? 2 : 1;
    if (op == 0x9C || op == 0x9F || op == 0xF5 || op == 0xE0 || op == 0xE1 || op == 0xCD) return 2;
    if (op == 0xD0 || op == 0xD1 || op == 0xC0 || op == 0xC1) return reg == 2 || reg == 3 ? 2 : reg >= 4 ? 1 : 0;
    if (op == 0xD2 || op == 0xD3) return reg == 2 || reg == 3 ? 2 : 0;
    if (op == 0xF6 || op == 0xF7) return reg == 2 ? 0 : 1;
    return 0;
}

// ---------- Карта кода модуля ----------

static int verbose;  // BASALT_X87_LOG=2: подробности о каждом пропуске

enum { INSN = 1, LEADER = 2, INSIDE = 4, HAS_SSE = 8, HAS_CW = 16, DOUBTFUL = 32, QUEUED = 64 };

struct module {
    u32 base, size;
    u8 *map;                              // по байту на каждый байт образа
    struct { u32 start, end; } code[16];  // исполняемые секции
    int sections;
    u32 *queue, queued, capacity;
};

static u32 code_end(const struct module *m, u32 at) {
    for (int i = 0; i < m->sections; i++) if (at >= m->code[i].start && at < m->code[i].end) return m->code[i].end;
    return 0;
}

static void enqueue(struct module *m, u32 at) {
    if (!code_end(m, at) || m->map[at - m->base] & QUEUED) return;
    if (m->queued == m->capacity) m->queue = realloc(m->queue, (m->capacity = m->capacity ? m->capacity * 2 : 65536) * sizeof(u32));
    m->map[at - m->base] |= QUEUED;
    m->queue[m->queued++] = at;
}

static void explore(struct module *m, u32 function) {
    static u32 *stack, *seen;
    static u32 stack_size, seen_size;
    u32 depth = 0, count = 0;
    u8 traits = 0;
#define PUSH(array, n, size, value) do { if ((n) == (size)) array = realloc(array, ((size) = (size) ? (size) * 2 : 4096) * sizeof(u32)); array[(n)++] = (value); } while (0)
    PUSH(stack, depth, stack_size, function);
    while (depth) {
        u32 at = stack[--depth], end = code_end(m, at);
        if (!end) continue;
        m->map[at - m->base] |= LEADER;
        for (;;) {
            u8 *mark = &m->map[at - m->base];
            if (*mark & INSN) break;
            struct insn i;
            if (*mark & INSIDE || !decode(at, end, &i)) {
                if (verbose) fprintf(stderr, "fastx87: функция %#x, сомнительно %#x: %02x %02x %s\n", function, at, *(u8 *)(uintptr_t)at, *(u8 *)(uintptr_t)(at + 1), *mark & INSIDE ? "внутри команды" : "не команда");
                traits |= DOUBTFUL;
                break;
            }
            *mark |= INSN;
            for (int k = 1; k < i.len; k++) {
                if (mark[k] & INSN) traits |= DOUBTFUL;
                mark[k] |= INSIDE;
            }
            PUSH(seen, count, seen_size, at);
            if (i.kind == SSE) traits |= HAS_SSE;
            if (i.kind == X87 && i.op == 0xD9 && i.modrm >> 6 != 3 && (i.modrm >> 3 & 7) == 5) traits |= HAS_CW;
            u32 next = at + i.len;
            if (i.kind == CALL && i.target) enqueue(m, i.target);
            if (i.kind == BRANCH || i.kind == JUMP) PUSH(stack, depth, stack_size, i.target);
            if (i.kind == TABLE && i.target >= m->base && i.target < m->base + m->size - 4) {
                for (u32 k = 0; k < 1024 && i.target + k * 4 + 4 <= m->base + m->size; k++) {
                    u32 to = *(u32 *)(uintptr_t)(i.target + k * 4);
                    if (!code_end(m, to) || to > at + 0x20000 || to + 0x20000 < at) break;
                    if (m->map[i.target + k * 4 - m->base] & (INSN | INSIDE)) break;
                    PUSH(stack, depth, stack_size, to);
                }
            }
            if (i.kind == STOP || i.kind == JUMP || i.kind == TABLE) break;
            if (i.kind == BRANCH || i.kind == CALL) {
                if (!code_end(m, next)) break;
                m->map[next - m->base] |= LEADER;
            }
            if (next >= end) break;
            at = next;
        }
    }
    if (traits) for (u32 k = 0; k < count; k++) m->map[seen[k] - m->base] |= traits;
}

static int after_function(const struct module *m, u32 at) {
    u32 end = code_end(m, at);
    if (!end || !code_end(m, at - 1)) return end != 0;
    const u8 *p = (const u8 *)(uintptr_t)at;
    return p[-1] == 0xCC || p[-1] == 0x90 || p[-1] == 0xC3 || (code_end(m, at - 3) && p[-3] == 0xC2 && p[-1] == 0);
}

// ---------- Сборка кода SSE2 ----------

static u8 *out, *out_end;
static u32 constants;  // маски и числа, адрес ниже 4 ГБ
enum { SIGN = 0, ABS = 16, NUMBERS = 32 };

static void b1(int v) { if (out < out_end) *out = (u8)v; out++; }
static void b4(u32 v) { for (int i = 0; i < 4; i++) b1(v >> (8 * i)); }

static void op_reg(int prefix, int op, int reg, int rm) {
    if (prefix) b1(prefix);
    b1(0x0F), b1(op), b1(0xC0 | reg << 3 | rm);
}
static void op_abs(int prefix, int op, int reg, u32 at) {
    if (prefix) b1(prefix);
    b1(0x0F), b1(op), b1(reg << 3 | 5), b4(at);
}
static void op_mem(int prefix, int op, int reg, const struct insn *i) {
    const u8 *m = (const u8 *)(uintptr_t)i->at + i->mem;
    if (i->seg) b1(i->seg);
    if (prefix) b1(prefix);
    b1(0x0F), b1(op), b1((m[0] & 0xC7) | reg << 3);
    for (int k = 1; k < i->mem_len; k++) b1(m[k]);
}
// Временная ячейка под вершиной стека: [esp-8].
static void op_tmp(int prefix, int op, int reg) { b1(prefix), b1(0x0F), b1(op), b1(0x44 | reg << 3), b1(0x24), b1(0xF8); }
static void x87_push(int reg) { op_tmp(0xF2, 0x11, reg), b1(0xDD), b1(0x44), b1(0x24), b1(0xF8); }   // movsd [esp-8],xmm; fld qword [esp-8]
static void x87_pop(int reg) { b1(0xDD), b1(0x5C), b1(0x24), b1(0xF8), op_tmp(0xF2, 0x10, reg); }    // fstp qword [esp-8]; movsd xmm,[esp-8]

enum { ADDSD = 0x58, MULSD = 0x59, SUBSD = 0x5C, DIVSD = 0x5E };
enum { NEAREST, TRUNCATE, UNKNOWN };

// DirectX 9, если игра не просила иного, велит сопроцессору округлять каждый результат до float, и игры проверяли именно с таким
// счётом. Более точный им вредит: 1 - x*x вместо нуля даёт крошечный минус, корень из него не число, и цикл, который ждёт
// равенства, не кончается никогда. Результат в double, округлённый ещё раз до float, совпадает с настоящим бит в бит.
static int single;
static void narrow(int reg) { if (single) op_reg(0xF2, 0x5A, reg, reg), op_reg(0xF3, 0x5A, reg, reg); }
enum { NEED_IMPORT = -2 };

struct state {
    int stack[8], top, used;      // стек x87 в регистрах xmm
    int left, right, pinned;      // отложенное сравнение
    int comparing;                // номер команды сравнения или -1
    int rounding, base_rounding, or_seen;
    int before, after;            // сколько медленных операций было и осталось
    int copies_integers;          // рядом есть fistp m64: так копируют память, double тут потерял бы биты
};

static int alloc(struct state *s) {
    for (int r = 0; r < 8; r++) if (!(s->used & 1 << r)) { s->used |= 1 << r; return r; }
    return -1;
}
static void pop(struct state *s) {
    int r = s->stack[--s->top];
    if (!(s->pinned & 1 << r)) s->used &= ~(1 << r);
}
#define ST(n) s->stack[s->top - 1 - (n)]
#define NEED(n) do { if (s->top < (n)) return NEED_IMPORT; } while (0)
#define ALLOC(name) int name = alloc(s); if (name < 0) return 0

// Меняет режим округления так, как это делает (int)x в старых компиляторах: fnstcw, or 0x0C00, fldcw ... fldcw.
static void track_rounding(struct state *s, const struct insn *i) {
    const u8 *p = (const u8 *)(uintptr_t)i->at;
    u8 reg = i->modrm >> 3 & 7;
    if (i->map == 0 && i->op == 0x0D && (p[i->len - (i->op16 ? 1 : 3)] & 0x0C) == 0x0C) s->or_seen = 1;
    if (i->map == 0 && i->op == 0x81 && reg == 1 && (p[i->len - (i->op16 ? 1 : 3)] & 0x0C) == 0x0C) s->or_seen = 1;
    if (i->map == 0 && i->op == 0x80 && reg == 1 && (p[i->len - 1] & 0x0C) == 0x0C) s->or_seen = 1;
    if (i->kind == X87 && i->op == 0xD9 && i->modrm >> 6 != 3) {
        if (reg == 7) s->or_seen = 0;
        if (reg == 5) {
            s->rounding = s->or_seen ? TRUNCATE : s->rounding == TRUNCATE ? s->base_rounding : UNKNOWN;
            s->or_seen = 0;
        }
    }
}

// Регистр значения st(n), в который можно писать. Если его ещё ждёт отложенное сравнение, заводим копию.
static int own(struct state *s, int n) {
    int r = ST(n);
    if (!(s->pinned & 1 << r)) return r;
    int t = alloc(s);
    if (t >= 0) op_reg(0, 0x28, t, r), ST(n) = t;
    return t;
}
#define OWN(name, n) int name = own(s, n); if (name < 0) return 0

static int compare(struct state *s, int index, int left, int right) {
    if (s->comparing >= 0) {                    // прошлый результат никто не прочитал
        s->used = 1 << left | 1 << right;
        for (int k = 0; k < s->top; k++) s->used |= 1 << s->stack[k];
    }
    s->left = left, s->right = right;
    s->pinned = 1 << left | 1 << right;
    s->comparing = index;
    return 1;
}

// st0 = st0 (действие) src; src можно портить только если spare.
static int arithmetic(struct state *s, int action, int src, int spare) {
    int same = src == ST(0);
    OWN(a, 0);
    if (same) src = a;
    switch (action) {
    case 0: op_reg(0xF2, ADDSD, a, src), narrow(a); return 1;
    case 1: op_reg(0xF2, MULSD, a, src), narrow(a); return 1;
    case 4: op_reg(0xF2, SUBSD, a, src), narrow(a); return 1;
    case 6: op_reg(0xF2, DIVSD, a, src), narrow(a); return 1;
    }
    // Обратные вычитание и деление: src - st0, src / st0.
    int t = src;
    if (!spare) {
        t = alloc(s);
        if (t < 0) return 0;
        op_reg(0, 0x28, t, src);
    }
    op_reg(0xF2, action == 5 ? SUBSD : DIVSD, t, a);
    op_reg(0, 0x28, a, t), narrow(a);
    if (!spare) s->used &= ~(1 << t);
    return 1;
}

static void copy_insn(const struct insn *i) { for (int k = 0; k < i->len; k++) b1(((const u8 *)(uintptr_t)i->at)[k]); }

// После fnstsw наш код портит флаги; можно, если дальше они сначала записываются, а не читаются.
static int flags_free(const struct insn *i, const struct insn *last) {
    for (i++; i < last; i++) {
        int effect = flags_effect(i);
        if (effect) return effect == 1;
        if (i->kind == CALL || i->kind == STOP) return 1;
    }
    return 0;
}

// Переводит одну команду. 1 — готово, 0 — не умеем, NEED_IMPORT — нужно значение, лежавшее в x87 раньше.
static int translate_one(struct state *s, const struct insn *i, int index, const struct insn *last) {
    track_rounding(s, i);
    if (i->kind == PLAIN) return copy_insn(i), 1;
    if (i->kind != X87) return 0;

    u8 op = i->op, reg = i->modrm >> 3 & 7, rm = i->modrm & 7, memory = i->modrm >> 6 != 3;
    if (op == 0xD9 && memory && (reg == 5 || reg == 7)) return copy_insn(i), 1;    // fldcw, fnstcw
    s->before++;

    if (memory) {
        int width = op == 0xD8 || op == 0xD9 ? 0 : op == 0xDC || op == 0xDD ? 1 : op == 0xDA || op == 0xDB ? 2 : 3;   // float, double, int, short
        int calculation = !(op & 1), load = !calculation && reg == 0;
        if (calculation || load) {
            if (calculation) NEED(1);
            ALLOC(t);
            if (width == 0) op_mem(0xF3, 0x5A, t, i);
            else if (width == 1) op_mem(0xF2, 0x10, t, i);
            else if (width == 2) op_reg(0, 0x57, t, t), op_mem(0xF2, 0x2A, t, i);
            else {
                op_reg(0, 0x57, t, t), op_mem(0x66, 0xC4, t, i), b1(1);              // pinsrw xmm,[m16],1
                op_reg(0x66, 0x72, 4, t), b1(16), op_reg(0xF3, 0xE6, t, t);          // psrad 16; cvtdq2pd
            }
            if (load) {
                if (s->top == 8) return 0;
                s->stack[s->top++] = t;
                return 1;
            }
            if (reg == 2 || reg == 3) {
                compare(s, index, ST(0), t);
                if (reg == 3) pop(s);
                return 1;
            }
            int ok = arithmetic(s, reg, t, 1);
            s->used &= ~(1 << t);
            return ok;
        }
        if (reg == 2 || reg == 3) {                                                   // fst, fstp, fist, fistp
            NEED(1);
            if (width == 1) op_mem(0xF2, 0x11, ST(0), i);
            else if (width == 0 || (width == 2 && s->rounding != UNKNOWN)) {
                ALLOC(t);
                if (width == 0) op_reg(0xF2, 0x5A, t, ST(0)), op_mem(0xF3, 0x11, t, i);
                else op_reg(s->rounding == TRUNCATE ? 0x66 : 0xF2, 0xE6, t, ST(0)), op_mem(0x66, 0x7E, t, i);
                s->used &= ~(1 << t);
            } else {
                // Округление неизвестно или 16 бит: само преобразование оставляем сопроцессору.
                const u8 *m = (const u8 *)(uintptr_t)i->at + i->mem;
                x87_push(ST(0));
                if (i->seg) b1(i->seg);
                b1(op), b1((m[0] & 0xC7) | 3 << 3);
                for (int k = 1; k < i->mem_len; k++) b1(m[k]);
                s->after += 2;
            }
            if (reg == 3) pop(s);
            return 1;
        }
        if (op == 0xDF && reg == 5 && !s->copies_integers) {                          // fild m64
            if (s->top == 8) return 0;
            ALLOC(t);
            copy_insn(i), x87_pop(t);
            s->stack[s->top++] = t;
            s->after += 2;
            return 1;
        }
        return 0;
    }

    switch (op) {
    case 0xD8:
        NEED(rm + 1);
        if (reg == 2 || reg == 3) {
            compare(s, index, ST(0), ST(rm));
            if (reg == 3) pop(s);
            return 1;
        }
        if (rm == 0 && reg >= 5) return 0;
        return arithmetic(s, reg, ST(rm), 0);
    case 0xDC: case 0xDE: {                                                           // st(i) = st(i) (действие) st0
        if (i->modrm == 0xD9 && op == 0xDE) {
            NEED(2);
            compare(s, index, ST(0), ST(1));
            pop(s), pop(s);
            return 1;
        }
        if (reg == 2 || reg == 3 || (rm == 0 && (reg > 1 || op == 0xDE))) return 0;
        NEED(rm + 1);
        OWN(a, rm);
        int b = ST(0);
        if (reg == 0 || reg == 1) op_reg(0xF2, reg ? MULSD : ADDSD, a, b);
        else if (reg == 5 || reg == 7) op_reg(0xF2, reg == 5 ? SUBSD : DIVSD, a, b);  // st(i) - st0, st(i) / st0
        else {
            ALLOC(t);
            op_reg(0, 0x28, t, b), op_reg(0xF2, reg == 4 ? SUBSD : DIVSD, t, a), op_reg(0, 0x28, a, t);
            s->used &= ~(1 << t);
        }
        narrow(a);
        if (op == 0xDE) pop(s);
        return 1;
    }
    case 0xDA:
        if (reg < 4) goto conditional;
        if (i->modrm != 0xE9) return 0;                                               // fucompp
        NEED(2);
        compare(s, index, ST(0), ST(1));
        pop(s), pop(s);
        return 1;
    case 0xDB: case 0xDF:
        if (op == 0xDB && reg < 4) {
        conditional:;                                                                 // fcmovcc: jcc через movaps
            NEED(rm + 1);
            static const u8 skip[2][4] = {{0x73, 0x75, 0x77, 0x7B}, {0x72, 0x74, 0x76, 0x7A}};
            int from = ST(rm);
            OWN(a, 0);
            b1(skip[op == 0xDB][reg]), b1(3), op_reg(0, 0x28, a, from);
            return 1;
        }
        if (op == 0xDF && i->modrm == 0xE0) {                                         // fnstsw ax
            if (s->comparing < 0 || !flags_free(i, last)) return 0;
            op_reg(0x66, 0x2E, s->left, s->right), b1(0x9F), b1(0xB0), b1(0);         // ucomisd; lahf; mov al,0
            s->comparing = -1, s->pinned = 0, s->used = 0;
            for (int k = 0; k < s->top; k++) s->used |= 1 << s->stack[k];
            return 1;
        }
        if (reg != 5 && reg != 6) return 0;                                           // fcomi, fucomi
        NEED(rm + 1);
        op_reg(0x66, 0x2E, ST(0), ST(rm));
        if (op == 0xDF) pop(s);
        return 1;
    case 0xDD:
        if (reg == 2 || reg == 3) {                                                   // fst st(i), fstp st(i)
            NEED(rm + 1);
            if (rm && reg == 2) {
                int from = ST(0), to = ST(rm);
                if (s->pinned & 1 << to) {
                    to = alloc(s);
                    if (to < 0) return 0;
                    ST(rm) = to;
                }
                op_reg(0, 0x28, to, from);
            }
            if (rm && reg == 3) { int t = ST(rm); ST(rm) = ST(0), ST(0) = t; }
            if (reg == 3) pop(s);
            return 1;
        }
        if (reg == 4 || reg == 5) {
            NEED(rm + 1);
            compare(s, index, ST(0), ST(rm));
            if (reg == 5) pop(s);
            return 1;
        }
        return 0;
    }

    // Остались команды D9 без памяти.
    if (reg == 0) {
        NEED(rm + 1);
        if (s->top == 8) return 0;
        ALLOC(t);
        op_reg(0, 0x28, t, ST(rm));
        s->stack[s->top++] = t;
        return 1;
    }
    if (reg == 1) {
        NEED(rm + 1);
        int t = ST(rm);
        ST(rm) = ST(0), ST(0) = t;
        return 1;
    }
    u8 m = i->modrm;
    if (m == 0xD0) return 1;
    if (m == 0xE0 || m == 0xE1) {
        NEED(1);
        OWN(a, 0);
        op_abs(0, m == 0xE0 ? 0x57 : 0x54, a, constants + (m == 0xE0 ? SIGN : ABS));
        return 1;
    }
    if (m == 0xE4) {
        NEED(1);
        ALLOC(t);
        op_reg(0, 0x57, t, t);
        return compare(s, index, ST(0), t);
    }
    if (m >= 0xE8 && m <= 0xEE) {
        if (s->top == 8) return 0;
        ALLOC(t);
        if (m == 0xEE) op_reg(0, 0x57, t, t);
        else op_abs(0xF2, 0x10, t, constants + NUMBERS + 8 * (m - 0xE8));
        s->stack[s->top++] = t;
        return 1;
    }
    if (m == 0xFA) {
        NEED(1);
        OWN(a, 0);
        op_reg(0xF2, 0x51, a, a), narrow(a);
        return 1;
    }
    if (m == 0xF0 || m == 0xFC || m == 0xFE || m == 0xFF) {                           // f2xm1, frndint, fsin, fcos
        NEED(1);
        OWN(a, 0);
        x87_push(a), b1(0xD9), b1(m), x87_pop(a);
        s->after += 3;
        return 1;
    }
    if (m == 0xF1 || m == 0xF3 || m == 0xF9) {                                        // fyl2x, fpatan, fyl2xp1
        NEED(2);
        OWN(a, 1);
        x87_push(a), x87_push(ST(0)), b1(0xD9), b1(m), x87_pop(a), pop(s);
        s->after += 4;
        return 1;
    }
    if (m == 0xFB || m == 0xF2) {                                                     // fsincos, fptan
        NEED(1);
        if (s->top == 8) return 0;
        OWN(a, 0);
        ALLOC(t);
        x87_push(a), b1(0xD9), b1(m), x87_pop(t), x87_pop(a);
        s->stack[s->top++] = t;
        s->after += 4;
        return 1;
    }
    return 0;
}

// ---------- Перевод участков ----------
//
// Код делится на узлы: переводимые (линейный отрезок, возможно с переходом в конце) и родные (одна команда,
// которую не трогаем: вызов, возврат, неизвестная операция). У переводимого узла на входе n верхних значений
// x87 лежат в xmm0...xmm(n-1), снизу вверх. На каждом ребре число значений и регистры приводятся к тому, чего
// ждёт следующий узел: лишние нижние кладутся в сопроцессор, недостающие достаются из него. Поэтому любое n
// верно, а от его выбора зависит только скорость.

struct node {
    u32 at, stop, end;        // начало, конец переводимых команд, конец вместе с переходом
    u32 taken, next, body;    // куда ведёт переход, что идёт следом, где лежит перевод
    uint16_t before, after;
    int8_t delta;
    u8 native, need, n, cap, x87, chosen, jump, unknown_cw, copies;
};
static struct node *nodes;
static u32 node_count, node_capacity;
enum { MOST = 5 };            // столько значений держим между узлами: остальные xmm нужны для вычислений

struct fix { u32 at, node; };
static struct fix *fixes;
static u32 fix_count, fix_capacity;
#define GROW(array, count, capacity) if ((count) == (capacity)) array = realloc(array, ((capacity) = (capacity) ? (capacity) * 2 : 4096) * sizeof(*(array)))

static struct node *find_node(u32 at) {
    u32 low = 0, high = node_count;
    while (low < high) {
        u32 middle = (low + high) / 2;
        if (nodes[middle].at < at) low = middle + 1; else high = middle;
    }
    return low < node_count && nodes[low].at == at ? &nodes[low] : NULL;
}

static struct state entry_state(int n, int unknown_cw, int copies) {
    struct state s = {.copies_integers = copies, .top = n, .used = (1 << n) - 1, .comparing = -1, .rounding = unknown_cw ? UNKNOWN : NEAREST, .base_rounding = unknown_cw ? UNKNOWN : NEAREST};
    for (int k = 0; k < n; k++) s.stack[k] = k;
    return s;
}

static void add_node(struct node node) {
    GROW(nodes, node_count, node_capacity);
    nodes[node_count++] = node;
}

// Делит линейный участок на узлы.
static void split_block(const struct insn *ins, int n, int unknown_cw) {
    const struct insn *tail = &ins[n - 1];
    int last = tail->kind == BRANCH || tail->kind == JUMP ? n - 1 : n;
    u32 block_end = tail->at + tail->len;
    int copies = 0;
    for (int k = 0; k < n; k++) copies |= ins[k].kind == X87 && ins[k].op == 0xDF && ins[k].modrm >> 6 != 3 && (ins[k].modrm >> 3 & 7) == 7;
    for (int i = 0; i <= last;) {
        if (i == last && last == n) break;
        struct node node = {.at = ins[i].at, .cap = MOST, .unknown_cw = (u8)unknown_cw, .copies = (u8)copies};
        u8 *begin = out;
        struct state s;
        int need = 0, k = i;
        for (;;) {
            s = entry_state(need, unknown_cw, copies);
            out = begin;
            int result = 1;
            for (k = i; k < last; k++) if ((result = translate_one(&s, &ins[k], k, &ins[n])) != 1) break;
            if (result == NEED_IMPORT && need < 7) { need++; continue; }
            if (s.comparing >= 0) k = s.comparing;          // сравнение без чтения результата переводить нельзя
            break;
        }
        if (k > i && k < last) {
            // Отрезок оборвался раньше: пересчитываем итог ровно для него.
            for (need = 0;; need++) {
                s = entry_state(need, unknown_cw, copies);
                out = begin;
                int result = 1;
                for (int j = i; j < k && result == 1; j++) result = translate_one(&s, &ins[j], j, &ins[n]);
                if (result != NEED_IMPORT || need == 7) break;
            }
        }
        out = begin;
        if (k == i && i < last) {
            node.native = 1;
            node.stop = node.end = node.next = ins[i].at + ins[i].len;
            add_node(node);
            i++;
            continue;
        }
        for (int j = i; j < k; j++) node.x87 |= ins[j].kind == X87;
        node.stop = k < n ? ins[k].at : block_end;
        node.end = node.next = k == last ? block_end : node.stop;
        if (k == last && last < n) node.jump = tail->kind, node.taken = tail->target;
        node.need = (u8)need, node.delta = (int8_t)(s.top - need), node.before = (uint16_t)s.before, node.after = (uint16_t)s.after;
        add_node(node);
        if (k == last) break;
        i = k;
    }
}

static void split_module(struct module *m) {
    static struct insn ins[2048];
    for (int c = 0; c < m->sections; c++) {
        for (u32 at = m->code[c].start; at < m->code[c].end;) {
            u8 traits = m->map[at - m->base];
            if (!(traits & INSN)) { at++; continue; }
            int n = 0;
            // Линейный участок: до перехода или до места, куда кто-то прыгает.
            do {
                if (!decode(at, m->code[c].end, &ins[n])) break;
                at += ins[n++].len;
            } while (n < 2000 && ins[n - 1].kind < BRANCH && at < m->code[c].end && (m->map[at - m->base] & (INSN | LEADER)) == INSN);
            if (!n) { at++; continue; }
            if (!(traits & (DOUBTFUL | HAS_SSE))) split_block(ins, n, (traits & HAS_CW) != 0);
        }
    }
}

// Сколько значений держать в xmm на входе каждого узла: столько, сколько понадобится ему и тем, кто после него.
static void plan(void) {
    for (u32 k = 0; k < node_count; k++) nodes[k].n = nodes[k].native ? 0 : nodes[k].need;
    for (int changed = 1, pass = 0; changed && pass < 40; pass++) {
        changed = 0;
        for (u32 k = node_count; k-- > 0;) {
            struct node *a = &nodes[k];
            if (a->native) continue;
            int want = a->n;
            for (int side = 0; side < 2; side++) {
                if (side ? !a->jump : a->jump == JUMP) continue;
                struct node *b = find_node(side ? a->taken : a->next);
                if (b && !b->native && b->n - a->delta > want) want = b->n - a->delta;
            }
            if (want > a->cap && want > a->need) want = a->cap > a->need ? a->cap : a->need;
            if (want > a->n) a->n = (u8)want, changed = 1;
        }
    }
    for (u32 k = 0; k < node_count; k++) nodes[k].chosen = !nodes[k].native && (nodes[k].x87 || nodes[k].n);
    // Одинокий узел, который ничего не выигрывает, не нужен.
    for (u32 k = 0; k < node_count; k++) {
        struct node *a = &nodes[k];
        if (!a->chosen || a->before > a->after + a->n + (a->n + a->delta)) continue;
        int linked = k && nodes[k - 1].chosen && nodes[k - 1].next == a->at;
        for (int side = 0; side < 2; side++) {
            if (side ? !a->jump : a->jump == JUMP) continue;
            struct node *b = find_node(side ? a->taken : a->next);
            if (b && b->chosen && b != a) linked = 1;
        }
        if (!linked) a->chosen = 0;
    }
}

static void go_to(u32 node, u32 at) {
    b1(0xE9);
    if (node != ~0u) {
        GROW(fixes, fix_count, fix_capacity);
        fixes[fix_count++] = (struct fix){(u32)(uintptr_t)out, node};
        b4(0);
    } else b4(at - (u32)(uintptr_t)(out + 4));
}

// Переход к месту `to` с приведением значений к тому, что там ждут.
static void leave(struct state s, u32 to) {
    struct node *target = find_node(to);
    int n = target && target->chosen ? target->n : 0;
    while (s.top > n) {
        x87_push(s.stack[0]);
        s.used &= ~(1 << s.stack[0]);
        memmove(s.stack, s.stack + 1, sizeof(int) * (size_t)--s.top);
    }
    while (s.top < n) {
        int r = alloc(&s);
        x87_pop(r);
        memmove(s.stack + 1, s.stack, sizeof(int) * (size_t)s.top++);
        s.stack[0] = r;
    }
    for (int k = 0; k < n; k++) {
        if (s.stack[k] == k) continue;
        int holder = -1;
        for (int j = k + 1; j < n; j++) if (s.stack[j] == k) holder = j;
        if (holder >= 0) {                      // нужный регистр занят другим значением: перекладываем его
            int r = alloc(&s);
            op_reg(0, 0x28, r, k);
            s.stack[holder] = r;
        }
        op_reg(0, 0x28, k, s.stack[k]);
        s.used = (s.used & ~(1 << s.stack[k])) | 1 << k;
        s.stack[k] = k;
    }
    go_to(target && target->chosen ? (u32)(target - nodes) : ~0u, to);
}

static int emit_node(struct module *m, struct node *a) {
    static struct insn ins[2048];
    int n = 0, count = 0;
    for (u32 at = a->at, end = code_end(m, at); n < 2000; n++) {
        if (n && (ins[n - 1].kind >= BRANCH || (m->map[at - m->base] & (INSN | LEADER)) != INSN) && at >= a->end) break;
        if (at >= end || !decode(at, end, &ins[n])) break;
        if (at < a->stop) count++;
        at += ins[n].len;
    }
    struct state s = entry_state(a->n, a->unknown_cw, a->copies);
    a->body = (u32)(uintptr_t)out;
    for (int k = 0; k < count; k++) if (translate_one(&s, &ins[k], k, &ins[n]) != 1) return 0;
    if (s.comparing >= 0) return 0;
    if (a->jump == BRANCH) {
        const struct insn *j = &ins[count];
        u8 *hole;
        if (j->map == 0 && j->op >= 0xE0) {     // loop, jecxz: только короткий прыжок
            b1(j->op), b1(2), b1(0xEB), b1(5), b1(0xE9);
        } else b1(0x0F), b1(0x80 | (j->op & 15));
        hole = out, b4(0);
        leave(s, a->next);
        if (hole + 4 <= out_end) *(u32 *)hole = (u32)(out - (hole + 4));
        leave(s, a->taken);
    } else leave(s, a->jump ? a->taken : a->next);
    return out < out_end;
}

struct patch { u32 at, to; };
static struct patch *patches;
static u32 patch_count, patch_capacity;
static u32 total_before, total_after;

static int translate_module(struct module *m, int limit) {
    u8 *begin = out;
    u32 first = patch_count;
    node_count = 0;
    split_module(m);
    for (int attempt = 0; attempt < 12; attempt++) {
        int failed = 0;
        out = begin, fix_count = 0;
        plan();
        for (u32 k = 0; k < node_count; k++) {
            if (!nodes[k].chosen) continue;
            if (!emit_node(m, &nodes[k])) {     // не хватило регистров: держим между узлами меньше значений
                if (out >= out_end) return 0;
                if (nodes[k].cap > nodes[k].need) nodes[k].cap--; else nodes[k].native = 1;
                failed++;
            }
        }
        if (!failed) break;
        if (attempt == 11) return 0;
    }
    for (u32 k = 0; k < fix_count; k++) *(u32 *)(uintptr_t)fixes[k].at = nodes[fixes[k].node].body - (fixes[k].at + 4);
    // Вход из родного кода: достаём значения из сопроцессора и прыгаем в перевод.
    for (u32 k = 0; k < node_count; k++) {
        struct node *a = &nodes[k];
        if (!a->chosen) continue;
        total_before += a->before, total_after += a->after;
        if (a->end - a->at < 5 || (int)(patch_count - first) >= limit) continue;
        u32 to = a->body;
        if (a->n) {
            to = (u32)(uintptr_t)out;
            for (int r = a->n; r-- > 0;) x87_pop(r);
            b1(0xE9), b4(a->body - (u32)(uintptr_t)(out + 4));
        }
        GROW(patches, patch_count, patch_capacity);
        patches[patch_count++] = (struct patch){a->at, to};
    }
    return out < out_end;
}

// Для отладки: команды x87, которые остались родными.
static void list_untouched(struct module *m) {
    for (u32 k = 0; k < m->size; k++) {
        struct insn i;
        if (!(m->map[k] & INSN) || !decode(m->base + k, code_end(m, m->base + k), &i) || i.kind != X87) continue;
        u32 low = 0;
        while (low < node_count && nodes[low].at + (nodes[low].end > nodes[low].at ? nodes[low].end - nodes[low].at : 1) <= i.at) low++;
        const char *why = low >= node_count || nodes[low].at > i.at ? "вне узлов" : nodes[low].native ? "не умеем" : !nodes[low].chosen ? "не выбран" : NULL;
        if (why) fprintf(stderr, "fastx87: %#x %02x %02x %s%s%s\n", i.at, i.op, i.modrm, why, m->map[k] & DOUBTFUL ? " сомнительный код" : "", m->map[k] & HAS_SSE ? " есть SSE" : "");
    }
}

// ---------- Поиск модулей и замена ----------

typedef int32_t (*query_fn)(void *, const void *, u32, void *, size_t, size_t *);
typedef int32_t (*protect_fn)(void *, void **, size_t *, u32, u32 *);
typedef int32_t (*allocate_fn)(void *, void **, uintptr_t, size_t *, u32, u32);
#define SELF ((void *)-1)

static int module_path(query_fn query, u32 base, char *path, int size) {
    struct { uint16_t length, capacity; uint16_t *text; uint16_t space[600]; } name;
    if (query(SELF, (void *)(uintptr_t)base, 2 /* MemoryMappedFilenameInformation */, &name, sizeof(name), NULL)) return 0;
    int n = 0;
    for (; n < name.length / 2 && n < size - 1; n++) path[n] = name.text[n] < 128 ? (char)name.text[n] : '?';
    path[n] = 0;
    return 1;
}

static int is_game_module(const char *path) {
    const char *file = strrchr(path, '\\') ? strrchr(path, '\\') + 1 : path, *also = getenv("BASALT_X87_ALSO");
    if (also && *also && !strncasecmp(file, also, strlen(also))) return 1;
    if (!strncasecmp(file, "d3dx", 4)) return 1;                // математика Microsoft: игры зовут её каждый кадр
    if (strcasestr(path, "\\windows\\")) return 0;
    static const char *const foreign[] = {"steam", "gameoverlay", "tier0_s", "vstdlib_s", "crashhandler", "d3d", "dxgi", "msvc", "mfc", "xinput"};
    for (unsigned i = 0; i < sizeof(foreign) / sizeof(*foreign); i++) if (!strncasecmp(file, foreign[i], strlen(foreign[i]))) return 0;
    return 1;
}

// Настройки игр пишет Basalt: файл BASALT_GAMES, в строке папка игры в steamapps\common, табуляция и ключи.
static int enabled_for_game(const char *exe) {
    const char *folder = strcasestr(exe, "\\steamapps\\common\\"), *list = getenv("BASALT_GAMES");
    FILE *file = folder && list ? fopen(list, "r") : NULL;
    if (!file) return 0;
    folder += 18;
    size_t length = strcspn(folder, "\\");
    char line[600];
    int found = 0;
    while (!found && fgets(line, sizeof(line), file)) found = !strncasecmp(line, folder, length) && line[length] == '\t' && strstr(line + length, "x87") && !strstr(line + length, "nox87");
    fclose(file);
    return found;
}

static int open_module(struct module *m, u32 base) {
    const u8 *p = (const u8 *)(uintptr_t)base;
    u32 pe = *(const u32 *)(p + 0x3C);
    if (pe > 0x800 || memcmp(p + pe, "PE\0\0\x4c\x01", 6)) return 0;
    memset(m, 0, sizeof(*m));
    m->base = base;
    m->size = *(const u32 *)(p + pe + 0x50);
    const u8 *section = p + pe + 24 + *(const uint16_t *)(p + pe + 20);
    for (int i = 0; i < *(const uint16_t *)(p + pe + 6) && m->sections < 16; i++, section += 40) {
        u32 size = *(const u32 *)(section + 8), rva = *(const u32 *)(section + 12);
        if (*(const u32 *)(section + 36) & 0x20000000 && rva + size <= m->size) m->code[m->sections].start = base + rva, m->code[m->sections++].end = base + rva + size;
    }
    m->map = calloc(m->size + 16, 1);
    return m->map && m->sections;
}

static void find_functions(struct module *m) {
    const u8 *p = (const u8 *)(uintptr_t)m->base;
    u32 pe = *(const u32 *)(p + 0x3C), count = *(const uint16_t *)(p + pe + 6);
    enqueue(m, m->base + *(const u32 *)(p + pe + 0x28));
    for (int c = 0; c < m->sections; c++)
        for (u32 at = m->code[c].start; at + 5 <= m->code[c].end; at++) {
            if (*(const u8 *)(uintptr_t)at != 0xE8) continue;
            u32 to = at + 5 + *(const u32 *)(uintptr_t)(at + 1);
            if (code_end(m, to) && after_function(m, to)) enqueue(m, to);
        }
    // Указатели на функции в данных: таблицы виртуальных методов.
    const u8 *section = p + pe + 24 + *(const uint16_t *)(p + pe + 20);
    for (u32 i = 0; i < count; i++, section += 40) {
        u32 size = *(const u32 *)(section + 8), rva = *(const u32 *)(section + 12), traits = *(const u32 *)(section + 36);
        if (traits & 0x22000000 || !(traits & 0x40000000) || rva + size > m->size || !memcmp(section, ".rsrc", 5)) continue;
        for (u32 at = m->base + rva; at + 4 <= m->base + rva + size; at += 4) {
            u32 to = *(const u32 *)(uintptr_t)at;
            if (!(to & 15) && code_end(m, to) && after_function(m, to)) enqueue(m, to);
        }
    }
    for (u32 k = 0; k < m->queued; k++) explore(m, m->queue[k]);
}

static void apply(protect_fn protect, struct module *m, u32 first) {
    for (int c = 0; c < m->sections; c++) {
        void *start = (void *)(uintptr_t)m->code[c].start;
        size_t size = m->code[c].end - m->code[c].start;
        u32 old = 0, ignored;
        if (protect(SELF, &start, &size, 0x40 /* PAGE_EXECUTE_READWRITE */, &old)) continue;
        for (u32 k = first; k < patch_count; k++) {
            u32 at = patches[k].at;
            if (at < m->code[c].start || at >= m->code[c].end) continue;
            u8 jump[5] = {0xE9};
            *(u32 *)(jump + 1) = patches[k].to - (at + 5);
            memcpy((void *)(uintptr_t)at, jump, 5);
        }
        protect(SELF, &start, &size, old, &ignored);
    }
}

// Считает ли игра с точностью float: смотрим управляющее слово сопроцессора у каждого её потока.
static int counts_in_single(void) {
    thread_act_array_t threads;
    mach_msg_type_number_t count;
    int found = 0;
    uint16_t own;
    __asm__ volatile("fnstcw %0" : "=m"(own));
    if (!(own & 0x300)) return 1;
    if (task_threads(mach_task_self(), &threads, &count)) return 0;
    for (u32 i = 0; i < count; i++) {
        x86_float_state64_t state;
        mach_msg_type_number_t size = x86_FLOAT_STATE64_COUNT;
        if (!thread_get_state(threads[i], x86_FLOAT_STATE64, (thread_state_t)&state, &size)) {
            uint16_t word;
            memcpy(&word, &state.__fpu_fcw, 2);
            if (getenv("BASALT_X87_LOG")) fprintf(stderr, "fastx87: поток %u, управляющее слово %#x\n", i, word);
            if (word && !(word & 0x300)) found = 1;
        }
        mach_port_deallocate(mach_task_self(), threads[i]);
    }
    vm_deallocate(mach_task_self(), (vm_address_t)threads, count * sizeof(*threads));
    return found;
}

// Игра рисует через wined3d, то есть через DirectX 9 или старше.
static int draws_with_wined3d(query_fn query) {
    mach_vm_address_t at = 0x10000;
    for (mach_vm_size_t size = 0; at < 0xFFFF0000u; at += size) {
        vm_region_basic_info_data_64_t info;
        mach_msg_type_number_t n = VM_REGION_BASIC_INFO_COUNT_64;
        mach_port_t object;
        char path[600];
        if (mach_vm_region(mach_task_self(), &at, &size, VM_REGION_BASIC_INFO_64, (vm_region_info_t)&info, &n, &object)) break;
        if (at < 0xFFFF0000u && info.protection & VM_PROT_READ && !(at & 0xFFFF) && !memcmp((void *)at, "MZ", 2) && module_path(query, (u32)at, path, sizeof(path)) && strcasestr(path, "\\wined3d.dll")) return 1;
    }
    return 0;
}

enum { AT_SURFACE, AT_FRAME };
static int finished;

static void run(int moment) {
    query_fn query = (query_fn)dlsym(RTLD_DEFAULT, "NtQueryVirtualMemory");
    protect_fn protect = (protect_fn)dlsym(RTLD_DEFAULT, "NtProtectVirtualMemory");
    allocate_fn allocate = (allocate_fn)dlsym(RTLD_DEFAULT, "NtAllocateVirtualMemory");
    if (!query || !protect || !allocate) return;
    finished = 1;
    uint64_t started = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    verbose = getenv("BASALT_X87_LOG") && atoi(getenv("BASALT_X87_LOG")) > 1;
    int log = getenv("BASALT_X87_LOG") != NULL, limit = getenv("BASALT_X87_LIMIT") ? atoi(getenv("BASALT_X87_LIMIT")) : 0x7FFFFFFF;

    // Сначала находим саму программу и решаем, нужен ли ей перевод.
    void *peb[6] = {0};
    char path[600] = "";
    int32_t (*process)(void *, u32, void *, u32, u32 *) = (int32_t (*)(void *, u32, void *, u32, u32 *))dlsym(RTLD_DEFAULT, "NtQueryInformationProcess");
    if (!process || process(SELF, 0 /* ProcessBasicInformation */, peb, sizeof(peb), NULL) || !peb[1]) return;
    uintptr_t program = ((uintptr_t *)peb[1])[2];                   // PEB.ImageBaseAddress
    if (program >= 0xFFFF0000u || !module_path(query, (u32)program, path, sizeof(path))) return;
    const char *forced = getenv("BASALT_X87");
    if (!(forced && *forced ? *forced == '1' : enabled_for_game(path))) return;

#ifdef BASALT_PROFILE
    FILE *list = profile_list();
#endif
    // Первые поверхности wined3d создаёт для пробы, ещё до устройства, и точность тогда не та, с какой пойдёт игра. Поверхность самого
    // устройства создаёт уже другой поток, а игра в это время стоит и ждёт. Если потока отрисовки нет (ключ calm), хватит первого кадра.
    static pthread_t first;
    single = counts_in_single();
    if (!first) first = pthread_self();
    if (!single && moment == AT_SURFACE && pthread_equal(first, pthread_self()) && draws_with_wined3d(query)) {
        if (log) fprintf(stderr, "fastx87: жду устройство\n");
        finished = 0;
        return;
    }
    if (log) fprintf(stderr, "fastx87: точность %s\n", single ? "float" : "double");
    mach_vm_address_t at = 0x10000;
    while (at < 0xFFFF0000u) {
        mach_vm_size_t size = 0;
        vm_region_basic_info_data_64_t info;
        mach_msg_type_number_t n = VM_REGION_BASIC_INFO_COUNT_64;
        mach_port_t object;
        if (mach_vm_region(mach_task_self(), &at, &size, VM_REGION_BASIC_INFO_64, (vm_region_info_t)&info, &n, &object) || at >= 0xFFFF0000u) break;
        struct module m;
        u32 base = (u32)at;
#ifdef BASALT_PROFILE
        if (list && info.protection & VM_PROT_READ && !(base & 0xFFFF) && !memcmp((void *)at, "MZ", 2) && module_path(query, base, path, sizeof(path)))
            fprintf(list, "module %x %x %s\n", base, *(const u32 *)((const u8 *)at + *(const u32 *)((const u8 *)at + 0x3C) + 0x50), path);
#endif
        if (info.protection & VM_PROT_READ && size >= 0x1000 && !(base & 0xFFFF) && !memcmp((void *)at, "MZ", 2) && module_path(query, base, path, sizeof(path)) && is_game_module(path) && open_module(&m, base)) {
            u32 code = 0, first = patch_count, before = total_before, after = total_after;
            for (int c = 0; c < m.sections; c++) code += m.code[c].end - m.code[c].start;
            void *buffer = NULL;
            size_t bytes = code + code / 2 + 0x10000;
            if (!allocate(SELF, &buffer, 0x7FFFFFFF, &bytes, 0x3000 /* RESERVE | COMMIT */, 0x40)) {
                out = buffer, out_end = out + bytes - 64;
                constants = (u32)(uintptr_t)buffer;
                static const uint64_t masks[4] = {0x8000000000000000, 0x8000000000000000, 0x7FFFFFFFFFFFFFFF, 0x7FFFFFFFFFFFFFFF};
                static const double numbers[6] = {1.0, 3.32192809488736234787, 1.44269504088896340736, 3.14159265358979323846, 0.30102999566398119521, 0.69314718055994530942};
                memcpy(out, masks, sizeof(masks)), memcpy(out + NUMBERS, numbers, sizeof(numbers));
                out += 96;
                find_functions(&m);
                if (translate_module(&m, limit)) apply(protect, &m, first);
                else patch_count = first;
                if (verbose) list_untouched(&m);
                if (log) fprintf(stderr, "fastx87: %#x, функций %u, замен %u, операций x87 было %u, осталось %u, кода %u КБ\n", base, m.queued, patch_count - first, total_before - before, total_after - after, (u32)((out - (u8 *)buffer) / 1024));
            }
            free(m.map), free(m.queue);
        }
        at += size;
    }
#ifdef BASALT_PROFILE
    for (u32 k = 0; list && k < patch_count; k++) fprintf(list, "patch %x %x\n", patches[k].at, patches[k].to);
    if (list) fclose(list), profile_start();
#endif
    if (log) fprintf(stderr, "fastx87: готово за %.0f мс\n", (clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - started) / 1e6);
}

// Зовётся, когда игра создаёт поверхность для графики: её код уже распакован и загружен.
static pthread_mutex_t turn = PTHREAD_MUTEX_INITIALIZER;
static pthread_t waiting;
static void once(int moment) {
    if (finished) return;
    pthread_mutex_lock(&turn);
    if (!finished) run(moment);
    if (!finished) waiting = pthread_self();
    pthread_mutex_unlock(&turn);
}
void fast_x87(void) { once(AT_SURFACE); }

// DirectX 10 и 11 точность не меняют, ждать нечего.
void fast_x87_metal(void) { once(AT_FRAME); }

// Кадр показывает сам игровой поток: своего кода он в этот миг не выполняет, и менять его можно.
void fast_x87_frame(void) { if (!finished && waiting && pthread_equal(waiting, pthread_self())) once(AT_FRAME); }
