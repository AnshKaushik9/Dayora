package com.dayora.app

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class AccessRulesTest {
    private val versions = listOf(26, 29, 30, 31, 33, 34, 37)

    private fun status(
        sdk: Int, notifications: Boolean = true, channels: List<Int?> = listOf(3, 4),
        exact: Boolean = true, declared: Boolean = true, full: Boolean = true
    ) = AccessRules.status(sdk, notifications, channels, {
        assertTrue("exact alarms asked on $sdk", sdk >= 31); exact
    }, {
        assertTrue("permission asked on $sdk", sdk in 29..33); declared
    }, {
        assertTrue("full screen asked on $sdk", sdk >= 34); full
    })

    @Test fun settingsExistOnlyWhereAndroidHasThem() {
        for (sdk in versions) {
            val s = status(sdk)
            assertTrue(AccessRules.managed("notifications", sdk))
            assertEquals("exact on $sdk", sdk >= 31, s["exactSettings"])
            assertEquals("full screen on $sdk", sdk >= 34, s["fullscreenSettings"])
            assertFalse(AccessRules.managed("other", sdk))
            assertFalse(AccessRules.managed(null, sdk))
        }
    }

    @Test fun statusIsReadNotAssumed() {
        for (sdk in versions) {
            assertTrue(status(sdk).values.take(3).all { it })
            assertEquals(false, status(sdk, notifications = false)["notifications"])
            assertEquals(false, status(sdk, channels = listOf(3, 0))["notifications"])
            assertEquals(true, status(sdk, channels = listOf(null, null))["notifications"])
            assertEquals("exact on $sdk", sdk < 31, status(sdk, exact = false)["exact"])
            assertEquals("full screen on $sdk", sdk < 34, status(sdk, full = false)["fullscreen"])
            assertEquals("permission on $sdk", sdk !in 29..33, status(sdk, declared = false)["fullscreen"])
        }
    }

    @Test fun nothingOpensInSilence() {
        for (sdk in versions) for (permission in listOf("notifications", "exact", "fullscreen", "sound", "other", null)) {
            val asked = mutableListOf<String>()
            val there = AccessRules.managed(permission, sdk)
            assertEquals("$permission on $sdk", there, AccessRules.open(permission, sdk) { asked += it; true })
            assertEquals(if (there) listOf(permission!!) else emptyList<String>(), asked)

            // A phone without the page: the page of the app, and false when that is missing too.
            asked.clear()
            assertEquals(there && permission != "sound", AccessRules.open(permission, sdk) { asked += it; it == "app" })
            assertEquals(there && permission != "sound", "app" in asked)
            assertFalse(AccessRules.open(permission, sdk) { false })
        }
    }
}
