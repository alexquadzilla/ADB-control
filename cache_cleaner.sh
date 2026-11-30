#!/system/bin/sh
# ============================================================
#  cache_cleaner.sh - очистка кэша LED-экрана
#
#  Приоритет 1: /data заполнен >= 90% (проверка раз в сутки)
#  Приоритет 2: плановая очистка 10 и 20 числа (не чаще 2 суток)
#  Приоритет 3: страховка, если прошло > 25 суток
#
#  НИКОГДА не трогаем:
#    files/ (content_cache - ролики для оффлайн-показа)
#    databases/, shared_prefs/
#    /data/local/tmp/scripts/ (сами скрипты!)
#
#  Формат: LF, UTF-8 без BOM
# ============================================================

DIR=/data/local/tmp/scripts
PIDFILE="$DIR/cache_cleaner.pid"
LOG="$DIR/cache_cleaner.log"
MARKER="$DIR/last_clean_timestamp.txt"
STORAGE_MARKER="$DIR/last_storage_check.txt"

MAX_LOG_LINES=200
KEEP_LOG_LINES=100
STORAGE_THRESHOLD=90
STORAGE_CHECK_INTERVAL=86400
PLAN_MIN_GAP=172800
FALLBACK_INTERVAL=2160000
LOOP_INTERVAL=3600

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

read_ts() {
    TS=0
    [ -f "$1" ] && TS=$(cat "$1" 2>/dev/null | tr -d ' \r\n')
    case "$TS" in ''|*[!0-9]*) TS=0 ;; esac
    echo "$TS"
}

# Возвращает 0 и печатает процент, если место заканчивается
check_storage() {
    USAGE=$(df /data 2>/dev/null | tail -1 | awk '{print $5}' | tr -d '% ')
    case "$USAGE" in ''|*[!0-9]*) return 1 ;; esac
    if [ "$USAGE" -ge "$STORAGE_THRESHOLD" ]; then
        echo "$USAGE"
        return 0
    fi
    return 1
}

perform_clean() {
    CLEAN_REASON="$1"
    BEFORE=$(df /data 2>/dev/null | tail -1 | awk '{print $5}')
    log "$CLEAN_REASON"

    # 1. Штатная очистка кэша через Android API
    pm trim-caches 100G > /dev/null 2>&1

    # 2. Кэш приложений.
    #    ВАЖНО: glob раскрывает sh -c, а НЕ find (find не запускает shell).
    #    -maxdepth 2 = /data/data/<pkg>/cache, внутрь files/ не заходим.
    find /data/data -maxdepth 2 -type d -name 'cache' -exec sh -c 'rm -rf "$1"/*' _ {} \; 2>/dev/null
    find /data/data -maxdepth 2 -type d -name 'code_cache' -exec sh -c 'rm -rf "$1"/*' _ {} \; 2>/dev/null
    find /sdcard/Android/data -maxdepth 2 -type d -name 'cache' -exec sh -c 'rm -rf "$1"/*' _ {} \; 2>/dev/null

    # 3. Кэш системного провайдера загрузок
    rm -rf /data/data/com.android.providers.downloads/cache/* 2>/dev/null

    # 4. Неиспользуемый встроенный плеер рекламы
    rm -rf /sdcard/etv/* 2>/dev/null

    # 5. Логи крашей
    rm -rf /sdcard/crashlog/* 2>/dev/null

    # 6. Только файлы верхнего уровня /data/local/tmp.
    #    Каталог scripts/ НЕ удаляется - там живут сами скрипты.
    rm -rf /data/local/tmp/*.log 2>/dev/null
    rm -rf /data/local/tmp/*.tmp 2>/dev/null

    date +%s > "$MARKER"
    sync
    AFTER=$(df /data 2>/dev/null | tail -1 | awk '{print $5}')
    log "Очистка завершена. /data занят: было ${BEFORE:-?}, стало ${AFTER:-?}"
}

# === Защита от дублей ===
if [ -f "$PIDFILE" ]; then
    OLD_PID=$(cat "$PIDFILE" 2>/dev/null | tr -d ' \r\n')
    case "$OLD_PID" in
        ''|*[!0-9]*) ;;
        *)
            if kill -0 "$OLD_PID" 2>/dev/null; then
                if tr '\0' ' ' < "/proc/$OLD_PID/cmdline" 2>/dev/null | grep -q 'cache_cleaner'; then
                    exit 0
                fi
            fi
            ;;
    esac
fi

echo $$ > "$PIDFILE"
trap 'rm -f "$PIDFILE"' EXIT

rotate_log
log "START. pid=$$"

while true; do
    rotate_log
    NOW=$(date +%s)

    LAST_CLEAN=$(read_ts "$MARKER")
    ELAPSED=$((NOW - LAST_CLEAN))

    SHOULD_CLEAN=0
    CLEAN_REASON=""

    # === Приоритет 1: место на /data (раз в сутки) ===
    LAST_STORAGE_CHECK=$(read_ts "$STORAGE_MARKER")
    if [ $((NOW - LAST_STORAGE_CHECK)) -ge "$STORAGE_CHECK_INTERVAL" ]; then
        USAGE=$(check_storage)
        if [ $? -eq 0 ]; then
            SHOULD_CLEAN=1
            CLEAN_REASON="КРИТИЧНО: /data заполнен на ${USAGE}%. Внеплановая очистка."
        fi
        echo "$NOW" > "$STORAGE_MARKER"
    fi

    # === Приоритет 2: плановая 10 / 20 числа ===
    if [ "$SHOULD_CLEAN" -eq 0 ]; then
        DAY=$(date '+%d')
        if [ "$DAY" = "10" ] || [ "$DAY" = "20" ]; then
            if [ "$ELAPSED" -gt "$PLAN_MIN_GAP" ]; then
                SHOULD_CLEAN=1
                CLEAN_REASON="Плановая очистка (день $DAY)"
            fi
        fi
    fi

    # === Приоритет 3: страховка 25 суток ===
    if [ "$SHOULD_CLEAN" -eq 0 ] && [ "$ELAPSED" -gt "$FALLBACK_INTERVAL" ]; then
        SHOULD_CLEAN=1
        CLEAN_REASON="Страховка: с последней очистки прошло более 25 суток"
    fi

    if [ "$SHOULD_CLEAN" -eq 1 ]; then
        perform_clean "$CLEAN_REASON"
    fi

    sleep "$LOOP_INTERVAL"
done