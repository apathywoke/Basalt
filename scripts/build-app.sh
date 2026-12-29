#!/bin/zsh
# Собирает build/Basalt.app
set -euo pipefail
cd "${0:A:h}/.."
python3 -I scripts/check-translations.py
swift build -c release --product Basalt
app=build/Basalt.app
# Удаляем старую сборку целиком: перезапись файла на месте уронила бы запущенное приложение.
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp .build/release/Basalt "$app/Contents/MacOS/Basalt"
# Отладочные записи хранят пути к папкам того, кто собирал.
strip -S "$app/Contents/MacOS/Basalt"
if [[ ! -f build/Basalt.icns || scripts/icon.swift -nt build/Basalt.icns ]]; then
  swiftc -Ounchecked -o .build/draw-icon scripts/icon.swift
  .build/draw-icon build/Basalt.iconset plain
  iconutil -c icns build/Basalt.iconset -o build/Basalt.icns
fi
cp build/Basalt.icns "$app/Contents/Resources/Basalt.icns"
# Библиотека движка для игр Windows. Лицензии Wine и DXMT (LGPL) приходят вместе с ними при установке.
clang -arch x86_64 -mmacosx-version-min=14.0 -O2 -Wall -Werror -fvisibility=hidden -dynamiclib -lobjc \
  -o "$app/Contents/Resources/libmetalbridge.dylib" Engine/metalbridge.c Engine/fastx87.c Engine/lowgl.c
codesign --force --sign - "$app/Contents/Resources/libmetalbridge.dylib"
# Режим DirectX 12: ntdll из Wine 11.23 с правкой wine-d3dmetal.patch (LGPL 2.1). Файлов Apple в приложении нет, только текст
# её лицензии: с ним соглашаются до загрузки.
mkdir "$app/Contents/Resources/dx12"
cp Engine/dx12/ntdll.so Engine/dx12/ntdll.dll Engine/wine-d3dmetal.patch Engine/patch-ntdll.py Engine/dx12/License.rtf Engine/dx12/Acknowledgements.rtf "$app/Contents/Resources/dx12/"
codesign --force --sign - "$app/Contents/Resources/dx12/ntdll.so"
# Тексты лицензий должны идти вместе с программой.
mkdir "$app/Contents/Resources/Licenses"
cp LICENSE "$app/Contents/Resources/Licenses/Basalt-GPL-3.0.txt"
cp Engine/LICENSE "$app/Contents/Resources/Licenses/Engine-LGPL-2.1.txt"
cp Engine/NOTICE.md "$app/Contents/Resources/Licenses/Engine-NOTICE.md"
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
<key>CFBundleShortVersionString</key><string>0.1</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSApplicationCategoryType</key><string>public.app-category.games</string>
<key>LSMinimumSystemVersion</key><string>26.0</string>
</dict></plist>
PLIST
codesign --force --sign - "$app"
echo "Готово: $PWD/$app"
