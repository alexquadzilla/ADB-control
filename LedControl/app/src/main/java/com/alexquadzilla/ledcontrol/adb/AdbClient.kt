package com.alexquadzilla.ledcontrol.adb

import android.util.Log
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.channels.ClosedReceiveChannelException
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withTimeoutOrNull
import java.io.ByteArrayOutputStream
import java.io.InputStream
import java.io.OutputStream
import java.net.InetSocketAddress
import java.net.Socket
import java.nio.ByteBuffer
import java.nio.ByteOrder

/**
 * Минимальный ADB-клиент по TCP/TLS: handshake CNXN/AUTH/STLS, shell-сервис.
 *
 * Над сокетом работает ЕДИНСТВЕННЫЙ читатель (readerJob), который демультиплексирует
 * входящие пакеты по локальному id стрима в каналы. Это исключает гонку, когда
 * интерактивная сессия и shell-команды читают из сокета одновременно. Все записи
 * атомарны и сериализованы на writeLock. Протокол — как в AOSP system/core/adb.
 */
class AdbClient(private val key: AdbKey) {

    companion object {
        private const val CNXN = 0x4e584e43
        private const val AUTH = 0x48545541
        private const val STLS = 0x534c5453
        private const val OPEN = 0x4e45504f
        private const val OKAY = 0x59414b4f
        private const val CLSE = 0x45534c43
        private const val WRTE = 0x45545257
        private const val A_VERSION = 0x01000001
        private const val A_STLS_VERSION = 0x01000000
        private const val MAX_PAYLOAD = 256 * 1024
        private const val TAG = "LedControlAdb"
    }

    private class Packet(val cmd: Int, val arg0: Int, val arg1: Int, val data: ByteArray)

    private var socket: Socket? = null
    private var ins: InputStream? = null
    private var outs: OutputStream? = null
    private val mutex = Mutex()
    private val writeLock = Any()
    private var streamId = 0

    // демультиплексирование: local id -> канал пакетов стрима
    private val handlerLock = Any()
    private val handlers = HashMap<Int, Channel<Packet>>()
    private var readerJob: Job? = null
    private var readerEpoch = 0
    private val ioScope = CoroutineScope(SupervisorJob() + Dispatchers.IO)

    var host: String = ""
        private set
    var port: Int = 5555
        private set

    /** Поиск актуального TLS-порта (mDNS), когда adbd сменил порт после перезапуска. */
    var portResolver: (suspend () -> Pair<String, Int>?)? = null

    val isConnected: Boolean
        get() = socket?.let { it.isConnected && !it.isClosed } == true

    suspend fun connect(host: String, port: Int) = mutex.withLock {
        closeInternal()
        val s = Socket()
        // socket присваивается ДО блокирующего connect: disconnect() должен
        // прерывать попытку подключения (отмена), а не ждать таймаута
        socket = s
        s.connect(InetSocketAddress(host, port), 6000)
        s.tcpNoDelay = true
        s.soTimeout = 15000
        socket = s
        ins = s.getInputStream()
        outs = s.getOutputStream()

        writePacket(CNXN, A_VERSION, MAX_PAYLOAD, "host::\u0000".toByteArray())
        var pkt = readPacket()
        if (pkt.cmd == STLS) {
            // Wireless Debugging: TLS 1.3; доверие ключа обеспечивается pairing (AdbPairing)
            writePacket(STLS, A_STLS_VERSION, 0, ByteArray(0))
            val ssl = AdbTls.wrap(s, key.keyPair)
            Log.d(TAG, "connect: TLS handshake done")
            socket = ssl
            ins = ssl.inputStream
            outs = ssl.outputStream
            pkt = readPacketSkipStls()
            if (pkt.cmd != CNXN && pkt.cmd != OKAY) {
                closeInternal()
                error("TLS: неожиданный ответ adbd после handshake (0x${pkt.cmd.toString(16)}).")
            }
            // AOSP-клиент после TLS НЕ шлёт повторный CNXN: adbd уже online и сам
            // прислал CNXN. Лишний CNXN вызывает handle_offline в adbd и обрыв.
            Log.d(TAG, "connect: TLS online")
        } else if (pkt.cmd == AUTH && pkt.arg0 == 1) {
            val sig = key.signToken(pkt.data)
            writePacket(AUTH, 2, sig.size, sig)
            pkt = readPacket()
            if (pkt.cmd == AUTH && pkt.arg0 == 1) {
                // подпись не принята — отправляем публичный ключ,
                // на экране появится запрос авторизации (ждать до 120 с)
                writePacket(AUTH, 3, key.androidPublicKey.size, key.androidPublicKey)
                s.soTimeout = 120000
                while (true) {
                    pkt = readPacket()
                    if (pkt.cmd == CNXN || pkt.cmd == OKAY) break
                    if (pkt.cmd == AUTH && pkt.arg0 == 1) {
                        val sig2 = key.signToken(pkt.data)
                        writePacket(AUTH, 2, sig2.size, sig2)
                    }
                }
                s.soTimeout = 15000
            } else if (pkt.cmd != CNXN && pkt.cmd != OKAY) {
                closeInternal()
                error("Неожиданный ответ adbd после подписи: 0x${pkt.cmd.toString(16)}")
            }
        } else if (pkt.cmd != CNXN && pkt.cmd != OKAY) {
            closeInternal()
            error("Неожиданный ответ adbd: 0x${pkt.cmd.toString(16)}")
        }
        this.host = host
        this.port = port
        startReader()
    }

