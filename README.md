# infra

Инфраструктура сайта Данила Дмитриева: локальный запуск всего сайта одной командой и прод-сервер
с выкладкой из `main` (этап 2), миграции базы и закрытая админка (этап 3), воркер сборки PDF,
хранилище файлов и резюме по `curl` (этап 5). Мониторинг, алерты и бэкапы появятся на следующих
этапах.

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
| `rabbitmq` | RabbitMQ 3, брокер очереди Celery | нет, только сеть Compose |
| `storage` | SeaweedFS 4.59, S3-совместимое хранилище готовых PDF (порт S3 8333) | нет, только сеть Compose |
| `storage-init` | одноразово создаёт бакет `cv-pdf`, если его нет | нет |
| `migrate` | одноразовый `alembic upgrade head` перед стартом `backend` и `admin` | нет |
| `backend` | FastAPI на порту 8000 | нет, только через nginx |
| `worker` | воркер Celery (`app.worker`) из образа backend: собирает PDF | нет |
| `admin` | админка SQLAdmin (`app.admin.main:app`) из образа backend | `http://127.0.0.1:8001/admin`, только localhost |
| `frontend` | nginx со статикой на порту 80 | нет, только через nginx |
| `nginx` | входная точка сайта | `http://localhost:8080` |

Маршруты nginx:

- `/` -> `frontend`;
- `/api/` -> `backend` (префикс `/api/` снимается). Backend получает `ROOT_PATH=/api`,
  поэтому его `/api/docs`, `/api/redoc` и `/api/openapi.json` штатно генерируются FastAPI;
- `/health` -> `backend`;
- `/cv`: консольные клиенты (`User-Agent` начинается с `curl/`, `Wget/`, `HTTPie/`, `xh/`)
  и запросы с `Accept: text/plain` -> `backend` `/cv.txt` (резюме текстом в виде чека,
  `?lang` и `Accept-Language` передаются как есть); браузер -> экран `frontend`. В ответе
  `Vary: User-Agent, Accept`. Старый `/resume` консольным клиентам отвечает так же, браузер
  получает `301` на `/cv` с тем же query.

Хранилище наружу не открыто: готовый PDF отдаёт backend по `/api/cv/files/...`.

Домен нигде не зашит: локальный адрес задаётся переменной `SITE_URL`, порт входа — `HTTP_PORT`.

## Запуск одной командой

Нужны Docker с Compose v2 и `make`.

```
make up
```

Команда создаёт `.env` из `.env.example` (если файла ещё нет), собирает образы, применяет
миграции (сервис `migrate`), создаёт бакет (сервис `storage-init`), ждёт готовности сервисов с
healthcheck (postgres, redis, rabbitmq, storage, backend, worker, admin, nginx) и загружает начальные данные (`make seed`, повторный запуск не создаёт
дублей и не затирает правки из админки).
Frontend своего healthcheck не имеет: его доступность проверяет healthcheck nginx
через `/` и `/health`. Первая сборка занимает пару минут.

Другие команды:

```
make seed    # загрузить начальные данные
make migrate # применить миграции вручную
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
# 200 OK, фронтенд

curl http://localhost:8080/cv
# резюме текстом; в браузере тот же адрес открывает экран «Резюме»
curl 'http://localhost:8080/cv?lang=en'
```

Админка: `http://127.0.0.1:8001/admin`, локальный вход `admin` / `admin_local` (значения из
`.env.example`, не секреты). Если `.env` создан до этапа 3, допишите в него переменные `ADMIN_*`
из `.env.example`, иначе админка ответит 503 «вход не настроен».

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
| `S3_ACCESS_KEY_ID` | `site` | ключ доступа к хранилищу для локалки |
| `S3_SECRET_ACCESS_KEY` | `site_local_storage` | секретный ключ хранилища для локалки |
| `SITE_URL` | `http://localhost:8080` | адрес сайта для backend |
| `HTTP_PORT` | `8080` | порт nginx на хосте |
| `ADMIN_PORT` | `8001` | порт админки на `127.0.0.1` |
| `ADMIN_USERNAME` | `admin` | логин админки |
| `ADMIN_PASSWORD_HASH` | хэш `admin_local` | хэш пароля админки |
| `ADMIN_SECRET_KEY` | локальная строка | ключ подписи сессии админки |

