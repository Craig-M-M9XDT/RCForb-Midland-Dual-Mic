// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Craig M (M9XDT)
// See LICENSE for licence terms and warranty disclaimer.
package com.m9xdt.midland.audio

import android.media.AudioDeviceInfo
import android.media.AudioManager
import android.content.Context
import android.content.IntentFilter
import android.annotation.SuppressLint
import android.os.Build
import android.os.Handler
import android.os.Looper
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue

/** Match the GAIA device to its Android communication audio endpoint. */
@Suppress("DEPRECATION")
class MidlandAudioRoute(context: Context,
    private val apply: (AudioDeviceInfo?, AudioDeviceInfo?, Boolean) -> Unit,
    private val onLoss: () -> Unit) {
    private val app = context.applicationContext
    private var legacyStarted = false
    private var legacyScoOn = false
    private val manager = requireNotNull(context.getSystemService(AudioManager::class.java))
    private val handler = Handler(Looper.getMainLooper())
    private var address = ""
    private var name = ""
    private var previousMode: Int? = null
    private var outputId = -1
    private var inputId = -1
    private var deadline = 0L
    private var requested = false
    var ready by mutableStateOf(false)
        private set
    var status by mutableStateOf("Audio: phone / system default")
        private set

    private fun normalized(s: String) = s.filter { it.isLetterOrDigit() }.lowercase()
    private fun matches(d: AudioDeviceInfo): Boolean {
        if (d.type != AudioDeviceInfo.TYPE_BLUETOOTH_SCO && d.type != AudioDeviceInfo.TYPE_BLE_HEADSET) return false
        val portAddress = if (Build.VERSION.SDK_INT >= 28) d.address else ""
        return MidlandRouteIdentity.matches(portAddress, d.productName.toString(), address, name)
    }
    @SuppressLint("UnspecifiedRegisterReceiverFlag")
    private fun scoConnected(): Boolean {
        val state = app.registerReceiver(null, IntentFilter(AudioManager.ACTION_SCO_AUDIO_STATE_UPDATED))
            ?.getIntExtra(AudioManager.EXTRA_SCO_AUDIO_STATE, AudioManager.SCO_AUDIO_STATE_DISCONNECTED)
        return state == AudioManager.SCO_AUDIO_STATE_CONNECTED
    }
    private fun legacyPoll() {
        // SCO cannot choose a particular headset on API 26–30.
        // Reject ambiguity and verify identity before allowing native TX.
        val input = manager.getDevices(AudioManager.GET_DEVICES_INPUTS)
            .filter { it.type == AudioDeviceInfo.TYPE_BLUETOOTH_SCO }.singleOrNull()?.takeIf(::matches)
        val out = manager.getDevices(AudioManager.GET_DEVICES_OUTPUTS)
            .filter { it.type == AudioDeviceInfo.TYPE_BLUETOOTH_SCO }.singleOrNull()?.takeIf(::matches)
        if (legacyStarted && scoConnected() && input != null && out != null &&
            manager.mode == AudioManager.MODE_IN_COMMUNICATION) {
            if (!manager.isBluetoothScoOn) manager.isBluetoothScoOn = true
            if (manager.isBluetoothScoOn) {
                if (!ready || inputId != input.id || outputId != out.id) {
                    if (ready) onLoss()
                    inputId = input.id
                    outputId = out.id
                    apply(input, out, true)
                    ready = true
                }
                status = "Audio: ${out.productName} — legacy SCO route selected"
                return
            }
        }
        if (ready) {
            ready = false
            onLoss()
            apply(null, null, true)
        }
        status = if (android.os.SystemClock.elapsedRealtime() >= deadline)
            "Legacy SCO unavailable — enable Calls, disconnect other headsets and reconnect"
        else "Audio: waiting for verified Midland SCO route (TX blocked)"
    }
    private val poll = object : Runnable {
        override fun run() {
            if (!requested) return
            try {
                if (Build.VERSION.SDK_INT < 31) {
                    legacyPoll()
                    handler.postDelayed(this, 250L)
                    return
                }
                val out = manager.availableCommunicationDevices.filter(::matches).singleOrNull()
                val input = manager.getDevices(AudioManager.GET_DEVICES_INPUTS).filter(::matches).singleOrNull()
                val active = manager.communicationDevice
                if (out != null && active?.id == out.id && input != null) {
                    if (!ready || outputId != out.id || inputId != input.id) {
                        if (ready) onLoss()
                        outputId = out.id
                        inputId = input.id
                        apply(input, out, true)
                        ready = true
                    }
                    status = "Audio: ${out.productName} — route selected"
                } else {
                    if (ready) {
                        ready = false
                        onLoss()
                        apply(null, null, true)
                        deadline = android.os.SystemClock.elapsedRealtime() + 10000L
                    }
                    if (out != null && active?.id != out.id && android.os.SystemClock.elapsedRealtime() < deadline)
                        manager.setCommunicationDevice(out)
                    status = if (android.os.SystemClock.elapsedRealtime() >= deadline)
                        "Audio unavailable — enable Calls for Midland; reconnect"
                        else "Audio: waiting for headset route (TX blocked)"
                }
            } catch (e: Exception) {
                if (ready) onLoss()
                ready = false
                apply(null, null, true)
                status = "Audio route error: ${e.javaClass.simpleName}"
            }
            handler.postDelayed(this, 500L)
        }
    }
    fun select(deviceAddress: String, deviceName: String) {
        close()
        address = deviceAddress
        name = deviceName
        requested = true
        apply(null, null, true)
        try {
            previousMode = manager.mode
            if (previousMode == AudioManager.MODE_IN_CALL || previousMode == AudioManager.MODE_RINGTONE) {
                previousMode = null
                status = "Phone call active — Midland TX blocked"
                return
            }
            if (Build.VERSION.SDK_INT < 31) {
                legacyScoOn = manager.isBluetoothScoOn
                if (!manager.isBluetoothScoAvailableOffCall || legacyScoOn || scoConnected()) {
                    previousMode = null
                    status = "Legacy SCO unavailable or already in use — TX blocked"
                    return
                }
            }
            manager.mode = AudioManager.MODE_IN_COMMUNICATION
            if (Build.VERSION.SDK_INT < 31) {
                legacyStarted = true
                manager.startBluetoothSco()
            }
            deadline = android.os.SystemClock.elapsedRealtime() + 10000L
            status = "Audio: selecting Midland headset"
            handler.post(poll)
        } catch (e: Exception) {
            status = "Audio selection failed: ${e.javaClass.simpleName}"
        }
    }
    fun close() {
        handler.removeCallbacks(poll)
        if (requested) {
            ready = false
            onLoss()
            if (Build.VERSION.SDK_INT >= 31 && previousMode != null) {
                runCatching { manager.clearCommunicationDevice() }
            } else if (Build.VERSION.SDK_INT < 31 && legacyStarted) {
                runCatching { manager.isBluetoothScoOn = legacyScoOn }
                runCatching { manager.stopBluetoothSco() }
            }
            previousMode?.let { mode -> runCatching { manager.mode = mode } }
            legacyStarted = false
            apply(null, null, false)
        }
        requested = false
        previousMode = null
        outputId = -1
        inputId = -1
        status = "Audio: phone / system default"
    }
}
