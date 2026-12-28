package com.alexquadzilla.ledcontrol.ui

import android.widget.Toast
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.CleaningServices
import androidx.compose.material.icons.filled.Description
import androidx.compose.material.icons.filled.Error
import androidx.compose.material.icons.filled.Lan
import androidx.compose.material.icons.filled.Lock
import androidx.compose.material.icons.filled.Pause
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.PowerSettingsNew
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.filled.RestartAlt
import androidx.compose.material.icons.filled.Save
import androidx.compose.material.icons.filled.Warning
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Switch
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Tab
import androidx.compose.material3.TabRow
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import com.alexquadzilla.ledcontrol.ConnStatus
import com.alexquadzilla.ledcontrol.MainViewModel

private val Green = Color(0xFF2E7D32)
private val Red = Color(0xFFC62828)
private val Orange = Color(0xFFEF6C00)

// ================= СТАТУС =================

@Composable
fun StatusScreen(vm: MainViewModel) {
    if (!vm.isConnected) {
        ConnectionCard(vm)
        return
    }
    val c = vm.check
    LaunchedEffect(vm.autoRefresh, vm.isConnected) {
        vm.refreshMonitor()
        while (true) {
            kotlinx.coroutines.delay(10000)
            if (vm.autoRefresh && vm.isConnected) {
                vm.refreshCheck()
                vm.refreshMonitor()
            }
        }
    }
    LazyColumn(
        Modifier.fillMaxSize().padding(12.dp),
        verticalArrangement = Arrangement.spacedBy(10.dp)
    ) {
        item {
            Card(colors = CardDefaults.cardColors(
                containerColor = if (c?.allOk == true) Green.copy(alpha = 0.12f)
                else MaterialTheme.colorScheme.surfaceVariant
            )) {
                Row(
                    Modifier.fillMaxWidth().padding(14.dp),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Icon(
                        if (c?.allOk == true) Icons.Filled.CheckCircle else Icons.Filled.Warning,
                        contentDescription = null,
                        tint = if (c?.allOk == true) Green else Orange
                    )
                    Spacer(Modifier.width(10.dp))
                    Column(Modifier.weight(1f)) {
                        Text(
                            if (c?.allOk == true) "Все системы работают" else "Есть проблемы — смотрите ниже",
                            style = MaterialTheme.typography.titleSmall
                        )
                        Text(
                            "init.svc.led_monitor: ${c?.service ?: "?"}",
                            style = MaterialTheme.typography.bodySmall
                        )
                    }
                    IconButton(onClick = { vm.refreshCheck() }, enabled = !vm.checkBusy) {
                        Icon(Icons.Filled.Refresh, contentDescription = "Обновить")
                    }
                }
            }
        }
        if (vm.checkBusy) item { LinearProgressIndicator(Modifier.fillMaxWidth()) }
        vm.checkError?.let { err ->
            item { InfoCard("Ошибка", err, Red) }
        }
        if (c != null) {
            item {
                SectionCard("Процессы") {
                    ProcRow("Watchdog", c.watchdog.state, c.watchdog.pid)
                    ProcRow("Cleaner", c.cleaner.state, c.cleaner.pid)
                }
            }
            item {
                SectionCard("Маркеры версий") {
                    c.markers.forEach { m ->
                        Row(
                            Modifier.fillMaxWidth().padding(vertical = 2.dp),
                            verticalAlignment = Alignment.CenterVertically
                        ) {
                            Icon(
                                if (m.ok) Icons.Filled.CheckCircle else Icons.Filled.Error,
                                contentDescription = null,
                                tint = if (m.ok) Green else Red,
                                modifier = Modifier.size(16.dp)
                            )
                            Spacer(Modifier.width(8.dp))
                            Text(m.label, Modifier.weight(1f), style = MaterialTheme.typography.bodySmall)
                            Text("[${m.value}]", style = MaterialTheme.typography.bodySmall)
                        }
                    }
                }
            }
            item {
                SectionCard("Флаги обслуживания") {
                    FlagRow("Сторож порта на паузе", c.flags.guardPause)
                    FlagRow("Watchdog на паузе (файл)", c.flags.debugFile)
                    FlagRow("Маркер первого запуска", c.flags.firstRun)
                    FlagRow("Watchdog на паузе (свойство)", c.flags.debugProp)
                }
            }
            item {
                SectionCard("Сетевой ADB") {
                    KeyValue("persist.adb.tcp.port", c.ports.persist.ifBlank { "0" })
                    KeyValue("service.adb.tcp.port", c.ports.service.ifBlank { "0" })
                    KeyValue("adb_wifi_enabled", c.ports.wifi)
                }
            }
            item {
                SectionCard("Система") {
                    KeyValue("SELinux", c.selinux)
                    KeyValue("/data", c.storage)
                    KeyValue("Счётчик ребутов", c.rebootCounter.ifBlank { "0 — сбоев не было" })
                }
            }
            item {
                SectionCard("Мониторинг (как led_dash)") {
                    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                        Text("Автообновление 10 с", Modifier.weight(1f), style = MaterialTheme.typography.bodySmall)
                        Switch(checked = vm.autoRefresh, onCheckedChange = { vm.autoRefresh = it })
                    }
                    KeyValue("Заполненность /data", (vm.monUse.ifBlank { "—" }) + "%")
                    KeyValue("Последняя очистка", vm.monLastClean.ifBlank { "нет данных" })
                    Text("События watchdog:", style = MaterialTheme.typography.bodySmall)
                    Text(vm.monEvents.ifBlank { "—" }, fontFamily = FontFamily.Monospace, style = MaterialTheme.typography.bodySmall)
                }
            }
        }
    }
}

