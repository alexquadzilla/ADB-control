package com.alexquadzilla.ledcontrol

import android.app.Application
import android.content.Context
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import com.alexquadzilla.ledcontrol.adb.AdbClient
import com.alexquadzilla.ledcontrol.adb.AdbKey
import com.alexquadzilla.ledcontrol.data.CheckResult
import com.alexquadzilla.ledcontrol.data.DeviceRepository
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

enum class ConnStatus { DISCONNECTED, CONNECTING, CONNECTED, ERROR }

class MainViewModel(app: Application) : AndroidViewModel(app) {

    private var key = AdbKey.loadOrCreate(app.filesDir)
    private var client = AdbClient(key)
    private var repo = DeviceRepository(client)
    private val prefs = app.getSharedPreferences("ledcontrol", Context.MODE_PRIVATE)

    var hostInput by mutableStateOf(prefs.getString("host", "") ?: "")
    var portInput by mutableStateOf(prefs.getString("port", "5555") ?: "5555")
    var connStatus by mutableStateOf(ConnStatus.DISCONNECTED)
    var connMessage by mutableStateOf("")
    var connectedTarget by mutableStateOf("")

    var check by mutableStateOf<CheckResult?>(null)
    var checkBusy by mutableStateOf(false)
    var checkError by mutableStateOf<String?>(null)

    var logTab by mutableStateOf("watchdog")
    var logText by mutableStateOf("")
    var logBusy by mutableStateOf(false)

    var actionBusy by mutableStateOf(false)
    var actionResult by mutableStateOf<String?>(null)

    var installRunning by mutableStateOf(false)
    var installLog by mutableStateOf<List<String>>(emptyList())
    var installDone by mutableStateOf<Boolean?>(null)

    val isConnected get() = connStatus == ConnStatus.CONNECTED

    fun connect() {
        val host = hostInput.trim()
        val port = portInput.trim().toIntOrNull()
        if (host.isEmpty() || port == null || port !in 1..65535) {
            connStatus = ConnStatus.ERROR
            connMessage = "Укажите корректные IP и порт (1-65535)"
            return
        }
        viewModelScope.launch {
            connStatus = ConnStatus.CONNECTING
            connMessage = "Подключение к $host:$port..."
            try {
                withContext(Dispatchers.IO) { client.connect(host, port) }
                prefs.edit().putString("host", host).putString("port", port.toString()).apply()
                connectedTarget = "$host:$port"
                connMessage = "Получение root..."
                val root = withContext(Dispatchers.IO) { client.ensureRoot() }
                connStatus = ConnStatus.CONNECTED
                connMessage = if (root) "Подключено, root есть" else "Подключено, но root НЕ получен"
                refreshCheck()
            } catch (e: Exception) {
                connStatus = ConnStatus.ERROR
                connMessage = "Ошибка: ${e.message ?: e.javaClass.simpleName}. " +
                    "Если на экране запрос авторизации — нажмите «Разрешить» и повторите."
            }
        }
    }

    fun disconnect() {
        client.disconnect()
        connStatus = ConnStatus.DISCONNECTED
        connMessage = ""
        connectedTarget = ""
        check = null
        checkError = null
    }

    fun refreshCheck() {
        if (!isConnected) return
        viewModelScope.launch {
            checkBusy = true
            checkError = null
            try {
                check = withContext(Dispatchers.IO) { repo.check() }
            } catch (e: Exception) {
                checkError = e.message ?: "Ошибка чтения состояния"
                if (!client.isConnected) {
                    connStatus = ConnStatus.DISCONNECTED
                    connMessage = "Соединение потеряно"
                }
            } finally {
                checkBusy = false
            }
        }
    }

    fun loadLog(name: String) {
        logTab = name
        if (!isConnected) return
        viewModelScope.launch {
            logBusy = true
            try {
                logText = withContext(Dispatchers.IO) { repo.readLog(name) }
            } catch (e: Exception) {
                // Broken pipe / обрыв: пробуем один реконнект и повтор
                try {
                    withContext(Dispatchers.IO) { client.reconnect() }
                    logText = withContext(Dispatchers.IO) { repo.readLog(name) }
                } catch (e2: Exception) {
                    logText = "Ошибка: ${e2.message}. Соединение потеряно — переподключитесь на вкладке Статус."
                    connStatus = ConnStatus.DISCONNECTED
                    connMessage = "Соединение потеряно"
                }
            } finally {
                logBusy = false
            }
        }
    }

    fun saveLog(context: Context): String? {
        if (logText.isBlank()) return null
        return try {
            val dir = File(context.getExternalFilesDir(null), "logs")
            dir.mkdirs()
            val stamp = SimpleDateFormat("yyyyMMdd_HHmmss", Locale.US).format(Date())
            val f = File(dir, "${logTab}_$stamp.txt")
            f.writeText(logText)
            f.absolutePath
        } catch (e: Exception) {
            null
        }
    }

