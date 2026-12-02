package com.rcforb.android

import org.junit.Test
import org.junit.Assert.*
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.IOException

class MidlandGaiaProtocolTest {
    private fun bytes(vararg n: Int) = ByteArray(n.size) { n[it].toByte() }

    private val startupCommand = bytes(255,1,0,1,0,10,15,43,1)
    private val firmwareCommand = bytes(255,1,0,0,0,10,3,4)
    private val firmwareReply = bytes(255,1,0,9,0,10,131,4,0,0,0,0,0,0,0,0,115)

    @Test fun sendsStartupBeforeFirmwareAndRequiresRegistrationAck() {
        val startupAck = bytes(255,1,0,1,0,10,143,43,0)
        val inProgress = bytes(255,1,0,1,0,10,192,1,7)
        val subscribed = bytes(255,1,0,2,0,10,192,1,0,11)
        val input = ByteArrayInputStream(startupAck + firmwareReply + inProgress + subscribed)
        val writes = ByteArrayOutputStream()

        val version = MidlandGaiaProtocol.register(input, writes) {
            assertArrayEquals(startupCommand, writes.toByteArray())
        }

        assertEquals("1.1.5", version)
        assertArrayEquals(startupCommand + firmwareCommand + bytes(255,1,0,1,0,10,64,1,11), writes.toByteArray())
    }

    @Test fun rejectedFirmwareDoesNotSendRegistration() {
        val writes = ByteArrayOutputStream()
        val rejected = bytes(255,1,0,1,0,10,131,4,5)
        assertThrows(IOException::class.java) {
            MidlandGaiaProtocol.register(ByteArrayInputStream(rejected), writes) {}
        }
        assertArrayEquals(startupCommand + firmwareCommand, writes.toByteArray())
    }

    @Test fun registrationMustAcknowledgeUserActions() {
        val wrongEvent = bytes(255,1,0,2,0,10,192,1,0,12)
        assertThrows(IOException::class.java) {
            MidlandGaiaProtocol.register(ByteArrayInputStream(firmwareReply + wrongEvent), ByteArrayOutputStream()) {}
        }
    }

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