@Composable
private fun ConnectionCard(vm: MainViewModel) {
    Column(
        Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp)
    ) {
        Card {
            Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Text("Подключение к экрану", style = MaterialTheme.typography.titleMedium)
                Text(
                    "Экран и телефон должны быть в одной сети. Классический порт (по умолчанию 5555) " +
                    "открывается через enable_network_adb.bat с USB или кнопкой «Открыть порт». " +
                    "Поддерживается и Wireless Debugging (TLS, случайный порт): ключ приложения должен быть " +
                    "доверенным — сопряжение по коду в Настройках.",
                    style = MaterialTheme.typography.bodySmall
                )
                OutlinedTextField(
                    value = vm.hostInput,
                    onValueChange = { vm.hostInput = it },
                    label = { Text("IP-адрес экрана") },
                    singleLine = true,
                    keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number),
                    modifier = Modifier.fillMaxWidth()
                )
                OutlinedTextField(
                    value = vm.portInput,
                    onValueChange = { vm.portInput = it },
                    label = { Text("Порт (любой, по умолчанию 5555)") },
                    singleLine = true,
                    keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number),
                    modifier = Modifier.fillMaxWidth()
                )
                OutlinedButton(
                    onClick = { vm.findTlsPort() },
                    enabled = vm.connStatus != ConnStatus.CONNECTING && !vm.tlsSearchBusy,
                    modifier = Modifier.fillMaxWidth()
                ) {
                    Text(if (vm.tlsSearchBusy) "Поиск порта..." else "Найти TLS-порт (Wireless Debugging)")
                }
                Button(
                    onClick = { vm.connect() },
                    enabled = vm.connStatus != ConnStatus.CONNECTING,
                    modifier = Modifier.fillMaxWidth()
                ) {
                    if (vm.connStatus == ConnStatus.CONNECTING) {
                        CircularProgressIndicator(Modifier.size(18.dp), strokeWidth = 2.dp)
                        Spacer(Modifier.width(8.dp))
                        Text("Подключение...")
                    } else {
                        Text("Подключиться")
                    }
                }
                if (vm.connStatus == ConnStatus.CONNECTING) {
                    OutlinedButton(
                        onClick = { vm.cancelConnect() },
                        modifier = Modifier.fillMaxWidth()
                    ) {
                        Text("Отменить подключение")
                    }
                }
                if (vm.connMessage.isNotBlank()) {
                    Text(
                        vm.connMessage,
                        style = MaterialTheme.typography.bodySmall,
                        color = if (vm.connStatus == ConnStatus.ERROR) Red else MaterialTheme.colorScheme.onSurfaceVariant
                    )
                }
                Text(
                    "При первом подключении на экране появится запрос «Разрешить отладку?» — " +
                    "нажмите «Разрешить» (можно «Всегда разрешать»).",
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant
                )
            }
        }
    }
}

@Composable
private fun SectionCard(title: String, content: @Composable () -> Unit) {
    Card {
        Column(Modifier.padding(14.dp)) {
            Text(title, style = MaterialTheme.typography.titleSmall)
            Spacer(Modifier.height(6.dp))
            content()
        }
    }
}

