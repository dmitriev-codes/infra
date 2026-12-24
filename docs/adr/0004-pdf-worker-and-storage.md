# 0004. Воркер PDF, хранилище SeaweedFS и резюме по curl

Статус: предложено для приёмки Данилом.

## Контекст

Этап 5: PDF резюме собирается фоновой задачей Celery через RabbitMQ, готовые файлы лежат в
S3-совместимом хранилище с ключом по версии содержимого (ТЗ, раздел 7). По `curl <сайт>/cv`
приходит резюме текстом, в браузере по тому же адресу открывается экран. Доступа к серверу у
агентов нет; выкладка только через environment `production`. Контракт с backend:
`celery -A app.worker`, переменные `CELERY_BROKER_URL` и `S3_*`, текст для curl на
`/cv.txt`, файлы PDF отдаёт сам backend по `/api/cv/files/{version}/{lang}.pdf`, бакет
создаёт infra.

## Решение

- **Хранилище — SeaweedFS** (`chrislusf/seaweedfs:4.59`, один контейнер `weed server -s3`, данные в
  volume `storage_data`), на том же сервере, что и остальной стек.
  - Почему не MinIO: образа `minio/minio` на Docker Hub больше нет (`pull access denied`), а
    собирать его самим — лишняя поддержка. Почему не облачный S3: нужен внешний аккаунт и
    ключи у Данила, а файлов немного и их всегда можно пересобрать.
  - Garage тоже рассматривался, но ему нужна ручная разметка кластера (`layout assign/apply`)
    и отдельный ключ через CLI; SeaweedFS поднимается одной командой, ключ задаётся через
    `AWS_ACCESS_KEY_ID`/`AWS_SECRET_ACCESS_KEY`.
  - Проверено локально: верный ключ пишет и читает объекты, неверный получает
    `InvalidAccessKeyId`, анонимный запрос — `AccessDenied`.
- **Хранилище не открыто наружу**: у `storage` нет `ports`, nginx его не проксирует (проверка
  портов в `scripts/check-prod-config.sh` это ловит). Поэтому presigned URL браузеру не подходят:
  файл отдаёт backend.
- **Бакет `cv-pdf` создаёт одноразовый сервис `storage-init`** (`weed shell`,
  `s3.bucket.create`) после того, как `storage` стал healthy. Повторный запуск ничего не меняет.
  `backend` и `worker` зависят от него через `service_completed_successfully`.
- **Воркер — сервис `worker`** из образа backend (тот же `BACKEND_TAG`), команда
  `celery -A app.worker worker -l info --concurrency 2`, healthcheck — `celery inspect ping`.
  Миграции он не запускает. Result backend не задаётся: шаги сборки backend пишет в Redis сам.
- **Ключи хранилища на проде генерируются на сервере.** Пароли Postgres и RabbitMQ плейбук
  и так генерирует в `.env`. Ключи S3 устроены так же: плейбук пишет их в `.env` нового сервера, а
  `deploy.sh infra` дописывает их в `.env` уже подготовленного сервера, если их там нет.
  В GitHub, Circle и логи значения не попадают, новых секретов в environment `production` не
  нужно: ключи нужны только контейнерам. Изначально в задаче предлагалось передавать секреты
  через `deploy.yml`. Для ключей хранилища это лишнее: человеку они не нужны.
- **`/cv` в nginx.** `map` по `User-Agent` (`curl/`, `Wget/`, `HTTPie/`, `xh/` в начале)
  и `Accept` (`text/plain`) выбирает upstream: `backend:8000/cv.txt` или
  `frontend:80/cv`. Query (`?lang=en`) и `Accept-Language` передаются без изменений, ответ
  помечается `Vary: User-Agent, Accept`. Без `if` в `location /cv`. Старый адрес `/resume`
  консольным клиентам отвечает тем же текстом, браузеру — `301` на `/cv` (`if` с одним
  `return`, относительный `Location`).
- **Выкладка.** `deploy.sh backend <tag>` пересоздаёт `backend`, `admin` и `worker` (последний,
  только если он есть в compose на сервере). `deploy.sh infra` поднимает `storage`, запускает
  `storage-init`, миграции и сид, затем `backend`, `admin`, `worker` и nginx.

## Известные компромиссы

- Порядок слияния этапа 5: сначала backend (в образе должен быть `app.worker`), затем infra.
  Иначе `worker` не станет healthy и выкладка infra остановится с ошибкой, ничего не сломав.
- Пока Данил не перезапустил плейбук, установленный `bin/deploy` старый: выкладка backend не
  обновляет `worker`, он остаётся на прежнем образе до выкладки infra или перезапуска плейбука.
- `deploy.yml` копирует новый compose на сервер до запуска `deploy.sh`. Если в этот момент
  стартует выкладка backend через старый `bin/deploy`, compose потребует `S3_*`, которых ещё нет в
  `.env`, и выкладка backend упадёт на проверке конфига, ничего не изменив. После выкладки infra
  её нужно повторить.
- gRPC-порты SeaweedFS (master, filer) внутри сети Compose без аутентификации: так работает
  `weed shell`. Снаружи они недоступны.
- Бэкапа хранилища нет: бэкапы — отдельный этап, а PDF можно пересобрать из базы.
- Распознавание curl по `User-Agent` эвристическое: клиент с другим `User-Agent` получит HTML.
  Для явного выбора есть `Accept: text/plain` или прямой адрес `/api/cv.txt`.
