package com.alexquadzilla.ledcontrol.data

import android.content.res.AssetManager
import com.alexquadzilla.ledcontrol.adb.AdbClient
import com.alexquadzilla.ledcontrol.adb.AdbDiscovery
import kotlinx.coroutines.delay
import java.security.MessageDigest

data class ProcState(val state: String, val pid: String = "") {
    val alive get() = state == "ALIVE"
}

data class Marker(val key: String, val label: String, val value: Int, val ok: Boolean)

data class Flags(
    val guardPause: Boolean = false,
    val debugFile: Boolean = false,
    val firstRun: Boolean = false,
    val debugProp: Boolean = false
)

data class Ports(val persist: String = "", val service: String = "", val wifi: String = "")

data class CheckResult(
    val service: String = "",
    val selinux: String = "",
    val watchdog: ProcState = ProcState("UNKNOWN"),
    val cleaner: ProcState = ProcState("UNKNOWN"),
    val markers: List<Marker> = emptyList(),
    val flags: Flags = Flags(),
    val ports: Ports = Ports(),
    val storage: String = "",
    val rebootCounter: String = ""
) {
    val allOk get() = service == "running" && watchdog.alive && cleaner.alive && markers.all { it.ok }
}

/**
 * Вся логика работы с экраном: аналог check.bat, действий и install.bat,
 * исполняемых через ADB shell.
 */
class DeviceRepository(private val client: AdbClient, private val discovery: AdbDiscovery? = null) {

    companion object {
        private const val SDIR = "/data/local/tmp/scripts"
        private const val VDIR = "/vendor/etc/init"

        val SCRIPT_FILES = listOf(
            ScriptFile("network_watchdog.sh", "$SDIR/network_watchdog.sh", "755"),
            ScriptFile("cache_cleaner.sh", "$SDIR/cache_cleaner.sh", "755"),
            ScriptFile("led_startup.sh", "$VDIR/led_startup.sh", "755"),
            ScriptFile("led_monitor.rc", "$VDIR/led_monitor.rc", "644")
        )

        private val MARKER_DEFS = listOf(
            Triple("WD_PIDFILE", 1, "watchdog: PID-контроль"),
            Triple("WD_SYNC", 1, "watchdog: sync перед reboot"),
            Triple("WD_ROTATE", 3, "watchdog: ротация лога в цикле"),
            Triple("WD_ETH", 1, "watchdog: поддержка Ethernet"),
            Triple("WD_DEBUG", 1, "watchdog: флаг обслуживания"),
            Triple("CL_SHC", 3, "cleaner: рабочий find -exec sh -c"),
            Triple("CL_ROTATE", 3, "cleaner: ротация в цикле"),
            Triple("ST_GUARD", 1, "startup: сторож порта 5555"),
            Triple("ST_WIFI", 0, "startup: не трогает Wireless Debugging"),
            Triple("RC_ONESHOT", 0, "rc: без oneshot")
        )
    }

    data class ScriptFile(val asset: String, val remote: String, val mode: String)

    // ================= CHECK =================

