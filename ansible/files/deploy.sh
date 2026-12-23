#!/bin/bash
set -euo pipefail

APP_DIR="${APP_DIR:-/opt/personal-site}"
COMPOSE_FILE="$APP_DIR/docker-compose.prod.yml"
ENV_FILE="$APP_DIR/.env"
REGISTRY="ghcr.io/dmitriev-codes"

usage() {
  echo "usage: $0 <backend|frontend|infra> [tag]" >&2
  exit 2
}

[ "$#" -ge 1 ] && [ "$#" -le 2 ] || usage
service="$1"
tag="${2:-latest}"

cd "$APP_DIR"
[ -f "$COMPOSE_FILE" ] || { echo "missing $COMPOSE_FILE" >&2; exit 1; }
[ -f "$ENV_FILE" ] || { echo "missing $ENV_FILE" >&2; exit 1; }

# Serialize all deploys on this host (backend, frontend and infra may run concurrently
# from different GitHub workflows and must not lose updates to .env).
exec 9>"$APP_DIR/.deploy.lock"
if ! flock -w 300 9; then
  echo "another deploy is already running" >&2
  exit 1
fi

compose() {
  docker compose --env-file "$ENV_FILE" -f "$COMPOSE_FILE" "$@"
}

# Apply Alembic migrations and load the initial data if the database has none
# (with the backend tag from .env unless one is given) before backend and admin
# start; on failure the running containers stay as is.
migrate() {
  if [ "$#" -eq 1 ]; then
    export BACKEND_TAG="$1"
  fi
  compose run --rm --no-deps -T migrate </dev/null
  compose run --rm --no-deps -T backend python -m app.seed </dev/null
  unset BACKEND_TAG
}

set_env_var() {
  local key="$1" value="$2" tmp
  tmp="$(mktemp "${ENV_FILE}.XXXXXX")"
  if ! awk -v k="$key" -v v="$value" '
    BEGIN { found = 0 }
    index($0, k "=") == 1 {
      if (!found) { print k "=" v; found = 1 }
      next
    }
    { print }
    END { if (!found) print k "=" v }
  ' "$ENV_FILE" > "$tmp"; then
    rm -f "$tmp"
    return 1
  fi
  chmod 600 "$tmp"
  mv "$tmp" "$ENV_FILE"
}

case "$service" in
  backend|frontend)
    if ! [[ "$tag" =~ ^[A-Za-z0-9._-]+$ ]]; then
      echo "invalid tag: $tag" >&2
      exit 2
    fi
    if [ "$service" = "backend" ]; then
      env_key="BACKEND_TAG"
    else
      env_key="FRONTEND_TAG"
    fi
    echo "deploying $service tag $tag"
    docker pull "$REGISTRY/$service:$tag"
    if [ "$service" = "backend" ]; then
      migrate "$tag"
      set_env_var "$env_key" "$tag"
      compose up -d --no-deps --wait --wait-timeout 180 backend admin
    else
      set_env_var "$env_key" "$tag"
      compose up -d --no-deps --wait --wait-timeout 180 "$service"
    fi
    ;;
  infra)
    echo "deploying infra configuration"
    compose config -q
    compose up -d --remove-orphans --wait --wait-timeout 180 postgres redis rabbitmq
    migrate
    compose up -d --no-deps --wait --wait-timeout 180 backend admin
    compose build nginx
    compose up -d --no-deps --wait --wait-timeout 180 nginx
    ;;
  *)
    usage
    ;;
esac
