// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Craig M (M9XDT)
// See LICENSE for licence terms and warranty disclaimer.
package com.m9xdt.midland

import org.junit.Test
import org.junit.Assert.*
import java.io.ByteArrayInputStream

class MidlandGaiaProtocolTest {
    private fun bytes(vararg n: Int) = ByteArray(n.size) { n[it].toByte() }

    @Test fun subscribeAndEdges() {
        assertArrayEquals(bytes(255,1,0,1,0,10,64,1,11), MidlandGaiaProtocol.subscribe())
        val stream = ByteArrayInputStream(bytes(255,1,0,3,0,10,64,3,11,64,114,255,1,0,3,0,10,64,3,11,64,115))
        assertEquals(MidlandGaiaProtocol.Edge.DOWN, MidlandGaiaProtocol.edge(MidlandGaiaProtocol.userAction(MidlandGaiaProtocol.readFrame(stream))!!,false))
        assertEquals(MidlandGaiaProtocol.Edge.UP, MidlandGaiaProtocol.edge(MidlandGaiaProtocol.userAction(MidlandGaiaProtocol.readFrame(stream))!!,false))
        assertEquals(MidlandGaiaProtocol.Edge.DOWN, MidlandGaiaProtocol.edge(112,true))
        assertEquals(MidlandGaiaProtocol.Edge.UP, MidlandGaiaProtocol.edge(113,true))
        assertNull(MidlandGaiaProtocol.edge(112,false))
        assertNull(MidlandGaiaProtocol.userAction(MidlandGaiaProtocol.Frame(9,0x4003,bytes(11,64,114))))
        assertNull(MidlandGaiaProtocol.userAction(MidlandGaiaProtocol.Frame(10,0x4003,bytes(11,64))))
    }
}
