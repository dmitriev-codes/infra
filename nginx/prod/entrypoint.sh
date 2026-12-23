#!/bin/sh
set -eu

DOMAIN="${SITE_DOMAIN:?SITE_DOMAIN is required}"
SSL_DIR=/etc/nginx/ssl/site
WEBROOT=/var/www/certbot
LIVE_DIR="/etc/letsencrypt/live/$DOMAIN"

mkdir -p "$SSL_DIR" "$WEBROOT" /etc/nginx/conf.d /etc/letsencrypt

if [ -f "$LIVE_DIR/fullchain.pem" ] && [ -f "$LIVE_DIR/privkey.pem" ]; then
    ln -sf "$LIVE_DIR/fullchain.pem" "$SSL_DIR/fullchain.pem"
    ln -sf "$LIVE_DIR/privkey.pem" "$SSL_DIR/privkey.pem"
elif [ ! -s "$SSL_DIR/fullchain.pem" ] || [ ! -s "$SSL_DIR/privkey.pem" ]; then
    openssl req -x509 -nodes -newkey rsa:2048 -days 1 \
        -subj "/CN=$DOMAIN" \
        -keyout "$SSL_DIR/privkey.pem" \
        -out "$SSL_DIR/fullchain.pem" >/dev/null 2>&1
fi

envsubst '${SITE_DOMAIN}' < /etc/nginx/templates/default.conf.template > /etc/nginx/conf.d/default.conf
nginx -t

request_certificate() {
    if [ -n "${LETSENCRYPT_EMAIL:-}" ]; then
        certbot certonly --webroot --webroot-path "$WEBROOT" \
            --cert-name "$DOMAIN" --domain "$DOMAIN" \
            --non-interactive --agree-tos --keep-until-expiring \
            --email "$LETSENCRYPT_EMAIL"
    else
        certbot certonly --webroot --webroot-path "$WEBROOT" \
            --cert-name "$DOMAIN" --domain "$DOMAIN" \
            --non-interactive --agree-tos --keep-until-expiring \
            --register-unsafely-without-email
    fi
}

(
    while [ ! -f "$LIVE_DIR/fullchain.pem" ]; do
        if request_certificate; then
            ln -sf "$LIVE_DIR/fullchain.pem" "$SSL_DIR/fullchain.pem"
            ln -sf "$LIVE_DIR/privkey.pem" "$SSL_DIR/privkey.pem"
            nginx -s reload || true
            break
        fi
        sleep 60
    done
    while true; do
        sleep 43200
        certbot renew --quiet --webroot --webroot-path "$WEBROOT" \
            --deploy-hook "nginx -s reload" || true
    done
) &

exec nginx -g 'daemon off;'
