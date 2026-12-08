#!/usr/bin/env bash
# Подпись манифеста выпуска.
#   UPDATE_SIGNING_KEY=<закрытый ключ Ed25519, PEM> tools/sign.sh <папка с update.json> <keys.txt>
# Пишет <папка>/update.json.sig: base64 подписи Ed25519 над байтами «dmnotes-update-v1\n» + update.json.
# Ключ живёт во временном файле только на время подписи. В журнал не попадает ничего, кроме открытого ключа.
set -euo pipefail
dir="$1"; keys="$2"
manifest="$dir/update.json"
fail() { echo "ОТКАЗ: $*" >&2; exit 1; }
[ -n "${UPDATE_SIGNING_KEY:-}" ] || fail "нет UPDATE_SIGNING_KEY"

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
( umask 077; printf '%s\n' "$UPDATE_SIGNING_KEY" > "$work/key.pem" )
unset UPDATE_SIGNING_KEY

openssl pkey -in "$work/key.pem" -pubout -out "$work/pub.pem" 2>/dev/null || fail "ключ подписи не читается"
openssl pkey -pubin -in "$work/pub.pem" -noout -text | grep -q 'ED25519' || fail "ключ подписи не Ed25519"
# Открытый ключ — последние 32 байта DER. Он должен быть среди ключей, вшитых в программу.
public="$(openssl pkey -pubin -in "$work/pub.pem" -outform DER | tail -c 32 | od -An -tx1 | tr -d ' \n')"
grep -v '^[[:space:]]*#' "$keys" | grep -qiE "^[[:space:]]*$public[[:space:]]*(#.*)?$" \
  || fail "открытого ключа $public нет в $keys: такую подпись программа не примет"

printf 'dmnotes-update-v1\n' > "$work/msg"
cat "$manifest" >> "$work/msg"
openssl pkeyutl -sign -inkey "$work/key.pem" -rawin -in "$work/msg" -out "$work/sig"
rm -f "$work/key.pem"
openssl pkeyutl -verify -pubin -inkey "$work/pub.pem" -rawin -in "$work/msg" -sigfile "$work/sig" >/dev/null \
  || fail "подпись не прошла проверку"
[ "$(stat -c %s "$work/sig")" = "64" ] || fail "подпись не 64 байта"
base64 -w 0 "$work/sig" > "$dir/update.json.sig"
echo >> "$dir/update.json.sig"
echo "Подписано ключом $public"
