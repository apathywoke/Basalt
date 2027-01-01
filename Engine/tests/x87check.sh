#!/bin/zsh
# x87check.sh [зерно] [программ] [-march=...]: собирает и запускает проверку ускорителя x87
here="${0:A:h}"; base="$HOME/Library/Application Support/Basalt"; tmp=$(mktemp -d); seed=${1:-1}; march=${3:--march=i586}
python3 "$here/x87fuzz.py" $seed ${2:-400} $march > $tmp/fuzz.h
python3 "$here/winlink.py" "$here/x87check.c" $tmp/x87check.exe --32 -mno-sse -mno-sse2 $march -iquote "$here" "-DFUZZ=\"$tmp/fuzz.h\"" ${SINGLE:+-DSINGLE} || exit 2
WINEPREFIX="${WINEPREFIX:-$base/Bottles/Test}" BASALT_X87=${BASALT_X87:-1} BASALT_X87_LOG=${LOG:-1} perl -e 'alarm 40; exec @ARGV' "$here/../run.sh" $tmp/x87check.exe 2>&1 | grep -aE "fastx87|WRONG|compared|physics|fault|crash"
code=$pipestatus[1]; [ -n "$KEEP" ] && echo $tmp || rm -rf $tmp; exit $code
