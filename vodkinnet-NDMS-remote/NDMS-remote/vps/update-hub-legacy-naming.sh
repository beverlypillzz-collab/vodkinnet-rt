#!/bin/sh
# Обновление Hub на VPS, где всё ещё стоит СТАРОЕ именование (netcraze-remote):
#   /opt/netcraze-remote/netcraze-remote-hub.py, сервис netcraze-remote-hub,
#   env NETCRAZE_REMOTE_*, состояние в /var/lib/netcraze-remote.
#
# В репозитории после коммита 8b96f87 всё переименовано в NDMS-remote, поэтому
# кнопка "Обновить Hub" в старом Hub (качает по старому пути) отдаёт 404, а
# сырой NDMS-файл на старый VPS класть нельзя: он читает NDMS_REMOTE_* и
# /var/lib/NDMS-remote, т.е. не увидит ни env, ни базу.
#
# Скрипт скачивает актуальный hub из main, обратно переименовывает
# NDMS->netcraze, проверяет синтаксис, делает бэкап, ставит и перезапускает.
# Если сервис не поднялся — откат на бэкап.
#
# Запуск: из ОБЫЧНОГО SSH на VPS под root (не из веб-терминала Hub: рестарт
# Hub убивает этот терминал вместе со скриптом, и откат не сработает):
#   curl -fsSL "https://raw.githubusercontent.com/beverlypillzz-collab/vodkinnet-rt/main/vodkinnet-NDMS-remote/NDMS-remote/vps/update-hub-legacy-naming.sh?v=$(date +%s)" | sh
#
# Переменные для тестов: HUB_FILE, HUB_SERVICE, SRC_URL, NO_RESTART=1.

set -eu

HUB_FILE="${HUB_FILE:-/opt/netcraze-remote/netcraze-remote-hub.py}"
HUB_SERVICE="${HUB_SERVICE:-netcraze-remote-hub}"
SRC_URL="${SRC_URL:-https://raw.githubusercontent.com/beverlypillzz-collab/vodkinnet-rt/main/vodkinnet-NDMS-remote/NDMS-remote/vps/NDMS-remote-hub.py?v=$(date +%s)}"
NEW="$(mktemp /tmp/netcraze-remote-hub.XXXXXX)"
trap 'rm -f "$NEW"' EXIT

[ -f "$HUB_FILE" ] || { echo "нет $HUB_FILE: это VPS с новым именованием? Тогда используй обычное обновление NDMS-remote." >&2; exit 1; }

echo "[1/5] скачиваю и переименовываю NDMS -> netcraze"
curl -fsSL "$SRC_URL" | sed \
  -e 's/NDMS_REMOTE/NETCRAZE_REMOTE/g' \
  -e 's/NDMS_remote/netcraze_remote/g' \
  -e 's/NDMS-remote/netcraze-remote/g' > "$NEW"

echo "[2/5] проверяю файл"
python3 -c 'import ast,sys; ast.parse(open(sys.argv[1], encoding="utf-8").read())' "$NEW"
grep -q 'NETCRAZE_REMOTE_STATE_DIR' "$NEW" || { echo "в файле нет NETCRAZE_REMOTE_STATE_DIR — переименование не сработало, стоп" >&2; exit 1; }
if grep -q 'NDMS_REMOTE\|/var/lib/NDMS-remote' "$NEW"; then echo "в файле остались NDMS_REMOTE — стоп" >&2; exit 1; fi

BAK="$HUB_FILE.bak-$(date +%Y%m%d-%H%M%S)"
echo "[3/5] бэкап -> $BAK"
cp -a "$HUB_FILE" "$BAK"

echo "[4/5] ставлю (владелец и права сохраняются)"
cat "$NEW" > "$HUB_FILE"

if [ "${NO_RESTART:-0}" = "1" ]; then
  echo "NO_RESTART=1: перезапуск пропущен"
  exit 0
fi

echo "[5/5] перезапускаю $HUB_SERVICE"
systemctl restart "$HUB_SERVICE"
sleep 4
if systemctl is-active --quiet "$HUB_SERVICE"; then
  echo "ГОТОВО: $HUB_SERVICE работает. Бэкап: $BAK"
else
  echo "СЕРВИС НЕ ПОДНЯЛСЯ — откатываю на $BAK" >&2
  cat "$BAK" > "$HUB_FILE"
  systemctl restart "$HUB_SERVICE"
  sleep 2
  systemctl is-active "$HUB_SERVICE" >&2 || true
  journalctl -u "$HUB_SERVICE" -n 25 --no-pager >&2 || true
  exit 1
fi
