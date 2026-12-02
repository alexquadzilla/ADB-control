package com.alexquadzilla.ledcontrol.adb

import org.bouncycastle.asn1.x500.X500Name
import org.bouncycastle.cert.jcajce.JcaX509CertificateConverter
import org.bouncycastle.cert.jcajce.JcaX509v3CertificateBuilder
import org.bouncycastle.crypto.generators.HKDFBytesGenerator
import org.bouncycastle.crypto.params.HKDFParameters
import org.bouncycastle.crypto.digests.SHA256Digest
import org.bouncycastle.operator.jcajce.JcaContentSignerBuilder
import java.math.BigInteger
import java.net.Socket
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.security.KeyPair
import java.security.MessageDigest
import java.security.Principal
import java.security.PrivateKey
import java.security.SecureRandom
import java.security.cert.X509Certificate
import java.util.Date
import javax.crypto.Cipher
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec
import javax.net.ssl.SSLContext
import javax.net.ssl.SSLSocket
import javax.net.ssl.X509KeyManager
import javax.net.ssl.X509TrustManager

/**
 * Криптография ADB Wireless Debugging: SPAKE2-Ed25519 (как BoringSSL spake25519.cc),
 * AES-128-GCM канал pairing (HKDF ключ, nonce-счётчик), TLS 1.3 транспорт.
 * Протокол сверен с AOSP packages/modules/adb (pairing_connection/pairing_auth/tls).
 */
object Ed25519 {
    val P: BigInteger = BigInteger.TWO.pow(255) - BigInteger.valueOf(19)
    val L: BigInteger = BigInteger.TWO.pow(252) + BigInteger("27742317777372353535851937790883648493")
    private val D: BigInteger = BigInteger.valueOf(-121665) * BigInteger.valueOf(121666).modInverse(P) % P
    private val I: BigInteger = BigInteger.TWO.modPow((P - BigInteger.ONE) / BigInteger.valueOf(4), P)

    // Точка в расширенных координатах (X:Y:Z:T), T = X*Y/Z
    class Pt(val x: BigInteger, val y: BigInteger, val z: BigInteger, val t: BigInteger)

    val G: Pt = decodePoint(
        hex("5866666666666666666666666666666666666666666666666666666666666666")
    )
    val M: Pt = decodePoint(hex("5ada7e4bf6ddd9adb6626d32131c6b5c51a1e347a3478f53cfcf441b88eed12e"))
    val N: Pt = decodePoint(hex("10e3df0ae37d8e7a99b5fe74b44672103dbddcbd06af680d71329a11693bc778"))

    fun hex(s: String): ByteArray =
        ByteArray(s.length / 2) { i ->
            ((Character.digit(s[2 * i], 16) shl 4) + Character.digit(s[2 * i + 1], 16)).toByte()
        }

    fun decodePoint(enc: ByteArray): Pt {
        val b = enc.copyOf()
        val sign = (b[31].toInt() and 0x80) != 0
        b[31] = (b[31].toInt() and 0x7f).toByte()
        val y = leToBig(b)
        val y2 = y * y % P
        val u = (y2 - BigInteger.ONE) % P
        val v = (D * y2 + BigInteger.ONE) % P
        var x = u * v.modInverse(P) % P
        x = x.modPow((P + BigInteger.valueOf(3)) / BigInteger.valueOf(8), P)
        if ((x * x - u * v.modInverse(P)) % P != BigInteger.ZERO) x = x * I % P
        if (x.testBit(0) != sign) x = P - x
        return Pt(x, y, BigInteger.ONE, x * y % P)
    }

    fun encodePoint(p: Pt): ByteArray {
        val zi = p.z.modInverse(P)
        val x = p.x * zi % P
        val y = p.y * zi % P
        val out = bigToLe(y)
        out[31] = (out[31].toInt() or (if (x.testBit(0)) 0x80 else 0)).toByte()
        return out
    }

    private fun leToBig(b: ByteArray): BigInteger {
        val r = b.reversedArray()
        return BigInteger(1, r)
    }

    private fun bigToLe(v: BigInteger): ByteArray {
        val be = v.toByteArray()
        val out = ByteArray(32)
        for (i in be.indices) {
            val pos = be.size - 1 - i
            if (pos in out.indices) out[pos] = be[i]
        }
        return out
    }

    fun add(a: Pt, b: Pt): Pt {
        val A = (a.y - a.x) * (b.y - b.x) % P
        val B = (a.y + a.x) * (b.y + b.x) % P
        val C = BigInteger.TWO * a.t * b.t % P * D % P
        val DD = BigInteger.TWO * a.z * b.z % P
        val E = B - A; val F = DD - C; val Gg = DD + C; val H = B + A
        return Pt(E * F % P, Gg * H % P, F * Gg % P, E * H % P)
    }

