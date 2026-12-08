package com.alexquadzilla.ledcontrol.data

import com.alexquadzilla.ledcontrol.adb.AdbClient
import java.io.File

/**
 * Сбор логов + анализ по 6 сценариям (перенос led_diag.bat / full_logger --snapshot).
 * Возвращает текстовый отчёт в формате [!]/[ok]/[--] + строки.
 */
class Diag(private val client: AdbClient) {

    companion object {
        private const val SDIR = "/data/local/tmp/scripts"
    }

    /** Собирает файлы снапшота в локальную папку dir; возвращает список имён */
    suspend fun collect(dir: File): List<String> {
        dir.mkdirs()
        val got = mutableListOf<String>()
        suspend fun pullText(name: String, cmd: String) {
            try {
                val out = client.shell(cmd, 60000)
                File(dir, name).writeText(out)
                got.add(name)
            } catch (_: Exception) {
                // сбой одной команды не прерывает весь снапшот; analyze отметит файл отсутствующим
            }
        }
        pullText("log.txt", "logcat -d -v threadtime -t 4000")
        pullText("dropbox.txt", "dumpsys dropbox --print")
        pullText("crash_list.txt", "ls -l /data/tombstones /data/anr 2>/dev/null")
        pullText("boot_reason.txt", "getprop ro.boot.bootreason; getprop sys.boot.reason")
        pullText("dmesg.txt", "dmesg")
        pullText("df.txt", "df -h")
        pullText("memory.txt", "cat /proc/meminfo")
        pullText("top.txt", "top -b -n 1")
        pullText("thermal_snapshot.txt", "for z in /sys/class/thermal/thermal_zone*; do echo \"\$z \$(cat \$z/type 2>/dev/null) \$(cat \$z/temp 2>/dev/null)\"; done")
        pullText("power_ac.txt", "dumpsys battery")
        pullText("wifi_dumpsys.txt", "dumpsys wifi")
        pullText("dhcp.txt", "dumpsys dhcp")
        pullText("iw_link.txt", "iw dev wlan0 link 2>/dev/null; cat /proc/net/wireless 2>/dev/null")
        pullText("ip_stats.txt", "ip -s link")
        pullText("emmc_health.txt", "cat /sys/class/mmc_host/mmc0/mmc0:0001/life_time 2>/dev/null; cat /sys/class/mmc_host/mmc0/mmc0:0001/pre_eol_info 2>/dev/null")
        pullText("ufs_health.txt", "cat /sys/devices/platform/*/health_descriptor/life_time_estimation_a 2>/dev/null")
        pullText("last_clean_timestamp.txt", "cat $SDIR/last_clean_timestamp.txt 2>/dev/null")
        // kernel ring (сценарий 1)
        val ringDir = File(dir, "device_ring"); ringDir.mkdirs()
        try {
            File(ringDir, "ring_kernel.log").writeText(client.shell("logcat -d -b kernel -v threadtime", 60000))
            got.add("device_ring/ring_kernel.log")
        } catch (_: Exception) {
        }
        // pstore
        val pstore = File(dir, "pstore"); pstore.mkdirs()
        val ps = try { client.shell("ls /sys/fs/pstore 2>/dev/null") } catch (_: Exception) { "" }
        for (raw in ps.lines().map { it.trim() }.filter { it.isNotEmpty() }) {
            val f = raw.substringAfterLast('/')
            if (f.isEmpty() || f == "." || f == "..") continue
            try {
                File(pstore, f).writeText(client.shell("cat /sys/fs/pstore/$f 2>/dev/null", 30000))
                got.add("pstore/$f")
            } catch (_: Exception) {
            }
        }
        return got
    }