Backend и worker получают из Compose `DATABASE_URL`, `REDIS_URL`, `SITE_URL`, `CELERY_BROKER_URL`
(RabbitMQ), `S3_ENDPOINT_URL=http://storage:8333`, `S3_BUCKET=cv-pdf`, `S3_ACCESS_KEY_ID`,
`S3_SECRET_ACCESS_KEY`, `S3_REGION=us-east-1`; backend ещё `ROOT_PATH=/api`; admin — те же
переменные без `ROOT_PATH` плюс `ADMIN_*`; вручную их задавать не нужно. Если `.env` создан до
этапа 5, ключей `S3_*` в нём нет — тогда берутся значения по умолчанию из Compose.

## Прод-сервер и выкладка (этап 2)

Прод поднимается на чистом Ubuntu 24.04: Ansible готовит сервер, Docker Compose запускает
стек, nginx сам получает и продлевает сертификаты Let's Encrypt, а GitHub Actions выкладывает
изменения из `main`.

### Что лежит в репозитории

| Путь | Назначение |
| --- | --- |
| `ansible/playbook.yml` | подготовка сервера: Docker + compose, пользователь `deploy`, SSH, ufw (`ssh_port`, 80, 443), fail2ban, unattended-upgrades, `/opt/personal-site`, `.env` с секретами, скрипт `bin/deploy` |
| `ansible/inventory.example` | пример инвентаря без реального адреса |
| `ansible/group_vars.example.yml` | пример переменных `site_domain`, `letsencrypt_email`, `deploy_public_key` |
| `docker-compose.prod.yml` | прод-стек: postgres, redis, rabbitmq, migrate, backend, admin и frontend из GHCR, nginx с HTTPS |
| `nginx/prod/` | образ nginx + certbot и шаблон конфига |
| `.github/workflows/deploy.yml` | выкладка infra из `main` через окружение `production` |
| `.github/workflows/ci.yml` | проверки конфигов, Ansible и скрипта выкладки |

Домен нигде не зашит: он приходит из `site_domain` (Ansible пишет его в `/opt/personal-site/.env`
как `SITE_DOMAIN`), образы и теги — из `.env` (`BACKEND_TAG`, `FRONTEND_TAG`). Реальный адрес
сервера в репозиторий не коммитится.

### Подготовка сервера с нуля

Плейбук запускает владелец сервера вручную (у `deploy` нет sudo, а доступ к серверу есть только
у владельца). Нужны Ansible на машине запуска и root-ключ для первоначального входа.

```sh
mkdir -p ansible/group_vars
cp ansible/group_vars.example.yml ansible/group_vars/all.yml
# отредактируйте ansible/group_vars/all.yml: site_domain, deploy_public_key, letsencrypt_email
ansible-playbook -i ansible/inventory.example ansible/playbook.yml \
  -e ansible_host=<IP-сервера>
```

Можно передать значения и через `-e` (значение с пробелами берите во внутренние кавычки,
иначе Ansible разобьёт его на несколько аргументов):

```sh
ansible-playbook -i ansible/inventory.example ansible/playbook.yml \
  -e ansible_host=<IP-сервера> \
  -e site_domain=<домен> \
  -e 'deploy_public_key="ssh-ed25519 AAAA... deploy@example"'
```

Либо скопируйте `ansible/inventory.example` в `ansible/inventory.yml`, укажите там
`ansible_host` и запустите `ansible-playbook -i ansible/inventory.yml ansible/playbook.yml`
(файлы `inventory.yml` и `group_vars/all.yml` в `.gitignore`).

Плейбук идемпотентен: повторный запуск не меняет систему и не перегенерирует секреты.
`deploy_public_key` можно не задавать — тогда существующий `authorized_keys` не трогается.

### Окружение `production` в GitHub

В настройках репозитория создайте environment `production` и добавьте:

- секреты `DEPLOY_SSH_KEY` — приватный ключ пользователя `deploy`;
- секрет `DEPLOY_KNOWN_HOSTS` — вывод `ssh-keyscan -H <хост>` (публичный ключ сервера);
- переменные `DEPLOY_HOST` — адрес сервера (IP или имя);
- переменную `DEPLOY_USER` — `deploy`;
- секреты админки `ADMIN_USERNAME`, `ADMIN_PASSWORD_HASH`, `ADMIN_SECRET_KEY` (см. ниже).

