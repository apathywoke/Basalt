#!/usr/bin/env python3
"""Обходит баг Rosetta 2 в 32-битных играх. Меняет wow64cpu.dll из Wine 11.23 в папке движка Basalt.

Wine переходит между 32- и 64-битным кодом дальними прыжками (ljmp). Rosetta иногда попадает по верному
адресу, но в неверном режиме, и игра виснет или падает (WineHQ 60034 и 60494). Способ взят у CodeWeavers
(CrossOver, "CW HACK 20760", LGPL-2.1+): вход дальним вызовом (lcall), выход дальним возвратом (lretq).
"""
import hashlib, os, shutil, sys

BEFORE = "23ba095a19e66d24f119305c1ed2a72ad2fc598c440e828efb0a1a85ea0981b3"
SYSCALL, UNIX_CALL = 0x110C, 0x1210          # syscall_32to64 и unix_call_32to64
STUBS = 0x1DA0                               # свободный хвост секции .text

engine = os.path.expanduser("~/Library/Application Support/Basalt/Engine")
path = sys.argv[1] if len(sys.argv) > 1 else f"{engine}/wine/lib/wine/x86_64-windows/wow64cpu.dll"
data = bytearray(open(path, "rb").read())


def put(at, old, new):
    old, new = bytes.fromhex(old), bytes.fromhex(new) if isinstance(new, str) else new
    assert len(old) == len(new) and data[at:at + len(old)] == old, f"неожиданные байты по адресу {at:#x}"
    data[at:at + len(old)] = new


def rel(target, after):
    return (target - after).to_bytes(4, "little", signed=True)


if data[STUBS:STUBS + 3] == bytes.fromhex("83c408"):
    sys.exit("уже исправлен")
if hashlib.sha256(data).hexdigest() != BEFORE:
    sys.exit("незнакомая версия wow64cpu.dll, ничего не меняю")

# Заглушки: add $8,%esp (убрать адрес, который положил lcall) и прыжок на прежнее место.
code = bytearray()
enter_syscall = STUBS
code += bytes.fromhex("83c408e9") + rel(SYSCALL, STUBS + 8)
enter_unix = STUBS + len(code)
code += bytes.fromhex("83c408e9") + rel(UNIX_CALL, enter_unix + 8)
leave = STUBS + len(code)
code += bytes.fromhex("4987e6"      # xchg  %r14,%rsp
                      "4883ec10"    # sub   $0x10,%rsp
                      "418b5604"    # mov   4(%r14),%edx     сегмент
                      "4889542408"  # mov   %rdx,8(%rsp)
                      "418b16"      # mov   (%r14),%edx      адрес
                      "48891424"    # mov   %rdx,(%rsp)
                      "48cb")       # lretq
assert STUBS + len(code) <= 0x2000 and len(set(data[STUBS:STUBS + len(code)])) == 1, "хвост .text занят"
data[STUBS:STUBS + len(code)] = code

for at in (0x11A9, 0x1292):         # xchg %r14,%rsp; ljmp *(%r14)  ->  jmp leave
    put(at, "4987e641ff2e", b"\xe9" + rel(leave, at + 5) + b"\x90")
put(0x1402, "66c700ff2d", "66c700ff1d")          # ljmp -> lcall
put(0x1423, "66c7400cff2d", "66c7400cff1d")
put(0x140E, "488d0df7fcffff", bytes.fromhex("488d0d") + rel(enter_syscall, 0x1415))
put(0x1430, "488d15d9fdffff", bytes.fromhex("488d15") + rel(enter_unix, 0x1437))

pe = int.from_bytes(data[0x3C:0x40], "little")   # заглушки должны входить в размер секции .text
text = pe + 24 + int.from_bytes(data[pe + 20:pe + 22], "little")
assert data[text:text + 5] == b".text"
data[text + 8:text + 12] = (0x1000).to_bytes(4, "little")

os.makedirs(f"{engine}/original/x86_64-windows", exist_ok=True)
backup = f"{engine}/original/x86_64-windows/wow64cpu.dll"
if not os.path.exists(backup):
    shutil.copy2(path, backup)
with open(path + ".new", "wb") as file:
    file.write(data)
os.replace(path + ".new", path)     # запущенные программы продолжают работать со старой копией
print("исправлен:", hashlib.sha256(data).hexdigest())
