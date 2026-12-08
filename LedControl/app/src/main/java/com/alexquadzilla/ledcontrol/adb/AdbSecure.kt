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
 * Криптография ADB Wireless Debugging: TLS 1.3 транспорт, AES-128-GCM канал pairing
 * (HKDF ключ, nonce-счётчик). SPAKE2-Ed25519 берётся из библиотеки Flyfish233/spake2-java
 * (порт BoringSSL spake25519, включая кофакторное умножение скаляра на 8 и harden пароля).
 * Самописная реализация SPAKE2 давала BAD_DECRYPT: редукция скаляра mod L теряла
 * кофактор, необходимый для очистки малых порядков точек-масок M/N.
 * Протокол сверен с AOSP (pairing_connection/pairing_auth/tls), Android 11 = system/core/adb.
 */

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

    /** TLS exporter, label "adb-label" включая NUL (sizeof), как AOSP tls_connection.cpp. */
    fun exportKeyingMaterial(ssl: SSLSocket, len: Int): ByteArray {
        return org.conscrypt.Conscrypt.exportKeyingMaterial(ssl, "adb-label\u0000", null, len)
    }
}

/** Pairing-клиент: TLS → SPAKE2 → обмен PeerInfo. Возвращает true при успехе. */
object AdbPairing {
    fun pair(host: String, port: Int, code: String, key: AdbKey, userKeyString: String): Boolean {
        // Android 11/12+ привязывает пароль SPAKE2 к TLS-exporter; на случай старых
        // сборок пробуем также вариант без exporter (BAD_DECRYPT = несовпадение ключа).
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

        val exporter = if (useExporter) AdbTls.exportKeyingMaterial(ssl, 64) else ByteArray(0)
        val pswd = code.toByteArray() + exporter
        val spake = com.flyfish233.crypto.spake2.Spake2Context(
            com.flyfish233.crypto.spake2.Spake2Role.Alice,
            "adb pair client\u0000".toByteArray(),
            "adb pair server\u0000".toByteArray()
        )
        val myMsg = spake.generateMessage(pswd)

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

        writePkt(0, myMsg)              // SPAKE2_MSG
        val (t1, theirMsg) = readPkt()
        if (t1 != 0) error("pairing: ожидался SPAKE2_MSG, получен $t1")
        val keyMaterial = spake.processMessage(theirMsg)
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