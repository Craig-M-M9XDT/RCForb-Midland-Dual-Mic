package com.rcforb.android

import java.io.DataInputStream
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream

/** Independently implemented GAIA RFCOMM subset, based on observed CBTalk 2.3.3 behavior. */
object MidlandGaiaProtocol {
    private const val VENDOR = 0x000A
    private const val NOTIFY = 0x4003
    private const val STARTUP = 0x0F2B
    private const val VERSION = 0x0304
    private const val SUBSCRIBE = 0x4001
    enum class Edge { DOWN, UP }
    data class Frame(val vendor: Int, val command: Int, val payload: ByteArray)

    private fun packet(command: Int, vararg payload: Byte): ByteArray = byteArrayOf(
        0xFF.toByte(), 0x01, 0x00, payload.size.toByte(), 0x00, 0x0A,
        (command shr 8).toByte(), command.toByte()
    ) + payload

    fun subscribe(): ByteArray = packet(SUBSCRIBE, 0x0B)

    /** The caller bounds the handshake by closing the socket on timeout. */
    fun register(input: InputStream, output: OutputStream, waitBeforeVersion: () -> Unit): String {
        output.write(packet(STARTUP, 0x01))
        output.flush()
        // On the J5, CBTalk sent 0304 about 72 ms later, before the 0F2B acknowledgement.
        waitBeforeVersion()
        output.write(packet(VERSION))
        output.flush()

        val versionReply = awaitAck(input, VERSION)
        val version = versionReply.getOrNull(8)?.toInt()?.and(0xFF)
        if (version == null || version < 100) throw IOException("Invalid Midland firmware reply")

        output.write(subscribe())
        output.flush()
        val registration = awaitAck(input, SUBSCRIBE)
        if (registration.getOrNull(1)?.toInt() != 0x0B) throw IOException("Invalid PTT registration reply")
        return "${version / 100}.${version / 10 % 10}.${version % 10}"
    }

    private fun awaitAck(input: InputStream, command: Int): ByteArray {
        while (true) {
            val frame = readFrame(input)
            if (frame.vendor != VENDOR || frame.command != (command or 0x8000)) continue
            when (val status = frame.payload.firstOrNull()?.toInt()?.and(0xFF)) {
                0 -> return frame.payload
                7 -> continue
                else -> throw IOException("GAIA %04X reply status %s".format(command, status?.let { "%02X".format(it) } ?: "missing"))
            }
        }
    }

    fun userAction(frame: Frame): Int? {
        if (frame.vendor != VENDOR || frame.command != NOTIFY || frame.payload.size != 3) return null
        if (frame.payload[0].toInt() != 0x0B || frame.payload[1].toInt() != 0x40) return null
        return frame.payload[2].toInt() and 0xFF
    }

    fun edge(event: Int, reversed: Boolean): Edge? = when (event) {
        if (reversed) 0x70 else 0x72 -> Edge.DOWN
        if (reversed) 0x71 else 0x73 -> Edge.UP
        else -> null
    }

    /** Read one complete packet even if RFCOMM fragments or coalesces reads. */
    fun readFrame(input: InputStream): Frame {
        val data = DataInputStream(input)
        while (true) {
            if (data.readUnsignedByte() != 0xFF) continue
            val version = data.readUnsignedByte()
            if (version != 1) continue
            val flags = data.readUnsignedByte()
            val size = data.readUnsignedByte()
            val vendor = data.readUnsignedShort()
            val command = data.readUnsignedShort()
            val payload = ByteArray(size)
            data.readFully(payload)
            if (flags and 1 != 0) data.readUnsignedByte()
            // Only the observed flag-free frames are eligible for keying in this phase.
            if (flags != 0) continue
            return Frame(vendor, command, payload)
        }
    }
}
