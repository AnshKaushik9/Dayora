package com.dayora.app

import java.security.MessageDigest
import java.util.Locale

/** What this device tells about itself. Free of Android classes, so it can be tested. */
internal object DeviceInfo {
    /** Maker and model, without naming the maker twice. */
    fun model(manufacturer: String?, model: String?): String? {
        val type = model.orEmpty().trim()
        val maker = manufacturer.orEmpty().trim().replaceFirstChar { it.uppercase() }
        val full = if (type.startsWith(maker, ignoreCase = true)) type.replaceFirstChar { it.uppercase() }
            else "$maker $type".trim()
        return full.ifEmpty { null }
    }

    /** The name its owner gave it. Null when it only repeats the model. */
    fun label(given: String?, model: String?, full: String?): String? =
        given?.trim()?.takeUnless {
            it.isEmpty() || it.equals(model?.trim(), ignoreCase = true) || it.equals(full, ignoreCase = true)
        }

    /**
     * Recognizes this phone after the app was installed again. Different for every
     * account, and nothing leads back to the number Android gives this app.
     */
    fun hardware(id: String?, account: String?): String? {
        if (id.isNullOrEmpty() || account.isNullOrEmpty()) return null
        return MessageDigest.getInstance("SHA-256").digest("$account:$id".toByteArray())
            .take(16).joinToString("") { "%02x".format(it) }
    }

    /** English name of a country code, as the app is in English. */
    fun country(code: String?): String? {
        if (code == null || !Regex("[A-Z]{2}").matches(code)) return null
        return Locale("", code).getDisplayCountry(Locale.ENGLISH).takeUnless { it.isEmpty() || it == code }
    }
}
