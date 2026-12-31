// console
// Открывает другую программу так, как Steam открывает игры: отдельным процессом, со своим окружением и на паузе. Тогда 32-битная
// игра получает настройки другой дорогой, чем при запуске напрямую.
// import: kernel32.dll GetStdHandle WriteFile ExitProcess CreateProcessA WaitForSingleObject ResumeThread
// import: user32.dll wsprintfA
#include "win.h"
API int W CreateProcessA(const char *, char *, ptr, ptr, int, u32, ptr, const char *, ptr, ptr); API u32 W WaitForSingleObject(ptr, u32); API u32 W ResumeThread(ptr);
void start(void) {
    static union { u32 size; char bytes[200]; } info;
    static struct { ptr process, thread; u32 a, b; } made;
    static char command[] = "\"C:\\steamapps\\common\\BasaltTest\\t.exe\"";
    static char environment[] = "PATH=C:\\windows\\system32;C:\\windows\0SteamAppId=1\0SystemRoot=C:\\windows\0TEMP=C:\\windows\\temp\0windir=C:\\windows\0";
    info.size = sizeof(ptr) == 8 ? 104 : 68;
    int done = CreateProcessA(0, command, 0, 0, 0, 4, environment, "C:\\steamapps\\common\\BasaltTest", &info, &made);
    if (done) { ResumeThread(made.thread); WaitForSingleObject(made.process, 30000); }
    PRINT("started %d\r\n", done);
    ExitProcess(done ? 0 : 1);
}
