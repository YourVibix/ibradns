#!/usr/bin/env bash
#
#  ╔══════════════════════════════════════════════════════════════════╗
#  ║  ibradns  —  DoT + DoH + SNI-прокси на вашем VPS                 ║
#  ║  AdGuard Home + Nginx  •  Ubuntu 20.04–24.04, Debian 11–12        ║
#  ║  Автор: @ibra_ov  •  t.me/ibra_ov                                 ║
#  ╚══════════════════════════════════════════════════════════════════╝
#
#  Установка и управление одним файлом:
#      sudo bash ibradns.sh              — меню / мастер установки
#      sudo bash ibradns.sh --help       — все команды
#  После установки скрипт доступен как:  sudo ibradns
#  Управление с телефона через Telegram: sudo ibradns --bot
#  Проверка: bash -n ibradns.sh && shellcheck -S warning ibradns.sh
#
set -o pipefail
export LANG=C.UTF-8 LC_ALL=C.UTF-8

readonly IBR_VERSION="2.7"
readonly AUTHOR="@ibra_ov"
readonly AUTHOR_URL="t.me/ibra_ov"
readonly REPO_SLUG="${IBRADNS_REPO:-YourVibix/ibradns}"
readonly REPO_RAW_URL="${IBRADNS_UPDATE_URL:-https://raw.githubusercontent.com/${REPO_SLUG}/main/ibradns.sh}"

# BASE_DIR переопределяется только для тестов (IBRADNS_BASE); в обычном режиме — /opt/ibradns
BASE_DIR="${IBRADNS_BASE:-/opt/ibradns}"
ENV_FILE="$BASE_DIR/.env"
STATE_FILE="$BASE_DIR/.state"
ANSWERS_FILE="$BASE_DIR/.answers"
TG_CONF="$BASE_DIR/telegram.conf"
BOT_STATE="$BASE_DIR/bot"
SOURCES_FILE="$BASE_DIR/sources.conf"
PROXY_SRC_FILE="$BASE_DIR/proxy_domains.src"
BLOCK_SRC_FILE="$BASE_DIR/block_domains.src"
SNAP_DIR="$BASE_DIR/snapshots"
DOH_CLIENTS_FILE="$BASE_DIR/doh_clients.conf"
LOCK_FILE="${IBRADNS_LOCK:-/run/lock/ibradns.lock}"
WEBROOT="$BASE_DIR/webroot"
LOG="${IBRADNS_LOG:-/var/log/ibradns.log}"
LOGROTATE_CONF="/etc/logrotate.d/ibradns"
AG_URL="http://127.0.0.1:3000"
HOOK_DIR="/etc/letsencrypt/renewal-hooks"
MONITOR_BIN="/usr/local/sbin/ibradns-monitor"
SELF_BIN="/usr/local/sbin/ibradns"
BOT_UNIT="/etc/systemd/system/ibradns-bot.service"
SYNC_UNIT="/etc/systemd/system/ibradns-sync.service"
SYNC_TIMER="/etc/systemd/system/ibradns-sync.timer"
SYNC_STATE_DIR="${IBRADNS_SYNC_STATE:-/var/lib/ibradns}"
RESOLVED_DROPIN="/etc/systemd/resolved.conf.d/ibradns.conf"
OS_RELEASE_FILE="${IBRADNS_OS_RELEASE:-/etc/os-release}"
SELF=$(readlink -f "${BASH_SOURCE[0]:-$0}" 2>/dev/null || echo "$0")
MAIN_PID=$BASHPID

# ───────────────────────── значения по умолчанию ─────────────────────────
DOMAIN=""; EMAIL=""; VPS_IP=""; VPS_IP6=""
ADMIN_USER="admin"; ADMIN_PASS=""; PASS_GENERATED=0
LIST_MODE="builtin"; HOSTS_SRC=""; LIST_URL=""
OPEN_UFW=""; UFW_MANAGED=0; ENABLE_DOH=1; ENABLE_HTTP=1; ENABLE_MONITOR=1
TG_TOKEN=""; TG_CHAT=""; QUERYLOG="day"
TEST_DOMAIN=""; EXTRA_OURS=""
RATELIMIT="${RATELIMIT:-0}"
NGINX_CONN_LIMIT="${NGINX_CONN_LIMIT:-500}"
IMG_AGH="${IMG_AGH:-adguard/adguardhome:latest}"
IMG_NGINX="${IMG_NGINX:-nginx:stable-alpine}"
DEFAULT_UPSTREAM_DNS="https://dns.cloudflare.com/dns-query https://dns.google/dns-query"
UPSTREAM_DNS="${UPSTREAM_DNS:-$DEFAULT_UPSTREAM_DNS}"
BOOTSTRAP_DNS="${BOOTSTRAP_DNS:-1.1.1.1 8.8.8.8}"
FILTER_UPDATE_HOURS="${FILTER_UPDATE_HOURS:-24}"
SYNC_MAX_SHRINK="${SYNC_MAX_SHRINK:-30}"
DOH_SECRET="${DOH_SECRET:-}"
DOH_PUBLIC="${DOH_PUBLIC:-1}"
DISK_WARN_PCT="${DISK_WARN_PCT:-85}"
RAM_WARN_PCT="${RAM_WARN_PCT:-90}"
CONFIG_FILE=""; CONFIG_MODE=0; NONINTERACTIVE=0; FORCE_REINSTALL=0
WORK=""; AUTH_FILE=""; FAIL_HINT=""; PORT53_FIXED=0; RUN_PID=""
SYNC_STATUS=""; SYNC_SNAP_ID=""; SYNC_ADDED=0; SYNC_REMOVED=0; SYNC_TOTAL=0; SYNC_SHRINK_PCT=0
SYNC_OLD_CNT=0; SYNC_NEW_CNT=0; SYNC_DIFF_FILE=""
DC=()

# ───────────────────────── оформление ─────────────────────────
if [[ -t 1 ]]; then
  RED=$'\e[31m'; GRN=$'\e[32m'; YLW=$'\e[33m'; CYN=$'\e[36m'
  BLD=$'\e[1m';  DIM=$'\e[2m';  RST=$'\e[0m'
else
  RED=""; GRN=""; YLW=""; CYN=""; BLD=""; DIM=""; RST=""
fi

info() { printf '  %s•%s %s\n' "$CYN" "$RST" "$*"; }
ok()   { printf '  %s✔%s %s\n' "$GRN" "$RST" "$*"; }
warn() { printf '  %s!%s %s\n' "$YLW" "$RST" "$*"; }
err()  { printf '  %s✘%s %s\n' "$RED" "$RST" "$*" >&2; }
hint() { printf '  %s%s%s\n' "$DIM" "$*" "$RST"; }
die()  { err "$*"; exit 1; }