Пакеты `ghcr.io/dmitriev-codes/backend` и `ghcr.io/dmitriev-codes/frontend` должны быть доступны
серверу без логина (публичные) — сервер тянет образы без учётных данных GHCR.

### Как работает выкладка

- `deploy.yml` запускается на push в `main` (и вручную через `workflow_dispatch`), использует
  environment `production`. Он проверяет прод-конфиги, записывает секреты админки в
  `/opt/personal-site/admin.env`, копирует `docker-compose.prod.yml` и `nginx/prod` в
  `/opt/personal-site` и по SSH выполняет `ansible/files/deploy.sh infra` из своего коммита
  (установленный `bin/deploy` обновляет только Ansible, его вызывают backend и frontend).
- Контракт скрипта `/opt/personal-site/bin/deploy <backend|frontend|infra> [tag]`:
  - `backend <tag>` — `docker pull` образа, миграции Alembic новым тегом (сервис `migrate`) и
    `python -m app.seed` (в пустую базу загружает начальные данные; в заполненной только
    дописывает английский перевод в пустые поля и правки из админки не затирает, см. backend
    ADR 0008),
    обновление `BACKEND_TAG` в `.env` и `docker compose up -d --no-deps --wait backend admin worker`
    (`worker` — если он есть в compose на сервере).
    Если миграция или загрузка упала, тег не меняется и работающие контейнеры не трогаются;
  - `frontend <tag>` — `docker pull`, обновление `FRONTEND_TAG` и пересоздание только frontend;
  - `infra` — если в `.env` нет `S3_ACCESS_KEY_ID`/`S3_SECRET_ACCESS_KEY`, генерирует их прямо на
    сервере (случайные 20 и 40 символов, файл остаётся 0600); затем проверка конфига, применение
    `postgres`/`redis`/`rabbitmq`/`storage`, создание бакета (`storage-init`), миграции и
    начальные данные текущим тегом, `backend`, `admin` и `worker`, пересборка образа nginx и
    пересоздание nginx.
- Все три вызова `bin/deploy` (`backend`, `frontend`, `infra`) сериализуются на хосте через
  `flock` на `/opt/personal-site/.deploy.lock`: workflow разных репозиториев могут стартовать
  одновременно и не должны терять обновления тегов в `.env` или мешать друг другу.
- Наружу опубликованы только порты 80 и 443 (nginx). Админка опубликована только на
  `127.0.0.1:8001` хоста и nginx её не проксирует. Postgres, Redis, RabbitMQ, хранилище,
  backend, worker и frontend доступны только внутри сети Compose.
- nginx слушает HTTP (ACME-челлендж и редирект на HTTPS) и HTTPS; `/` проксируется на frontend,
  `/api/` и `/health` — на backend (префикс `/api/` снимается), `/cv` и `/resume` — как локально: `curl`
  на backend, браузер на frontend. Сертификат Let's Encrypt
  получается при первом старте через webroot, продлевается автоматически (проверка каждые 12
  часов, reload nginx после продления) и хранится в volume `certbot_data`. До получения
  сертификата используется временный самоподписанный.

### Админка: доступ и вход

Админка не открыта в интернет: её порт слушает только `127.0.0.1` на сервере, nginx её не
проксирует. Заходить нужно через SSH-туннель под пользователем, у которого есть SSH-доступ к
серверу (тот же ключ, что для Ansible):

```sh
ssh -N -L 8001:127.0.0.1:8001 <пользователь>@<адрес-сервера>
```

и открыть `http://127.0.0.1:8001/admin` в браузере на своей машине. Туннель закрывается
`Ctrl+C`.

Логин и пароль задаются секретами environment `production` (в репозиторий и на сервер вручную
их класть не нужно):

1. Хэш пароля (пароль вводится с клавиатуры и никуда не сохраняется):

   ```sh
   # в папке infra, с локальным стеком
   docker compose run --rm admin python -m app.admin.hash_password
   ```

2. Ключ сессии: `openssl rand -base64 48`.
3. В GitHub → Settings → Environments → `production` добавьте секреты `ADMIN_USERNAME`
   (латиница, цифры, `._-`), `ADMIN_PASSWORD_HASH` (вывод шага 1) и `ADMIN_SECRET_KEY` (вывод
   шага 2).
