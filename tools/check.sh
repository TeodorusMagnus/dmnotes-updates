#!/usr/bin/env bash
# Проверка черновика выпуска перед подписью.
#   tools/check.sh <папка с update.json и DMNotes.exe.enc> <тег vX.Y.Z> [версия последнего выпуска]
# Печатает сводку для того, кто одобряет подпись. Ничего не подписывает и не меняет.
# Список ключей витрины берётся из keys.txt рядом (или из переменной KEYS_FILE).
set -euo pipefail
dir="$1"; tag="$2"; latest="${3:-}"
keys="${KEYS_FILE:-$(dirname "$0")/../keys.txt}"
manifest="$dir/update.json"; file="$dir/DMNotes.exe.enc"
fail() { echo "ОТКАЗ: $*" >&2; exit 1; }

[ -f "$manifest" ] || fail "в черновике нет update.json"
[ -f "$file" ] || fail "в черновике нет DMNotes.exe.enc"
[ "$(stat -c %s "$manifest")" -le 65536 ] || fail "update.json больше 64 КБ"
jq -e . "$manifest" >/dev/null 2>&1 || fail "update.json — не JSON"

field() { jq -r "$1" "$manifest"; }
version_re='^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$'
version="$(field .version)"
[[ "$version" =~ $version_re ]] || fail "версия '$version' не вида X.Y.Z"
[ "$tag" = "v$version" ] || fail "тег $tag не совпадает с версией манифеста $version"
[ "$(field .v)" = "1" ] || fail "формат манифеста не 1"
[ "$(field .app)" = "dmnotes" ] || fail "манифест не для dmnotes"
[ "$(field .platform)" = "windows-x86_64" ] || fail "платформа не windows-x86_64"
[ "$(field .file.name)" = "DMNotes.exe.enc" ] || fail "имя файла в манифесте не DMNotes.exe.enc"
[ "$(jq -r '.notes | type' "$manifest")" = "string" ] || fail "notes — не строка"
[ "$(jq -r '.notes | length' "$manifest")" -le 4000 ] || fail "notes длиннее 4000 знаков"

# Из чего собран выпуск (так заявляет сборка). Ключи подписи, вшитые в новую программу, должны совпадать
# с keys.txt витрины: смена ключей идёт только через правку keys.txt, то есть через PR с одобрением владельца.
commit="$(field '.build.commit // ""')"
[[ "$commit" =~ ^[0-9a-f]{40}$ ]] || fail "в манифесте нет коммита сборки (build.commit)"
[ "$(jq -r '.build.keys | type' "$manifest")" = "array" ] || fail "в манифесте нет списка ключей сборки (build.keys)"
built_keys="$(jq -r '.build.keys[]' "$manifest" | tr 'A-F' 'a-f' | sort -u)"
shop_keys="$(sed 's/#.*//' "$keys" | tr -d ' \t\r' | grep -v '^$' | tr 'A-F' 'a-f' | sort -u)"
[ -n "$built_keys" ] || fail "в сборке нет ключей подписи"
if [ "$built_keys" != "$shop_keys" ]; then
  echo "Ключи подписи в сборке не совпадают с keys.txt витрины:" >&2
  diff <(echo "$shop_keys") <(echo "$built_keys") | sed -n 's/^< /  нет в сборке:  /p; s/^> /  нет на витрине: /p' >&2
  fail "смена ключей подписи возможна только вместе с правкой keys.txt витрины"
fi

size="$(stat -c %s "$file")"
sum="$(sha256sum "$file" | cut -d' ' -f1)"
[ "$(field .file.size)" = "$size" ] || fail "размер файла $size не совпадает с манифестом $(field .file.size)"
[ "$(field .file.sha256)" = "$sum" ] || fail "SHA-256 файла не совпадает с манифестом"
[ "$(head -c 8 "$file")" = "DMNUPD1" ] || fail "DMNotes.exe.enc не похож на зашифрованный файл программы"

# Только вперёд: программа всё равно не поставит версию не выше своей, но и на витрине ей не место.
if [ -n "$latest" ]; then
  [[ "$latest" =~ $version_re ]] || fail "последний выпуск '$latest' не вида X.Y.Z"
  newest="$(printf '%s\n%s\n' "$latest" "$version" | sort -t. -k1,1n -k2,2n -k3,3n | tail -n 1)"
  { [ "$newest" = "$version" ] && [ "$version" != "$latest" ]; } || fail "версия $version не выше последней $latest"
fi

echo "Версия: $version (последняя на витрине: ${latest:-нет})"
echo "Собрано из коммита dm-notes-app: $commit"
echo "Ключи подписи в сборке: $(echo "$built_keys" | wc -l), совпадают с keys.txt витрины"
# Встроенный каталог рас (с 0.6.1): необязателен, но если заявлен - в правильном виде.
races_commit="$(field '.build.races.commit // ""')"
races_sha="$(field '.build.races.sha256 // ""')"
if [ -n "$races_commit$races_sha" ]; then
  [[ "$races_commit" =~ ^[0-9a-f]{40}$ && "$races_sha" =~ ^[0-9a-f]{64}$ ]] || fail "build.races: нужны коммит (40 знаков) и SHA-256 (64 знака)"
  echo "Каталог рас: etherion-vault $races_commit, SHA-256 races.json $races_sha"
else
  echo "Каталог рас: не встроен"
fi
echo "Файл: DMNotes.exe.enc, $size байт"
echo "SHA-256 файла: $sum"
echo "SHA-256 манифеста: $(sha256sum "$manifest" | cut -d' ' -f1)"
echo "Что нового:"
field .notes | sed 's/^/    /'
