#!/usr/bin/env python3
"""Возвращает в 64-битную ntdll.dll функцию __wine_unix_call: patch-ntdll.py <исходная> <новая>

D3DMetal (DirectX 12 от Apple) вызывает её, а в новых версиях Wine вместо функции остался указатель
__wine_unix_call_dispatcher с теми же аргументами. В конец файла добавляется раздел с переходом по этому
указателю и новой таблицей экспорта. Код самой Wine и файлы Apple не меняются.
"""
import struct, sys

NAME = "__wine_unix_call"


def patch(data):
    d = bytearray(data)
    nt = struct.unpack_from("<I", d, 60)[0]
    count, opt_size = struct.unpack_from("<H", d, nt + 6)[0], struct.unpack_from("<H", d, nt + 20)[0]
    opt, table = nt + 24, nt + 24 + opt_size
    assert d[:2] == b"MZ" and struct.unpack_from("<H", d, opt)[0] == 0x20B, "нужна 64-битная ntdll.dll"
    sections = [struct.unpack_from("<IIII", d, table + 40 * i + 8) for i in range(count)]

    def off(rva):
        for size, address, raw_size, raw in sections:
            if address <= rva < address + max(size, raw_size):
                return raw + rva - address
        raise ValueError(hex(rva))

    def text(rva):
        start = off(rva)
        return bytes(d[start:d.index(0, start)]).decode()

    old, old_size = struct.unpack_from("<II", d, opt + 112)
    head = bytearray(d[off(old):off(old) + 40])
    module, base, functions, names, f_rva, n_rva, o_rva = struct.unpack_from("<IIIIIII", head, 12)
    code = list(struct.unpack_from("<%dI" % functions, d, off(f_rva)))
    listed = list(zip(struct.unpack_from("<%dI" % names, d, off(n_rva)), struct.unpack_from("<%dH" % names, d, off(o_rva))))
    found = {text(rva): code[index] for rva, index in listed}
    if NAME in found:
        return data
    assert not any(old <= rva < old + old_size for rva in code), "переадресованный экспорт не поддерживается"
    pointer = found["__wine_unix_call_dispatcher"]

    align, file_align = struct.unpack_from("<II", d, opt + 32)
    up = lambda value, step: (value + step - 1) // step * step
    start = up(max(a + max(s, r) for s, a, r, _ in sections), align)
    raw = up(len(d), file_align)
    assert table + 40 * (count + 1) <= struct.unpack_from("<I", d, opt + 60)[0], "нет места в заголовке"

    stub = b"\xff\x25" + struct.pack("<i", pointer - (start + 6))   # jmp *__wine_unix_call_dispatcher(%rip)
    body = bytearray(stub.ljust(16, b"\xcc"))
    code.append(start)
    name_rva = start + len(body) + 40
    listed.append((name_rva, functions))
    ordered = sorted(listed, key=lambda item: NAME if item[0] == name_rva else text(item[0]))
    directory = start + len(body)
    tail = bytearray((NAME + "\0").encode().ljust(20, b"\0"))
    f_new = directory + 40 + len(tail)
    n_new = f_new + 4 * len(code)
    o_new = n_new + 4 * len(ordered)
    struct.pack_into("<IIIIII", head, 16, base, len(code), len(ordered), f_new, n_new, o_new)
    body += head + tail + struct.pack("<%dI" % len(code), *code)
    body += struct.pack("<%dI" % len(ordered), *(r for r, _ in ordered)) + struct.pack("<%dH" % len(ordered), *(i for _, i in ordered))

    struct.pack_into("<II", d, opt + 112, directory, len(body) - 16)
    struct.pack_into("<8sIIIIIIHHI", d, table + 40 * count, b".basalt", len(body), start, up(len(body), file_align), raw, 0, 0, 0, 0, 0x60000020)
    struct.pack_into("<H", d, nt + 6, count + 1)
    struct.pack_into("<I", d, opt + 56, up(start + len(body), align))
    return bytes(d.ljust(raw, b"\0") + body.ljust(up(len(body), file_align), b"\0"))


if __name__ == "__main__":
    result = patch(open(sys.argv[1], "rb").read())
    open(sys.argv[2], "wb").write(result)
