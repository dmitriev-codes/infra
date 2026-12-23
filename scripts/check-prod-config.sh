#!/bin/sh
set -eu

cd "$(dirname "$0")/.."

SITE_DOMAIN="${SITE_DOMAIN:-example.com}"
POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-example_local_password}"
RABBITMQ_DEFAULT_PASS="${RABBITMQ_DEFAULT_PASS:-example_local_password}"
S3_ACCESS_KEY_ID="${S3_ACCESS_KEY_ID:-example_key}"
S3_SECRET_ACCESS_KEY="${S3_SECRET_ACCESS_KEY:-example_local_password}"
export SITE_DOMAIN POSTGRES_PASSWORD RABBITMQ_DEFAULT_PASS S3_ACCESS_KEY_ID S3_SECRET_ACCESS_KEY

docker compose --env-file /dev/null -f docker-compose.prod.yml config -q

# Наружу публикуется только nginx; остальные порты (админка) только на 127.0.0.1.
docker compose --env-file /dev/null -f docker-compose.prod.yml config --format json | python3 -c '
import json, sys

services = json.load(sys.stdin)["services"]
errors = []
for name, service in services.items():
    for port in service.get("ports", []):
        host_ip = port.get("host_ip") or "all interfaces"
        if name != "nginx" and host_ip != "127.0.0.1":
            errors.append("%s: port %s published on %s" % (name, port.get("published"), host_ip))
admin_ports = services.get("admin", {}).get("ports", [])
if not admin_ports:
    errors.append("admin: no port published on 127.0.0.1")
for error in errors:
    print(f"error: {error}", file=sys.stderr)
sys.exit(1 if errors else 0)
'

# nginx не должен проксировать админку ни в dev, ни в prod.
if grep -rniE "admin|:8001" nginx/; then
  echo "error: nginx config references admin" >&2
  exit 1
fi

docker build -q -t personal-site-nginx-prod nginx/prod >/dev/null
docker run --rm --entrypoint sh -e SITE_DOMAIN="$SITE_DOMAIN" personal-site-nginx-prod -c '
  set -eu
  mkdir -p /etc/nginx/ssl/site /etc/nginx/conf.d
  openssl req -x509 -nodes -newkey rsa:2048 -days 1 -subj "/CN=$SITE_DOMAIN" \
    -keyout /etc/nginx/ssl/site/privkey.pem \
    -out /etc/nginx/ssl/site/fullchain.pem >/dev/null 2>&1
  envsubst "\$SITE_DOMAIN" < /etc/nginx/templates/default.conf.template > /etc/nginx/conf.d/default.conf
  nginx -t
'
