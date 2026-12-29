#!/bin/zsh
# Запускает Windows-версию Steam на движке Basalt.
# -cef-use-vulkan: браузер Steam рисует через Vulkan, только так Wine передаёт его картинку в окно.
# -no-cef-sandbox: изоляция браузера Chromium под Wine не работает.
exec "${0:A:h}/run.sh" 'C:\Program Files (x86)\Steam\steam.exe' -no-cef-sandbox -cef-use-vulkan "$@"
