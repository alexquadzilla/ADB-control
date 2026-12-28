package com.alexquadzilla.ledcontrol.adb

import android.content.Context
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import android.os.Handler
import android.os.Looper
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlin.coroutines.resume

/**
 * Поиск актуального порта Wireless Debugging через mDNS (_adb-tls-connect._tcp).
 * Порт меняется после pairing/перезапуска adbd — читать его с экрана не нужно.
 * Все колбэки NsdManager приходят на main-потоке, состояние сессии не синхронизируется.
 */
class AdbDiscovery(context: Context) {

    data class Target(val name: String, val host: String, val port: Int)

    private val nsd = context.applicationContext.getSystemService(Context.NSD_SERVICE) as NsdManager
    private val mainHandler = Handler(Looper.getMainLooper())

    suspend fun discover(timeoutMs: Long = 6000): List<Target> = suspendCancellableCoroutine { cont ->
        val session = Session(cont)
        cont.invokeOnCancellation { session.cancel() }
        mainHandler.postDelayed({ session.finish() }, timeoutMs)
        session.start()
    }

    private inner class Session(
        private val cont: kotlinx.coroutines.CancellableContinuation<List<Target>>
    ) {
        private val targets = mutableListOf<Target>()
        private val queue = ArrayDeque<NsdServiceInfo>()
        private var resolving = false
        private var done = false

        private val resolveListener: NsdManager.ResolveListener = object : NsdManager.ResolveListener {
            override fun onServiceResolved(info: NsdServiceInfo) {
                val host = info.host?.hostAddress
                if (host != null && info.port > 0) {
                    targets.add(Target(info.serviceName, host, info.port))
                }
                resolving = false
                resolveNext()
            }

            override fun onResolveFailed(info: NsdServiceInfo, errorCode: Int) {
                resolving = false
                resolveNext()
            }
        }

        private val discoveryListener: NsdManager.DiscoveryListener = object : NsdManager.DiscoveryListener {
            override fun onDiscoveryStarted(serviceType: String) {}
            override fun onStartDiscoveryFailed(serviceType: String, errorCode: Int) { finish() }
            override fun onStopDiscoveryFailed(serviceType: String, errorCode: Int) {}
            override fun onDiscoveryStopped(serviceType: String) {}
            override fun onServiceFound(info: NsdServiceInfo) {
                if (info.serviceType.contains("_adb-tls-connect")) {
                    queue.add(info)
                    resolveNext()
                }
            }
            override fun onServiceLost(info: NsdServiceInfo) {}
        }

        fun start() {
            try {
                nsd.discoverServices("_adb-tls-connect._tcp.", NsdManager.PROTOCOL_DNS_SD, discoveryListener)
            } catch (_: Exception) {
                finish()
            }
        }

        // NsdManager допускает только один активный resolve — резолвим по очереди
        private fun resolveNext() {
            if (done || resolving) return
            val next = queue.removeFirstOrNull() ?: return
            resolving = true
            try {
                nsd.resolveService(next, resolveListener)
            } catch (_: Exception) {
                resolving = false
            }
        }

        fun finish() {
            if (done) return
            done = true
            try { nsd.stopServiceDiscovery(discoveryListener) } catch (_: Exception) {}
            if (cont.isActive) cont.resume(targets.toList())
        }

        fun cancel() {
            if (done) return
            done = true
            try { nsd.stopServiceDiscovery(discoveryListener) } catch (_: Exception) {}
        }
    }
}
