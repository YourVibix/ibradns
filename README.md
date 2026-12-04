# ibradns

[![Version](https://img.shields.io/badge/version-2.7-blue)](https://github.com/YourVibix/ibradns/releases)
[![OS](https://img.shields.io/badge/OS-Ubuntu%2022.04%2F24.04%20%7C%20Debian%2012-orange)](#требования)
[![CI](https://github.com/YourVibix/ibradns/actions/workflows/ci.yml/badge.svg)](https://github.com/YourVibix/ibradns/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-green)](LICENSE)

Свой **Smart DNS (DoT/DoH) + SNI-прокси** на VPS в одном Bash-скрипте — для стабильной работы **Gemini, ChatGPT, Claude, NotebookLM, Cursor, Spotify** и других зарубежных сервисов штатными средствами системы, без сторонних приложений.

Подключаете один раз в настройках телефона, ПК или роутера: нужные сервисы открываются через ваш VPS, а весь остальной трафик (обычные сайты, банки, госуслуги, YouTube) идёт напрямую на полной скорости.

---

## Что работает из коробки

Встроенный список подобран точечно — только нужные домены и их служебные API, без проксирования лишнего трафика:

| Категория | Сервисы |
| :--- | :--- |
| **ИИ-сервисы** | **Gemini** (+ AI Studio, NotebookLM, Labs, Jules), **ChatGPT** (+ OpenAI, Sora), **Claude** (+ Anthropic), **Grok** (xAI), **Perplexity**, **Microsoft Copilot**, **ElevenLabs** |
| **Разработка и работа** | **Cursor**, **Windsurf**, **Codeium**, **GitHub Copilot**, **JetBrains AI**, **Docker Hub**, **Figma**, **Notion**, **Miro**, **Canva**, **DeepL**, **Grammarly** |
| **Музыка** | **Spotify** |

> Любой другой сайт добавляется одной командой (`sudo ibradns --add-domain example.com`) или просто отправкой домена в Telegram-бота. Скрипт предупредит, если попытаться добавить «тяжёлый» корень вроде `google.com` или российские сервисы.

---

## Возможности

- **AdGuard Home + Nginx в Docker** — DoT (`853/tcp`), DoH (`443/tcp`) и SNI-прокси (`443/tcp`) по строгому белому списку доменов; посторонние SNI сбрасываются.
- **Стабильная работа без зависаний на QUIC/ECH** — для проксируемых доменов заглушаются DNS-записи `HTTPS/SVCB` (Type 64/65), а в UFW добавляется `REJECT 443/udp` для мгновенного перехода на HTTP/2.
- **Автоматический TLS (Let's Encrypt)** — выпуск и бесшовное продление сертификата через webroot без остановки прокси.
- **Персональные клиенты, временные доступы и `ClientID`** — отдельные DoH-ссылки, профили `.mobileconfig` для iPhone/Mac и готовая команда PowerShell для Windows 11. Можно выдавать доступ на срок (`7d`, `12h`, `2w`) с автоматическим отзывом; каждый клиент виден в статистике AdGuard под своим именем.
- **Статистика DNS за 24 часа** — число запросов, процент блокировок рекламы, среднее время ответа, топ клиентов, доменов и блокировок (`--stats` или `/stats` в боте).
- **Синхронизация внешних списков** — автообновление по таймеру, защита от случайного сжатия списка (`SYNC_MAX_SHRINK`) и откат по снимкам.
- **Блокировка рекламы** — ручной список + подписки AdGuard Home с автоматической защитой проксируемых ИИ-сервисов от ложной блокировки.
- **Защита от сканеров** — скрытие публичного `/dns-query` (404) и rate limit для DoT (`853/tcp`).
- **Telegram-бот без зависимостей** — работает на `bash + curl + jq`, привязывается к владельцу одноразовым кодом.
- **Надёжная эксплуатация** — сторож (проверки каждые 5 мин, контроль OOM/RAM/диска/сертификата), шифрованные AES-256 бэкапы для переноса на другой VPS, самообновление скрипта и автооткат при неудачном обновлении Docker-образов.

---

## Требования

- **VPS** с Ubuntu 22.04 / 24.04 или Debian 12 *(Ubuntu 20.04 и Debian 11 — best effort)*.
- **Домен** с A-записью на IPv4 вашего VPS *(подойдёт бесплатный поддомен, например DuckDNS)*.
- **Открытые порты**: `80/tcp`, `443/tcp`, `853/tcp` *(панель `3000/tcp` наружу не публикуется)*.

---

## Быстрая установка

```bash
curl -fsSL [https://raw.githubusercontent.com/YourVibix/ibradns/main/ibradns.sh](https://raw.githubusercontent.com/YourVibix/ibradns/main/ibradns.sh) -o ibradns.sh && sudo bash ibradns.sh
```

> После установки скрипт доступен из любой папки командой **`sudo ibradns`**.

### Установка без вопросов (по конфигу)

```bash
sudo bash ibradns.sh --gen-config > ibradns.conf
chmod 600 ibradns.conf
nano ibradns.conf
sudo bash ibradns.sh --config ibradns.conf --yes
```

---

## Подключение устройств

После установки скрипт покажет готовые данные и соберёт профили:

| Устройство | Как подключить |
| :--- | :--- |
| **Android 9+** | Настройки → Сеть → Частный DNS → `dns.example.com` |
| **iPhone / Mac** | Профили `.mobileconfig` из `/opt/ibradns/profiles/` *(или `/profile` в Telegram-боте)* |
| **Windows 11** | Готовая команда PowerShell из раздела `/connect` в боте или вывода `--client-add` |
| **Браузеры (DoH)** | `https://dns.example.com/dns-query` *(или секретный URL)* |
| **Роутер Keenetic** | Интернет-фильтр → DNS → DoT: `tls://dns.example.com` |

---

## Основные команды

| Задача | Команда |
| :--- | :--- |
| Интерактивное меню | `sudo ibradns` |
| Статус и самодиагностика | `sudo ibradns --status` |
| Статистика DNS за 24 часа | `sudo ibradns --stats` |
| Проверить все домены через прокси | `sudo ibradns --test` |
| Добавить / удалить домен | `sudo ibradns --add-domain example.com` (`=sub.example.com` — точное имя) / `--remove-domain` |
| Подключить авто-источник hosts | `sudo ibradns --source-add URL --every 24h` |
| Подключить блок-лист рекламы | `sudo ibradns --block-list-add URL "Название"` |
| Выдать персональный DoH (бессрочно или на срок) | `sudo ibradns --client-add Имя` / `sudo ibradns --client-add Имя 7d` |
| Отозвать клиента / очистить просроченные | `sudo ibradns --client-remove Имя` / `sudo ibradns --clients-prune` |
| Включить секретный DoH (закрыть `/dns-query`) | `sudo ibradns --doh-secret on` |
| Ограничить частоту запросов DoT | `sudo ibradns --ratelimit 30` |
| Настроить Telegram-бота | `sudo ibradns --bot` |
| Добавить swap 1 ГБ (для VPS с ≤1 ГБ RAM) | `sudo ibradns --swap` |
| Зашифрованный бэкап / восстановление | `sudo ibradns --backup` / `sudo ibradns --restore ФАЙЛ` |
| Обновить сам скрипт с GitHub | `sudo ibradns --self-update` |
| Обновить конфиги ibradns / Docker-образы | `sudo ibradns --upgrade` / `sudo ibradns --update` |
| Полное удаление | `sudo ibradns --uninstall` |

Полная справка: `sudo ibradns --help`

---

## Безопасность

- Панель AdGuard Home слушает только `127.0.0.1:3000` и открывается через SSH-туннель:
  ```bash
  ssh -L 3000:127.0.0.1:3000 root@IP_ВАШЕГО_VPS
  ```
- Бэкапы шифруются **AES-256-CBC (PBKDF2, 200 000 итераций)**; токен Telegram-бота и пароль шифрования в архив не попадают. Посмотреть пароль: `sudo ibradns --backup-pass`.
- После установки рекомендуется закрыть публичный путь DoH и включить лимит DoT:
  ```bash
  sudo ibradns --doh-secret on && sudo ibradns --ratelimit 30
  ```

---

## Автор и лицензия

Автор: [@ibra_ov](https://t.me/ibra_ov) · Лицензия: [MIT](LICENSE)
