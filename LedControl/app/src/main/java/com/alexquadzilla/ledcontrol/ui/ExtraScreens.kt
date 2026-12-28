package com.alexquadzilla.ledcontrol.ui

import android.content.Intent
import android.widget.Toast
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.ArrowBack
import androidx.compose.material.icons.filled.ContentCopy
import androidx.compose.material.icons.filled.Send
import androidx.compose.material3.Button
import androidx.compose.material3.Card
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import com.alexquadzilla.ledcontrol.MainViewModel

@Composable
fun SettingsScreen(vm: MainViewModel) {
    val context = LocalContext.current
    val treePicker = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocumentTree()) { uri ->
        uri?.let {
            context.contentResolver.takePersistableUriPermission(it, Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION)
            vm.updateRootUri(it.toString())
        }
    }
    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(12.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Card {
            Column(Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text("Корневая папка логов", style = MaterialTheme.typography.titleMedium)
                Text(
                    "Папка для снапшотов диагностики (Android 12–16: доступ через SAF). " +
                    "Текущая: " + (vm.rootUri.ifBlank { "не выбрана (будет использована папка приложения)" }),
                    style = MaterialTheme.typography.bodySmall
                )
                OutlinedButton(onClick = { treePicker.launch(null) }, modifier = Modifier.fillMaxWidth()) {
                    Text("Выбрать папку")
                }
            }
        }
        Card {
            Column(Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text("Сопряжение по коду (Wireless Debugging / TLS)", style = MaterialTheme.typography.titleMedium)
                Text(
                    "На экране: Настройки разработчика → Беспроводная отладка → «Сопряжение с устройством по коду». " +
                    "Введите показанные порт и 6-значный код.",
                    style = MaterialTheme.typography.bodySmall
                )
                OutlinedTextField(vm.pairHost, { vm.pairHost = it }, label = { Text("IP экрана") }, singleLine = true, keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number), modifier = Modifier.fillMaxWidth())
                OutlinedTextField(vm.pairPort, { vm.pairPort = it }, label = { Text("Порт сопряжения") }, singleLine = true, keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number), modifier = Modifier.fillMaxWidth())
                OutlinedTextField(vm.pairCode, { vm.pairCode = it }, label = { Text("6-значный код") }, singleLine = true, keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number), modifier = Modifier.fillMaxWidth())
                Button(onClick = { vm.pair() }, enabled = !vm.pairBusy, modifier = Modifier.fillMaxWidth()) {
                    if (vm.pairBusy) CircularProgressIndicator(Modifier.height(18.dp).width(18.dp), strokeWidth = 2.dp)
                    Text(if (vm.pairBusy) "Сопряжение..." else "Сопрячь")
                }
                vm.pairResult?.let { Text(it, style = MaterialTheme.typography.bodySmall) }
            }
        }
        Card {
            Column(Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text("Обновить скрипты с GitHub", style = MaterialTheme.typography.titleMedium)
                Text("Сверяет .sh/.rc на устройстве с версией в main репозитория ADB-control и обновляет отличающиеся.", style = MaterialTheme.typography.bodySmall)
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    OutlinedButton(onClick = { vm.ghCheck() }, enabled = vm.isConnected && !vm.ghBusy) { Text("Проверить") }
                    Button(onClick = { vm.ghApply() }, enabled = vm.isConnected && !vm.ghBusy) { Text("Обновить") }
                }
                if (vm.ghBusy) LinearProgressIndicator(Modifier.fillMaxWidth())
                vm.ghReport?.let { Text(it, style = MaterialTheme.typography.bodySmall, fontFamily = FontFamily.Monospace) }
            }
        }
    }
}

@Composable
fun TerminalScreen(vm: MainViewModel) {
    val clipboard = LocalClipboardManager.current
    val context = LocalContext.current
    Column(Modifier.fillMaxSize().padding(12.dp)) {
        Row(
            Modifier.horizontalScroll(rememberScrollState()),
            horizontalArrangement = Arrangement.spacedBy(8.dp)
        ) {
            OutlinedButton(onClick = { vm.termOpen() }, enabled = vm.isConnected) { Text("Открыть сессию") }
            OutlinedButton(onClick = { vm.termClose() }) { Text("Закрыть") }
            OutlinedButton(
                onClick = {
                    clipboard.setText(AnnotatedString(vm.termOutput))
                    Toast.makeText(context, "Сессия скопирована в буфер обмена", Toast.LENGTH_SHORT).show()
                },
                enabled = vm.termOutput.isNotBlank()
            ) { Text("Копировать сессию") }
        }
        Spacer(Modifier.height(8.dp))
        Card(Modifier.weight(1f)) {
            Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(10.dp)) {
                SelectionContainer {
                    Text(vm.termOutput.ifBlank { "[сессия не открыта]"}, fontFamily = FontFamily.Monospace, style = MaterialTheme.typography.bodySmall)
                }
            }
        }
        Spacer(Modifier.height(8.dp))
        Row(verticalAlignment = androidx.compose.ui.Alignment.CenterVertically) {
            OutlinedTextField(
                vm.termInput, { vm.termInput = it },
                label = { Text("команда shell") }, singleLine = true,
                modifier = Modifier.weight(1f)
            )
            Spacer(Modifier.width(8.dp))
            IconButton(onClick = { vm.termSend() }, enabled = vm.isConnected) {
                Icon(Icons.Filled.Send, contentDescription = "Отправить")
            }
        }
        if (vm.termHistory.isNotEmpty()) {
            Spacer(Modifier.height(6.dp))
            Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                vm.termHistory.takeLast(8).forEach { h ->
                    OutlinedButton(onClick = { vm.termInput = h }) { Text(h, style = MaterialTheme.typography.bodySmall) }
                }
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun DiagScreen(vm: MainViewModel) {
    val context = LocalContext.current
    val clipboard = LocalClipboardManager.current
    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text("Диагностика") },
                navigationIcon = {
                    IconButton(onClick = { vm.diagOpen = false }) { Icon(Icons.Filled.ArrowBack, contentDescription = "Назад") }
                },
                actions = {
                    IconButton(onClick = { vm.diagReport?.let { clipboard.setText(AnnotatedString(it)) } }, enabled = vm.diagReport != null) {
                        Icon(Icons.Filled.ContentCopy, contentDescription = "Копировать отчёт")
                    }
                }
            )
        }
    ) { padding ->
        Column(Modifier.padding(padding).fillMaxSize().padding(12.dp)) {
            OutlinedTextField(vm.diagName, { vm.diagName = it }, label = { Text("Имя папки снапшота (пусто = timestamp)") }, singleLine = true, modifier = Modifier.fillMaxWidth())
            Spacer(Modifier.height(8.dp))
            Button(onClick = { vm.runDiag(context) }, enabled = vm.isConnected && !vm.diagBusy, modifier = Modifier.fillMaxWidth()) {
                Text(if (vm.diagBusy) "Сбор и анализ..." else "Собрать и анализировать логи")
            }
            if (vm.diagBusy) LinearProgressIndicator(Modifier.fillMaxWidth())
            vm.diagSavedTo?.let { Text("Сохранено: $it", style = MaterialTheme.typography.bodySmall) }
            Spacer(Modifier.height(8.dp))
            LazyColumn(Modifier.fillMaxSize()) {
                item {
                    Text(
                        vm.diagReport ?: "[отчёт появится после сбора]",
                        fontFamily = FontFamily.Monospace,
                        style = MaterialTheme.typography.bodySmall
                    )
                }
            }
        }
    }
}