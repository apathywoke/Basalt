#!/bin/zsh
# Запускает программу Windows на движке Basalt: Engine/run.sh <программа> [аргументы]
base="$HOME/Library/Application Support/Basalt"
export WINEPREFIX="${WINEPREFIX:-$base/Bottles/Steam}" WINEMSYNC=1 WINEDEBUG="${WINEDEBUG:--all}"
export WINEDLLOVERRIDES="winemenubuilder.exe,winedbg.exe=d;$WINEDLLOVERRIDES"
export DXMT_SHADER_CACHE_PATH="$base/Cache/dxmt" DXMT_LOG_PATH="$base/Logs"
export BASALT_GAMES="${BASALT_GAMES:-$base/games.txt}"
mkdir -p "$DXMT_SHADER_CACHE_PATH" "$DXMT_LOG_PATH"
export DYLD_INSERT_LIBRARIES="${BASALT_BRIDGE:-$base/Engine/libmetalbridge.dylib}"
exec "$base/Engine/wine/bin/wine" "$@"
