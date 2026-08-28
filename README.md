# marzban-reality-telegram

Быстрое развёртывание личного VPN-сервера **VLESS + Reality** на чистом
Ubuntu/Debian VPS с панелью **Marzban**: веб-UI + **официальный встроенный
Telegram-бот Marzban с полноценным управлением** (создание/удаление
пользователей, лимиты трафика и сроков, статистика, рестарт Xray-ядра —
всё прямо из Telegram, без захода в браузер).

Reality настраивается **без собственного домена**: сервер маскируется под
существующий сайт (по умолчанию `www.microsoft.com`).

> Почему встроенный бот, а не сторонний: у Marzban из коробки уже есть
> полноценный админ-бот (не просто уведомления) — создавать пользователей,
> смотреть трафик/скорость, продлевать/сокращать лимиты, включать-выключать
> инбаунды и рестартовать Xray можно прямо из Telegram. Отдельный сторонний
> бот в такой конфигурации не нужен и добавлял бы лишнюю точку отказа.

## Что внутри

- `install.sh` — ставит Docker, зависимости, включает BBR, настраивает
  firewall, ставит Marzban, **прописывает Telegram-бота в `.env`**,
  генерирует пару ключей Reality (X25519, тем же алгоритмом, что и
  `xray x25519`) и собирает готовый Xray Core Config с Reality-инбаундом и
  включённым access-логом.
- `xray-user-stats.sh` — парсит access-лог Xray и показывает, какие домены
  и сколько раз посещал каждый пользователь.

## Перед запуском: получи данные для Telegram-бота

1. В Telegram напиши **@BotFather** → `/newbot` → получишь токен вида
   `123456789:AAAA...` — это `TELEGRAM_API_TOKEN`.
2. Напиши **@userinfobot** (или любому подобному) → он покажет твой
   числовой ID — это `TELEGRAM_ADMIN_ID`. Если админов несколько, перечисли
   ID через запятую.

## Быстрый старт

```bash
git clone https://github.com/<твой-аккаунт>/marzban-reality-telegram.git
cd marzban-reality-telegram
chmod +x install.sh xray-user-stats.sh
sudo bash install.sh
```

Скрипт спросит токен и admin ID интерактивно, если их нет в окружении.
Либо передай всё сразу без вопросов:

```bash
sudo TELEGRAM_API_TOKEN="123456789:AAAA..." \
     TELEGRAM_ADMIN_ID="987654321" \
     PANEL_PORT=8000 \
     REALITY_SNI=www.microsoft.com \
     bash install.sh
```

После установки скрипт создаст:
- `/root/vless-reality/marzban-inbound-values.txt` — приватный/публичный
  ключ Reality, short ID, dest/SNI.
- `/root/vless-reality/xray-core-config.json` — готовый Xray Core Config
  с VLESS+Reality-инбаундом и включённым access-логом
  (`/var/lib/marzban/access.log`, путь уже смонтирован в контейнер Marzban
  — файл виден и на хосте, и внутри контейнера).

## Настройка в панели

1. Открой панель: `http://<IP_VPS>:PANEL_PORT/dashboard/`. Создай sudo-админа
   (нужен для веб-UI):
   ```bash
   cd /opt/marzban && marzban cli admin create --sudo
   ```
2. **Core Settings** → вставь содержимое `xray-core-config.json` (или слей
   со своим текущим конфигом, если он не пустой) → Save → Restart Core.
3. Открой своего бота в Telegram, отправь `/start` — появится админ-меню.

## Управление через Telegram-бота

После установки бот уже настроен и работает. Из меню бота доступно:
- создание пользователя с шаблоном (proxy VLESS, flow `xtls-rprx-vision`,
  инбаунд `VLESS TCP REALITY`);
- удаление пользователей (истёкших/превысивших лимит);
- изменение лимита трафика и срока действия;
- включение/выключение инбаундов для всех пользователей;
- статистика по трафику и текущей скорости;
- рестарт Xray-ядра.

Создавай отдельного пользователя на каждое устройство (`andrey-phone`,
`andrey-laptop` и т.д.) — тогда по имени пользователя строится статистика
посещений ниже. Реквизиты клиента (UUID, ссылку и QR) бот выдаёт сразу
при создании пользователя.

## Настройка клиента

