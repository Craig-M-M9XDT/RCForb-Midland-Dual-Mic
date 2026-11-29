// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Craig M (M9XDT)
// See LICENSE for licence terms and warranty disclaimer.
package com.m9xdt.midland.audio

internal object MidlandRouteIdentity {
    private fun normalized(s: String) = s.filter { it.isLetterOrDigit() }.lowercase()
    fun matches(portAddress: String, portName: String, address: String, name: String): Boolean {
        if (portAddress.isNotBlank() && portAddress != "02:00:00:00:00:00")
            return address.isNotBlank() && portAddress.equals(address, ignoreCase = true)
        val expected = normalized(name)
        return expected.isNotBlank() && normalized(portName) == expected &&
            (expected.contains("dualmike") || expected.contains("dualmic") || expected.contains("cbtalk"))
    }
}
