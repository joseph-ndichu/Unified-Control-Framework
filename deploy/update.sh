#!/usr/bin/env bash
# deploy/update.sh - put the latest UCF from GitHub live.
#
#   sudo bash /opt/ucf/deploy/update.sh
set -euo pipefail
APP=/opt/ucf
as_ucf() { sudo -u ucf -H bash -c "$1"; }

echo "==> Getting the latest code"
as_ucf "cd '$APP' && git pull --ff-only"
echo "==> Back end"
as_ucf "cd '$APP/backend' && .venv/bin/pip install -q -r requirements.txt && .venv/bin/python manage.py migrate --noinput && .venv/bin/python manage.py createcachetable && .venv/bin/python manage.py import_ucf && .venv/bin/python manage.py collectstatic --noinput -v 0"
echo "==> Website"
SITE_KEY=$(sed -n 's/^VITE_TURNSTILE_SITE_KEY=//p' "$APP/backend/.env")
[[ "$SITE_KEY" =~ ^[A-Za-z0-9_-]*$ ]] || { echo "VITE_TURNSTILE_SITE_KEY has unexpected characters." >&2; exit 1; }
as_ucf "cd '$APP/frontend' && npm ci --no-audit --no-fund && VITE_TURNSTILE_SITE_KEY='$SITE_KEY' npm run build"
echo "==> Restarting"
install -m 0644 "$APP/deploy/ucf.service" /etc/systemd/system/ucf.service
install -m 0644 "$APP/deploy/ucf.caddy" /etc/caddy/sites/ucf.caddy
systemctl daemon-reload
systemctl restart ucf
systemctl reload caddy
echo "Done. Open https://ucf.estenlab.com"