    fun runAction(name: String, block: suspend () -> String) {
        if (!isConnected || actionBusy) return
        viewModelScope.launch {
            actionBusy = true
            actionResult = null
            try {
                val result = withContext(Dispatchers.IO) { block() }
                actionResult = result
                refreshCheck()
            } catch (e: Exception) {
                actionResult = "Ошибка: ${e.message}"
                if (!client.isConnected) {
                    connStatus = ConnStatus.DISCONNECTED
                    connMessage = "Соединение потеряно (ожидаемо после перезапуска adbd/ребута)"
                }
            } finally {
                actionBusy = false
            }
        }
    }

    fun actionReboot() = runAction("Перезагрузка") {
        repo.reboot()
        "Команда reboot отправлена. Устройство перезагружается (~40-60 с)."
    }

    fun actionRestartService() = runAction("Перезапуск сервиса") {
        repo.restartService()
        "led_monitor перезапущен. Сервисы поднимутся через ~90 сек."
    }

    fun actionWatchdogPause(pause: Boolean) = runAction("Пауза watchdog") {
        repo.setWatchdogPause(pause)
        if (pause) "Watchdog на паузе (persist.led.debug=1). Не забудьте снять!"
        else "Watchdog возобновлён (persist.led.debug=0)"
    }

    fun actionClean() = runAction("Очистка кэша") {
        val df = repo.cleanCaches()
        "Очистка выполнена. $df"
    }

    fun actionOpenPort(port: Int) = runAction("Открыть порт") {
        repo.openPort(port)
        "Порт $port открыт, adbd перезапущен. Переподключитесь к $port (сторож на паузе)."
    }

    fun actionClosePort() = runAction("Закрыть порт") {
        repo.closePort()
        "Порт 5555 закрыт, флаги сняты, adbd перезапущен. Сессия разорвана — это нормально."
    }

    // === Настройки: корневая папка (SAF) ===
    var rootUri by mutableStateOf(prefs.getString("rootUri", "") ?: "")
    fun updateRootUri(uri: String) {
        rootUri = uri
        prefs.edit().putString("rootUri", uri).apply()
    }

    // === Сопряжение по коду (TLS pairing) ===
    var pairHost by mutableStateOf(prefs.getString("host", "") ?: "")
    var pairPort by mutableStateOf("")
    var pairCode by mutableStateOf("")
    var pairBusy by mutableStateOf(false)
    var pairResult by mutableStateOf<String?>(null)
    fun pair() {
        val port = pairPort.trim().toIntOrNull()
        if (pairHost.isBlank() || port == null || pairCode.isBlank()) {
            pairResult = "Укажите IP, порт сопряжения и 6-значный код с экрана"
            return
        }
        viewModelScope.launch {
            pairBusy = true; pairResult = null
            try {
                val ok = withContext(Dispatchers.IO) {
                    com.alexquadzilla.ledcontrol.adb.AdbPairing.pair(
                        pairHost.trim(), port, pairCode.trim(), key, key.userKeyString
                    )
                }
                pairResult = if (ok) "Сопряжение выполнено. Подключитесь к TLS-порту Wireless Debugging на вкладке Статус."
                else "Сопряжение не удалось"
            } catch (e: Exception) {
                pairResult = "Ошибка сопряжения: ${e.message}"
            } finally {
                pairBusy = false
            }
        }
    }

    // === Обновление скриптов с GitHub ===
    var ghBusy by mutableStateOf(false)
    var ghReport by mutableStateOf<String?>(null)
    private var ghUpdates: List<com.alexquadzilla.ledcontrol.data.GitHubUpdater.ScriptUpdate> = emptyList()
    fun ghCheck() {
        if (!isConnected || ghBusy) return
        viewModelScope.launch {
            ghBusy = true; ghReport = null
            try {
                ghUpdates = withContext(Dispatchers.IO) {
                    com.alexquadzilla.ledcontrol.data.GitHubUpdater(client).check()
                }
                ghReport = ghUpdates.joinToString("\n") {
                    (if (it.needsUpdate) "[!] " else "[ok] ") + it.name +
                        (if (it.needsUpdate) " — есть новая версия" else " — актуален")
                }
            } catch (e: Exception) {
                ghReport = "Ошибка GitHub: ${e.message}"
            } finally {
                ghBusy = false
            }
        }
    }
    fun ghApply() {
        if (!isConnected || ghBusy) return
        viewModelScope.launch {
            ghBusy = true
            try {
                ghReport = withContext(Dispatchers.IO) {
                    com.alexquadzilla.ledcontrol.data.GitHubUpdater(client).apply(ghUpdates)
                }
            } catch (e: Exception) {
                ghReport = "Ошибка применения: ${e.message}"
            } finally {
                ghBusy = false
            }
        }
    }