section() {
  printf '\n  %s%s%s\n  %s' "$BLD" "$1" "$RST" "$DIM"
  printf '─%.0s' $(seq 1 ${#1}); printf '%s\n' "$RST"
}

STEP_NO=0; STEP_TOTAL=9
title() {
  STEP_NO=$((STEP_NO + 1))
  printf '\n%s━━ [%d/%d] %s%s%s\n' "$CYN$BLD" "$STEP_NO" "$STEP_TOTAL" "$1" "${2:+  $RST$DIM$2}" "$RST"
}

banner() {
  local ver="v$IBR_VERSION"
  printf '%s' "$CYN$BLD"
  printf '  ╔════════════════════════════════════════════════════════════╗\n'
  printf '  ║   ibradns  •  DoT + DoH + SNI-прокси          %10s   ║\n' "$ver"
  printf '  ║   AdGuard Home + Nginx  •  %s  •  %-18s ║\n' "$AUTHOR" "$AUTHOR_URL"
  printf '  ╚════════════════════════════════════════════════════════════╝\n'
  printf '%s\n' "$RST"
}

usage() {
  cat <<EOF
${BLD}ibradns v$IBR_VERSION${RST} — свой Smart DNS (DoT/DoH) + SNI-прокси на VPS
Автор: $AUTHOR ($AUTHOR_URL)

${BLD}Использование:${RST}  sudo bash $(basename "$0") [команда]

${BLD}Установка${RST}
  (без команды)                интерактивное меню
  --install                    мастер установки
  --config ФАЙЛ --yes          установка без вопросов по файлу настроек
  --gen-config                 вывести шаблон файла настроек
  --reinstall                  снести и поставить заново
  --upgrade                    обновить конфиги и компоненты существующей установки
  --self-update [URL] [--force] обновить сам скрипт ibradns с GitHub
  --restore ФАЙЛ               восстановление из резервной копии (в т.ч. на новом сервере)
  --uninstall                  удалить

${BLD}Домены${RST}
  --status                     состояние и самодиагностика
  --stats                      статистика DNS за 24 часа (запросы, реклама, клиенты, топы)
  --test                       проверить каждый домен из списка
  --list-domains               показать список проксируемых доменов
  --add-domain ДОМЕН...        добавить (example.com — с поддоменами, =a.example.com — только точное имя)
  --remove-domain ДОМЕН...     удалить
  --update-list [URL|ФАЙЛ]    добавить домены из hosts-файла (URL запоминается)

${BLD}Источники проксируемых доменов (синхронизация)${RST}
  --source-add URL [--name N] [--every 24h]   подключить источник
  --source-remove ID [--purge|--keep]         удалить источник
  --sources                                   список источников
  --sync [ID] [--dry-run] [--force]           синхронизировать источники

${BLD}Блокировки рекламы/трекеров и подписки AdGuard${RST}
  --block-add ДОМЕН...         добавить в блокировку вручную
  --block-remove ДОМЕН...      убрать из блокировки вручную
  --list-blocks                показать ручные блокировки
  --block-list-add URL [имя]   добавить подписку на блок-лист AdGuard
  --block-list-remove URL|имя  удалить подписку на блок-лист
  --block-lists                показать подписки на блок-листы
  --block-list-refresh         обновить подписки на блок-листы сейчас

${BLD}Доступ, клиенты и защита от сканеров${RST}
  --clients                    список выданных DoH-клиентов и статус защиты
  --client-add ИМЯ [СРОК]      выдать DoH-доступ (напр. --client-add Антон 7d)
  --client-remove ID|ИМЯ       отозвать персональный DoH-доступ
  --clients-prune              отозвать просроченные временные доступы
  --doh-secret РЕЖИМ           on | off | rotate | public-on | public-off
  --ratelimit N                лимит запросов DoT в сек (0 — выкл, например 30)

${BLD}Устройства, Telegram, сервер${RST}
  --profile                    пересоздать профили .mobileconfig для iPhone/Mac
  --swap [МБ]                  создать swap-файл для защиты от OOM (по умолч. 1024 МБ)
  --bot                        настроить Telegram-бота (управление с телефона)
  --monitor                    установить/обновить сторож
  --update                     обновить Docker-образы (с автооткатом при сбое)
  --backup [ФАЙЛ]              зашифрованная резервная копия
  --backup-pass                показать пароль шифрования бэкапов
  --password                   показать логин и пароль администратора AdGuard
  --logs                       последние события и логи контейнеров

Лог: $LOG
EOF
}

gen_config() {
  cat <<'EOF'
# Файл настроек ibradns. Запуск:  sudo bash ibradns.sh --config ibradns.conf --yes
DOMAIN="dns.example.com"     # домен с A-записью на этот VPS (обязательно)
EMAIL=""                     # e-mail для Let's Encrypt (можно пусто)
VPS_IP="auto"                # auto или IPv4-адрес
VPS_IP6="none"               # none | auto | IPv6-адрес (включится, только если прошла проверка)
ADMIN_USER="admin"
ADMIN_PASS=""                # пусто — сгенерировать случайный
LIST_MODE="builtin"          # builtin | both | own
HOSTS_SRC=""                 # путь или URL hosts-файла (для both/own)
ENABLE_DOH=1                 # DoH на порту 443
ENABLE_HTTP=1                # проксирование HTTP на порту 80
QUERYLOG="day"               # day — хранить 24 ч с анонимизацией, off — не вести журнал
OPEN_UFW=1                   # открыть порты в UFW, если он активен
ENABLE_MONITOR=1             # сторож (авто-перезапуск + проверки)
TG_TOKEN=""                  # токен Telegram-бота (необязательно)
TG_CHAT=""                   # ваш Telegram user id (необязательно; задаётся через привязку)
FORCE_REINSTALL=0            # 1 — разрешить снести существующую установку
# Необязательные параметры (умолчания сохраняют прежнее поведение):
# RATELIMIT=0
# NGINX_CONN_LIMIT=500
# IMG_AGH="adguard/adguardhome:latest"
# IMG_NGINX="nginx:stable-alpine"
# UPSTREAM_DNS="https://dns.cloudflare.com/dns-query https://dns.google/dns-query"
# BOOTSTRAP_DNS="1.1.1.1 8.8.8.8"
# FILTER_UPDATE_HOURS=24
# SYNC_MAX_SHRINK=30
# DOH_SECRET=""
# DOH_PUBLIC=1
# DISK_WARN_PCT=85
# RAM_WARN_PCT=90
EOF
}

# ───────────────────────── служебное ─────────────────────────
cleanup() {
  [[ -t 1 ]] && tput cnorm 2>/dev/null || true
  # Удаляем рабочий каталог только из главного процесса, не из подоболочек меню и бота
  [[ $BASHPID == "$MAIN_PID" && -n $WORK && -d $WORK ]] && rm -rf "$WORK"
}
on_int() {
  echo
  err "Прервано пользователем."
  if [[ -n ${RUN_PID:-} ]]; then
    kill -TERM -- "-$RUN_PID" 2>/dev/null || kill -TERM "$RUN_PID" 2>/dev/null || true
    wait "$RUN_PID" 2>/dev/null || true
    RUN_PID=""
  fi
  exit 130
}
trap cleanup EXIT
trap on_int INT TERM

init_runtime() {
  [[ $EUID -eq 0 ]] || die "Запустите от root:  sudo bash $0 ${*:-}"
  mkdir -p "$(dirname "$LOG")"; : >>"$LOG"; chmod 600 "$LOG"
  local work_root="/run/ibradns"
  if mkdir -p "$work_root" 2>/dev/null; then chmod 700 "$work_root"; else work_root="/tmp"; fi
  WORK=$(mktemp -d "$work_root/ibradns.XXXXXX"); chmod 700 "$WORK"
  AUTH_FILE="$WORK/curl_auth"
  printf '\n===== %s  v%s  %s =====\n' "$(date '+%F %T')" "$IBR_VERSION" "$*" >>"$LOG"
  if [[ ${IBRADNS_DEBUG:-0} == 1 ]]; then
    exec 8>>"$LOG"
    BASH_XTRACEFD=8
    set -x
    info "Режим отладки (IBRADNS_DEBUG=1): трассировка пишется в $LOG"
  fi
}

log_line() { printf '%s %s\n' "$(date '+%F %T')" "$*" >>"$LOG"; }

# run "Описание" команда…  — со спиннером, вывод в лог
run() {
  local msg=$1; shift
  printf '>>> %s: %s\n' "$msg" "$*" >>"$LOG"
  set -m
  "$@" >>"$LOG" 2>&1 &
  RUN_PID=$!
  set +m
  local pid=$RUN_PID i=0
  local -a fr=(⠋ ⠙ ⠹ ⠸ ⠼ ⠴ ⠦ ⠧ ⠇ ⠏)
  if [[ -t 1 ]]; then
    tput civis 2>/dev/null || true
    while kill -0 "$pid" 2>/dev/null; do
      printf '\r  %s%s%s %s' "$CYN" "${fr[i++ % 10]}" "$RST" "$msg"; sleep 0.1
    done
    tput cnorm 2>/dev/null || true
  fi
  wait "$pid"; local rc=$?
  RUN_PID=""
  if ((rc == 0)); then
    printf '\r\033[K  %s✔%s %s\n' "$GRN" "$RST" "$msg"
  else
    printf '\r\033[K  %s✘%s %s\n' "$RED" "$RST" "$msg"
    echo; tail -n 15 "$LOG" | sed 's/^/    /'; echo
    [[ -n $FAIL_HINT ]] && warn "$FAIL_HINT"
    die "Шаг завершился с ошибкой. Полный лог: $LOG  (после исправления запустите скрипт снова — он продолжит с этого места)"
  fi
  FAIL_HINT=""
}

# wait_for ФУНКЦИЯ — повторяет проверку до 8 раз с паузой 2 с
wait_for() {
  local i
  for i in $(seq 1 8); do "$@" && return 0; sleep 2; done
  return 1
}

take_lock() { # одна мутирующая операция за раз; повторный вызов в том же процессе — no-op
  [[ -n ${LOCK_HELD:-} ]] && return 0
  mkdir -p "$(dirname "$LOCK_FILE")"
  exec 9>"$LOCK_FILE"
  flock -n 9 || die "Выполняется другая операция ibradns. Подождите и повторите."
  LOCK_HELD=1
}

# ───────────────────────── ввод ─────────────────────────
ask() { # ask ПЕРЕМЕННАЯ "Вопрос" ["по умолчанию"]
  local __v=$1 q=$2 def=${3:-} a=""
  if ((NONINTERACTIVE)); then printf -v "$__v" '%s' "$def"; return 0; fi
  if [[ -n $def ]]; then read -r -p "  ${BLD}${q}${RST} [${def}]: " a; a=${a:-$def}
  else read -r -p "  ${BLD}${q}${RST}: " a; fi
  printf -v "$__v" '%s' "$a"
}

confirm() { # confirm "Вопрос" [y|n]
  local q=$1 def=${2:-y} a hint="Д/н"
  [[ $def == n ]] && hint="д/Н"
  if ((NONINTERACTIVE)); then [[ $def == y ]]; return; fi
  read -r -p "  ${BLD}${q}${RST} [${hint}]: " a
  a=${a:-$def}
  [[ $a =~ ^([YyДд]) ]]
}

valid_password() {
  local p=$1
  ((${#p} >= 8)) || return 1
  [[ $p == *\"* || $p == *\\* || $p == *[[:space:]]* ]] && return 1
  return 0
}

valid_ipv4() {
  local o x
  [[ $1 =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]] || return 1
  IFS=. read -ra o <<<"$1"
  for x in "${o[@]}"; do ((10#$x <= 255)) || return 1; done
  return 0
}

valid_domain() { [[ $1 =~ ^([a-z0-9]([a-z0-9-]*[a-z0-9])?\.)+[a-z]{2,}$ ]]; }

valid_http_url() {
  local u=$1 host
  [[ $u =~ ^https?://[^[:space:]\"\'\\]+$ ]] || return 1
  host=${u#*://}; host=${host%%/*}; host=${host%%\?*}; host=${host%%:*}
  [[ -n $host && $host == *.* ]]
}

url_source_id() {
  printf '%s' "$1" | openssl dgst -sha1 -r | awk '{print substr($1, 1, 8)}'
}

norm_source_name() {
  local s
  s=$(printf '%s' "$1" | tr '\t\r\n' '   ' | sed -E 's/^[[:space:]]+|[[:space:]]+$//g; s/[[:space:]]+/ /g')
  printf '%s' "${s:0:40}"
}

url_default_name() {
  local u=$1 host path base
  host=${u#*://}; host=${host%%/*}; host=${host%%\?*}; host=${host%%:*}
  path=${u#*://}; path=${path#*/}
  [[ $path == "$u" || $path == "$host" ]] && path=""
  path=${path%%\?*}; path=${path%%/}
  base=${path##*/}
  if [[ -n $base && $base != "$host" ]]; then norm_source_name "${host}/${base}"
  else norm_source_name "$host"; fi
}

parse_every_secs() {
  local e=${1,,} num unit
  [[ $e =~ ^([0-9]+)([mhd])$ ]] || return 1
  num=$((10#${BASH_REMATCH[1]})); unit=${BASH_REMATCH[2]}
  ((num > 0)) || return 1
  case $unit in
    m) echo $((num * 60)) ;;
    h) echo $((num * 3600)) ;;
    d) echo $((num * 86400)) ;;
  esac
}

parse_ttl_secs() { # parse_ttl_secs 30m|12h|7d|2w (поддерживает и русские м/ч/д/н)
  local e=${1,,} num unit
  [[ $e =~ ^([0-9]+)(m|h|d|w|м|ч|д|н)$ ]] || return 1
  num=$((10#${BASH_REMATCH[1]})); unit=${BASH_REMATCH[2]}
  ((num > 0)) || return 1
  case $unit in
    m|м) echo $((num * 60)) ;;
    h|ч) echo $((num * 3600)) ;;
    d|д) echo $((num * 86400)) ;;
    w|н) echo $((num * 604800)) ;;
  esac
}

# clean_host: URL или текст → голый хост в нижнем регистре (без схемы, пути, порта, «*.» и точки)
clean_host() {
  local s=${1,,}
  s=${s#*://}; s=${s%%/*}; s=${s%%\?*}; s=${s%%:*}
  s=${s#\*.}; s=${s#.}
  printf '%s' "$s"
}
valid_host() { [[ $1 =~ ^([a-z0-9]([a-z0-9_-]*[a-z0-9])?\.)+[a-z0-9-]{2,}$ ]]; }

# norm_entry: «example.com» → «.example.com» (с поддоменами); «=a.example.com» → точное имя
norm_entry() {
  local s=${1,,} exact=0 h
  [[ $s == =* ]] && { exact=1; s=${s#=}; }
  h=$(clean_host "$s")
  valid_host "$h" || return 1
  if ((exact)); then printf '%s\n' "$h"; else printf '.%s\n' "$h"; fi
}

# norm_block: только имя домена для блокировки
norm_block() {
  local h; h=$(clean_host "$1")
  valid_host "$h" || return 1
  printf '%s\n' "$h"
}

# ───────────────────────── состояние установки ─────────────────────────
mark_done() { mkdir -p "$BASE_DIR"; chmod 700 "$BASE_DIR"; echo "$1" >>"$STATE_FILE"; }
is_done()   { [[ -f $STATE_FILE ]] && grep -qx "$1" "$STATE_FILE"; }
is_installed() { [[ -f $ENV_FILE ]] && is_done finished; }
require_installed() { is_installed || die "ibradns не установлен. Запустите: sudo bash $0 --install"; }

ANSWER_VARS=(DOMAIN EMAIL VPS_IP VPS_IP6 ADMIN_USER ADMIN_PASS PASS_GENERATED LIST_MODE HOSTS_SRC LIST_URL
             OPEN_UFW UFW_MANAGED ENABLE_DOH ENABLE_HTTP ENABLE_MONITOR TG_TOKEN TG_CHAT QUERYLOG
             RATELIMIT NGINX_CONN_LIMIT IMG_AGH IMG_NGINX UPSTREAM_DNS BOOTSTRAP_DNS
             FILTER_UPDATE_HOURS SYNC_MAX_SHRINK DOH_SECRET DOH_PUBLIC DISK_WARN_PCT RAM_WARN_PCT)
ENV_VARS=(DOMAIN VPS_IP VPS_IP6 ADMIN_USER ADMIN_PASS ENABLE_DOH ENABLE_HTTP QUERYLOG TEST_DOMAIN LIST_URL
          RATELIMIT NGINX_CONN_LIMIT IMG_AGH IMG_NGINX UPSTREAM_DNS BOOTSTRAP_DNS UFW_MANAGED
          FILTER_UPDATE_HOURS SYNC_MAX_SHRINK DOH_SECRET DOH_PUBLIC DISK_WARN_PCT RAM_WARN_PCT)
CONFIG_VARS=("${ANSWER_VARS[@]}" FORCE_REINSTALL)
TG_VARS=(TG_TOKEN TG_CHAT)

safe_load() {
  local file=$1 strict=$2; shift 2
  local -A allowed=()
  local k
  for k in "$@"; do allowed[$k]=1; done
  [[ -f $file && ! -L $file ]] || die "Недопустимый файл настроек: $file"
  if ((strict)); then
    local owner mode exp_uid=0
    ((EUID != 0)) && exp_uid=$EUID
    read -r owner mode < <(stat -c '%u %a' "$file" 2>/dev/null) || die "Не удалось проверить права файла: $file"
    [[ $owner == "$exp_uid" ]] || die "Файл $file должен принадлежать root (владелец uid=$owner)"
    (( (8#$mode & 022) == 0 )) || die "Файл $file доступен на запись group/other (права $mode); выполните: chmod 600 $file"
  fi
  local line raw val c nxt rest i len closed ln=0
  while IFS= read -r line || [[ -n $line ]]; do
    ln=$((ln + 1))
    line=${line%$'\r'}
    [[ $line =~ ^[[:space:]]*(#.*)?$ ]] && continue
    [[ $line =~ ^[[:space:]]*([A-Z][A-Z0-9_]*)=(.*)$ ]] || die "Некорректная строка $ln в $file"
    k=${BASH_REMATCH[1]}
    raw=${BASH_REMATCH[2]}
    [[ -n ${allowed[$k]:-} ]] || die "Недопустимый параметр «$k» в $file (строка $ln)"
    val=""
    if [[ $raw == \'* ]]; then
      raw=${raw#\'}
      if [[ $raw =~ ^([^\']*)\'([[:space:]]*(#.*)?)?$ ]]; then
        val=${BASH_REMATCH[1]}
      else
        die "Незакрытая одинарная кавычка для $k в $file (строка $ln)"
      fi
    elif [[ $raw == \"* ]]; then
      raw=${raw#\"}
      len=${#raw}; i=0; closed=0
      while ((i < len)); do
        c=${raw:i:1}
        if [[ $c == '\' && $((i + 1)) -lt len ]]; then
          nxt=${raw:i+1:1}
          case $nxt in
            \"|\\|\$) val+=$nxt ;;
            *) val+="\\$nxt" ;;
          esac
          i=$((i + 2))
        elif [[ $c == '"' ]]; then
          rest=${raw:i+1}
          [[ $rest =~ ^[[:space:]]*(#.*)?$ ]] || die "Лишние символы после кавычки для $k в $file (строка $ln)"
          closed=1; break
        elif [[ $c == '`' ]]; then
          die "Недопустимый символ в значении $k в $file (строка $ln)"
        elif [[ $c == '$' && ${raw:i+1:1} == '(' ]]; then
          die "Недопустимая подстановка в значении $k в $file (строка $ln)"
        else
          val+=$c; i=$((i + 1))
        fi
      done
      ((closed)) || die "Незакрытая двойная кавычка для $k в $file (строка $ln)"
    else
      [[ $raw == "\$'"* ]] && die "Неподдерживаемый формат значения для $k в $file (строка $ln)"
      len=${#raw}; i=0
      while ((i < len)); do
        c=${raw:i:1}
        if [[ $c == '\' && $((i + 1)) -lt len ]]; then
          val+=${raw:i+1:1}
          i=$((i + 2))
        elif [[ $c == [[:space:]] ]]; then
          rest=${raw:i}
          [[ $rest =~ ^[[:space:]]*(#.*)?$ ]] && break
          die "Неэкранированный пробел в значении $k в $file (строка $ln)"
        elif [[ $c == '`' || $c == ';' || $c == '|' ]]; then
          die "Недопустимый спецсимвол в значении $k в $file (строка $ln)"
        elif [[ $c == '$' && ${raw:i+1:1} == '(' ]]; then
          die "Недопустимая подстановка в значении $k в $file (строка $ln)"
        else
          val+=$c; i=$((i + 1))
        fi
      done
    fi
    printf -v "$k" '%s' "$val"
  done <"$file"
}

safe_get_env() {
  local key=$1 file=$2
  ( safe_load "$file" 0 "${ENV_VARS[@]}" 2>/dev/null && printf '%s' "${!key:-}" )
}

save_answers() {
  mkdir -p "$BASE_DIR"; chmod 700 "$BASE_DIR"
  local v; : >"$ANSWERS_FILE"; chmod 600 "$ANSWERS_FILE"
  for v in "${ANSWER_VARS[@]}"; do printf '%s=%q\n' "$v" "${!v:-}" >>"$ANSWERS_FILE"; done
}
load_answers() { safe_load "$ANSWERS_FILE" 1 "${ANSWER_VARS[@]}"; }

save_env() {
  mkdir -p "$BASE_DIR"; chmod 700 "$BASE_DIR"
  local v; : >"$ENV_FILE"; chmod 600 "$ENV_FILE"
  for v in "${ENV_VARS[@]}"; do
    printf '%s=%q\n' "$v" "${!v:-}" >>"$ENV_FILE"
  done
}
load_env() {
  [[ -f $ENV_FILE ]] || die "Установка не найдена ($ENV_FILE отсутствует)."
  safe_load "$ENV_FILE" 1 "${ENV_VARS[@]}"
  RATELIMIT=${RATELIMIT:-0}
  NGINX_CONN_LIMIT=${NGINX_CONN_LIMIT:-500}
  IMG_AGH=${IMG_AGH:-adguard/adguardhome:latest}
  IMG_NGINX=${IMG_NGINX:-nginx:stable-alpine}
  UPSTREAM_DNS=${UPSTREAM_DNS:-$DEFAULT_UPSTREAM_DNS}
  BOOTSTRAP_DNS=${BOOTSTRAP_DNS:-1.1.1.1 8.8.8.8}
  FILTER_UPDATE_HOURS=${FILTER_UPDATE_HOURS:-24}
  SYNC_MAX_SHRINK=${SYNC_MAX_SHRINK:-30}
  DOH_SECRET=${DOH_SECRET:-}
  DOH_PUBLIC=${DOH_PUBLIC:-1}
  DISK_WARN_PCT=${DISK_WARN_PCT:-85}
  RAM_WARN_PCT=${RAM_WARN_PCT:-90}
  UFW_MANAGED=${UFW_MANAGED:-0}
  [[ -n $TEST_DOMAIN ]] || pick_test_domain
}

# Telegram-настройки: telegram.conf (monitor.conf — из версии 2.0, читаем для совместимости)
load_tg() {
  TG_TOKEN=""; TG_CHAT=""
  local f
  for f in "$BASE_DIR/monitor.conf" "$TG_CONF"; do
    [[ -f $f ]] && safe_load "$f" 1 "${TG_VARS[@]}"
  done
  return 0
}
save_tg() {
  if [[ -n $TG_TOKEN && -n $TG_CHAT ]]; then
    mkdir -p "$BASE_DIR"
    printf 'TG_TOKEN=%q\nTG_CHAT=%q\n' "$TG_TOKEN" "$TG_CHAT" >"$TG_CONF"; chmod 600 "$TG_CONF"
  else
    rm -f "$TG_CONF"
  fi
  rm -f "$BASE_DIR/monitor.conf"
}

# ───────────────────────── сеть ─────────────────────────
detect_ip() {
  local s ip
  for s in https://api.ipify.org https://ifconfig.me https://icanhazip.com; do
    ip=$(curl -4 -fsS -m 6 "$s" 2>/dev/null | tr -d '[:space:]')
    valid_ipv4 "$ip" && { echo "$ip"; return 0; }
  done
  return 1
}
detect_ip6() {
  local ip
  ip=$(curl -6 -fsS -m 5 https://api64.ipify.org 2>/dev/null | tr -d '[:space:]')
  [[ $ip == *:* ]] && { echo "$ip"; return 0; }
  return 1
}
resolve_a() {
  local ip
  ip=$(dig +short A "$1" @1.1.1.1 +time=3 +tries=2 2>/dev/null | grep -E '^([0-9]{1,3}\.){3}[0-9]{1,3}$' | head -n1)
  valid_ipv4 "$ip" && echo "$ip"
}
resolve_aaaa() {
  dig +short AAAA "$1" @1.1.1.1 +time=3 +tries=2 2>/dev/null | grep ':' | head -n1
}

tls_probe() {
  local host=$1 port=$2 sni=$3 verify=${4:-0} addr="$1:$2"
  [[ $host == *:* && $host != \[*\] ]] && addr="[$host]:$port"
  if ((verify)); then
    echo | timeout 10 openssl s_client -connect "$addr" -servername "$sni" -verify_hostname "$sni" 2>&1 \
      | grep -q 'Verify return code: 0 (ok)'
  else
    echo | timeout 10 openssl s_client -connect "$addr" -servername "$sni" 2>/dev/null \
      | grep -q 'Protocol'
  fi
}
export -f tls_probe

# Порт 53: на стандартной Ubuntu systemd-resolved слушает 127.0.0.53, конфликта с 127.0.0.1:53 нет.
# Отключаем заглушку только если resolved реально занимает 0.0.0.0:53 или 127.0.0.1:53.
port53_owner_is_resolved() {
  ss -H -lntup 2>/dev/null | awk '$4 ~ /^(0\.0\.0\.0|\*|\[::\]|::|127\.0\.0\.1):53$/' | grep  'systemd-resol' >/dev/null
}
free_port53() {
  mkdir -p /etc/systemd/resolved.conf.d
  printf '[Resolve]\nDNSStubListener=no\n' >"$RESOLVED_DROPIN"
  [[ -f /root/resolv.conf.ibradns.bak ]] || cp -a /etc/resolv.conf /root/resolv.conf.ibradns.bak 2>/dev/null
  ln -sf /run/systemd/resolve/resolv.conf /etc/resolv.conf
  systemctl restart systemd-resolved >>"$LOG" 2>&1
  sleep 2
}
restore_resolved() {
  [[ -f $RESOLVED_DROPIN ]] || return 0
  rm -f "$RESOLVED_DROPIN"
  ln -sf /run/systemd/resolve/stub-resolv.conf /etc/resolv.conf 2>/dev/null
  systemctl restart systemd-resolved >>"$LOG" 2>&1 || true
}

check_ports() {
  local -a busy=(); local p x
  for p in 80 443 853 3000; do
    ss -H -lnt 2>/dev/null | awk '{print $4}' | grep -E ":$p\$" >/dev/null && busy+=("$p/tcp")
  done
  ss -H -lnt 2>/dev/null | awk '{print $4}' | grep -E '^(0\.0\.0\.0|\*|\[::\]|::):53$|^127\.0\.0\.1:53$' >/dev/null && busy+=("53/tcp")
  ss -H -lnu 2>/dev/null | awk '{print $4}' | grep -E '^(0\.0\.0\.0|\*|\[::\]|::):53$|^127\.0\.0\.1:53$' >/dev/null && busy+=("53/udp")

  if ((${#busy[@]})); then
    local only53=1
    for x in "${busy[@]}"; do [[ $x == 53/* ]] || only53=0; done
    if ((only53 && !PORT53_FIXED)) && port53_owner_is_resolved; then
      warn "Порт 53 занят системным resolved (DNSStubListener)."
      if confirm "Освободить порт 53? (DNS самого сервера сохранится)" y; then
        free_port53; PORT53_FIXED=1; ok "Порт 53 освобождён"
        check_ports; return
      fi
    fi
    err "Заняты порты: ${busy[*]}"
    for p in "${busy[@]}"; do ss -H -ltnup "( sport = :${p%/*} )" 2>/dev/null | head -n 2 | sed 's/^/      /'; done
    warn "Освободите их (например, 443 может занимать Xray/Cloak из Amnezia) и запустите скрипт снова."
    exit 1
  fi
  ok "Нужные порты свободны (80, 443, 853, 3000, 127.0.0.1:53)"
}

os_check() {
  [[ -r $OS_RELEASE_FILE ]] || die "Не удалось определить ОС."
  # os-release читаем в подоболочке: его переменные (в т.ч. VERSION) не должны попадать в наш код
  local os_id os_ver os_pretty
  # shellcheck disable=SC1090
  os_id=$(. "$OS_RELEASE_FILE" && printf '%s' "${ID:-}")
  # shellcheck disable=SC1090
  os_ver=$(. "$OS_RELEASE_FILE" && printf '%s' "${VERSION_ID:-}")
  # shellcheck disable=SC1090
  os_pretty=$(. "$OS_RELEASE_FILE" && printf '%s' "${PRETTY_NAME:-}")
  case "$os_id:$os_ver" in
    ubuntu:22.04|ubuntu:24.04|debian:12) ok "ОС: $os_pretty" ;;
    ubuntu:20.04|debian:11)
      warn "$os_pretty: поддержка с ограничениями (best effort)."
      confirm "Продолжить?" y || exit 0 ;;
    ubuntu:*|debian:*)
      warn "Версия $os_pretty не проверялась."
      confirm "Продолжить на свой риск?" n || exit 0 ;;
    *) die "Поддерживаются Ubuntu 20.04/22.04/24.04 и Debian 11/12 (у вас: ${os_pretty:-?})." ;;
  esac
}

install_base_utils() {
  export DEBIAN_FRONTEND=noninteractive
  run "Обновление списка пакетов" apt-get -o DPkg::Lock::Timeout=180 update -y
  run "Установка curl, jq, dnsutils, openssl, iproute2" \
    apt-get -o DPkg::Lock::Timeout=180 install -y curl jq dnsutils openssl iproute2 ca-certificates gnupg tar
}

# ───────────────────────── Docker ─────────────────────────
detect_compose() {
  if docker compose version >/dev/null 2>&1; then DC=(docker compose); return 0; fi
  if command -v docker-compose >/dev/null 2>&1; then DC=(docker-compose); return 0; fi
  return 1
}
need_docker() {
  command -v docker >/dev/null 2>&1 || die "Docker не установлен."
  detect_compose || die "Docker Compose не найден."
}
install_compose_plugin() {
  apt-get -o DPkg::Lock::Timeout=180 install -y docker-compose-plugin \
    || apt-get -o DPkg::Lock::Timeout=180 install -y docker-compose-v2
}
install_docker() {
  local installer="$WORK/get-docker.sh"
  curl -fsSL -m 60 https://get.docker.com -o "$installer" || return 1
  [[ -s $installer ]] || return 1
  sh "$installer"
}

compose_pull() { cd "$BASE_DIR" && "${DC[@]}" pull; }
compose_up()   { cd "$BASE_DIR" && "${DC[@]}" up -d; }

docker_restart_all() {
  docker restart adguardhome sniproxy >>"$LOG" 2>&1 && echo "Контейнеры перезапущены"
}

# ═════════════════════════ ШАГ 1: система ═════════════════════════
step_system() {
  os_check
  install_base_utils
  check_ports
  return 0
}

# ═════════════════════════ ШАГ 2: параметры ═════════════════════════
fetch_hosts_source() { # fetch_hosts_source ПУТЬ|URL|-
  local src=$1 dst="$BASE_DIR/hosts_source.txt"
  mkdir -p "$BASE_DIR"; chmod 700 "$BASE_DIR"
  if [[ $src == "-" ]]; then
    echo "  Вставьте содержимое и завершите ввод Ctrl+D на новой строке:"
    cat >"$dst"
  elif [[ $src =~ ^https?:// ]]; then
    curl -fsSL -m 60 --max-filesize 20000000 "$src" -o "$dst" || return 1
    LIST_URL=$src
  elif [[ -f $src ]]; then
    [[ $src -ef $dst ]] || cp "$src" "$dst"
  else
    return 1
  fi
  HOSTS_SRC=$dst
}

# ── Telegram API (curl + jq, без Python/Node) ──
tg_api() { # tg_api МЕТОД [параметры curl…]
  local m=$1; shift
  curl -fsS -m 40 -K <(printf 'url = "https://api.telegram.org/bot%s/%s"\n' "$TG_TOKEN" "$m") "$@" 2>>"$LOG"
}
tg_send() { # tg_send ТЕКСТ [JSON-клавиатура]
  local text=${1:0:3900} kb=${2:-}
  local -a a=(-d "chat_id=$TG_CHAT" --data-urlencode "text=$text" -d disable_web_page_preview=true)
  [[ -n $kb ]] && a+=(--data-urlencode "reply_markup=$kb")
  tg_api sendMessage "${a[@]}" >/dev/null
}
tg_send_file() { # tg_send_file ФАЙЛ ПОДПИСЬ
  tg_api sendDocument -F "chat_id=$TG_CHAT" -F "document=@$1" -F "caption=${2:0:900}" >/dev/null
}
tg_answer() { tg_api answerCallbackQuery --data-urlencode "callback_query_id=$1" >/dev/null; }

tg_setup() {
  hint "Создайте бота: Telegram → @BotFather → /newbot → скопируйте токен."
  while :; do
    if ((NONINTERACTIVE)); then
      TG_TOKEN=""
    else
      read -r -s -p "  ${BLD}Токен бота${RST} (Enter — пропустить): " TG_TOKEN; echo
    fi
    [[ -z $TG_TOKEN ]] && { TG_CHAT=""; return 0; }
    if curl -fsS -m 10 -K <(printf 'url = "https://api.telegram.org/bot%s/getMe"\n' "$TG_TOKEN") 2>/dev/null | jq -e '.ok' >/dev/null 2>&1; then
      ok "Бот найден"; break
    fi
    err "Токен не подошёл, попробуйте ещё раз."
  done

  # Привязка владельца одноразовым кодом: бот принимает команды только от того, кто ввёл код
  local code owner="" offset=0 resp nxt uid ctype txt deadline
  code=$(od -An -N4 -tu4 </dev/urandom | awk '{printf "%06d", $1 % 1000000}')
  hint "Откройте своего бота в Telegram и отправьте ему этот код:"
  echo "    ${BLD}${CYN}${code}${RST}    ${DIM}(действует 3 минуты)${RST}"
  deadline=$((SECONDS + 180))
  while ((SECONDS < deadline)) && [[ -z $owner ]]; do
    resp=$(tg_api getUpdates -G --data-urlencode timeout=5 --data-urlencode "offset=$offset" 2>/dev/null) \
      || { sleep 2; continue; }
    nxt=$(jq -r '(.result[-1].update_id // empty) + 1' <<<"$resp" 2>/dev/null)
    [[ -n $nxt ]] && offset=$nxt
    while IFS=$'\t' read -r uid ctype txt; do
      if [[ $txt == "$code" && $ctype == private && $uid =~ ^[0-9]+$ ]]; then owner=$uid; break; fi
    done < <(jq -r '.result[]? | [(.message.from.id // 0), (.message.chat.type // ""), ((.message.text // "") | gsub("\\s"; ""))] | @tsv' <<<"$resp" 2>/dev/null)
    [[ -z $owner ]] && sleep 1
  done

  if [[ -z $owner ]]; then
    warn "Код не получен за 3 минуты."
    ask owner "Введите ваш Telegram user id вручную (Enter — без бота)" ""
    if [[ ! $owner =~ ^[0-9]+$ ]]; then TG_TOKEN=""; TG_CHAT=""; return 0; fi
  fi
  TG_CHAT=$owner
  mkdir -p "$BOT_STATE"; printf '%s' "$offset" >"$BOT_STATE/offset"
  if tg_send "✅ ibradns подключён к вашему аккаунту. Напишите /help — покажу команды."; then
    ok "Бот привязан к вашему аккаунту"
  else
    warn "Сообщение не доставлено — проверьте, что вы нажали Start у бота."
  fi
}

wizard_interactive() {
  echo "  ${DIM}Отвечайте на вопросы; Enter — принять значение в [скобках].${RST}"

  section "1. Сеть"
  local det det6
  det=$(detect_ip) || det=""
  [[ -z $det ]] && warn "Не удалось определить внешний IP автоматически."
  while :; do
    ask VPS_IP "Внешний IPv4-адрес этого VPS" "$det"
    valid_ipv4 "$VPS_IP" && break
    err "Неверный формат IPv4."
  done
  VPS_IP6=""
  if det6=$(detect_ip6); then
    hint "Найден IPv6: $det6 (включается, только если прокси проходит проверку по IPv6)"
    confirm "Включить IPv6? (экспериментально)" y && VPS_IP6=$det6
  fi

  section "2. Домен для DNS"
  hint "Нужен домен вида dns.example.com с A-записью на $VPS_IP."
  hint "Своего домена нет — возьмите бесплатный поддомен на DuckDNS / CloudNS / No-IP."
  while :; do
    ask DOMAIN "Домен"
    DOMAIN=${DOMAIN,,}
    valid_domain "$DOMAIN" && break
    err "Неверный домен. Пример: dns.example.com"
  done
  local got a
  while :; do
    got=$(resolve_a "$DOMAIN")
    if [[ $got == "$VPS_IP" ]]; then
      ok "A-запись $DOMAIN → $VPS_IP корректна"
      if [[ -z $VPS_IP6 ]]; then
        local got6; got6=$(resolve_aaaa "$DOMAIN")
        [[ -n $got6 ]] && warn "У $DOMAIN есть AAAA-запись ($got6), но IPv6 на VPS выключен — удалите AAAA у регистратора, иначе DoH в браузере может работать нестабильно"
      fi
      break
    fi
    warn "$DOMAIN сейчас указывает на: ${got:-«ничего не найдено»}  (нужно $VPS_IP)"
    hint "Без правильной A-записи Let's Encrypt не выдаст сертификат. Обновление DNS занимает от минуты до часа."
    read -r -p "  ${BLD}[Enter]${RST} — проверить снова, ${BLD}c${RST} — продолжить всё равно, ${BLD}q${RST} — выйти: " a
    case ${a,,} in c) warn "Продолжаем без подтверждённой A-записи"; break ;; q) exit 0 ;; esac
  done
  ask EMAIL "E-mail для Let's Encrypt (уведомления о сроке; можно пусто)" ""
  if [[ -n $EMAIL && ! $EMAIL =~ ^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$ ]]; then
    warn "E-mail выглядит некорректно — регистрируем без e-mail."; EMAIL=""
  fi

  section "3. Администратор AdGuard Home"
  ask ADMIN_USER "Логин" "admin"
  local p2
  while :; do
    read -r -s -p "  ${BLD}Пароль${RST} (Enter — сгенерировать): " ADMIN_PASS; echo
    if [[ -z $ADMIN_PASS ]]; then
      ADMIN_PASS=$(tr -dc 'A-Za-z0-9' </dev/urandom | head -c 16); PASS_GENERATED=1
      ok "Пароль сгенерирован (покажу в конце)"; break
    fi
    valid_password "$ADMIN_PASS" || { err "Минимум 8 символов, без пробелов, кавычек \" и обратного слэша \\."; continue; }
    read -r -s -p "  ${BLD}Повторите пароль${RST}: " p2; echo
    [[ $ADMIN_PASS == "$p2" ]] && break
    err "Пароли не совпадают."
  done

  section "4. Списки доменов"
  echo "    ${BLD}1${RST}) Готовый встроенный список (ChatGPT, Claude, Gemini, Spotify и др.)"
  echo "    ${BLD}2${RST}) Встроенный + свой hosts-файл / URL"
  echo "    ${BLD}3${RST}) Только свой hosts-файл / URL"
  local lm; ask lm "Выбор" "1"
  case $lm in
    2) LIST_MODE=both ;;
    3) LIST_MODE=own ;;
    *) LIST_MODE=builtin ;;
  esac
  if [[ $LIST_MODE != builtin ]]; then
    local src
    while :; do
      ask src "Путь к hosts-файлу, URL или «-» (вставить вручную)" ""
      fetch_hosts_source "$src" && break
      err "Не удалось прочитать источник. Проверьте путь или ссылку."
    done
  fi

  section "5. Прочее"
  ask QUERYLOG "Журнал запросов: day — 24 ч с анонимизацией, off — не вести" "day"
  [[ $QUERYLOG == off ]] || QUERYLOG=day
  if command -v ufw >/dev/null 2>&1 && ufw status 2>/dev/null | grep  'Status: active' >/dev/null; then
    confirm "Открыть порты 80, 443, 853 в UFW?" y && OPEN_UFW=1 || OPEN_UFW=0
  else
    OPEN_UFW=0
  fi
}

wizard_from_config() {
  [[ -f $CONFIG_FILE ]] || die "Файл настроек не найден: $CONFIG_FILE"
  safe_load "$CONFIG_FILE" 1 "${CONFIG_VARS[@]}"
  DOMAIN=${DOMAIN,,}
  valid_domain "$DOMAIN" || die "В $CONFIG_FILE неверный DOMAIN: «$DOMAIN»"
  if [[ -z $VPS_IP || $VPS_IP == auto ]]; then
    VPS_IP=$(detect_ip) || die "Не удалось определить IPv4 автоматически — укажите VPS_IP в файле."
  fi
  valid_ipv4 "$VPS_IP" || die "Неверный VPS_IP: $VPS_IP"
  if [[ -z $VPS_IP6 || $VPS_IP6 == none ]]; then VPS_IP6=""
  elif [[ $VPS_IP6 == auto ]]; then VPS_IP6=$(detect_ip6 || true); fi
  ADMIN_USER=${ADMIN_USER:-admin}
  if [[ -z $ADMIN_PASS ]]; then
    ADMIN_PASS=$(tr -dc 'A-Za-z0-9' </dev/urandom | head -c 16); PASS_GENERATED=1
  else
    valid_password "$ADMIN_PASS" || die "ADMIN_PASS: минимум 8 символов, без пробелов, кавычек и обратного слэша."
  fi
  LIST_MODE=${LIST_MODE:-builtin}
  case $LIST_MODE in builtin|both|own) ;; *) die "LIST_MODE: builtin | both | own" ;; esac
  if [[ $LIST_MODE != builtin ]]; then
    [[ -n $HOSTS_SRC ]] || die "Для LIST_MODE=$LIST_MODE укажите HOSTS_SRC"
    fetch_hosts_source "$HOSTS_SRC" || die "Не удалось прочитать HOSTS_SRC: $HOSTS_SRC"
  fi
  EMAIL=${EMAIL:-}
  [[ -z $EMAIL || $EMAIL =~ ^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$ ]] || die "Неверный EMAIL"
  OPEN_UFW=${OPEN_UFW:-1}; ENABLE_DOH=${ENABLE_DOH:-1}; ENABLE_HTTP=${ENABLE_HTTP:-1}
  ENABLE_MONITOR=${ENABLE_MONITOR:-1}; QUERYLOG=${QUERYLOG:-day}
  RATELIMIT=${RATELIMIT:-0}; NGINX_CONN_LIMIT=${NGINX_CONN_LIMIT:-500}
  IMG_AGH=${IMG_AGH:-adguard/adguardhome:latest}; IMG_NGINX=${IMG_NGINX:-nginx:stable-alpine}
  UPSTREAM_DNS=${UPSTREAM_DNS:-$DEFAULT_UPSTREAM_DNS}; BOOTSTRAP_DNS=${BOOTSTRAP_DNS:-1.1.1.1 8.8.8.8}
  FILTER_UPDATE_HOURS=${FILTER_UPDATE_HOURS:-24}; SYNC_MAX_SHRINK=${SYNC_MAX_SHRINK:-30}
  DOH_SECRET=${DOH_SECRET:-}; DOH_PUBLIC=${DOH_PUBLIC:-1}
  DISK_WARN_PCT=${DISK_WARN_PCT:-85}; RAM_WARN_PCT=${RAM_WARN_PCT:-90}
  TG_TOKEN=${TG_TOKEN:-}; TG_CHAT=${TG_CHAT:-}
  if [[ -n $TG_TOKEN && -z $TG_CHAT ]]; then warn "TG_TOKEN задан без TG_CHAT — бот отключён"; TG_TOKEN=""; fi
  ok "Настройки загружены из $CONFIG_FILE"
}

step_wizard() {
  mkdir -p "$BASE_DIR"; chmod 700 "$BASE_DIR"
  if ((CONFIG_MODE)); then wizard_from_config; else wizard_interactive; fi
  save_answers
  return 0
}

# ═════════════════════════ ШАГ 3: пакеты ═════════════════════════
ufw_configure() {
  ufw allow 80/tcp && ufw allow 443/tcp && ufw allow 853/tcp && ufw reject 443/udp
}

step_packages() {
  export DEBIAN_FRONTEND=noninteractive
  if command -v docker >/dev/null 2>&1; then ok "Docker уже установлен ($(docker --version | cut -d, -f1))"
  else run "Установка Docker (get.docker.com)" install_docker; fi
  run "Запуск службы Docker" systemctl enable --now docker
  if ! detect_compose; then
    run "Установка плагина Docker Compose" install_compose_plugin
    detect_compose || die "Не удалось установить Docker Compose."
  fi
  ok "Compose: ${DC[*]}"
  run "Установка certbot" apt-get -o DPkg::Lock::Timeout=180 install -y certbot
  if [[ ${OPEN_UFW:-0} == 1 ]]; then
    run "Настройка портов в UFW (TCP 80/443/853 + REJECT UDP 443)" ufw_configure
    UFW_MANAGED=1
  fi
  return 0
}

# ═════════════════════════ ШАГ 4: сертификат ═════════════════════════
# Первый выпуск — standalone (порт 80 ещё свободен). Продление — webroot через nginx: прокси не останавливаем.
issue_cert() {
  local -a args=(certonly --standalone --preferred-challenges http -d "$DOMAIN" --non-interactive --agree-tos --keep-until-expiring)
  if [[ -n $EMAIL ]]; then args+=(-m "$EMAIL"); else args+=(--register-unsafely-without-email); fi
  certbot "${args[@]}"
}

switch_renewal_to_webroot() {
  local rf="/etc/letsencrypt/renewal/$DOMAIN.conf"
  [[ -f $rf ]] || return 1
  mkdir -p "$WEBROOT/.well-known/acme-challenge"
  sed -i -e 's/^authenticator *=.*/authenticator = webroot/' "$rf"
  grep -q '^webroot_path' "$rf" || sed -i "/^\[renewalparams\]/a webroot_path = $WEBROOT" "$rf"
  grep -q '^authenticator = webroot' "$rf"
}

install_hooks() {
  mkdir -p "$HOOK_DIR"/deploy
  {
    echo '#!/bin/bash'
    echo '# ibradns: подхватить новый сертификат без остановки DNS и без обрыва соединений'
    printf 'BASE=%q\n' "$BASE_DIR"
    cat <<'EOF'
[ -f "$BASE/.env" ] || exit 0
. "$BASE/.env"
docker exec sniproxy nginx -s reload >/dev/null 2>&1 || docker restart sniproxy >/dev/null 2>&1
if [ -f "$BASE/tls.json" ] && curl -fsS -m 20 \
     -K <(printf 'user = "%s:%s"\n' "$ADMIN_USER" "$ADMIN_PASS") \
     -H 'Content-Type: application/json' -X POST --data-binary @"$BASE/tls.json" \
     http://127.0.0.1:3000/control/tls/configure >/dev/null 2>&1; then
  exit 0
fi
docker restart adguardhome >/dev/null 2>&1
exit 0
EOF
  } >"$HOOK_DIR/deploy/ibradns-reload.sh"
  # Хуки версии 2.0 останавливали прокси на время продления — больше не нужны
  rm -f "$HOOK_DIR/pre/ibradns-stop.sh" "$HOOK_DIR/post/ibradns-start.sh"
  rm -f "$HOOK_DIR"/*/smartdns-*.sh "$HOOK_DIR/deploy/restart-adguard.sh"
  chmod +x "$HOOK_DIR/deploy/ibradns-reload.sh"
}

remove_hooks() { rm -f "$HOOK_DIR"/*/ibradns-*.sh "$HOOK_DIR"/*/smartdns-*.sh "$HOOK_DIR/deploy/restart-adguard.sh"; }

check_cert_renewal() {
  if certbot renew --cert-name "$DOMAIN" --dry-run >>"$LOG" 2>&1; then
    ok "Проверка продления сертификата (dry-run) пройдена"
  else
    warn "Проверка продления сертификата (dry-run) не прошла — проверьте A-запись → $VPS_IP, порт 80/tcp и /etc/letsencrypt/renewal/$DOMAIN.conf (лог: $LOG)"
  fi
  return 0
}

step_cert() {
  FAIL_HINT="Проверьте: A-запись домена → $VPS_IP, порт 80/tcp открыт у хостера и в файрволе."
  run "Выпуск сертификата для $DOMAIN" issue_cert
  [[ -f /etc/letsencrypt/live/$DOMAIN/fullchain.pem ]] || die "Сертификат не найден после выпуска."
  switch_renewal_to_webroot && ok "Продление: webroot через nginx (без остановки прокси)" \
    || warn "Не удалось переключить продление на webroot — проверьте /etc/letsencrypt/renewal/$DOMAIN.conf"
  install_hooks
  ok "Автопродление настроено (certbot.timer + хук перезагрузки)"
  return 0
}

cert_days() {
  local end
  end=$(openssl x509 -enddate -noout -in "/etc/letsencrypt/live/$DOMAIN/fullchain.pem" 2>/dev/null | cut -d= -f2)
  [[ -n $end ]] || return 1
  echo $(( ( $(date -d "$end" +%s) - $(date +%s) ) / 86400 ))
}

# ═════════════════════════ ШАГ 5: списки доменов ═════════════════════════
# Встроенный список проксируемых доменов (только чистые записи без комментариев;
# без «тяжёлых» корней вроде .google.com, .googleapis.com, .microsoft.com, .github.com).
write_builtin_list() {
  cat <<'EOF'
.chatgpt.com
.openai.com
.oaistatic.com
.oaiusercontent.com
.sora.com
.claude.ai
.claude.com
.claude.site
.claudeusercontent.com
.anthropic.com
.gemini.google.com
.gemini.google
.bard.google.com
.geminiweb-pa.clients6.google.com
.geminiweb-pa.googleapis.com
.proactivebackend-pa.googleapis.com
.alkalimining-pa.googleapis.com
.alkalimakersuite-pa.clients6.google.com
.robinfrontend-pa.googleapis.com
.waa-pa.clients6.google.com
.jnn-pa.googleapis.com
.one.google.com
.gemini.gstatic.com
www.gstatic.com
.aistudio.google.com
.ai.google.dev
.makersuite.google.com
.generativelanguage.googleapis.com
.cloudcode-pa.googleapis.com
.notebooklm.google.com
.notebooklm.google
.notebook.google.com
.notebook.google
.notebooklm-pa.googleapis.com
.notebooklm.googleapis.com
.labstailwind.pa.googleapis.com
.tailwind-pa.googleapis.com
.labs.google
.labs.google.com
.aisandbox-pa.googleapis.com
.jules.google.com
.withgoogle.com
.deepmind.google
.grok.com
.x.ai
.perplexity.ai
.pplx.ai
.elevenlabs.io
.cursor.com
.cursor.sh
.cursorapi.com
.codeium.com
.windsurf.com
.githubcopilot.com
.jetbrains.com
.jetbrains.ai
.grazie.ai
.docker.io
hub.docker.com
production.cloudflare.docker.com
.figma.com
.copilot.microsoft.com
.copilot.cloud.microsoft
sydney.bing.com
.deepl.com
.canva.com
.canva.site
.notion.so
.notion.site
.notion.com
.notion-static.com
.miro.com
.grammarly.com
.grammarly.io
.spotify.com
.scdn.co
.spotifycdn.com
EOF
}

# Проверка на «тяжёлый» корневой домен (с поддоменами): возвращает 0 и печатает пояснение.
heavy_root_hint() { # heavy_root_hint НОРМАЛИЗОВАННАЯ_ЗАПИСЬ
  local e=$1
  [[ $e == .* ]] || return 1
  case $e in
    .google.com|.google.ru)
      echo "весь Google (Поиск, Gmail, Диск, Карты) пойдёт через VPS без HTTP/3 — берите поддомен (напр. notebook.google.com) или =google.com" ;;
    .googleapis.com)
      echo "все API Google/Android пойдут через VPS — добавляйте конкретный поддомен (напр. notebooklm-pa.googleapis.com)" ;;
    .gstatic.com)
      echo "вся статика Google пойдёт через VPS — лучше точечно =www.gstatic.com или gemini.gstatic.com" ;;
    .youtube.com|.googlevideo.com|.ytimg.com|.youtu.be)
      echo "видеотрафик быстро забьёт канал VPS (SNI-прокси работает без HTTP/3/QUIC)" ;;
    .microsoft.com|.live.com|.office.com|.office365.com|.windows.com|.windowsupdate.com|.bing.com)
      echo "трафик Windows/Office/поиска пойдёт через VPS — для Copilot достаточно copilot.microsoft.com и =sydney.bing.com" ;;
    .apple.com|.icloud.com|.mzstatic.com)
      echo "обновления iOS/macOS и трафик iCloud пойдут через VPS" ;;
    .amazon.com|.amazonaws.com|.cloudfront.net)
      echo "крупный облачный CDN — через VPS пойдёт множество сторонних сервисов" ;;
    .cloudflare.com|.akamaized.net|.akamai.net|.fastly.net|.azureedge.net|.edgesuite.net)
      echo "крупный CDN — замедлит десятки обычных сайтов" ;;
    .github.com|.githubusercontent.com)
      echo "большой объём трафика git/релизов — для Copilot достаточно githubcopilot.com" ;;
    .yandex.ru|.ya.ru|.vk.com|.vk.ru|.mail.ru|.gosuslugi.ru|.sberbank.ru|.ozon.ru|.wildberries.ru)
      echo "российский сервис — через зарубежный VPS будет тормозить или выдавать капчу/ошибки" ;;
    .telegram.org|.t.me)
      echo "Telegram работает по MTProto/IP, DNS-прокси его не ускорит" ;;
    *)
      return 1 ;;
  esac
  return 0
}

find_heavy_roots_in_list() { # печатает найденные тяжёлые корни из proxy_domains.txt
  local p="$BASE_DIR/proxy_domains.txt" d
  [[ -f $p ]] || return 0
  while IFS= read -r d; do
    [[ -n $d ]] || continue
    heavy_root_hint "$d" >/dev/null && printf '%s\n' "$d"
  done <"$p"
}

# При --upgrade дополняем существующий список недостающими служебными поддоменами
# только для тех сервисов, которые уже есть у пользователя.
sync_builtin_companions() {
  local p="$BASE_DIR/proxy_domains.txt" d added=0
  [[ -f $p ]] || return 0
  _sync_group() {
    local trigger=$1; shift
    grep -qxE "$trigger" "$p" || return 0
    for d in "$@"; do
      if ! grep -qxF -e "$d" -e ".${d#.}" "$p"; then
        echo "$d" >>"$p"
        added=$((added + 1))
      fi
    done
  }
  _sync_group '\.?gemini\.google\.com' \
    .gemini.google .bard.google.com .geminiweb-pa.clients6.google.com .geminiweb-pa.googleapis.com \
    .proactivebackend-pa.googleapis.com .alkalimining-pa.googleapis.com .alkalimakersuite-pa.clients6.google.com \
    .robinfrontend-pa.googleapis.com .waa-pa.clients6.google.com .jnn-pa.googleapis.com \
    .one.google.com .gemini.gstatic.com www.gstatic.com .cloudcode-pa.googleapis.com
  _sync_group '\.?notebooklm\.google\.com' \
    .notebooklm.google .notebook.google.com .notebook.google .labs.google.com \
    .notebooklm-pa.googleapis.com .notebooklm.googleapis.com \
    .labstailwind.pa.googleapis.com .tailwind-pa.googleapis.com .aisandbox-pa.googleapis.com
  _sync_group '\.?claude\.ai' .claude.site
  _sync_group '\.?notion\.so' .notion.site .notion.com .notion-static.com
  _sync_group '\.?copilot\.microsoft\.com' .copilot.cloud.microsoft sydney.bing.com
  _sync_group '\.?jetbrains\.ai' .grazie.ai
  unset -f _sync_group
  if ((added)); then
    dedupe_lists
    ok "Список прокси дополнен служебными доменами активных сервисов (+$added)"
  fi
}

# «P домен» — проксировать, «B домен» — блокировать.
# Домены под жёсткой блокировкой ТСПУ (instagram, facebook, rutor, ntc.party, openbittorrent) пропускаются.
parse_hosts() {
  awk '
    { sub(/\r$/, ""); sub(/#.*/, "") }
    NF < 2 { next }
    {
      ip = $1
      for (i = 2; i <= NF; i++) {
        d = tolower($i)
        if (d ~ /^(localhost|localhost\.localdomain|local|broadcasthost|ip6-.*)$/) continue
        if (length(d) > 253) continue
        n = split(d, L, ".")
        if (n < 2) continue
        bad = 0
        for (j = 1; j <= n; j++) {
          lbl = L[j]
          len = length(lbl)
          if (len < 1 || len > 63) { bad = 1; break }
          if (lbl !~ /^[a-z0-9_-]+$/) { bad = 1; break }
          if (substr(lbl, 1, 1) == "-" || substr(lbl, len, 1) == "-") { bad = 1; break }
        }
        if (bad) continue
        if (length(L[n]) < 2 || L[n] !~ /^[a-z]/) continue
        if (d ~ /(instagram\.com|facebook\.com|rutor\.|ntc\.party|openbittorrent)/) continue
        if (ip == "0.0.0.0" || ip == "127.0.0.1" || ip == "::" || ip == "::1") print "B " d
        else if (ip ~ /^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$/) print "P " d
      }
    }' "$1"
}

dedupe_lists() {
  local p="$BASE_DIR/proxy_domains.txt" b="$BASE_DIR/block_domains.txt"
  [[ -f $p ]] || : >"$p"
  [[ -f $b ]] || : >"$b"
  # «example.com» избыточен рядом с «.example.com» — убираем
  sort -u "$p" | awk 'NF{a[$0]=1;l[++n]=$0} END{for(i=1;i<=n;i++){d=l[i]; if(d!~/^\./ && ("."d) in a) continue; print d}}' >"$p.new" && mv "$p.new" "$p"
  sort -u "$b" | awk 'NF' >"$b.new" && mv "$b.new" "$b"
}

snapshot_lists() {
  local dst=$1
  rm -rf "$dst" && mkdir -p "$dst"
  local f
  for f in proxy_domains.txt block_domains.txt proxy_domains.src block_domains.src sources.conf; do
    [[ -f $BASE_DIR/$f ]] && cp -a "$BASE_DIR/$f" "$dst/$f"
  done
  [[ -f $BASE_DIR/nginx/allowed_domains.map ]] && cp -a "$BASE_DIR/nginx/allowed_domains.map" "$dst/allowed_domains.map"
  return 0
}

restore_lists() {
  local src=$1 f
  for f in proxy_domains.txt block_domains.txt proxy_domains.src block_domains.src sources.conf; do
    if [[ -f $src/$f ]]; then
      cp -a "$src/$f" "$BASE_DIR/$f.rest" && mv "$BASE_DIR/$f.rest" "$BASE_DIR/$f"
    fi
  done
  if [[ -f $src/allowed_domains.map && -d $BASE_DIR/nginx ]]; then
    cat "$src/allowed_domains.map" >"$BASE_DIR/nginx/allowed_domains.map"
  fi
  return 0
}

src_attr_add() { # src_attr_add ФАЙЛ ДОМЕН ID
  local f=$1 d=$2 id=$3
  mkdir -p "$(dirname "$f")"
  [[ -f $f ]] || : >"$f"
  awk -F'\t' -v d="$d" -v id="$id" '$1==d && $2==id {found=1} END{exit !found}' "$f" 2>/dev/null && return 0
  printf '%s\t%s\n' "$d" "$id" >>"$f"
}

src_attr_del_domain() { # src_attr_del_domain ФАЙЛ БАЗА
  local f=$1 base=$2
  [[ -f $f ]] || return 0
  awk -F'\t' -v a="$base" -v b=".$base" '$1!=a && $1!=b' "$f" >"$f.new" && mv "$f.new" "$f"
}

merge_hosts_file() { # merge_hosts_file файл
  parse_hosts "$1" >"$WORK/parsed.txt"
  awk '$1=="P"{print $2}' "$WORK/parsed.txt" >>"$BASE_DIR/proxy_domains.txt"
  awk '$1=="B"{print $2}' "$WORK/parsed.txt" >>"$BASE_DIR/block_domains.txt"
  dedupe_lists
}

pick_test_domain() {
  if grep -qx '\.chatgpt\.com' "$BASE_DIR/proxy_domains.txt" 2>/dev/null; then TEST_DOMAIN="chatgpt.com"
  else TEST_DOMAIN=$(head -n1 "$BASE_DIR/proxy_domains.txt" 2>/dev/null | sed 's/^\.//'); fi
}

# Карта белого списка для nginx. Домен самого DoH-сервера исключаем: он маршрутизируется отдельно.
gen_nginx_map() {
  local out=${1:-"$BASE_DIR/nginx/allowed_domains.map"}
  mkdir -p "$(dirname "$out")"
  awk -v dom="$DOMAIN" 'NF { base=$0; sub(/^\./, "", base); if (base == dom) next; print $0, "1;" }' \
    "$BASE_DIR/proxy_domains.txt" >"$out"
}

gen_doh_token() { tr -dc 'a-z0-9' </dev/urandom | head -c 16; }

doh_url() { # doh_url [ТОКЕН]
  local tok=${1:-${DOH_SECRET:-}}
  if [[ -n $tok ]]; then printf 'https://%s/%s/dns-query' "$DOMAIN" "$tok"
  else printf 'https://%s/dns-query' "$DOMAIN"; fi
}

xml_escape() {
  printf '%s' "$1" | sed 's/&/\&amp;/g; s/</\&lt;/g; s/>/\&gt;/g; s/"/\&quot;/g'
}

html_escape() {
  printf '%s' "$1" | sed 's/&/\&amp;/g; s/</\&lt;/g; s/>/\&gt;/g'
}

translit_ru() {
  local s=${1,,}
  s=${s//а/a}; s=${s//б/b}; s=${s//в/v}; s=${s//г/g}; s=${s//д/d}; s=${s//е/e}; s=${s//ё/e}
  s=${s//ж/zh}; s=${s//з/z}; s=${s//и/i}; s=${s//й/y}; s=${s//к/k}; s=${s//л/l}; s=${s//м/m}
  s=${s//н/n}; s=${s//о/o}; s=${s//п/p}; s=${s//р/r}; s=${s//с/s}; s=${s//т/t}; s=${s//у/u}
  s=${s//ф/f}; s=${s//х/h}; s=${s//ц/ts}; s=${s//ч/ch}; s=${s//ш/sh}; s=${s//щ/sch}
  s=${s//ъ/}; s=${s//ы/y}; s=${s//ь/}; s=${s//э/e}; s=${s//ю/yu}; s=${s//я/ya}
  printf '%s' "$s"
}

valid_client_id() { [[ $1 =~ ^[a-z0-9]([a-z0-9-]{0,62}[a-z0-9])?$ ]]; }

client_slug() {
  local s tok=${2:-}
  s=$(translit_ru "$1")
  s=$(printf '%s' "$s" | tr -cs 'a-z0-9-' '-' | sed 's/^-*//; s/-*$//')
  s=${s:0:28}
  s=$(printf '%s' "$s" | sed 's/-*$//')
  if [[ -n $s ]]; then printf '%s' "$s"
  elif [[ -n $tok ]]; then printf 'c-%s' "${tok:0:8}"
  else printf 'client'; fi
}

win11_ps_cmd() { # win11_ps_cmd DOH_URL
  local u=$1
  printf "\$ip='%s'; \$u='%s'; Remove-DnsClientDohServerAddress \$ip -EA 0; Add-DnsClientDohServerAddress \$ip -DohTemplate \$u -AllowFallbackToUdp \$false -AutoUpgrade \$true; Get-NetAdapter | Where-Object Status -eq Up | Set-DnsClientServerAddress -ServerAddresses \$ip" "$VPS_IP" "$u"
}

gen_doh_map() { # gen_doh_map [ПУТЬ_ВЫВОДА] — формат «ТОКЕН ClientID;» для AdGuard /dns-query/<ClientID>
  local out=${1:-"$BASE_DIR/nginx/doh_tokens.map"} now
  now=$(date +%s)
  mkdir -p "$(dirname "$out")"
  {
    [[ -n ${DOH_SECRET:-} && $DOH_SECRET =~ ^[A-Za-z0-9_-]{8,64}$ ]] && printf '%s owner;\n' "$DOH_SECRET"
    if [[ -f $DOH_CLIENTS_FILE ]]; then
      local tok name exp cid
      while IFS=$'\t' read -r tok name _ exp cid; do
        [[ -n $tok && $tok =~ ^[A-Za-z0-9_-]{8,64}$ ]] || continue
        if [[ ${exp:-0} =~ ^[0-9]+$ && ${exp:-0} -gt 0 && ${exp:-0} -le now ]]; then
          continue
        fi
        if ! valid_client_id "${cid:-}"; then
          cid=$(client_slug "$name" "$tok")
          [[ $cid == owner ]] && cid="c-owner-${tok:0:4}"
        fi
        printf '%s %s;\n' "$tok" "$cid"
      done <"$DOH_CLIENTS_FILE"
    fi
  } | awk '!seen[$1]++' >"$out"
  chmod 644 "$out"
}

step_lists() {
  mkdir -p "$BASE_DIR"/{adguard/work,adguard/conf,nginx,profiles,webroot/.well-known/acme-challenge}
  : >"$BASE_DIR/proxy_domains.txt"; : >"$BASE_DIR/block_domains.txt"
  [[ $LIST_MODE != own ]] && write_builtin_list >>"$BASE_DIR/proxy_domains.txt"
  [[ $LIST_MODE != builtin ]] && merge_hosts_file "$HOSTS_SRC"
  dedupe_lists

  local n b
  n=$(wc -l <"$BASE_DIR/proxy_domains.txt"); b=$(wc -l <"$BASE_DIR/block_domains.txt")
  ((n > 0)) || die "Список проксируемых доменов пуст."
  gen_nginx_map; gen_doh_map; pick_test_domain
  ok "Проксируемых записей: $n"
  ((b > 0)) && ok "Блокируемых доменов (реклама/логгеры): $b"
  info "Списки: $BASE_DIR/proxy_domains.txt, block_domains.txt"
  return 0
}

# ═════════════════════════ ШАГ 6: контейнеры ═════════════════════════
# Конфиги генерируются из текущих переменных; VPS_IP6 пуст → IPv6 не слушаем и не публикуем.
write_nginx_conf() {
  local f="$BASE_DIR/nginx/nginx.conf" conn_lim="${NGINX_CONN_LIMIT:-500}"
  [[ $conn_lim =~ ^[0-9]+$ && $conn_lim -gt 0 ]] || conn_lim=500
  mkdir -p "$BASE_DIR/nginx"
  {
    cat <<'EOF'
user nginx;
worker_processes auto;
error_log /var/log/nginx/error.log warn;
pid /var/run/nginx.pid;

events { worker_connections 4096; }

http {
    access_log off;
    server_tokens off;
    map_hash_max_size 8192;
    map_hash_bucket_size 128;
EOF
    if ((ENABLE_DOH)); then
      cat <<'EOF'

    map $doh_tok $doh_cid {
        default "";
        include /etc/nginx/doh_tokens.map;
    }

    # DoH: TLS терминируется здесь; /<токен>/dns-query проксируется в AdGuard с ClientID (/dns-query/<имя>).
    # Внутренний хоп обязателен: иначе панель AdGuard отвечала бы на том же HTTPS-порту.
    server {
        listen 127.0.0.1:8444 ssl;
        http2 on;
        server_name __DOMAIN__;
        ssl_certificate     /etc/letsencrypt/live/__DOMAIN__/fullchain.pem;
        ssl_certificate_key /etc/letsencrypt/live/__DOMAIN__/privkey.pem;
        ssl_protocols TLSv1.2 TLSv1.3;
        location ~ "^/([A-Za-z0-9_-]{8,64})/dns-query(/|$)" {
            set $doh_tok $1;
            if ($doh_cid = "") { return 404; }
            resolver 127.0.0.11 valid=10s ipv6=off;
            set $ag_upstream "adguardhome:1443";
            proxy_pass https://$ag_upstream/dns-query/$doh_cid$is_args$args;
            proxy_ssl_verify off;
            proxy_ssl_server_name on;
            proxy_ssl_name __DOMAIN__;
            proxy_http_version 1.1;
            proxy_set_header Host $host;
            proxy_set_header X-Real-IP $remote_addr;
            proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
            proxy_set_header Connection "";
            proxy_read_timeout 15s;
        }
EOF
      if (( ${DOH_PUBLIC:-1} )); then
        cat <<'EOF'
        location ~ ^/dns-query(/|$) {
            resolver 127.0.0.11 valid=10s ipv6=off;
            set $ag_upstream "adguardhome:1443";
            proxy_pass https://$ag_upstream;
            proxy_ssl_verify off;
            proxy_ssl_server_name on;
            proxy_ssl_name __DOMAIN__;
            proxy_http_version 1.1;
            proxy_set_header Host $host;
            proxy_set_header X-Real-IP $remote_addr;
            proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
            proxy_set_header Connection "";
            proxy_read_timeout 15s;
        }
EOF
      fi
      cat <<'EOF'
        location / { return 404; }
    }
EOF
    fi
    cat <<'EOF'

    # HTTP (порт 80): ACME-проверки Let's Encrypt через webroot — продление без остановки прокси.
EOF
    if ((ENABLE_HTTP)); then
      cat <<'EOF'
    resolver 1.1.1.1 8.8.8.8 valid=300s ipv6=off;
    map $host $is_allowed_host {
        hostnames;
        default 0;
        include /etc/nginx/allowed_domains.map;
    }
EOF
    fi
    cat <<'EOF'
    server {
        listen 80 default_server;
EOF
    if [[ -n $VPS_IP6 ]]; then echo "        listen [::]:80 default_server;"; fi
    cat <<'EOF'
        location ^~ /.well-known/acme-challenge/ {
            root /var/www/ibradns;
            default_type text/plain;
        }
EOF
    if ((ENABLE_HTTP)); then
      cat <<'EOF'
        location / {
            if ($is_allowed_host = 0) { return 444; }
            proxy_pass http://$host$request_uri;
            proxy_http_version 1.1;
            proxy_set_header Host $host;
            proxy_set_header Connection "";
        }
EOF
    else
      echo "        location / { return 444; }"
    fi
    echo "    }"
    echo "}"

    cat <<'EOF'

stream {
    resolver 1.1.1.1 8.8.8.8 valid=300s ipv6=off;
    resolver_timeout 5s;
    map_hash_max_size 8192;
    map_hash_bucket_size 128;
    limit_conn_zone $binary_remote_addr zone=perip:10m;

    # Один шаг маршрутизации по SNI, без промежуточного хопа на loopback:
    #   DoH-домен → внутренний TLS-хоп; домен из белого списка → напрямую; всё остальное → сброс
    map $ssl_preread_server_name $route {
        hostnames;
        default 0;
EOF
    if ((ENABLE_DOH)); then echo "        __DOMAIN__ doh;"; fi
    cat <<'EOF'
        include /etc/nginx/allowed_domains.map;
    }
    map $route $backend {
        1 $ssl_preread_server_name:443;
        0 127.0.0.1:9;
EOF
    if ((ENABLE_DOH)); then echo "        doh 127.0.0.1:8444;"; fi
    cat <<'EOF'
    }

    server {
        listen 443;
EOF
    if [[ -n $VPS_IP6 ]]; then echo "        listen [::]:443;"; fi
    cat <<EOF
        ssl_preread on;
        limit_conn perip $conn_lim;
        proxy_pass \$backend;
        proxy_connect_timeout 10s;
        proxy_timeout 300s;
        proxy_socket_keepalive on;
        tcp_nodelay on;
    }
EOF
    if [[ -n $VPS_IP6 ]]; then
      cat <<'EOF'

    # DoT по IPv6: AdGuard слушает 853 только на IPv4, поэтому проксируем внутри Docker-сети
    map $server_port $adguard_dot {
        default adguardhome:853;
    }
    server {
        listen [::]:853;
        resolver 127.0.0.11 valid=10s ipv6=off;
        proxy_pass $adguard_dot;
        proxy_connect_timeout 5s;
        proxy_timeout 300s;
    }
EOF
    fi
    echo "}"
  } | sed "s/__DOMAIN__/$DOMAIN/g" >"$f"
}

write_compose() {
  mkdir -p "$WEBROOT/.well-known/acme-challenge"
  {
    cat <<EOF
services:
  adguardhome:
    image: $IMG_AGH
    container_name: adguardhome
    restart: unless-stopped
    logging:
      driver: json-file
      options:
        max-size: "10m"
        max-file: "3"
    ports:
      - "853:853/tcp"                 # DNS-over-TLS — единственный DNS-порт наружу
      - "127.0.0.1:53:53/tcp"         # только локальные проверки
      - "127.0.0.1:53:53/udp"
      - "127.0.0.1:3000:3000/tcp"     # панель — только через SSH-туннель
    volumes:
      - ./adguard/work:/opt/adguardhome/work
      - ./adguard/conf:/opt/adguardhome/conf
      - /etc/letsencrypt/live:/etc/letsencrypt/live:ro
      - /etc/letsencrypt/archive:/etc/letsencrypt/archive:ro

  sniproxy:
    image: $IMG_NGINX
    container_name: sniproxy
    restart: unless-stopped
    depends_on:
      - adguardhome
    logging:
      driver: json-file
      options:
        max-size: "10m"
        max-file: "3"
    ports:
      - "443:443/tcp"
      - "80:80/tcp"
EOF
    if [[ -n $VPS_IP6 ]]; then
      cat <<'EOF'
      - "[::]:443:443/tcp"
      - "[::]:80:80/tcp"
      - "[::]:853:853/tcp"
EOF
    fi
    cat <<'EOF'
    volumes:
      - ./nginx/nginx.conf:/etc/nginx/nginx.conf:ro
      - ./nginx/allowed_domains.map:/etc/nginx/allowed_domains.map:ro
      - ./nginx/doh_tokens.map:/etc/nginx/doh_tokens.map:ro
      - ./webroot:/var/www/ibradns:ro
      - /etc/letsencrypt/live:/etc/letsencrypt/live:ro
      - /etc/letsencrypt/archive:/etc/letsencrypt/archive:ro
EOF
  } >"$BASE_DIR/docker-compose.yml"
}

nginx_test() { # nginx_test [allowed_map] [doh_map] [nginx_conf]
  local map_file=${1:-"$BASE_DIR/nginx/allowed_domains.map"}
  local doh_map=${2:-"$BASE_DIR/nginx/doh_tokens.map"}
  local ng_conf=${3:-"$BASE_DIR/nginx/nginx.conf"}
  [[ -f $doh_map ]] || gen_doh_map "$doh_map"
  docker run --rm \
    -v "$ng_conf:/etc/nginx/nginx.conf:ro" \
    -v "$map_file:/etc/nginx/allowed_domains.map:ro" \
    -v "$doh_map:/etc/nginx/doh_tokens.map:ro" \
    -v /etc/letsencrypt/live:/etc/letsencrypt/live:ro \
    -v /etc/letsencrypt/archive:/etc/letsencrypt/archive:ro \
    "$IMG_NGINX" nginx -t
}

# ── IPv6: включаем только если работает end-to-end ──
ipv6_publish_ok() { # Docker умеет публиковать порты на [::]?
  docker rm -f ibradns-v6probe >/dev/null 2>&1
  docker run -d --rm --name ibradns-v6probe -p "[::]:65080:80" "$IMG_NGINX" >/dev/null 2>&1 || return 1
  sleep 3
  local c
  c=$(curl -g -6 -s -o /dev/null -m 5 -w '%{http_code}' 'http://[::1]:65080/')
  docker rm -f ibradns-v6probe >/dev/null 2>&1
  [[ $c == 200 ]]
}
ipv6_e2e_ok() { tls_probe "$VPS_IP6" 443 "$TEST_DOMAIN"; }
dot6_ok()     { tls_probe "$VPS_IP6" 853 "$DOMAIN"; }
set_ipv6() { # set_ipv6 АДРЕС|"" — сохранить и перегенерировать конфиги
  VPS_IP6=$1
  save_env
  write_nginx_conf
  write_compose
}

step_containers() {
  need_docker
  [[ -f $BASE_DIR/nginx/doh_tokens.map ]] || gen_doh_map
  write_nginx_conf; write_compose
  ok "Созданы nginx.conf и docker-compose.yml в $BASE_DIR"
  run "Скачивание образов Docker" compose_pull
  if [[ -n $VPS_IP6 ]]; then
    if ipv6_publish_ok; then ok "Docker публикует порты на IPv6"
    else warn "Docker не публикует порты на IPv6 — работаем только по IPv4"; set_ipv6 ""; fi
  fi
  run "Проверка конфигурации Nginx" nginx_test
  run "Запуск adguardhome и sniproxy" compose_up
  sleep 3
  local n
  for n in adguardhome sniproxy; do
    [[ $(docker inspect -f '{{.State.Running}}' "$n" 2>/dev/null) == "true" ]] \
      && ok "Контейнер $n запущен" || die "Контейнер $n не запустился (docker logs $n)"
  done
  if [[ -n $VPS_IP6 ]]; then
    if wait_for ipv6_e2e_ok; then ok "IPv6: прокси принимает соединения по v6"
    else
      warn "IPv6 не работает end-to-end — отключаю его, работаем по IPv4"
      set_ipv6 ""; run "Пересоздание прокси без IPv6" compose_up
    fi
  fi
  return 0
}

# ═════════════════════════ ШАГ 7: AdGuard Home ═════════════════════════
AG_CODE=""; AG_BODY=""
ag_call() { # ag_call МЕТОД ПУТЬ [файл-с-JSON]
  local method=$1 path=$2 file=${3:-} out
  local -a args=(-sS -m 60 -X "$method" -H 'Content-Type: application/json' -w $'\n%{http_code}')
  [[ -f $AUTH_FILE ]] && args+=(-K "$AUTH_FILE")
  [[ -n $file ]] && args+=(--data-binary "@$file")
  out=$(curl "${args[@]}" "$AG_URL$path" 2>>"$LOG") || { AG_CODE=000; AG_BODY=""; return 1; }
  AG_CODE=${out##*$'\n'}; AG_BODY=${out%$'\n'*}
  [[ $AG_CODE == 2* ]]
}

write_auth() { printf 'user = "%s:%s"\n' "$ADMIN_USER" "$ADMIN_PASS" >"$AUTH_FILE"; chmod 600 "$AUTH_FILE"; }

wait_ag_fresh() {
  local i code
  for i in $(seq 1 60); do
    code=$(curl -s -o /dev/null -m 3 -w '%{http_code}' "$AG_URL/control/install/get_addresses")
    [[ $code == 200 ]] && return 0; sleep 1
  done
  return 1
}
wait_ag_auth() { local i; for i in $(seq 1 60); do ag_call GET /control/status && return 0; sleep 1; done; return 1; }

ag_install() {
  local f="$WORK/install.json"
  jq -n --arg u "$ADMIN_USER" --arg p "$ADMIN_PASS" \
    '{web:{ip:"0.0.0.0",port:3000},dns:{ip:"0.0.0.0",port:53},username:$u,password:$p}' >"$f"
  ag_call POST /control/install/configure "$f" && return 0
  jq -n --arg u "$ADMIN_USER" --arg p "$ADMIN_PASS" \
    '{web:{ip:["0.0.0.0"],port:3000},dns:{ip:["0.0.0.0"],port:53},username:$u,password:$p}' >"$f"
  ag_call POST /control/install/configure "$f"
}

ag_tls() {
  local f="$WORK/tls.json" doh=false port_https=0
  if ((ENABLE_DOH)); then doh=true; port_https=1443; fi
  jq -n --arg d "$DOMAIN" --argjson doh "$doh" --argjson ph "$port_https" \
        --arg c "/etc/letsencrypt/live/$DOMAIN/fullchain.pem" \
        --arg k "/etc/letsencrypt/live/$DOMAIN/privkey.pem" \
    '{enabled:true, server_name:$d, force_https:false,
      port_https:$ph, port_dns_over_tls:853, port_dns_over_quic:0,
      certificate_chain:"", private_key:"", certificate_path:$c, private_key_path:$k,
      serve_plain_dns:true, allow_unencrypted_doh:$doh}' >"$f"
  # tls.json без секретов: по нему хук продления перенастраивает AdGuard на новый сертификат
  cp "$f" "$BASE_DIR/tls.json"; chmod 600 "$BASE_DIR/tls.json"
  ag_call POST /control/tls/configure "$f" || return 1
  [[ $(jq -r 'if has("valid_pair") then .valid_pair else .valid_cert end' <<<"$AG_BODY" 2>/dev/null) == "true" ]]
}

ag_call_fallback() { # ag_call_fallback МЕТОД ФАЙЛ ПУТЬ1 [ПУТЬ2…]
  local method=$1 file=$2 path
  shift 2
  for path in "$@"; do
    ag_call "$method" "$path" "$file" && return 0
    [[ $AG_CODE == 404 ]] || return 1
  done
  return 1
}

ag_dns_config() { # ag_dns_config [upgrade]
  local mode=${1:-install} f="$WORK/dns.json" rl="${RATELIMIT:-0}"
  [[ $rl =~ ^[0-9]+$ ]] || rl=0
  local has_wl=0 info_json=""
  if ag_call GET /control/dns_info; then
    info_json=$AG_BODY
    jq -e 'has("ratelimit_whitelist")' <<<"$info_json" >/dev/null 2>&1 && has_wl=1
    if [[ $mode == upgrade ]]; then
      local cur_up def_up
      local -a def_arr=()
      read -ra def_arr <<<"$DEFAULT_UPSTREAM_DNS"
      cur_up=$(jq -r '(.upstream_dns // []) | sort | join(" ")' <<<"$info_json" 2>/dev/null)
      def_up=$(printf '%s\n' "${def_arr[@]}" | sort | paste -sd' ' -)
      if [[ -n $cur_up && $cur_up != "$def_up" ]]; then
        info "Ваши upstream-серверы сохранены"
        return 0
      fi
    fi
  fi
  local -a up_arr=() bs_arr=()
  read -ra up_arr <<<"${UPSTREAM_DNS:-$DEFAULT_UPSTREAM_DNS}"
  read -ra bs_arr <<<"${BOOTSTRAP_DNS:-1.1.1.1 8.8.8.8}"
  local up_json bs_json
  up_json=$(printf '%s\n' "${up_arr[@]}" | jq -R . | jq -s .)
  bs_json=$(printf '%s\n' "${bs_arr[@]}" | jq -R . | jq -s .)
  if ((rl > 0 && has_wl)); then
    local gw sni_ip wl_json
    gw=$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.Gateway}}{{end}}' adguardhome 2>/dev/null)
    sni_ip=$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' sniproxy 2>/dev/null)
    wl_json=$(printf '%s\n' "127.0.0.1" "$gw" "$sni_ip" | awk 'NF && !seen[$0]++' | jq -R . | jq -s .)
    jq -n --argjson up "$up_json" --argjson bs "$bs_json" --argjson rl "$rl" --argjson wl "$wl_json" \
      '{upstream_dns:$up, bootstrap_dns:$bs, upstream_mode:"parallel",
        cache_optimistic:true, ratelimit:$rl, ratelimit_whitelist:$wl}' >"$f"
  else
    jq -n --argjson up "$up_json" --argjson bs "$bs_json" --argjson rl "$rl" \
      '{upstream_dns:$up, bootstrap_dns:$bs, upstream_mode:"parallel",
        cache_optimistic:true, ratelimit:$rl}' >"$f"
  fi
  ag_call POST /control/dns_config "$f"
}

# Безопасное обновление только ratelimit + ratelimit_whitelist (сохраняет пользовательские upstream)
ag_apply_ratelimit() { # ag_apply_ratelimit N
  local rl=$1 f="$WORK/dns_rl.json" has_wl=0
  [[ $rl =~ ^[0-9]+$ ]] || return 1
  ag_call GET /control/dns_info || return 1
  jq -e 'has("ratelimit_whitelist")' <<<"$AG_BODY" >/dev/null 2>&1 && has_wl=1
  if ((rl > 0 && has_wl)); then
    local gw sni_ip wl_json
    gw=$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.Gateway}}{{end}}' adguardhome 2>/dev/null)
    sni_ip=$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' sniproxy 2>/dev/null)
    wl_json=$(printf '%s\n' "127.0.0.1" "::1" "$gw" "$sni_ip" | awk 'NF && !seen[$0]++' | jq -R . | jq -s .)
    jq -n --argjson rl "$rl" --argjson wl "$wl_json" '{ratelimit:$rl, ratelimit_whitelist:$wl}' >"$f"
  elif ((has_wl)); then
    jq -n --argjson rl "$rl" '{ratelimit:$rl, ratelimit_whitelist:[]}' >"$f"
  else
    jq -n --argjson rl "$rl" '{ratelimit:$rl}' >"$f"
  fi
  ag_call POST /control/dns_config "$f"
}

# Фича A: настройка интервала автообновления подписок AdGuard (с запасным путём на 404)
ag_filtering_config() {
  local hrs="${FILTER_UPDATE_HOURS:-24}" f="$WORK/filt_cfg.json"
  [[ $hrs =~ ^[0-9]+$ ]] || hrs=24
  jq -n --argjson i "$hrs" '{enabled:true, interval:$i}' >"$f"
  ag_call_fallback POST "$f" /control/filtering/config /control/filtering/set_config /control/filtering_config
}

ag_filtering_add_url() { # ag_filtering_add_url URL ИМЯ
  local url=$1 name=$2 f="$WORK/filt_add.json"
  jq -n --arg n "$name" --arg u "$url" '{name:$n, url:$u, whitelist:false}' >"$f"
  ag_call_fallback POST "$f" /control/filtering/add_url /control/filtering/add_filter
}

ag_filtering_remove_url() { # ag_filtering_remove_url URL
  local url=$1 f="$WORK/filt_rm.json"
  jq -n --arg u "$url" '{url:$u, whitelist:false}' >"$f"
  ag_call_fallback POST "$f" /control/filtering/remove_url /control/filtering/remove_filter
}

ag_filtering_refresh() {
  local f="$WORK/filt_ref.json"
  printf '{"whitelist":false}\n' >"$f"
  if ag_call_fallback POST "$f" /control/filtering/refresh /control/filtering/refresh_filters; then
    return 0
  fi
  # Старые версии могли принимать пустой объект без whitelist
  if [[ $AG_CODE == 400 ]]; then
    printf '{}\n' >"$f"
    ag_call_fallback POST "$f" /control/filtering/refresh /control/filtering/refresh_filters
    return $?
  fi
  return 1
}

# Журнал запросов и статистика: новые версии принимают миллисекунды, старые — дни
ag_privacy() {
  local kind path interval f="$WORK/priv.json" en=true okc=0
  [[ $QUERYLOG == off ]] && en=false
  for kind in querylog stats; do
    local -a paths
    if [[ $kind == querylog ]]; then paths=(/control/querylog/config/update /control/querylog_config)
    else paths=(/control/stats/config/update /control/stats_config); fi
    for path in "${paths[@]}"; do
      for interval in 86400000 1; do
        if [[ $kind == querylog ]]; then
          jq -n --argjson e "$en" --argjson i "$interval" '{enabled:$e,interval:$i,anonymize_client_ip:true}' >"$f"
        else
          jq -n --argjson e "$en" --argjson i "$interval" '{enabled:$e,interval:$i}' >"$f"
        fi
        ag_call POST "$path" "$f" && { okc=$((okc + 1)); continue 3; }
        [[ $AG_CODE == 404 ]] && continue 2
      done
    done
  done
  ((okc == 2))
}

# ── DNS-правила и блокировки: ОДИН вызов /control/filtering/set_rules ──
# Перезаписи теперь живут в правилах $dnsrewrite. Их можно применить одним запросом,
# а не по одному вызову на домен (раньше на 2000 доменов уходили минуты).
build_rules() {
  # Исключения ТСПУ: подписки на блок-листы обходят parse_hosts, поэтому защищаем домены правилами @@
  cat <<'EOF'
@@||instagram.com^
@@||facebook.com^
@@||ntc.party^
@@||rutor.info^
@@||rutor.is^
@@||rutor.org^
@@||openbittorrent.com^
@@/rutor\./
@@/openbittorrent/
EOF
  local d base pat
  while IFS= read -r d; do
    [[ -n $d ]] || continue
    if [[ $d == .* ]]; then base=${d#.}; pat="||$base^"; else base=$d; pat="|$base^"; fi
    [[ $base == "$DOMAIN" ]] && continue
    # @@ без $dnsrewrite снимает блокировку из подписок AdGuard, но НЕ отменяет $dnsrewrite ниже
    printf '@@%s\n' "$pat"
    printf '%s$dnstype=A,dnsrewrite=%s\n' "$pat" "$VPS_IP"
    if [[ -n $VPS_IP6 ]]; then
      printf '%s$dnstype=AAAA,dnsrewrite=%s\n' "$pat" "$VPS_IP6"
    else
      printf '%s$dnstype=AAAA,dnsrewrite=NOERROR\n' "$pat"   # без IPv6 — пустой AAAA, клиент не уходит в обход
    fi
    # Пустой NOERROR на HTTPS (Type 65) и SVCB (Type 64): убирает alpn="h3", ipv4hint/ipv6hint и ECH
    printf '%s$dnstype=HTTPS|SVCB,dnsrewrite=NOERROR\n' "$pat"
  done <"$BASE_DIR/proxy_domains.txt"
}

sync_rules() {
  local ours="$VPS_IP ${VPS_IP6:-} ${EXTRA_OURS:-}"
  local -A P=()
  local e d ans n_del=0 nd nb
  while read -r e; do [[ -n $e ]] && P[${e#.}]=1; done <"$BASE_DIR/proxy_domains.txt"

  # 1) миграция с версии 2.0: старые UI-перезаписи для наших доменов переносим в правила
  if ag_call GET /control/rewrite/list; then
    while IFS=$'\t' read -r d ans; do
      [[ -n $d && -n $ans ]] || continue
      if rw_is_ours "$d" "$ans"; then
        jq -nc --arg d "$d" --arg a "$ans" '{domain:$d,answer:$a}' >"$WORK/rwdel.json"
        ag_call POST /control/rewrite/delete "$WORK/rwdel.json" && n_del=$((n_del + 1))
      fi
    done < <(jq -r '.[]? | [.domain, .answer] | @tsv' <<<"$AG_BODY")
  else
    warn "Не удалось прочитать DNS-перезаписи AdGuard (HTTP $AG_CODE)"
  fi

  # 2) пользовательские правила сохраняем, блок ibradns пересобираем
  ag_call GET /control/filtering/status || { warn "Не удалось прочитать правила фильтрации (HTTP $AG_CODE)"; return 1; }
  jq -r '.user_rules[]?' <<<"$AG_BODY" \
    | awk '/^! >>> (ibradns|smartdns)/{skip=1; next} /^! <<< (ibradns|smartdns)/{skip=0; next} !skip' >"$WORK/rules_keep.txt"
  {
    cat "$WORK/rules_keep.txt"
    echo "! >>> ibradns (автоматически, не править)"
    build_rules
    awk '{print "||" $1 "^"}' "$BASE_DIR/block_domains.txt"
    echo "! <<< ibradns"
  } | awk 'NF' >"$WORK/rules_new.txt"

  jq -Rs '{rules: (split("\n") | map(select(length > 0)))}' "$WORK/rules_new.txt" >"$WORK/rules.json"
  nd=$(wc -l <"$BASE_DIR/proxy_domains.txt"); nb=$(wc -l <"$BASE_DIR/block_domains.txt")
  if ag_call POST /control/filtering/set_rules "$WORK/rules.json"; then
    ag_call POST /control/cache_clear || true
    local extra=""; ((n_del)) && extra=", перенесено из старых перезаписей: $n_del"
    ok "Правила AdGuard применены (кэш сброшен): проксируемых записей $nd, блокировок $nb$extra"
  else
    warn "Не удалось применить правила AdGuard (HTTP $AG_CODE) — см. $LOG"
    printf '%s\n' "$AG_BODY" >>"$LOG"
    return 1
  fi
}

# Старая UI-перезапись считается нашей, если ведёт на наш IP,
# либо это AAAA-адрес (IPv6) для проксируемого домена или его поддомена.
rw_is_ours() {
  local b=$1 a=$2
  [[ " $ours " == *" $a "* ]] && return 0
  [[ $a == *:* ]] || return 1
  while :; do
    [[ -n ${P[$b]:-} ]] && return 0
    [[ $b == *.* ]] || return 1
    b=${b#*.}
  done
}

step_adguard() {
  write_auth
  if ag_call GET /control/status; then
    info "AdGuard Home уже настроен — пропускаю первичную установку"
  else
    run "Ожидание первого запуска AdGuard Home" wait_ag_fresh
    ag_install || die "Первичная настройка AdGuard Home не удалась (HTTP $AG_CODE). Лог: $LOG"
    ok "Первичная настройка выполнена, администратор: $ADMIN_USER"
    run "Ожидание перезапуска AdGuard Home" wait_ag_auth
  fi

  if ag_tls; then ok "DNS-over-TLS включён на 853/tcp, сертификат валиден$( ((ENABLE_DOH)) && echo ', DoH включён (внутренний порт 1443)' )"
  else printf '%s\n' "$AG_BODY" >>"$LOG"; die "AdGuard Home не принял сертификат (HTTP $AG_CODE). Лог: $LOG"; fi

  if [[ -n $VPS_IP6 ]]; then
    if wait_for dot6_ok; then ok "IPv6: DoT на [$VPS_IP6]:853 работает"
    else
      warn "DoT по IPv6 не отвечает — отключаю IPv6, работаем по IPv4"
      set_ipv6 ""; run "Пересоздание прокси без IPv6" compose_up
    fi
  fi

  ag_dns_config && ok "Upstream: Cloudflare + Google (DoH), параллельные запросы, оптимистичный кэш" \
                || warn "Не удалось применить DNS-настройки (HTTP $AG_CODE)"
  ag_filtering_config || warn "Не удалось задать интервал обновления подписок (HTTP $AG_CODE)"
  ag_privacy && ok "Приватность: $( [[ $QUERYLOG == off ]] && echo 'журнал запросов выключен' || echo 'журнал 24 ч, IP клиентов анонимизируются')" \
             || warn "Не удалось применить настройки журнала/статистики — проверьте в панели AdGuard"
  sync_rules || return 1
  sleep 3
  return 0
}

# ═════════════════════════ ШАГ 8: профили, сторож, бот ═════════════════════════
det_uuid() {
  local h
  h=$(printf '%s' "$1" | openssl dgst -md5 -r | awk '{print toupper($1)}')
  printf '%s-%s-%s-%s-%s' "${h:0:8}" "${h:8:4}" "${h:12:4}" "${h:16:4}" "${h:20:12}"
}

mobileconfig() { # mobileconfig dot|doh файл [ТОКЕН] [МЕТКА]
  local kind=$1 out=$2 tok=${3:-} label=${4:-} u1 u2 dnsbody name id1 id2 addrs url esc_name
  if [[ -n $tok ]]; then
    u1=$(det_uuid "ibradns:$DOMAIN:doh:client:$tok:dns")
    u2=$(det_uuid "ibradns:$DOMAIN:doh:client:$tok:profile")
    id1="com.ibradns.doh.$DOMAIN.$tok"
    id2="com.ibradns.profile.doh.$DOMAIN.$tok"
  else
    u1=$(det_uuid "ibradns:$DOMAIN:$kind:dns")
    u2=$(det_uuid "ibradns:$DOMAIN:$kind:profile")
    id1="com.ibradns.$kind.$DOMAIN"
    id2="com.ibradns.profile.$kind.$DOMAIN"
  fi
  addrs="<string>$VPS_IP</string>"; [[ -n $VPS_IP6 ]] && addrs+="<string>$VPS_IP6</string>"
  if [[ $kind == dot ]]; then
    name="ibradns (DoT) $DOMAIN"
    dnsbody="<key>DNSProtocol</key><string>TLS</string><key>ServerName</key><string>$DOMAIN</string><key>ServerAddresses</key><array>$addrs</array>"
  else
    url=$(doh_url "$tok")
    if [[ -n $label ]]; then name="ibradns ($label)"
    else name="ibradns (DoH) $DOMAIN"; fi
    dnsbody="<key>DNSProtocol</key><string>HTTPS</string><key>ServerURL</key><string>$url</string><key>ServerAddresses</key><array>$addrs</array>"
  fi
  esc_name=$(xml_escape "$name")
  cat >"$out" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>PayloadContent</key>
  <array>
    <dict>
      <key>DNSSettings</key>
      <dict>$dnsbody</dict>
      <key>PayloadDescription</key><string>Шифрованный DNS через ваш ibradns ($AUTHOR)</string>
      <key>PayloadDisplayName</key><string>$esc_name</string>
      <key>PayloadIdentifier</key><string>$id1</string>
      <key>PayloadOrganization</key><string>ibradns $AUTHOR</string>
      <key>PayloadType</key><string>com.apple.dnsSettings.managed</string>
      <key>PayloadUUID</key><string>$u1</string>
      <key>PayloadVersion</key><integer>1</integer>
    </dict>
  </array>
  <key>PayloadDescription</key><string>$esc_name — ibradns by $AUTHOR ($AUTHOR_URL)</string>
  <key>PayloadDisplayName</key><string>$esc_name</string>
  <key>PayloadIdentifier</key><string>$id2</string>
  <key>PayloadOrganization</key><string>ibradns $AUTHOR</string>
  <key>PayloadRemovalDisallowed</key><false/>
  <key>PayloadType</key><string>Configuration</string>
  <key>PayloadUUID</key><string>$u2</string>
  <key>PayloadVersion</key><integer>1</integer>
</dict>
</plist>
EOF
  chmod 644 "$out"
}

gen_profiles() {
  mkdir -p "$BASE_DIR/profiles"
  mobileconfig dot "$BASE_DIR/profiles/ibradns-dot.mobileconfig"
  ((ENABLE_DOH)) && mobileconfig doh "$BASE_DIR/profiles/ibradns-doh.mobileconfig"
  ok "Профили для iPhone/Mac: $BASE_DIR/profiles/"
}

install_logrotate() {
  [[ -d /etc/logrotate.d ]] || return 0
  cat >"$LOGROTATE_CONF" <<EOF
$LOG {
    weekly
    rotate 4
    compress
    missingok
    notifempty
    create 600 root root
}
EOF
  chmod 644 "$LOGROTATE_CONF"
}

install_self() {
  if [[ -f $SELF ]]; then
    [[ $SELF != "$SELF_BIN" ]] && install -m 755 "$SELF" "$SELF_BIN"
  elif [[ ! -x $SELF_BIN ]]; then
    warn "Скрипт запущен не из файла — команда sudo ibradns не установлена. Скачайте ibradns.sh на диск и запустите снова."
  fi
  install_logrotate
}

install_sync_timer() {
  install_self
  cat >"$SYNC_UNIT" <<EOF
[Unit]
Description=ibradns sources sync
After=network-online.target docker.service
Wants=network-online.target

[Service]
Type=oneshot
ExecStart=$SELF_BIN --sync-run
EOF
  cat >"$SYNC_TIMER" <<'EOF'
[Unit]
Description=ibradns sources sync (раз в сутки)

[Timer]
OnCalendar=daily
RandomizedDelaySec=1800
Persistent=true

[Install]
WantedBy=timers.target
EOF
  systemctl daemon-reload >/dev/null 2>&1 || true
  systemctl enable --now ibradns-sync.timer >/dev/null 2>&1 || true
}

remove_sync_timer() {
  systemctl disable --now ibradns-sync.timer >/dev/null 2>&1 || true
  rm -f "$SYNC_UNIT" "$SYNC_TIMER"
  systemctl daemon-reload >/dev/null 2>&1 || true
}

install_monitor() {
  {
    echo '#!/usr/bin/env bash'
    echo '# ibradns — сторож: контейнеры, DNS/DoT/DoH/SNI, сертификат, диск, RAM/swap'
    echo 'set -u'
    printf 'BASE_DIR=%q\n' "$BASE_DIR"
    cat <<'EOF'
ENABLE_DOH=1; DOH_SECRET=""; DOH_PUBLIC=1; DISK_WARN_PCT=85; RAM_WARN_PCT=90
# shellcheck disable=SC1091
. "$BASE_DIR/.env" 2>/dev/null || exit 0
TG_TOKEN=""; TG_CHAT=""
for f in "$BASE_DIR/monitor.conf" "$BASE_DIR/telegram.conf"; do
  # shellcheck disable=SC1090
  [ -f "$f" ] && . "$f"
done
STATE_DIR=/var/lib/ibradns; mkdir -p "$STATE_DIR"; STATE="$STATE_DIR/monitor.state"

notify() {
  local text=$1 need_swap=${2:-0} kb
  logger -t ibradns-monitor "$text"
  [ -n "$TG_TOKEN" ] && [ -n "$TG_CHAT" ] || return 0
  if [ "$need_swap" = 1 ]; then
    kb='{"inline_keyboard":[[{"text":"🔄 Перезапустить","callback_data":"rst"},{"text":"📊 Статус","callback_data":"st"}],[{"text":"💾 Создать swap 1 ГБ","callback_data":"mkswap"},{"text":"📜 Логи","callback_data":"lg"}]]}'
  else
    kb='{"inline_keyboard":[[{"text":"🔄 Перезапустить","callback_data":"rst"},{"text":"📊 Статус","callback_data":"st"}],[{"text":"📜 Логи","callback_data":"lg"}]]}'
  fi
  curl -fsS -m 15 -X POST -K <(printf 'url = "https://api.telegram.org/bot%s/sendMessage"\n' "$TG_TOKEN") \
    -d chat_id="$TG_CHAT" --data-urlencode text="$text" --data-urlencode reply_markup="$kb" >/dev/null 2>&1 || true
}
running() { [ "$(docker inspect -f '{{.State.Running}}' "$1" 2>/dev/null)" = true ]; }
tls_probe() {
  local host=$1 port=$2 sni=$3 verify=${4:-0}
  if [ "$verify" = 1 ]; then
    echo | timeout 10 openssl s_client -connect "$host:$port" -servername "$sni" -verify_hostname "$sni" 2>&1 \
      | grep -q 'Verify return code: 0 (ok)'
  else
    echo | timeout 10 openssl s_client -connect "$host:$port" -servername "$sni" 2>/dev/null \
      | grep -q 'Protocol'
  fi
}

issues=(); sigs=(); need_swap=0
add_issue() { sigs+=("$1"); issues+=("$2"); }

for c in adguardhome sniproxy; do
  oom=$(docker inspect -f '{{.State.OOMKilled}}' "$c" 2>/dev/null || echo false)
  if ! running "$c"; then
    docker start "$c" >/dev/null 2>&1; sleep 6
    if running "$c"; then
      if [ "$oom" = true ]; then add_issue "oom:$c" "контейнер $c был убит OOM-киллером — перезапущен (добавьте swap)"
      else add_issue "down:$c" "контейнер $c был остановлен — перезапущен"; fi
    else
      add_issue "dead:$c" "контейнер $c НЕ запускается"
    fi
  elif [ "$oom" = true ]; then
    add_issue "oom:$c" "контейнер $c ранее падал по OOM (нехватка RAM)"
  fi
done

if running adguardhome; then
  got=$(dig +short +time=3 +tries=1 @127.0.0.1 -p 53 "$TEST_DOMAIN" A 2>/dev/null | head -n1)
  [ "$got" = "$VPS_IP" ] || add_issue "dns" "DNS не отдаёт ваш IP для $TEST_DOMAIN (получено: ${got:-пусто})"
  tls_probe 127.0.0.1 853 "$DOMAIN" 1 || add_issue "dot" "DoT на 853: ошибка TLS/сертификата"
fi
if running sniproxy; then
  tls_probe 127.0.0.1 443 "$TEST_DOMAIN" || add_issue "sni" "SNI-прокси не отвечает для $TEST_DOMAIN"
fi
# Автоотзыв истёкших временных DoH-доступов
if [ -s "$BASE_DIR/doh_clients.conf" ] && [ -x /usr/local/sbin/ibradns ]; then
  now_ts=$(date +%s)
  if awk -F'\t' -v now="$now_ts" '($4+0) > 0 && ($4+0) <= now { found=1; exit } END { exit !found }' "$BASE_DIR/doh_clients.conf"; then
    /usr/local/sbin/ibradns --clients-prune --quiet >/dev/null 2>&1 || true
  fi
fi

if [ "${ENABLE_DOH:-1}" = 1 ] && running sniproxy && running adguardhome; then
  doh_ep="https://$DOMAIN/dns-query"
  [ -n "${DOH_SECRET:-}" ] && doh_ep="https://$DOMAIN/$DOH_SECRET/dns-query"
  doh_code=$(printf '\x00\x00\x01\x00\x00\x01\x00\x00\x00\x00\x00\x00\x03www\x07example\x03com\x00\x00\x01\x00\x01' \
    | curl -s -o /dev/null -m 10 -w '%{http_code}' \
      -H 'Content-Type: application/dns-message' -H 'Accept: application/dns-message' \
      --resolve "$DOMAIN:443:127.0.0.1" --data-binary @- "$doh_ep" 2>/dev/null || echo 000)
  [ "$doh_code" = 200 ] || add_issue "doh" "DoH не отвечает (HTTP $doh_code)"
  if [ "${DOH_PUBLIC:-1}" = 0 ]; then
    pub_code=$(curl -s -o /dev/null -m 8 -w '%{http_code}' --resolve "$DOMAIN:443:127.0.0.1" "https://$DOMAIN/dns-query" 2>/dev/null || echo 000)
    [ "$pub_code" = 404 ] || add_issue "doh_pub" "публичный /dns-query не закрыт (HTTP $pub_code при DOH_PUBLIC=0)"
  fi
fi

# Диск /
disk_pct=$(df -P / 2>/dev/null | awk 'NR==2{gsub(/%/,"",$5); print $5+0}')
disk_avail=$(df -Ph / 2>/dev/null | awk 'NR==2{print $4}')
if [ -n "${disk_pct:-}" ] && [ "$disk_pct" -ge "${DISK_WARN_PCT:-85}" ]; then
  add_issue "disk" "диск / заполнен на ${disk_pct}% (свободно ${disk_avail:-?})"
fi

# RAM и swap (/proc/meminfo)
if [ -r /proc/meminfo ]; then
  read -r mem_tot mem_avail swap_tot < <(awk '
    /^MemTotal:/     { mt = int($2 / 1024) }
    /^MemAvailable:/ { ma = int($2 / 1024) }
    /^SwapTotal:/    { st = int($2 / 1024) }
    END { print mt+0, ma+0, st+0 }
  ' /proc/meminfo)
  if [ "$mem_tot" -gt 0 ]; then
    ram_pct=$(( (mem_tot - mem_avail) * 100 / mem_tot ))
    if [ "$ram_pct" -ge "${RAM_WARN_PCT:-90}" ] && [ "$mem_avail" -lt 128 ]; then
      add_issue "ram" "мало свободной RAM: занято ${ram_pct}% (доступно ${mem_avail}/${mem_tot} МБ)"
    fi
    if [ "$mem_tot" -le 1536 ] && [ "$swap_tot" -lt 256 ]; then
      need_swap=1
      add_issue "noswap" "на VPS ${mem_tot} МБ RAM и нет swap (${swap_tot} МБ) — при обновлении подписок AdGuard может упасть по OOM"
    fi
  fi
fi

end=$(openssl x509 -enddate -noout -in "/etc/letsencrypt/live/$DOMAIN/fullchain.pem" 2>/dev/null | cut -d= -f2)
if [ -n "$end" ]; then
  days=$(( ( $(date -d "$end" +%s) - $(date +%s) ) / 86400 ))
  [ "$days" -lt 10 ] && add_issue "cert" "сертификат истекает через $days дн. (автопродление не сработало?)"
else
  add_issue "cert" "не удалось прочитать сертификат $DOMAIN"
fi

if [ "${#sigs[@]}" -gt 0 ]; then
  sig=$(printf '%s\n' "${sigs[@]}")
  msg=$(printf '%s\n' "${issues[@]}")
else
  sig=""
  msg=""
fi
prev=$(cat "$STATE" 2>/dev/null || true)
if [ "$sig" != "$prev" ]; then
  if [ -n "$sig" ]; then notify "⚠️ ibradns ($DOMAIN):"$'\n'"$msg" "$need_swap"
  elif [ -n "$prev" ]; then notify "✅ ibradns ($DOMAIN): всё восстановлено" 0; fi
  printf '%s' "$sig" >"$STATE"
fi
exit 0
EOF
  } >"$MONITOR_BIN"
  chmod 755 "$MONITOR_BIN"
  cat >/etc/systemd/system/ibradns-monitor.service <<'EOF'
[Unit]
Description=ibradns watchdog

[Service]
Type=oneshot
ExecStart=/usr/local/sbin/ibradns-monitor
EOF
  cat >/etc/systemd/system/ibradns-monitor.timer <<'EOF'
[Unit]
Description=ibradns watchdog (каждые 5 минут)

[Timer]
OnBootSec=2min
OnUnitActiveSec=5min
AccuracySec=30s

[Install]
WantedBy=timers.target
EOF
  systemctl daemon-reload
  systemctl enable --now ibradns-monitor.timer
}

remove_monitor() {
  systemctl disable --now ibradns-monitor.timer >/dev/null 2>&1 || true
  systemctl disable --now smartdns-monitor.timer >/dev/null 2>&1 || true
  remove_sync_timer
  rm -f /etc/systemd/system/ibradns-monitor.{service,timer} "$MONITOR_BIN"
  rm -f /etc/systemd/system/smartdns-monitor.{service,timer} /usr/local/sbin/smartdns-monitor
  rm -rf /var/lib/ibradns /var/lib/smartdns
  systemctl daemon-reload >/dev/null 2>&1 || true
}

install_bot_unit() {
  install_self
  cat >"$BOT_UNIT" <<EOF
[Unit]
Description=ibradns Telegram-бот ($AUTHOR)
After=network-online.target docker.service
Wants=network-online.target

[Service]
Type=simple
ExecStart=$SELF_BIN --bot-run
Restart=always
RestartSec=5

[Install]
WantedBy=multi-user.target
EOF
  systemctl daemon-reload
  systemctl enable ibradns-bot.service
  systemctl restart ibradns-bot.service
}

remove_bot_unit() {
  systemctl disable --now ibradns-bot.service >/dev/null 2>&1 || true
  rm -f "$BOT_UNIT"
  systemctl daemon-reload >/dev/null 2>&1 || true
}

step_extras() {
  pick_test_domain
  save_env
  gen_profiles
  if [[ -z $TG_TOKEN ]] && ((!NONINTERACTIVE)); then
    confirm "Подключить Telegram-бота (управление с телефона и уведомления)?" n && tg_setup
  fi
  save_tg
  if ((ENABLE_MONITOR)); then
    run "Установка сторожа (systemd-таймер каждые 5 минут)" install_monitor
  else
    info "Сторож не устанавливался"
  fi
  install_self && [[ -x $SELF_BIN ]] && ok "Команда управления: sudo ibradns"
  if [[ -n $TG_TOKEN && -n $TG_CHAT ]]; then
    run "Запуск Telegram-бота" install_bot_unit
    ok "Бот работает: откройте его в Telegram и напишите /help"
  fi
  return 0
}

# ═════════════════════════ проверки ═════════════════════════
t_containers() {
  [[ $(docker inspect -f '{{.State.Running}}' sniproxy 2>/dev/null) == true &&
     $(docker inspect -f '{{.State.Running}}' adguardhome 2>/dev/null) == true ]]
}
t_dns()  { [[ $(dig +short +time=3 +tries=1 @127.0.0.1 -p 53 "$TEST_DOMAIN" A 2>/dev/null | head -n1) == "$VPS_IP" ]]; }
t_dns_https() {
  local out ans
  out=$(dig +time=3 +tries=1 @127.0.0.1 -p 53 "$TEST_DOMAIN" TYPE65 2>/dev/null)
  ans=$(dig +short +time=3 +tries=1 @127.0.0.1 -p 53 "$TEST_DOMAIN" TYPE65 2>/dev/null)
  grep -q 'status: NOERROR' <<<"$out" && [[ -z $ans ]]
}
t_dot()  { tls_probe 127.0.0.1 853 "$DOMAIN" 1; }
t_doh()  {
  local ep c_get c_post
  ep=$(doh_url)
  c_get=$(curl -s -o /dev/null -m 10 -w '%{http_code}' -H 'accept: application/dns-message' \
    --resolve "$DOMAIN:443:127.0.0.1" "${ep}?dns=AAABAAABAAAAAAAAA3d3dwdleGFtcGxlA2NvbQAAAQAB")
  c_post=$(printf '\x00\x00\x01\x00\x00\x01\x00\x00\x00\x00\x00\x00\x03www\x07example\x03com\x00\x00\x01\x00\x01' \
    | curl -s -o /dev/null -m 10 -w '%{http_code}' \
      -H 'Content-Type: application/dns-message' -H 'Accept: application/dns-message' \
      --resolve "$DOMAIN:443:127.0.0.1" --data-binary @- "$ep")
  [[ $c_get == 200 && $c_post == 200 ]]
}
t_doh_closed() {
  local code
  code=$(curl -s -o /dev/null -m 8 -w '%{http_code}' --resolve "$DOMAIN:443:127.0.0.1" "https://$DOMAIN/dns-query")
  [[ $code == 404 ]]
}
# SNI-проверка — это рукопожатие: любой HTTP-ответ (даже 404) означает, что прокси дошёл до сервера
t_sni()  {
  local code
  code=$(curl -s -o /dev/null -m 15 -w '%{http_code}' --resolve "$TEST_DOMAIN:443:127.0.0.1" "https://$TEST_DOMAIN/")
  [[ $code != 000 ]]
}
t_sni6() { tls_probe "$VPS_IP6" 443 "$TEST_DOMAIN"; }
t_dot6() { dot6_ok; }
t_http() {
  local code
  code=$(curl -s -o /dev/null -m 15 -w '%{http_code}' --resolve "$TEST_DOMAIN:80:127.0.0.1" "http://$TEST_DOMAIN/")
  [[ $code != 000 ]]
}
t_acme() {
  local code
  code=$(curl -s -o /dev/null -m 10 -w '%{http_code}' "http://127.0.0.1/.well-known/acme-challenge/ibradns-check")
  [[ $code != 000 ]]
}
t_deny() {
  local rc=0
  curl -s -o /dev/null -m 8 --resolve "example.org:443:127.0.0.1" "https://example.org/" 2>/dev/null || rc=$?
  [[ $rc == 35 || $rc == 52 || $rc == 56 ]]
}

check_hard() { if "$2"; then ok "$1"; return 0; else err "$1"; return 1; fi; }
check_soft() { if "$2"; then ok "$1"; else warn "$1 — не критично, см. docker logs"; fi; return 0; }

run_tests() {
  local bad=0
  check_hard "Контейнеры adguardhome и sniproxy работают"        t_containers || bad=1
  check_hard "DNS: $TEST_DOMAIN → $VPS_IP (ваш VPS)"             t_dns        || bad=1
  check_soft "DNS: для $TEST_DOMAIN заглушены HTTPS/SVCB (без h3/ECH)" t_dns_https
  check_hard "DoT на 853: сертификат валиден для $DOMAIN"        t_dot        || bad=1
  check_hard "SNI-прокси: $TEST_DOMAIN доходит до сервера"       t_sni        || bad=1
  check_hard "SNI-прокси: посторонние домены отбрасываются"      t_deny       || bad=1
  check_soft "ACME-путь на 80 отвечает (продление без остановки)" t_acme
  if ((ENABLE_DOH)); then
    local doh_lbl; [[ -n ${DOH_SECRET:-} ]] && doh_lbl="https://$DOMAIN/<секрет>/dns-query" || doh_lbl="https://$DOMAIN/dns-query"
    check_soft "DoH: $doh_lbl отвечает" t_doh
    if [[ ${DOH_PUBLIC:-1} == 0 ]]; then
      check_soft "DoH: публичный /dns-query закрыт (404)" t_doh_closed
    fi
  fi
  if ((ENABLE_HTTP)); then check_soft "HTTP-прокси на порту 80 работает" t_http; fi
  if [[ -n ${VPS_IP6:-} ]]; then
    check_soft "IPv6: прокси принимает соединения по v6" t_sni6
    check_soft "IPv6: DoT на 853 по v6"                  t_dot6
  fi
  return $bad
}

wait_for_tests() {
  local timeout_s=${1:-60}
  local deadline=$((SECONDS + timeout_s))
  while ((SECONDS < deadline)); do
    if t_containers && t_dns && t_dot && t_sni && t_deny; then
      run_tests
      return $?
    fi
    sleep 4
  done
  run_tests
}

step_verify() {
  if run_tests; then ok "Все обязательные проверки пройдены"
  else warn "Часть проверок не прошла — docker logs adguardhome / docker logs sniproxy"; fi
  check_cert_renewal
  return 0
}

# Самодиагностика домена: DNS отдельно, TLS/SNI отдельно. Домен без записей на корне
# (типичные CDN-зоны вроде scdn.co) — это не провал, а отдельная категория NOROOT.
check_domain() { # check_domain домен → OK | FAIL | NOROOT
  local d=$1 rec
  if tls_probe 127.0.0.1 443 "$d"; then
    echo "OK $d"
    return 0
  fi
  rec=$( { dig +short +time=3 +tries=1 A "$d" @1.1.1.1; dig +short +time=3 +tries=1 AAAA "$d" @1.1.1.1; \
           dig +short +time=3 +tries=1 CNAME "$d" @1.1.1.1; } 2>/dev/null | head -n1)
  if [[ -z $rec ]]; then
    echo "NOROOT $d"
  else
    echo "FAIL $d"
  fi
}
export -f check_domain

do_test_domains() {
  require_installed; load_env
  mapfile -t doms < <(sed 's/^\.//' "$BASE_DIR/proxy_domains.txt")
  info "Проверяю ${#doms[@]} доменов через SNI-прокси (параллельно)…"
  printf '%s\n' "${doms[@]}" | xargs -r -P 24 -n1 bash -c 'check_domain "$1"' _ >"$WORK/test_res.txt"
  local okc failc nr
  okc=$(grep -c '^OK' "$WORK/test_res.txt"); failc=$(grep -c '^FAIL' "$WORK/test_res.txt"); nr=$(grep -c '^NOROOT' "$WORK/test_res.txt")
  ok "Отвечают: $okc"
  if ((nr)); then
    info "Нет записей на корне домена: $nr  (обычно это CDN-зоны — проверяются их поддомены, это не ошибка)"
    grep '^NOROOT' "$WORK/test_res.txt" | awk '{print "      " $2}' | sort | head -n 20
  fi
  if ((failc)); then
    warn "Не отвечают: $failc  ${DIM}(домен не обслуживает TLS через прокси или недоступен с VPS)${RST}"
    grep '^FAIL' "$WORK/test_res.txt" | awk '{print "      " $2}' | sort
    hint "Убрать лишнее:  sudo ibradns --remove-domain ДОМЕН"
  fi
}

do_status() {
  require_installed; load_env; need_docker
  echo
  info "Домен: ${BLD}$DOMAIN${RST}   IP: $VPS_IP${VPS_IP6:+ / $VPS_IP6}   DoH: $( ((ENABLE_DOH)) && echo да || echo нет)   HTTP: $( ((ENABLE_HTTP)) && echo да || echo нет)"
  docker ps --filter name=sniproxy --filter name=adguardhome --format '    {{.Names}}  {{.Status}}' 2>/dev/null
  info "Сервер: аптайм $(uptime -p 2>/dev/null | sed 's/^up //'), нагрузка $(cut -d' ' -f1-3 /proc/loadavg)"
  local mem_str swap_str ram_tot swap_tot
  mem_str=$(free -m | awk '/^Mem/{print $3"/"$2" МБ"}')
  swap_str=$(free -m | awk '/^Swap/{print $3"/"$2" МБ"}')
  read -r ram_tot swap_tot < <(awk '/^MemTotal:/{m=int($2/1024)} /^SwapTotal:/{s=int($2/1024)} END{print m+0, s+0}' /proc/meminfo 2>/dev/null)
  info "Память: $mem_str   Swap: ${swap_str:-0/0 МБ}   Диск /: $(df -h / | awk 'NR==2{print $3"/"$2" ("$5")"}')"
  if ((ram_tot > 0 && ram_tot <= 1536 && swap_tot < 256)); then
    warn "На VPS ${ram_tot} МБ RAM без swap — при обновлении крупных подписок возможен OOM (добавить: sudo ibradns --swap)"
  fi
  local days
  if days=$(cert_days); then info "Сертификат действует ещё $days дн."; fi
  local n_src=0 last_sync="—" n_bl="?"
  if [[ -s $SOURCES_FILE ]]; then
    n_src=$(awk 'NF' "$SOURCES_FILE" | wc -l)
    last_sync=$(awk -F'\t' '$5 != "" && $5 != "-" && $5 != "migrate" {if ($5 > m) m = $5} END{print (m != "" ? m : "не выполнялась")}' "$SOURCES_FILE")
  fi
  write_auth
  if ag_call GET /control/filtering/status; then
    n_bl=$(jq -r '(.filters // []) | length' <<<"$AG_BODY" 2>/dev/null || echo "?")
  fi
  info "Проксируемых записей: $(wc -l <"$BASE_DIR/proxy_domains.txt"), ручных блокировок: $(wc -l <"$BASE_DIR/block_domains.txt")"
  local -a heavy_cur=()
  mapfile -t heavy_cur < <(find_heavy_roots_in_list)
  if ((${#heavy_cur[@]})); then
    warn "Тяжёлые корни в прокси (${heavy_cur[*]}): могут замедлять обычные сайты — уберите через --remove-domain"
  fi
  local n_cl=0 doh_mode="открыт (/dns-query)"
  [[ -f $DOH_CLIENTS_FILE ]] && n_cl=$(awk 'NF' "$DOH_CLIENTS_FILE" | wc -l)
  if [[ ${DOH_PUBLIC:-1} == 0 ]]; then doh_mode="закрыт (только по ключам)"
  elif [[ -n ${DOH_SECRET:-} ]]; then doh_mode="секрет + публичный"; fi
  info "Источников: $n_src (последняя синхронизация: $last_sync)   Подписок блок-листов: $n_bl"
  info "DoH: $doh_mode   Клиентов: $n_cl   Rate limit DoT: ${RATELIMIT:-0} запр/с"
  if [[ -z ${VPS_IP6:-} ]]; then
    local got6; got6=$(resolve_aaaa "$DOMAIN")
    [[ -n $got6 ]] && warn "У $DOMAIN найдена AAAA-запись ($got6) при выключенном IPv6 — удалите её у регистратора"
  fi
  if [[ ${RATELIMIT:-0} == 0 ]] && docker port adguardhome 853/tcp 2>/dev/null | grep -qv '^127\.0\.0\.1:'; then
    warn "DoT (853/tcp) опубликован без ограничения частоты (RATELIMIT=0); можно задать RATELIMIT в $ENV_FILE"
  fi
  if systemctl is-active --quiet ibradns-monitor.timer 2>/dev/null; then info "Сторож: активен"
  else info "Сторож: не установлен или выключен"; fi
  if systemctl is-active --quiet ibradns-bot.service 2>/dev/null; then info "Telegram-бот: работает"
  else info "Telegram-бот: не запущен (sudo ibradns --bot)"; fi
  echo
  run_tests && ok "Всё работает" || warn "Есть проблемы — см. выше"
}

do_stats() {
  require_installed; ag_login
  ag_call GET /control/stats || die "Не удалось получить статистику AdGuard (HTTP $AG_CODE)"
  local total blocked pct avg_ms
  total=$(jq -r '.num_dns_queries // 0' <<<"$AG_BODY" 2>/dev/null)
  blocked=$(jq -r '.num_blocked_filtering // 0' <<<"$AG_BODY" 2>/dev/null)
  pct=$(jq -r 'if (.num_dns_queries // 0) > 0 then (((.num_blocked_filtering // 0) * 1000 / .num_dns_queries) | round / 10) else 0 end' <<<"$AG_BODY" 2>/dev/null)
  avg_ms=$(jq -r '((.avg_processing_time // 0) * 1000 * 10 | round / 10)' <<<"$AG_BODY" 2>/dev/null)

  echo "  ${BLD}Статистика DNS за 24 часа ($DOMAIN):${RST}"
  info "Всего запросов: ${BLD}$total${RST}   Заблокировано: ${BLD}$blocked${RST} (${pct}%)   Средний ответ: ${BLD}${avg_ms} мс${RST}"
  if [[ ${QUERYLOG:-day} == off && ${total:-0} == 0 ]]; then
    warn "Статистика пуста (возможно, включён режим QUERYLOG=off)."
  fi

  local k v n
  n=0
  while IFS=$'\t' read -r k v; do
    [[ -n $k ]] || continue
    ((n == 0)) && echo && echo "  ${BLD}Топ клиентов:${RST}"
    n=$((n + 1))
    printf '    %d. %-30s %s\n' "$n" "$k" "$v"
  done < <(jq -r '(.top_clients // [])[:5][] | to_entries[] | [.key, (.value | tostring)] | @tsv' <<<"$AG_BODY" 2>/dev/null)

  n=0
  while IFS=$'\t' read -r k v; do
    [[ -n $k ]] || continue
    ((n == 0)) && echo && echo "  ${BLD}Топ доменов:${RST}"
    n=$((n + 1))
    printf '    %d. %-35s %s\n' "$n" "$k" "$v"
  done < <(jq -r '(.top_queried_domains // [])[:5][] | to_entries[] | [.key, (.value | tostring)] | @tsv' <<<"$AG_BODY" 2>/dev/null)

  n=0
  while IFS=$'\t' read -r k v; do
    [[ -n $k ]] || continue
    ((n == 0)) && echo && echo "  ${BLD}Топ блокировок:${RST}"
    n=$((n + 1))
    printf '    %d. %-35s %s\n' "$n" "$k" "$v"
  done < <(jq -r '(.top_blocked_domains // [])[:5][] | to_entries[] | [.key, (.value | tostring)] | @tsv' <<<"$AG_BODY" 2>/dev/null)
  return 0
}

# ═════════════════════════ списки ═════════════════════════
apply_runtime() {
  local snap=${1:-"$WORK/snap"}
  gen_nginx_map "$WORK/allowed.map.new"
  chmod 644 "$WORK/allowed.map.new"
  if ! nginx_test "$WORK/allowed.map.new" >>"$LOG" 2>&1; then
    [[ -d $snap ]] && restore_lists "$snap"
    err "nginx отверг список — изменения отменены. Подробности: $LOG"
    return 1
  fi
  # Запись на месте (сохраняем inode для bind-mount одного файла в контейнере)
  cat "$WORK/allowed.map.new" >"$BASE_DIR/nginx/allowed_domains.map"
  if ! nginx_reload; then
    [[ -d $snap ]] && restore_lists "$snap"
    nginx_reload >/dev/null 2>&1 || true
    return 1
  fi
  if ! sync_rules; then
    if [[ -d $snap ]]; then
      restore_lists "$snap"
      nginx_reload >/dev/null 2>&1 || true
    fi
    return 1
  fi
}

nginx_reload() {
  if docker exec sniproxy nginx -t >>"$LOG" 2>&1; then
    docker exec sniproxy nginx -s reload >>"$LOG" 2>&1 && ok "Nginx перезагружен (без разрыва соединений)"
  else
    err "Nginx отверг новую конфигурацию — работает прежняя. Подробности: $LOG"
    docker exec sniproxy nginx -t 2>&1 | tail -n 3 | sed 's/^/      /'
    return 1
  fi
}

ag_login() {
  load_env; need_docker
  write_auth
  if ! ag_call GET /control/status; then
    if [[ $AG_CODE == 401 ]] && ((!NONINTERACTIVE)); then
      warn "Пароль в $ENV_FILE не подошёл (вы меняли его в панели?)."
      read -r -s -p "  ${BLD}Текущий пароль администратора${RST}: " ADMIN_PASS; echo
      write_auth
      ag_call GET /control/status || die "Войти не удалось (HTTP $AG_CODE)."
      save_env
    elif [[ $AG_CODE == 401 ]]; then
      die "Пароль администратора AdGuard не совпадает с $ENV_FILE. Смените его через sudo ibradns --password или переустановите."
    else
      die "AdGuard Home недоступен (HTTP $AG_CODE). Проверьте: docker ps"
    fi
  fi
}

do_add_domain() {
  require_installed; ag_login
  local e hmsg added=0 x
  [[ $# -gt 0 ]] || die "Укажите домен:  --add-domain example.com"
  snapshot_lists "$WORK/snap"
  for x in "$@"; do
    e=$(norm_entry "$x") || { err "Некорректный домен: $x"; continue; }
    if hmsg=$(heavy_root_hint "$e"); then
      warn "Тяжёлый корень $e: $hmsg"
      if ((!NONINTERACTIVE)) && [[ -t 0 ]]; then
        if ! confirm "Всё равно добавить $e (со всеми поддоменами)?" n; then
          hint "Если нужен только сам домен без поддоменов: sudo ibradns --add-domain =${e#.}"
          continue
        fi
      fi
    fi
    src_attr_add "$PROXY_SRC_FILE" "$e" "manual"
    if grep -qxF -- "$e" "$BASE_DIR/proxy_domains.txt"; then info "Уже есть: $e"; continue; fi
    echo "$e" >>"$BASE_DIR/proxy_domains.txt"; added=$((added + 1))
    ok "Добавлено: $e"
  done
  ((added)) || return 0
  dedupe_lists; apply_runtime "$WORK/snap"
}

do_remove_domain() {
  require_installed; ag_login
  local e x removed=0 base
  [[ $# -gt 0 ]] || die "Укажите домен:  --remove-domain example.com"
  snapshot_lists "$WORK/snap"
  for x in "$@"; do
    e=$(norm_entry "$x") || { err "Некорректный домен: $x"; continue; }
    base=${e#.}
    if grep -qxF -e ".$base" -e "$base" "$BASE_DIR/proxy_domains.txt"; then
      awk -v a=".$base" -v b="$base" '$0 != a && $0 != b' "$BASE_DIR/proxy_domains.txt" \
        >"$BASE_DIR/proxy_domains.txt.new" && mv "$BASE_DIR/proxy_domains.txt.new" "$BASE_DIR/proxy_domains.txt"
      src_attr_del_domain "$PROXY_SRC_FILE" "$base"
      removed=$((removed + 1)); ok "Удалено: $base"
    else
      warn "Нет в списке: $base"
    fi
  done
  ((removed)) || return 0
  dedupe_lists; apply_runtime "$WORK/snap"
}

do_update_list() {
  require_installed; ag_login
  local src=${1:-$LIST_URL} old_url=$LIST_URL
  [[ -n $src ]] || die "Укажите источник:  --update-list https://…/hosts  или  /путь/к/файлу"
  local f="$WORK/new_hosts.txt"
  if [[ $src =~ ^https?:// ]]; then
    curl -fsSL -m 60 --max-filesize 20000000 "$src" -o "$f" || die "Не удалось скачать $src"; LIST_URL=$src
  elif [[ -f $src ]]; then cp "$src" "$f"
  else die "Источник не найден: $src"; fi
  snapshot_lists "$WORK/snap"
  local before after
  before=$(wc -l <"$BASE_DIR/proxy_domains.txt")
  merge_hosts_file "$f"
  after=$(wc -l <"$BASE_DIR/proxy_domains.txt")
  if apply_runtime "$WORK/snap"; then
    ok "Список объединён: было $before, стало $after записей (новые домены добавлены, существующие не тронуты)"
    save_env
  else
    LIST_URL=$old_url
    return 1
  fi
}

do_list_domains() {
  require_installed
  local n; n=$(wc -l <"$BASE_DIR/proxy_domains.txt")
  echo "  ${BLD}Проксируется ($n):${RST}  ${DIM}(.домен = вместе с поддоменами)${RST}"
  sed 's/^/    /' "$BASE_DIR/proxy_domains.txt" | column -c "${COLUMNS:-100}" 2>/dev/null || sed 's/^/    /' "$BASE_DIR/proxy_domains.txt"
  local b; b=$(wc -l <"$BASE_DIR/block_domains.txt")
  ((b)) && echo && echo "  ${BLD}Блокируется ($b):${RST}  см. sudo ibradns --list-blocks"
  return 0
}

do_list_blocks() {
  require_installed
  local b; b=$(wc -l <"$BASE_DIR/block_domains.txt")
  echo "  ${BLD}Блокируется ($b):${RST}"
  sed 's/^/    /' "$BASE_DIR/block_domains.txt"
  return 0
}

do_block_add() {
  require_installed; ag_login
  local x h added=0
  [[ $# -gt 0 ]] || die "Укажите домен:  --block-add ads.example.com"
  snapshot_lists "$WORK/snap"
  for x in "$@"; do
    h=$(norm_block "$x") || { err "Некорректный домен: $x"; continue; }
    src_attr_add "$BLOCK_SRC_FILE" "$h" "manual"
    if grep -qxF -- "$h" "$BASE_DIR/block_domains.txt"; then info "Уже блокируется: $h"; continue; fi
    echo "$h" >>"$BASE_DIR/block_domains.txt"; added=$((added + 1)); ok "Блокировка: $h"
  done
  ((added)) || return 0
  dedupe_lists
  sync_rules || { restore_lists "$WORK/snap"; return 1; }
}

do_block_remove() {
  require_installed; ag_login
  local x h removed=0
  [[ $# -gt 0 ]] || die "Укажите домен:  --block-remove ads.example.com"
  snapshot_lists "$WORK/snap"
  for x in "$@"; do
    h=$(norm_block "$x") || { err "Некорректный домен: $x"; continue; }
    if grep -qxF -- "$h" "$BASE_DIR/block_domains.txt"; then
      awk -v h="$h" '$0 != h' "$BASE_DIR/block_domains.txt" \
        >"$BASE_DIR/block_domains.txt.new" && mv "$BASE_DIR/block_domains.txt.new" "$BASE_DIR/block_domains.txt"
      src_attr_del_domain "$BLOCK_SRC_FILE" "$h"
      removed=$((removed + 1)); ok "Снята блокировка: $h"
    else
      warn "Нет в блокировках: $h"
    fi
  done
  ((removed)) || return 0
  dedupe_lists
  sync_rules || { restore_lists "$WORK/snap"; return 1; }
}

# ═════════════════════════ Фича A: блок-листы (подписки AdGuard) ═════════════════════════
do_block_lists() {
  require_installed; ag_login
  ag_call GET /control/filtering/status || die "Не удалось получить список подписок AdGuard (HTTP $AG_CODE)"
  local interval cnt
  interval=$(jq -r '.interval // 24' <<<"$AG_BODY" 2>/dev/null)
  cnt=$(jq -r '(.filters // []) | length' <<<"$AG_BODY" 2>/dev/null)
  echo "  ${BLD}Подписки на блок-листы AdGuard ($cnt)${RST}  ${DIM}(автообновление: раз в ${interval} ч)${RST}"
  if ((cnt == 0)); then
    info "Подписок нет. Добавить: sudo ibradns --block-list-add URL [имя]"
    return 0
  fi
  local name url en rules upd st i=0
  while IFS=$'\t' read -r name url en rules upd; do
    i=$((i + 1))
    [[ $en == true ]] && st="${GRN}вкл${RST}" || st="${YLW}выкл${RST}"
    [[ -z $upd || $upd == null ]] && upd="—"
    printf '    %d. %s%s%s  [%s]  правил: %s  обновлён: %s\n' "$i" "$BLD" "$name" "$RST" "$st" "$rules" "$upd"
    printf '       %s%s%s\n' "$DIM" "$url" "$RST"
  done < <(jq -r '.filters[]? | [(.name // "без имени"), (.url // ""), (.enabled // false | tostring), (.rules_count // 0 | tostring), (.last_updated // "—")] | @tsv' <<<"$AG_BODY")
  return 0
}

do_block_list_add() { # do_block_list_add URL [имя…]
  require_installed; ag_login
  local url=${1:-}
  [[ -n $url ]] || die "Укажите URL:  --block-list-add https://…/list.txt [имя]"
  valid_http_url "$url" || die "Некорректный URL (нужен http:// или https:// без пробелов): $url"
  shift
  local name
  if (($#)); then name=$(norm_source_name "$*")
  else name=$(url_default_name "$url"); fi
  [[ -n $name ]] || name="blocklist"

  if ag_call GET /control/filtering/status; then
    if jq -e --arg u "$url" '(.filters // []) | any(.url == $u)' <<<"$AG_BODY" >/dev/null 2>&1; then
      info "Подписка уже добавлена: $url"
      return 0
    fi
  fi

  ag_filtering_add_url "$url" "$name" || {
    printf '%s\n' "$AG_BODY" >>"$LOG"
    die "AdGuard не принял подписку $url (HTTP $AG_CODE). Подробности: $LOG"
  }
  ag_filtering_config || warn "Не удалось задать интервал обновления подписок (${FILTER_UPDATE_HOURS} ч)"
  sync_rules || warn "Не удалось обновить защитные правила @@ в AdGuard"
  ok "Подписка добавлена: $name ($url)"
}

do_block_list_remove() { # do_block_list_remove URL|имя
  require_installed; ag_login
  local q="$*"
  [[ -n $q ]] || die "Укажите URL или имя:  --block-list-remove URL|имя"
  ag_call GET /control/filtering/status || die "Не удалось получить список подписок AdGuard (HTTP $AG_CODE)"
  local target_url target_name
  target_url=$(jq -r --arg q "$q" '(.filters // []) | map(select(.url == $q)) | .[0].url // empty' <<<"$AG_BODY")
  if [[ -z $target_url ]]; then
    local -a matches=()
    mapfile -t matches < <(jq -r --arg q "${q,,}" '(.filters // []) | map(select((.name // "" | ascii_downcase) == $q)) | .[] | [.url, .name] | @tsv' <<<"$AG_BODY")
    if ((${#matches[@]} == 0)); then
      die "Подписка не найдена: $q"
    elif ((${#matches[@]} > 1)); then
      die "Найдено несколько подписок с именем «$q» — укажите точный URL."
    fi
    target_url=${matches[0]%%$'\t'*}
    target_name=${matches[0]#*$'\t'}
  else
    target_name=$(jq -r --arg u "$target_url" '(.filters // []) | map(select(.url == $u)) | .[0].name // ""' <<<"$AG_BODY")
  fi

  ag_filtering_remove_url "$target_url" || {
    printf '%s\n' "$AG_BODY" >>"$LOG"
    die "Не удалось удалить подписку (HTTP $AG_CODE). Подробности: $LOG"
  }
  ok "Подписка удалена: ${target_name:-$target_url}"
}

do_block_list_refresh() {
  require_installed; ag_login
  ag_filtering_refresh || {
    printf '%s\n' "$AG_BODY" >>"$LOG"
    die "Не удалось обновить подписки блок-листов (HTTP $AG_CODE). Подробности: $LOG"
  }
  ok "Подписки блок-листов обновлены"
  if ag_call GET /control/filtering/status; then
    local cnt total
    cnt=$(jq -r '(.filters // []) | length' <<<"$AG_BODY" 2>/dev/null)
    total=$(jq -r '[(.filters // [])[] | select(.enabled == true) | (.rules_count // 0)] | add // 0' <<<"$AG_BODY" 2>/dev/null)
    info "Подписок: $cnt, активных правил: $total"
  fi
}

# ═════════════════════════ Фича B: источники с синхронизацией ═════════════════════════
sources_ensure_files() {
  mkdir -p "$BASE_DIR" "$SNAP_DIR"
  [[ -f $SOURCES_FILE ]] || : >"$SOURCES_FILE"
  [[ -f $PROXY_SRC_FILE ]] || : >"$PROXY_SRC_FILE"
  [[ -f $BLOCK_SRC_FILE ]] || : >"$BLOCK_SRC_FILE"
}

source_lookup() { # source_lookup ID|имя|URL → строка из sources.conf
  local q=$1 line id name url every last
  [[ -s $SOURCES_FILE ]] || return 1
  while IFS=$'\t' read -r id name url every last; do
    [[ -n $id ]] || continue
    if [[ $id == "$q" || $url == "$q" || ${name,,} == "${q,,}" ]]; then
      printf '%s\t%s\t%s\t%s\t%s\n' "$id" "$name" "$url" "$every" "$last"
      return 0
    fi
  done <"$SOURCES_FILE"
  return 1
}

source_set_last_ok() { # source_set_last_ok ID TIMESTAMP
  local tid=$1 ts=$2
  [[ -f $SOURCES_FILE ]] || return 0
  awk -F'\t' -v OFS='\t' -v id="$tid" -v ts="$ts" 'NF { if ($1 == id) $5 = ts; print }' "$SOURCES_FILE" \
    >"$SOURCES_FILE.new" && mv "$SOURCES_FILE.new" "$SOURCES_FILE"
}

do_sources() {
  require_installed
  sources_ensure_files
  local cnt; cnt=$(awk 'NF' "$SOURCES_FILE" | wc -l)
  echo "  ${BLD}Источники проксируемых доменов ($cnt):${RST}"
  if ((cnt == 0)); then
    info "Источников нет. Добавить: sudo ibradns --source-add URL [--name ИМЯ] [--every 24h]"
    return 0
  fi
  local id name url every last pc bc disp_last i=0
  while IFS=$'\t' read -r id name url every last; do
    [[ -n $id ]] || continue
    i=$((i + 1))
    pc=$(awk -F'\t' -v id="$id" '$2==id{c++} END{print c+0}' "$PROXY_SRC_FILE")
    bc=$(awk -F'\t' -v id="$id" '$2==id{c++} END{print c+0}' "$BLOCK_SRC_FILE")
    if [[ -z $last || $last == "-" || $last == "migrate" ]]; then disp_last="не синхронизировался"
    else disp_last=$last; fi
    printf '    %d. %s%s%s  [%s]  период: %s  синхр.: %s  (прокси: %s, блок: %s)\n' \
      "$i" "$BLD" "$name" "$RST" "$id" "$every" "$disp_last" "$pc" "$bc"
    printf '       %s%s%s\n' "$DIM" "$url" "$RST"
  done <"$SOURCES_FILE"
  return 0
}

register_source_entry() { # register_source_entry URL NAME EVERY INITIAL_LAST
  local url=$1 name=$2 every=$3 init_last=${4:--} id
  sources_ensure_files
  id=$(url_source_id "$url")
  if awk -F'\t' -v id="$id" '$1==id{found=1} END{exit !found}' "$SOURCES_FILE"; then
    info "Источник уже зарегистрирован ($id): $url"
    printf '%s' "$id" >"$WORK/last_src_id"
    return 0
  fi
  printf '%s\t%s\t%s\t%s\t%s\n' "$id" "$name" "$url" "$every" "$init_last" >>"$SOURCES_FILE"
  printf '%s' "$id" >"$WORK/last_src_id"
  if ! systemctl is-enabled --quiet ibradns-sync.timer 2>/dev/null; then
    install_sync_timer
  fi
  return 0
}

do_source_add() { # --source-add URL [--name N] [--every 24h]
  require_installed; load_env
  local url="" name="" every="24h"
  while (($#)); do
    case $1 in
      --name) [[ -n ${2:-} ]] || die "--name требует значение"; name=$(norm_source_name "$2"); shift 2 ;;
      --every) [[ -n ${2:-} ]] || die "--every требует значение (например 24h)"; every=$2; shift 2 ;;
      -*) die "Неизвестный параметр для --source-add: $1" ;;
      *) [[ -z $url ]] && url=$1 || die "Лишний аргумент: $1"; shift ;;
    esac
  done
  [[ -n $url ]] || die "Укажите URL:  --source-add https://…/hosts [--name ИМЯ] [--every 24h]"
  valid_http_url "$url" || die "Некорректный URL (нужен http:// или https:// без пробелов): $url"
  parse_every_secs "$every" >/dev/null || die "Некорректный период --every: $every (примеры: 6h, 24h, 7d)"
  [[ -n $name ]] || name=$(url_default_name "$url")
  [[ -n $name ]] || name="source"

  register_source_entry "$url" "$name" "$every" "-"
  local id; id=$(cat "$WORK/last_src_id")
  ok "Источник добавлен: $name [$id] (период $every)"
  hint "Запустить первую синхронизацию: sudo ibradns --sync $id"
}

do_source_remove() { # --source-remove ID [--purge|--keep]
  require_installed; ag_login
  local q="" mode="keep"
  while (($#)); do
    case $1 in
      --purge) mode="purge"; shift ;;
      --keep)  mode="keep"; shift ;;
      -*) die "Неизвестный параметр для --source-remove: $1" ;;
      *) [[ -z $q ]] && q=$1 || die "Лишний аргумент: $1"; shift ;;
    esac
  done
  [[ -n $q ]] || die "Укажите ID или имя источника:  --source-remove ID [--purge|--keep]"
  sources_ensure_files
  local row id name url every last
  row=$(source_lookup "$q") || die "Источник не найден: $q"
  IFS=$'\t' read -r id name url every last <<<"$row"

  snapshot_lists "$WORK/snap"
  awk -F'\t' -v id="$id" '$1 != id' "$SOURCES_FILE" >"$SOURCES_FILE.new" && mv "$SOURCES_FILE.new" "$SOURCES_FILE"

  if [[ $mode == purge ]]; then
    write_builtin_list >"$WORK/builtin.txt"
    awk -F'\t' -v id="$id" '
      FILENAME == ARGV[1] {
        b = $0; builtin[b] = 1; sub(/^\./, "", b); bbase[b] = 1; next
      }
      FILENAME == ARGV[2] {
        if ($2 == id) owned[$1] = 1
        else { other[$1] = 1; print $0 > out_src }
        next
      }
      {
        d = $0; base = d; sub(/^\./, "", base)
        if (owned[d] && !other[d] && !other["." base] && !builtin[d] && !builtin["." base] && !bbase[base]) {
          removed++
          next
        }
        print d
      }
      END { print removed+0 > out_cnt }
    ' out_src="$PROXY_SRC_FILE.new" out_cnt="$WORK/rm_p.cnt" \
      "$WORK/builtin.txt" "$PROXY_SRC_FILE" "$BASE_DIR/proxy_domains.txt" >"$BASE_DIR/proxy_domains.txt.new"
    [[ -f $PROXY_SRC_FILE.new ]] || : >"$PROXY_SRC_FILE.new"
    mv "$PROXY_SRC_FILE.new" "$PROXY_SRC_FILE"
    mv "$BASE_DIR/proxy_domains.txt.new" "$BASE_DIR/proxy_domains.txt"

    awk -F'\t' -v id="$id" '
      FILENAME == ARGV[1] {
        if ($2 == id) owned[$1] = 1
        else { other[$1] = 1; print $0 > out_src }
        next
      }
      {
        d = $0
        if (owned[d] && !other[d]) { removed++; next }
        print d
      }
      END { print removed+0 > out_cnt }
    ' out_src="$BLOCK_SRC_FILE.new" out_cnt="$WORK/rm_b.cnt" \
      "$BLOCK_SRC_FILE" "$BASE_DIR/block_domains.txt" >"$BASE_DIR/block_domains.txt.new"
    [[ -f $BLOCK_SRC_FILE.new ]] || : >"$BLOCK_SRC_FILE.new"
    mv "$BLOCK_SRC_FILE.new" "$BLOCK_SRC_FILE"
    mv "$BASE_DIR/block_domains.txt.new" "$BASE_DIR/block_domains.txt"

    dedupe_lists
    if ! apply_runtime "$WORK/snap"; then
      return 1
    fi
    local rp rb
    rp=$(cat "$WORK/rm_p.cnt" 2>/dev/null || echo 0)
    rb=$(cat "$WORK/rm_b.cnt" 2>/dev/null || echo 0)
    ok "Источник удалён: $name [$id] (удалено доменов: прокси $rp, блок $rb)"
  else
    awk -F'\t' -v id="$id" '$2 != id' "$PROXY_SRC_FILE" >"$PROXY_SRC_FILE.new" && mv "$PROXY_SRC_FILE.new" "$PROXY_SRC_FILE"
    awk -F'\t' -v id="$id" '$2 != id' "$BLOCK_SRC_FILE" >"$BLOCK_SRC_FILE.new" && mv "$BLOCK_SRC_FILE.new" "$BLOCK_SRC_FILE"
    ok "Источник удалён: $name [$id] (домены оставлены в списках)"
  fi

  rm -f "$SYNC_STATE_DIR/sync.$id.fails" "$SYNC_STATE_DIR/sync.$id.alerted" "$SYNC_STATE_DIR/sync.$id.shrink" 2>/dev/null || true
  if [[ ! -s $SOURCES_FILE ]]; then
    remove_sync_timer
  fi
  return 0
}

save_sync_snapshot() { # save_sync_snapshot ID DIFF_FILE → печатает SNAP_ID
  local id=$1 diff_file=$2 snap_id snap_path old_dir
  mkdir -p "$SNAP_DIR"
  snap_id="$(date '+%Y%m%d_%H%M%S')_${id}"
  snap_path="$SNAP_DIR/$snap_id"
  snapshot_lists "$snap_path"
  [[ -f $diff_file ]] && cp -a "$diff_file" "$snap_path/diff.txt"
  # Храним только 5 последних снимков
  local -a dirs=()
  mapfile -t dirs < <(ls -1dt "$SNAP_DIR"/*/ 2>/dev/null)
  if ((${#dirs[@]} > 5)); then
    local i
    for ((i = 5; i < ${#dirs[@]}; i++)); do
      old_dir=${dirs[i]}
      [[ -n $old_dir && -d $old_dir ]] && rm -rf "$old_dir"
    done
  fi
  printf '%s' "$snap_id"
}

restore_sync_snapshot() { # restore_sync_snapshot SNAP_ID
  require_installed; ag_login
  local snap_id=$1
  [[ $snap_id =~ ^[0-9]{8}_[0-9]{6}_[a-f0-9]{8}$ ]] || die "Некорректный идентификатор снимка: $snap_id"
  local snap_path="$SNAP_DIR/$snap_id"
  [[ -d $snap_path && -f $snap_path/proxy_domains.txt ]] || die "Снимок не найден: $snap_id"

  snapshot_lists "$WORK/rb_snap"
  local map_cand="$WORK/rb_allowed.map"
  if [[ -f $snap_path/allowed_domains.map ]]; then
    cp -a "$snap_path/allowed_domains.map" "$map_cand"
  else
    awk -v dom="$DOMAIN" 'NF { base=$0; sub(/^\./, "", base); if (base == dom) next; print $0, "1;" }' \
      "$snap_path/proxy_domains.txt" >"$map_cand"
  fi
  chmod 644 "$map_cand"
  if ! nginx_test "$map_cand" >>"$LOG" 2>&1; then
    err "Откат отклонён: снимок $snap_id не прошёл nginx -t"
    return 1
  fi

  restore_lists "$snap_path"
  # На случай, если в снимке не было allowed_domains.map, пишем проверенный кандидат на месте
  cat "$map_cand" >"$BASE_DIR/nginx/allowed_domains.map"
  if ! nginx_reload; then
    restore_lists "$WORK/rb_snap"
    nginx_reload >/dev/null 2>&1 || true
    return 1
  fi
  if ! sync_rules; then
    restore_lists "$WORK/rb_snap"
    nginx_reload >/dev/null 2>&1 || true
    return 1
  fi
  ok "Откат к снимку $snap_id выполнен"
  return 0
}

# Вычисление новых списков, атрибуции и diff для одного источника (строго mawk-совместимо)
compute_sync_diff() { # compute_sync_diff ID PARSED_FILE FIRST_SYNC IS_MIGRATE OUT_DIR
  local id=$1 parsed=$2 first_sync=$3 is_migrate=$4 out=$5
  rm -rf "$out" && mkdir -p "$out"
  write_builtin_list >"$out/builtin.txt"
  sources_ensure_files

  # 1) Проксируемые домены (P)
  awk -F'\t' -v id="$id" -v first="$first_sync" -v mig="$is_migrate" \
      -v f_new="$out/proxy.txt" -v f_src="$out/proxy.src" \
      -v f_add="$out/added_p.txt" -v f_rem="$out/removed_p.txt" -v f_stat="$out/stat_p.txt" '
    FILENAME == ARGV[1] {
      b = $0; builtin[b] = 1; sub(/^\./, "", b); bbase[b] = 1; next
    }
    FILENAME == ARGV[2] {
      if ($0 == "") next
      cur[$0] = 1
      b = $0; sub(/^\./, "", b); cur_base[b] = 1
      cur_before++
      next
    }
    FILENAME == ARGV[3] {
      if (NF < 2) next
      has_any[$1] = 1
      if ($2 == id) {
        if (!old_src[$1]) { old_src[$1] = 1; old_cnt++ }
      } else {
        other[$1] = 1
        keep_src[++ks] = $1 "\t" $2
      }
      next
    }
    FILENAME == ARGV[4] {
      split($0, p, " ")
      if (p[1] == "P" && p[2] != "") {
        d = p[2]
        if (!new_src[d]) { new_src[d] = 1; new_cnt++ }
      }
      next
    }
    END {
      for (i = 1; i <= ks; i++) print keep_src[i] > f_src

      for (d in new_src) {
        if (cur[d] || cur["." d]) {
          # Домен уже был в списке: если не миграция и нет атрибуции и не встроенный — защищаем как manual
          if (!has_any[d] && !has_any["." d] && mig == 0 && !bbase[d]) {
            mkey = cur["." d] ? ("." d) : d
            print mkey "\tmanual" > f_src
            other[mkey] = 1
          }
        } else {
          cur[d] = 1
          added[d] = 1
          add_cnt++
          print d > f_add
        }
        print d "\t" id > f_src
      }

      if (first == 0) {
        for (d in old_src) {
          if (new_src[d]) continue
          base = d; sub(/^\./, "", base)
          prot = (other[d] || other["." base] || builtin[d] || builtin["." base] || bbase[base]) ? 1 : 0
          if (!prot && cur[d]) {
            delete cur[d]
            rem_cnt++
            print d > f_rem
          }
        }
      }

      for (d in cur) {
        if (d !~ /^\./ && cur["." d]) continue
        print d > f_new
        cur_after++
      }
      print (old_cnt+0) "\t" (new_cnt+0) "\t" (add_cnt+0) "\t" (rem_cnt+0) "\t" (cur_before+0) "\t" (cur_after+0) > f_stat
    }
  ' "$out/builtin.txt" "$BASE_DIR/proxy_domains.txt" "$PROXY_SRC_FILE" "$parsed"

  # 2) Блокируемые домены (B)
  awk -F'\t' -v id="$id" -v first="$first_sync" -v mig="$is_migrate" \
      -v f_new="$out/block.txt" -v f_src="$out/block.src" \
      -v f_add="$out/added_b.txt" -v f_rem="$out/removed_b.txt" -v f_stat="$out/stat_b.txt" '
    FILENAME == ARGV[1] {
      if ($0 == "") next
      cur[$0] = 1
      cur_before++
      next
    }
    FILENAME == ARGV[2] {
      if (NF < 2) next
      has_any[$1] = 1
      if ($2 == id) {
        if (!old_src[$1]) { old_src[$1] = 1; old_cnt++ }
      } else {
        other[$1] = 1
        keep_src[++ks] = $1 "\t" $2
      }
      next
    }
    FILENAME == ARGV[3] {
      split($0, p, " ")
      if (p[1] == "B" && p[2] != "") {
        d = p[2]
        if (!new_src[d]) { new_src[d] = 1; new_cnt++ }
      }
      next
    }
    END {
      for (i = 1; i <= ks; i++) print keep_src[i] > f_src

      for (d in new_src) {
        if (cur[d]) {
          if (!has_any[d] && mig == 0) {
            print d "\tmanual" > f_src
            other[d] = 1
          }
        } else {
          cur[d] = 1
          add_cnt++
          print d > f_add
        }
        print d "\t" id > f_src
      }

      if (first == 0) {
        for (d in old_src) {
          if (new_src[d]) continue
          if (!other[d] && cur[d]) {
            delete cur[d]
            rem_cnt++
            print d > f_rem
          }
        }
      }

      for (d in cur) {
        print d > f_new
        cur_after++
      }
      print (old_cnt+0) "\t" (new_cnt+0) "\t" (add_cnt+0) "\t" (rem_cnt+0) "\t" (cur_before+0) "\t" (cur_after+0) > f_stat
    }
  ' "$BASE_DIR/block_domains.txt" "$BLOCK_SRC_FILE" "$parsed"

  local f
  for f in proxy.txt proxy.src added_p.txt removed_p.txt block.txt block.src added_b.txt removed_b.txt; do
    [[ -f $out/$f ]] || : >"$out/$f"
    sort -u "$out/$f" -o "$out/$f"
  done

  {
    awk '{print "+ " $0}' "$out/added_p.txt"
    awk '{print "- " $0}' "$out/removed_p.txt"
    awk '{print "+ [block] " $0}' "$out/added_b.txt"
    awk '{print "- [block] " $0}' "$out/removed_b.txt"
  } >"$out/diff.txt"
}

sync_format_examples() { # sync_format_examples DIFF_DIR → до 10 примеров + и −
  local dir=$1 out="" n_a n_r
  n_a=$(wc -l <"$dir/added_p.txt")
  n_r=$(wc -l <"$dir/removed_p.txt")
  if ((n_a > 0)); then
    out+=$'\n'"Добавлены:"$'\n'"$(head -n 10 "$dir/added_p.txt" | sed 's/^/  + /')"
    ((n_a > 10)) && out+=$'\n'"  …и ещё $((n_a - 10))"
  fi
  if ((n_r > 0)); then
    out+=$'\n'"Удалены:"$'\n'"$(head -n 10 "$dir/removed_p.txt" | sed 's/^/  - /')"
    ((n_r > 10)) && out+=$'\n'"  …и ещё $((n_r - 10))"
  fi
  printf '%s' "$out"
}

sync_send_shrink_prompt() { # sync_send_shrink_prompt ID NAME PCT OLD NEW DIFF_DIR
  local id=$1 name=$2 pct=$3 old_c=$4 new_c=$5 dir=$6
  load_tg
  [[ -n $TG_TOKEN && -n $TG_CHAT ]] || return 0
  local tok ex msg kb
  tok=$(pend_new "sync_force" "$id")
  ex=$(sync_format_examples "$dir")
  msg="⚠️ Источник «$name» [$id] сжался на ${pct}% (было $old_c, стало $new_c; порог ${SYNC_MAX_SHRINK:-30}%)."$'\n'
  msg+="Изменения не применены.${ex}"
  kb=$(bot_kb "$(bot_row "$(bot_btn '⚠️ Применить всё равно' "ok:$tok")" "$(bot_btn '✖️ Отмена' "no:$tok")")")
  tg_send "$msg" "$kb" || true
}

sync_send_report() { # sync_send_report NAME ADDED REMOVED TOTAL SNAP_ID DIFF_DIR
  local name=$1 add=$2 rem=$3 tot=$4 snap_id=$5 dir=$6
  load_tg
  [[ -n $TG_TOKEN && -n $TG_CHAT ]] || return 0
  local ex msg kb
  ex=$(sync_format_examples "$dir")
  msg="🔄 ${name}: +${add} / −${rem} (всего ${tot})${ex}"
  kb=$(bot_kb "$(bot_row "$(bot_btn '📋 Полный diff' "sdiff:$snap_id")" "$(bot_btn '↩️ Откатить' "srb:$snap_id")")")
  tg_send "$msg" "$kb" || true
}

sync_one_source() { # sync_one_source ID DRY_RUN FORCE NOTIFY_SHRINK
  local q=$1 dry_run=${2:-0} force=${3:-0} notify_shrink=${4:-1}
  SYNC_STATUS="error"; SYNC_SNAP_ID=""; SYNC_ADDED=0; SYNC_REMOVED=0; SYNC_TOTAL=0
  SYNC_SHRINK_PCT=0; SYNC_OLD_CNT=0; SYNC_NEW_CNT=0; SYNC_DIFF_FILE=""

  local row id name url every last
  row=$(source_lookup "$q") || { err "Источник не найден: $q"; return 1; }
  IFS=$'\t' read -r id name url every last <<<"$row"

  local raw="$WORK/sync_${id}.raw" parsed="$WORK/sync_${id}.parsed" cand="$WORK/sync_${id}.cand"
  if ! curl -fsSL -m 60 --max-filesize 20000000 "$url" -o "$raw" 2>>"$LOG"; then
    err "Не удалось скачать источник «$name» ($url)"
    return 1
  fi
  if [[ ! -s $raw ]]; then
    err "Источник «$name» вернул пустой файл — изменения не применены"
    return 1
  fi
  parse_hosts "$raw" >"$parsed"
  if [[ ! -s $parsed ]]; then
    err "Источник «$name» не содержит валидных записей hosts — изменения не применены"
    return 1
  fi

  local first_sync=0 is_migrate=0
  if [[ -z $last || $last == "-" || $last == "migrate" ]]; then
    first_sync=1
    [[ $last == "migrate" ]] && is_migrate=1
  fi

  compute_sync_diff "$id" "$parsed" "$first_sync" "$is_migrate" "$cand"
  SYNC_DIFF_FILE="$cand/diff.txt"

  local op np ap rp p_bef p_aft ob nb ab rb
  IFS=$'\t' read -r op np ap rp p_bef p_aft <"$cand/stat_p.txt"
  IFS=$'\t' read -r ob nb ab rb _ <"$cand/stat_b.txt"

  local old_all=$((op + ob)) new_all=$((np + nb))
  local add_all=$((ap + ab)) rem_all=$((rp + rb))
  SYNC_ADDED=$add_all; SYNC_REMOVED=$rem_all; SYNC_TOTAL=$p_aft
  SYNC_OLD_CNT=$old_all; SYNC_NEW_CNT=$new_all

  # Проверка сжатия (> SYNC_MAX_SHRINK %)
  local max_sh=0 sh_p=0 sh_a=0 sh_tot=0 max_lim=${SYNC_MAX_SHRINK:-30}
  [[ $max_lim =~ ^[0-9]+$ ]] || max_lim=30
  if ((first_sync == 0)); then
    ((op > 0 && np < op)) && sh_p=$(( (op - np) * 100 / op ))
    ((old_all > 0 && new_all < old_all)) && sh_a=$(( (old_all - new_all) * 100 / old_all ))
    ((p_bef > 0 && p_aft < p_bef)) && sh_tot=$(( (p_bef - p_aft) * 100 / p_bef ))
    max_sh=$sh_p
    ((sh_a > max_sh)) && max_sh=$sh_a
    ((sh_tot > max_sh)) && max_sh=$sh_tot
  fi
  SYNC_SHRINK_PCT=$max_sh

  if ((dry_run)); then
    SYNC_STATUS="dry_run"
    info "Превью «$name» [$id]: +$add_all / −$rem_all (прокси всего: $p_aft; привязано к источнику: $new_all)"
    local ex; ex=$(sync_format_examples "$cand")
    [[ -n $ex ]] && printf '%s\n' "$ex"
    return 0
  fi

  if ((first_sync == 0 && force == 0 && max_sh > max_lim)); then
    SYNC_STATUS="shrink"
    warn "Источник «$name» [$id] сжался на ${max_sh}% (было $old_all, стало $new_all; порог ${max_lim}%) — изменения не применены."
    hint "Чтобы применить принудительно: sudo ibradns --sync $id --force"
    if ((notify_shrink)); then
      sync_send_shrink_prompt "$id" "$name" "$max_sh" "$old_all" "$new_all" "$cand"
    fi
    return 2
  fi

  if ((first_sync == 0 && add_all == 0 && rem_all == 0)); then
    source_set_last_ok "$id" "$(date '+%F %T')"
    SYNC_STATUS="unchanged"
    ok "«$name» [$id]: без изменений (всего прокси: $p_aft)"
    return 0
  fi

  # Снимок состояния ДО применения (для отката) + снимок для apply_runtime
  local snap_id
  snap_id=$(save_sync_snapshot "$id" "$SYNC_DIFF_FILE")
  snapshot_lists "$WORK/snap"

  mv "$cand/proxy.txt" "$BASE_DIR/proxy_domains.txt"
  mv "$cand/block.txt" "$BASE_DIR/block_domains.txt"
  mv "$cand/proxy.src" "$PROXY_SRC_FILE"
  mv "$cand/block.src" "$BLOCK_SRC_FILE"
  dedupe_lists

  if ! apply_runtime "$WORK/snap"; then
    rm -rf "${SNAP_DIR:?}/$snap_id"
    SYNC_STATUS="error"
    return 1
  fi

  source_set_last_ok "$id" "$(date '+%F %T')"
  SYNC_STATUS="applied"
  SYNC_SNAP_ID=$snap_id
  ok "🔄 ${name}: +${add_all} / −${rem_all} (всего ${p_aft})  [снимок: $snap_id]"
  return 0
}

do_sync() { # --sync [ID] [--dry-run] [--force]
  require_installed; ag_login
  sources_ensure_files
  local target="" dry_run=0 force=0
  while (($#)); do
    case $1 in
      --dry-run) dry_run=1; shift ;;
      --force)   force=1; shift ;;
      -*) die "Неизвестный параметр для --sync: $1" ;;
      *) [[ -z $target ]] && target=$1 || die "Лишний аргумент: $1"; shift ;;
    esac
  done
  if [[ ! -s $SOURCES_FILE ]]; then
    info "Источников нет. Добавить: sudo ibradns --source-add URL"
    return 0
  fi
  local rc=0
  if [[ -n $target ]]; then
    sync_one_source "$target" "$dry_run" "$force" 1 || rc=$?
    return $rc
  fi
  local id name url every last
  local -a ids=()
  while IFS=$'\t' read -r id name url every last; do
    [[ -n $id ]] && ids+=("$id")
  done <"$SOURCES_FILE"
  for id in "${ids[@]}"; do
    sync_one_source "$id" "$dry_run" "$force" 1 || rc=$?
  done
  return $rc
}

# Точка входа systemd-таймера ibradns-sync.timer: неблокирующий lock, тишина при пустом diff, алерт после 3 сбоев
do_sync_run() {
  NONINTERACTIVE=1
  is_installed || exit 0
  mkdir -p "$(dirname "$LOCK_FILE")" "$SYNC_STATE_DIR"
  exec 9>"$LOCK_FILE"
  flock -n 9 || { log_line "sync-timer: lock занят, запуск пропущен"; exit 0; }
  LOCK_HELD=1

  load_env; load_tg; need_docker; write_auth
  [[ -s $SOURCES_FILE ]] || exit 0

  local -a rows=()
  mapfile -t rows < <(awk 'NF' "$SOURCES_FILE")
  local row id name url every last every_s last_ep now_ep fails_f alert_f shrink_f fails alerted rc
  now_ep=$(date +%s)
  for row in "${rows[@]}"; do
    IFS=$'\t' read -r id name url every last <<<"$row"
    [[ -n $id ]] || continue
    every_s=$(parse_every_secs "$every" 2>/dev/null) || every_s=86400
    if [[ -n $last && $last != "-" && $last != "migrate" ]]; then
      last_ep=$(date -d "$last" +%s 2>/dev/null || echo 0)
      (( now_ep - last_ep < every_s - 300 )) && continue
    fi

    fails_f="$SYNC_STATE_DIR/sync.$id.fails"
    alert_f="$SYNC_STATE_DIR/sync.$id.alerted"
    shrink_f="$SYNC_STATE_DIR/sync.$id.shrink"
    rc=0
    sync_one_source "$id" 0 0 0 || rc=$?

    if [[ $SYNC_STATUS == applied || $SYNC_STATUS == unchanged ]]; then
      alerted=$(cat "$alert_f" 2>/dev/null || echo 0)
      rm -f "$fails_f" "$alert_f" "$shrink_f"
      if [[ $alerted == 1 && -n $TG_TOKEN && -n $TG_CHAT ]]; then
        tg_send "✅ Источник «$name» [$id]: синхронизация восстановлена." || true
      fi
      if [[ $SYNC_STATUS == applied ]]; then
        sync_send_report "$name" "$SYNC_ADDED" "$SYNC_REMOVED" "$SYNC_TOTAL" "$SYNC_SNAP_ID" "$WORK/sync_${id}.cand"
      fi
    elif [[ $SYNC_STATUS == shrink ]]; then
      local sig="${SYNC_OLD_CNT}:${SYNC_NEW_CNT}"
      if [[ $(cat "$shrink_f" 2>/dev/null) != "$sig" ]]; then
        printf '%s' "$sig" >"$shrink_f"
        sync_send_shrink_prompt "$id" "$name" "$SYNC_SHRINK_PCT" "$SYNC_OLD_CNT" "$SYNC_NEW_CNT" "$WORK/sync_${id}.cand"
      fi
    else
      fails=$(cat "$fails_f" 2>/dev/null || echo 0)
      fails=$((fails + 1))
      printf '%s' "$fails" >"$fails_f"
      alerted=$(cat "$alert_f" 2>/dev/null || echo 0)
      if ((fails >= 3)) && [[ $alerted != 1 ]]; then
        printf '1' >"$alert_f"
        if [[ -n $TG_TOKEN && -n $TG_CHAT ]]; then
          tg_send "⚠️ Источник «$name» [$id] недоступен или не парсится уже ${fails} раза подряд ($url). Списки не изменены." || true
        fi
      fi
    fi
  done
  return 0
}

# ═════════════════════════ Доступ, клиенты DoH, защита и swap ═════════════════════════
# Формат doh_clients.conf (TSV): TOKEN  NAME  CREATED  EXPIRES_EPOCH(0=бессрочно)  CLIENT_ID
doh_clients_ensure() {
  mkdir -p "$BASE_DIR" "$BASE_DIR/profiles/clients"
  [[ -f $DOH_CLIENTS_FILE ]] || { : >"$DOH_CLIENTS_FILE"; chmod 600 "$DOH_CLIENTS_FILE"; }
}

client_pick_cid() { # client_pick_cid ИМЯ ТОКЕН [ИСКЛ_ТОКЕН] → уникальный валидный AdGuard ClientID
  local base cand n=2 tok=$2 skip_tok=${3:-}
  base=$(client_slug "$1" "$tok")
  [[ $base == owner ]] && base="user-owner"
  cand=$base
  local -A used=([owner]=1)
  if [[ -s $DOH_CLIENTS_FILE ]]; then
    local t ci
    while IFS=$'\t' read -r t _ _ _ ci; do
      [[ -n $t && $t != "$skip_tok" ]] || continue
      [[ -n $ci ]] && used[$ci]=1
    done <"$DOH_CLIENTS_FILE"
  fi
  while [[ -n ${used[$cand]:-} ]]; do
    cand="${base:0:24}-${n}"
    n=$((n + 1))
  done
  printf '%s' "$cand"
}

doh_clients_migrate() { # дозаполняет поля EXPIRES_EPOCH и CLIENT_ID у записей старого формата (3 колонки)
  doh_clients_ensure
  [[ -s $DOH_CLIENTS_FILE ]] || return 0
  local need=0 tok name created exp cid
  while IFS=$'\t' read -r tok _ _ exp cid; do
    [[ -n $tok ]] || continue
    if [[ -z $exp || ! $exp =~ ^[0-9]+$ ]] || ! valid_client_id "${cid:-}"; then
      need=1; break
    fi
  done <"$DOH_CLIENTS_FILE"
  ((need)) || return 0
  local tmp="$DOH_CLIENTS_FILE.mig"
  : >"$tmp"
  local -A used=([owner]=1)
  while IFS=$'\t' read -r tok name created exp cid; do
    [[ -n $tok ]] || continue
    [[ -n $exp && $exp =~ ^[0-9]+$ ]] || exp=0
    if ! valid_client_id "${cid:-}" || [[ -n ${used[$cid]:-} ]]; then
      local base n=2
      base=$(client_slug "$name" "$tok")
      [[ $base == owner ]] && base="user-owner"
      cid=$base
      while [[ -n ${used[$cid]:-} ]]; do cid="${base:0:24}-${n}"; n=$((n + 1)); done
    fi
    used[$cid]=1
    printf '%s\t%s\t%s\t%s\t%s\n' "$tok" "$name" "${created:-—}" "$exp" "$cid" >>"$tmp"
  done <"$DOH_CLIENTS_FILE"
  mv "$tmp" "$DOH_CLIENTS_FILE"
  chmod 600 "$DOH_CLIENTS_FILE"
}

fmt_client_exp() { # fmt_client_exp EXPIRES_EPOCH [short|full]
  local exp=${1:-0} style=${2:-short} now rem d h m dt
  if [[ -z $exp || ! $exp =~ ^[0-9]+$ || $exp -eq 0 ]]; then
    printf 'бессрочно'
    return 0
  fi
  now=$(date +%s)
  rem=$((exp - now))
  if ((rem <= 0)); then
    printf 'истёк'
    return 0
  fi
  dt=$(date -d "@$exp" '+%d.%m %H:%M' 2>/dev/null || echo "?")
  d=$((rem / 86400)); h=$(( (rem % 86400) / 3600 )); m=$(( (rem % 3600) / 60 ))
  local left=""
  if ((d > 0)); then left="${d}д ${h}ч"
  elif ((h > 0)); then left="${h}ч ${m}м"
  elif ((m > 0)); then left="${m}м"
  else left="<1м"; fi
  if [[ $style == full ]]; then printf 'до %s (осталось %s)' "$dt" "$left"
  else printf 'до %s (%s)' "$dt" "$left"; fi
}

client_lookup() { # client_lookup ТОКЕН|ИМЯ|CID → 5-колоночная строка из doh_clients.conf
  local q=$1 tok name created exp cid
  [[ -s $DOH_CLIENTS_FILE ]] || return 1
  while IFS=$'\t' read -r tok name created exp cid; do
    [[ -n $tok ]] || continue
    [[ -n $exp && $exp =~ ^[0-9]+$ ]] || exp=0
    valid_client_id "${cid:-}" || cid=$(client_slug "$name" "$tok")
    if [[ $tok == "$q" || ${name,,} == "${q,,}" || ${cid,,} == "${q,,}" ]]; then
      printf '%s\t%s\t%s\t%s\t%s\n' "$tok" "$name" "$created" "$exp" "$cid"
      return 0
    fi
  done <"$DOH_CLIENTS_FILE"
  return 1
}

doh_apply_runtime() { # doh_apply_runtime [REWRITE_CONF=0|1]
  local rw_conf=${1:-0}
  local old_map="$WORK/doh_tokens.map.bak" old_conf="$WORK/nginx.conf.bak"
  local cand_map="$WORK/doh_tokens.map.new" cand_conf="$BASE_DIR/nginx/nginx.conf"

  [[ -f $BASE_DIR/nginx/doh_tokens.map ]] && cp -a "$BASE_DIR/nginx/doh_tokens.map" "$old_map"
  cp -a "$BASE_DIR/nginx/nginx.conf" "$old_conf"
  gen_doh_map "$cand_map"

  if ((rw_conf)); then
    write_nginx_conf
    cand_conf="$BASE_DIR/nginx/nginx.conf"
  fi

  if ! nginx_test "$BASE_DIR/nginx/allowed_domains.map" "$cand_map" "$cand_conf" >>"$LOG" 2>&1; then
    cp -a "$old_conf" "$BASE_DIR/nginx/nginx.conf"
    err "Nginx отверг конфигурацию DoH — изменения отменены. Лог: $LOG"
    return 1
  fi

  # Запись на месте (сохраняем inode для bind-mount файла в контейнере)
  cat "$cand_map" >"$BASE_DIR/nginx/doh_tokens.map"
  if ! nginx_reload; then
    cp -a "$old_conf" "$BASE_DIR/nginx/nginx.conf"
    [[ -f $old_map ]] && cat "$old_map" >"$BASE_DIR/nginx/doh_tokens.map"
    nginx_reload >/dev/null 2>&1 || true
    return 1
  fi
  return 0
}

gen_client_profile() { # gen_client_profile ТОКЕН ИМЯ → печатает путь к .mobileconfig
  local tok=$1 name=$2 slug out
  mkdir -p "$BASE_DIR/profiles/clients"
  slug=$(client_slug "$name" "$tok")
  out="$BASE_DIR/profiles/clients/ibradns-${slug}-${tok:0:6}.mobileconfig"
  mobileconfig doh "$out" "$tok" "$name"
  printf '%s' "$out"
}

do_clients() {
  require_installed; load_env
  doh_clients_migrate
  local pub_s sec_s cnt
  [[ ${DOH_PUBLIC:-1} == 1 ]] && pub_s="${YLW}открыт (/dns-query)${RST}" || pub_s="${GRN}закрыт (404)${RST}"
  [[ -n ${DOH_SECRET:-} ]] && sec_s="${GRN}включён${RST} ($(doh_url))  [ClientID: owner]" || sec_s="${DIM}не задан${RST}"
  echo "  ${BLD}Защита и доступы DoH / DoT${RST}"
  info "Публичный /dns-query: $pub_s"
  info "Секретный DoH владельца: $sec_s"
  info "Rate limit DoT (853): ${RATELIMIT:-0} запр/с"
  echo
  cnt=$(awk 'NF' "$DOH_CLIENTS_FILE" | wc -l)
  echo "  ${BLD}Выданные DoH-клиенты ($cnt):${RST}"
  if ((cnt == 0)); then
    info "Клиентов нет. Выдать доступ: sudo ibradns --client-add ИМЯ [7d]"
    return 0
  fi
  local tok name created exp cid exp_s i=0
  while IFS=$'\t' read -r tok name created exp cid; do
    [[ -n $tok ]] || continue
    i=$((i + 1))
    exp_s=$(fmt_client_exp "${exp:-0}" short)
    printf '    %d. %s%s%s  [ID: %s]  выдан: %s  срок: %s\n' "$i" "$BLD" "$name" "$RST" "${cid:-?}" "${created:-—}" "$exp_s"
    printf '       %s%s%s\n' "$DIM" "$(doh_url "$tok")" "$RST"
  done <"$DOH_CLIENTS_FILE"
  return 0
}

do_client_add() { # --client-add ИМЯ [--ttl 7d | 7d]
  require_installed; load_env; need_docker
  ((ENABLE_DOH)) || die "DoH выключен в настройках (ENABLE_DOH=0)."
  local ttl="" ttl_secs=0 exp=0
  local -a name_parts=()
  while (($#)); do
    case $1 in
      --ttl) [[ -n ${2:-} ]] || die "--ttl требует срок (напр. 12h, 7d, 2w)"; ttl=$2; shift 2 ;;
      *) name_parts+=("$1"); shift ;;
    esac
  done
  if [[ -z $ttl && ${#name_parts[@]} -ge 2 ]]; then
    local last_idx=$(( ${#name_parts[@]} - 1 ))
    if parse_ttl_secs "${name_parts[$last_idx]}" >/dev/null 2>&1; then
      ttl=${name_parts[$last_idx]}
      unset "name_parts[$last_idx]"
    fi
  fi
  local name; name=$(norm_source_name "${name_parts[*]}")
  [[ -n $name ]] || die "Укажите имя клиента:  --client-add Антон [7d]"
  if [[ -n $ttl ]]; then
    ttl_secs=$(parse_ttl_secs "$ttl") || die "Некорректный срок «$ttl» (примеры: 30m, 12h, 7d, 2w)"
    exp=$(( $(date +%s) + ttl_secs ))
  fi

  doh_clients_migrate
  if client_lookup "$name" >/dev/null 2>&1; then
    die "Клиент с именем «$name» уже существует (отозвать: --client-remove \"$name\")."
  fi
  local tok created cid prof url
  tok=$(gen_doh_token)
  created=$(date '+%F %H:%M')
  cid=$(client_pick_cid "$name" "$tok")
  cp -a "$DOH_CLIENTS_FILE" "$WORK/doh_clients.bak"
  printf '%s\t%s\t%s\t%s\t%s\n' "$tok" "$name" "$created" "$exp" "$cid" >>"$DOH_CLIENTS_FILE"
  chmod 600 "$DOH_CLIENTS_FILE"
  if ! doh_apply_runtime 0; then
    cp -a "$WORK/doh_clients.bak" "$DOH_CLIENTS_FILE"
    return 1
  fi
  prof=$(gen_client_profile "$tok" "$name")
  url=$(doh_url "$tok")
  printf '%s' "$tok" >"$WORK/last_client_tok"
  printf '%s' "$prof" >"$WORK/last_client_prof"
  ok "Доступ выдан для «$name» (ClientID: $cid, срок: $(fmt_client_exp "$exp" full))"
  info "DoH URL: $url"
  info "Профиль iOS/Mac: $prof"
  info "Windows 11 (PowerShell от администратора): $(win11_ps_cmd "$url")"
}

do_client_remove() { # --client-remove ТОКЕН|ИМЯ|CID
  require_installed; load_env; need_docker
  local q; q=$(norm_source_name "$*")
  [[ -n $q ]] || die "Укажите имя, ClientID или токен клиента:  --client-remove ИМЯ"
  doh_clients_ensure
  local row tok name
  row=$(client_lookup "$q") || die "Клиент не найден: $q"
  IFS=$'\t' read -r tok name _ <<<"$row"
  cp -a "$DOH_CLIENTS_FILE" "$WORK/doh_clients.bak"
  awk -F'\t' -v t="$tok" '$1 != t' "$DOH_CLIENTS_FILE" >"$DOH_CLIENTS_FILE.new" \
    && mv "$DOH_CLIENTS_FILE.new" "$DOH_CLIENTS_FILE"
  chmod 600 "$DOH_CLIENTS_FILE"
  if ! doh_apply_runtime 0; then
    cp -a "$WORK/doh_clients.bak" "$DOH_CLIENTS_FILE"
    return 1
  fi
  rm -f "$BASE_DIR/profiles/clients/"*"-${tok:0:6}.mobileconfig" 2>/dev/null || true
  ok "Доступ отозван: $name (ссылка больше не работает — 404)"
}

do_clients_prune() { # --clients-prune [--quiet] — автоматический отзыв истёкших временных ключей
  local quiet=0
  [[ ${1:-} == --quiet ]] && quiet=1
  is_installed || return 0
  if ((quiet)); then
    mkdir -p "$(dirname "$LOCK_FILE")"
    exec 9>"$LOCK_FILE"
    flock -n 9 || return 0
    LOCK_HELD=1
  else
    take_lock
  fi
  load_env; need_docker
  doh_clients_ensure
  [[ -s $DOH_CLIENTS_FILE ]] || { ((quiet)) || info "Просроченных доступов нет."; return 0; }

  local now tok name exp
  local -a expired_toks=() expired_names=()
  now=$(date +%s)
  while IFS=$'\t' read -r tok name _ exp _; do
    [[ -n $tok ]] || continue
    if [[ ${exp:-0} =~ ^[0-9]+$ && ${exp:-0} -gt 0 && ${exp:-0} -le now ]]; then
      expired_toks+=("$tok")
      expired_names+=("$name")
    fi
  done <"$DOH_CLIENTS_FILE"

  if ((${#expired_toks[@]} == 0)); then
    ((quiet)) || info "Просроченных доступов нет."
    return 0
  fi

  cp -a "$DOH_CLIENTS_FILE" "$WORK/doh_clients.bak"
  awk -F'\t' -v now="$now" '!(($4+0) > 0 && ($4+0) <= now)' "$DOH_CLIENTS_FILE" >"$DOH_CLIENTS_FILE.new" \
    && mv "$DOH_CLIENTS_FILE.new" "$DOH_CLIENTS_FILE"
  chmod 600 "$DOH_CLIENTS_FILE"
  if ! doh_apply_runtime 0; then
    cp -a "$WORK/doh_clients.bak" "$DOH_CLIENTS_FILE"
    return 1
  fi
  for tok in "${expired_toks[@]}"; do
    rm -f "$BASE_DIR/profiles/clients/"*"-${tok:0:6}.mobileconfig" 2>/dev/null || true
  done

  local names_str; names_str=$(printf '%s, ' "${expired_names[@]}"); names_str=${names_str%, }
  log_line "clients-prune: отозваны просроченные ключи: $names_str"
  ((quiet)) || ok "Отозваны просроченные доступы (${#expired_names[@]}): $names_str"
  load_tg
  if [[ -n $TG_TOKEN && -n $TG_CHAT ]]; then
    tg_send "⏳ Срок доступа истёк — автоматически отозваны DoH-ключи: $names_str" || true
  fi
  return 0
}

do_doh_secret() { # --doh-secret on|off|rotate|public-on|public-off
  require_installed; load_env; need_docker
  ((ENABLE_DOH)) || die "DoH выключен в настройках (ENABLE_DOH=0)."
  local act=${1:-}
  [[ -n $act ]] || die "Укажите режим:  --doh-secret on | off | rotate | public-on | public-off"
  local old_sec=$DOH_SECRET old_pub=$DOH_PUBLIC
  case $act in
    on)
      [[ -n $DOH_SECRET ]] || DOH_SECRET=$(gen_doh_token)
      DOH_PUBLIC=0
      ;;
    rotate)
      DOH_SECRET=$(gen_doh_token)
      ;;
    off)
      DOH_SECRET=""
      DOH_PUBLIC=1
      ;;
    public-on)
      DOH_PUBLIC=1
      ;;
    public-off)
      [[ -n $DOH_SECRET ]] || DOH_SECRET=$(gen_doh_token)
      DOH_PUBLIC=0
      ;;
    *)
      die "Неизвестный режим: $act (нужно: on | off | rotate | public-on | public-off)"
      ;;
  esac
  if ! doh_apply_runtime 1; then
    DOH_SECRET=$old_sec; DOH_PUBLIC=$old_pub
    return 1
  fi
  save_env
  gen_profiles >/dev/null
  [[ -f $MONITOR_BIN ]] && install_monitor >/dev/null 2>&1 || true
  ok "DoH обновлён: путь владельца $(doh_url)   (публичный /dns-query: $( ((DOH_PUBLIC)) && echo открыт || echo закрыт ))"
}

do_ratelimit() { # --ratelimit N
  require_installed; ag_login
  local n=${1:-}
  [[ $n =~ ^[0-9]+$ ]] || die "Укажите число запросов в секунду (0 — выкл, например 30):  --ratelimit 30"
  ag_apply_ratelimit "$n" || die "Не удалось применить ratelimit в AdGuard Home (HTTP $AG_CODE)"
  RATELIMIT=$n
  save_env
  if ((n > 0)); then
    ok "Rate limit DoT включён: $n запр/с (контейнер sniproxy и localhost в белом списке)"
  else
    ok "Rate limit DoT выключен (0)"
  fi
}

do_swap() { # --swap [МБ]
  local mb=${1:-1024}
  [[ $mb =~ ^[0-9]+$ && $mb -ge 256 && $mb -le 8192 ]] || die "Укажите размер swap от 256 до 8192 МБ (по умолчанию 1024)."
  local cur_swap avail_mb
  cur_swap=$(awk '/^SwapTotal:/{print int($2/1024)}' /proc/meminfo 2>/dev/null || echo 0)
  if ((cur_swap >= mb - 64)); then
    ok "Swap уже настроен (${cur_swap} МБ)"
    return 0
  fi
  avail_mb=$(df -Pm / | awk 'NR==2{print $4+0}')
  if ((avail_mb < mb + 512)); then
    die "Недостаточно свободного места на / (свободно ${avail_mb} МБ, нужно минимум $((mb + 512)) МБ)."
  fi
  local sf="/swapfile"
  [[ -e $sf ]] && die "Файл $sf уже существует — проверьте swapon --show вручную."
  if ! (fallocate -l "${mb}M" "$sf" 2>>"$LOG" || dd if=/dev/zero of="$sf" bs=1M count="$mb" status=none 2>>"$LOG"); then
    rm -f "$sf"
    die "Не удалось создать $sf. Лог: $LOG"
  fi
  chmod 600 "$sf"
  if ! mkswap "$sf" >>"$LOG" 2>&1 || ! swapon "$sf" >>"$LOG" 2>&1; then
    rm -f "$sf"
    die "Ядро/виртуализация VPS не позволяет включить swap (например, LXC/OpenVZ). Лог: $LOG"
  fi
  grep -q "^$sf " /etc/fstab 2>/dev/null || printf '%s none swap sw 0 0\n' "$sf" >>/etc/fstab
  sysctl -w vm.swappiness=20 >>"$LOG" 2>&1 || true
  printf 'vm.swappiness=20\n' >/etc/sysctl.d/99-ibradns-swap.conf 2>/dev/null || true
  ok "Swap создан и включён: ${mb} МБ ($sf, swappiness=20)"
}

# ═════════════════════════ устройства и сервер ═════════════════════════
do_profile() {
  require_installed; load_env; gen_profiles
  echo "    scp root@$VPS_IP:$BASE_DIR/profiles/ibradns-$( ((ENABLE_DOH)) && echo doh || echo dot ).mobileconfig ~/Downloads/"
  hint "DoH-профиль работает и там, где заблокирован порт 853. Профиль можно также получить в Telegram: /profile"
}

do_monitor() {
  require_installed; load_env
  run "Установка сторожа" install_monitor
  ok "Сторож обновлён: проверки каждые 5 минут"
}

do_bot_setup() {
  require_installed; load_env
  systemctl stop ibradns-bot.service >/dev/null 2>&1 || true
  tg_setup
  save_tg
  if [[ -n $TG_TOKEN && -n $TG_CHAT ]]; then
    run "Запуск Telegram-бота" install_bot_unit
    ok "Бот работает. Откройте его в Telegram и напишите /help"
  else
    remove_bot_unit
    warn "Telegram-бот отключён"
  fi
}

do_update() {
  require_installed; load_env; need_docker
  local img new changed=0
  local -A old
  for img in "$IMG_AGH" "$IMG_NGINX"; do
    old[$img]=$(docker image inspect -f '{{.Id}}' "$img" 2>/dev/null)
  done
  run "Загрузка свежих образов" compose_pull
  for img in "$IMG_AGH" "$IMG_NGINX"; do
    new=$(docker image inspect -f '{{.Id}}' "$img" 2>/dev/null)
    [[ $new != "${old[$img]}" ]] && changed=1
  done
  ((changed)) || { ok "Уже установлены последние версии"; return 0; }
  run "Проверка конфигурации Nginx на новой версии" nginx_test
  rm -rf "$BASE_DIR/adguard/conf.pre-update"
  cp -a "$BASE_DIR/adguard/conf" "$BASE_DIR/adguard/conf.pre-update"
  run "Пересоздание контейнеров" compose_up
  if wait_for_tests 60; then
    rm -rf "$BASE_DIR/adguard/conf.pre-update"
    ok "Обновление прошло успешно"; docker image prune -f >>"$LOG" 2>&1
  else
    warn "Проверки не прошли — откатываюсь на прежние образы и конфиг AdGuard"
    docker stop adguardhome >>"$LOG" 2>&1 || true
    if [[ -d $BASE_DIR/adguard/conf.pre-update ]]; then
      rm -rf "$BASE_DIR/adguard/conf"
      mv "$BASE_DIR/adguard/conf.pre-update" "$BASE_DIR/adguard/conf"
    fi
    for img in "${!old[@]}"; do [[ -n ${old[$img]} ]] && docker tag "${old[$img]}" "$img" >>"$LOG" 2>&1; done
    (cd "$BASE_DIR" && "${DC[@]}" up -d --force-recreate >>"$LOG" 2>&1)
    wait_for_tests 60 && ok "Откат выполнен, сервис работает на прежних версиях" || err "После отката тоже есть проблемы — смотрите $LOG"
  fi
}

# ── Резервные копии: архив шифруется AES-256; Telegram-токен, сертификаты и пароль шифрования в архив не попадают ──
ensure_backup_pass() {
  [[ -s $BASE_DIR/backup.pass ]] && return 0
  tr -dc 'A-Za-z0-9' </dev/urandom | head -c 24 >"$BASE_DIR/backup.pass"
  chmod 600 "$BASE_DIR/backup.pass"
}

make_backup() { # make_backup ФАЙЛ.tar.gz.enc
  local out=$1 tmp="$WORK/backup.tar.gz"
  ensure_backup_pass
  tar czf "$tmp" -C / \
    --exclude='opt/ibradns/telegram.conf' --exclude='opt/ibradns/monitor.conf' \
    --exclude='opt/ibradns/backup.pass' --exclude='opt/ibradns/bot' \
    --exclude='opt/ibradns/snapshots' \
    --exclude='opt/ibradns/.lock' --exclude='opt/ibradns/webroot' --exclude='opt/ibradns/adguard/work' \
    opt/ibradns 2>>"$LOG" || die "Не удалось собрать архив"
  openssl enc -aes-256-cbc -pbkdf2 -iter 200000 -salt -pass "file:$BASE_DIR/backup.pass" \
    -in "$tmp" -out "$out" 2>>"$LOG" || die "Не удалось зашифровать архив"
  rm -f "$tmp"
}

do_backup() {
  require_installed; load_env
  take_lock
  local out
  out=${1:-/root/ibradns-backup-$(date +%F_%H%M).tar.gz.enc}
  make_backup "$out"
  chmod 600 "$out"
  ok "Бэкап: $out ($(du -h "$out" | cut -f1))"
  warn "Пароль шифрования: sudo ibradns --backup-pass (после удаления ibradns команда будет недоступна — сохраните пароль в менеджере паролей, без него архив не открыть)."
  hint "Скачать на Mac:  scp root@$VPS_IP:$out ~/Downloads/"
}

backup_before_wipe() {
  local cancel_msg=${1:-"Удаление отменено."}
  local out
  out="/root/ibradns-backup-$(date +%F_%H%M).tar.gz.enc"
  local pass_out="${out%.tar.gz.enc}.pass"
  do_backup "$out"
  install -m 600 "$BASE_DIR/backup.pass" "$pass_out"
  warn "Пароль бэкапа: $(cat "$BASE_DIR/backup.pass")"
  confirm "Вы сохранили пароль? (копия: $pass_out)" n || { warn "$cancel_msg"; exit 0; }
}

do_backup_pass() {
  require_installed; ensure_backup_pass
  echo "  Пароль шифрования бэкапов:"
  echo "    $(cat "$BASE_DIR/backup.pass")"
  hint "Храните его отдельно от сервера (менеджер паролей)."
}

do_password() {
  require_installed; load_env
  echo "  Логин:  $ADMIN_USER"
  echo "  Пароль: $ADMIN_PASS"
  hint "Панель: ssh -L 3000:127.0.0.1:3000 root@$VPS_IP  →  http://localhost:3000"
}

do_logs() {
  require_installed
  echo "  ${BLD}Журнал ibradns (последние строки):${RST}"
  tail -n 60 "$LOG" | sed 's/^/    /'
  echo "  ${BLD}sniproxy:${RST}"
  docker logs --tail 30 sniproxy 2>&1 | sed 's/^/    /'
  echo "  ${BLD}adguardhome:${RST}"
  docker logs --tail 30 adguardhome 2>&1 | sed 's/^/    /'
}

# Проверка архива без «tar | grep -q»: grep -q обрывает поток tar, и при pipefail настоящий бэкап отвергался
backup_is_ibradns() { # backup_is_ibradns АРХИВ
  tar tzf "$1" >"$WORK/restore.list" 2>/dev/null || return 1
  tar tvzf "$1" >"$WORK/restore.vlist" 2>/dev/null || return 1
  grep -qE '^opt/(ibradns|smartdns)/\.env$' "$WORK/restore.list" || return 1
  awk '
    {
      p = $0
      if (p ~ /^\//) exit 1
      if (p ~ /(^|\/)\.\.(\/|$)/) exit 1
      if (p !~ /^opt\/(ibradns|smartdns)(\/|$)/) exit 1
    }
  ' "$WORK/restore.list" || return 1
  awk '
    function norm_ok(base, tgt,    full, parts, stack, n, i, top, c, res) {
      if (tgt ~ /^\//) full = substr(tgt, 2)
      else full = (base == "" ? tgt : base "/" tgt)
      n = split(full, parts, "/")
      top = 0
      for (i = 1; i <= n; i++) {
        c = parts[i]
        if (c == "" || c == ".") continue
        if (c == "..") {
          if (top == 0) return 0
          top--
        } else {
          stack[++top] = c
        }
      }
      if (top < 2) return 0
      res = stack[1] "/" stack[2]
      return (res == "opt/ibradns" || res == "opt/smartdns")
    }
    {
      t = substr($1, 1, 1)
      if (t != "-" && t != "d" && t != "l" && t != "h") exit 1
      line = $0
      sub(/^[^ ]+ +[^ ]+ +[^ ]+ +[0-9-]+ +[0-9:]+ +/, "", line)
      if (t == "l") {
        pos = index(line, " -> ")
        if (pos == 0) exit 1
        src = substr(line, 1, pos - 1)
        tgt = substr(line, pos + 4)
        base = src; sub(/\/[^\/]*$/, "", base); if (base == src) base = ""
        if (!norm_ok(base, tgt)) exit 1
      } else if (t == "h") {
        pos = index(line, " link to ")
        if (pos == 0) exit 1
        tgt = substr(line, pos + 9)
        if (tgt ~ /^\// || tgt ~ /(^|\/)\.\.(\/|$)/) exit 1
        if (tgt !~ /^opt\/(ibradns|smartdns)(\/|$)/) exit 1
      }
    }
  ' "$WORK/restore.vlist" || return 1
  return 0
}

# Старая установка (ibradns или smartdns) не удаляется, а переносится в /root — откат остаётся возможен
stash_old_install() {
  local dst
  dst="/root/ibradns-old-$(date +%F_%H%M%S)"
  mkdir -p "$dst"
  docker rm -f sniproxy adguardhome >>"$LOG" 2>&1 || true
  remove_bot_unit; remove_monitor; remove_hooks
  if [[ -d $BASE_DIR ]]; then mv "$BASE_DIR" "$dst/"; fi
  if [[ -d /opt/smartdns ]]; then mv /opt/smartdns "$dst/"; fi
  if [[ -f /usr/local/sbin/smartdns ]]; then mv /usr/local/sbin/smartdns "$dst/"; fi
  ok "Старая установка сохранена в $dst (там файлы с паролями — удалите, когда всё проверите)"
}

do_restore() {
  local file=${1:-}
  [[ -f $file ]] || die "Укажите файл бэкапа:  --restore /путь/ibradns-backup.tar.gz.enc"
  local plain="$WORK/restore.tar.gz" pass=""
  if [[ $file == *.enc ]]; then
    pass=${IBRADNS_BACKUP_PASS:-}
    if [[ -z $pass ]]; then
      ((NONINTERACTIVE)) && die "Укажите пароль бэкапа в переменной IBRADNS_BACKUP_PASS."
      read -r -s -p "  Пароль от бэкапа: " pass; echo
    fi
    printf '%s' "$pass" >"$WORK/bk.pass"; chmod 600 "$WORK/bk.pass"
    openssl enc -d -aes-256-cbc -pbkdf2 -iter 200000 -pass "file:$WORK/bk.pass" -in "$file" -out "$plain" 2>>"$LOG" \
      || die "Не удалось расшифровать бэкап: неверный пароль или повреждённый файл."
  else
    cp "$file" "$plain"   # архив версии 2.0 и smartdns (без шифрования)
  fi
  backup_is_ibradns "$plain" || die "Это не безопасный бэкап ibradns или smartdns (либо архив повреждён)."

  STEP_TOTAL=6
  title "Подготовка сервера"
  os_check; install_base_utils
  if [[ -d $BASE_DIR || -d /opt/smartdns ]]; then
    warn "На этом сервере уже есть установка (ibradns или smartdns)."
    confirm "Заменить её содержимым бэкапа? Старая установка будет перенесена в /root" n || exit 0
    stash_old_install
  fi

  title "Распаковка бэкапа"
  tar xzf "$plain" -C / --no-same-owner || die "Не удалось распаковать архив."
  if [[ -d /opt/smartdns && ! -d $BASE_DIR ]]; then mv /opt/smartdns "$BASE_DIR"; fi
  load_env
  if [[ -n $pass ]]; then printf '%s' "$pass" >"$BASE_DIR/backup.pass"; chmod 600 "$BASE_DIR/backup.pass"; fi
  ok "Восстановлены настройки домена $DOMAIN"
  OPEN_UFW=0; ENABLE_MONITOR=1

  step_packages

  title "Адрес сервера"
  local det det6 old4=$VPS_IP old6=$VPS_IP6
  det=$(detect_ip) || det=$VPS_IP
  while :; do
    ask VPS_IP "Внешний IPv4 этого сервера" "$det"
    valid_ipv4 "$VPS_IP" && break
    ((NONINTERACTIVE)) && die "Неверный IPv4: $VPS_IP"
    err "Неверный формат IPv4."
  done
  VPS_IP6=""
  if det6=$(detect_ip6); then VPS_IP6=$det6; fi
  if [[ $VPS_IP != "$old4" ]]; then
    warn "IP изменился: $old4 → $VPS_IP. Перенаправьте A-запись $DOMAIN на $VPS_IP."
    EXTRA_OURS="$old4 $old6"
  fi
  [[ $(resolve_a "$DOMAIN") == "$VPS_IP" ]] || warn "A-запись $DOMAIN пока указывает не на этот сервер."
  save_env
  check_ports

  title "Сертификат"
  if [[ -f /etc/letsencrypt/live/$DOMAIN/fullchain.pem ]]; then
    ok "Сертификат для $DOMAIN на месте"
  else
    FAIL_HINT="Проверьте A-запись $DOMAIN → $VPS_IP и открытый порт 80."
    run "Выпуск сертификата для $DOMAIN" issue_cert
  fi
  switch_renewal_to_webroot || warn "Не удалось переключить продление на webroot"
  install_hooks

  title "Запуск сервисов"
  doh_clients_migrate
  gen_nginx_map
  gen_doh_map
  step_containers
  write_auth
  run "Ожидание AdGuard Home" wait_ag_auth
  ag_tls || warn "AdGuard не принял сертификат (HTTP $AG_CODE)"
  sync_rules
  gen_profiles; pick_test_domain; save_env
  if confirm "Установить сторож?" y; then run "Установка сторожа" install_monitor; fi
  install_self
  if [[ -s $SOURCES_FILE ]]; then
    install_sync_timer
    ok "Таймер синхронизации источников включён (ibradns-sync.timer)"
  fi
  mark_done finished
  title "Проверка"
  run_tests && ok "Восстановление завершено" || warn "Часть проверок не прошла (если DNS-запись ещё не обновилась — это нормально)"
  check_cert_renewal
  hint "Telegram-токен в бэкап не входит: для бота запустите sudo ibradns --bot"
}

# ── Самообновление скрипта с GitHub (проверка синтаксиса до замены) ──
do_self_update() { # --self-update [URL] [--force]
  local url="$REPO_RAW_URL" force=0 custom=0
  while (($#)); do
    case $1 in
      --force) force=1; shift ;;
      -*) die "Неизвестный параметр для --self-update: $1" ;;
      *) url=$1; custom=1; shift ;;
    esac
  done
  if ((!custom)) && [[ $REPO_SLUG == USERNAME/* ]]; then
    die "Репозиторий для автообновления не задан (REPO_SLUG=$REPO_SLUG). Укажите URL: sudo ibradns --self-update https://raw.githubusercontent.com/<user>/ibradns/main/ibradns.sh"
  fi
  valid_http_url "$url" || die "Некорректный URL для обновления: $url"

  local tmp="$WORK/ibradns.new" new_ver=""
  run "Загрузка свежей версии ibradns" curl -fsSL -m 30 --max-filesize 2000000 "$url" -o "$tmp"
  head -n1 "$tmp" | grep -q '^#!/usr/bin/env bash' || die "Загруженный файл не похож на скрипт ibradns."
  new_ver=$(sed -n 's/^readonly IBR_VERSION="\([^"]*\)".*/\1/p' "$tmp" | head -n1)
  [[ -n $new_ver ]] || die "Не удалось определить версию в загруженном скрипте."
  bash -n "$tmp" 2>>"$LOG" || die "Загруженный скрипт содержит синтаксическую ошибку — обновление отменено."

  if [[ $new_ver == "$IBR_VERSION" ]] && ((!force)); then
    ok "Уже установлена актуальная версия ibradns v$IBR_VERSION (принудительно: --self-update --force)"
    return 0
  fi

  mkdir -p "$(dirname "$SELF_BIN")"
  install -m 755 "$tmp" "$SELF_BIN.new" && mv -f "$SELF_BIN.new" "$SELF_BIN"
  ok "Скрипт обновлён: v$IBR_VERSION → v$new_ver ($SELF_BIN)"

  if is_installed; then
    if ((!NONINTERACTIVE)) && [[ -t 0 ]]; then
      if confirm "Применить изменения новой версии к текущей установке (ibradns --upgrade)?" y; then
        exec 9>&- 2>/dev/null || true
        LOCK_HELD=""
        exec "$SELF_BIN" --upgrade
      fi
    else
      hint "Для применения изменений к конфигам выполните: sudo ibradns --upgrade"
    fi
  fi
}

# ── Обновление существующей установки до текущей версии (конфиги, хуки, правила) ──
do_upgrade() {
  require_installed; load_env; need_docker
  take_lock
  mkdir -p "$WEBROOT/.well-known/acme-challenge"
  sync_builtin_companions
  local -a heavy_cur=()
  mapfile -t heavy_cur < <(find_heavy_roots_in_list)
  if ((${#heavy_cur[@]})); then
    warn "В списке прокси есть «тяжёлые» корни: ${heavy_cur[*]} — могут замедлять обычные сайты (убрать: sudo ibradns --remove-domain ${heavy_cur[0]#.})"
  fi
  doh_clients_migrate
  gen_nginx_map
  gen_doh_map
  switch_renewal_to_webroot && ok "Продление: webroot через nginx (без остановки прокси)" \
    || warn "Не удалось переключить продление на webroot"
  install_hooks
  if command -v ufw >/dev/null 2>&1 && ufw status 2>/dev/null | grep -q 'Status: active'; then
    if ufw reject 443/udp >>"$LOG" 2>&1; then
      UFW_MANAGED=1; save_env
      ok "UFW: добавлен REJECT на 443/udp (быстрый откат QUIC → HTTP/2)"
    else
      warn "Не удалось добавить REJECT на 443/udp в UFW"
    fi
  fi
  write_auth
  step_containers
  nginx_reload || warn "Не удалось перезагрузить Nginx — проверьте docker logs sniproxy"
  run "Ожидание AdGuard Home" wait_ag_auth
  ag_tls || warn "AdGuard не принял сертификат (HTTP $AG_CODE)"
  ag_dns_config upgrade || warn "Не удалось обновить DNS-настройки AdGuard (HTTP $AG_CODE)"
  ag_filtering_config || warn "Не удалось обновить интервал подписок блок-листов (HTTP $AG_CODE)"
  sync_rules
  gen_profiles
  install_self
  if [[ -f $MONITOR_BIN ]]; then run "Обновление сторожа" install_monitor; fi
  # Миграция LIST_URL в синхронизируемый источник (первый sync только привязывает, ничего не удаляя)
  if [[ -n ${LIST_URL:-} && ! -s $SOURCES_FILE ]] && valid_http_url "$LIST_URL"; then
    info "Обнаружен сохранённый URL списка: $LIST_URL"
    if confirm "Зарегистрировать его как синхронизируемый источник (удаления начнутся со 2-й синхронизации)?" y; then
      local mname; mname=$(url_default_name "$LIST_URL")
      register_source_entry "$LIST_URL" "${mname:-hosts}" "24h" "migrate"
      local mid; mid=$(cat "$WORK/last_src_id")
      ok "Источник зарегистрирован [$mid]. Выполняю первую привязку доменов…"
      sync_one_source "$mid" 0 0 0 || warn "Первая привязка не удалась — повторите позже: sudo ibradns --sync $mid"
    fi
  elif [[ -s $SOURCES_FILE ]]; then
    install_sync_timer
  fi
  load_tg
  if [[ -n $TG_TOKEN && -n $TG_CHAT ]]; then run "Обновление Telegram-бота" install_bot_unit; fi
  run_tests && ok "ibradns обновлён до версии $IBR_VERSION" || warn "Обновлено, но часть проверок не прошла — см. выше"
  check_cert_renewal
}

wipe_install() {
  docker rm -f sniproxy adguardhome >>"$LOG" 2>&1 || true
  remove_bot_unit; remove_monitor; remove_hooks
  rm -rf "$BASE_DIR" /opt/smartdns /usr/local/sbin/smartdns
  ok "Предыдущая установка удалена"
}

do_uninstall() {
  echo; warn "Будут удалены контейнеры, каталог $BASE_DIR, сторож, таймер синхронизации, Telegram-бот и хуки продления сертификата."
  confirm "Продолжить удаление?" n || exit 0
  local dom="" ufw_m=0 img_agh=$IMG_AGH img_ng=$IMG_NGINX
  if [[ -f $ENV_FILE ]]; then
    dom=$(safe_get_env DOMAIN "$ENV_FILE")
    ufw_m=$(safe_get_env UFW_MANAGED "$ENV_FILE")
    img_agh=$(safe_get_env IMG_AGH "$ENV_FILE"); img_agh=${img_agh:-$IMG_AGH}
    img_ng=$(safe_get_env IMG_NGINX "$ENV_FILE"); img_ng=${img_ng:-$IMG_NGINX}
  fi
  if is_installed && confirm "Сделать зашифрованный бэкап перед удалением?" y; then
    backup_before_wipe "Удаление отменено."
  fi
  docker rm -f sniproxy adguardhome >>"$LOG" 2>&1 || true
  remove_bot_unit; remove_monitor; remove_hooks; restore_resolved
  rm -rf "$BASE_DIR"; rm -f "$SELF_BIN" "$LOGROTATE_CONF"
  ok "Контейнеры, каталог, сторож и бот удалены"
  if [[ $ufw_m == 1 ]] && command -v ufw >/dev/null 2>&1 && ufw status 2>/dev/null | grep -q 'Status: active'; then
    if confirm "Удалить добавленные ibradns правила UFW (80/tcp, 443/tcp, 853/tcp, reject 443/udp)?" y; then
      { ufw delete allow 80/tcp; ufw delete allow 443/tcp; ufw delete allow 853/tcp; ufw delete reject 443/udp; } >>"$LOG" 2>&1 || true
      ok "Правила UFW удалены"
    fi
  fi
  if [[ -n $dom ]] && confirm "Удалить сертификат Let's Encrypt для $dom?" n; then
    certbot delete --cert-name "$dom" --non-interactive >>"$LOG" 2>&1 && ok "Сертификат удалён"
  fi
  info "Образы Docker оставлены (удалить: docker rmi $img_ng $img_agh)."
}

# ═════════════════════════ установка: оркестрация ═════════════════════════
step_finish() {
  mark_done finished
  save_env
  {
    echo "ibradns v$IBR_VERSION — данные установки ($(date '+%F %T'))"
    echo "Домен:         $DOMAIN"
    echo "IP VPS:        $VPS_IP${VPS_IP6:+ / $VPS_IP6}"
    echo "Админ:         $ADMIN_USER (пароль: sudo ibradns --password)"
    echo "Панель:        ssh -L 3000:127.0.0.1:3000 root@$VPS_IP  →  http://localhost:3000"
    echo "Профили iOS:   $BASE_DIR/profiles/"
    echo "Автор:         $AUTHOR ($AUTHOR_URL)"
  } >"$BASE_DIR/INFO.txt"; chmod 600 "$BASE_DIR/INFO.txt"
  rm -f "$ANSWERS_FILE"   # пароль остаётся только в .env (права 600)

  echo; printf '%s' "$GRN$BLD"
  cat <<'EOF'
  ╔════════════════════════════════════════════════════════════╗
  ║                    УСТАНОВКА ЗАВЕРШЕНА                     ║
  ╚════════════════════════════════════════════════════════════╝
EOF
  printf '%s\n' "$RST"
  echo "  ${BLD}Подключение устройств:${RST}"
  echo "    ${CYN}Android 9+${RST}    Настройки → Сеть → Частный DNS → имя хоста:  ${BLD}$DOMAIN${RST}"
  echo "    ${CYN}iPhone / Mac${RST}  профиль из $BASE_DIR/profiles/ (инструкция ниже)"
  echo "    ${CYN}Keenetic${RST}      Интернет-фильтр → Настройка DNS → DoT:  ${BLD}tls://$DOMAIN${RST}"
  ((ENABLE_DOH)) && echo "    ${CYN}Браузеры/DoH${RST}  ${BLD}$(doh_url)${RST}  (Chrome, Edge, Firefox → «Безопасный DNS»)"
  echo
  echo "  ${BLD}Профиль на iPhone одной командой с Mac:${RST}"
  echo "    scp root@$VPS_IP:$BASE_DIR/profiles/ibradns-$( ((ENABLE_DOH)) && echo doh || echo dot ).mobileconfig ~/Downloads/"
  echo "    ${DIM}→ отправьте файл на iPhone через AirDrop → Настройки → «Профиль загружен» → Установить${RST}"
  echo
  echo "  ${BLD}Панель AdGuard Home${RST} (только через SSH-туннель):"
  echo "    ssh -L 3000:127.0.0.1:3000 root@$VPS_IP   →   http://localhost:3000"
  if ((PASS_GENERATED)); then
    echo "    Логин: ${BLD}$ADMIN_USER${RST}   Пароль: ${YLW}${ADMIN_PASS}${RST}  ${DIM}(показать позже: sudo ibradns --password)${RST}"
  else
    echo "    Логин: ${BLD}$ADMIN_USER${RST}   Пароль: тот, что вы задали  ${DIM}(показать: sudo ibradns --password)${RST}"
  fi
  echo
  echo "  ${BLD}Управление:${RST}  sudo ibradns          ${DIM}(меню с дашбордом)${RST}"
  echo "    sudo ibradns --add-domain example.com   ${DIM}добавить сайт в прокси${RST}"
  echo "    sudo ibradns --status | --test | --backup | --update | --upgrade"
  if [[ -n $TG_TOKEN && -n $TG_CHAT ]]; then
    echo "    ${GRN}Telegram-бот работает:${RST} откройте бота и напишите /help"
  else
    echo "    ${DIM}Telegram-бот не настроен: sudo ibradns --bot${RST}"
  fi
  echo
  echo "  ${BLD}Не забудьте:${RST} у хостера (облачный файрвол) должны быть открыты 80, 443 и 853 TCP."
  echo "  ${DIM}Лог: $LOG${RST}"
  echo
}

run_step() { # run_step имя "Заголовок" функция
  local name=$1 text=$2 fn=$3
  if is_done "$name"; then title "$text" "(уже выполнено)"; return 0; fi
  title "$text"
  "$fn" || die "Шаг «$text» завершился с ошибкой. Лог: $LOG (повторный запуск продолжит с этого места)"
  mark_done "$name"
}

do_install() {
  if [[ -n $CONFIG_FILE ]]; then CONFIG_MODE=1; NONINTERACTIVE=1; fi
  take_lock

  if is_installed; then
    warn "ibradns уже установлен ($(safe_get_env DOMAIN "$ENV_FILE"))."
    hint "Для обновления без потери данных:  sudo ibradns --upgrade"
    if ((FORCE_REINSTALL)) && { ((NONINTERACTIVE)) || [[ ! -t 0 ]]; }; then
      :
    elif ((FORCE_REINSTALL)); then
      confirm "Точно удалить все данные ibradns?" n || { info "Ничего не изменено."; exit 0; }
      confirm "Сначала сделать зашифрованный бэкап?" y && backup_before_wipe "Переустановка отменена."
    elif ((!NONINTERACTIVE)) && confirm "Переустановить с нуля? (всё будет удалено)" n; then
      confirm "Сначала сделать зашифрованный бэкап?" y && backup_before_wipe "Переустановка отменена."
    else
      info "Ничего не изменено."; exit 0
    fi
    wipe_install
  elif [[ -d /opt/smartdns ]]; then
    warn "Обнаружена старая установка Smart DNS в /opt/smartdns."
    if ((FORCE_REINSTALL)) && { ((NONINTERACTIVE)) || [[ ! -t 0 ]]; }; then
      wipe_install
    elif ((!NONINTERACTIVE)) && confirm "Удалить старый Smart DNS и установить ibradns?" y; then
      wipe_install
    else
      info "Отменено."; exit 0
    fi
  elif [[ -f $ANSWERS_FILE && -f $STATE_FILE ]]; then
    info "Найдена незавершённая установка (выполнено: $(paste -sd, "$STATE_FILE"))."
    if confirm "Продолжить с места остановки?" y; then load_answers; else wipe_install; fi
  elif [[ -d $BASE_DIR ]]; then
    rm -rf "$BASE_DIR"   # мусор от прерванного запуска до мастера
  fi

  run_step system     "Проверка системы и базовые утилиты"   step_system
  run_step wizard     "Настройка параметров"                 step_wizard
  run_step packages   "Установка Docker и certbot"           step_packages
  run_step cert       "TLS-сертификат Let's Encrypt"         step_cert
  run_step lists      "Формирование списков доменов"         step_lists
  run_step containers "Конфигурация и запуск контейнеров"    step_containers
  run_step adguard    "Настройка AdGuard Home через API"     step_adguard
  run_step extras     "Профили, сторож, бот, команда ibradns" step_extras
  title "Проверка работоспособности"; step_verify
  step_finish
}

# ═════════════════════════ Telegram-бот ═════════════════════════
# Long polling через getUpdates на bash + curl + jq. Отвечает только владельцу (TG_CHAT),
# который привязан одноразовым кодом при настройке. Остальные сообщения игнорируются.
# Навигация обновляет экран на месте (editMessageText), долгие операции идут в фоне под общим lock.

BOT_MSG_ID=""

# JSON-клавиатуры собираем в bash: все подписи и callback_data заданы кодом
bot_btn() { printf '{"text":"%s","callback_data":"%s"}' "$1" "$2"; }
bot_row() { local IFS=,; printf '%s' "$*"; }
bot_kb()  { local out="" row; for row in "$@"; do out+="${out:+,}[$row]"; done; printf '{"inline_keyboard":[%s]}' "$out"; }

KB_MAIN=$(bot_kb \
  "$(bot_row "$(bot_btn '📱 Подключить' m_conn)" "$(bot_btn '🌐 Сайты и списки' m_sites)")" \
  "$(bot_row "$(bot_btn '🛡 Блокировка рекламы' m_ads)" "$(bot_btn '👥 Доступ и защита' acl)")" \
  "$(bot_row "$(bot_btn '⚙️ Сервер и статус' m_srv)" "$(bot_btn '❓ Помощь' m_help)")")

KB_CANCEL=$(bot_kb "$(bot_row "$(bot_btn '✖️ Отмена' cancel)")")

# tg_send_html ТЕКСТ [JSON-клавиатура] — отправка HTML-сообщения (<code> копируется одним нажатием)
tg_send_html() {
  local text=${1:0:3900} kb=${2:-}
  local -a a=(-d "chat_id=$TG_CHAT" --data-urlencode "text=$text" -d parse_mode=HTML -d disable_web_page_preview=true)
  [[ -n $kb ]] && a+=(--data-urlencode "reply_markup=$kb")
  tg_api sendMessage "${a[@]}" >/dev/null
}

# tg_screen HTML_ТЕКСТ [JSON-клавиатура] — при нажатии кнопки редактирует экран на месте, иначе шлёт новое сообщение
tg_screen() {
  local text=${1:0:3900} kb=${2:-} resp=""
  if [[ -n ${BOT_MSG_ID:-} ]]; then
    local -a a=(-d "chat_id=$TG_CHAT" -d "message_id=$BOT_MSG_ID" --data-urlencode "text=$text" -d parse_mode=HTML -d disable_web_page_preview=true)
    [[ -n $kb ]] && a+=(--data-urlencode "reply_markup=$kb")
    resp=$(curl -sS -m 30 -K <(printf 'url = "https://api.telegram.org/bot%s/editMessageText"\n' "$TG_TOKEN") "${a[@]}" 2>>"$LOG")
    if jq -e '.ok == true' >/dev/null 2>&1 <<<"$resp"; then
      return 0
    fi
    if grep -qi 'message is not modified' <<<"$resp"; then
      return 0
    fi
  fi
  tg_send_html "$text" "$kb"
}

# bot_prompt РЕЖИМ HTML_ТЕКСТ — запросить ввод у пользователя с кнопкой «✖️ Отмена»
bot_prompt() {
  local mode=$1 text=$2
  printf '%s' "$mode" >"$BOT_STATE/awaiting"
  tg_screen "$text" "$KB_CANCEL"
}

# pend_new ДЕЙСТВИЕ [ДАННЫЕ…] → короткий токен (callback_data Telegram ограничены 64 байтами)
pend_new() {
  local tok
  tok=$(tr -dc 'a-f0-9' </dev/urandom | head -c 10)
  mkdir -p "$BOT_STATE/pend"
  { printf '%s\n' "$1"; shift; printf '%s\n' "$@"; } >"$BOT_STATE/pend/$tok"
  find "$BOT_STATE/pend" -type f -mmin +120 -delete 2>/dev/null
  printf '%s' "$tok"
}

# bot_ask HTML_ТЕКСТ ДЕЙСТВИЕ [ДАННЫЕ…] — подтверждение кнопками «Да / Нет»
bot_ask() {
  local text=$1 act=$2; shift 2
  local tok; tok=$(pend_new "$act" "$@")
  tg_send_html "$text" "$(bot_kb "$(bot_row "$(bot_btn '✅ Да' "ok:$tok")" "$(bot_btn '✖️ Нет' "no:$tok")")")"
}

# bg_op НАЗВАНИЕ КОМАНДА [АРГУМЕНТЫ…] — в фоне, под блокировкой; итог отправляется в чат
bg_op() {
  local title=$1; shift
  (
    mkdir -p "$(dirname "$LOCK_FILE")"
    exec 9>"$LOCK_FILE"
    if ! flock -w 120 9; then tg_send "⏳ Другая операция ещё выполняется, повторите позже."; exit 0; fi
    LOCK_HELD=1
    tg_send "⏳ $title…"
    local out rc nl=$'\n' tail_txt=""
    out=$("$@" 2>&1); rc=$?
    out=$(printf '%s' "$out" | sed -E $'s/\x1b\\[[0-9;]*[A-Za-z]//g; s/[0-9]{6,}:[A-Za-z0-9_-]{30,}/<токен>/g' | tail -c 3300)
    [[ -n $out ]] && tail_txt=":${nl}${out}"
    if ((rc == 0)); then
      tg_send "✅ $title — готово${tail_txt}" "$(bot_kb "$(bot_row "$(bot_btn '🏠 Главное меню' menu)")")"
    else
      tg_send "❌ $title — ошибка${tail_txt}" "$(bot_kb "$(bot_row "$(bot_btn '🏠 Главное меню' menu)")")"
    fi
  ) </dev/null &
}

# bg_op_custom — фоновая операция под lock, сама отправляет итог; при неожиданном сбое (die) сообщает ошибку в чат
bg_op_custom() {
  local title=$1; shift
  (
    mkdir -p "$(dirname "$LOCK_FILE")"
    exec 9>"$LOCK_FILE"
    if ! flock -w 120 9; then tg_send "⏳ Другая операция ещё выполняется, повторите позже."; exit 0; fi
    LOCK_HELD=1
    tg_send "⏳ $title…"
    local errf="$WORK/bg_custom_${BASHPID}.out" rc=0 tail_err=""
    "$@" >"$errf" 2>&1 || rc=$?
    cat "$errf" >>"$LOG" 2>/dev/null || true
    if ((rc != 0)) && ! grep -q '^__BOT_REPORTED__$' "$errf" 2>/dev/null; then
      tail_err=$(sed -E $'s/\x1b\\[[0-9;]*[A-Za-z]//g; s/[0-9]{6,}:[A-Za-z0-9_-]{30,}/<токен>/g' "$errf" | tail -n 10 | tail -c 1500)
      tg_send "❌ $title — ошибка${tail_err:+:$'\n'$tail_err}" "$(bot_kb "$(bot_row "$(bot_btn '🏠 Главное меню' menu)")")"
    fi
    rm -f "$errf"
  ) </dev/null &
}

is_owner() { # is_owner JSON — отправитель = владелец и это личный чат
  local uid ctype
  uid=$(jq -r '(.message.from.id // .callback_query.from.id // 0)' <<<"$1")
  ctype=$(jq -r '(.message.chat.type // .callback_query.message.chat.type // "")' <<<"$1")
  [[ $uid == "$TG_CHAT" && $ctype == private ]]
}

bot_handle() {
  local upd=$1
  if ! is_owner "$upd"; then
    log_line "bot: проигнорировано обращение постороннего (id $(jq -r '(.message.from.id // .callback_query.from.id // "?")' <<<"$upd"))"
    return 0
  fi
  if jq -e '.callback_query' >/dev/null 2>&1 <<<"$upd"; then bot_callback "$upd"
  elif jq -e '.message' >/dev/null 2>&1 <<<"$upd"; then bot_message "$upd"; fi
  return 0
}

# ── Главный экран и разделы меню ──
bot_home() {
  load_env
  local ag sni ag_ico sni_ico doh_ico n_dom n_cl n_bl="—" nl=$'\n' msg
  ag=$(docker inspect -f '{{.State.Running}}' adguardhome 2>/dev/null)
  sni=$(docker inspect -f '{{.State.Running}}' sniproxy 2>/dev/null)
  [[ $ag == true ]]  && ag_ico="🟢"  || ag_ico="🔴"
  [[ $sni == true ]] && sni_ico="🟢" || sni_ico="🔴"
  if [[ ${DOH_PUBLIC:-1} == 0 ]]; then doh_ico="🔒 DoH защищён"
  elif [[ -n ${DOH_SECRET:-} ]]; then doh_ico="🔑 DoH (секрет + откр.)"
  else doh_ico="🔓 DoH открыт"; fi

  n_dom=$(wc -l <"$BASE_DIR/proxy_domains.txt" 2>/dev/null || echo 0)
  n_cl=0; [[ -f $DOH_CLIENTS_FILE ]] && n_cl=$(awk 'NF' "$DOH_CLIENTS_FILE" | wc -l)
  write_auth
  if ag_call GET /control/filtering/status; then
    n_bl=$(jq -r '[(.filters // [])[] | select(.enabled == true)] | length' <<<"$AG_BODY" 2>/dev/null || echo "—")
  fi

  msg="🛡 <b>ibradns</b> · <code>$(html_escape "$DOMAIN")</code>${nl}${nl}"
  msg+="${ag_ico} AdGuard   ${sni_ico} Прокси   ${doh_ico}${nl}"
  msg+="🌐 Сайтов: <b>${n_dom}</b> · 🛡 Фильтров: <b>${n_bl}</b> · 👥 Клиентов: <b>${n_cl}</b>${nl}${nl}"
  msg+="💡 <i>Чтобы добавить сайт в прокси, просто отправьте его домен или ссылку в чат.</i>"
  tg_screen "$msg" "$KB_MAIN"
}

bot_connect_screen() {
  load_env
  local nl=$'\n' msg kb url
  url=$(doh_url)
  msg="📱 <b>Подключение устройств</b>${nl}<i>Нажмите на строку — она скопируется.</i>${nl}${nl}"
  if ((ENABLE_DOH)); then
    msg+="🌐 <b>Браузеры (Chrome, Edge, Firefox)</b>${nl}"
    msg+="Настройки → Безопасный DNS → Другой:${nl}"
    msg+="<code>$(html_escape "$url")</code>${nl}${nl}"
    msg+="🪟 <b>Windows 11</b> (PowerShell от администратора):${nl}"
    msg+="<code>$(html_escape "$(win11_ps_cmd "$url")")</code>${nl}${nl}"
  fi
  msg+="🤖 <b>Android 9+</b>${nl}"
  msg+="Сеть → Частный DNS → Имя хоста:${nl}"
  msg+="<code>$(html_escape "$DOMAIN")</code>${nl}${nl}"
  msg+="📡 <b>Роутер Keenetic</b>${nl}"
  msg+="Интернет-фильтр → Настройка DNS → DoT:${nl}"
  msg+="<code>tls://$(html_escape "$DOMAIN")</code>${nl}${nl}"
  msg+="🍏 <b>iPhone / Mac</b> — нажмите кнопку ниже, чтобы получить готовый профиль."

  kb=$(bot_kb \
    "$(bot_row "$(bot_btn '📲 Профили iPhone / Mac' prf)")" \
    "$(bot_row "$(bot_btn '👥 Выдать DNS другому' cladd)")" \
    "$(bot_row "$(bot_btn '◀️ Главное меню' menu)")")
  tg_screen "$msg" "$kb"
}

bot_sites_menu() {
  sources_ensure_files
  local n_dom n_src nl=$'\n' msg kb
  n_dom=$(wc -l <"$BASE_DIR/proxy_domains.txt" 2>/dev/null || echo 0)
  n_src=$(awk 'NF' "$SOURCES_FILE" | wc -l)

  msg="🌐 <b>Сайты и списки прокси</b>${nl}${nl}"
  msg+="• В прокси сейчас: <b>${n_dom}</b> доменов${nl}"
  msg+="• Авто-источников: <b>${n_src}</b>${nl}${nl}"
  msg+="<i>Добавляйте сайты кнопкой ниже или просто отправьте домен в чат (например: <code>chatgpt.com</code>).</i>"

  kb=$(bot_kb \
    "$(bot_row "$(bot_btn '➕ Добавить сайт' ad)" "$(bot_btn '📋 Список сайтов' dl)")" \
    "$(bot_row "$(bot_btn '🔗 Авто-источники' srcs)" "$(bot_btn '📥 Импорт hosts' imp)")" \
    "$(bot_row "$(bot_btn '🔍 Проверить все сайты' tst)")" \
    "$(bot_row "$(bot_btn '◀️ Главное меню' menu)")")
  tg_screen "$msg" "$kb"
}

bot_ads_menu() {
  load_env; write_auth
  local n_bl="—" rules="—" n_man nl=$'\n' msg kb
  n_man=$(wc -l <"$BASE_DIR/block_domains.txt" 2>/dev/null || echo 0)
  if ag_call GET /control/filtering/status; then
    n_bl=$(jq -r '[(.filters // [])[] | select(.enabled == true)] | length' <<<"$AG_BODY" 2>/dev/null || echo "—")
    rules=$(jq -r '[(.filters // [])[] | select(.enabled == true) | (.rules_count // 0)] | add // 0' <<<"$AG_BODY" 2>/dev/null || echo "—")
  fi

  msg="🛡 <b>Блокировка рекламы и трекеров</b>${nl}${nl}"
  msg+="• Активных подписок AdGuard: <b>${n_bl}</b> (правил: <b>${rules}</b>)${nl}"
  msg+="• Ручных блокировок: <b>${n_man}</b>${nl}${nl}"
  msg+="<i>Проксируемые сайты (Gemini, ChatGPT и др.) автоматически защищены от ложной блокировки.</i>"

  kb=$(bot_kb \
    "$(bot_row "$(bot_btn '📦 Подписки AdGuard' blst)" "$(bot_btn '🚫 Ручной список' bl)")" \
    "$(bot_row "$(bot_btn '➕ Добавить подписку' badd)" "$(bot_btn '🔄 Обновить фильтры' bref)")" \
    "$(bot_row "$(bot_btn '◀️ Главное меню' menu)")")
  tg_screen "$msg" "$kb"
}

bot_server_menu() {
  load_env
  local up mem swap disk days mon_s nl=$'\n' msg kb
  up=$(uptime -p 2>/dev/null | sed 's/^up //')
  mem=$(free -m | awk '/^Mem/{print $3"/"$2" МБ"}')
  swap=$(free -m | awk '/^Swap/{print $3"/"$2" МБ"}')
  disk=$(df -h / | awk 'NR==2{print $3"/"$2" ("$5")"}')
  days=$(cert_days 2>/dev/null) || days="?"
  systemctl is-active --quiet ibradns-monitor.timer 2>/dev/null && mon_s="🟢 активен" || mon_s="⚪ выкл"

  msg="⚙️ <b>Сервер и обслуживание</b>${nl}${nl}"
  msg+="• Аптайм: <code>${up:-?}</code>${nl}"
  msg+="• RAM: <code>${mem}</code> · Swap: <code>${swap:-0/0 МБ}</code>${nl}"
  msg+="• Диск /: <code>${disk}</code>${nl}"
  msg+="• Сертификат: <b>${days} дн.</b> · Сторож: ${mon_s}"

  kb=$(bot_kb \
    "$(bot_row "$(bot_btn '📈 Статистика' stats)" "$(bot_btn '📊 Полный статус' st)")" \
    "$(bot_row "$(bot_btn '📜 Логи' lg)" "$(bot_btn '💾 Бэкап' bkp)")" \
    "$(bot_row "$(bot_btn '🔗 Панель AdGuard' pnl)" "$(bot_btn '🔄 Перезапуск' rst)")" \
    "$(bot_row "$(bot_btn '⬆️ Обновить Docker' upd)")" \
    "$(bot_row "$(bot_btn '◀️ Главное меню' menu)")")
  tg_screen "$msg" "$kb"
}

bot_stats() {
  load_env; write_auth
  local nl=$'\n' kb
  kb=$(bot_kb \
    "$(bot_row "$(bot_btn '🔄 Обновить' stats)" "$(bot_btn '◀️ Сервер' m_srv)")" \
    "$(bot_row "$(bot_btn '🏠 Главное меню' menu)")")
  if ! ag_call GET /control/stats; then
    tg_screen "❌ Не удалось получить статистику AdGuard (HTTP ${AG_CODE})." "$kb"
    return 0
  fi
  local total blocked pct avg_ms msg k v n
  total=$(jq -r '.num_dns_queries // 0' <<<"$AG_BODY" 2>/dev/null)
  blocked=$(jq -r '.num_blocked_filtering // 0' <<<"$AG_BODY" 2>/dev/null)
  pct=$(jq -r 'if (.num_dns_queries // 0) > 0 then (((.num_blocked_filtering // 0) * 1000 / .num_dns_queries) | round / 10) else 0 end' <<<"$AG_BODY" 2>/dev/null)
  avg_ms=$(jq -r '((.avg_processing_time // 0) * 1000 * 10 | round / 10)' <<<"$AG_BODY" 2>/dev/null)

  msg="📈 <b>Статистика DNS за 24 часа</b>${nl}${nl}"
  msg+="• Запросов: <b>${total}</b>${nl}"
  msg+="• Срезано рекламы: <b>${blocked}</b> (${pct}%)${nl}"
  msg+="• Средний ответ: <b>${avg_ms} мс</b>${nl}"
  if [[ ${QUERYLOG:-day} == off && ${total:-0} == 0 ]]; then
    msg+="${nl}<i>Статистика выключена (QUERYLOG=off).</i>"
  fi

  n=0
  while IFS=$'\t' read -r k v; do
    [[ -n $k ]] || continue
    ((n == 0)) && msg+="${nl}👥 <b>Топ клиентов:</b>${nl}"
    n=$((n + 1))
    msg+="${n}. <code>$(html_escape "$k")</code> — <b>${v}</b>${nl}"
  done < <(jq -r '(.top_clients // [])[:5][] | to_entries[] | [.key, (.value | tostring)] | @tsv' <<<"$AG_BODY" 2>/dev/null)

  n=0
  while IFS=$'\t' read -r k v; do
    [[ -n $k ]] || continue
    ((n == 0)) && msg+="${nl}🌐 <b>Топ доменов:</b>${nl}"
    n=$((n + 1))
    msg+="${n}. <code>$(html_escape "$k")</code> — ${v}${nl}"
  done < <(jq -r '(.top_queried_domains // [])[:5][] | to_entries[] | [.key, (.value | tostring)] | @tsv' <<<"$AG_BODY" 2>/dev/null)

  n=0
  while IFS=$'\t' read -r k v; do
    [[ -n $k ]] || continue
    ((n == 0)) && msg+="${nl}🚫 <b>Топ блокировок:</b>${nl}"
    n=$((n + 1))
    msg+="${n}. <code>$(html_escape "$k")</code> — ${v}${nl}"
  done < <(jq -r '(.top_blocked_domains // [])[:5][] | to_entries[] | [.key, (.value | tostring)] | @tsv' <<<"$AG_BODY" 2>/dev/null)

  tg_screen "$msg" "$kb"
}

bot_help_screen() {
  local nl=$'\n' msg kb
  msg="❓ <b>Быстрая шпаргалка</b>${nl}${nl}"
  msg+="<b>Как пользоваться:</b>${nl}"
  msg+="• Нажмите нужный раздел в меню или просто отправьте домен в чат — он добавится в прокси.${nl}"
  msg+="• Чтобы выдать DNS другу — нажмите <b>👥 Доступ и защита → ➕ Выдать DNS</b> или напишите <code>/issue Антон 7d</code> (срок необязателен).${nl}${nl}"
  msg+="<b>Полезные команды:</b>${nl}"
  msg+="<code>/menu</code> — главное меню${nl}"
  msg+="<code>/connect</code> · <code>/profile</code> — подключение и профили${nl}"
  msg+="<code>/domains</code> · <code>/add</code> · <code>/remove</code> — сайты в прокси${nl}"
  msg+="<code>/sources</code> · <code>/sync</code> — авто-источники hosts${nl}"
  msg+="<code>/blocklists</code> · <code>/blocklist_add</code> — подписки рекламы${nl}"
  msg+="<code>/block</code> · <code>/unblock</code> · <code>/blocks</code> — ручные блокировки${nl}"
  msg+="<code>/clients</code> · <code>/issue</code> · <code>/security</code> — доступ и защита${nl}"
  msg+="<code>/import</code> — импорт по ссылке или файлом${nl}"
  msg+="<code>/stats</code> · <code>/status</code> · <code>/test</code> · <code>/backup</code> · <code>/logs</code> — сервер"

  kb=$(bot_kb "$(bot_row "$(bot_btn '◀️ Главное меню' menu)")")
  tg_screen "$msg" "$kb"
}

bot_callback() {
  local upd=$1 cbid data
  cbid=$(jq -r '.callback_query.id' <<<"$upd")
  data=$(jq -r '.callback_query.data // ""' <<<"$upd")
  BOT_MSG_ID=$(jq -r '.callback_query.message.message_id // empty' <<<"$upd")
  tg_answer "$cbid" || true
  case $data in
    menu)      rm -f "$BOT_STATE/awaiting"; bot_home ;;
    cancel)    rm -f "$BOT_STATE/awaiting"; bot_home ;;
    m_conn|cn) bot_connect_screen ;;
    m_sites)   bot_sites_menu ;;
    m_ads)     bot_ads_menu ;;
    m_srv)     bot_server_menu ;;
    m_help)    bot_help_screen ;;

    stats)     bot_stats ;;
    st)        bg_op "Полная диагностика" do_status ;;
    dl)        : >"$BOT_STATE/query"; bot_domains 1 ;;
    dm:*)      bot_domains "${data#dm:}" ;;
    sr)        bot_prompt search "🔍 <b>Поиск по сайтам в прокси</b>"$'\n\n'"Напишите часть домена, например: <code>openai</code>" ;;
    rm:*)      bot_remove_by_index "${data#rm:}" ;;
    ad)        bot_prompt add "➕ <b>Добавить сайт в прокси</b>"$'\n\n'"Пришлите домен или ссылку (можно списком через пробел/новую строку):"$'\n'"<code>example.com</code> — вместе с поддоменами"$'\n'"<code>=sub.example.com</code> — только точное имя" ;;

    srcs)      bot_sources ;;
    sadd)      bot_prompt sadd "🔗 <b>Подключить авто-источник</b>"$'\n\n'"Пришлите ссылку (<code>http/https</code>) на hosts-файл. Можно указать имя через пробел:"$'\n'"<code>https://example.com/hosts МоёИмя</code>" ;;
    syall)     bg_op_custom "Синхронизация всех источников" bot_sync_exec "" 0 ;;
    sy:*)      bot_sync_trigger "${data#sy:}" ;;
    srm:*)     bot_source_rm_ask "${data#srm:}" ;;
    sdiff:*)   bot_sync_send_diff "${data#sdiff:}" ;;
    srb:*)     bot_ask "↩️ Откатить списки к снимку <code>${data#srb:}</code>?" sync_rollback "${data#srb:}" ;;

    blst)      bot_blocklists ;;
    badd)      bot_prompt badd "🛡 <b>Добавить подписку блок-листа</b>"$'\n\n'"Пришлите ссылку (<code>http/https</code>) на фильтр AdGuard. Можно добавить имя через пробел:"$'\n'"<code>https://big.oisd.nl OISD Big</code>" ;;
    bref|bref:*) bg_op "Обновление блок-листов" do_block_list_refresh ;;
    brm:*)     bot_blocklist_rm_ask "${data#brm:}" ;;
    bl)        bot_blocks ;;
    blk_add)   bot_prompt blk_add "🚫 <b>Заблокировать домен вручную</b>"$'\n\n'"Пришлите домен или несколько через пробел, например: <code>ads.example.com</code>" ;;
    blk_rm)    bot_prompt blk_rm "✅ <b>Убрать домен из ручных блокировок</b>"$'\n\n'"Пришлите домен, например: <code>ads.example.com</code>" ;;

    acl)       bot_access ;;
    cladd)     bot_prompt cladd "👤 <b>Выдать персональный DNS</b>"$'\n\n'"Напишите имя (можно со сроком в конце — <code>12h</code>, <code>7d</code>, <code>2w</code>):"$'\n'"• <code>Антон</code> — бессрочно"$'\n'"• <code>Антон 7d</code> — на 7 дней (автоотзыв)" ;;
    clsend:*)  bg_op_custom "Подготовка карточки доступа" bot_client_send_card "${data#clsend:}" ;;
    clrm:*)    bot_client_rm_ask "${data#clrm:}" ;;
    sec)       bot_security ;;
    sec_lock)  bot_ask "<b>🛡 Включить полную защиту от сканеров?</b>"$'\n\n'"• Создастся секретный DoH-путь владельца"$'\n'"• Закроется публичный <code>/dns-query</code> (404)"$'\n'"• Включится Rate limit DoT (30 запр/с)" sec_lock ;;
    sec_pub)   bot_security_pub_ask ;;
    sec_rot)   bot_ask "🔄 <b>Перевыпустить ваш секретный DoH-ключ?</b>"$'\n\n'"Старая ваша ссылка перестанет работать. Выданные ключи других пользователей не затронутся." sec_rot ;;
    sec_rl:*)  bg_op "Rate limit DoT (${data#sec_rl:}/с)" do_ratelimit "${data#sec_rl:}" ;;
    mkswap)    bot_ask "💾 <b>Создать swap-файл 1 ГБ (/swapfile)?</b>"$'\n\n'"Поможет защитить AdGuard Home от нехватки памяти при обновлении больших блок-листов." mkswap 1024 ;;

    imp)       bot_prompt import "📥 <b>Импорт списка доменов</b>"$'\n\n'"Пришлите ссылку (<code>http/https</code>) или отправьте <code>.txt</code> / <code>hosts</code> файлом." ;;
    imp1:*)    bot_import_choice once "${data#imp1:}" ;;
    imp2:*)    bot_import_choice sync "${data#imp2:}" ;;
    imp3:*)    bot_import_choice blocklist "${data#imp3:}" ;;

    tst)       bg_op "Проверка всех доменов" do_test_domains ;;
    prf)       bg_op "Отправка профилей iPhone / Mac" bot_send_profiles ;;
    pnl)       bot_panel ;;
    lg)        tg_send_html "<b>📜 Последние события</b>"$'\n\n'"<pre>$(html_escape "$(bot_logs_text)")</pre>" "$(bot_kb "$(bot_row "$(bot_btn '◀️ Сервер' m_srv)" "$(bot_btn '🏠 Меню' menu)")")" ;;
    bkp)       bg_op "Резервная копия" bot_backup ;;
    rst)       bot_ask "🔄 <b>Перезапустить контейнеры?</b>"$'\n'"Активные соединения прервутся на пару секунд." restart ;;
    upd)       bot_ask "⬆️ <b>Обновить Docker-образы?</b>"$'\n'"При сбое автоматически сработает откат на прежние версии." update ;;
    ok:*)      bot_exec_pending "${data#ok:}" ;;
    no:*)      rm -f "$BOT_STATE/pend/${data#no:}"; tg_screen "✖️ Действие отменено." "$(bot_kb "$(bot_row "$(bot_btn '🏠 Главное меню' menu)")")" ;;
    *)         log_line "bot: неизвестная кнопка: $data" ;;
  esac
  BOT_MSG_ID=""
}

bot_message() {
  local upd=$1 text awaiting cmd arg
  BOT_MSG_ID=""
  if jq -e '.message.document' >/dev/null 2>&1 <<<"$upd"; then bot_import_document "$upd"; return 0; fi
  text=$(jq -r '.message.text // ""' <<<"$upd")
  [[ -n $text ]] || return 0

  awaiting=$(cat "$BOT_STATE/awaiting" 2>/dev/null)
  if [[ -n $awaiting && $text != /* ]]; then
    rm -f "$BOT_STATE/awaiting"
    case $awaiting in
      search)  printf '%s' "$text" >"$BOT_STATE/query"; bot_domains 1 ;;
      add)     bot_add_text "$text" ;;
      import)  bot_import_choose_url "$text" ;;
      sadd)    bot_source_add_text "$text" ;;
      badd)    bot_blocklist_add_text "$text" ;;
      cladd)   bot_issue_text "$text" ;;
      blk_add) bot_block_text add "$text" ;;
      blk_rm)  bot_block_text remove "$text" ;;
    esac
    return 0
  fi

  cmd=${text%% *}; arg=${text#"$cmd"}; arg=${arg# }
  cmd=${cmd%%@*}
  case ${cmd,,} in
    /start|/menu)   rm -f "$BOT_STATE/awaiting"; bot_home ;;
    /help)          bot_help_screen ;;
    /cancel)        rm -f "$BOT_STATE/awaiting"; bot_home ;;
    /stats)         bot_stats ;;
    /status)        bg_op "Полная диагностика" do_status ;;
    /domains)       printf '%s' "$arg" >"$BOT_STATE/query"; bot_domains 1 ;;
    /sources)       bot_sources ;;
    /sync)          bot_sync_cmd "$arg" ;;
    /clients)       bot_access ;;
    /security)      bot_security ;;
    /issue)         if [[ -n $arg ]]; then bot_issue_text "$arg"; else bot_prompt cladd "👤 <b>Выдать персональный DNS</b>"$'\n\n'"Напишите имя (можно со сроком в конце):"$'\n'"• <code>Антон</code> — бессрочно"$'\n'"• <code>Антон 7d</code> — на 7 дней"; fi ;;
    /blocklists)    bot_blocklists ;;
    /blocklist_add) if [[ -n $arg ]]; then bot_blocklist_add_text "$arg"; else bot_prompt badd "🛡 <b>Добавить подписку блок-листа</b>"$'\n\n'"Пришлите URL блок-листа AdGuard (можно с именем через пробел):"; fi ;;
    /add)           if [[ -n $arg ]]; then bot_add_text "$arg"; else bot_prompt add "➕ <b>Добавить сайт в прокси</b>"$'\n\n'"Пришлите домены или ссылки:"; fi ;;
    /remove)        bot_remove_text "$arg" ;;
    /block)         if [[ -n $arg ]]; then bot_block_text add "$arg"; else bot_prompt blk_add "🚫 <b>Заблокировать домен</b>"$'\n\n'"Пришлите домен (например: <code>ads.example.com</code>):"; fi ;;
    /unblock)       if [[ -n $arg ]]; then bot_block_text remove "$arg"; else bot_prompt blk_rm "✅ <b>Снять блокировку</b>"$'\n\n'"Пришлите домен:"; fi ;;
    /blocks)        bot_blocks ;;
    /test)          bg_op "Проверка всех доменов" do_test_domains ;;
    /profile|/profiles) bg_op "Отправка профилей iPhone / Mac" bot_send_profiles ;;
    /backup)        bg_op "Резервная копия" bot_backup ;;
    /logs)          tg_send_html "<b>📜 Последние события</b>"$'\n\n'"<pre>$(html_escape "$(bot_logs_text)")</pre>" "$(bot_kb "$(bot_row "$(bot_btn '🏠 Главное меню' menu)")")" ;;
    /restart)       bot_ask "🔄 <b>Перезапустить контейнеры?</b>"$'\n'"Активные соединения прервутся на пару секунд." restart ;;
    /update)        bot_ask "⬆️ <b>Обновить Docker-образы?</b>"$'\n'"При сбое будет автоматический откат." update ;;
    /import)        if [[ -n $arg ]]; then bot_import_choose_url "$arg"; else bot_prompt import "📥 <b>Импорт списка</b>"$'\n\n'"Пришлите ссылку (<code>http/https</code>) или файл hosts:"; fi ;;
    /panel)         bot_panel ;;
    /connect)       bot_connect_screen ;;
    /*)             tg_send_html "Неизвестная команда. Откройте /menu или /help." "$(bot_kb "$(bot_row "$(bot_btn '🏠 Главное меню' menu)")")" ;;
    *)              bot_add_text "$text" ;;
  esac
}

bot_domains() {
  local page=${1:-1} per=12 q total pages i start k text="" nav="" r="" nl=$'\n'
  local -a all=() btns=() rows=()
  q=$(cat "$BOT_STATE/query" 2>/dev/null)
  if [[ -n $q ]]; then mapfile -t all < <(grep -iF -- "$q" "$BASE_DIR/proxy_domains.txt" | sort)
  else mapfile -t all < <(sort "$BASE_DIR/proxy_domains.txt"); fi
  total=${#all[@]}
  if ((total == 0)); then
    tg_screen "🌐 <b>Сайты в прокси</b>${nl}${nl}Ничего не найдено${q:+ по запросу «$(html_escape "$q")»}." \
      "$(bot_kb "$(bot_row "$(bot_btn '➕ Добавить' ad)" "$(bot_btn '◀️ Назад' m_sites)")")"
    return 0
  fi
  pages=$(( (total + per - 1) / per ))
  ((page < 1)) && page=1
  ((page > pages)) && page=$pages
  start=$(( (page - 1) * per ))

  : >"$BOT_STATE/page.txt"
  text="🌐 <b>Сайты в прокси: ${total}</b>${q:+ (поиск: $(html_escape "$q"))}${nl}"
  text+="<i>Страница ${page} из ${pages} · нажмите ❌ чтобы убрать</i>${nl}${nl}"
  k=0
  for ((i = start; i < start + per && i < total; i++)); do
    k=$((k + 1))
    printf '%s\n' "${all[i]}" >>"$BOT_STATE/page.txt"
    text+="${k}. <code>$(html_escape "${all[i]}")</code>${nl}"
    btns+=("$(bot_btn "❌ $k" "rm:$k")")
  done

  for ((i = 0; i < ${#btns[@]}; i++)); do
    r+="${r:+,}${btns[i]}"
    if (( (i + 1) % 4 == 0 )); then rows+=("$r"); r=""; fi
  done
  [[ -n $r ]] && rows+=("$r")

  ((page > 1))     && nav+="$(bot_btn '⬅️' "dm:$((page - 1))")"
  ((page < pages)) && nav+="${nav:+,}$(bot_btn '➡️' "dm:$((page + 1))")"
  [[ -n $nav ]] && rows+=("$nav")
  rows+=("$(bot_row "$(bot_btn '➕ Добавить' ad)" "$(bot_btn '🔍 Поиск' sr)")")
  rows+=("$(bot_row "$(bot_btn '◀️ Назад' m_sites)" "$(bot_btn '🏠 Меню' menu)")")

  tg_screen "$text" "$(bot_kb "${rows[@]}")"
}

bot_remove_by_index() {
  [[ ${1:-} =~ ^[0-9]+$ && $((10#$1)) -gt 0 ]] || { tg_send "Некорректный номер."; return 0; }
  local d
  d=$(sed -n "${1}p" "$BOT_STATE/page.txt" 2>/dev/null)
  [[ -n $d ]] || { tg_send "Список устарел — откройте /domains заново."; return 0; }
  bot_ask "🗑 Удалить из прокси <code>$(html_escape "$d")</code>?" remove "$d"
}

bot_remove_text() {
  local -a words=() list=()
  local w e
  read -ra words < <(printf '%s' "$1" | tr ',\n' '  ')
  for w in "${words[@]}"; do e=$(norm_entry "$w") && list+=("$e"); done
  ((${#list[@]})) || { tg_send_html "Укажите домен: <code>/remove example.com</code>"; return 0; }
  bot_ask "🗑 Удалить из прокси: <code>$(html_escape "$(printf '%s ' "${list[@]}")")</code>?" remove "${list[@]}"
}

bot_add_text() {
  local -a words=() list=() uniq=() add_args=() safe_args=() heavy=()
  local w e arg hmsg warn_txt="" more="" nl=$'\n' msg kb tok_all tok_alt
  read -ra words < <(printf '%s' "$1" | tr ',\n' '  ')
  for w in "${words[@]}"; do e=$(norm_entry "$w") && list+=("$e"); done
  if ((${#list[@]} == 0)); then
    tg_send_html "Не нашёл доменов. Пришлите домен (<code>example.com</code>) или ссылку (<code>https://example.com/page</code>)." \
      "$(bot_kb "$(bot_row "$(bot_btn '🏠 Главное меню' menu)")")"
    return 0
  fi
  mapfile -t uniq < <(printf '%s\n' "${list[@]}" | awk '!seen[$0]++')
  for e in "${uniq[@]}"; do
    # Точные записи (без точки) передаём в do_add_domain с префиксом «=», чтобы не стали wildcard
    [[ $e == .* ]] && arg=$e || arg="=$e"
    add_args+=("$arg")
    if hmsg=$(heavy_root_hint "$e"); then
      heavy+=("$e")
      warn_txt+="• <code>$(html_escape "$e")</code> — $(html_escape "$hmsg")${nl}"
    else
      safe_args+=("$arg")
    fi
  done

  ((${#uniq[@]} > 15)) && more="${nl}  …и ещё $(( ${#uniq[@]} - 15 ))"
  msg="➕ <b>Добавить в прокси (${#uniq[@]})?</b>${nl}${nl}$(printf '%s\n' "${uniq[@]:0:15}" | sed 's/^/• /')${more}"
  if ((${#heavy[@]} == 0)); then
    bot_ask "$msg" add "${add_args[@]}"
    return 0
  fi

  msg+="${nl}${nl}⚠️ <b>Тяжёлый корень:</b>${nl}${warn_txt}"
  tok_all=$(pend_new add "${add_args[@]}")
  if ((${#uniq[@]} == 1)); then
    local exact_arg="=${heavy[0]#.}"
    tok_alt=$(pend_new add "$exact_arg")
    kb=$(bot_kb \
      "$(bot_row "$(bot_btn "🎯 Только корень (${exact_arg})" "ok:$tok_alt")")" \
      "$(bot_row "$(bot_btn '⚠️ Всё равно с поддоменами' "ok:$tok_all")")" \
      "$(bot_row "$(bot_btn '✖️ Отмена' "no:$tok_all")")")
  elif ((${#safe_args[@]} > 0)); then
    tok_alt=$(pend_new add "${safe_args[@]}")
    kb=$(bot_kb \
      "$(bot_row "$(bot_btn "✅ Без тяжёлых (${#safe_args[@]})" "ok:$tok_alt")" "$(bot_btn "⚠️ Все (${#uniq[@]})" "ok:$tok_all")")" \
      "$(bot_row "$(bot_btn '✖️ Отмена' "no:$tok_all")")")
  else
    kb=$(bot_kb \
      "$(bot_row "$(bot_btn "⚠️ Всё равно добавить (${#uniq[@]})" "ok:$tok_all")")" \
      "$(bot_row "$(bot_btn '✖️ Отмена' "no:$tok_all")")")
  fi
  tg_send_html "$msg" "$kb"
}

bot_block_text() { # bot_block_text add|remove ТЕКСТ
  local action=$1; shift
  local -a words=() list=()
  local w h
  read -ra words < <(printf '%s' "$*" | tr ',\n' '  ')
  for w in "${words[@]}"; do h=$(norm_block "$w") && list+=("$h"); done
  ((${#list[@]})) || { tg_send_html "Укажите домен: <code>/block ads.example.com</code>"; return 0; }
  if [[ $action == add ]]; then bg_op "Блокировка (${#list[@]})" do_block_add "${list[@]}"
  else bg_op "Снятие блокировки (${#list[@]})" do_block_remove "${list[@]}"; fi
}

bot_panel() {
  load_env
  local nl=$'\n' msg kb
  msg="🔗 <b>Панель управления AdGuard Home</b>${nl}${nl}"
  msg+="Панель закрыта от интернета и открывается только через SSH-туннель с вашего компьютера:${nl}${nl}"
  msg+="<code>ssh -L 3000:127.0.0.1:3000 root@${VPS_IP}</code>${nl}${nl}"
  msg+="После запуска откройте в браузере: <code>http://localhost:3000</code>${nl}"
  msg+="<i>Пароль в чат не отправляю. Посмотреть на сервере:</i> <code>sudo ibradns --password</code>"
  kb=$(bot_kb "$(bot_row "$(bot_btn '◀️ Сервер' m_srv)" "$(bot_btn '🏠 Меню' menu)")")
  tg_screen "$msg" "$kb"
}

bot_blocks() {
  local n list nl=$'\n' msg kb
  n=$(wc -l <"$BASE_DIR/block_domains.txt" 2>/dev/null || echo 0)
  list=$(head -n 30 "$BASE_DIR/block_domains.txt" 2>/dev/null | sed 's/^/• /')
  msg="🚫 <b>Ручные блокировки: ${n}</b>${nl}${nl}"
  if ((n == 0)); then
    msg+="<i>Список пуст. Основную рекламу режут подписки в разделе «📦 Подписки AdGuard».</i>"
  else
    msg+="<pre>$(html_escape "$list")</pre>"
    ((n > 30)) && msg+="${nl}<i>…и ещё $((n - 30))</i>"
  fi
  kb=$(bot_kb \
    "$(bot_row "$(bot_btn '➕ Заблокировать' blk_add)" "$(bot_btn '➖ Убрать' blk_rm)")" \
    "$(bot_row "$(bot_btn '◀️ Реклама' m_ads)" "$(bot_btn '🏠 Меню' menu)")")
  tg_screen "$msg" "$kb"
}

bot_sources() {
  sources_ensure_files
  local id name url every last disp_last nl=$'\n' text
  local -a rows=()
  local n=0
  text="🔗 <b>Авто-источники доменов</b>${nl}"
  while IFS=$'\t' read -r id name url every last; do
    [[ -n $id ]] || continue
    n=$((n + 1))
    if [[ -z $last || $last == "-" || $last == "migrate" ]]; then disp_last="ещё не синхр."
    else disp_last=$last; fi
    text+="${nl}<b>${n}. $(html_escape "$name")</b> [<code>${id}</code>]${nl}"
    text+="   ⏱ ${every} · ${disp_last}${nl}"
    text+="   <code>$(html_escape "$url")</code>"
    rows+=("$(bot_row "$(bot_btn "🔄 ${n}. Синхр." "sy:$id")" "$(bot_btn "🗑 ${n}. Убрать" "srm:$id")")")
  done <"$SOURCES_FILE"
  if ((n == 0)); then
    text+="${nl}<i>Источников пока нет. Подключите ссылку на hosts-файл — бот будет следить за обновлениями раз в сутки.</i>"
  else
    rows+=("$(bot_row "$(bot_btn '🔄 Синхронизировать все' syall)")")
  fi
  rows+=("$(bot_row "$(bot_btn '➕ Добавить источник' sadd)")")
  rows+=("$(bot_row "$(bot_btn '◀️ Сайты' m_sites)" "$(bot_btn '🏠 Меню' menu)")")
  tg_screen "$text" "$(bot_kb "${rows[@]}")"
}

bot_source_add_text() {
  local line=$1 url name
  url=${line%% *}; name=${line#"$url"}; name=$(norm_source_name "$name")
  if ! valid_http_url "$url"; then
    tg_send_html "Нужен корректный <code>http/https</code> URL без пробелов. Пример: <code>https://example.com/hosts</code>"
    return 0
  fi
  [[ -n $name ]] || name=$(url_default_name "$url")
  bg_op_custom "Подключение источника «$name»" bot_add_and_preview_source "$url" "$name"
}

bot_add_and_preview_source() {
  local url=$1 name=$2 id
  register_source_entry "$url" "$name" "24h" "-"
  id=$(cat "$WORK/last_src_id")
  bot_first_sync_preview "$id"
}

bot_first_sync_preview() {
  local id=$1 row name url every last
  row=$(source_lookup "$id") || { tg_send "❌ Источник $id не найден."; echo "__BOT_REPORTED__"; return 1; }
  IFS=$'\t' read -r id name url every last <<<"$row"
  if ! sync_one_source "$id" 1 0 0; then
    tg_send "❌ Не удалось загрузить или разобрать источник «$name» ($url). Списки не изменены."
    echo "__BOT_REPORTED__"
    return 1
  fi
  local ex tok msg kb
  ex=$(sync_format_examples "$WORK/sync_${id}.cand")
  tok=$(pend_new "sync_apply" "$id")
  msg="🔍 Первая синхронизация «$name» [$id]: +${SYNC_ADDED} / −0 (всего прокси: ${SYNC_TOTAL}; привязано к источнику: ${SYNC_NEW_CNT})${ex}"
  kb=$(bot_kb "$(bot_row "$(bot_btn '✅ Применить' "ok:$tok")" "$(bot_btn '✖️ Отмена' "no:$tok")")")
  tg_send "$msg" "$kb"
  echo "__BOT_REPORTED__"
}

bot_sync_trigger() {
  local id=$1 row name url every last
  row=$(source_lookup "$id") || { tg_send "Источник не найден: $id"; return 0; }
  IFS=$'\t' read -r id name url every last <<<"$row"
  if [[ -z $last || $last == "-" || $last == "migrate" ]]; then
    bg_op_custom "Превью первой синхронизации «$name»" bot_first_sync_preview "$id"
  else
    bg_op_custom "Синхронизация «$name»" bot_sync_exec "$id" 0
  fi
}

bot_sync_cmd() {
  local q=$1
  if [[ -z $q ]]; then
    bg_op_custom "Синхронизация всех источников" bot_sync_exec "" 0
    return 0
  fi
  local row id
  row=$(source_lookup "$q") || { tg_send "Источник не найден: $q. Список: /sources"; return 0; }
  id=${row%%$'\t'*}
  bot_sync_trigger "$id"
}

bot_sync_exec() { # bot_sync_exec [ID] [FORCE]
  local target=${1:-} force=${2:-0}
  load_env; write_auth
  sources_ensure_files
  if [[ ! -s $SOURCES_FILE ]]; then
    tg_send "🔗 Источников пока нет."
    echo "__BOT_REPORTED__"
    return 0
  fi
  local -a ids=()
  if [[ -n $target ]]; then
    ids=("$target")
  else
    local id name url every last
    while IFS=$'\t' read -r id name url every last; do
      [[ -n $id ]] && ids+=("$id")
    done <"$SOURCES_FILE"
  fi
  local id row name url every last rc
  for id in "${ids[@]}"; do
    row=$(source_lookup "$id") || continue
    IFS=$'\t' read -r id name url every last <<<"$row"
    rc=0
    sync_one_source "$id" 0 "$force" 1 || rc=$?
    case $SYNC_STATUS in
      applied)
        sync_send_report "$name" "$SYNC_ADDED" "$SYNC_REMOVED" "$SYNC_TOTAL" "$SYNC_SNAP_ID" "$WORK/sync_${id}.cand"
        ;;
      unchanged)
        tg_send "✅ «$name» [$id]: без изменений (всего прокси: ${SYNC_TOTAL})."
        ;;
      shrink)
        ;;
      *)
        tg_send "❌ Не удалось синхронизировать «$name» [$id]. Списки не изменены."
        ;;
    esac
  done
  echo "__BOT_REPORTED__"
}

bot_sync_send_diff() {
  local snap_id=$1
  if [[ ! $snap_id =~ ^[0-9]{8}_[0-9]{6}_[a-f0-9]{8}$ ]]; then
    tg_send "Некорректный идентификатор снимка."
    return 0
  fi
  local df="$SNAP_DIR/$snap_id/diff.txt"
  if [[ ! -s $df ]]; then
    tg_send "Файл diff для снимка $snap_id недоступен (возможно, снимок уже вытеснен)."
    return 0
  fi
  tg_send_file "$df" "📋 Полный diff синхронизации $snap_id" || tg_send "Не удалось отправить файл diff."
}

bot_source_rm_ask() {
  local id=$1 row name url every last t_purge t_keep kb
  row=$(source_lookup "$id") || { tg_send "Источник не найден."; return 0; }
  IFS=$'\t' read -r id name url every last <<<"$row"
  t_purge=$(pend_new "src_rm_purge" "$id")
  t_keep=$(pend_new "src_rm_keep" "$id")
  kb=$(bot_kb \
    "$(bot_row "$(bot_btn '🗑 Убрать + домены' "ok:$t_purge")" "$(bot_btn '📁 Оставить домены' "ok:$t_keep")")" \
    "$(bot_row "$(bot_btn '✖️ Отмена' "no:$t_keep")")")
  tg_send_html "🗑 Убрать источник <b>$(html_escape "$name")</b> [<code>${id}</code>]?" "$kb"
}

bot_blocklists() {
  load_env; write_auth
  if ! ag_call GET /control/filtering/status; then
    tg_send "❌ Не удалось получить подписки AdGuard (HTTP $AG_CODE)."
    return 0
  fi
  local interval cnt nl=$'\n'
  interval=$(jq -r '.interval // 24' <<<"$AG_BODY" 2>/dev/null)
  cnt=$(jq -r '(.filters // []) | length' <<<"$AG_BODY" 2>/dev/null)
  : >"$BOT_STATE/blists.txt"
  local text="📦 <b>Подписки AdGuard (${cnt})</b> · автообновление раз в ${interval} ч${nl}"
  local -a rows=()
  local name url en rules upd ico i=0
  while IFS=$'\t' read -r name url en rules upd; do
    i=$((i + 1))
    printf '%s\t%s\n' "$name" "$url" >>"$BOT_STATE/blists.txt"
    [[ $en == true ]] && ico="🟢" || ico="⚪"
    [[ -z $upd || $upd == null ]] && upd="—"
    text+="${nl}${i}. ${ico} <b>$(html_escape "$name")</b> · правил: <code>${rules}</code>"
    rows+=("$(bot_row "$(bot_btn "🔄 ${i}. Обновить" "bref:$i")" "$(bot_btn "🗑 ${i}. Убрать" "brm:$i")")")
  done < <(jq -r '.filters[]? | [(.name // "без имени"), (.url // ""), (.enabled // false | tostring), (.rules_count // 0 | tostring), (.last_updated // "—")] | @tsv' <<<"$AG_BODY")
  if ((i == 0)); then
    text+="${nl}<i>Подписок пока нет. Нажмите «➕ Добавить» или отправьте /blocklist_add URL.</i>"
  else
    rows+=("$(bot_row "$(bot_btn '🔄 Обновить все' bref)" "$(bot_btn '➕ Добавить' badd)")")
  fi
  ((i == 0)) && rows+=("$(bot_row "$(bot_btn '➕ Добавить подписку' badd)")")
  rows+=("$(bot_row "$(bot_btn '◀️ Реклама' m_ads)" "$(bot_btn '🏠 Меню' menu)")")
  tg_screen "$text" "$(bot_kb "${rows[@]}")"
}

bot_blocklist_add_text() {
  local line=$1 url name
  url=${line%% *}; name=${line#"$url"}; name=$(norm_source_name "$name")
  if ! valid_http_url "$url"; then
    tg_send_html "Нужен корректный <code>http/https</code> URL без пробелов. Пример: <code>https://big.oisd.nl</code>"
    return 0
  fi
  if [[ -n $name ]]; then bg_op "Добавление блок-листа «$name»" do_block_list_add "$url" "$name"
  else bg_op "Добавление блок-листа" do_block_list_add "$url"; fi
}

bot_blocklist_rm_ask() {
  local idx=$1 line name url
  [[ $idx =~ ^[0-9]+$ && $((10#$idx)) -gt 0 ]] || { tg_send "Некорректный номер."; return 0; }
  line=$(sed -n "${idx}p" "$BOT_STATE/blists.txt" 2>/dev/null)
  [[ -n $line ]] || { tg_send "Список устарел — откройте /blocklists заново."; return 0; }
  name=${line%%$'\t'*}; url=${line#*$'\t'}
  bot_ask "🗑 Удалить подписку блок-листа <b>$(html_escape "$name")</b>?" blist_rm "$url"
}

bot_import_choose_url() {
  local text=$1 url nl=$'\n'
  url=${text%% *}
  if ! valid_http_url "$url"; then
    tg_send_html "Пришлите ссылку <code>http(s)://</code> без пробелов или отправьте файл hosts."
    return 0
  fi
  local tok kb
  tok=$(pend_new "imp_url" "$url")
  kb=$(bot_kb \
    "$(bot_row "$(bot_btn '📥 Разово добавить в прокси' "imp1:$tok")")" \
    "$(bot_row "$(bot_btn '🔄 Следить и синхронизировать' "imp2:$tok")")" \
    "$(bot_row "$(bot_btn '🛡 Подключить как блок-лист' "imp3:$tok")")" \
    "$(bot_row "$(bot_btn '✖️ Отмена' "no:$tok")")")
  tg_send_html "<b>Как обработать ссылку?</b>${nl}<code>$(html_escape "$url")</code>" "$kb"
}

bot_import_choice() { # bot_import_choice once|sync|blocklist TOKEN
  local mode=$1 tok=$2 f="$BOT_STATE/pend/$2" url
  [[ -f $f ]] || { tg_send "Этот запрос уже выполнен или устарел."; return 0; }
  url=$(sed -n 2p "$f")
  rm -f "$f"
  [[ -n $url ]] || { tg_send "Ссылка не найдена."; return 0; }
  case $mode in
    once)      bg_op "Разовый импорт списка" do_update_list "$url" ;;
    sync)      bot_source_add_text "$url" ;;
    blocklist) bg_op "Добавление блок-листа" do_block_list_add "$url" ;;
  esac
}

bot_access() {
  load_env
  doh_clients_ensure
  local pub_s sec_s rl_s text nl=$'\n'
  [[ ${DOH_PUBLIC:-1} == 1 ]] && pub_s="🔓 открыт (/dns-query)" || pub_s="🔒 закрыт (404)"
  [[ -n ${DOH_SECRET:-} ]] && sec_s="🔑 включён" || sec_s="не задан"
  (( ${RATELIMIT:-0} > 0 )) && rl_s="⚡ ${RATELIMIT} запр/с" || rl_s="⚠️ выкл (0)"

  text="👥 <b>Доступ и защита</b>${nl}${nl}"
  text+="• Публичный DoH: ${pub_s}${nl}"
  text+="• Личный ключ владельца: ${sec_s}${nl}"
  text+="• Rate limit DoT (853): ${rl_s}${nl}${nl}"

  doh_clients_migrate
  local -a rows=()
  local tok name exp cid exp_s n=0
  while IFS=$'\t' read -r tok name _ exp cid; do
    [[ -n $tok ]] || continue
    n=$((n + 1))
    exp_s=$(fmt_client_exp "${exp:-0}" short)
    ((n == 1)) && text+="<b>Выданные DoH-клиенты:</b>${nl}"
    text+="${n}. <b>$(html_escape "$name")</b> [<code>$(html_escape "${cid:-?}")</code>] · <i>${exp_s}</i>${nl}"
    rows+=("$(bot_row "$(bot_btn "📤 ${n}. Карточка" "clsend:$tok")" "$(bot_btn "🗑 ${n}. Отозвать" "clrm:$tok")")")
  done <"$DOH_CLIENTS_FILE"
  if ((n == 0)); then
    text+="<i>Персональных доступов пока нет. Нажмите «➕ Выдать DNS» — бот создаст личную ссылку и профиль, которые можно переслать другу.</i>"
  fi

  rows+=("$(bot_row "$(bot_btn '➕ Выдать DNS' cladd)" "$(bot_btn '🛡 Настройки защиты' sec)")")
  rows+=("$(bot_row "$(bot_btn '◀️ Главное меню' menu)")")
  tg_screen "$text" "$(bot_kb "${rows[@]}")"
}

bot_security() {
  load_env
  local pub_s sec_s rl_s text nl=$'\n' pub_btn rl_btn
  local -a rows=()
  [[ ${DOH_PUBLIC:-1} == 1 ]] && { pub_s="🔓 открыт"; pub_btn="$(bot_btn '🔒 Закрыть /dns-query' sec_pub)"; } \
                               || { pub_s="🔒 закрыт (404)"; pub_btn="$(bot_btn '🔓 Открыть /dns-query' sec_pub)"; }
  [[ -n ${DOH_SECRET:-} ]] && sec_s="<code>$(html_escape "$(doh_url)")</code>" || sec_s="<i>не задан</i>"
  (( ${RATELIMIT:-0} > 0 )) && { rl_s="⚡ ${RATELIMIT} запр/с"; rl_btn="$(bot_btn '⚪ Выкл Rate limit' sec_rl:0)"; } \
                             || { rl_s="⚠️ выкл (0)"; rl_btn="$(bot_btn '⚡ Rate limit 30/с' sec_rl:30)"; }

  text="🛡 <b>Защита от публичных сканеров</b>${nl}${nl}"
  text+="• Публичный /dns-query: ${pub_s}${nl}"
  text+="• Личный DoH: ${sec_s}${nl}"
  text+="• Rate limit DoT (853): ${rl_s}${nl}${nl}"
  text+="<i>Полная защита закрывает стандартный путь от сканеров и ограничивает флуд на порту 853, не мешая вашим устройствам.</i>"

  if [[ ${DOH_PUBLIC:-1} == 1 || -z ${DOH_SECRET:-} || ${RATELIMIT:-0} == 0 ]]; then
    rows+=("$(bot_row "$(bot_btn '🛡 Включить полную защиту' sec_lock)")")
  fi
  rows+=("$(bot_row "$pub_btn" "$rl_btn")")
  [[ -n ${DOH_SECRET:-} ]] && rows+=("$(bot_row "$(bot_btn '🔄 Перевыпустить мой DoH-ключ' sec_rot)")")
  rows+=("$(bot_row "$(bot_btn '💾 Создать swap 1 ГБ' mkswap)")")
  rows+=("$(bot_row "$(bot_btn '◀️ К доступам' acl)" "$(bot_btn '🏠 Меню' menu)")")
  tg_screen "$text" "$(bot_kb "${rows[@]}")"
}

bot_security_pub_ask() {
  load_env
  if [[ ${DOH_PUBLIC:-1} == 1 ]]; then
    bot_ask "🔒 <b>Закрыть публичный <code>/dns-query</code> (404)?</b>"$'\n\n'"Убедитесь, что ваши устройства уже переведены на секретную DoH-ссылку." sec_pub_off
  else
    bot_ask "🔓 <b>Временно открыть публичный <code>/dns-query</code>?</b>" sec_pub_on
  fi
}

bot_security_lock_exec() {
  load_env; write_auth
  do_doh_secret on || { tg_send "❌ Не удалось включить секретный DoH."; echo "__BOT_REPORTED__"; return 1; }
  if [[ ${RATELIMIT:-0} == 0 ]]; then
    do_ratelimit 30 || tg_send "⚠️ Секретный DoH включён, но не удалось задать Rate limit DoT."
  fi
  local nl=$'\n' msg
  msg="🛡 <b>Защита от сканеров включена</b>${nl}${nl}"
  msg+="• Публичный <code>/dns-query</code> теперь отдаёт 404${nl}"
  msg+="• Rate limit DoT: <code>${RATELIMIT} запр/с</code> (sniproxy в белом списке)${nl}${nl}"
  msg+="<b>Ваш личный DoH:</b>${nl}<code>$(html_escape "$(doh_url)")</code>${nl}${nl}"
  msg+="Обновлённый профиль iPhone / Mac отправлен ниже:"
  tg_send_html "$msg" "$(bot_kb "$(bot_row "$(bot_btn '🏠 Главное меню' menu)")")"
  tg_send_file "$BASE_DIR/profiles/ibradns-doh.mobileconfig" "📱 Обновлённый DoH-профиль владельца (секретный путь)"
  echo "__BOT_REPORTED__"
}

bot_security_rotate_exec() {
  load_env
  do_doh_secret rotate || { tg_send "❌ Не удалось перевыпустить DoH-ключ."; echo "__BOT_REPORTED__"; return 1; }
  local nl=$'\n' msg
  msg="🔄 <b>Ваш личный DoH-ключ перевыпущен</b>${nl}${nl}"
  msg+="Новая ссылка:${nl}<code>$(html_escape "$(doh_url)")</code>${nl}${nl}"
  msg+="Обновлённый профиль iPhone / Mac отправлен ниже:"
  tg_send_html "$msg" "$(bot_kb "$(bot_row "$(bot_btn '🏠 Главное меню' menu)")")"
  tg_send_file "$BASE_DIR/profiles/ibradns-doh.mobileconfig" "📱 Новый DoH-профиль владельца"
  echo "__BOT_REPORTED__"
}

bot_issue_text() {
  local raw=$1 ttl="" name
  local -a parts=()
  read -ra parts <<<"$raw"
  if ((${#parts[@]} >= 2)); then
    local last_idx=$(( ${#parts[@]} - 1 ))
    if parse_ttl_secs "${parts[$last_idx]}" >/dev/null 2>&1; then
      ttl=${parts[$last_idx]}
      unset "parts[$last_idx]"
    fi
  fi
  name=$(norm_source_name "${parts[*]}")
  if [[ -z $name ]]; then
    tg_send_html "Укажите имя клиента: <code>/issue Антон</code> или <code>/issue Антон 7d</code>"
    return 0
  fi
  bg_op_custom "Выдача DNS для «$name»${ttl:+ ($ttl)}" bot_issue_exec "$name" "$ttl"
}

bot_issue_exec() {
  local name=$1 ttl=${2:-} tok
  load_env
  local -a add_a=("$name")
  [[ -n $ttl ]] && add_a+=(--ttl "$ttl")
  if ! do_client_add "${add_a[@]}"; then
    tg_send "❌ Не удалось выдать доступ для «$name» (возможно, такое имя уже занято — проверьте /clients)."
    echo "__BOT_REPORTED__"
    return 1
  fi
  tok=$(cat "$WORK/last_client_tok")
  bot_client_send_card "$tok"
}

bot_client_send_card() { # bot_client_send_card ТОКЕН
  local q=$1 row tok name exp url prof esc_name exp_line="" nl=$'\n' msg
  load_env
  doh_clients_ensure
  row=$(client_lookup "$q") || { tg_send "Клиент не найден."; echo "__BOT_REPORTED__"; return 1; }
  IFS=$'\t' read -r tok name _ exp _ <<<"$row"
  url=$(doh_url "$tok")
  prof=$(gen_client_profile "$tok" "$name")
  esc_name=$(html_escape "$name")
  if [[ ${exp:-0} =~ ^[0-9]+$ && ${exp:-0} -gt 0 ]]; then
    exp_line="${nl}⏳ <i>Доступ активен $(fmt_client_exp "$exp" full)</i>"
  fi

  msg="🛡 <b>Персональный DNS — ${esc_name}</b>${exp_line}${nl}${nl}"
  msg+="🌐 <b>Браузеры (Chrome, Edge, Firefox)</b> → Безопасный DNS:${nl}"
  msg+="<code>$(html_escape "$url")</code>${nl}${nl}"
  msg+="🪟 <b>Windows 11</b> (PowerShell от администратора):${nl}"
  msg+="<code>$(html_escape "$(win11_ps_cmd "$url")")</code>${nl}${nl}"
  msg+="🍏 <b>iPhone / Mac:</b> откройте файл профиля ниже → Настройки → «Профиль загружен» → Установить.${nl}${nl}"
  msg+="🤖 <b>Android:</b> ссылка выше в приложении Intra / AdGuard / RethinkDNS (или системный Частный DNS: <code>$(html_escape "$DOMAIN")</code>)."
  tg_send_html "$msg"
  tg_send_file "$prof" "📱 Профиль DNS для ${name} (iPhone / Mac) — просто перешлите оба сообщения пользователю."
  echo "__BOT_REPORTED__"
}

bot_client_rm_ask() {
  local q=$1 row tok name
  doh_clients_ensure
  row=$(client_lookup "$q") || { tg_send "Клиент не найден."; return 0; }
  IFS=$'\t' read -r tok name _ <<<"$row"
  bot_ask "🗑 <b>Отозвать доступ для «$(html_escape "$name")»?</b>"$'\n\n'"Его ссылка сразу начнёт отдавать 404." cl_rm "$tok"
}

bot_register_commands() {
  local cmds
  cmds='[{"command":"menu","description":"Главное меню"},{"command":"connect","description":"Подключить устройство"},{"command":"clients","description":"Выдать DNS и защита"},{"command":"issue","description":"Выдать персональный DNS"},{"command":"domains","description":"Сайты в прокси"},{"command":"blocklists","description":"Блокировка рекламы"},{"command":"sources","description":"Авто-источники hosts"},{"command":"stats","description":"Статистика за 24 часа"},{"command":"status","description":"Статус сервера"},{"command":"help","description":"Шпаргалка по командам"}]'
  tg_api setMyCommands --data-urlencode "commands=$cmds" >/dev/null 2>&1 || true
}

bot_exec_pending() { # выполнить подтверждённое действие
  local tok=$1 f="$BOT_STATE/pend/$1" act
  [[ -f $f ]] || { tg_send "Этот запрос уже выполнен или устарел."; return 0; }
  act=$(sed -n 1p "$f")
  local -a args=()
  mapfile -t args < <(sed '1d' "$f" | awk 'NF')
  rm -f "$f"
  case $act in
    add)           bg_op "Добавление доменов (${#args[@]})" do_add_domain "${args[@]}" ;;
    remove)        bg_op "Удаление доменов (${#args[@]})" do_remove_domain "${args[@]}" ;;
    restart)       bg_op "Перезапуск контейнеров" docker_restart_all ;;
    update)        bg_op "Обновление Docker-образов" do_update ;;
    import)        bg_op "Импорт списка" bot_import_src "${args[0]}" ;;
    sync_apply)    bg_op_custom "Применение синхронизации" bot_sync_exec "${args[0]}" 0 ;;
    sync_force)    bg_op_custom "Принудительная синхронизация" bot_sync_exec "${args[0]}" 1 ;;
    sync_rollback) bg_op "Откат к снимку ${args[0]}" restore_sync_snapshot "${args[0]}" ;;
    src_rm_purge)  bg_op "Удаление источника и доменов" do_source_remove "${args[0]}" --purge ;;
    src_rm_keep)   bg_op "Удаление источника (домены оставить)" do_source_remove "${args[0]}" --keep ;;
    blist_rm)      bg_op "Удаление блок-листа" do_block_list_remove "${args[0]}" ;;
    cl_rm)         bg_op "Отзыв доступа клиента" do_client_remove "${args[0]}" ;;
    sec_lock)      bg_op_custom "Включение защиты от сканеров" bot_security_lock_exec ;;
    sec_pub_off)   bg_op "Закрытие публичного /dns-query" do_doh_secret public-off ;;
    sec_pub_on)    bg_op "Открытие публичного /dns-query" do_doh_secret public-on ;;
    sec_rot)       bg_op_custom "Перевыпуск DoH-ключа" bot_security_rotate_exec ;;
    mkswap)        bg_op "Создание swap (${args[0]:-1024} МБ)" do_swap "${args[0]:-1024}" ;;
  esac
}

bot_import_src() {
  if [[ $1 =~ ^https?:// ]]; then do_update_list "$1"
  else die "Пришлите ссылку http(s):// или сам файл hosts"; fi
}

bot_import_document() {
  local upd=$1 fid size name path
  fid=$(jq -r '.message.document.file_id' <<<"$upd")
  size=$(jq -r '.message.document.file_size // 0' <<<"$upd")
  name=$(jq -r '.message.document.file_name // "файл"' <<<"$upd")
  if ((size > 5000000)); then tg_send "Файл больше 5 МБ — для hosts это слишком много."; return 0; fi
  path=$(tg_api getFile -G --data-urlencode "file_id=$fid" 2>/dev/null | jq -r '.result.file_path // empty')
  [[ -n $path ]] || { tg_send "Не удалось получить файл из Telegram."; return 0; }
  bg_op "Импорт файла $name" bot_import_tgfile "$path"
}

bot_import_tgfile() {
  local f="$WORK/tg_import.txt"
  curl -fsS -m 60 -K <(printf 'url = "https://api.telegram.org/file/bot%s/%s"\n' "$TG_TOKEN" "$1") -o "$f" 2>>"$LOG" \
    || die "Не удалось скачать файл из Telegram"
  do_update_list "$f"
}

bot_send_profiles() {
  gen_profiles >/dev/null
  tg_send_file "$BASE_DIR/profiles/ibradns-dot.mobileconfig" "📱 DoT-профиль. Откройте на iPhone или Mac → «Установить»."
  if ((ENABLE_DOH)); then
    tg_send_file "$BASE_DIR/profiles/ibradns-doh.mobileconfig" "📱 DoH-профиль — работает и там, где закрыт порт 853."
  fi
  echo "Профили отправлены в чат"
}

bot_backup() {
  local out
  out="$WORK/ibradns-backup-$(date +%F_%H%M).tar.gz.enc"
  make_backup "$out"
  tg_send_file "$out" "💾 Зашифрованная резервная копия. Пароль: sudo ibradns --backup-pass (на сервере). Храните его отдельно."
  rm -f "$out"
  echo "Архив отправлен в чат"
}

bot_logs_text() {
  {
    echo "── ibradns.log ──"; tail -n 25 "$LOG" 2>/dev/null
    echo "── sniproxy ──";    docker logs --tail 10 sniproxy 2>&1
    echo "── adguardhome ──"; docker logs --tail 10 adguardhome 2>&1
  } | sed -E 's/[0-9]{6,}:[A-Za-z0-9_-]{30,}/<токен>/g; s/(ADMIN_PASS|DOH_SECRET|password|pass)=[^ ]*/\1=***/Ig' | tail -c 3600
}

bot_run() { # точка входа сервиса ibradns-bot
  NONINTERACTIVE=1
  require_installed; load_env; load_tg
  [[ -n $TG_TOKEN && -n $TG_CHAT ]] || die "Telegram не настроен: sudo ibradns --bot"
  mkdir -p "$BOT_STATE/pend"; chmod 700 "$BOT_STATE"
  local offset=0 resp upd last_prune=0 now_ts
  [[ -s $BOT_STATE/offset ]] && offset=$(cat "$BOT_STATE/offset")
  bot_register_commands
  log_line "bot: запущен (владелец $TG_CHAT, версия $IBR_VERSION)"
  while :; do
    if (( SECONDS - last_prune >= 300 )); then
      last_prune=$SECONDS
      if [[ -s $DOH_CLIENTS_FILE ]]; then
        now_ts=$(date +%s)
        if awk -F'\t' -v now="$now_ts" '($4+0) > 0 && ($4+0) <= now { found=1; exit } END { exit !found }' "$DOH_CLIENTS_FILE"; then
          ( do_clients_prune --quiet >>"$LOG" 2>&1 || true ) </dev/null &
        fi
      fi
    fi
    resp=$(tg_api getUpdates -G --data-urlencode timeout=30 --data-urlencode "offset=$offset" \
           --data-urlencode 'allowed_updates=["message","callback_query"]' 2>/dev/null) || { sleep 5; continue; }
    jq -e '.ok == true' >/dev/null 2>&1 <<<"$resp" || { sleep 5; continue; }
    while IFS= read -r upd; do
      offset=$(( $(jq -r '.update_id' <<<"$upd") + 1 ))
      printf '%s' "$offset" >"$BOT_STATE/offset"
      bot_handle "$upd" || log_line "bot: ошибка обработки обновления"
    done < <(jq -c '.result[]?' <<<"$resp")
  done
}

# ═════════════════════════ интерактивное меню ═════════════════════════
show_dashboard() {
  local ag sni bot_s days n_p n_b
  ag=$(docker inspect -f '{{.State.Running}}' adguardhome 2>/dev/null)
  sni=$(docker inspect -f '{{.State.Running}}' sniproxy 2>/dev/null)
  n_p=$(wc -l <"$BASE_DIR/proxy_domains.txt" 2>/dev/null || echo 0)
  n_b=$(wc -l <"$BASE_DIR/block_domains.txt" 2>/dev/null || echo 0)
  if systemctl is-active --quiet ibradns-bot.service 2>/dev/null; then bot_s="${GRN}работает${RST}"
  elif [[ -f $TG_CONF ]]; then bot_s="${YLW}не запущен${RST}"
  else bot_s="${DIM}не настроен${RST}"; fi
  days=$(cert_days 2>/dev/null) || days="?"
  echo "  ${GRN}●${RST} ${BLD}$DOMAIN${RST}   ${DIM}ibradns v$IBR_VERSION${RST}"
  echo "    AdGuard: $([[ $ag == true ]] && echo "${GRN}работает${RST}" || echo "${RED}остановлен${RST}")   Прокси: $([[ $sni == true ]] && echo "${GRN}работает${RST}" || echo "${RED}остановлен${RST}")"
  echo "    Доменов: $n_p   Блокировок: $n_b   Сертификат: ${days} дн.   Telegram-бот: $bot_s"
  echo
}

pause() { read -r -p "  ${DIM}Enter — вернуться в меню…${RST} " _; }

blocks_menu() {
  local c x; local -a args=()
  while :; do
    echo; echo "  ${BLD}Блокировки рекламы и подписки AdGuard${RST}"
    echo "    1) Добавить домен вручную      4) Список подписок (блок-листы)"
    echo "    2) Убрать домен вручную        5) Добавить подписку (URL)"
    echo "    3) Показать ручные блокировки  6) Удалить подписку (URL|имя)"
    echo "                                   7) Обновить подписки сейчас"
    echo "    0) Назад"
    read -r -p "  Выбор: " c
    case $c in
      1) read -r -p "  Домены через пробел: " -a args; (dispatch --block-add "${args[@]}") ;;
      2) read -r -p "  Домены через пробел: " -a args; (dispatch --block-remove "${args[@]}") ;;
      3) (dispatch --list-blocks) ;;
      4) (dispatch --block-lists) ;;
      5) read -r -p "  URL (и опционально имя через пробел): " -a args; (dispatch --block-list-add "${args[@]}") ;;
      6) read -r -p "  URL или имя подписки: " x; (dispatch --block-list-remove "$x") ;;
      7) (dispatch --block-list-refresh) ;;
      *) return 0 ;;
    esac
    pause
  done
}

sources_menu() {
  local c x n e; local -a args=()
  while :; do
    echo; echo "  ${BLD}Источники проксируемых доменов${RST}"
    echo "    1) Список источников           4) Синхронизировать все"
    echo "    2) Добавить источник (URL)     5) Синхронизировать один (ID|имя)"
    echo "    3) Удалить источник (ID)       6) Превью синхронизации (--dry-run)"
    echo "    0) Назад"
    read -r -p "  Выбор: " c
    case $c in
      1) (dispatch --sources) ;;
      2) read -r -p "  URL источника: " x
         read -r -p "  Имя (Enter — авто): " n
         read -r -p "  Период [24h]: " e; e=${e:-24h}
         args=("$x" --every "$e"); [[ -n $n ]] && args+=(--name "$n")
         (dispatch --source-add "${args[@]}") ;;
      3) read -r -p "  ID или имя источника: " x
         if confirm "Удалить также домены этого источника (--purge)?" n; then
           (dispatch --source-remove "$x" --purge)
         else
           (dispatch --source-remove "$x" --keep)
         fi ;;
      4) (dispatch --sync) ;;
      5) read -r -p "  ID или имя источника: " x; (dispatch --sync "$x") ;;
      6) (dispatch --sync --dry-run) ;;
      *) return 0 ;;
    esac
    pause
  done
}

access_menu() {
  local c x
  while :; do
    echo; echo "  ${BLD}Доступ, клиенты DoH и защита от сканеров${RST}"
    echo "    1) Показать клиентов и статус защиты    5) Включить секретный DoH (закрыть /dns-query)"
    echo "    2) Выдать доступ пользователю           6) Открыть / закрыть публичный /dns-query"
    echo "    3) Отозвать доступ клиента              7) Настроить Rate limit DoT (853)"
    echo "    4) Перевыпустить свой DoH-ключ          8) Создать swap-файл (1024 МБ)"
    echo "    0) Назад"
    read -r -p "  Выбор: " c
    case $c in
      1) (dispatch --clients) ;;
      2) local ttl_in; read -r -p "  Имя пользователя/устройства: " x
         read -r -p "  Срок (Enter — бессрочно, напр. 7d или 12h): " ttl_in
         if [[ -n $ttl_in ]]; then (dispatch --client-add "$x" --ttl "$ttl_in"); else (dispatch --client-add "$x"); fi ;;
      3) read -r -p "  Имя или токен клиента: " x; (dispatch --client-remove "$x") ;;
      4) (dispatch --doh-secret rotate) ;;
      5) (dispatch --doh-secret on) ;;
      6) read -r -p "  Режим (public-on / public-off): " x; (dispatch --doh-secret "$x") ;;
      7) read -r -p "  Запросов/сек (0 — выкл, рек. 30): " x; (dispatch --ratelimit "$x") ;;
      8) (dispatch --swap 1024) ;;
      *) return 0 ;;
    esac
    pause
  done
}

bot_menu() {
  local c
  while :; do
    echo; echo "  ${BLD}Telegram-бот${RST}"
    echo "    1) Настроить / привязать аккаунт    2) Перезапустить"
    echo "    3) Остановить                       4) Статус        0) Назад"
    read -r -p "  Выбор: " c
    case $c in
      1) (dispatch --bot) ;;
      2) systemctl restart ibradns-bot.service && ok "Бот перезапущен" || err "Бот не настроен — сначала пункт 1" ;;
      3) systemctl stop ibradns-bot.service && ok "Бот остановлен" ;;
      4) systemctl --no-pager status ibradns-bot.service 2>/dev/null | head -n 12 ;;
      *) return 0 ;;
    esac
    pause
  done
}

