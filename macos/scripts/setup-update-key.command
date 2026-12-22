#!/bin/bash
# One-time publisher setup only. No package creation, downloads or installs.
set -euo pipefail
umask 077
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
cd "$(dirname "$0")/.."
mkdir -p .build
signer=.build/owa-finder-sign
source_file=scripts/finder-sign.swift
if [[ "${1:-}" != "" && "${1:-}" != --self-test ]]; then exit 2; fi
echo 'OWA Widget · проверяю локальную утилиту подписи…'
if [[ ! -x "$signer" || "$source_file" -nt "$signer" ]]; then
    swiftc -swift-version 6 -module-cache-path "$PWD/.build/owa-key-modules" "$source_file" -o "$signer"
fi
"$signer" self-test
if [[ "${1:-}" == --self-test ]]; then exit 0; fi
echo 'Использую одну запись OWA Widget в Связке ключей. Пароль в Терминал вводить не нужно.'
pin=$("$signer" init)
[[ "$pin" =~ ^[A-Za-z0-9+/]{43}=$ && "$pin" == "$("$signer" public)" ]]
printf '%s\n' "$pin" >.build/owa-release-public-key.txt
echo 'Готово. Ключ подписи OWA Widget проверен. Закрытый ключ хранится только в Связке ключей.'
echo 'Приложения и выпуски на GitHub не изменялись.'
