#!/bin/zsh
# Выпуск новой версии.
#   scripts/release.sh          собрать, подписать и обновить appcast.xml. Наружу ничего не уходит
#   scripts/release.sh publish  то же и, после вопроса, выложить релиз на GitHub
# До этого: поменять VERSION и написать новости в Notes/<версия>.txt.
set -euo pipefail
cd "${0:A:h}/.."
version="${BASALT_VERSION:-$(<VERSION)}"; notes="${BASALT_NOTES:-Notes/$version.txt}"; out="${BASALT_OUT:-build}"
appcast="${BASALT_APPCAST:-appcast.xml}"; place="${BASALT_DOWNLOADS:-https://github.com/apathywoke/Basalt/releases/download/v$version}"
app="${BASALT_APP:-build/Basalt.app}"; archive="$out/Basalt-$version.zip"; tools=.build/artifacts/sparkle/Sparkle/bin
# Обычно ключ лежит в Связке ключей. Файл нужен только пробе обновлений.
sign=("$tools/sign_update")
if [[ -n "${BASALT_KEY_FILE:-}" ]]; then sign+=(--ed-key-file "$BASALT_KEY_FILE"); else sign+=(--account app.basalt.updates); fi

[[ -f "$notes" ]] || { echo "Напиши новости в $notes"; exit 1; }
[[ -n "${BASALT_UPDATE_KEY:-}" || -f scripts/update-key.pub ]] || { echo "Нет ключа подписи. Создай его один раз: scripts/make-key.sh"; exit 1; }
# Измеритель для разработки людям не отдаём.
unset BASALT_PROFILE
scripts/build-app.sh
mkdir -p "$out"; rm -f "$archive"
ditto -c -k --sequesterRsrc --keepParent "$app" "$archive"
signature="$("${sign[@]}" -p "$archive")"
python3 -I scripts/appcast.py "$appcast" "$version" "$(plutil -extract CFBundleVersion raw "$app/Contents/Info.plist")" "$place/${archive:t}" "$archive" "$signature" "$notes"
"${sign[@]}" --disable-signing-warning "$appcast" >/dev/null
echo "Готово: $archive и $appcast"
[[ "${1:-}" = publish ]] || exit 0

[[ -z "$(git status --porcelain -- . ":!$appcast")" ]] || { echo "Сначала сохрани изменения в git: релиз должен совпадать с кодом."; exit 1; }
[[ "$(git branch --show-current)" = main ]] || { echo "Выпускаем только из main."; exit 1; }
read "answer?Выложить Basalt $version на GitHub для всех? Напиши «да»: "
[[ "$answer" = да ]] || { echo "Ничего не выложено."; exit 0; }
# Сначала сам архив, потом список: иначе Basalt увидел бы версию, которую ещё нельзя скачать.
git push origin main
english="$(awk '/^\[/{on=($0=="[en]"); next} on' "$notes")"
gh release create "v$version" "$archive" --title "Basalt $version" --notes "$english" --target main --prerelease
git add "$appcast"
git commit -m "Announce Basalt $version"
git push origin main
echo "Basalt $version выложен. Программы увидят его в течение суток."
