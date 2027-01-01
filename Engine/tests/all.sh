#!/bin/zsh
# Все проверки движка: примерно минута. Работает в отдельной среде Bottles/Test, игры и Steam не трогает.
here="${0:A:h}"; base="$HOME/Library/Application Support/Basalt"; tmp=$(mktemp -d); failed=0
export WINEPREFIX="$base/Bottles/Test"
[[ -d "$WINEPREFIX/drive_c" ]] || { echo "Создаю тестовую среду…"; mkdir -p "$WINEPREFIX"; "$here/../run.sh" wineboot -i >/dev/null 2>&1
  for pair in x86_64-windows:system32 i386-windows:syswow64; do cp "$base/Engine/dxmt/${pair%:*}/winemetal.dll" "$WINEPREFIX/drive_c/windows/${pair#*:}/"; done; }
try() { # название, исходник, ключи сборки
  python3 "$here/winlink.py" "$here/$2" $tmp/t.exe ${=3} 2>/dev/null || { echo "ОШИБКА $1: не собралось"; failed=1; return; }
  if perl -e 'alarm 40; exec @ARGV' "$here/../run.sh" $tmp/t.exe > $tmp/out.txt 2>/dev/null; then echo "OK     $1: $(grep -a '[^[:space:]]' $tmp/out.txt | tail -1 | tr -d '\r')"; else echo "ОШИБКА $1"; tail -5 $tmp/out.txt; failed=1; fi
}
try "Direct3D 11, 64 бита" d3d11.c ""
try "Direct3D 11, 32 бита" d3d11.c --32
try "Direct3D 9, 32 бита" d3d9.c --32
try "буферы Direct3D 9" d3d9buffers.c --32
try "ожидания потоков, 64 бита" sync.c ""
try "ожидания потоков, 32 бита" sync.c --32
# Нажатия подставляет свой помощник, поэтому запускаем без run.sh: там список библиотек задан жёстко.
if clang -arch x86_64 -fobjc-arc -dynamiclib -framework Cocoa -framework Carbon -o $tmp/keys.dylib "$here/keys.m" && python3 "$here/winlink.py" "$here/keys.c" $tmp/keys.exe --32 &&
  WINEMSYNC=1 WINEDEBUG=-all WINEDLLOVERRIDES="winedbg.exe=d" DYLD_INSERT_LIBRARIES="$tmp/keys.dylib:${BASALT_BRIDGE:-$base/Engine/libmetalbridge.dylib}" "$base/Engine/wine/bin/wine" $tmp/keys.exe > $tmp/out.txt 2>/dev/null