@Composable
private fun ProcRow(name: String, state: String, pid: String) {
    Row(Modifier.fillMaxWidth().padding(vertical = 2.dp), verticalAlignment = Alignment.CenterVertically) {
        Icon(
            if (state == "ALIVE") Icons.Filled.CheckCircle else Icons.Filled.Error,
            contentDescription = null,
            tint = if (state == "ALIVE") Green else Red,
            modifier = Modifier.size(16.dp)
        )
        Spacer(Modifier.width(8.dp))
        Text(name, Modifier.weight(1f), style = MaterialTheme.typography.bodyMedium)
        Text(
            when (state) {
                "ALIVE" -> "жив — PID $pid"
                "DEAD" -> "мёртв — PID $pid"
                "MISSING" -> "PID-файл отсутствует"
                else -> "неизвестно"
            },
            style = MaterialTheme.typography.bodySmall
        )
    }
}

@Composable
private fun FlagRow(name: String, on: Boolean) {
    Row(Modifier.fillMaxWidth().padding(vertical = 2.dp)) {
        Text(name, Modifier.weight(1f), style = MaterialTheme.typography.bodySmall)
        Text(
            if (on) "ДА" else "нет",
            style = MaterialTheme.typography.bodySmall,
            color = if (on) Orange else MaterialTheme.colorScheme.onSurfaceVariant
        )
    }
}

@Composable
private fun KeyValue(key: String, value: String) {
    Row(Modifier.fillMaxWidth().padding(vertical = 2.dp)) {
        Text(key, Modifier.weight(1f), style = MaterialTheme.typography.bodySmall)
        Text(value, style = MaterialTheme.typography.bodySmall, fontFamily = FontFamily.Monospace)
    }
}

@Composable
private fun InfoCard(title: String, text: String, color: Color) {
    Card(colors = CardDefaults.cardColors(containerColor = color.copy(alpha = 0.12f))) {
        Column(Modifier.padding(14.dp)) {
            Text(title, style = MaterialTheme.typography.titleSmall, color = color)
            Text(text, style = MaterialTheme.typography.bodySmall)
        }
    }
}

// ================= ДЕЙСТВИЯ =================

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ActionsScreen(vm: MainViewModel) {
    var confirm by remember { mutableStateOf<String?>(null) }
    var openPortValue by remember { mutableStateOf("5555") }

    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(12.dp)) {
        if (!vm.isConnected) {
            InfoCard("Нет подключения", "Подключитесь к экрану на вкладке «Статус».", Orange)
            return@Column
        }
        if (vm.actionBusy) {
            LinearProgressIndicator(Modifier.fillMaxWidth())
            Spacer(Modifier.height(8.dp))
        }
        Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
            ActionCard(
                Icons.Filled.RestartAlt, "Перезапустить led_monitor",
                "Сервис автозапуска перезапустится, watchdog и cleaner поднимутся через ~90 сек."
            ) { vm.actionRestartService() }
            ActionCard(
                if (vm.check?.flags?.debugProp == true) Icons.Filled.PlayArrow else Icons.Filled.Pause,
                if (vm.check?.flags?.debugProp == true) "Возобновить watchdog" else "Пауза watchdog",
                "persist.led.debug — на время обслуживания без сети. Не забудьте снять паузу!"
            ) { vm.actionWatchdogPause(vm.check?.flags?.debugProp != true) }
            ActionCard(
                Icons.Filled.CleaningServices, "Очистить кэши сейчас",
                "Аналог cache_cleaner: pm trim-caches + кэши приложений. Может занять до минуты."
            ) { vm.actionClean() }
            ActionCard(
                Icons.Filled.Lan, "Открыть ADB-порт",
                "Ставит паузу сторожа и открывает указанный порт. adbd перезапустится — сессия оборвётся."
            ) { confirm = "open" }
            ActionCard(
                Icons.Filled.Lock, "Закрыть порт 5555 (harden)",
                "Снимает флаги обслуживания, закрывает порт, перезапускает adbd. Сессия оборвётся."
            ) { confirm = "close" }
            ActionCard(
                Icons.Filled.Description, "Собрать и анализировать логи",
                "Снапшот логов + анализ по 6 сценариям (как led_diag). Папка именуется, отчёт можно скопировать."
            ) { vm.diagOpen = true }
            ActionCard(
                Icons.Filled.PowerSettingsNew, "Перезагрузить экран",
                "Полная перезагрузка устройства (~40-60 сек)."
            ) { confirm = "reboot" }
        }
    }

    when (confirm) {
        "reboot" -> ConfirmDialog(
            "Перезагрузить экран?",
            "Устройство уйдёт в перезагрузку на 40-60 секунд.",
            onConfirm = { vm.actionReboot() },
            onDismiss = { confirm = null }
        )
        "close" -> ConfirmDialog(
            "Закрыть порт 5555?",
            "Текущая сессия будет разорвана. Порт закроется, флаги обслуживания снимутся.",
            onConfirm = { vm.actionClosePort() },
            onDismiss = { confirm = null }
        )
        "open" -> AlertDialog(
            onDismissRequest = { confirm = null },
            title = { Text("Открыть ADB-порт") },
            text = {
                Column {
                    Text("adbd перезапустится — текущая сессия оборвётся. Переподключитесь к новому порту.",
                        style = MaterialTheme.typography.bodySmall)
                    Spacer(Modifier.height(8.dp))
                    OutlinedTextField(
                        value = openPortValue,
                        onValueChange = { openPortValue = it },
                        label = { Text("Порт") },
                        singleLine = true
                    )
                }
            },
            confirmButton = {
                TextButton(onClick = {
                    val p = openPortValue.trim().toIntOrNull()
                    if (p != null && p in 1..65535) vm.actionOpenPort(p)
                    confirm = null
                }) { Text("Открыть") }
            },
            dismissButton = { TextButton(onClick = { confirm = null }) { Text("Отмена") } }
        )
    }
}

