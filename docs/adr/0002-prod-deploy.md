# 0002. Прод-сервер, HTTPS и выкладка из main

Статус: предложено для приёмки Данилом.

## Контекст

Этап 2: пустой сайт на сервере по HTTPS и автоматическая выкладка из `main` при зелёном CI.
Сервер — Ubuntu 24.04, домен уже указывает на него. Доступа к серверу у агентов нет; сервером
владеет Данил. Выкладка идёт только через окружение `production` GitHub
(`DEPLOY_SSH_KEY`, `DEPLOY_KNOWN_HOSTS`, `DEPLOY_HOST`, `DEPLOY_USER`).

## Решение

- **Ansible для подготовки сервера.** Плейбук `ansible/playbook.yml` ставит Docker Engine и
  compose-плагин из официального репозитория Docker, создаёт пользователя `deploy` (в группе
  `docker`, без пароля и без sudo; публичный ключ добавляется, только если передан
  `deploy_public_key`, существующие `authorized_keys` не удаляются), настраивает SSH (только
  ключи, `PermitRootLogin prohibit-password`, `AllowUsers root deploy`, `MaxAuthTries 3`, отдельный
  drop-in `00-personal-site.conf`, который читается раньше cloud-init), ufw (порт SSH из
  `ssh_port`, 80 и 443),
  fail2ban для sshd, unattended-upgrades, каталог `/opt/personal-site`, генерацию прод-секретов
  в `/opt/personal-site/.env` (права 0600) и установку `bin/deploy`.
  Плейбук запускает владелец сервера вручную одной командой `ansible-playbook`: у `deploy` нет
  sudo, а доступ к серверу не выдаётся агентам. Отдельный workflow для Ansible не нужен.
  Реальный адрес в репозиторий не коммитится — только `inventory.example`.
- **Секреты не в репозитории.** Пароли Postgres и RabbitMQ генерируются на сервере при первом
  запуске плейбука и сохраняются в `/opt/personal-site/.env`; повторный запуск их не меняет.
  Домен передаётся переменной `site_domain` и попадает в `.env` как `SITE_DOMAIN`.
- **Прод-стек.** `docker-compose.prod.yml` поднимает postgres, redis, rabbitmq, backend и
  frontend из образов `ghcr.io/dmitriev-codes/backend` и `ghcr.io/dmitriev-codes/frontend`
  (теги `BACKEND_TAG`/`FRONTEND_TAG` из `.env`, по умолчанию `latest`), а также nginx. Наружу
  опубликованы только 80 и 443; остальные сервисы доступны только в сети Compose.
  Backend получает `SITE_URL=https://${SITE_DOMAIN}`, `ROOT_PATH=/api` и `FORWARDED_ALLOW_IPS=*`
  (порт backend наружу не опубликован, запросы идут только через nginx).
- **HTTPS: nginx + certbot в одном образе.** Собственный образ `nginx/prod` на базе
  `nginx:1.27-alpine` с certbot. При старте entrypoint создаёт временный самоподписанный
  сертификат (чтобы nginx мог подняться), рендерит шаблон с `SITE_DOMAIN`, запускает nginx и в фоне
  получает сертификат Let's Encrypt через webroot (`/.well-known/acme-challenge/`), после чего
  подменяет сертификат и делает `nginx -s reload`. Продление проверяется каждые 12 часов
  (`certbot renew` с reload по hook), сертификаты лежат в volume `certbot_data`. Редирект
  http -> https настроен. Отдельный контейнер certbot не используется: меньше связок и томов.
  В CI образ собирается и проверяется `nginx -t` с тестовым сертификатом.
- **nginx не зависит от backend/frontend при старте.** Upstream-имена заданы переменными и
  резолвятся через Docker DNS (`resolver 127.0.0.11`), поэтому `deploy infra` может поднять nginx
  до первого деплоя backend/frontend; при отсутствии апстрима nginx отвечает 502, а не падает.
- **Контракт выкладки `bin/deploy`.** `/opt/personal-site/bin/deploy <backend|frontend|infra>
  [tag]`:
  - `backend`/`frontend`: `docker pull` образа с тегом, обновление тега в `.env`, затем
    `docker compose up -d --no-deps --wait` только этого сервиса. Остальные контейнеры не
    перезапускаются; ожидание healthy обеспечивается healthcheck в compose.
  - `infra`: проверка конфига, применение postgres/redis/rabbitmq, пересборка образа nginx и
    пересоздание только nginx.
  - Все три вызова сериализуются на хосте через `flock` на `/opt/personal-site/.deploy.lock`
    (workflow backend, frontend и infra могут запускаться одновременно из разных репозиториев;
    без общей блокировки терялись бы обновления тегов в `.env`).
  - Выкладка не zero-downtime: `up -d` останавливает старый контейнер сервиса и поднимает новый,
    nginx при `deploy infra` пересоздаётся. Это ограничение этапа 2; zero-downtime выкладка и
    измерение простоя — этап 6 («Деплой»).
- **Выкладка infra из GitHub.** `.github/workflows/deploy.yml` на push в `main` (и вручную)
  в окружении `production` проверяет прод-конфиги, копирует `docker-compose.prod.yml` и
  `nginx/prod` в `/opt/personal-site` и вызывает `bin/deploy infra` по SSH под `deploy`.
  Секреты и `known_hosts` пишутся в файлы с правами 600 и не печатаются.
- **CI.** `.github/workflows/ci.yml` проверяет dev-конфиги (как в этапе 1), прод-конфиги
  (`scripts/check-prod-config.sh`: `docker compose -f docker-compose.prod.yml config`,
  сборка образа nginx и `nginx -t` с тестовым сертификатом), синтаксис `deploy.sh`,
  `ansible-playbook --syntax-check` и `ansible-lint`.

## Известные компромиссы

- Пользователь `deploy` в группе `docker` фактически эквивалентен root на хосте. Это нужно для
  выкладки без sudo. Смягчение: ключ `deploy` хранится только в защищённом окружении
  `production` GitHub, вход только по ключу, пароль заблокирован, sudo нет, ufw открывает только
  порт SSH (`ssh_port`, по умолчанию 22), 80 и 443, fail2ban ограничивает перебор.
- Плейбук запускается вручную владельцем сервера, а не из CI: у `deploy` нет sudo, а доступ к
  серверу не передаётся агентам.
- Пересоздание сервисов при `bin/deploy` (и nginx при `deploy infra`) даёт короткий перерыв в
  обслуживании: zero-downtime выкладка и её измерение — этап 6.
- Мониторинг, алерты, бэкапы и Grafana в этап 2 не входят.
