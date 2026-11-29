// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Craig M (M9XDT)
// See LICENSE for licence terms and warranty disclaimer.
package com.m9xdt.midland.audio
import org.junit.Assert.*
import org.junit.Test
class MidlandRouteIdentityTest {
    @Test fun exactAddressWins() {
        assertTrue(MidlandRouteIdentity.matches("AA:BB:CC:DD:EE:FF", "Bluetooth", "aa:bb:cc:dd:ee:ff", "Dual Mike"))
        assertFalse(MidlandRouteIdentity.matches("AA:BB:CC:DD:EE:00", "Dual Mike", "AA:BB:CC:DD:EE:FF", "Dual Mike"))
    }
    @Test fun oreoNameFallback() {
        assertTrue(MidlandRouteIdentity.matches("", "DUAL-MIKE", "AA:BB:CC:DD:EE:FF", "Dual Mike"))
        assertTrue(MidlandRouteIdentity.matches("02:00:00:00:00:00", "CBTalk", "AA:BB:CC:DD:EE:FF", "CBTalk"))
        assertFalse(MidlandRouteIdentity.matches("", "Bluetooth SCO", "AA:BB:CC:DD:EE:FF", "Dual Mike"))
        assertFalse(MidlandRouteIdentity.matches("", "Headset", "", "Headset"))
    }
}
