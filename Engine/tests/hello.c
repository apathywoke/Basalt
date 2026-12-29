// console
// import: kernel32.dll GetStdHandle WriteFile ExitProcess
__declspec(dllimport) void *__stdcall GetStdHandle(int);
__declspec(dllimport) int __stdcall WriteFile(void *, const void *, unsigned, unsigned *, void *);
__declspec(dllimport) void __stdcall ExitProcess(unsigned);
static int counter;
void start(void) {
    static const char text[] = "winlink works\r\n";
    unsigned done;
    counter++;
    WriteFile(GetStdHandle(-11), text, sizeof(text) - 1, &done, 0);
    ExitProcess(counter == 1 ? 7 : 1);
}
