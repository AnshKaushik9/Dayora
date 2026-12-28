package com.dayora.app

/** Which permissions an Android version manages itself. The version is a value, so each can be checked. */
internal object AccessRules {
    /** Whether this version has a settings page for the permission. */
    fun managed(permission: String?, sdk: Int) = when (permission) {
        "notifications", "sound" -> true
        "exact" -> sdk >= 31
        "fullscreen" -> sdk >= 34
        else -> false
    }

    /**
     * What is really allowed. A notification channel turned off by hand (0) counts as off,
     * one that does not exist yet (null) does not.
     */
    fun status(
        sdk: Int, notifications: Boolean, channels: List<Int?>,
        exact: () -> Boolean, declared: () -> Boolean, full: () -> Boolean
    ) = mapOf(
        "notifications" to (notifications && channels.none { it == 0 }),
        "exact" to (!managed("exact", sdk) || exact()),
        // Free before 29, granted with the installation until 33.
        "fullscreen" to when {
            managed("fullscreen", sdk) -> full()
            sdk >= 29 -> declared()
            else -> true
        },
        "exactSettings" to managed("exact", sdk),
        "fullscreenSettings" to managed("fullscreen", sdk)
    )

    /**
     * Opens the page of the permission. A phone without it gets the page of the app instead.
     * False means that nothing opened, so the caller has to say so.
     */
    fun open(permission: String?, sdk: Int, start: (String) -> Boolean) =
        managed(permission, sdk) &&
            (start(permission!!) || permission != "sound" && start("app"))
}