4. Запустите workflow `Deploy infra` вручную (`workflow_dispatch`): он запишет
   `/opt/personal-site/admin.env` (права 0600) и пересоздаст `admin`.

Пока секретов нет, сайт работает как обычно, а админка закрыта: все страницы `/admin` отвечают
503 «вход не настроен». Если секреты заданы частично или в неверном формате, выкладка infra
останавливается до изменений на сервере. Чтобы сменить пароль, обновите секреты и перезапустите
`Deploy infra`.

### После слияния этапа 3: перезапуск плейбука

Скрипт `/opt/personal-site/bin/deploy` ставит только Ansible. Новый скрипт запускает миграции и
пересоздаёт `admin` при выкладке backend; до перезапуска плейбука выкладка backend из его
репозитория обновит только `backend` (миграции он применит сам при старте), а `admin` останется
на прежнем образе. Один раз после слияния запустите плейбук
той же командой, что и при подготовке сервера: он идемпотентен и секреты в `.env` не меняет.

### После слияния этапа 5

Новых секретов в GitHub не нужно: ключи хранилища генерирует `deploy.sh` на сервере при выкладке
infra, их никто, кроме контейнеров, не использует. Порядок:

1. Сначала сливается и выкладывается backend stage-5 (в образе должен быть `app.worker`), затем
   infra: иначе `worker` не станет healthy и выкладка infra остановится.
2. Один раз после слияния перезапустите плейбук: установленный `bin/deploy` старый и при выкладке
   backend пересоздаёт только `backend` и `admin`, `worker` остался бы на прежнем образе до
   следующей выкладки infra.

### Как проверить на сервере

```sh
cd /opt/personal-site
docker compose --env-file .env -f docker-compose.prod.yml ps
docker compose --env-file .env -f docker-compose.prod.yml logs --tail=100 nginx
curl -I https://<домен>/
curl https://<домен>/health
curl https://<домен>/cv
```

Ожидаемо: `/` отдаёт заглушку фронтенда (`200`), `/health` — `200 {"status":"ok",
"services":{"postgres":"ok","redis":"ok"}}`, сертификат валиден и продлевается. Контейнер
`migrate` и `storage-init` завершились с кодом 0, `admin`, `storage` и `worker` healthy,
`curl https://<домен>/cv` отдаёт резюме текстом, а `curl -I https://<домен>/admin` не открывает
админку (её там нет).

### Локальные проверки

```sh
make check-prod
ansible-playbook --syntax-check -i ansible/inventory.example ansible/playbook.yml
ansible-lint ansible/playbook.yml
```

## CI

`.github/workflows/ci.yml` проверяет dev- и prod-конфиги Compose, `nginx -t` для dev и prod,
что админка опубликована только на `127.0.0.1`, а nginx её не проксирует,
синтаксис `deploy.sh`, а также `ansible-playbook --syntax-check` и `ansible-lint`.
Те же проверки локально: `make check` и `make check-prod`.

## Компромисс: `deploy` в группе docker

Пользователь `deploy` входит в группу `docker`: это нужно, чтобы `bin/deploy` мог пересоздавать
контейнеры без sudo. На хосте доступ к Docker фактически эквивалентен root. Это осознанный
компромисс: ключ `deploy` хранится только в защищённом окружении `production` GitHub, вход по
SSH — только по ключу, пароль заблокирован, sudo у `deploy` нет, снаружи открыты только порт SSH
(`ssh_port`, по умолчанию 22), 80 и 443.
Компромисс зафиксирован в `docs/adr/0002-prod-deploy.md` и в отчёте PR.

## Решения

Заметки об устройстве и компромиссах лежат в `docs/adr`:

- [0001: локальный запуск](docs/adr/0001-local-dev-stack.md)
- [0002: прод-сервер, HTTPS и выкладка](docs/adr/0002-prod-deploy.md)
- [0003: админка через SSH-туннель и миграции при выкладке](docs/adr/0003-admin-and-migrations.md)
- [0004: воркер PDF, хранилище SeaweedFS и резюме по curl](docs/adr/0004-pdf-worker-and-storage.md)
