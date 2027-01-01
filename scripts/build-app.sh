#!/bin/zsh
# Собирает build/Basalt.app
# Версия лежит в файле VERSION, открытый ключ подписи обновлений в scripts/update-key.pub.
# Для пробы обновлений (scripts/check-updates.sh) всё это можно подменить переменными BASALT_*.
set -euo pipefail
cd "${0:A:h}/.."
version="${BASALT_VERSION:-$(<VERSION)}"
[[ "$version" =~ '^[0-9]+\.[0-9]+(\.[0-9]+)?$' ]] || { echo "Версия должна быть вида 0.2 или 0.2.1, а не «$version»"; exit 1; }
# macOS и Sparkle сравнивают номер сборки: 0.2.1 → 201.
parts=(${(s:.:)version} 0); number=$((parts[1] * 10000 + parts[2] * 100 + parts[3]))
key="${BASALT_UPDATE_KEY:-$(cat scripts/update-key.pub 2>/dev/null || true)}"
feed="${BASALT_FEED:-https://raw.githubusercontent.com/apathywoke/Basalt/main/appcast.xml}"
config="${BASALT_CONFIG:-release}"
python3 -I scripts/check-translations.py
swift build -c "$config" --product Basalt
app="${BASALT_APP:-build/Basalt.app}"
# Удаляем старую сборку целиком: перезапись файла на месте уронила бы запущенное приложение.
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp ".build/$config/Basalt" "$app/Contents/MacOS/Basalt"
# Отладочные записи хранят пути к папкам того, кто собирал.
strip -S "$app/Contents/MacOS/Basalt"
if [[ ! -f build/Basalt.icns || scripts/icon.swift -nt build/Basalt.icns ]]; then
  swiftc -Ounchecked -o .build/draw-icon scripts/icon.swift
  .build/draw-icon build/Basalt.iconset plain
  iconutil -c icns build/Basalt.iconset -o build/Basalt.icns
fi
cp build/Basalt.icns "$app/Contents/Resources/Basalt.icns"
cp tips.json "$app/Contents/Resources/tips.json"
profile=(); [[ -n "${BASALT_PROFILE:-}" ]] && profile=(-DBASALT_PROFILE Engine/profile.c)
# Имя библиотеки задаём сами: иначе внутрь попал бы путь папки, где её собирали.
# Библиотека движка для игр Windows. Лицензии Wine и DXMT (LGPL) приходят вместе с ними при установке.
clang -arch x86_64 -mmacosx-version-min=14.0 -O2 -Wall -Werror -fvisibility=hidden -dynamiclib -lobjc $profile \
  -install_name build/Basalt.app/Contents/Resources/libmetalbridge.dylib \
  -o "$app/Contents/Resources/libmetalbridge.dylib" Engine/metalbridge.c Engine/fastx87.c Engine/lowgl.c Engine/quickcalls.c
codesign --force --sign - "$app/Contents/Resources/libmetalbridge.dylib"
python3 -I Engine/tests/winlink.py Engine/screen.c "$app/Contents/Resources/screen.exe" -iquote Engine/tests
# Режим DirectX 12: ntdll из Wine 11.23 с правкой wine-d3dmetal.patch (LGPL 2.1). Файлов Apple в приложении нет, только текст
# её лицензии: с ним соглашаются до загрузки.
mkdir "$app/Contents/Resources/dx12"
cp Engine/dx12/ntdll.so Engine/dx12/ntdll.dll Engine/wine-d3dmetal.patch Engine/patch-ntdll.py Engine/dx12/License.rtf Engine/dx12/Acknowledgements.rtf "$app/Contents/Resources/dx12/"
codesign --force --sign - "$app/Contents/Resources/dx12/ntdll.so"
# Sparkle заменяет программу при обновлении. Его службы XPC нужны только программам из песочницы.
mkdir "$app/Contents/Frameworks"
ditto .build/artifacts/sparkle/Sparkle/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework "$app/Contents/Frameworks/Sparkle.framework"
sparkle="$app/Contents/Frameworks/Sparkle.framework"
rm -rf "$sparkle/XPCServices" "$sparkle/Versions/B/XPCServices" "$sparkle/Headers" "$sparkle/PrivateHeaders" "$sparkle/Modules" \
  "$sparkle/Versions/B/Headers" "$sparkle/Versions/B/PrivateHeaders" "$sparkle/Versions/B/Modules"
for part in Versions/B/Autoupdate Versions/B/Updater.app ""; do codesign --force --sign - "$sparkle/$part"; done
# Тексты лицензий должны идти вместе с программой.
mkdir "$app/Contents/Resources/Licenses"
cp LICENSE "$app/Contents/Resources/Licenses/Basalt-GPL-3.0.txt"
cp Engine/LICENSE "$app/Contents/Resources/Licenses/Engine-LGPL-2.1.txt"
cp Engine/NOTICE.md "$app/Contents/Resources/Licenses/Engine-NOTICE.md"
cp .build/artifacts/sparkle/Sparkle/LICENSE "$app/Contents/Resources/Licenses/Sparkle.txt"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleDevelopmentRegion</key><string>ru</string>
<key>CFBundleLocalizations</key><array><string>ru</string><string>en</string><string>de</string></array>
<key>CFBundleExecutable</key><string>Basalt</string>
<key>CFBundleIconFile</key><string>Basalt</string>
<key>CFBundleIdentifier</key><string>app.basalt.launcher</string>
<key>CFBundleName</key><string>Basalt</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>VERSION</string>
<key>CFBundleVersion</key><string>NUMBER</string>
<key>LSApplicationCategoryType</key><string>public.app-category.games</string>
<key>LSMinimumSystemVersion</key><string>26.0</string>
</dict></plist>
PLIST
plist="$app/Contents/Info.plist"
sed -i '' "s/VERSION/$version/; s/NUMBER/$number/" "$plist"
if [[ -n "$key" ]]; then
  plutil -insert SUFeedURL -string "$feed" "$plist"
  plutil -insert SUPublicEDKey -string "$key" "$plist"
  # Подписан не только архив, но и сам список версий. Подпись проверяется ещё до распаковки.
  plutil -insert SURequireSignedFeed -bool true "$plist"
  plutil -insert SUVerifyUpdateBeforeExtraction -bool true "$plist"
  plutil -insert SUScheduledCheckInterval -integer 86400 "$plist"
else
  echo "Нет scripts/update-key.pub: эта сборка не сможет обновляться сама."
fi
if [[ -n "${BASALT_FOLDER:-}" ]]; then
  # Пробная сборка: своё имя, своя папка данных, список версий с этого же Mac.
  plutil -insert BasaltFolder -string "$BASALT_FOLDER" "$plist"
  plutil -replace CFBundleIdentifier -string app.basalt.updatetest "$plist"
  plutil -insert NSAppTransportSecurity -xml '<dict><key>NSAllowsLocalNetworking</key><true/></dict>' "$plist"
fi
codesign --force --sign - "$app"
echo "Готово: $PWD/$app"
# Пути того, кто собирал, людям не отдаём. В отладочной сборке они есть всегда.
if [[ "$config" = release ]] && found="$(grep -rlaF -e "$HOME/" -e /private/tmp/ -e /private/var/folders/ "$app")"; then echo "В программу попали пути этого Mac:"; echo "$found"; exit 1; fi