main_loop() {
  local c x
  while :; do
    clear 2>/dev/null || true
    banner
    if is_installed; then
      load_env
      show_dashboard
      cat <<EOF
    ${BLD} 1${RST}) Статус и проверка работы         ${BLD} 9${RST}) Telegram-бот
    ${BLD} 2${RST}) Проверить все домены             ${BLD}10${RST}) Сторож
    ${BLD} 3${RST}) Добавить домен                   ${BLD}11${RST}) Резервная копия
    ${BLD} 4${RST}) Удалить домен                    ${BLD}12${RST}) Обновить Docker-образы
    ${BLD} 5${RST}) Список доменов                   ${BLD}13${RST}) Обновить ibradns (--upgrade)
    ${BLD} 6${RST}) Пополнить список (hosts / URL)   ${BLD}14${RST}) Переустановить
    ${BLD} 7${RST}) Блокировки и подписки AdGuard    ${BLD}15${RST}) Удалить
    ${BLD} 8${RST}) Профили для iPhone / Mac         ${BLD}16${RST}) Источники и синхронизация
    ${BLD}17${RST}) Доступ, клиенты и защита         ${BLD}18${RST}) Статистика за 24 часа
    ${BLD}19${RST}) Обновить скрипт (--self-update)  ${BLD} 0${RST}) Выход
