#!/bin/zsh
# Сверяет готовые файлы Engine/dx12 с суммами из SHA256SUMS: scripts/check-binaries.sh [исходный ntdll.dll]
# С исходным файлом из сборки Wine ещё и повторяет правку patch-ntdll.py: результат должен совпасть байт в байт.
# Где взять исходный файл, написано в Engine/README.md, раздел «Готовые файлы».
set -euo pipefail
here="${0:A:h}/.."; folder="$here/Engine/dx12"
# x86_64-windows/ntdll.dll из wine-staging-11.23-macos-x64.tar.xz. Та же сумма стоит в DirectX12.swift.
factory=49c6021caaecb2312267a1f2264a4a2c24ff6bd3feb4352eadfdcb13dee6b1a7
sum() { shasum -a 256 "$1" | cut -d ' ' -f 1 }
fail() { echo "ОШИБКА $1"; exit 1 }

(( $# <= 1 )) || fail "нужен один исходный файл или ни одного"
[[ $# == 0 || -f "$1" ]] || fail "нет файла $1"
(cd "$folder" && shasum -a 256 --strict -c SHA256SUMS) || fail "файлы в Engine/dx12 не совпадают с SHA256SUMS"
# Новый готовый файл не должен появиться без суммы, а сумма не должна пропасть.
for file in "$folder"/*.(so|dll|dylib|exe); do
  grep -q "^[0-9a-f]\{64\}  ${file:t}\$" "$folder/SHA256SUMS" || fail "для ${file:t} нет суммы в SHA256SUMS"
done
echo "OK     готовые файлы совпадают с SHA256SUMS"

[[ $# == 1 ]] || exit 0
[[ "$(sum "$1")" == "$factory" ]] || fail "это не ntdll.dll из wine-staging-11.23-macos-x64.tar.xz"
made="$(mktemp -t basalt-ntdll)"
trap 'rm -f "$made"' EXIT
python3 -I "$here/Engine/patch-ntdll.py" "$1" "$made"
cmp "$made" "$folder/ntdll.dll" || fail "patch-ntdll.py дал другой файл"
echo "OK     ntdll.dll повторён из исходного байт в байт"
