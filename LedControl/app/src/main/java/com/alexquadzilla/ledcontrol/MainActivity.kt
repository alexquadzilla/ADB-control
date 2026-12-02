package com.alexquadzilla.ledcontrol

import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Build
import androidx.compose.material.icons.filled.Description
import androidx.compose.material.icons.filled.InstallMobile
import androidx.compose.material.icons.filled.LinkOff
import androidx.compose.material.icons.filled.MonitorHeart
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material.icons.filled.Terminal
import androidx.compose.material.icons.filled.Circle
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.NavigationBar
import androidx.compose.material3.NavigationBarItem
import androidx.compose.material3.Scaffold
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.viewmodel.compose.viewModel
import com.alexquadzilla.ledcontrol.ui.ActionsScreen
import com.alexquadzilla.ledcontrol.ui.InstallScreen
import com.alexquadzilla.ledcontrol.ui.LedTheme
import com.alexquadzilla.ledcontrol.ui.LogsScreen
import com.alexquadzilla.ledcontrol.ui.StatusScreen

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setContent {
            LedTheme {
                val vm: MainViewModel = viewModel()
                MainApp(vm)
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun MainApp(vm: MainViewModel) {
    var tab by rememberSaveable { mutableIntStateOf(0) }
    val snackbarHostState = remember { SnackbarHostState() }

    // при уходе с Терминала закрываем сессию, иначе её читатель
    // перехватывает пакеты других shell-вызовов (Логи/Статус/Диагностика)
    androidx.compose.runtime.LaunchedEffect(tab) {
        vm.onTabChanged(tab)
    }

    LaunchedEffect(vm.actionResult) {
        vm.actionResult?.let { snackbarHostState.showSnackbar(it) }
    }

    Scaffold(
        snackbarHost = { SnackbarHost(snackbarHostState) },
        topBar = {
            TopAppBar(
                title = {
                    Column {
                        Text("LED Control", style = MaterialTheme.typography.titleMedium)
                        if (vm.isConnected) {
                            Text(
                                vm.connectedTarget,
                                style = MaterialTheme.typography.bodySmall,
                                color = MaterialTheme.colorScheme.onSurfaceVariant
                            )
                        }
                    }
                },
                actions = {
                    IconButton(onClick = { tab = 5 }) {
                        Icon(Icons.Filled.Settings, contentDescription = "Настройки")
                    }
                    Icon(
                        Icons.Filled.Circle,
                        contentDescription = null,
                        tint = if (vm.isConnected) Color(0xFF2E7D32) else Color(0xFFC62828),
                        modifier = Modifier.size(12.dp)
                    )
                    if (vm.isConnected) {
                        IconButton(onClick = { vm.disconnect() }) {
                            Icon(Icons.Filled.LinkOff, contentDescription = "Отключиться")
                        }
                    }
                }
            )
        },
        bottomBar = {
            NavigationBar {
                NavigationBarItem(
                    selected = tab == 0,
                    onClick = { tab = 0 },
                    icon = { Icon(Icons.Filled.MonitorHeart, contentDescription = null) },
                    label = { Text("Статус", maxLines = 1, softWrap = false, fontSize = 11.sp) }
                )
                NavigationBarItem(
                    selected = tab == 1,
                    onClick = { tab = 1 },
                    icon = { Icon(Icons.Filled.Build, contentDescription = null) },
                    label = { Text("Действия", maxLines = 1, softWrap = false, fontSize = 11.sp) }
                )
                NavigationBarItem(
                    selected = tab == 2,
                    onClick = { tab = 2 },
                    icon = { Icon(Icons.Filled.Description, contentDescription = null) },
                    label = { Text("Логи", maxLines = 1, softWrap = false, fontSize = 11.sp) }
                )
                NavigationBarItem(
                    selected = tab == 3,
                    onClick = { tab = 3 },
                    icon = { Icon(Icons.Filled.InstallMobile, contentDescription = null) },
                    label = { Text("Установка", maxLines = 1, softWrap = false, fontSize = 11.sp) }
                )
                NavigationBarItem(
                    selected = tab == 4,
                    onClick = { tab = 4 },
                    icon = { Icon(Icons.Filled.Terminal, contentDescription = null) },
                    label = { Text("Терминал", maxLines = 1, softWrap = false, fontSize = 11.sp) }
                )
            }
        }
    ) { padding ->
        Box(Modifier.padding(padding)) {
            if (vm.diagOpen) {
                com.alexquadzilla.ledcontrol.ui.DiagScreen(vm)
            } else when (tab) {
                0 -> StatusScreen(vm)
                1 -> ActionsScreen(vm)
                2 -> LogsScreen(vm)
                3 -> InstallScreen(vm)
                4 -> com.alexquadzilla.ledcontrol.ui.TerminalScreen(vm)
                5 -> com.alexquadzilla.ledcontrol.ui.SettingsScreen(vm)
            }
        }
    }
}