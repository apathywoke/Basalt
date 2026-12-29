// console
// Ускоритель x87 на настоящем коде Microsoft 2010 года: математика D3DX и компилятор шейдеров.
// import: kernel32.dll GetStdHandle WriteFile ExitProcess QueryPerformanceCounter QueryPerformanceFrequency GetModuleHandleA
// import: user32.dll wsprintfA CreateWindowExA GetDC
// import: gdi32.dll ChoosePixelFormat SetPixelFormat
// import: d3dx9_43.dll D3DXMatrixMultiply D3DXMatrixInverse D3DXMatrixRotationYawPitchRoll D3DXMatrixPerspectiveFovLH D3DXMatrixLookAtLH D3DXQuaternionSlerp D3DXQuaternionRotationMatrix D3DXVec3TransformCoord D3DXVec3Normalize D3DXVec3CatmullRom D3DXMatrixDecompose D3DXQuaternionLn D3DXQuaternionExp D3DXPlaneFromPoints D3DXMatrixDeterminant D3DXFresnelTerm D3DXVec3Hermite D3DXMatrixRotationAxis D3DXSHEvalDirection D3DXVec2CatmullRom D3DXQuaternionSquad D3DXMatrixRotationQuaternion D3DXCompileShader
#include "win.h"
#define M __declspec(dllimport) void *__stdcall
typedef float *P;
M D3DXMatrixMultiply(P, P, P); M D3DXMatrixInverse(P, P, P); M D3DXMatrixRotationYawPitchRoll(P, float, float, float); M D3DXMatrixPerspectiveFovLH(P, float, float, float, float);
M D3DXMatrixLookAtLH(P, P, P, P); M D3DXQuaternionSlerp(P, P, P, float); M D3DXQuaternionRotationMatrix(P, P); M D3DXVec3TransformCoord(P, P, P); M D3DXVec3Normalize(P, P);
M D3DXVec3CatmullRom(P, P, P, P, P, float); API int W D3DXMatrixDecompose(P, P, P, P); M D3DXQuaternionLn(P, P); M D3DXQuaternionExp(P, P); M D3DXPlaneFromPoints(P, P, P, P);
API float W D3DXMatrixDeterminant(P); API float W D3DXFresnelTerm(float, float); M D3DXVec3Hermite(P, P, P, P, P, float); M D3DXMatrixRotationAxis(P, P, float); M D3DXSHEvalDirection(P, u32, P);
M D3DXVec2CatmullRom(P, P, P, P, P, float); M D3DXQuaternionSquad(P, P, P, P, P, float); M D3DXMatrixRotationQuaternion(P, P);
API int W D3DXCompileShader(const char *, u32, ptr, ptr, const char *, const char *, u32, ptr *, ptr *, ptr *);
API ptr W CreateWindowExA(u32, const char *, const char *, u32, int, int, int, int, ptr, ptr, ptr, ptr); API ptr W GetDC(ptr);
typedef struct { unsigned short size, version; u32 flags; unsigned char rest[32]; } FORMAT;
API int W ChoosePixelFormat(ptr, const FORMAT *); API int W SetPixelFormat(ptr, int, const FORMAT *);
#define CALL(object, index, ret, ...) ((ret (W *)(ptr, ##__VA_ARGS__))(*(ptr **)(object))[index])
#define SAMPLES 400
#define VALUES 160
static float results[2][SAMPLES][VALUES];
static unsigned char code[2][8][4096]; static u32 sizes[2][8];
static void math(int pass) {
    for (int i = 0; i < SAMPLES; i++) {
        P r = results[pass][i]; float k = (float)i * 0.0173f;
        float a[16], b[16], v[4] = {1 + k, 2 - k, 3.5f, 1}, w[4] = {0.5f, k, -2, 1}, up[3] = {0, 1, 0.1f}, axis[3] = {k, 1, 0.3f}, q1[4], q2[4];
        D3DXMatrixRotationYawPitchRoll(a, k, k * 0.7f, -k * 1.3f); a[12] = k; a[13] = 2; a[0] *= 1.5f;
        D3DXMatrixPerspectiveFovLH(b, 0.6f + k * 0.1f, 1.6f, 0.1f, 100);
        D3DXMatrixMultiply(r, a, b); D3DXMatrixInverse(r + 16, r + 32, a); D3DXMatrixLookAtLH(r + 33, v, w, up);
        D3DXQuaternionRotationMatrix(q1, r + 33); D3DXMatrixRotationAxis(r + 49, axis, k); D3DXQuaternionRotationMatrix(q2, r + 49);
        D3DXQuaternionSlerp(r + 65, q1, q2, 0.3f); D3DXVec3TransformCoord(r + 69, v, a); D3DXVec3Normalize(r + 72, v); D3DXVec3CatmullRom(r + 75, v, w, up, axis, 0.4f);
        D3DXMatrixDecompose(r + 78, r + 81, r + 85, a); D3DXQuaternionLn(r + 88, q2); D3DXQuaternionExp(r + 92, r + 88); D3DXPlaneFromPoints(r + 96, v, w, up);
        r[100] = D3DXMatrixDeterminant(a); r[101] = D3DXFresnelTerm(0.1f + k * 0.1f, 1.33f); D3DXVec3Hermite(r + 102, v, w, up, axis, 0.7f); D3DXSHEvalDirection(r + 105, 4, r + 72);
        D3DXVec2CatmullRom(r + 121, v, w, up, axis, 0.2f); D3DXQuaternionSquad(r + 123, q1, q2, r + 65, q1, 0.6f); D3DXMatrixRotationQuaternion(r + 127, r + 65);
    }
}
static const char *const sources[8] = {
    "float4 main(float2 t:TEXCOORD0):COLOR{return float4(sin(1.234567)*t.x,cos(0.7)*t.y,pow(1.7,2.3),exp(0.4));}",
    "sampler s;float4 c[4];float4 main(float2 t:TEXCOORD0):COLOR{float4 r=0;for(int i=0;i<8;i++)r+=tex2D(s,t+float2(0.0013*i,0.0021*i))*exp(-i*i*0.13);return r*c[1]+0.333333;}",
    "float4 main(float2 t:TEXCOORD0):COLOR{float v=1-dot(t-0.5,t-0.5)*1.7;return v*v*float4(1.0/3,2.0/7,0.1+0.2,1);}",
    "sampler s;float4 main(float2 t:TEXCOORD0):COLOR{float4 a=tex2D(s,t);float l=dot(a.rgb,float3(0.299,0.587,0.114));return lerp(a,l,0.61803398875);}",
    "float4 k;float4 main(float3 n:TEXCOORD0):COLOR{return pow(saturate(dot(normalize(n),normalize(float3(1,2,3)))),17.5)*k;}",
    "float4 main(float2 t:TEXCOORD0):COLOR{return frac(sin(dot(t,float2(12.9898,78.233)))*43758.5453);}",
    "float4 main(float2 t:TEXCOORD0):COLOR{return atan2(t.y,t.x)*(1/3.14159265)+log2(7.7)+sqrt(2);}",
    "sampler s;float2 p;float4 main(float2 t:TEXCOORD0):COLOR{if(t.x>0.25*p.x)return tex2D(s,t*1.1-0.05);return tex2D(s,t.yx)*0.7071067;}"};