EOF
      read -r -p "  Выбор: " c
      case $c in
        1) (dispatch --status) ;;
        2) (dispatch --test) ;;
        3) read -r -p "  Домен (example.com — с поддоменами; =a.example.com — точное имя): " x; (dispatch --add-domain "$x") ;;
        4) read -r -p "  Какой домен убрать: " x; (dispatch --remove-domain "$x") ;;
        5) (dispatch --list-domains) ;;
        6) read -r -p "  Путь к hosts-файлу или URL: " x; (dispatch --update-list "$x") ;;
        7) blocks_menu; continue ;;
        8) (dispatch --profile) ;;
        9) bot_menu; continue ;;
        10) (dispatch --monitor) ;;
        11) (dispatch --backup) ;;
        12) (dispatch --update) ;;
        13) (dispatch --upgrade) ;;
        14) (dispatch --reinstall) ;;
        15) (dispatch --uninstall) ;;
        16) sources_menu; continue ;;
        17) access_menu; continue ;;
        18) (dispatch --stats) ;;
        19) (dispatch --self-update) ;;
        0) exit 0 ;;
        *) continue ;;
      esac
    else
      echo "  ${YLW}●${RST} ibradns ещё не установлен"; echo
      cat <<EOF
    ${BLD}1${RST}) Установить (мастер вопросов)
    ${BLD}2${RST}) Восстановить из резервной копии
    ${BLD}3${RST}) Показать шаблон файла настроек для установки без вопросов
    ${BLD}0${RST}) Выход
