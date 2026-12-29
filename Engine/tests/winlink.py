#!/usr/bin/env python3
"""Собирает маленький exe для Windows из одного файла C без компилятора для Windows.

  winlink.py программа.c программа.exe [--32] [ключи clang...]

Объектный файл делает системный clang, а этот скрипт связывает его: раскладывает секции, правит ссылки и
строит таблицу импорта. Библиотеки перечислены в самом исходнике строками вида
  // import: user32.dll CreateWindowExA ShowWindow
Точка входа: void start(void). Стандартной библиотеки C нет.
"""
import os, re, struct, subprocess, sys, tempfile

args = sys.argv[1:]
bits32 = "--32" in args
args = [a for a in args if a != "--32"]
source, output, flags = args[0], args[1], args[2:]
target = "i386-pc-windows-gnu" if bits32 else "x86_64-pc-windows-gnu"
obj = tempfile.mktemp(suffix=".o")
subprocess.run(["clang", "-target", target, "-c", "-O2", "-Wall", "-ffreestanding", "-fno-builtin", "-fno-math-errno", "-nostdinc", "-fno-stack-protector",
                "-mno-stack-arg-probe", "-fno-asynchronous-unwind-tables", *flags, source, "-o", obj], check=True)
data = open(obj, "rb").read()
os.unlink(obj)

machine, count, _, symoff, nsyms, _, _ = struct.unpack_from("<HHIIIHH", data)
strings = symoff + 18 * nsyms
text = lambda at: data[at:data.index(b"\0", at)].decode()
BASE, PAGE = (0x400000 if bits32 else 0x140000000), 0x1000

sections, rva = {}, PAGE
for i in range(count):
    at = 20 + 40 * i
    name = data[at:at + 8].rstrip(b"\0").decode()
    if name.startswith("/"):
        name = text(strings + int(name[1:]))
    _, _, size, raw, relocs, _, nrelocs, _, traits = struct.unpack_from("<IIIIIIHHI", data, at + 8)
    if traits & 0x02000A00 or not size or name.startswith((".debug", ".pdata", ".xdata")):
        continue                                   # служебные и отладочные
    body = bytearray(size) if traits & 0x80 else bytearray(data[raw:raw + size])
    sections[i + 1] = dict(name=name, body=body, relocs=(relocs, nrelocs), rva=rva, traits=traits & 0xF00000FF)
    rva = (rva + size + PAGE - 1) & -PAGE

symbols, common, skip = [], bytearray(), 0
for i in range(nsyms):
    if skip:
        skip -= 1
        symbols.append(None)
        continue
    at = symoff + 18 * i
    name = text(strings + struct.unpack_from("<I", data, at + 4)[0]) if data[at:at + 4] == b"\0" * 4 else data[at:at + 8].rstrip(b"\0").decode()
    value, section, _, storage, skip = struct.unpack_from("<IhHBB", data, at + 8)
    if section == 0 and value and storage == 2:    # общая переменная без начального значения
        while len(common) % 16:
            common.append(0)
        symbols.append((name, "common", len(common)))
        common += bytes(value)
    else:
        symbols.append((name, section, value))
if common:
    sections["common"] = dict(name=".bss", body=common, relocs=(0, 0), rva=rva, traits=0xC0000040)
    rva = (rva + len(common) + PAGE - 1) & -PAGE

# Таблица импорта.
imports = {m[1]: m[2].split() for m in re.finditer(r"^// import: (\S+) (.+)$", open(source).read(), re.M)}
word, fmt = (4, "<I") if bits32 else (8, "<Q")
idata, slots, tables = bytearray(20 * (len(imports) + 1)), {}, []
for dll, names in imports.items():
    first = len(idata)
    idata += bytes(word * (len(names) + 1))
    for k, name in enumerate(names):
        slots[name] = rva + first + word * k
        struct.pack_into(fmt, idata, first + word * k, rva + len(idata))
        idata += b"\0\0" + name.encode() + b"\0" * (1 + (len(name) + 1) % 2)
    tables.append((first, len(idata)))
    idata += dll.encode() + b"\0"
    idata += bytes(-len(idata) % 8)