    suspend fun check(): CheckResult {
        val info = client.shell(
            "echo SVC:$(getprop init.svc.led_monitor); " +
            "echo SEL:$(getenforce); " +
            "echo P1:$(getprop persist.adb.tcp.port); " +
            "echo P2:$(getprop service.adb.tcp.port); " +
            "echo P3:$(settings get global adb_wifi_enabled); " +
            "echo DF:$(df -h /data | tail -1); " +
            "echo RC:$(cat $SDIR/reboot_counter.txt 2>/dev/null)"
        )
        val infoMap = parseKv(info)

        val procs = client.shell(
            "W=$(cat $SDIR/watchdog.pid 2>/dev/null); W=\${W:-0}; " +
            "if [ \$W -eq 0 ] 2>/dev/null; then echo WD:MISSING; elif kill -0 \$W 2>/dev/null; then echo WD:ALIVE:\$W; else echo WD:DEAD:\$W; fi; " +
            "C=$(cat $SDIR/cache_cleaner.pid 2>/dev/null); C=\${C:-0}; " +
            "if [ \$C -eq 0 ] 2>/dev/null; then echo CL:MISSING; elif kill -0 \$C 2>/dev/null; then echo CL:ALIVE:\$C; else echo CL:DEAD:\$C; fi; " +
            "if [ -f $SDIR/.adb_guard_pause ]; then echo GUARD:ON; else echo GUARD:OFF; fi; " +
            "if [ -f $SDIR/.debug_pause ]; then echo DBGFILE:ON; else echo DBGFILE:OFF; fi; " +
            "if [ -f $SDIR/.first_run_after_install ]; then echo FIRSTRUN:ON; else echo FIRSTRUN:OFF; fi; " +
            "echo DBGPROP:$(getprop persist.led.debug)"
        )
        val procMap = parseKv(procs)

        val markerCmd = buildString {
            append("echo WD_PIDFILE:$(grep -c PIDFILE $SDIR/network_watchdog.sh 2>/dev/null); ")
            append("echo WD_SYNC:$(grep -c sync $SDIR/network_watchdog.sh 2>/dev/null); ")
            append("echo WD_ROTATE:$(grep -c rotate_log $SDIR/network_watchdog.sh 2>/dev/null); ")
            append("echo WD_ETH:$(grep -c eth0 $SDIR/network_watchdog.sh 2>/dev/null); ")
            append("echo WD_DEBUG:$(grep -c debug_pause $SDIR/network_watchdog.sh 2>/dev/null); ")
            append("echo CL_SHC:$(grep -c 'sh -c' $SDIR/cache_cleaner.sh 2>/dev/null); ")
            append("echo CL_ROTATE:$(grep -c rotate_log $SDIR/cache_cleaner.sh 2>/dev/null); ")
            append("echo ST_GUARD:$(grep -c GUARD_PAUSE $VDIR/led_startup.sh 2>/dev/null); ")
            append("echo ST_WIFI:$(grep -c adb_wifi_enabled $VDIR/led_startup.sh 2>/dev/null); ")
            append("echo RC_ONESHOT:$(grep -c oneshot $VDIR/led_monitor.rc 2>/dev/null)")
        }
        val markerMap = parseKv(client.shell(markerCmd))
        val markers = MARKER_DEFS.map { (key, min, label) ->
            val v = markerMap[key]?.toIntOrNull() ?: 0
            val ok = if (key == "ST_WIFI" || key == "RC_ONESHOT") v == 0 else v >= min
            Marker(key, label, v, ok)
        }

        return CheckResult(
            service = infoMap["SVC"] ?: "",
            selinux = infoMap["SEL"] ?: "",
            watchdog = parseProc(procMap["WD"]),
            cleaner = parseProc(procMap["CL"]),
            markers = markers,
            flags = Flags(
                guardPause = procMap["GUARD"] == "ON",
                debugFile = procMap["DBGFILE"] == "ON",
                firstRun = procMap["FIRSTRUN"] == "ON",
                debugProp = procMap["DBGPROP"] == "1"
            ),
            ports = Ports(infoMap["P1"] ?: "", infoMap["P2"] ?: "", infoMap["P3"] ?: ""),
            storage = infoMap["DF"] ?: "",
            rebootCounter = infoMap["RC"] ?: ""
        )
    }

    private fun parseKv(output: String): Map<String, String> =
        output.lines().mapNotNull { line ->
            val idx = line.indexOf(':')
            if (idx > 0) line.substring(0, idx).trim() to line.substring(idx + 1).trim() else null
        }.toMap()

    private fun parseProc(v: String?): ProcState {
        if (v == null) return ProcState("UNKNOWN")
        val parts = v.split(":")
        return ProcState(parts[0], parts.getOrElse(1) { "" })
    }

    // ================= ЛОГИ =================

    suspend fun readLog(name: String, lines: Int = 200): String {
        val file = when (name) {
            "watchdog" -> "$SDIR/watchdog.log"
            "cleaner" -> "$SDIR/cache_cleaner.log"
            "guard" -> "$SDIR/adb_guard.log"
            else -> return "Неизвестный лог"
        }
        val out = client.shell("tail -n $lines '$file' 2>/dev/null")
        return out.ifBlank { "[пусто] лог отсутствует или пуст" }
    }

    // ================= ДЕЙСТВИЯ =================

    suspend fun reboot() {
        try { client.shell("reboot", 5000) } catch (_: Exception) {}
    }

    suspend fun restartService() {
        client.shell("setprop ctl.restart led_monitor")
    }

    suspend fun setWatchdogPause(pause: Boolean) {
        client.shell("setprop persist.led.debug ${if (pause) 1 else 0}")
    }

    suspend fun cleanCaches(): String {
        val cmd = "pm trim-caches 100G; " +
            "find /data/data -maxdepth 2 -type d -name cache -exec sh -c 'rm -rf \"\$1\"/*' _ {} \\; ; " +
            "find /data/data -maxdepth 2 -type d -name code_cache -exec sh -c 'rm -rf \"\$1\"/*' _ {} \\; ; " +
            "find /sdcard/Android/data -maxdepth 2 -type d -name cache -exec sh -c 'rm -rf \"\$1\"/*' _ {} \\; ; " +
            "rm -rf /data/data/com.android.providers.downloads/cache/*; " +
            "rm -rf /sdcard/etv/* /sdcard/crashlog/*; " +
            "rm -rf /data/local/tmp/*.log /data/local/tmp/*.tmp; " +
            "df -h /data | tail -1"
        return client.shell(cmd, 180000)
    }

