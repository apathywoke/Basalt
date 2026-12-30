#!/bin/zsh
# Один раз создаёт ключ подписи обновлений. Закрытая часть остаётся в Связке ключей этого Mac, открытая попадает в проект.
set -euo pipefail
cd "${0:A:h}/.."
[[ -f scripts/update-key.pub ]] && { echo "Ключ уже есть. Новый сломал бы обновления у всех, кто поставил Basalt."; exit 1; }
tools=.build/artifacts/sparkle/Sparkle/bin
[[ -x "$tools/generate_keys" ]] || swift package resolve
"$tools/generate_keys" --account app.basalt.updates >/dev/null
"$tools/generate_keys" --account app.basalt.updates -p > scripts/update-key.pub
echo "Готово. Открытый ключ записан в scripts/update-key.pub."
echo "Сделай запасную копию закрытого ключа и убери её в менеджер паролей, без неё обновлять людей не получится:"
echo "  $tools/generate_keys --account app.basalt.updates -x basalt-update-key.txt"
