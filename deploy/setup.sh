#!/usr/bin/env bash
# deploy/setup.sh - put UCF live at ucf.estenlab.com, on the EstenLab server.
# Run once, on the server:
#
#   sudo bash setup.sh
#
# It installs Python, downloads UCF to /opt/ucf, makes its own database,
# builds the website, starts the back end, adds ucf.estenlab.com to Caddy,
# and asks you to make your admin account. Safe to run again.
set -euo pipefail

if [[ $EUID -ne 0 ]]; then
  echo "Please run with sudo." >&2
  exit 1
fi

DOMAIN=ucf.estenlab.com
REPO=https://github.com/joseph-ndichu/Unified-Control-Framework.git
APP=/opt/ucf
step() { printf '\n==> %s\n' "$1"; }
as_ucf() { sudo -u ucf -H bash -c "$1"; }

step "Installing Python"
export DEBIAN_FRONTEND=noninteractive
apt-get update -q
apt-get install -yq python3 python3-venv
command -v node >/dev/null || { echo "Node.js is missing (it comes with the EstenLab setup)." >&2; exit 1; }

step "Creating the 'ucf' user"
id ucf >/dev/null 2>&1 || useradd --system --home-dir /var/lib/ucf --create-home --shell /usr/sbin/nologin ucf

step "Downloading UCF"
if [[ ! -d "$APP/.git" ]]; then
  install -d -o ucf -g ucf -m 0755 "$APP"
  as_ucf "git clone '$REPO' '$APP'"
else
  as_ucf "cd '$APP' && git pull --ff-only"
fi

step "Installing the back end"
as_ucf "python3 -m venv '$APP/backend/.venv' && '$APP/backend/.venv/bin/pip' install -q -r '$APP/backend/requirements.txt'"

step "Creating the database"
ENV_FILE="$APP/backend/.env"
if [[ ! -f "$ENV_FILE" ]]; then
  DB_PASSWORD=$(openssl rand -hex 24)
  sudo -u postgres psql -q -v ON_ERROR_STOP=1 -v pw="$DB_PASSWORD" <<'SQL'
SELECT 'CREATE ROLE ucf LOGIN' WHERE NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'ucf') \gexec
SELECT format('ALTER ROLE ucf LOGIN PASSWORD %L', :'pw') \gexec
SELECT 'CREATE DATABASE ucf OWNER ucf' WHERE NOT EXISTS (SELECT 1 FROM pg_database WHERE datname = 'ucf') \gexec
-- Only the ucf account may connect to this database.
REVOKE CONNECT, TEMPORARY ON DATABASE ucf FROM PUBLIC;
SQL
  cat > "$ENV_FILE" <<ENV
UCF_DB_NAME=ucf
UCF_DB_USER=ucf
UCF_DB_PASSWORD=$DB_PASSWORD
UCF_DB_HOST=127.0.0.1
UCF_DB_PORT=5432
UCF_DEBUG=0
UCF_SECRET_KEY=$(openssl rand -hex 32)
UCF_ALLOWED_HOSTS=$DOMAIN,localhost,127.0.0.1
UCF_TRUSTED_ORIGINS=https://$DOMAIN
# Cloudflare Turnstile (bot check on sign-up). Fill both in, then run update.sh.
UCF_TURNSTILE_SECRET=
VITE_TURNSTILE_SITE_KEY=
ENV
fi
# The app may read its settings but not change them.
chown root:ucf "$ENV_FILE"
chmod 640 "$ENV_FILE"

step "Loading the data"
as_ucf "cd '$APP/backend' && .venv/bin/python manage.py migrate --noinput && .venv/bin/python manage.py createcachetable && .venv/bin/python manage.py import_ucf && .venv/bin/python manage.py collectstatic --noinput -v 0"

step "Building the website (a minute or two)"
SITE_KEY=$(sed -n 's/^VITE_TURNSTILE_SITE_KEY=//p' "$ENV_FILE")
[[ "$SITE_KEY" =~ ^[A-Za-z0-9_-]*$ ]] || { echo "VITE_TURNSTILE_SITE_KEY has unexpected characters." >&2; exit 1; }
as_ucf "cd '$APP/frontend' && npm ci --no-audit --no-fund && VITE_TURNSTILE_SITE_KEY='$SITE_KEY' npm run build"

step "Starting the back end"
install -m 0644 "$APP/deploy/ucf.service" /etc/systemd/system/ucf.service
systemctl daemon-reload
systemctl enable ucf
systemctl restart ucf

step "Adding $DOMAIN to Caddy"
install -d -m 0755 /etc/caddy/sites
install -m 0644 "$APP/deploy/ucf.caddy" /etc/caddy/sites/ucf.caddy
grep -q '^import /etc/caddy/sites/\*.caddy' /etc/caddy/Caddyfile || printf '\nimport /etc/caddy/sites/*.caddy\n' >> /etc/caddy/Caddyfile
sudo -u caddy caddy validate --config /etc/caddy/Caddyfile --adapter caddyfile
chown -R caddy:caddy /var/log/caddy
systemctl reload caddy

step "Scheduling a nightly database backup (02:45)"
install -d -m 0700 /var/backups/ucf
echo "45 2 * * * root sudo -u postgres pg_dump -Fc ucf > /var/backups/ucf/ucf-\$(date +\%F).dump && find /var/backups/ucf -name '*.dump' -mtime +14 -delete" > /etc/cron.d/ucf-backup
chmod 644 /etc/cron.d/ucf-backup

sleep 2
if curl -fsS -o /dev/null -H "Host: $DOMAIN" http://127.0.0.1:8100/api/auth/session/; then
  echo "Back end is running."
else
  echo "Back end did not answer. Check: journalctl -u ucf -n 50" >&2
fi

step "Create your admin account"
as_ucf "cd '$APP/backend' && .venv/bin/python manage.py createsuperuser" || echo "Skipped. Run setup.sh again or see DEPLOY.md to make it later."

step "Done"
echo "Last step: in Cloudflare > DNS, add an A record: name 'ucf', your server's IP, Proxied (orange cloud)."
echo "Then open https://$DOMAIN"
