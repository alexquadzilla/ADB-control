#!/system/bin/sh
# ============================================================
#  network_watchdog.sh - мониторинг сети LED-экрана
#  Android 11 / Amlogic t982 / userdebug / mksh
#
#  A. Есть IP на wlan0/eth0 -> пинг; 5 неудач -> reboot (макс 3)
#  B. Только USB-сеть       -> режим отладки, НЕ перезагружаем
#  C. Нет ни одного IP      -> авария, считаем ошибки -> reboot
#  D. Флаг обслуживания     -> полная пауза watchdog
#
#  Формат: LF, UTF-8 без BOM
# ============================================================

DIR=/data/local/tmp/scripts
PIDFILE="$DIR/watchdog.pid"
COUNTER_FILE="$DIR/reboot_counter.txt"
LOG="$DIR/watchdog.log"
PAUSE_FLAG="$DIR/.debug_pause"

MAX_ERRORS=5
MAX_REBOOTS=3
MAX_LOG_LINES=500
KEEP_LOG_LINES=250
CHECK_INTERVAL=30

ERRORS=0
REBOOTS=0
PAUSED=0

mkdir -p "$DIR"

log() {
    echo "$(date '+%Y-%m-%d %H:%M:%S') $*" >> "$LOG"
}

# Ротация вызывается В КАЖДОЙ итерации, а не только при старте
rotate_log() {
    [ -f "$LOG" ] || return 0
    LINES=$(wc -l < "$LOG" 2>/dev/null | tr -d ' ')
    case "$LINES" in ''|*[!0-9]*) return 0 ;; esac
    if [ "$LINES" -gt "$MAX_LOG_LINES" ]; then
        tail -n "$KEEP_LOG_LINES" "$LOG" > "$LOG.tmp" && mv "$LOG.tmp" "$LOG"
    fi
}

# IPv4 на интерфейсе, исключая link-local 169.254.x.x (DHCP не ответил)
iface_has_ip() {
    ip addr show "$1" 2>/dev/null | grep 'inet ' | grep -qv '169\.254\.'
}

# Основной хост + резервный (защита от ложных ребутов)
has_internet() {
    ping -c 2 -W 10 8.8.8.8 > /dev/null 2>&1 && return 0
    ping -c 2 -W 10 1.1.1.1 > /dev/null 2>&1 && return 0
    return 1
}

# Режим обслуживания: файл-флаг ИЛИ системное свойство
debug_pause_active() {
    [ -f "$PAUSE_FLAG" ] && return 0
    [ "$(getprop persist.led.debug 2>/dev/null)" = "1" ] && return 0
    return 1
}

reset_counters() {
    if [ "$ERRORS" -gt 0 ] || [ "$REBOOTS" -gt 0 ] || [ -f "$COUNTER_FILE" ]; then
        log "$1 (было errors=$ERRORS reboots=$REBOOTS)"
        ERRORS=0
        REBOOTS=0
        rm -f "$COUNTER_FILE"
        sync
    fi
}

handle_error() {
    ERRORS=$((ERRORS + 1))
    log "$1 errors=$ERRORS/$MAX_ERRORS reboots=$REBOOTS/$MAX_REBOOTS"
    if [ "$ERRORS" -ge "$MAX_ERRORS" ]; then
        if [ "$REBOOTS" -ge "$MAX_REBOOTS" ]; then
            log "ЛИМИТ РЕБУТОВ ($MAX_REBOOTS). Ждём восстановления сети."
            ERRORS=0
        else
            REBOOTS=$((REBOOTS + 1))
            echo "$REBOOTS" > "$COUNTER_FILE"
            sync
            log "REBOOT # $REBOOTS"
            sync
            /system/bin/reboot
            sleep 60
        fi
    fi
}

# === Защита от дублей: PID-файл + проверка cmdline ===
if [ -f "$PIDFILE" ]; then
    OLD_PID=$(cat "$PIDFILE" 2>/dev/null | tr -d ' \r\n')
    case "$OLD_PID" in
        ''|*[!0-9]*) ;;
        *)
            if kill -0 "$OLD_PID" 2>/dev/null; then
                if tr '\0' ' ' < "/proc/$OLD_PID/cmdline" 2>/dev/null | grep -q 'network_watchdog'; then
                    exit 0
                fi
            fi
            ;;
    esac
fi

echo $$ > "$PIDFILE"
trap 'rm -f "$PIDFILE"' EXIT

# === Читаем счётчик ребутов с валидацией ===
if [ -f "$COUNTER_FILE" ]; then
    REBOOTS=$(cat "$COUNTER_FILE" 2>/dev/null | tr -d ' \r\n')
fi
case "$REBOOTS" in ''|*[!0-9]*) REBOOTS=0 ;; esac

rotate_log
log "START. pid=$$ reboots=$REBOOTS"

while true; do
    rotate_log

    # === D. Режим обслуживания ===
    if debug_pause_active; then
        if [ "$PAUSED" -eq 0 ]; then
            log "РЕЖИМ ОБСЛУЖИВАНИЯ. Watchdog на паузе."
            PAUSED=1
        fi
        ERRORS=0
        sleep "$CHECK_INTERVAL"
        continue
    fi
    if [ "$PAUSED" -eq 1 ]; then
        log "Режим обслуживания снят. Watchdog возобновлён."
        PAUSED=0
    fi

    # === Определяем тип подключения ===
    HAS_MAIN_NET=0
    iface_has_ip wlan0 && HAS_MAIN_NET=1
    iface_has_ip eth0  && HAS_MAIN_NET=1

    HAS_USB_NET=0
    iface_has_ip rndis0 && HAS_USB_NET=1
    iface_has_ip usb0   && HAS_USB_NET=1

    if [ "$HAS_MAIN_NET" -eq 1 ]; then
        # === A. Wi-Fi или Ethernet ===
        if has_internet; then
            reset_counters "PING OK. Сброс счётчиков"
        else
            handle_error "Нет интернета (IP есть, пинг не проходит)."
        fi
    elif [ "$HAS_USB_NET" -eq 1 ]; then
        # === B. Только USB (тетеринг) ===
        reset_counters "Обнаружена USB-сеть. Сброс счётчиков"
    else
        # === C. Полная изоляция ===
        handle_error "Нет активного подключения (ни Wi-Fi/Ethernet, ни USB)."
    fi

    sleep "$CHECK_INTERVAL"
done