EOF
      read -r -p "  Выбор: " c
      case $c in
        1) (dispatch --install) ;;
        2) read -r -p "  Путь к архиву бэкапа: " x; (dispatch --restore "$x") ;;
        3) gen_config ;;
        0) exit 0 ;;
        *) continue ;;
      esac
    fi
    pause
  done
}

# ═════════════════════════ точка входа ═════════════════════════
dispatch() { # dispatch КОМАНДА [АРГУМЕНТЫ…]
  local cmd=$1; shift
  case $cmd in
    --install|--reinstall|--upgrade|--self-update|--restore|--uninstall|--update|--monitor|--bot|\
    --add-domain|--remove-domain|--update-list|--block-add|--block-remove|--backup|\
    --block-list-add|--block-list-remove|--block-list-refresh|\
    --source-add|--source-remove|--sync|\
    --client-add|--client-remove|--doh-secret|--ratelimit|--swap)
      take_lock ;;
  esac
  case $cmd in
    --install)            do_install ;;
    --reinstall)          FORCE_REINSTALL=1; do_install ;;
    --upgrade)            do_upgrade ;;
    --self-update)        do_self_update "$@" ;;
    --status)             do_status ;;
    --stats)              do_stats ;;
    --test)               do_test_domains ;;
    --list-domains)       do_list_domains ;;
    --list-blocks)        do_list_blocks ;;
    --add-domain)         do_add_domain "$@" ;;
    --remove-domain)      do_remove_domain "$@" ;;
    --update-list)        do_update_list "${1:-}" ;;
    --block-add)          do_block_add "$@" ;;
    --block-remove)       do_block_remove "$@" ;;
    --block-lists)        do_block_lists ;;
    --block-list-add)     do_block_list_add "$@" ;;
    --block-list-remove)  do_block_list_remove "$@" ;;
    --block-list-refresh) do_block_list_refresh ;;
    --sources)            do_sources ;;
    --source-add)         do_source_add "$@" ;;
    --source-remove)      do_source_remove "$@" ;;
    --sync)               do_sync "$@" ;;
    --sync-run)           do_sync_run ;;
    --clients)            do_clients ;;
    --client-add)         do_client_add "$@" ;;
    --client-remove)      do_client_remove "$@" ;;
    --clients-prune)      do_clients_prune "$@" ;;
    --doh-secret)         do_doh_secret "$@" ;;
    --ratelimit)          do_ratelimit "$@" ;;
    --swap)               do_swap "$@" ;;
    --profile)            do_profile ;;
    --monitor)            do_monitor ;;
    --bot)                do_bot_setup ;;
    --bot-run)            bot_run ;;
    --update)             do_update ;;
    --backup)             do_backup "${1:-}" ;;
    --backup-pass)        do_backup_pass ;;
    --password)           do_password ;;
    --logs)               do_logs ;;
    --restore)            do_restore "${1:-}" ;;
    --uninstall)          do_uninstall ;;
  esac
}

