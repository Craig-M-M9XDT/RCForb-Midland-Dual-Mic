package com.rcforb.android

import android.annotation.SuppressLint
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothHeadset
import android.bluetooth.BluetoothManager
import android.bluetooth.BluetoothProfile
import android.bluetooth.BluetoothSocket
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.util.Log
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.core.content.ContextCompat
import java.io.BufferedInputStream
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
    private var headsetAdapter: BluetoothAdapter? = null
    private var headset: BluetoothProfile? = null
    private var device: BluetoothDevice? = null
    private var monitoringHeadset = false
    private var socket: BluetoothSocket? = null
    private var generation = 0
    private var foreground = false
    private var held = false
    private var ownsTx = false
    private var ready = false
    private var sawDown = false
    private val connectionTimeout = Runnable {
        val failure = if (socket == null) "waiting for the headset (enable Calls)" else "waiting for PTT registration"
        endConnection("Midland: timed out $failure")
    }
    private val headsetReceiver = object : BroadcastReceiver() {
        @Suppress("DEPRECATION")
        override fun onReceive(context: Context, intent: Intent) {
            if (device == null || device != intent.getParcelableExtra<BluetoothDevice>(BluetoothDevice.EXTRA_DEVICE)) return
            when (intent.getIntExtra(BluetoothProfile.EXTRA_STATE, BluetoothProfile.STATE_DISCONNECTED)) {
                BluetoothProfile.STATE_CONNECTED -> openSerialWhenHeadsetReady()
                BluetoothProfile.STATE_DISCONNECTED -> if (socket != null) {
                    endConnection("Midland: headset disconnected — PTT released")
                }
            }
        }
    }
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
            val token = ++generation
            device = matches.single()
            headsetAdapter = adapter
            connected = true
            status = "Midland: waiting for the headset connection (Calls)"
            ContextCompat.registerReceiver(context, headsetReceiver,
                IntentFilter(BluetoothHeadset.ACTION_CONNECTION_STATE_CHANGED), ContextCompat.RECEIVER_EXPORTED)
            monitoringHeadset = true
            handler.postDelayed(connectionTimeout, 35_000)
            val requested = adapter.getProfileProxy(context, object : BluetoothProfile.ServiceListener {
                override fun onServiceConnected(profile: Int, proxy: BluetoothProfile) {
                    if (token != generation) {
                        adapter.closeProfileProxy(profile, proxy)
                        return
                    }
                    headset = proxy
                    openSerialWhenHeadsetReady()
                }

                override fun onServiceDisconnected(profile: Int) {
                    if (token != generation) return
                    headset = null
                    endConnection("Midland: headset service disconnected — PTT released")
                }
            }, BluetoothProfile.HEADSET)
            if (!requested) endConnection("Midland: could not check the headset connection")
        } catch (e: Exception) {
            endConnection("Midland: connection failed (${e.javaClass.simpleName})")
        }
    }

    @SuppressLint("MissingPermission")
    private fun openSerialWhenHeadsetReady() {
        val selected = device ?: return
        if (socket != null) return
        try {
            if (headset?.getConnectionState(selected) != BluetoothProfile.STATE_CONNECTED) return
            val link = selected.createRfcommSocketToServiceRecord(
                UUID.fromString("00001101-0000-1000-8000-00805F9B34FB"))
            socket = link
            val token = generation
            handler.removeCallbacks(connectionTimeout)
            handler.postDelayed(connectionTimeout, 25_000)
            status = "Midland: headset connected, registering for PTT"
            Log.i("MidlandPTT", "Headset connected; opening classic Bluetooth serial link")
            Thread({
                try {
                    link.connect()
                    val input = BufferedInputStream(link.inputStream)
                    val firmware = MidlandGaiaProtocol.register(input, link.outputStream) { SystemClock.sleep(72) }
                    handler.post {
                        if (token != generation) return@post
                        handler.removeCallbacks(connectionTimeout)
                        ready = true
                        onLink(selected.address, selected.name.orEmpty())
                        Log.i("MidlandPTT", "PTT registration confirmed, firmware $firmware")
                        status = "Midland $firmware: hold and release digital PTT (diagnostic only)"
                    }
                    while (true) {
                        val event = MidlandGaiaProtocol.userAction(MidlandGaiaProtocol.readFrame(input))
                        if (event != null) handler.post {
                            if (token == generation) onEvent(event)
                        }
                    }
                } catch (e: Exception) {
                    handler.post {
                        if (token == generation) {
                            Log.i("MidlandPTT", "RFCOMM ended", e)
                            endConnection(if (ready) "Midland: Bluetooth connection ended — PTT released"
                                else "Midland: registration failed (${e.message ?: e.javaClass.simpleName})")
                        }
                    }
                } finally {
                    runCatching { link.close() }
                }
            }, "MidlandGAIA").start()
        } catch (e: Exception) {
            endConnection("Midland: connection failed (${e.javaClass.simpleName})")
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
        endConnection("Midland: disconnected")
    }

    @SuppressLint("MissingPermission")
    private fun endConnection(message: String) {
        val wasHeld = held
        val wasConnected = connected
        ++generation
        handler.removeCallbacks(connectionTimeout)
        disarm()
        held = false
        ready = false
        verified = false
        connected = false
        val link = socket
        socket = null
        runCatching { link?.close() }
        if (monitoringHeadset) {
            context.unregisterReceiver(headsetReceiver)
            monitoringHeadset = false
        }
        headset?.let { headsetAdapter?.closeProfileProxy(BluetoothProfile.HEADSET, it) }
        headset = null
        headsetAdapter = null
        device = null
        onUnlink()
        if (wasConnected) Log.i("MidlandPTT", "$message; held before=$wasHeld, held after=$held, armed=$armed, ownsTx=$ownsTx")
        status = message
    }

    private fun onEvent(event: Int) {
        if (!ready) return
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
