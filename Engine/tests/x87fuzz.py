#!/usr/bin/env python3
"""Печатает исходник C со случайными отрезками x87. Каждый считает результат, который потом сравнивается до и после перевода."""
import random, sys
random.seed(int(sys.argv[1]) if len(sys.argv) > 1 else 1)
count = int(sys.argv[2]) if len(sys.argv) > 2 else 400
P6 = len(sys.argv) > 3 and "586" not in sys.argv[3]
# Раскладка: esi -> вход: 8 float, 8 double (с 32), 8 int (с 96), 8 short (с 128). edi -> выход: 16 double, 16 int (с 128).
F = lambda: f"{4 * random.randrange(8)}(%esi)"
D = lambda: f"{32 + 8 * random.randrange(8)}(%esi)"
I = lambda: f"{96 + 4 * random.randrange(8)}(%esi)"
S = lambda: f"{128 + 2 * random.randrange(8)}(%esi)"
plain = ["movl 96(%esi),%ecx", "leal 4(%ecx),%ecx", "addl %ecx,%edx", "incl %edx", "pushl %edx\\n popl %ecx", "movzwl %cx,%ecx", "xorl %ecx,%edx", "imull $3,%ecx,%ecx"]


def body():
    code, depth, doubles, ints = [], 0, 0, 0
    # Иногда отрезок начинается со значений, которые уже лежат в x87.
    for _ in range(random.choice([0, 0, 0, 1, 2])):
        code.append(f"fldl {D()}"); depth += 1
    if depth:
        code.append("jmp 1f\\n1:")
    for _ in range(random.randrange(8, 40)):
        r = random.random()
        if r < 0.08: code.append(random.choice(plain))
        elif depth < 2 or (depth < 6 and r < 0.35):
            kind = random.randrange(9)
            code.append([f"flds {F()}", f"fldl {D()}", f"fildl {I()}", f"filds {S()}", "fld1", "fldpi", "fldz\\n fadds 4(%esi)", f"flds {F()}", "fld %st(0)" if depth else f"fldl {D()}"][kind]); depth += 1
        elif r < 0.60:
            op = random.choice(["fadd", "fmul", "fsub", "fsubr", "fadd", "fsub"])
            kind = random.randrange(5)
            if kind == 0: code.append(f"{op}s {F()}")
            elif kind == 1: code.append(f"{op}l {D()}")
            elif kind == 2: code.append(f"{op.replace('f', 'fi', 1)}{random.choice(['l ' + I(), 's ' + S()])}")
            elif kind == 3: code.append(f"{op} %st({random.randrange(depth)}),%st")
            else: code.append(f"{op} %st,%st({random.randrange(1, depth)})")
        elif r < 0.70:
            code.append(f"{random.choice(['faddp', 'fmulp', 'fsubp', 'fsubrp'])} %st,%st({random.randrange(1, depth)})"); depth -= 1
        elif r < 0.74:
            code.append(random.choice([f"fdivl {D()}", f"fdivs {F()}", "fabs\\n fadds 0(%esi)\\n fdivrl 40(%esi)", "fabs\\n fsqrt", f"fidivl {I()}"]))
        elif r < 0.80: code.append(random.choice(["fchs", "fabs", f"fxch %st({random.randrange(1, depth)})", f"fxch %st({random.randrange(1, depth)})", f"fst %st({random.randrange(1, depth)})", "fmul %st,%st(0)\\n fmuls 0(%esi)\\n fdivl 40(%esi)", "fadd %st,%st(0)"]))
        elif r < 0.82 and P6: code.append(f"cmpl %ecx,%edx\\n fcmov{random.choice(['b', 'e', 'be', 'nb', 'ne', 'nbe', 'u', 'nu'])} %st({random.randrange(1, depth)}),%st")
        elif r < 0.84 and P6 and ints < 15: code.append(f"{random.choice(['fcomi', 'fucomi'])} %st({random.randrange(1, depth)}),%st\\n sbbl %eax,%eax\\n movl %eax,{128 + 4 * ints}(%edi)"); ints += 1
        elif r < 0.845: code.append(random.choice(["fsin", "fcos", "frndint", "fsincos\\n faddp", "fabs\\n fadds 0(%esi)\\n fpatan" if depth > 1 else "fsin", "fsin\\n fptan\\n faddp", "fabs\\n fadds 0(%esi)\\n fldln2\\n fxch %st(1)\\n fyl2x"])); depth -= code[-1].endswith("fpatan")
        elif r < 0.85: code.append("movl %ecx,8(%esp)\\n movl $0,12(%esp)\\n fildll 8(%esp)\\n faddp %st,%st(1)")
        elif r < 0.86 and doubles < 15: code.append(f"fildll {32 + 8 * random.randrange(8)}(%esi)\\n fistpll {8 * doubles}(%edi)"); doubles += 1
        elif r < 0.90 and ints < 15:
            kind = random.randrange(6)
            if kind == 0: code.append(f"fcoms {F()}")
            elif kind == 1: code.append(f"fcompl {D()}"); depth -= 1
            elif kind == 2: code.append("fcompp"); depth -= 2
            elif kind == 3: code.append(f"fucomp %st({random.randrange(1, depth)})"); depth -= 1
            elif kind == 4: code.append("ftst")
            else: code.append(f"fcom %st({random.randrange(1, depth)})\\n fstp %st(0)"); depth -= 1
            # Между сравнением и чтением результата компиляторы вставляют перестановки и новые значения.
            while depth > 1 and random.random() < 0.35:
                code.append(random.choice([f"fxch %st({random.randrange(1, depth)})", f"fadds {F()}", "fchs", f"fst %st({random.randrange(1, depth)})", f"fadd %st,%st({random.randrange(1, depth)})"]))
            if depth > 2 and random.random() < 0.3: code.append(f"fstp %st({random.randrange(1, depth)})"); depth -= 1
            code.append(f"fnstsw %ax\\n andl $0x4500,%eax\\n movl %eax,{128 + 4 * ints}(%edi)"); ints += 1
        elif r < 0.95 and doubles < 15:
            code.append(random.choice([f"fstpl {8 * doubles}(%edi)", f"fsts {8 * doubles}(%edi)\\n flds {8 * doubles}(%edi)\\n fstpl {8 * doubles}(%edi)\\n fstp %st(0)", f"fstps 8(%esp)\\n flds 8(%esp)\\n fstpl {8 * doubles}(%edi)"])); depth -= 1; doubles += 1
        elif ints < 15:
            trunc = random.random() < 0.5
            code.append("fld %st(0)\\n fabs\\n fld1\\n faddp\\n fdivrs 0(%esi)\\n fmuls 4(%esi)")
            store = f"fistpl {128 + 4 * ints}(%edi)"
            code.append(f"fnstcw 0(%esp)\\n movzwl 0(%esp),%eax\\n orl $0xC00,%eax\\n movw %ax,2(%esp)\\n fldcw 2(%esp)\\n {store}\\n fldcw 0(%esp)" if trunc else store); ints += 1
        elif depth: code.append("fstp %st(0)"); depth -= 1
    if random.random() < 0.3 and depth: code.append("jmp 2f\\n2:")
    while depth:
        code.append(f"fstpl {8 * doubles}(%edi)" if doubles < 16 else "fstp %st(0)"); depth -= 1; doubles += 1
    return "\\n ".join(code)


print("typedef struct { float f[8]; double d[8]; int i[8]; short s[8]; } input; typedef struct { double d[16]; int i[16]; } output;")
for n in range(count):
    print(f'__attribute__((naked, noinline, aligned(16))) static void fuzz{n}(const input *in, output *out) {{ __asm__("pushl %esi\\n pushl %edi\\n movl 12(%esp),%esi\\n movl 16(%esp),%edi\\n subl $16,%esp\\n xorl %edx,%edx\\n {body()}\\n movl %edx,188(%edi)\\n addl $16,%esp\\n popl %edi\\n popl %esi\\n ret"); }}')
print("static void (*const fuzz[])(const input *, output *) = {" + ", ".join(f"fuzz{n}" for n in range(count)) + "};")
