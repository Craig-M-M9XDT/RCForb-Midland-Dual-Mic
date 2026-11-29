// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Craig M (M9XDT)
// See LICENSE for licence terms and warranty disclaimer.
package com.m9xdt.midland

import java.io.DataInputStream
import java.io.EOFException
import java.io.InputStream

/** Independently implemented GAIA RFCOMM subset, based on observed CBTalk 2.3.3 behavior. */
object MidlandGaiaProtocol {
    private const val VENDOR = 0x000A
    private const val NOTIFY = 0x4003
    enum class Edge { DOWN, UP }
    data class Frame(val vendor: Int, val command: Int, val payload: ByteArray)

    fun subscribe(): ByteArray = byteArrayOf(
        0xFF.toByte(), 0x01, 0x00, 0x01, 0x00, 0x0A, 0x40, 0x01, 0x0B
    )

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
