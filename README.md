# infra

Инфраструктура сайта-визитки: локальный запуск всего сайта одной командой.
Деплой, HTTPS, мониторинг и бэкапы появятся на следующих этапах.

## Раскладка

Репозитории `infra`, `backend` и `frontend` клонируются рядом, в соседние папки:

```
personal-site/
  infra/
  backend/
  frontend/
```

Docker Compose из `infra` собирает образы из `../backend` и `../frontend`.

## Что поднимается

| Сервис | Назначение | Доступ с хоста |
| --- | --- | --- |
| `postgres` | PostgreSQL 16 | нет, только сеть Compose |
| `redis` | Redis 7 | нет, только сеть Compose |
| `rabbitmq` | RabbitMQ 3 с management-плагином (понадобится на этапе 3+) | нет, только сеть Compose |
| `backend` | FastAPI на порту 8000 | нет, только через nginx |
| `frontend` | nginx со статикой на порту 80 | нет, только через nginx |
| `nginx` | входная точка сайта | `http://localhost:8080` |

Маршруты nginx:

- `/` -> `frontend`;
- `/api/` -> `backend` (префикс `/api/` снимается). Backend получает `ROOT_PATH=/api`,
  поэтому его `/api/docs`, `/api/redoc` и `/api/openapi.json` штатно генерируются FastAPI;
- `/health` -> `backend`.

Домен нигде не зашит: локальный адрес задаётся переменной `SITE_URL`, порт входа — `HTTP_PORT`.

## Запуск одной командой

Нужны Docker с Compose v2 и `make`.

```
make up
```

Команда создаёт `.env` из `.env.example` (если файла ещё нет), собирает образы и ждёт
готовности сервисов с healthcheck (postgres, redis, rabbitmq, backend, nginx).
Frontend своего healthcheck не имеет: его доступность проверяет healthcheck nginx
через `/` и `/health`. Первая сборка занимает пару минут.

Другие команды:

```
make logs    # логи всех сервисов
make down    # остановить и удалить контейнеры (данные Postgres остаются в volume)
make ps      # статус сервисов
make check   # проверить конфиги так же, как в CI
```

## Как проверить

```
curl http://localhost:8080/health
# {"status":"ok","services":{"postgres":"ok","redis":"ok"}}

curl -I http://localhost:8080/
# 200 OK, заглушка фронтенда
```

## Настройки

Локальные значения лежат в `.env.example`, это не секреты. При необходимости скопируйте
их в `.env` и поменяйте; `.env` в `.gitignore`.

| Переменная | По умолчанию | Зачем |
| --- | --- | --- |
| `POSTGRES_USER` | `site` | пользователь Postgres |
| `POSTGRES_PASSWORD` | `site_local` | пароль Postgres для локалки |
| `POSTGRES_DB` | `site` | база Postgres |
| `RABBITMQ_DEFAULT_USER` | `site` | пользователь RabbitMQ |
| `RABBITMQ_DEFAULT_PASS` | `site_local` | пароль RabbitMQ для локалки |
| `SITE_URL` | `http://localhost:8080` | адрес сайта для backend |
| `HTTP_PORT` | `8080` | порт nginx на хосте |

Backend получает из Compose `DATABASE_URL`, `REDIS_URL`, `SITE_URL` и `ROOT_PATH=/api`; вручную их задавать не нужно.

## CI

`.github/workflows/ci.yml` проверяет `docker compose config` и `nginx -t` в контейнере.
Те же проверки локально: `make check`.

## Решения

Заметки об устройстве и компромиссах лежат в `docs/adr`.