Самый простой путь — попросить готовую ссылку/QR у бота или панели:
в Telegram-боте открой пользователя → "QR code" / "Subscription", либо в
веб-панели зайди в пользователя и нажми на иконку ссылки/QR рядом с прокси
VLESS. Дальше просто отсканируй QR приложением или вставь ссылку через
«Import from clipboard» — все поля (адрес, порт, UUID, ключи Reality)
подставятся автоматически.

Приложения-клиенты:

| Платформа | Приложение |
|---|---|
| Android | v2rayNG |
| iOS / macOS | FoXray или Streisand |
| Windows | NekoRay (v2rayN-совместимый) или Hiddify |
| Linux | NekoRay или Xray-core + любой GUI-фронтенд |

### Ссылка вида `vless://…`

Если ссылку нужно собрать вручную (например, для импорта в приложение,
которое не подтягивает её с панели), формат такой:

```
vless://<UUID>@<IP_VPS>:443?type=tcp&security=reality&fp=chrome&pbk=<PUBLIC_KEY>&sni=<REALITY_SNI>&sid=<SHORT_ID>&spx=%2F&flow=xtls-rprx-vision#andrey-phone
```

Где взять значения:

- `<UUID>` — показывает бот/панель при создании пользователя.
- `<PUBLIC_KEY>`, `<SHORT_ID>`, `<REALITY_SNI>` — из
  `/root/vless-reality/marzban-inbound-values.txt` на сервере (поля "Public
  Key (client)", "Short ID", "Server Name / dest domain").
- `<IP_VPS>` — IP-адрес твоего сервера.
- `flow=xtls-rprx-vision` и `fp=chrome` — оставь как есть, это то, с чем
  создавался инбаунд в `xray-core-config.json`.

### Настройка вручную, полями (если приложение не принимает ссылку)

| Поле в приложении | Значение |
|---|---|
| Адрес / Address | IP твоего VPS |
| Порт / Port | `443` |
| ID пользователя / UUID | из бота/панели, для этого клиента |
| Flow | `xtls-rprx-vision` |
| Сеть / Network | `tcp` |
| Security / TLS | `reality` |
| SNI / Server Name | значение `REALITY_SNI` (по умолчанию `www.microsoft.com`) |
| Public Key | из `marzban-inbound-values.txt` |
| Short ID | из `marzban-inbound-values.txt` |
| Fingerprint | `chrome` |
| Spider X (spx) | `/` (можно оставить пустым) |

### Быстрая проверка, что всё работает

После подключения открой в браузере на телефоне/ноутбуке любой сайт,
проверяющий IP (например ifconfig.me) — он должен показать IP VPS, а не
твой домашний/мобильный. Если соединение не устанавливается — почти всегда
причина в несовпадении `SNI`/`Short ID`/`Public Key` между
`xray-core-config.json` на сервере и тем, что введено в клиенте: сверь их
ещё раз построчно.

## Просмотр статистики посещений (по доменам)

```bash
./xray-user-stats.sh                 # все пользователи, всё время
./xray-user-stats.sh andrey-phone    # только один пользователь
./xray-user-stats.sh --today         # только за сегодня
```

Marzban подписывает соединения именем пользователя (иногда в виде
`username.inbound-tag`) — запусти без фильтра первый раз, чтобы увидеть
точный формат тега.

Пример вывода:

```
=== andrey-phone ===
    42  youtube.com
    17  google.com
     3  github.com
```

## Безопасность

- Ограничь доступ к веб-панели (например, SSH-туннель
  `ssh -L 8080:127.0.0.1:PANEL_PORT user@vps`, не открывая порт панели
  наружу в firewall) — управление всё равно доступно через бота.
- `.env` (в `/opt/marzban/.env`) содержит токен бота — храни доступ к
  серверу так же аккуратно, как к самому боту.
- `marzban-inbound-values.txt` содержит приватный ключ Reality — удали его
  с сервера после переноса значений в панель:
  `rm /root/vless-reality/marzban-inbound-values.txt`.
- Обновляй Marzban и Xray-core регулярно (`marzban update`, обновление ядра
  в Core Settings панели).
- **Не публикуй свой реальный `TELEGRAM_API_TOKEN`/`TELEGRAM_ADMIN_ID` в
  этом репозитории** — передавай их только через переменные окружения при
  запуске (`sudo TELEGRAM_API_TOKEN=... bash install.sh`), сам install.sh
  их не хранит.

## Лицензия

MIT — для личного использования на своей собственной инфраструктуре.