    /** Единый читатель: диспетчеризует пакеты по каналам стримов. */
    private fun startReader() {
        val myIns = ins ?: return
        val mySock = socket ?: return
        val myEpoch = ++readerEpoch
        readerJob = ioScope.launch {
            try {
                while (isActive) {
                    val p = try {
                        readPacket(myIns)
                    } catch (e: java.net.SocketTimeoutException) {
                        continue // простой — не обрыв
                    }
                    if (p.cmd == STLS) continue
                    // входящие OKAY/WRTE/CLSE несут arg1 = локальный id клиента
                    val ch = synchronized(handlerLock) { handlers[p.arg1] }
                    if (ch != null) {
                        ch.trySend(p)
                    } else if (p.cmd == WRTE || p.cmd == OKAY) {
                        // осиротевший стрим — закрываем на стороне adbd
                        try { writePacket(CLSE, p.arg1, p.arg0, ByteArray(0)) } catch (_: Exception) {}
                    }
                }
            } catch (_: Exception) {
                // соединение закрыто/оборвано
            } finally {
                if (myEpoch == readerEpoch) {
                    synchronized(handlerLock) {
                        handlers.values.forEach { it.close() }
                        handlers.clear()
                    }
                    try { mySock.close() } catch (_: Exception) {}
                }
            }
        }
    }

    /** Выполнить shell-команду, вернуть объединённый stdout/stderr.
     *  При таймауте стрим закрывается (CLSE), чтобы adbd не слал в него дальше. */
    suspend fun shell(command: String, timeoutMs: Long = 30000): String = mutex.withLock {
        if (socket == null) error("Нет подключения")
        val local = ++streamId
        val ch = Channel<Packet>(Channel.UNLIMITED)
        synchronized(handlerLock) { handlers[local] = ch }
        try {
            writePacket(OPEN, local, 0, "shell:$command\u0000".toByteArray())
            val buf = ByteArrayOutputStream()
            var remote = 0
            var closed = false
            val deadline = System.currentTimeMillis() + timeoutMs
            while (System.currentTimeMillis() < deadline) {
                val p = recv(ch, deadline - System.currentTimeMillis()) ?: break
                when (p.cmd) {
                    OKAY -> remote = p.arg0
                    WRTE -> {
                        remote = p.arg0
                        buf.write(p.data)
                        writePacket(OKAY, local, remote, ByteArray(0))
                    }
                    CLSE -> {
                        writePacket(CLSE, local, p.arg0, ByteArray(0))
                        closed = true
                        break
                    }
                    else -> Unit
                }
            }
            if (!closed) closeStream(local, remote)
            buf.toString(Charsets.UTF_8.name())
        } finally {
            synchronized(handlerLock) { handlers.remove(local) }
            ch.close()
        }
    }