    suspend fun openPort(port: Int) {
        client.shell(
            "touch $SDIR/.adb_guard_pause; " +
            "setprop persist.adb.tcp.port $port; " +
            "setprop service.adb.tcp.port $port; " +
            "setprop ctl.restart adbd"
        )
    }

    suspend fun closePort() {
        client.shell(
            "rm -f $SDIR/.adb_guard_pause $SDIR/.first_run_after_install $SDIR/.debug_pause; " +
            "setprop persist.led.debug 0; " +
            "setprop persist.adb.tcp.port 0; " +
            "setprop service.adb.tcp.port 0; " +
            "setprop persist.service.adb.tcp.port 0; " +
            "setprop ctl.restart adbd"
        )
    }

    // ================= УСТАНОВКА =================

    suspend fun install(assets: AssetManager, progress: (String) -> Unit): Boolean {
        progress("Получение root...")
        if (!client.ensureRoot { progress(it) }) {
            progress("ОШИБКА: root не получен")
            return false
        }

        progress("Монтирование /vendor в режим записи...")
        if (!ensureVendorWritable(progress)) return false
        progress("OK: /vendor доступен для записи (проверено тестовой записью)")

        progress("Загрузка скриптов...")
        client.shell("mkdir -p $SDIR")
        for (f in SCRIPT_FILES) {
            val bytes = assets.open("scripts/${f.asset}").use { it.readBytes() }
            client.pushFile(bytes, f.remote, f.mode)
            val localHash = sha256(bytes)
            val remoteHash = client.sha256(f.remote)
            if (remoteHash != localHash) {
                progress("ОШИБКА: sha256 не совпал для ${f.asset}")
                return false
            }
            progress("  ${f.asset}: загружен, sha256 OK, права ${f.mode}")
        }
        client.shell("touch $SDIR/.first_run_after_install")
        progress("Маркер первого запуска создан")

        progress("Перезагрузка для регистрации init-сервиса...")
        reboot()
        if (!waitReconnect(progress, 180)) return false
        progress("Ожидание загрузки системы (boot_completed)...")
        if (!waitBoot(progress, 180)) return false
        // после ребута adbd возвращается как shell: PID-файлы и логи читаются только root
        if (!client.ensureRoot { progress(it) }) {
            progress("ОШИБКА: root после перезагрузки не получен")
            return false
        }

        progress("Ожидание запуска сервисов (led_startup: sleep 90)...")
        val wd = waitPid("watchdog.pid", "Watchdog", 150, progress)
        val cl = waitPid("cache_cleaner.pid", "Cleaner", 60, progress)
        if (!wd || !cl) {
            progress("ВНИМАНИЕ: не все сервисы поднялись. Проверьте вкладку Статус.")
            return false
        }
        progress("УСТАНОВКА ЗАВЕРШЕНА: сервисы живы, экран работает автономно")
        return true
    }

    // ================= УДАЛЕНИЕ =================

    suspend fun uninstall(progress: (String) -> Unit): Boolean {
        progress("УДАЛЕНИЕ: получение root...")
        if (!client.ensureRoot { progress(it) }) {
            progress("ОШИБКА: root не получен")
            return false
        }

        progress("Остановка сервисов и сброс флагов...")
        client.shell(
            "setprop ctl.stop led_monitor; " +
            "W=$(cat $SDIR/watchdog.pid 2>/dev/null); [ -n \"\$W\" ] && kill \$W 2>/dev/null; " +
            "C=$(cat $SDIR/cache_cleaner.pid 2>/dev/null); [ -n \"\$C\" ] && kill \$C 2>/dev/null; " +
            "setprop persist.led.debug 0; echo STOPPED"
        )
        progress("OK: сервисы остановлены")

        progress("Монтирование /vendor в режим записи...")
        if (!ensureVendorWritable(progress)) return false

        progress("Удаление файлов...")
        for (f in SCRIPT_FILES) {
            val (out, _) = client.shellRc("rm -f ${f.remote}; [ -f ${f.remote} ] && echo FAIL || echo REMOVED")
            if (out.contains("FAIL")) {
                progress("ОШИБКА: не удалось удалить ${f.remote}")
                return false
            }
            progress("  ${f.asset}: удалён")
        }
        client.shell("rm -rf $SDIR")
        progress("  папка scripts удалена (логи, PID-файлы, маркеры)")

        progress("Открытие порта 5555 и перезапуск adbd...")
        try {
            client.shell(
                "setprop persist.adb.tcp.port 5555; " +
                "setprop service.adb.tcp.port 5555; " +
                "setprop ctl.restart adbd", 5000
            )
        } catch (_: Exception) {
            // сессия рвётся при перезапуске adbd — ожидаемо
        }
        progress("УДАЛЕНИЕ ЗАВЕРШЕНО: скрипты удалены, порт 5555 открыт. Переподключитесь на вкладке Статус.")
        return true
    }