    fun sub(a: Pt, b: Pt): Pt = add(a, Pt(P - b.x, b.y, b.z, P - b.t))

    fun mul(k: BigInteger, p: Pt): Pt {
        var acc = Pt(BigInteger.ZERO, BigInteger.ONE, BigInteger.ONE, BigInteger.ZERO)
        var cur = p
        var e = k.mod(L)
        while (e > BigInteger.ZERO) {
            if (e.testBit(0)) acc = add(acc, cur)
            cur = add(cur, cur)
            e = e.shiftRight(1)
        }
        return acc
    }

    fun mulBase(k: BigInteger): Pt = mul(k, G)
}

/** SPAKE2 клиентская сторона (role alice), как BoringSSL SPAKE25519 */
class Spake2Client(password: ByteArray) {
    private val rnd = SecureRandom()
    private val x: BigInteger = BigInteger(256, rnd).mod(Ed25519.L)
    private val pwHash: ByteArray = MessageDigest.getInstance("SHA-512").digest(password)
    private val pwScalar: BigInteger = BigInteger(1, pwHash.reversedArray()).mod(Ed25519.L)
    // AOSP передаёт имена с завершающим NUL (sizeof(kClientName)), включая его в транскрипт
    private val myName = "adb pair client".toByteArray() + ByteArray(1)
    private val theirName = "adb pair server".toByteArray() + ByteArray(1)
    val myMsg: ByteArray = Ed25519.encodePoint(
        Ed25519.add(Ed25519.mulBase(x), Ed25519.mul(pwScalar, Ed25519.M))
    )

    fun processMsg(theirMsg: ByteArray): ByteArray {
        val q = Ed25519.decodePoint(theirMsg)
        val z = Ed25519.mul(x, Ed25519.sub(q, Ed25519.mul(pwScalar, Ed25519.N)))
        val zEnc = Ed25519.encodePoint(z)
        val sha = MessageDigest.getInstance("SHA-512")
        fun upd(b: ByteArray) {
            sha.update(ByteBuffer.allocate(8).order(ByteOrder.LITTLE_ENDIAN).putLong(b.size.toLong()).array())
            sha.update(b)
        }
        upd(myName); upd(theirName); upd(myMsg); upd(theirMsg); upd(zEnc); upd(pwHash)
        return sha.digest()
    }
}

/** AES-128-GCM канал pairing: HKDF ключ, nonce = LE64 счётчик, без AAD */
class PairingCipher(keyMaterial: ByteArray) {
    private val key: ByteArray = run {
        val hkdf = HKDFBytesGenerator(SHA256Digest())
        hkdf.init(HKDFParameters(keyMaterial, null, "adb pairing_auth aes-128-gcm key".toByteArray()))
        val out = ByteArray(16)
        hkdf.generateBytes(out, 0, 16)
        out
    }
    private var encSeq = 0L
    private var decSeq = 0L

    private fun nonce(seq: Long): ByteArray =
        ByteBuffer.allocate(12).order(ByteOrder.LITTLE_ENDIAN).putLong(seq).array()

    fun encrypt(data: ByteArray): ByteArray {
        val c = Cipher.getInstance("AES/GCM/NoPadding")
        c.init(Cipher.ENCRYPT_MODE, SecretKeySpec(key, "AES"), GCMParameterSpec(128, nonce(encSeq)))
        val out = c.doFinal(data)
        encSeq++
        return out
    }

    fun decrypt(data: ByteArray): ByteArray {
        val c = Cipher.getInstance("AES/GCM/NoPadding")
        c.init(Cipher.DECRYPT_MODE, SecretKeySpec(key, "AES"), GCMParameterSpec(128, nonce(decSeq)))
        val out = c.doFinal(data)
        decSeq++
        return out
    }
}

object AdbTls {
    fun selfSignedCert(kp: KeyPair): X509Certificate {
        val now = System.currentTimeMillis()
        val name = X500Name("CN=adb")
        val builder = JcaX509v3CertificateBuilder(
            name, BigInteger(64, SecureRandom()),
            Date(now - 86_400_000L), Date(now + 3650L * 86_400_000L),
            name, kp.public
        )
        val signer = JcaContentSignerBuilder("SHA256withRSA").build(kp.private)
        return JcaX509CertificateConverter().getCertificate(builder.build(signer))
    }

