# ADR 0001: локальный запуск сайта через Docker Compose и nginx

Статус: принято.

## Контекст

Этап 1: пустые бэкенд и фронтенд должны подниматься локально одной командой
с чистой машины. Репозитории `infra`, `backend` и `frontend` — соседние папки.
Нужны Postgres, Redis и RabbitMQ (последний понадобится на этапе 3+), сайт на
`http://localhost:8080`. Деплой, HTTPS и мониторинг в этап 1 не входят.

## Решение

- Один `docker-compose.yml` с сервисами `postgres`, `redis`, `rabbitmq`, `backend`,
  `frontend`, `nginx`. Образы backend и frontend собираются из `../backend` и
  `../frontend`.
- Наружу опубликован только nginx на `${HTTP_PORT:-8080}`. Postgres, Redis,
  RabbitMQ и backend доступны только внутри сети Compose: так меньше конфликтов
  портов на машине разработчика и нет случайно открытых сервисов.
- nginx проксирует `/` на `frontend:80`, `/api/` на `backend:8000` со снятием
  префикса `/api/` и `/health` на `backend:8000/health`.
- Backend получает `ROOT_PATH=/api` (настройка backend, передаётся в
  `FastAPI(root_path=...)`): FastAPI штатно генерирует ссылки документации с
  префиксом `/api` (`/api/docs`, `/api/redoc`, `/api/openapi.json`), а nginx
  снимает префикс при проксировании. Без `root_path` Swagger UI запрашивал бы
  `/openapi.json` мимо backend.
- У postgres, redis, rabbitmq, backend и nginx есть healthcheck; `make up` запускает
  `docker compose up -d --build --wait`, поэтому команда возвращается, когда эти
  сервисы здоровы и вся цепочка через nginx отвечает. У frontend своего healthcheck
  нет: его проверяет nginx через `/` и `/health`. Healthcheck backend использует
  `python` и `urllib` — они гарантированно есть в образе `python:3.12-slim`.
- `make up` создаёт `.env` из `.env.example`, если его нет. Значения в
  `.env.example` — локальные, не секреты; `.env` в `.gitignore`.
- Переменные с значениями по умолчанию заданы в Compose через `${VAR:-default}`,
  поэтому `docker compose config` работает и без `.env`.
- CI проверяет `docker compose config` и `nginx -t` в контейнере
  `nginx:1.27-alpine`. Для `nginx -t` в CI добавлены `--add-host backend/frontend`,
  потому что nginx разрешает имена upstream при разборе конфигурации.

## Последствия

- Одна команда `make up` поднимает весь сайт; `make down`, `make logs`, `make check`
  закрывают повседневные операции.
- Сервисы данных не доступны с хоста. Для отладки используется
  `docker compose exec postgres psql ...` или проброс портов в локальном override.
- Внутренние адреса (`postgres:5432`, `redis:6379`, `backend:8000`) — контракт
  Compose; при переезде на сервер на этапе 2 его нужно будет учесть.
- `/api/` снимает префикс: маршруты backend не должны начинаться с `/api`.