static void shaders(int pass) {
    for (int k = 0; k < 8; k++) {
        ptr shader = 0, errors = 0; u32 n = 0;
        while (sources[k][n]) n++;
        int hr = D3DXCompileShader(sources[k], n, 0, 0, "main", "ps_3_0", 0, &shader, &errors, 0);
        if (hr < 0) { PRINT("WRONG shader %d: %s\r\n", k, errors ? CALL(errors, 3, char *)(errors) : "?"); continue; }
        sizes[pass][k] = CALL(shader, 4, u32)(shader);
        memcpy(code[pass][k], CALL(shader, 3, ptr)(shader), sizes[pass][k] < 4096 ? sizes[pass][k] : 4096);
    }
}
void start(void) {
    double t0 = now(); math(0); double t1 = now(); shaders(0); double t2 = now();
    ptr window = CreateWindowExA(0, "static", "x87", 0x10CF0000, 100, 100, 320, 240, 0, 0, GetModuleHandleA(0), 0), dc = GetDC(window);
    FORMAT format = {40, 1, 0x25, {0, 32}};
    SetPixelFormat(dc, ChoosePixelFormat(dc, &format), &format);
    double t3 = now(); math(1); double t4 = now(); shaders(1); double t5 = now();
    int wrong = 0, compared = 0, finite = 0, bytes = 0, differ = 0;
    for (int i = 0; i < SAMPLES; i++) for (int k = 0; k < 143; k++) {
        float a = results[0][i][k], b = results[1][i][k], d = a > b ? a - b : b - a, m = a < 0 ? -a : a;
        compared++; finite += a - a == 0;
        if (!(d <= 2e-5f * (m > 1 ? m : 1)) && !(a != a && b != b) && a != b && wrong++ < 10) PRINT("WRONG sample %d value %d: %d -> %d\r\n", i, k, (int)(a * 1e5f), (int)(b * 1e5f));
    }
    for (int k = 0; k < 8; k++) {
        if (sizes[0][k] != sizes[1][k]) { PRINT("WRONG shader %d size %d -> %d\r\n", k, sizes[0][k], sizes[1][k]); wrong++; continue; }
        bytes += sizes[0][k];
        for (u32 j = 0; j < sizes[0][k]; j++) differ += code[0][k][j] != code[1][k][j];
    }
    PRINT("compared %d values (%d finite), wrong %d, shaders %d bytes, different %d\r\n", compared, finite, wrong, bytes, differ);
    PRINT("physics-like math %d us -> %d us, shaders %d us -> %d us\r\n", (int)((t1 - t0) * 1e6), (int)((t4 - t3) * 1e6), (int)((t2 - t1) * 1e6), (int)((t5 - t4) * 1e6));
    ExitProcess(wrong ? 1 : 0);
}
