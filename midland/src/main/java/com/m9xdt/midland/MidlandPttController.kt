// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Craig M (M9XDT)
// See LICENSE for licence terms and warranty disclaimer.
package com.m9xdt.midland

import android.annotation.SuppressLint
import android.bluetooth.BluetoothManager
import android.bluetooth.BluetoothSocket
import android.content.Context
import android.os.Handler
import android.os.Looper
import android.util.Log
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import java.util.UUID

/** Foreground-only, explicitly armed, experimental Midland GAIA RFCOMM PTT. */
class MidlandPttController(
    private val context: Context,
    private val start: () -> Boolean,
    private val stop: () -> Unit,
    private val onLink: (String, String) -> Unit,
    private val onUnlink: () -> Unit
) {
    private val handler = Handler(Looper.getMainLooper())
    private var socket: BluetoothSocket? = null
    private var generation = 0
    private var foreground = false
    private var held = false
    private var ownsTx = false
    private var ready = false
    private var sawDown = false
    private val timeout = Runnable {
        release()
        armed = false
        status = "Midland TX timeout — re-enable after release"
    }
    var status by mutableStateOf("Midland: disconnected")
        private set
    var connected by mutableStateOf(false) // Includes a connection attempt.
        private set
    var verified by mutableStateOf(false)
        private set
    var armed by mutableStateOf(false)
        private set
    var reversed by mutableStateOf(false)
        private set

    fun permissionDenied() { status = "Midland: Bluetooth permission denied" }

    @SuppressLint("MissingPermission")
    fun connect() {
        if (connected) return
        try {
            val adapter = context.getSystemService(BluetoothManager::class.java)?.adapter
            if (adapter == null || !adapter.isEnabled) {
                status = "Midland: enable Bluetooth"
                return
            }
            val matches = adapter.bondedDevices.filter {
                val name = it.name.orEmpty().replace(" ", "").replace("-", "")
                name.contains("DUALMIKE", ignoreCase = true) || name.contains("DUALMIC", ignoreCase = true) || name.contains("CBTALK", ignoreCase = true)
            }
            if (matches.size != 1) {
                status = if (matches.isEmpty()) "Midland: pair Dual Mike first" else "Midland: multiple matching devices; keep one paired"
                return
            }
            val device = matches.single()
            val link = device.createRfcommSocketToServiceRecord(
                UUID.fromString("00001101-0000-1000-8000-00805F9B34FB"))
            val token = ++generation
            socket = link
            connected = true
            ready = false
            verified = false
            sawDown = false
            held = false
            status = "Midland: connecting to ${device.name}"
            handler.postDelayed({
                if (token == generation && !ready) {
                    disconnect()
                    status = "Midland: connection timed out"
                }
            }, 15000)
            Thread({
                try {
                    link.connect()
                    link.outputStream.write(MidlandGaiaProtocol.subscribe())
                    link.outputStream.flush()
                    handler.post {
                        if (token == generation) {
                            ready = true
                            onLink(device.address, device.name.orEmpty())
                            status = "Midland: hold and release digital PTT (diagnostic only)"
                        }
                    }
                    while (true) {
                        val frame = MidlandGaiaProtocol.readFrame(link.inputStream)
                        val event = MidlandGaiaProtocol.userAction(frame)
                        if (event != null) handler.post {
                            if (token == generation) onEvent(event)
                        }
                    }
                } catch (e: Exception) {
                    Log.i("MidlandPTT", "RFCOMM ended", e)
                } finally {
                    runCatching { link.close() }
                    handler.post {
                        if (token == generation) {
                            disconnect()
                            status = "Midland: Bluetooth connection ended"
                        }
                    }
                }
            }, "MidlandGAIA").start()
        } catch (e: Exception) {
            disconnect()
            status = "Midland: connection failed (${e.javaClass.simpleName})"
        }
    }

    fun setForeground(value: Boolean) {
        foreground = value
        if (!value) disarm()
    }

    fun toggleReverse() {
        disarm()
        reversed = !reversed
        verified = false
        sawDown = false
        status = "Midland: ${if (reversed) "reversed" else "normal"} — test press and release"
    }

    fun arm() {
        if (!ready || !verified || held || !foreground) return
        armed = true
        status = "Midland: PTT enabled — foreground only"
    }

    fun disarm() {
        armed = false
        sawDown = false
        release()
    }

    private fun release() {
        handler.removeCallbacks(timeout)
        if (ownsTx) {
            ownsTx = false
            stop()
        }
    }

    fun disconnect() {
        ++generation
        disarm()
        held = false
        ready = false
        verified = false
        connected = false
        val link = socket
        socket = null
        runCatching { link?.close() }
        onUnlink()
        status = "Midland: disconnected"
    }

    private fun onEvent(event: Int) {
        Log.d("MidlandPTT", "GAIA user action 0x%02X".format(event))
        val edge = MidlandGaiaProtocol.edge(event, reversed) ?: return
        if (!foreground) {
            disarm()
            held = edge == MidlandGaiaProtocol.Edge.DOWN
            return
        }
        when (edge) {
            MidlandGaiaProtocol.Edge.DOWN -> {
                if (held) return
                held = true
                sawDown = true
                ownsTx = armed && start()
                status = if (ownsTx) "Midland: TX requested" else "Midland: PTT down (0x%02X)".format(event)
                if (ownsTx) handler.postDelayed(timeout, 60000)
            }
            MidlandGaiaProtocol.Edge.UP -> {
                val complete = held && sawDown
                held = false
                sawDown = false
                release()
                if (complete) verified = true
                status = "Midland: PTT up (0x%02X) — %s".format(event,
                    if (armed) "RX" else if (verified) "pair detected, enable PTT when connected" else "test both edges")
            }
        }
    }
}