main() {
  local cmd="" ; local -a args=()
  while (($#)); do
    case $1 in
      -h|--help) usage; exit 0 ;;
      --version) echo "ibradns $IBR_VERSION ($AUTHOR)"; exit 0 ;;
      --gen-config) gen_config; exit 0 ;;
      --config) [[ -n ${2:-} ]] || die "--config требует путь к файлу"; CONFIG_FILE=$2; shift 2 ;;
      -y|--yes) NONINTERACTIVE=1; shift ;;
      --install|--reinstall|--upgrade|--status|--stats|--test|--list-domains|--list-blocks|--profile|--monitor|\
      --block-lists|--block-list-refresh|--sources|--sync-run|--clients|\
      --bot|--bot-run|--update|--backup-pass|--password|--logs|--uninstall)
        cmd=$1; shift ;;
      --add-domain|--remove-domain|--update-list|--block-add|--block-remove|--backup|--restore|\
      --block-list-add|--block-list-remove|--source-add|--source-remove|--sync|\
      --client-add|--client-remove|--clients-prune|--doh-secret|--ratelimit|--swap|--self-update)
        cmd=$1; shift; args=("$@"); break ;;
      *) die "Неизвестный параметр: $1  (см. --help)" ;;
    esac
  done

  init_runtime "${cmd:-menu}"
  [[ -n $CONFIG_FILE && -z $cmd ]] && cmd=--install
  if [[ -z $cmd ]]; then
    [[ -t 0 ]] || die "Без команды нужен терминал. Список команд: sudo ibradns --help"
    main_loop
    exit 0
  fi
  [[ $cmd == --bot-run || $cmd == --sync-run || $cmd == --clients-prune ]] || banner
  dispatch "$cmd" "${args[@]}"
}

# Тесты подключают скрипт с IBRADNS_LIB=1 и вызывают функции без запуска main
[[ ${IBRADNS_LIB:-0} == 1 ]] || main "$@"
