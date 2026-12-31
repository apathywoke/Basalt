// console
// Клавиши W A S D при русской раскладке: игра должна получить латинскую букву, а в чате должна остаться русская.
// import: kernel32.dll GetStdHandle WriteFile ExitProcess GetModuleHandleA GetTickCount Sleep
// import: user32.dll wsprintfA CreateWindowExA DefWindowProcA PeekMessageA DispatchMessageA RegisterClassA MapVirtualKeyA SetForegroundWindow ToUnicode
#include "win.h"
typedef struct { ptr hwnd; u32 msg; uptr w; iptr l; u32 t; int x, y, z; } MSG;
typedef struct { u32 style; ptr proc; int a, b; ptr inst, icon, cursor, brush; const char *menu, *name; } CLASS;
API ptr W CreateWindowExA(u32, const char *, const char *, u32, int, int, int, int, ptr, ptr, ptr, ptr); API iptr W DefWindowProcA(ptr, u32, uptr, iptr);
API int W PeekMessageA(MSG *, ptr, u32, u32, u32); API iptr W DispatchMessageA(const MSG *); API unsigned short W RegisterClassA(const CLASS *);
API u32 W MapVirtualKeyA(u32, u32); API int W SetForegroundWindow(ptr); API int W ToUnicode(u32, u32, const unsigned char *, unsigned short *, int, u32); API u32 W GetTickCount(void); API void W Sleep(u32);
static int right, russian;
static iptr W proc(ptr window, u32 message, uptr key, iptr info) {
    static const unsigned char state[256];
    unsigned short text[10] = {0};
    if (message == 0x100 && (key == 'W' || key == 'A' || key == 'S' || key == 'D')) {
        if (MapVirtualKeyA((u32)key, 2) == key) right |= key == 'W' ? 1 : key == 'A' ? 2 : key == 'S' ? 4 : 8;
        if (ToUnicode((u32)key, (info >> 16) & 255, state, text, 10, 0) == 1 && text[0] >= 0x430 && text[0] <= 0x44f) russian |= key == 'W' ? 1 : key == 'A' ? 2 : key == 'S' ? 4 : 8;
    }
    return DefWindowProcA(window, message, key, info);
}
void start(void) {
    CLASS class = {0, (ptr)proc, 0, 0, GetModuleHandleA(0), 0, 0, 0, 0, "keys"};
    RegisterClassA(&class);
    ptr window = CreateWindowExA(0, "keys", "Basalt keys test", 0x10CF0000, 100, 100, 300, 120, 0, 0, class.inst, 0);
    SetForegroundWindow(window);
    MSG message;
    for (u32 begin = GetTickCount(); GetTickCount() - begin < 8000 && (right != 15 || russian != 15);) {
        while (PeekMessageA(&message, 0, 0, 0, 1)) DispatchMessageA(&message);
        Sleep(5);
    }
    PRINT("letters %d of 15, russian text %d of 15\r\n", right, russian);
    ExitProcess(right == 15 && russian == 15 ? 0 : 1);
}
