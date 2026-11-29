package com.rcforb.android.audio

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
