#!/bin/sh
set -eu

cd "$(dirname "$0")/.."

SITE_DOMAIN="${SITE_DOMAIN:-example.com}"
POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-example_local_password}"
RABBITMQ_DEFAULT_PASS="${RABBITMQ_DEFAULT_PASS:-example_local_password}"
export SITE_DOMAIN POSTGRES_PASSWORD RABBITMQ_DEFAULT_PASS

docker compose --env-file /dev/null -f docker-compose.prod.yml config -q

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