for k, (first, name) in enumerate(tables):
    struct.pack_into("<IIIII", idata, 20 * k, 0, 0, 0, rva + name, rva + first)
sections["idata"] = dict(name=".idata", body=idata, relocs=(0, 0), rva=rva, traits=0xC0000040)
import_rva, image_size = rva, (rva + len(idata) + PAGE - 1) & -PAGE


def address(symbol):
    name, section, value = symbol
    if section == "common" or section > 0:
        return sections[section]["rva"] + value
    plain = re.sub(r"@\d+$", "", name.replace("__imp__", "", 1).replace("__imp_", "", 1) if bits32 else name.replace("__imp_", "", 1))
    if name.startswith("__imp_") and plain in slots:
        return slots[plain]
    sys.exit(f"не найдено: {name}")


for section in sections.values():
    body, (at, n) = section["body"], section["relocs"]
    for k in range(n):
        where, index, kind = struct.unpack_from("<IIH", data, at + 10 * k)
        to = address(symbols[index])
        old = struct.unpack_from("<I", body, where)[0]
        if (bits32 and kind == 6) or (not bits32 and kind == 2):
            struct.pack_into("<I", body, where, (old + to + BASE) & 0xFFFFFFFF)
        elif not bits32 and kind == 1:
            struct.pack_into("<Q", body, where, struct.unpack_from("<Q", body, where)[0] + to + BASE)
        elif kind == (7 if bits32 else 3):
            struct.pack_into("<I", body, where, (old + to) & 0xFFFFFFFF)
        elif (bits32 and kind == 0x14) or (not bits32 and 4 <= kind <= 9):
            extra = 0 if bits32 else kind - 4
            struct.pack_into("<I", body, where, (old + to - section["rva"] - where - 4 - extra) & 0xFFFFFFFF)
        else:
            sys.exit(f"неизвестная ссылка {kind:#x}")

entry = next(address(s) for s in symbols if s and s[0] == ("_start" if bits32 else "start"))
table, raw, blob = bytearray(), 0x400, bytearray()
for section in sections.values():
    size = (len(section["body"]) + 0x1FF) & -0x200
    table += struct.pack("<8sIIIIIIHHI", section["name"][:8].encode(), len(section["body"]), section["rva"], size, raw, 0, 0, 0, 0, section["traits"])
    blob += section["body"].ljust(size, b"\0")
    raw += size
subsystem = 3 if "console" in open(source).read().split("\n", 1)[0] else 2
head = struct.pack("<BBIIIII", 14, 0, 0, 0, 0, entry, PAGE)
optional = (struct.pack("<H", 0x10B) + head + struct.pack("<II", PAGE, BASE) if bits32 else struct.pack("<H", 0x20B) + head + struct.pack("<Q", BASE))
optional += struct.pack("<IIHHHHHHIIIIHH", PAGE, 0x200, 6, 0, 0, 0, 6, 0, 0, image_size, 0x400, 0, subsystem, 0x100)
optional += struct.pack("<4I" if bits32 else "<4Q", 0x100000, 0x1000, 0x100000, 0x1000) + struct.pack("<II", 0, 16)
optional += bytes(8) + struct.pack("<II", import_rva, 20 * (len(imports) + 1)) + bytes(8 * 14)
dos = b"MZ" + bytes(58) + struct.pack("<I", 64)
header = dos + b"PE\0\0" + struct.pack("<HHIIIHH", machine, len(sections), 0, 0, 0, len(optional), 0x103 if bits32 else 0x23) + optional + table
assert len(header) <= 0x400
open(output, "wb").write(header.ljust(0x400, b"\0") + blob)