then echo "OK     WASD при русской раскладке"; else echo "ОШИБКА WASD при русской раскладке: $(grep -a letters $tmp/out.txt | tr -d '\r')"; failed=1; fi
# Быстрые переходы: обязаны включиться и не потерять ни одного потока.
quick="$WINEPREFIX/drive_c/steamapps/common/BasaltQuick"; mkdir -p "$quick"; printf 'BasaltQuick\tx87 quick\n' > $tmp/quick.txt; python3 "$here/winlink.py" "$here/stress.c" "$quick/t.exe" --32 2>/dev/null
good=0; for i in 1 2 3 4 5; do BASALT_BRIDGE_LOG=1 BASALT_GAMES=$tmp/quick.txt WINEMSYNC=1 WINEDEBUG=-all WINEDLLOVERRIDES="winedbg.exe=d" DYLD_INSERT_LIBRARIES="${BASALT_BRIDGE:-$base/Engine/libmetalbridge.dylib}" "$base/Engine/wine/bin/wine" 'C:\steamapps\common\BasaltQuick\t.exe' > $tmp/out.txt 2> $tmp/err.txt && grep -q "quick calls on" $tmp/err.txt && good=$((good + 1)); done
rm -f "$quick/t.exe"; rmdir "$quick" 2>/dev/null
if [[ $good = 5 ]]; then echo "OK     быстрые переходы: $(tr -d '\r' < $tmp/out.txt | tail -1)"; else echo "ОШИБКА быстрые переходы: целых запусков $good из 5"; failed=1; fi
# Счётчик кадров для итога игры: программа лежит там же, где игры Steam, и число кадров должно совпасть с её собственным.
game="$WINEPREFIX/drive_c/steamapps/common/BasaltTest"; mkdir -p "$game"; : > $tmp/games.txt
python3 "$here/winlink.py" "$here/d3d11.c" "$game/t.exe" 2>/dev/null
BASALT_GAMES=$tmp/games.txt perl -e 'alarm 40; exec @ARGV' "$here/../run.sh" 'C:\steamapps\common\BasaltTest\t.exe' > $tmp/out.txt 2>/dev/null
drawn=$(grep -a DONE $tmp/out.txt | tr -dc 0-9); IFS=$'\t' read -r name started seconds active counted slow < <(cat $tmp/Played/*.txt 2>/dev/null)
# Запись отстаёт не больше чем на 5 секунд, а первая секунда не считается.
if [[ "$name" = BasaltTest && ${counted:-0} -gt 0 && $counted -le ${drawn:-0} ]] && (( active > 3000 )); then echo "OK     счётчик кадров: $counted из $drawn за $((active / 1000)) с"
else echo "ОШИБКА счётчик кадров: $name $counted из $drawn"; failed=1; fi
# Предел кадров должен дойти и до 32-битной игры, которую открыл Steam. Библиотеку задаём сами: у run.sh она жёстко своя.
python3 "$here/winlink.py" "$here/launch.c" $tmp/launch.exe 2>/dev/null
for bits in "" --32; do
  python3 "$here/winlink.py" "$here/d3d11.c" "$game/t.exe" $bits 2>/dev/null; rm -rf $tmp/Played; printf 'BasaltTest\tfps=30\n' > $tmp/games.txt
  BASALT_GAMES=$tmp/games.txt WINEMSYNC=1 WINEDEBUG=-all WINEDLLOVERRIDES="winedbg.exe=d" DXMT_LOG_PATH=$tmp DYLD_INSERT_LIBRARIES="${BASALT_BRIDGE:-$base/Engine/libmetalbridge.dylib}" "$base/Engine/wine/bin/wine" $tmp/launch.exe > /dev/null 2>&1
  shown=$(cat $tmp/Played/*.txt 2>/dev/null | awk -F'\t' '{print int($5 * 1000 / $4 + 0.5)}')
  if (( ${shown:-0} >= 28 && ${shown:-0} <= 31 )); then echo "OK     предел 30 кадров, запуск как из Steam ${bits:-64 бита}: $shown"; else echo "ОШИБКА предел 30 кадров, запуск как из Steam ${bits:-64 бита}: ${shown:-нет кадров}"; failed=1; fi
done
# Худший случай: macOS не слушает просьбу DXMT. Предел обязан держать сам мостик.
sed 's/d3d11.preferredMaxFrameRate=%d;/d3d11.ignoredFrameRate=%d;/' "$here/../metalbridge.c" > $tmp/worst.c
clang -arch x86_64 -mmacosx-version-min=14.0 -O2 -fvisibility=hidden -dynamiclib -lobjc -o $tmp/worst.dylib $tmp/worst.c "$here/../fastx87.c" "$here/../lowgl.c" "$here/../quickcalls.c" && codesign -f -s - $tmp/worst.dylib 2>/dev/null
rm -rf $tmp/Played
BASALT_GAMES=$tmp/games.txt WINEMSYNC=1 WINEDEBUG=-all WINEDLLOVERRIDES="winedbg.exe=d" DXMT_LOG_PATH=$tmp DYLD_INSERT_LIBRARIES=$tmp/worst.dylib "$base/Engine/wine/bin/wine" $tmp/launch.exe > /dev/null 2>&1
shown=$(cat $tmp/Played/*.txt 2>/dev/null | awk -F'\t' '{print int($5 * 1000 / $4 + 0.5)}')
if (( ${shown:-0} >= 28 && ${shown:-0} <= 33 )); then echo "OK     предел 30 кадров без помощи macOS: $shown"; else echo "ОШИБКА предел 30 кадров без помощи macOS: ${shown:-нет кадров}"; failed=1; fi
# Замирания: сцена замирает нарочно четыре раза, и у каждого раза своя причина. Файл пишем мимо кеша, иначе диск не понадобится.
python3 "$here/winlink.py" "$here/d3d11.c" "$game/t.exe" -DFREEZE -DLENGTH=13 2>/dev/null; rm -rf $tmp/Played; printf 'BasaltTest\ttrace\n' > $tmp/games.txt
python3 -c 'import fcntl, os, sys
f = os.open(sys.argv[1], os.O_CREAT | os.O_WRONLY); fcntl.fcntl(f, 48, 1); part = os.urandom(1 << 24)
for _ in range(40): os.write(f, part)' "$game/big.bin"
BASALT_GAMES=$tmp/games.txt WINEMSYNC=1 WINEDEBUG=-all WINEDLLOVERRIDES="winedbg.exe=d" DXMT_LOG_PATH=$tmp DXMT_SHADER_CACHE_PATH=$tmp DYLD_INSERT_LIBRARIES="${BASALT_BRIDGE:-$base/Engine/libmetalbridge.dylib}" "$base/Engine/wine/bin/wine" 'C:\steamapps\common\BasaltTest\t.exe' > $tmp/out.txt 2>/dev/null
found=$(cat $tmp/Played/*.trace 2>/dev/null | awk -F'\t' '$1=="freeze" {n++; if (n==1 && $4>500 && $5<50) a++; if (n==2 && $7>=500) a++; if (n==3 && $6>=50 && $5*3>=$3) a++; if (n==4 && $4<200 && $5<50 && $7<50) a++} END {print n "/" a}')
if [[ "$found" = 4/4 ]]; then echo "OK     замирания: счёт, диск, шейдеры и ожидание различаются"; else echo "ОШИБКА замирания: $found"; cat $tmp/Played/*.trace 2>/dev/null; failed=1; fi
rm -f "$game/big.bin"
rm -f "$game/t.exe"; rmdir "$game" "${game:h}" "${game:h:h}" 2>/dev/null
export BASALT_X87=1
try "математика D3DX" d3dx.c "--32 -march=pentium4"
for seed in 101 102 103 104; do
  # Чётные наборы считают с точностью float, как после создания устройства DirectX 9.
  ( SINGLE=$([[ $((seed % 2)) = 0 ]] && echo 1) "$here/x87check.sh" $seed 300 $([[ $((seed % 2)) = 0 ]] && echo -march=pentium3 || echo -march=i586) > $tmp/$seed.txt; echo $? > $tmp/$seed.code ) &
done; wait
for seed in 101 102 103 104; do [[ $(<$tmp/$seed.code) = 0 ]] && echo "OK     x87, набор $seed: $(grep -a compared $tmp/$seed.txt)" || { echo "ОШИБКА x87, набор $seed"; cat $tmp/$seed.txt; failed=1; }; done
rm -rf $tmp; exit $failed