    /** Приём пакета из канала с дедлайном; null при таймауте или закрытии канала. */
    private suspend fun recv(ch: Channel<Packet>, timeoutMs: Long): Packet? {
        if (timeoutMs <= 0) return null
        return try {
            withTimeoutOrNull(timeoutMs) { ch.receive() }
        } catch (e: ClosedReceiveChannelException) {
            null
        }
    }

    private fun closeStream(local: Int, remote: Int) {
        try { writePacket(CLSE, local, remote, ByteArray(0)) } catch (_: Exception) {}
    }

    /** Команда с маркером кода возврата: Pair(output, exitCode) */
    suspend fun shellRc(command: String, timeoutMs: Long = 30000): Pair<String, Int> {
        val out = shell("$command; echo __RC=$?", timeoutMs)
        val idx = out.lastIndexOf("__RC=")
        return if (idx >= 0) {
            val rc = out.substring(idx + 5).trim().toIntOrNull() ?: -1
            out.substring(0, idx).trimEnd() to rc
        } else {
            out to -1
        }
    }

    suspend fun ensureRoot(log: (String) -> Unit = {}): Boolean {
        val id = shell("id")
        if (id.contains("uid=0")) return true
        log("adbd не root, запрашиваю повышение...")
        // Сразу после ребута adbd может быть ещё не готов повыситьcя по TCP,
        // поэтому шлём root: повторно на каждой попытке, а не один раз.
        repeat(15) { i ->
            try {
                mutex.withLock {
                    val local = ++streamId
                    writePacket(OPEN, local, 0, "root:\u0000".toByteArray())
                }
            } catch (_: Exception) {
            }
            delay(3000)
            try {
                connect(host, port)
                if (shell("id").contains("uid=0")) {
                    log("root получен")
                    return true
                }
            } catch (_: Exception) {
                // root: перезапускает adbd, TLS-порт мог смениться — ищем новый
                try {
                    val t = portResolver?.invoke()
                    if (t != null) {
                        connect(t.first, t.second)
                        if (shell("id").contains("uid=0")) {
                            log("root получен (новый порт ${t.second})")
                            return true
                        }
                    }
                } catch (_: Exception) {
                }
            }
            delay(1500)
        }
        return false
    }

    /** Загрузка файла через base64 (toybox base64 -d), для файлов до ~100 КБ */
    suspend fun pushFile(bytes: ByteArray, remotePath: String, mode: String) {
        val b64 = android.util.Base64.encodeToString(bytes, android.util.Base64.NO_WRAP)
        val (_, rc) = shellRc("echo '$b64' | base64 -d > '$remotePath'", 60000)
        if (rc != 0) error("Не удалось записать $remotePath (rc=$rc)")
        shell("chmod $mode '$remotePath'")
    }

    suspend fun sha256(remotePath: String): String {
        val out = shell("sha256sum '$remotePath' 2>/dev/null")
        return out.trim().split(Regex("\\s+")).firstOrNull()?.lowercase() ?: ""
    }

    suspend fun reconnect() {
        connect(host, port)
    }