    /** Анализ по 6 сценариям; отчёт как в led_diag */
    fun analyze(dir: File): String {
        val sb = StringBuilder()
        fun read(name: String): String? = File(dir, name).takeIf { it.exists() }?.readText()
        fun grep(name: String, pattern: String, label: String, cap: Int = 8, ignoreCase: Boolean = true) {
            val text = read(name)
            if (text == null) { sb.appendLine("[--] $label - файл отсутствует"); return }
            val rx = Regex(Regex.escape(pattern), if (ignoreCase) setOf(RegexOption.IGNORE_CASE) else emptySet())
            val hits = text.lines().filter { rx.containsMatchIn(it) }
            if (hits.isEmpty()) sb.appendLine("[ok] $label - не найдено")
            else {
                sb.appendLine("[!] $label")
                hits.take(cap).forEach { sb.appendLine("    $it") }
            }
        }
        fun file(name: String, label: String, cap: Int = 12) {
            val text = read(name)
            if (text == null) { sb.appendLine("[--] $label - файл отсутствует"); return }
            sb.appendLine("[i] $label")
            text.lines().filter { it.isNotBlank() }.take(cap).forEach { sb.appendLine("    $it") }
        }

        sb.appendLine("=== 1. ПОТЕРЯ СЕТИ / WI-FI ===")
        grep("device_ring/ring_kernel.log", "cmd queue crashed", "Зависание firmware Wi-Fi")
        grep("device_ring/ring_kernel.log", "NL80211_CMD_TRIGGER_SCAN failed", "Скан Wi-Fi не запускается")
        grep("device_ring/ring_kernel.log", "meson-gx-mmc", "Ошибки шины eMMC")
        grep("log.txt", "RSSI:", "Смена RSSI / roaming")
        grep("wifi_dumpsys.txt", "inet ", "IP-адреса Wi-Fi")
        grep("dhcp.txt", "DHCPDISCOVER", "Повторные DHCP-запросы")
        grep("ip_stats.txt", "wlan0", "Счётчики ошибок wlan0")
        grep("iw_link.txt", "signal:", "Уровень сигнала")

        sb.appendLine(); sb.appendLine("=== 2. ЗАВИСАНИЕ ПРИЛОЖЕНИЯ / ANR ===")
        grep("log.txt", "ANR in", "ANR")
        grep("log.txt", "FATAL EXCEPTION", "Крах приложения")
        grep("log.txt", "OutOfMemoryError", "Нехватка памяти приложения")
        grep("log.txt", "lowmemorykiller", "Убийство процессов по памяти")
        grep("log.txt", "system_server_watchdog", "Watchdog system_server")
        file("crash_list.txt", "Tombstones / ANR-трейсы")

        sb.appendLine(); sb.appendLine("=== 3. KERNEL PANIC / РЕБУТ ===")
        grep("dmesg.txt", "Kernel panic", "Kernel panic")
        grep("dmesg.txt", "Call trace:", "Call trace")
        file("boot_reason.txt", "Причина последней загрузки")
        val pstore = File(dir, "pstore")
        if (pstore.exists() && pstore.listFiles()?.isNotEmpty() == true) {
            sb.appendLine("[!] pstore-дампы прошлого сбоя:")
            pstore.listFiles()?.take(4)?.forEach { sb.appendLine("    ${it.name} (${it.length()} B)") }
        } else sb.appendLine("[ok] pstore пуст - прошлых сбоев не зафиксировано")

        sb.appendLine(); sb.appendLine("=== 4. НЕХВАТКА ПАМЯТИ И МЕСТА ===")
        grep("df.txt", "/data", "Заполненность [90%+ = критично]")
        grep("memory.txt", "MemAvailable", "Доступно RAM [близко к 0 = плохо]")
        file("emmc_health.txt", "Износ eMMC [0x0A+ = износ]")
        file("ufs_health.txt", "Износ UFS")
        grep("top.txt", "%wa", "I/O wait [10-20%+ = диск не тянет]")

        sb.appendLine(); sb.appendLine("=== 5. ПЕРЕГРЕВ ===")
        file("thermal_snapshot.txt", "Температуры зон [80000+ = горячо]")
        grep("log.txt", "thermal", "Троттлинг / перегрев в логе")

        sb.appendLine(); sb.appendLine("=== 6. ВИДЕО / ДЕКОДЕР ===")
        grep("log.txt", "MediaCodec", "Ошибки MediaCodec")
        grep("log.txt", "OMX", "Ошибки OMX-декодера")
        grep("log.txt", "underrun", "Underrun буфера")
        grep("dmesg.txt", "I/O error", "Ошибки ввода-вывода")
        grep("dmesg.txt", "mmc0", "Ошибки mmc0")

        return sb.toString()
    }
}