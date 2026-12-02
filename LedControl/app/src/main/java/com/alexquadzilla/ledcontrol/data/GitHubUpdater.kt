package com.alexquadzilla.ledcontrol.data

import com.alexquadzilla.ledcontrol.adb.AdbClient
import java.net.HttpURLConnection
import java.net.URL
import java.security.MessageDigest

/** Обновление скриптов с GitHub main (raw), sha256-сравнение с устройством. */
class GitHubUpdater(private val client: AdbClient) {

    data class ScriptUpdate(val name: String, val remote: String, val mode: String, val bytes: ByteArray, val deviceSha: String, val needsUpdate: Boolean)

    companion object {
        private const val BASE = "https://raw.githubusercontent.com/alexquadzilla/ADB-control/main/"
        val FILES = listOf(
            Triple("network_watchdog.sh", "/data/local/tmp/scripts/network_watchdog.sh", "755"),
            Triple("cache_cleaner.sh", "/data/local/tmp/scripts/cache_cleaner.sh", "755"),
            Triple("led_startup.sh", "/vendor/etc/init/led_startup.sh", "755"),
            Triple("led_monitor.rc", "/vendor/etc/init/led_monitor.rc", "644")
        )
    }

    private fun sha(b: ByteArray): String =
        MessageDigest.getInstance("SHA-256").digest(b).joinToString("") { "%02x".format(it) }

    private fun fetch(name: String): ByteArray {
        // primary: raw.githubusercontent; fallback: api.github.com (другой хост,
        // часто доступен когда raw сбрасывается сетью/провайдером)
        try {
            return fetchUrl(BASE + name)
        } catch (e: Exception) {
            val api = "https://api.github.com/repos/alexquadzilla/ADB-control/contents/$name?ref=main"
            val conn = URL(api).openConnection() as HttpURLConnection
            conn.connectTimeout = 15000
            conn.readTimeout = 30000
            conn.setRequestProperty("Accept", "application/vnd.github+json")
            try {
                if (conn.responseCode != 200) error("GitHub API ${conn.responseCode} для $name")
                val json = org.json.JSONObject(conn.inputStream.use { it.readBytes().toString(Charsets.UTF_8) })
                val b64 = json.getString("content").replace("\n", "").replace("\r", "")
                return android.util.Base64.decode(b64, android.util.Base64.DEFAULT)
            } finally {
                conn.disconnect()
            }
        }
    }

    private fun fetchUrl(url: String): ByteArray {
        val conn = URL(url).openConnection() as HttpURLConnection
        conn.connectTimeout = 15000
        conn.readTimeout = 30000
        conn.instanceFollowRedirects = true
        try {
            if (conn.responseCode != 200) error("GitHub ${conn.responseCode} для $url")
            return conn.inputStream.use { it.readBytes() }
        } finally {
            conn.disconnect()
        }
    }

    /** Проверяет актуальность: возвращает список с needsUpdate */
    suspend fun check(): List<ScriptUpdate> = FILES.map { (name, remote, mode) ->
        val bytes = fetch(name)
        val devSha = client.sha256(remote)
        ScriptUpdate(name, remote, mode, bytes, devSha, devSha != sha(bytes))
    }

    /** Применяет обновления (push + chmod), возвращает отчёт */
    suspend fun apply(updates: List<ScriptUpdate>): String {
        val sb = StringBuilder()
        val pending = updates.filter { it.needsUpdate }
        if (pending.any { it.remote.startsWith("/vendor") }) {
            // /vendor после ребута read-only (overlay): переводим в rw перед записью
            client.shell("mount -o rw,remount /vendor")
        }
        for (u in pending) {
            client.pushFile(u.bytes, u.remote, u.mode)
            val after = client.sha256(u.remote)
            sb.appendLine(if (after == sha(u.bytes)) "[ok] ${u.name}: обновлён" else "[!] ${u.name}: sha не совпал после записи")
        }
        if (sb.isEmpty()) sb.appendLine("[ok] все скрипты актуальны")
        return sb.toString()
    }
}