    /** Интерактивная shell-сессия: cd/export сохраняются между командами.
     *  Пакеты доставляет единый читатель через канал, отдельного читателя сокета нет. */
    inner class ShellSession(private val onOutput: (String) -> Unit) {
        private var local = 0
        private var remote = 0
        private var ch: Channel<Packet>? = null
        private var job: Job? = null

        suspend fun open() = mutex.withLock {
            if (socket == null) error("Нет подключения")
            local = ++streamId
            val c = Channel<Packet>(Channel.UNLIMITED)
            ch = c
            synchronized(handlerLock) { handlers[local] = c }
            writePacket(OPEN, local, 0, "shell:\u0000".toByteArray())
            val first = recv(c, 8000)
            if (first != null && (first.cmd == OKAY || first.cmd == WRTE)) remote = first.arg0
            job = ioScope.launch {
                if (first != null && first.cmd == WRTE) {
                    onOutput(String(first.data, Charsets.UTF_8))
                    writePacket(OKAY, local, remote, ByteArray(0))
                }
                try {
                    for (p in c) {
                        when (p.cmd) {
                            WRTE -> {
                                onOutput(String(p.data, Charsets.UTF_8))
                                writePacket(OKAY, local, remote, ByteArray(0))
                            }
                            CLSE -> {
                                onOutput("\n[сессия завершена]\n")
                                break
                            }
                            else -> Unit
                        }
                    }
                } catch (_: Exception) {
                }
            }
        }

        suspend fun send(text: String) {
            writePacket(WRTE, local, remote, text.toByteArray(Charsets.UTF_8))
        }

        fun close() {
            val c = ch
            val j = job
            ch = null
            job = null
            ioScope.launch {
                try { writePacket(CLSE, local, remote, ByteArray(0)) } catch (_: Exception) {}
                synchronized(handlerLock) { handlers.remove(local) }
                c?.close()
                j?.cancelAndJoin()
            }
        }
    }

    fun newSession(onOutput: (String) -> Unit): ShellSession = ShellSession(onOutput)

    fun disconnect() {
        closeInternal()
    }

    private fun closeInternal() {
        // epoch-защита: старый читатель (на захваченных потоках) не тронет новое соединение
        readerEpoch++
        val job = readerJob
        readerJob = null
        job?.cancel()
        try { socket?.close() } catch (_: Exception) {}
        socket = null
        ins = null
        outs = null
        synchronized(handlerLock) {
            handlers.values.forEach { it.close() }
            handlers.clear()
        }
    }

    private fun writePacket(cmd: Int, arg0: Int, arg1: Int, data: ByteArray) {
        val o = outs ?: error("Нет соединения")
        var checksum = 0L
        for (b in data) checksum += (b.toInt() and 0xFF)
        val header = ByteBuffer.allocate(24).order(ByteOrder.LITTLE_ENDIAN)
        header.putInt(cmd)
        header.putInt(arg0)
        header.putInt(arg1)
        header.putInt(data.size)
        header.putInt((checksum and 0xFFFFFFFFL).toInt())
        header.putInt(cmd xor -0x1)
        // единый буфер + одна запись под writeLock: пакет не разрывается
        val frame = ByteArray(24 + data.size)
        System.arraycopy(header.array(), 0, frame, 0, 24)
        if (data.isNotEmpty()) System.arraycopy(data, 0, frame, 24, data.size)
        synchronized(writeLock) {
            o.write(frame)
            o.flush()
        }
    }

    /** Чтение пакета с пропуском повторных STLS (adbd шлёт их на CNXN поверх TLS) */
    private fun readPacketSkipStls(): Packet {
        var p = readPacket()
        var guard = 0
        while (p.cmd == STLS && guard < 4) {
            p = readPacket()
            guard++
        }
        return p
    }

    private fun readPacket(): Packet = readPacket(ins ?: error("Нет соединения"))

    private fun readPacket(i: InputStream): Packet {
        val header = ByteArray(24)
        readFully(i, header)
        val hb = ByteBuffer.wrap(header).order(ByteOrder.LITTLE_ENDIAN)
        val cmd = hb.int
        val arg0 = hb.int
        val arg1 = hb.int
        val len = hb.int
        hb.int // checksum — не проверяем (adbd шлёт корректно)
        val magic = hb.int
        if (magic != cmd xor -0x1) error("Нарушен magic пакета ADB")
        if (len < 0 || len > 4 * 1024 * 1024) error("Некорректная длина пакета: $len")
        val data = ByteArray(len)
        if (len > 0) readFully(i, data)
        return Packet(cmd, arg0, arg1, data)
    }

    private fun readFully(i: InputStream, buf: ByteArray) {
        var off = 0
        while (off < buf.size) {
            val n = i.read(buf, off, buf.size - off)
            if (n < 0) error("Соединение закрыто adbd")
            off += n
        }
    }
}