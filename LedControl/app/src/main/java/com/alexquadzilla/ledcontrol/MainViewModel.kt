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

    private var client = AdbClient(AdbKey.loadOrCreate(app.filesDir))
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
                logText = "Ошибка: ${e.message}"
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