#!/bin/sh
# Установка / обновление AWG Panel на OpenBSD (управляющая машина зоны).
#   doas ./install-openbsd.sh 'ПАРОЛЬ_ПАНЕЛИ'   — первая установка (задаёт пароль)
#   doas ./install-openbsd.sh --update          — обновить код, пароль и ключи не трогать
# Запускать от root (doas / su). Без systemd: служба — /etc/rc.d/awg_panel.
set -eu
HERE="$(cd "$(dirname "$0")" && pwd)"
DEST="${DEST:-/opt/awg-panel}"
DATA="${DATA:-/var/lib/awg-panel}"
ENVFILE="${ENVFILE:-/etc/awg-panel.env}"
SVC_USER=_awgpanel
[ "$(id -u)" = 0 ] || { echo "запусти от root: doas $0 ..."; exit 1; }

UPDATE=0; PW=""
if [ "${1:-}" = "--update" ]; then UPDATE=1; else PW="${1:-${AWG_PW:-}}"; fi
if [ "$UPDATE" = 0 ] && [ -z "$PW" ]; then
  echo "нужен пароль панели:  doas $0 'ПАРОЛЬ'   (или  doas $0 --update)"; exit 1
fi

if [ -z "${DRY:-}" ]; then
  pkg_add -I py3-flask py3-qrcode
  grep -q "^$SVC_USER:" /etc/passwd || useradd -d "$DATA" -s /sbin/nologin "$SVC_USER"
fi
PY="$(command -v python3 || true)"
[ -n "$PY" ] || { echo "python3 не найден (pkg_add python%3)"; exit 1; }

mkdir -p "$DEST/panel" "$DEST/router" "$DATA"
cp -R "$HERE/panel/." "$DEST/panel/"
cp "$HERE/router/awg-newpeer" "$DEST/router/awg-newpeer"

if [ "$UPDATE" = 0 ]; then
  HASH=$("$PY" -c 'import sys; from werkzeug.security import generate_password_hash as g; print(g(sys.argv[1]))' "$PW")
  ( umask 077
    printf "AWG_PANEL_PASSWORD_HASH='%s'\nAWG_PANEL_DATA='%s'\nAWG_PANEL_BIND='127.0.0.1:8080'\n" "$HASH" "$DATA" > "$ENVFILE" )
fi
[ -f "$DATA/id_ed25519" ] || ssh-keygen -q -t ed25519 -N '' -C awg-panel -f "$DATA/id_ed25519"

# запуск: читаем окружение и заменяем себя Python-ом (чтобы rcctl видел процесс)
cat > "$DEST/run.sh" <<RUN
#!/bin/sh
set -a
. $ENVFILE
set +a
exec $PY $DEST/panel/app.py
RUN
chmod 755 "$DEST/run.sh"

if [ -z "${DRY:-}" ]; then
  chown -R "$SVC_USER:$SVC_USER" "$DATA"; chmod 700 "$DATA"
  chown "root:$SVC_USER" "$ENVFILE"; chmod 640 "$ENVFILE"
  cat > /etc/rc.d/awg_panel <<RC
#!/bin/ksh
daemon="$DEST/run.sh"
daemon_user="$SVC_USER"
pexp="$PY $DEST/panel/app.py"
rc_bg=YES

. /etc/rc.d/rc.subr

rc_cmd \$1
RC
  chmod 555 /etc/rc.d/awg_panel
  rcctl enable awg_panel
  rcctl restart awg_panel || rcctl start awg_panel
  sleep 2
  rcctl check awg_panel || true
fi

echo
echo "=== Готово. Панель: http://127.0.0.1:8080 (открывать на этой машине) ==="
echo "=== Публичный SSH-ключ панели (в LuCI роутера: System → Administration → SSH-Keys): ==="
cat "$DATA/id_ed25519.pub"
