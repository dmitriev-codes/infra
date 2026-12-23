COMPOSE := docker compose

.PHONY: up down logs ps config check check-prod

up:
	@test -f .env || cp .env.example .env
	$(COMPOSE) up -d --build --wait

down:
	$(COMPOSE) down

logs:
	$(COMPOSE) logs -f --tail=100

ps:
	$(COMPOSE) ps

config:
	$(COMPOSE) config -q

check: config
	docker run --rm \
		--add-host backend:127.0.0.1 \
		--add-host frontend:127.0.0.1 \
		-v "$(CURDIR)/nginx/default.conf:/etc/nginx/conf.d/default.conf:ro" \
		nginx:1.27-alpine nginx -t

check-prod:
	sh scripts/check-prod-config.sh
