package com.dayora.app.alarm

import org.junit.Assert.*
import org.junit.Test

class AlarmPresentationTest {
    @Test fun compactStandardAndLandscapeWindows() {
        assertEquals(AlarmPresentation(false, 56f), AlarmPresentation.forWindow(360, 640))
        assertEquals(AlarmPresentation(false, 62f), AlarmPresentation.forWindow(390, 844))
        assertEquals(AlarmPresentation(true, 62f), AlarmPresentation.forWindow(844, 390))
        assertFalse(AlarmPresentation.forWindow(520, 400).landscape)
    }

    @Test fun rotatedSnapshotCannotActOnReplacement() {
        assertTrue(AlarmPresentation.matches("A/27", "A/27", "A/27"))
        assertFalse(AlarmPresentation.matches("A/27", "A/28", "A/28"))
        assertFalse(AlarmPresentation.matches("A/27", "B/27", "A/27"))
        assertFalse(AlarmPresentation.matches("A/27", "A/27", "A/28"))
        assertFalse(AlarmPresentation.matches("A/27", null))
    }

    @Test fun labelUsesConfiguredDuration() {
        for (minutes in listOf(5, 10, 15, 30)) {
            assertEquals("Snooze · $minutes min", AlarmPresentation.snoozeLabel(minutes))
        }
    }
}
