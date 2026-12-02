package com.alexquadzilla.ledcontrol.adb

import android.util.Base64
import java.io.File
import java.math.BigInteger
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.security.KeyFactory
import java.security.KeyPair
import java.security.KeyPairGenerator
import java.security.interfaces.RSAPublicKey
import java.security.spec.PKCS8EncodedKeySpec
import javax.crypto.Cipher

/**
 * RSA-ключ ADB-клиента. Приватный ключ хранится в filesDir приложения.
 * Публичный ключ кодируется в формате Android RSAPublicKey (struct из AOSP),
 * подпись токена — PKCS#1 v1.5 с DigestInfo SHA1, как ожидает adbd.
 */
class AdbKey(val keyPair: KeyPair) {

    companion object {
        private val SHA1_DIGEST_INFO = byteArrayOf(
            0x30, 0x21, 0x30, 0x09, 0x06, 0x05, 0x2b, 0x0e,
            0x03, 0x02, 0x1a, 0x05, 0x00, 0x04, 0x14
        )

        fun loadOrCreate(filesDir: File): AdbKey {
            val privFile = File(filesDir, "adbkey")
            if (privFile.exists()) {
                try {
                    val kf = KeyFactory.getInstance("RSA")
                    val priv = kf.generatePrivate(PKCS8EncodedKeySpec(privFile.readBytes()))
                    val crt = priv as java.security.interfaces.RSAPrivateCrtKey
                    val pub = kf.generatePublic(
                        java.security.spec.RSAPublicKeySpec(crt.modulus, crt.publicExponent)
                    )
                    return AdbKey(KeyPair(pub, priv))
                } catch (_: Exception) {
                    // повреждённый файл — генерируем заново
                }
            }
            val gen = KeyPairGenerator.getInstance("RSA")
            gen.initialize(2048)
            val kp = gen.generateKeyPair()
            privFile.writeBytes(kp.private.encoded)
            return AdbKey(kp)
        }
    }

    /** Строка публичного ключа как adb_auth_get_userkey() — для PeerInfo при pairing */
    val userKeyString: String
        get() = String(androidPublicKey, Charsets.UTF_8).trimEnd('\u0000')

    fun signToken(token: ByteArray): ByteArray {
        val cipher = Cipher.getInstance("RSA/ECB/PKCS1Padding")
        cipher.init(Cipher.ENCRYPT_MODE, keyPair.private)
        return cipher.doFinal(SHA1_DIGEST_INFO + token)
    }

    /** base64(Android RSAPublicKey struct) + " имя\0" — как отправляет штатный adb */
    val androidPublicKey: ByteArray by lazy {
        val pub = keyPair.public as RSAPublicKey
        val n = pub.modulus
        val words = 64 // 2048 / 32
        val two32 = BigInteger.ONE.shiftLeft(32)
        val n0inv = n.mod(two32).modInverse(two32).negate().mod(two32)
        val r = BigInteger.ONE.shiftLeft(32 * words)
        val rr = r.multiply(r).mod(n)

        val buf = ByteBuffer.allocate(4 + 4 + words * 4 * 2).order(ByteOrder.LITTLE_ENDIAN)
        buf.putInt(words)
        buf.putInt(n0inv.toInt())
        buf.put(toLittleEndian(n, words * 4))
        buf.put(toLittleEndian(rr, words * 4))
        val b64 = Base64.encodeToString(buf.array(), Base64.NO_WRAP)
        "$b64 ledcontrol@phone\u0000".toByteArray(Charsets.UTF_8)
    }

    private fun toLittleEndian(v: BigInteger, size: Int): ByteArray {
        val be = v.toByteArray()
        val out = ByteArray(size)
        for (i in be.indices) {
            val pos = be.size - 1 - i
            if (pos in out.indices) out[pos] = be[i]
        }
        return out
    }
}