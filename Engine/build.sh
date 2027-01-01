#!/bin/zsh
# Собирает библиотеки движка: metalbridge (рабочая, вместе с ускорителем x87) и snapshot (только для проверок).
set -e
here="${0:A:h}"; engine="$HOME/Library/Application Support/Basalt/Engine"
flags=(-arch x86_64 -mmacosx-version-min=14.0 -O2 -Wall -Werror -fvisibility=hidden -dynamiclib -lobjc)
clang $flags -o "$engine/libmetalbridge.dylib.new" "$here/metalbridge.c" "$here/fastx87.c" "$here/lowgl.c" "$here/quickcalls.c"
clang $flags -framework CoreGraphics -framework CoreFoundation -framework ImageIO -o "$engine/libsnapshot.dylib.new" "$here/snapshot.c"
for name in metalbridge snapshot; do codesign -f -s - "$engine/lib$name.dylib.new" 2>/dev/null; mv "$engine/lib$name.dylib.new" "$engine/lib$name.dylib"; done
