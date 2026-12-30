#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
file=Version.xcconfig
line=$(<"$file")
line=${line%$'\r'}
# Windows stores each numeric component in 16 bits.
if [[ ! "$line" =~ ^MARKETING_VERSION\ =\ 0\.0\.([1-9][0-9]{0,4})$ ]] || (( BASH_REMATCH[1] > 65535 )); then
    echo 'Expected MARKETING_VERSION = 0.0.N with N in 1…65535.' >&2
    exit 1
fi
patch=${BASH_REMATCH[1]}
if [[ $# -eq 1 && "$1" == bump ]]; then
    (( patch < 65535 )) || { echo 'Windows version component exhausted.' >&2; exit 1; }
    patch=$((patch + 1))
    tmp=$(mktemp "$file.XXXXXX")
    trap 'rm -f "$tmp"' EXIT
    printf 'MARKETING_VERSION = 0.0.%s\n' "$patch" > "$tmp"
    chmod 644 "$tmp"
    mv "$tmp" "$file"
elif [[ $# -ne 0 ]]; then
    echo 'Usage: scripts/version.sh [bump]' >&2
    exit 2
fi
printf '0.0.%s\n' "$patch"
