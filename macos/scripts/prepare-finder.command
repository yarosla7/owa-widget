#!/bin/bash
# Single-use local bootstrap. No GitHub writes and no replacement of the user's application.
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
signer=.build/owa-finder-sign
arm=.build/qa/release-arm64/release
intel=.build/qa/release-x86_64/release
version=$(tr -d '[:space:]' < VERSION)
out="Build/Finder-$version"
if [[ ! -x "$signer" || ! -x "$arm/OWAWidget" || ! -x "$intel/OWAWidget" || -e "$out" ]]; then
    echo "Проверьте наличие локальной сборки и отсутствие предыдущего результата в $out."
    exit 1
fi
pin=$("$signer" public)
[[ "$pin" == "$(cat .build/owa-release-public-key.txt)" ]] || exit 1
mkdir -p Build
scripts/package-finder.sh "$pin" "$(git rev-list --count HEAD)" "$arm" "$intel" "$out"
"$signer" sign "$pin" "$version" "$out/OWAWidget-v$version-macos.zip"
echo "Готово. Закройте виджет и замените OWAWidget.app в «Программах» через Finder. Если macOS блокирует запуск, не отключайте защиту."
if [[ "${1:-}" != --no-reveal ]]; then
    open -R "$out/OWAWidget.app"
fi
