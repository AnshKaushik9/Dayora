package com.dayora.app.update

import android.content.pm.PackageInstaller
import java.io.ByteArrayOutputStream
import java.security.KeyPair
import java.security.KeyPairGenerator
import java.security.Signature
import java.security.spec.ECGenParameterSpec
import java.util.Base64
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class UpdateRulesTest {
    // Keys of this run only.
    private fun pair(curve: String = "secp256r1"): KeyPair =
        KeyPairGenerator.getInstance("EC").apply { initialize(ECGenParameterSpec(curve)) }.generateKeyPair()
    private fun KeyPair.open() = Base64.getEncoder().encodeToString(public.encoded)
    private fun KeyPair.sign(bytes: ByteArray, how: String = "SHA256withECDSA"): ByteArray =
        Signature.getInstance(how).run { initSign(private); update(bytes); sign() }

    @Test fun `only the owner of the update key can sign a manifest`() {
        val own = pair()
        val other = pair()
        val manifest = """{"versionCode":2}""".toByteArray()
        val signature = own.sign(manifest)
        assertTrue(UpdateRules.authentic(manifest, signature, own.open()))
        assertFalse(UpdateRules.authentic("""{"versionCode":3}""".toByteArray(), signature, own.open()))
        assertFalse(UpdateRules.authentic(manifest, other.sign(manifest), own.open()))
        assertFalse(UpdateRules.authentic(manifest, signature, other.open()))
        assertFalse(UpdateRules.authentic(manifest, own.sign(manifest, "SHA1withECDSA"), own.open()))
    }

    @Test fun `a missing or unusable key or signature is a no`() {
        val own = pair()
        val manifest = byteArrayOf(1, 2, 3)
        val signature = own.sign(manifest)
        for (key in listOf("", "no key", Base64.getEncoder().encodeToString(ByteArray(91))))
            assertFalse(UpdateRules.authentic(manifest, signature, key))
        assertFalse(UpdateRules.authentic(manifest, ByteArray(0), own.open()))
        assertFalse(UpdateRules.authentic(manifest, signature.copyOf(signature.size - 1), own.open()))
        // Another curve is not what the format promises.
        val larger = pair("secp384r1")
        assertFalse(UpdateRules.authentic(manifest, larger.sign(manifest), larger.open()))
    }

    @Test fun `a package is copied with its checksum and never beyond the promised size`() {
        val bytes = ByteArray(300_000) { (it % 251).toByte() }
        val copy = ByteArrayOutputStream()
        val (size, sum) = UpdateRules.copy(bytes.inputStream(), copy, bytes.size.toLong())
        assertArrayEquals(bytes, copy.toByteArray())
        assertEquals(bytes.size.toLong(), size)
        assertEquals(64, sum.length)
        val promise = Promise(2, size, sum)
        assertNull(UpdateRules.content(size, sum, promise))
        assertEquals("size", UpdateRules.content(size - 1, sum, promise))
        assertEquals("checksum", UpdateRules.content(size, "0".repeat(64), promise))
        val more = ByteArrayOutputStream()
        val (read, none) = UpdateRules.copy(bytes.inputStream(), more, 200_000)
        assertTrue(read > 200_000 && more.size() <= 200_000)
        assertEquals("", none)
        assertEquals(
            "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad",
            UpdateRules.copy("abc".toByteArray().inputStream(), null, 3).second
        )
    }

    private fun identity(
        name: String? = "com.dayora.app", code: Long = 2, minimum: Int = 26,
        signers: Set<String> = setOf("a"), history: Set<String> = signers,
        promised: Long = 2, installed: Long = 1, sdk: Int = 36, own: Set<String> = setOf("a")
    ) = UpdateRules.identity(
        Candidate(name, code, minimum, signers, history), Promise(promised, 1, ""),
        "com.dayora.app", installed, sdk, own
    )

    @Test fun `only a newer package of this app for this phone passes`() {
        assertNull(identity())
        assertEquals("unreadable", UpdateRules.identity(null, Promise(2, 1, ""), "com.dayora.app", 1, 36, setOf("a")))
        assertEquals("package", identity(name = "com.dayora.app.other"))
        assertEquals("package", identity(name = null))
        assertEquals("version", identity(code = 3))
        assertEquals("older", identity(installed = 2))
        assertEquals("older", identity(code = 1, promised = 1, installed = 2))
        assertEquals("android", identity(minimum = 37))
        assertNull(identity(minimum = 36))
    }

    @Test fun `a package of another signer never passes`() {
        assertEquals("certificate", identity(signers = setOf("b")))
        assertEquals("certificate", identity(signers = emptySet()))
        assertEquals("certificate", identity(own = emptySet()))
        assertEquals("certificate", identity(signers = setOf("a", "b")))
        assertEquals("certificate", identity(own = setOf("a", "b"), signers = setOf("a")))
        assertNull(identity(own = setOf("a", "b"), signers = setOf("b", "a"), history = emptySet()))
        // A rotated key passes only with a history that leads back to the installed one.
        assertNull(identity(signers = setOf("b"), history = setOf("a", "b")))
        assertEquals("certificate", identity(own = setOf("c"), signers = setOf("b"), history = setOf("a", "b")))
    }

    @Test fun `every answer of Android's installer has a reason`() {
        assertEquals("cancelled", InstallResult.reason(PackageInstaller.STATUS_FAILURE_ABORTED))
        assertEquals("storage", InstallResult.reason(PackageInstaller.STATUS_FAILURE_STORAGE))
        assertEquals("certificate", InstallResult.reason(PackageInstaller.STATUS_FAILURE_CONFLICT))
        assertEquals("success", InstallResult.reason(PackageInstaller.STATUS_SUCCESS))
        assertEquals("failed", InstallResult.reason(PackageInstaller.STATUS_FAILURE))
        assertEquals("failed", InstallResult.reason(99))
    }
}
