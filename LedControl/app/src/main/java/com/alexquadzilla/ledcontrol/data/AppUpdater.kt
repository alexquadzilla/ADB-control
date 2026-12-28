package com.alexquadzilla.ledcontrol.data

import org.json.JSONObject
import java.io.File
import java.net.HttpURLConnection
import java.net.URL

/** Проверка релизов приложения на GitHub Releases и загрузка APK-ассета. */
object AppUpdater {

    data class Release(
        val tag: String,
        val version: String,
        val notes: String,
        val apkUrl: String,
        val apkApiUrl: String,
        val apkName: String
    )

    private const val API = "https://api.github.com/repos/alexquadzilla/ADB-control/releases/latest"

    /** Последний релиз с APK-ассетом; null при ошибке сети/отсутствии релизов. */
    fun latest(): Release? {
        val conn = URL(API).openConnection() as HttpURLConnection
        conn.connectTimeout = 10000
        conn.readTimeout = 20000
        conn.setRequestProperty("Accept", "application/vnd.github+json")
        try {
            if (conn.responseCode != 200) return null
            val json = JSONObject(conn.inputStream.use { it.readBytes().toString(Charsets.UTF_8) })
            val tag = json.optString("tag_name")
            if (tag.isBlank()) return null
            val assets = json.optJSONArray("assets") ?: return null
            for (i in 0 until assets.length()) {
                val a = assets.getJSONObject(i)
                val name = a.optString("name")
                if (name.endsWith(".apk")) {
                    return Release(
                        tag = tag,
                        version = tag.removePrefix("v"),
                        notes = json.optString("body").take(2000),
                        apkUrl = a.optString("browser_download_url"),
                        apkApiUrl = a.optString("url"),
                        apkName = name
                    )
                }
            }
            return null
        } finally {
            conn.disconnect()
        }
    }

    /** Сравнение версий вида 1.2.3: true, если remote новее current. */
    fun isNewer(remote: String, current: String): Boolean {
        val r = remote.split(".").map { it.toIntOrNull() ?: 0 }
        val c = current.split(".").map { it.toIntOrNull() ?: 0 }
        for (i in 0 until maxOf(r.size, c.size)) {
            val a = r.getOrElse(i) { 0 }
            val b = c.getOrElse(i) { 0 }
            if (a != b) return a > b
        }
        return false
    }

    /** Скачивает APK в dest с прогрессом 0-100; fallback через API при сбросе github.com. */
    fun download(rel: Release, dest: File, progress: (Int) -> Unit) {
        try {
            downloadUrl(rel.apkUrl, dest, progress)
        } catch (e: Exception) {
            downloadUrl(rel.apkApiUrl, dest, progress, accept = "application/octet-stream")
        }
    }

    private fun downloadUrl(url: String, dest: File, progress: (Int) -> Unit, accept: String? = null) {
        val conn = URL(url).openConnection() as HttpURLConnection
        conn.connectTimeout = 15000
        conn.readTimeout = 60000
        conn.instanceFollowRedirects = true
        if (accept != null) conn.setRequestProperty("Accept", accept)
        try {
            if (conn.responseCode != 200) error("GitHub ${conn.responseCode}")
            val total = conn.contentLengthLong
            conn.inputStream.use { input ->
                dest.outputStream().use { out ->
                    val buf = ByteArray(64 * 1024)
                    var done = 0L
                    while (true) {
                        val n = input.read(buf)
                        if (n < 0) break
                        out.write(buf, 0, n)
                        done += n
                        if (total > 0) progress(((done * 100) / total).toInt().coerceIn(0, 100))
                    }
                }
            }
            if (total > 0 && dest.length() != total) error("неполная загрузка: ${dest.length()} из $total байт")
        } finally {
            conn.disconnect()
        }
    }
}