    // === Диагностика: сбор + анализ ===
    var diagOpen by mutableStateOf(false)
    var diagName by mutableStateOf("")
    var diagBusy by mutableStateOf(false)
    var diagReport by mutableStateOf<String?>(null)
    var diagSavedTo by mutableStateOf<String?>(null)
    fun runDiag(context: Context) {
        if (!isConnected || diagBusy) return
        viewModelScope.launch {
            diagBusy = true; diagReport = null; diagSavedTo = null
            try {
                val name = diagName.trim().ifBlank {
                    SimpleDateFormat("yyyyMMdd_HHmmss", Locale.US).format(Date())
                }
                val cache = File(context.cacheDir, "diag_$name")
                val diag = com.alexquadzilla.ledcontrol.data.Diag(client)
                withContext(Dispatchers.IO) { diag.collect(cache) }
                val report = withContext(Dispatchers.IO) { diag.analyze(cache) }
                // сохраняем в выбранную корневую папку (SAF) или в app-external
                val saved = withContext(Dispatchers.IO) { saveDiagToSaf(context, cache, name) }
                diagSavedTo = saved
                diagReport = report
            } catch (e: Exception) {
                diagReport = "Ошибка диагностики: ${e.message}"
            } finally {
                diagBusy = false
            }
        }
    }
    private fun saveDiagToSaf(context: Context, cache: File, name: String): String {
        return try {
            if (rootUri.isNotBlank()) {
                val tree = androidx.documentfile.provider.DocumentFile.fromTreeUri(context, android.net.Uri.parse(rootUri))
                val sub = tree?.createDirectory(name)
                if (sub != null) {
                    cache.walkTopDown().filter { it.isFile }.forEach { f ->
                        val rel = f.relativeTo(cache).path.replace('\\', '/')
                        val parts = rel.split("/")
                        var dir: androidx.documentfile.provider.DocumentFile = sub
                        for (p in parts.dropLast(1)) dir = dir.createDirectory(p) ?: dir
                        val out = dir.createFile("text/plain", parts.last())
                        out?.uri?.let { u ->
                            context.contentResolver.openOutputStream(u)?.use { os -> f.inputStream().use { it.copyTo(os) } }
                        }
                    }
                    return sub.uri.toString()
                }
            }
            val ext = File(context.getExternalFilesDir(null), "diag/$name")
            cache.copyRecursively(ext, overwrite = true)
            ext.absolutePath
        } catch (e: Exception) {
            "не сохранено: ${e.message}"
        }
    }

    // === Терминал (интерактивная сессия) ===
    var termOutput by mutableStateOf("")
    var termInput by mutableStateOf("")
    var termHistory by mutableStateOf(listOf<String>())
    private var session: AdbClient.ShellSession? = null
    private val termLock = Any()
    // читатель сессии пишет из IO-потока; синхронизируем и ограничиваем буфер,
    // иначе длинная сессия раздувает память и теряет чанки при конкурентной записи
    private fun termAppend(s: String) {
        synchronized(termLock) {
            val combined = termOutput + s
            termOutput = if (combined.length > 120_000) combined.takeLast(100_000) else combined
        }
    }
    fun termOpen() {
        if (!isConnected) return
        viewModelScope.launch {
            try {
                synchronized(termLock) { termOutput = "" }
                val s = client.newSession { chunk -> termAppend(chunk) }
                session = s
                withContext(Dispatchers.IO) { s.open() }
            } catch (e: Exception) {
                termAppend("\n[не удалось открыть сессию: ${e.message}]\n")
            }
        }
    }
    fun termSend() {
        val cmd = termInput
        if (cmd.isBlank()) return
        termInput = ""
        termHistory = (termHistory + cmd).takeLast(50)
        viewModelScope.launch {
            try {
                withContext(Dispatchers.IO) { session?.send(cmd + "\n") }
            } catch (e: Exception) {
                termAppend("\n[ошибка отправки: ${e.message}]\n")
            }
        }
    }
    fun termClose() {
        session?.close()
        session = null
    }

    private var prevTab = 0
    fun onTabChanged(newTab: Int) {
        if (prevTab == 4 && newTab != 4) termClose()
        prevTab = newTab
    }

    // === Мониторинг Статуса (как led_dash, без дублей) ===
    var autoRefresh by mutableStateOf(false)
    var monLastClean by mutableStateOf("")
    var monEvents by mutableStateOf("")
    var monUse by mutableStateOf("")
    fun refreshMonitor() {
        if (!isConnected) return
        viewModelScope.launch {
            try {
                val lc = withContext(Dispatchers.IO) { client.shell("cat /data/local/tmp/scripts/last_clean_timestamp.txt 2>/dev/null").trim() }
                monLastClean = lc
                val ev = withContext(Dispatchers.IO) { client.shell("tail -3 /data/local/tmp/scripts/watchdog.log 2>/dev/null") }
                monEvents = ev
                val use = withContext(Dispatchers.IO) { client.shell("df /data | tail -1 | awk '{print $5}' | tr -d '%'").trim() }
                monUse = use
            } catch (_: Exception) {
            }
        }
    }

    fun install() {
        if (!isConnected || installRunning) return
        viewModelScope.launch {
            installRunning = true
            installDone = null
            installLog = emptyList()
            val ok = try {
                withContext(Dispatchers.IO) {
                    repo.install(getApplication<Application>().assets) { line ->
                        installLog = installLog + line
                    }
                }
            } catch (e: Exception) {
                installLog = installLog + "ОШИБКА: ${e.message}"
                false
            }
            installDone = ok
            installRunning = false
            if (ok) refreshCheck()
        }
    }
}