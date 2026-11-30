package com.alexquadzilla.ledcontrol.ui

import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color

private val Teal = Color(0xFF00695C)
private val TealLight = Color(0xFF4DB6AC)

@Composable
fun LedTheme(content: @Composable () -> Unit) {
    val dark = isSystemInDarkTheme()
    val colors = if (dark) {
        darkColorScheme(
            primary = TealLight,
            secondary = Color(0xFF80CBC4),
            tertiary = Color(0xFFFFCC80)
        )
    } else {
        lightColorScheme(
            primary = Teal,
            secondary = Color(0xFF00897B),
            tertiary = Color(0xFFEF6C00)
        )
    }
    MaterialTheme(colorScheme = colors, content = content)
}