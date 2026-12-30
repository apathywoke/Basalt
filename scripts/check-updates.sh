#!/bin/zsh
# Проба обновлений целиком: старая пробная версия находит новую, ставит её и перезапускается, а подделки отвергает.
# Ключ, папка данных и сервер пробные. Настоящий Basalt, его данные и GitHub не затрагиваются. Окно пробной версии
# ненадолго появится на экране.
set -euo pipefail
cd "${0:A:h}/.."
work="$(mktemp -d)"; data="$HOME/Library/Application Support/BasaltUpdateTest"; port=8791; failed=0
finish() { pkill -f "$work/live/Basalt.app" 2>/dev/null || true; kill $server 2>/dev/null || true; rm -rf "$work" "$data"
  defaults delete app.basalt.updatetest >/dev/null 2>&1 || true; rm -rf ~/Library/Caches/app.basalt.updatetest; }
trap finish EXIT
cat > "$work/key.swift" <<'SWIFT'
import CryptoKit
import Foundation
for name in ["real", "fake"] {
    let key = Curve25519.Signing.PrivateKey()
    try! key.rawRepresentation.base64EncodedString().write(toFile: "\(CommandLine.arguments[1])/\(name).key", atomically: true, encoding: .utf8)
    try! key.publicKey.rawRepresentation.base64EncodedString().write(toFile: "\(CommandLine.arguments[1])/\(name).pub", atomically: true, encoding: .utf8)
}
SWIFT
swift "$work/key.swift" "$work"
mkdir -p "$work/site" "$work/live"
export BASALT_CONFIG=debug BASALT_FOLDER=BasaltUpdateTest BASALT_UPDATE_KEY="$(<"$work/real.pub")" BASALT_FEED="http://localhost:$port/appcast.xml"
export BASALT_DOWNLOADS="http://localhost:$port" BASALT_OUT="$work/site" BASALT_APPCAST="$work/site/appcast.xml" BASALT_NOTES="$work/notes.txt"
printf '[en]\n- Test update\n[ru]\n- Проба\n' > "$work/notes.txt"
echo "Собираю пробные версии 0.8 и 0.9"
BASALT_VERSION=0.8 BASALT_APP="$work/old/Basalt.app" scripts/build-app.sh >/dev/null 2>&1
BASALT_VERSION=0.9 BASALT_APP="$work/new/Basalt.app" BASALT_KEY_FILE="$work/real.key" scripts/release.sh >/dev/null 2>&1
cp "$work/site/appcast.xml" "$work/good.xml"; cp "$work/site/Basalt-0.9.zip" "$work/good.zip"
python3 -m http.server $port --bind 127.0.0.1 --directory "$work/site" >/dev/null 2>&1 & server=$!
sleep 1

try() { # что проверяем, ожидаемая версия, слово в журнале
  pkill -f "$work/live/Basalt.app" 2>/dev/null || true; sleep 1
  rm -rf "$work/live/Basalt.app" "$data"; ditto "$work/old/Basalt.app" "$work/live/Basalt.app"
  # Через macOS, как у человека: иначе права программе достались бы от терминала.
  open -n -g --env BASALT_UPDATE_TEST=1 "$work/live/Basalt.app"
  local version="" log="$data/Logs/basalt.log"
  for i in $(seq 40); do
    sleep 1; version="$(plutil -extract CFBundleShortVersionString raw "$work/live/Basalt.app/Contents/Info.plist" 2>/dev/null || true)"
    grep -q "$3" "$log" 2>/dev/null && [[ "$version" = "$2" ]] && { sleep 3; break; }
  done
  local alive="$(pgrep -f "$work/live/Basalt.app/Contents/MacOS/Basalt" | wc -l | tr -d ' ')"
  if [[ "$version" = "$2" && "$alive" = 1 ]] && grep -q "$3" "$log"; then echo "OK     $1 (версия $version, программа работает)"
  else echo "ОШИБКА $1: версия $version, запущено $alive"; tail -6 "$log" 2>/dev/null || true; failed=1; fi
}

try "обновление ставится и программа открывается снова" 0.9 "Basalt 0.9"
codesign --verify --deep --strict "$work/live/Basalt.app" && echo "OK     обновлённая программа цела" || { echo "ОШИБКА программа повреждена"; failed=1; }

printf 'x' | dd of="$work/site/Basalt-0.9.zip" bs=1 seek=5000 conv=notrunc 2>/dev/null
try "испорченный архив отвергнут" 0.8 "ОШИБ обновление"
cp "$work/good.zip" "$work/site/Basalt-0.9.zip"

sed 's/Test update/Fake/' "$work/good.xml" > "$work/site/appcast.xml"
try "изменённый список версий отвергнут" 0.8 "ОШИБ обновление"

rm "$work/site/appcast.xml"
BASALT_VERSION=0.9 BASALT_APP="$work/new/Basalt.app" BASALT_KEY_FILE="$work/fake.key" scripts/release.sh >/dev/null 2>&1
try "версия с чужой подписью отвергнута" 0.8 "ОШИБ обновление"

rm "$work/site/appcast.xml"
BASALT_VERSION=0.8 BASALT_APP="$work/same/Basalt.app" BASALT_KEY_FILE="$work/real.key" scripts/release.sh >/dev/null 2>&1
try "если новой версии нет, ничего не меняется" 0.8 "новой версии нет"

# Скачанную программу macOS запускает из временной папки. Там обновиться нельзя, и сказать надо об этом, а не об интернете.
pkill -f "$work/live/Basalt.app" 2>/dev/null || true; rm -rf "$data"; away="$work/AppTranslocation/1/d/Basalt.app"; ditto "$work/old/Basalt.app" "$away"
defaults delete app.basalt.updatetest >/dev/null 2>&1 || true
open -n -g --env BASALT_UPDATE_TEST=1 "$away"
for i in $(seq 20); do sleep 1; grep -q "не из «Программ»" "$data/Logs/basalt.log" 2>/dev/null && break; done; sleep 2
if grep -q "не из «Программ»" "$data/Logs/basalt.log" && ! grep -q "ОШИБ" "$data/Logs/basalt.log"; then echo "OK     из временной папки просит перенести в «Программы»"
else echo "ОШИБКА временная папка"; tail -5 "$data/Logs/basalt.log"; failed=1; fi
pkill -f "$away" || true
exit $failed