    private suspend fun ensureVendorWritable(progress: (String) -> Unit): Boolean {
        client.shell("mount -o rw,remount /vendor")
        if (vendorWriteTest()) return true
        progress("Прямой remount не дал записи (dm-verity). Пробую remount (overlayfs)...")
        val (out, _) = client.shellRc("/system/bin/remount", 60000)
        progress(out.trim().ifBlank { "[нет вывода remount]" })
        if (out.contains("reboot", ignoreCase = true)) {
            progress("Перезагрузка для применения overlayfs...")
            reboot()
            if (!waitReconnect(progress, 180)) return false
            if (!waitBoot(progress, 180)) return false
            if (!client.ensureRoot { progress(it) }) {
                progress("ОШИБКА: root после перезагрузки не получен")
                return false
            }
            client.shell("mount -o rw,remount /vendor")
        }
        if (!vendorWriteTest()) {
            progress("ОШИБКА: /vendor недоступен для записи. Операция прервана.")
            return false
        }
        return true
    }

    private suspend fun vendorWriteTest(): Boolean {
        val (out, rc) = client.shellRc("touch $VDIR/.wtest && rm $VDIR/.wtest && echo WRITE_OK")
        return rc == 0 && out.contains("WRITE_OK")
    }

    private suspend fun waitReconnect(progress: (String) -> Unit, maxSec: Int): Boolean {
        client.disconnect()
        var waited = 0
        while (waited < maxSec) {
            delay(5000)
            waited += 5
            try {
                client.connect(client.host, client.port)
                progress("Устройство снова на связи (${waited}с)")
                return true
            } catch (_: Exception) {
            }
            // TLS-порт Wireless Debugging меняется после ребута/перезапуска adbd —
            // ищем актуальный через mDNS, иначе реконнект идёт на мёртвый порт
            if (discovery != null && client.port != 5555) {
                try {
                    val t = discovery.discover(3000).firstOrNull { it.host == client.host }
                    if (t != null && t.port != client.port) {
                        client.connect(t.host, t.port)
                        progress("Устройство снова на связи, новый TLS-порт ${t.port} (${waited}с)")
                        return true
                    }
                } catch (_: Exception) {
                }
                // Wireless Debugging может не переживать ребут на ТВ; классический
                // 5555 открыт первые ~150 с после загрузки (пока сторож не закрыл)
                try {
                    client.connect(client.host, 5555)
                    progress("Устройство снова на связи через классический порт 5555 (${waited}с)")
                    return true
                } catch (_: Exception) {
                }
            }
        }
        progress("ОШИБКА: устройство не появилось за $maxSec сек")
        return false
    }

    private suspend fun waitBoot(progress: (String) -> Unit, maxSec: Int): Boolean {
        var waited = 0
        while (waited < maxSec) {
            try {
                val b = client.shell("getprop sys.boot_completed", 8000).trim()
                if (b == "1") {
                    progress("OK: система загружена")
                    return true
                }
            } catch (_: Exception) {
            }
            delay(5000)
            waited += 5
        }
        progress("ОШИБКА: boot_completed не получен за $maxSec сек")
        return false
    }

    private suspend fun waitPid(file: String, label: String, maxSec: Int, progress: (String) -> Unit): Boolean {
        var waited = 0
        while (waited < maxSec) {
            try {
                val out = client.shell(
                    "P=$(cat $SDIR/$file 2>/dev/null); P=\${P:-0}; " +
                    "if [ \$P -eq 0 ] 2>/dev/null; then echo MISSING; elif kill -0 \$P 2>/dev/null; then echo ALIVE:\$P; else echo DEAD; fi",
                    8000
                ).trim()
                if (out.startsWith("ALIVE")) {
                    progress("OK: $label жив - ${out.removePrefix("ALIVE:")}")
                    return true
                }
            } catch (_: Exception) {
            }
            delay(5000)
            waited += 5
        }
        progress("ВНИМАНИЕ: $label не поднялся за $maxSec сек")
        return false
    }

    private fun sha256(bytes: ByteArray): String =
        MessageDigest.getInstance("SHA-256").digest(bytes)
            .joinToString("") { "%02x".format(it) }
}