@Composable
private fun ActionCard(icon: ImageVector, title: String, desc: String, onClick: () -> Unit) {
    Card {
        Row(Modifier.fillMaxWidth().padding(14.dp), verticalAlignment = Alignment.CenterVertically) {
            Icon(icon, contentDescription = null, tint = MaterialTheme.colorScheme.primary)
            Spacer(Modifier.width(12.dp))
            Column(Modifier.weight(1f)) {
                Text(title, style = MaterialTheme.typography.titleSmall)
                Text(desc, style = MaterialTheme.typography.bodySmall)
            }
            Spacer(Modifier.width(8.dp))
            OutlinedButton(onClick = onClick) { Text("Пуск") }
        }
    }
}

@Composable
private fun ConfirmDialog(title: String, text: String, onConfirm: () -> Unit, onDismiss: () -> Unit) {
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(title) },
        text = { Text(text) },
        confirmButton = { TextButton(onClick = { onConfirm(); onDismiss() }) { Text("Да") } },
        dismissButton = { TextButton(onClick = onDismiss) { Text("Отмена") } }
    )
}

// ================= ЛОГИ =================

@Composable
fun LogsScreen(vm: MainViewModel) {
    val context = LocalContext.current
    val tabs = listOf("watchdog" to "Watchdog", "cleaner" to "Cleaner", "guard" to "Сторож")
    val tabIndex = tabs.indexOfFirst { it.first == vm.logTab }.coerceAtLeast(0)

    LaunchedEffect(vm.isConnected, vm.logTab) {
        if (vm.isConnected) vm.loadLog(vm.logTab)
    }

    Column(Modifier.fillMaxSize()) {
        TabRow(selectedTabIndex = tabIndex) {
            tabs.forEachIndexed { i, (_, label) ->
                Tab(selected = tabIndex == i, onClick = { vm.loadLog(tabs[i].first) }, text = { Text(label) })
            }
        }
        Row(Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 4.dp), verticalAlignment = Alignment.CenterVertically) {
            Text("Последние 200 строк", Modifier.weight(1f), style = MaterialTheme.typography.bodySmall)
            IconButton(onClick = { vm.loadLog(vm.logTab) }, enabled = vm.isConnected && !vm.logBusy) {
                Icon(Icons.Filled.Refresh, contentDescription = "Обновить")
            }
            IconButton(onClick = {
                val path = vm.saveLog(context)
                Toast.makeText(context, path?.let { "Сохранено: $it" } ?: "Нечего сохранять", Toast.LENGTH_LONG).show()
            }, enabled = vm.logText.isNotBlank()) {
                Icon(Icons.Filled.Save, contentDescription = "Сохранить")
            }
        }
        if (vm.logBusy) LinearProgressIndicator(Modifier.fillMaxWidth())
        if (!vm.isConnected) {
            InfoCard("Нет подключения", "Подключитесь к экрану на вкладке «Статус».", Orange)
        } else {
            Box(
                Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(12.dp)
            ) {
                Text(
                    vm.logText.ifBlank { "[пусто]" },
                    fontFamily = FontFamily.Monospace,
                    style = MaterialTheme.typography.bodySmall
                )
            }
        }
    }
}

