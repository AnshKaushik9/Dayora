package com.dayora.app.update

import java.io.InputStream
import java.io.OutputStream
import java.security.KeyFactory
import java.security.MessageDigest
import java.security.Signature
import java.security.interfaces.ECPublicKey
import java.security.spec.X509EncodedKeySpec
import java.util.Base64

/** What a signed manifest promised about the package. */
internal data class Promise(val versionCode: Long, val size: Long, val sha256: String)

/** What Android read from a package file. */
internal data class Candidate(
    val packageName: String?, val versionCode: Long, val minimumSdk: Int,
    /** SHA-256 of the current signers, and of every earlier signer they replaced by rotation. */
    val signers: Set<String>, val history: Set<String>
)

/** Decisions of the updater without Android, so each can be tested. A null answer allows. */
internal object UpdateRules {
    /**
     * Whether the owner of the update key signed exactly these bytes: ECDSA with P-256 and
     * SHA-256, from Android's own security provider. Anything unexpected is a no.
     */
    fun authentic(manifest: ByteArray, signature: ByteArray, publicKey: String): Boolean = runCatching {
        val key = KeyFactory.getInstance("EC")
            .generatePublic(X509EncodedKeySpec(Base64.getDecoder().decode(publicKey))) as ECPublicKey
        key.params.order.bitLength() == 256 && Signature.getInstance("SHA256withECDSA").run {
            initVerify(key)
            update(manifest)
            verify(signature)
        }
    }.getOrDefault(false)

    /** Copies and returns the SHA-256 of what was copied. Stops as soon as there is more than [limit]. */
    fun copy(from: InputStream, to: OutputStream?, limit: Long): Pair<Long, String> {
        val digest = MessageDigest.getInstance("SHA-256")
        val buffer = ByteArray(128 * 1024)
        var total = 0L
        while (true) {
            val read = from.read(buffer)
            if (read < 0) break
            total += read
            if (total > limit) return total to ""
            digest.update(buffer, 0, read)
            to?.write(buffer, 0, read)
        }
        return total to hex(digest.digest())
    }

    fun hex(bytes: ByteArray) = bytes.joinToString("") { "%02x".format(it) }

    fun content(size: Long, sha256: String, promise: Promise) = when {
        size != promise.size -> "size"
        sha256 != promise.sha256 -> "checksum"
        else -> null
    }

    fun identity(
        candidate: Candidate?, promise: Promise, packageName: String,
        installed: Long, sdk: Int, installedSigners: Set<String>
    ) = when {
        candidate == null -> "unreadable"
        candidate.packageName != packageName -> "package"
        candidate.versionCode != promise.versionCode -> "version"
        candidate.versionCode <= installed -> "older"
        candidate.minimumSdk > sdk -> "android"
        !sameOwner(installedSigners, candidate) -> "certificate"
        else -> null
    }

    /** The rule Android applies as well: the same signers, or a rotation away from the installed one. */
    private fun sameOwner(installed: Set<String>, candidate: Candidate) =
        installed.isNotEmpty() && candidate.signers.isNotEmpty() &&
            (installed == candidate.signers ||
                installed.size == 1 && candidate.signers.size == 1 && installed.first() in candidate.history)
}
