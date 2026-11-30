#!/system/bin/sh
# ============================================================
#  led_startup.sh - автозапуск сервисов LED-экрана
#  Запускается init-сервисом led_monitor при sys.boot_completed=1
#  Android 11 / Amlogic t982 / userdebug / mksh
#
#  1. Первый запуск после установки - ADB не трогаем (маркер)
#  2. Последующие запуски - закрываем классический порт 5555
#  3. Wireless Debugging НЕ трогаем
#  4. Сторож: прошивка переоткрывает 5555 - закрываем снова
#  5. Через 90 сек запускаем watchdog и cache_cleaner
#  6. Бесконечный цикл держит сервис живым
#
#  Формат: LF, UTF-8 без BOM
# ============================================================

DIR=/data/local/tmp/scripts
FIRST_RUN_MARKER="$DIR/.first_run_after_install"
GUARD_PAUSE="$DIR/.adb_guard_pause"
LOG="$DIR/adb_guard.log"

MAX_LOG_LINES=200
KEEP_LOG_LINES=100
GUARD_INTERVAL=60
BOOT_WAIT=90

mkdir -p "$DIR"

log() {
    echo "$(date '+%Y-%m-%d %H:%M:%S') $*" >> "$LOG"
}

rotate_log() {
    [ -f "$LOG" ] || return 0
    LINES=$(wc -l < "$LOG" 2>/dev/null | tr -d ' ')
    case "$LINES" in ''|*[!0-9]*) return 0 ;; esac
    if [ "$LINES" -gt "$MAX_LOG_LINES" ]; then
        tail -n "$KEEP_LOG_LINES" "$LOG" > "$LOG.tmp" && mv "$LOG.tmp" "$LOG"
    fi
}

# Закрываем ТОЛЬКО классический TCP-ADB.
# Беспроводную отладку намеренно не трогаем.
close_tcp_adb() {
    setprop persist.adb.tcp.port 0
    setprop service.adb.tcp.port 0
    setprop ctl.restart adbd
    log "TCP ADB (5555) закрыт. Wireless Debugging не тронут."
}

# === 1. Маркер первого запуска после установки ===
if [ -f "$FIRST_RUN_MARKER" ]; then
    rm -f "$FIRST_RUN_MARKER"
    log "Первый запуск после установки. ADB оставлен открытым для проверки."
else
    close_tcp_adb
fi

# === 2. Ждём полной загрузки системы ===
sleep "$BOOT_WAIT"

# === 3. Запуск фоновых сервисов ===
# Защита от дублей - внутри самих скриптов через PID-файлы
nohup /system/bin/sh "$DIR/network_watchdog.sh" >/dev/null 2>&1 </dev/null &
nohup /system/bin/sh "$DIR/cache_cleaner.sh" >/dev/null 2>&1 </dev/null &
log "Запущены network_watchdog.sh и cache_cleaner.sh"

# === 4. Держим сервис живым + сторож порта 5555 ===
while true; do
    sleep "$GUARD_INTERVAL"
    rotate_log

    # Пауза на время обслуживания или первого запуска
    [ -f "$GUARD_PAUSE" ] && continue
    [ -f "$FIRST_RUN_MARKER" ] && continue

    NEED_CLOSE=0
    P=$(getprop service.adb.tcp.port)
    PP=$(getprop persist.adb.tcp.port)
    [ -n "$P" ]  && [ "$P"  != "0" ] && NEED_CLOSE=1
    [ -n "$PP" ] && [ "$PP" != "0" ] && NEED_CLOSE=1

    if [ "$NEED_CLOSE" -eq 1 ]; then
        log "Прошивка переоткрыла порт: service=$P persist=$PP"
        close_tcp_adb
    fi
done