// ================= УСТАНОВКА =================

@Composable
fun InstallScreen(vm: MainViewModel) {
    val listState = rememberLazyListState()
    var showUninstallConfirm by remember { mutableStateOf(false) }
    LaunchedEffect(vm.installLog.size) {
        if (vm.installLog.isNotEmpty()) listState.animateScrollToItem(vm.installLog.size - 1)
    }
    if (showUninstallConfirm) {
        AlertDialog(
            onDismissRequest = { showUninstallConfirm = false },
            title = { Text("Удалить скрипты с устройства?") },
            text = {
                Text(
                    "Будут остановлены сервисы watchdog/cleaner, удалены 4 файла скриптов и папка " +
                    "/data/local/tmp/scripts (логи, PID-файлы, маркеры), сброшены флаги. " +
                    "Порт 5555 останется открытым, сессия разорвётся при перезапуске adbd — это нормально. " +
                    "Перезагрузка устройства не требуется."
                )
            },
            confirmButton = {
                TextButton(onClick = { showUninstallConfirm = false; vm.uninstall() }) {
                    Text("Удалить", color = Red)
                }
            },
            dismissButton = {
                TextButton(onClick = { showUninstallConfirm = false }) { Text("Отмена") }
            }
        )
    }

    Column(Modifier.fillMaxSize().padding(12.dp)) {
        Card {
            Column(Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                Text("Установка скриптов на новый экран", style = MaterialTheme.typography.titleMedium)
                Text(
                    "Полный аналог deploy.bat: root → /vendor (overlayfs при dm-verity) → " +
                    "4 файла с проверкой sha256 → маркер → перезагрузка → ожидание сервисов.",
                    style = MaterialTheme.typography.bodySmall
                )
                Text(
                    "Файлы: network_watchdog.sh, cache_cleaner.sh, led_startup.sh, led_monitor.rc. " +
                    "Устройство перезагрузится 1-2 раза, цикл ~3-5 минут. Старые файлы не удаляются.",
                    style = MaterialTheme.typography.bodySmall
                )
                Button(
                    onClick = { vm.install() },
                    enabled = vm.isConnected && !vm.installRunning && !vm.uninstallRunning,
                    modifier = Modifier.fillMaxWidth()
                ) {
                    Text(if (vm.installRunning) "Установка..." else "Установить скрипты")
                }
                OutlinedButton(
                    onClick = { showUninstallConfirm = true },
                    enabled = vm.isConnected && !vm.installRunning && !vm.uninstallRunning,
                    modifier = Modifier.fillMaxWidth()
                ) {
                    Text(if (vm.uninstallRunning) "Удаление..." else "Удалить скрипты с устройства", color = Red)
                }
                if (!vm.isConnected) {
                    Text("Сначала подключитесь на вкладке «Статус».", style = MaterialTheme.typography.bodySmall, color = Orange)
                }
            }
        }
        Spacer(Modifier.height(8.dp))
        when (vm.installDone) {
            true -> InfoCard("Готово", "Установка завершена, сервисы живы.", Green)
            false -> InfoCard("Проблема", "Установка не завершена — смотрите журнал ниже.", Red)
            null -> Unit
        }
        when (vm.uninstallDone) {
            true -> InfoCard("Удалено", "Скрипты удалены, порт 5555 открыт. Переподключитесь на вкладке Статус.", Green)
            false -> InfoCard("Проблема", "Удаление не завершено — смотрите журнал ниже.", Red)
            null -> Unit
        }
        Spacer(Modifier.height(8.dp))
        if (vm.installRunning || vm.uninstallRunning) LinearProgressIndicator(Modifier.fillMaxWidth())
        LazyColumn(state = listState, modifier = Modifier.fillMaxSize()) {
            items(vm.installLog) { line ->
                Text(
                    line,
                    fontFamily = FontFamily.Monospace,
                    style = MaterialTheme.typography.bodySmall,
                    color = when {
                        line.startsWith("ОШИБКА") -> Red
                        line.startsWith("ВНИМАНИЕ") -> Orange
                        line.startsWith("OK") || line.startsWith("УСТАНОВКА") || line.startsWith("УДАЛЕНИЕ") -> Green
                        else -> MaterialTheme.colorScheme.onSurface
                    },
                    modifier = Modifier.padding(vertical = 1.dp)
                )
            }
        }
    }
}