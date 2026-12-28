package com.dayora.app

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Test

class DeviceInfoTest {
    @Test fun modelNamesTheMakerOnce() {
        assertEquals("Realme RMX2103", DeviceInfo.model("realme", "RMX2103"))
        assertEquals("Motorola edge 70 fusion", DeviceInfo.model("motorola", "motorola edge 70 fusion"))
        assertEquals("Google", DeviceInfo.model("Google", null))
        assertNull(DeviceInfo.model(null, " "))
    }

    @Test fun labelIsOnlyWhatTheModelDoesNotSay() {
        assertEquals("Kitchen phone", DeviceInfo.label(" Kitchen phone ", "RMX2103", "Realme RMX2103"))
        assertNull(DeviceInfo.label("rmx2103", "RMX2103", "Realme RMX2103"))
        assertNull(DeviceInfo.label("Realme RMX2103", "RMX2103", "Realme RMX2103"))
        assertNull(DeviceInfo.label("", "RMX2103", "Realme RMX2103"))
        assertNull(DeviceInfo.label(null, "RMX2103", "Realme RMX2103"))
    }

    @Test fun hardwareIsStableAndSeparateForEveryAccount() {
        val first = DeviceInfo.hardware("0123456789abcdef", "a")
        assertEquals(first, DeviceInfo.hardware("0123456789abcdef", "a"))
        assertEquals(32, first?.length)
        assertNotEquals(first, DeviceInfo.hardware("0123456789abcdef", "b"))
        assertNotEquals(first, DeviceInfo.hardware("0123456789abcdee", "a"))
        assertNull(DeviceInfo.hardware(null, "a"))
        assertNull(DeviceInfo.hardware("0123456789abcdef", null))
    }

    @Test fun countryIsNamedOrLeftOut() {
        assertEquals("India", DeviceInfo.country("IN"))
        assertEquals("Germany", DeviceInfo.country("DE"))
        for (code in listOf(null, "", "in", "T1", "IND", "ZZZ")) assertNull(DeviceInfo.country(code))
    }
}