    fun wrap(socket: Socket, kp: KeyPair): SSLSocket {
        val cert = selfSignedCert(kp)
        val km = object : X509KeyManager {
            override fun chooseClientAlias(t: Array<String>?, i: Array<Principal>?, s: Socket?) = "adb"
            override fun chooseServerAlias(t: String?, i: Array<Principal>?, s: Socket?) = null
            override fun getCertificateChain(a: String?) = arrayOf(cert)
            override fun getClientAliases(t: String?, i: Array<Principal>?) = arrayOf("adb")
            override fun getServerAliases(t: String?, i: Array<Principal>?) = null
            override fun getPrivateKey(a: String?): PrivateKey = kp.private
        }
        val tm = object : X509TrustManager {
            override fun checkClientTrusted(c: Array<X509Certificate>?, a: String?) {}
            override fun checkServerTrusted(c: Array<X509Certificate>?, a: String?) {}
            override fun getAcceptedIssuers(): Array<X509Certificate> = emptyArray()
        }
        val ctx = SSLContext.getInstance("TLSv1.3", org.conscrypt.Conscrypt.newProvider())
        ctx.init(arrayOf(km), arrayOf(tm), SecureRandom())
        val ssl = ctx.socketFactory.createSocket(socket, socket.inetAddress.hostAddress, socket.port, true) as SSLSocket
        ssl.useClientMode = true
        ssl.enabledProtocols = arrayOf("TLSv1.3")
        ssl.startHandshake()
        return ssl
    }

    /** TLS exporter (RFC5705), label "adb-label" включая NUL, как AOSP tls_connection.cpp.
     *  Conscrypt подключён как зависимость (платформенный недоступен через Class.forName). */
    fun exportKeyingMaterial(ssl: SSLSocket, len: Int): ByteArray {
        return org.conscrypt.Conscrypt.exportKeyingMaterial(ssl, "adb-label\u0000", null, len)
    }
}

/** Pairing-клиент: TLS → SPAKE2 → обмен PeerInfo. Возвращает true при успехе. */
object AdbPairing {
    fun pair(host: String, port: Int, code: String, key: AdbKey, userKeyString: String): Boolean {
        // Android 12+ привязывает пароль SPAKE2 к TLS-exporter; Android 11 — только код.
        // Пробуем оба варианта (BAD_DECRYPT = несовпадение ключа/пароля).
        var lastErr: Exception? = null
        for (useExporter in listOf(true, false)) {
            try {
                return attempt(host, port, code, key, userKeyString, useExporter)
            } catch (e: Exception) {
                lastErr = e
                if (!(e.message ?: "").contains("BAD_DECRYPT")) throw e
            }
        }
        throw lastErr ?: error("pairing failed")
    }

    private fun attempt(host: String, port: Int, code: String, key: AdbKey, userKeyString: String, useExporter: Boolean): Boolean {
        val sock = Socket()
        sock.connect(java.net.InetSocketAddress(host, port), 8000)
        sock.tcpNoDelay = true
        val ssl = AdbTls.wrap(sock, key.keyPair)
        val ins = ssl.inputStream
        val outs = ssl.outputStream

        val pswd = if (useExporter) code.toByteArray() + AdbTls.exportKeyingMaterial(ssl, 64)
                   else code.toByteArray()
        val spake = Spake2Client(pswd)

        // header: [version=1][type][payload BE32]
        fun writePkt(type: Int, payload: ByteArray) {
            val h = ByteBuffer.allocate(6)
            h.put(1.toByte()); h.put(type.toByte())
            h.put(ByteBuffer.allocate(4).order(ByteOrder.BIG_ENDIAN).putInt(payload.size).array())
            outs.write(h.array()); outs.write(payload); outs.flush()
        }
        fun readPkt(): Pair<Int, ByteArray> {
            val h = ByteArray(6)
            readFully(ins, h)
            val type = h[1].toInt() and 0xff
            val len = ByteBuffer.wrap(h, 2, 4).order(ByteOrder.BIG_ENDIAN).int
            val data = ByteArray(len)
            readFully(ins, data)
            return type to data
        }

        writePkt(0, spake.myMsg)              // SPAKE2_MSG
        val (t1, theirMsg) = readPkt()
        if (t1 != 0) error("pairing: ожидался SPAKE2_MSG, получен $t1")
        val keyMaterial = spake.processMsg(theirMsg)
        val cipher = PairingCipher(keyMaterial)

        // PeerInfo: type=0 (ADB_RSA_PUB_KEY) + строка публичного ключа, до 8192 байт
        val peerInfo = ByteArray(8192)
        peerInfo[0] = 0
        val uk = userKeyString.toByteArray()
        System.arraycopy(uk, 0, peerInfo, 1, minOf(uk.size, 8191))
        writePkt(1, cipher.encrypt(peerInfo))  // PEER_INFO
        val (t2, encPeer) = readPkt()
        if (t2 != 1) error("pairing: ожидался PEER_INFO, получен $t2")
        cipher.decrypt(encPeer) // проверяем что расшифровалось (ключ верный)
        try { ssl.close() } catch (_: Exception) {}
        return true
    }

    private fun readFully(i: java.io.InputStream, buf: ByteArray) {
        var off = 0
        while (off < buf.size) {
            val n = i.read(buf, off, buf.size - off)
            if (n < 0) error("pairing: соединение закрыто")
            off += n
        }
    }
}