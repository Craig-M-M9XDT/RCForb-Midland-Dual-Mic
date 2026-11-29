package com.rcforb.android

import android.content.Context
import android.content.Intent
import android.hardware.input.InputManager
import android.media.session.MediaSession
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.Log
import android.view.KeyEvent
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue

/**
 * Foreground, opt-in hardware PTT for Android-delivered key events.
 * No Midland-specific keycode or proprietary protocol is assumed.
 */
class HardwarePttController(
    context: Context,
    private val start: () -> Boolean,
    private val stop: () -> Unit
) : InputManager.InputDeviceListener {
    private data class Mapping(val descriptor: String, val code: Int, val scan: Int, val channel: String)
    private data class Press(val mapping: Mapping, val id: Int, val downTime: Long)
    private val prefs = context.getSharedPreferences("hardware_ptt", Context.MODE_PRIVATE)
    private val handler = Handler(Looper.getMainLooper())
    private val inputs = requireNotNull(context.getSystemService(InputManager::class.java))
    private var mapping = prefs.getString("descriptor", null)?.let {
        Mapping(it, prefs.getInt("code", -1), prefs.getInt("scan", -1),
            prefs.getString("channel", "key") ?: "key")
    }
    private var foreground = false
    private var learning = false
    private var integrated = prefs.getBoolean("integrated", false)
    private var candidate: Press? = null
    private var held: Press? = null
    private var transmitting = false
    private val timeout = Runnable {
        if (transmitting) {
            transmitting = false
            stop()
            status = "PTT timed out — release button"
        }
    }
    private val learnTimeout = Runnable {
        learning = false
        candidate = null
        refreshSession()
        status = "No usable key pair — Bluetooth protocol capture needed"
    }
    var status by mutableStateOf(if (mapping == null) "Hardware PTT: not mapped" else "Hardware PTT: mapped")
        private set

    private val media = MediaSession(context, "RCForbHardwarePTT").apply {
        setCallback(object : MediaSession.Callback() {
            @Suppress("DEPRECATION")
            override fun onMediaButtonEvent(mediaButtonIntent: Intent): Boolean {
                val key = mediaButtonIntent.getParcelableExtra<KeyEvent>(Intent.EXTRA_KEY_EVENT)
                    ?: return false
                return handle(key, "media")
            }
        }, handler)
    }

    init { inputs.registerInputDeviceListener(this, handler) }

    private fun refreshSession() {
        media.isActive = foreground && (learning || mapping?.channel == "media")
    }

    fun setForeground(value: Boolean) {
        foreground = value
        if (!value) {
            release()
            cancelLearning()
        }
        refreshSession()
    }

    fun learnIntegrated() { learn(true) }
    fun learn(allowIntegrated: Boolean = false) {
        release()
        integrated = allowIntegrated
        if (Build.VERSION.SDK_INT < 29 && !integrated) {
            status = "External key learning requires Android 10+"
            return
        }
        learning = true
        candidate = null
        handler.removeCallbacks(learnTimeout)
        handler.postDelayed(learnTimeout, 20000)
        status = if (integrated) "Hold wired PTT for 1 second, then release" else "Hold digital PTT for 1 second, then release"
        refreshSession()
    }

    private fun cancelLearning() {
        if (learning) {
            learning = false
            candidate = null
            handler.removeCallbacks(learnTimeout)
            status = if (mapping == null) "Hardware PTT: not mapped" else "Hardware PTT: mapped"
        }
    }

    fun clear() {
        release()
        cancelLearning()
        mapping = null
        integrated = false
        prefs.edit().clear().apply()
        status = "Hardware PTT: not mapped"
        refreshSession()
    }

    fun release() {
        handler.removeCallbacks(timeout)
        held = null
        if (transmitting) {
            transmitting = false
            stop()
            status = "Hardware PTT: RX"
        }
    }

    fun handle(event: KeyEvent, channel: String): Boolean {
        if (!foreground || (!learning && mapping == null)) return false
        if (event.action != KeyEvent.ACTION_DOWN && event.action != KeyEvent.ACTION_UP) return false
        val device = event.device
        val detail = "${device?.name ?: "unknown"} code=${event.keyCode} scan=${event.scanCode}"
        Log.d("HardwarePTT", "$channel $detail action=${event.action} repeat=${event.repeatCount} id=${event.deviceId}")
        // Synthetic media clicks cannot be attributed to this microphone or prove held PTT.
        val allowedIntegrated = integrated && channel == "key" && event.scanCode > 0 &&
            event.keyCode !in listOf(KeyEvent.KEYCODE_POWER,KeyEvent.KEYCODE_HOME,KeyEvent.KEYCODE_BACK,KeyEvent.KEYCODE_VOLUME_UP,KeyEvent.KEYCODE_VOLUME_DOWN,
                KeyEvent.KEYCODE_ENTER,KeyEvent.KEYCODE_DPAD_CENTER,KeyEvent.KEYCODE_MENU)
        val allowedExternal = Build.VERSION.SDK_INT >= 29 && device?.isExternal == true
        if (device == null || device.isVirtual || (!allowedIntegrated && !allowedExternal)) {
            if (learning) status = "Unattributed event: $detail (not mapped)"
            return false
        }
        val key = Mapping(device.descriptor, event.keyCode, event.scanCode, channel)
        if (learning) {
            if (event.action == KeyEvent.ACTION_DOWN && event.repeatCount == 0) {
                candidate = Press(key, event.deviceId, event.downTime)
                status = "Detected $detail — release"
            } else if (event.action == KeyEvent.ACTION_UP) {
                val down = candidate
                candidate = null
                if (down != null && down.mapping == key && down.id == event.deviceId &&
                    !event.isCanceled && event.eventTime - down.downTime >= 300L) {
                    mapping = key
                    prefs.edit().putString("descriptor", key.descriptor).putInt("code", key.code)
                        .putInt("scan", key.scan).putString("channel", key.channel).putBoolean("integrated", integrated).apply()
                    cancelLearning()
                    status = "Mapped: $detail"
                    refreshSession()
                } else status = "Need distinct press/release — hold PTT and retry"
            }
            return true // Learning never transmits.
        }
        if (held?.id == event.deviceId && event.action == KeyEvent.ACTION_UP && event.isCanceled) {
            release()
            return true
        }
        if (key != mapping) return false
        if (event.action == KeyEvent.ACTION_DOWN) {
            if (held == null && event.repeatCount == 0 && !event.isCanceled) {
                held = Press(key, event.deviceId, event.downTime)
                transmitting = start()
                if (transmitting) {
                    status = "Hardware PTT: TX requested"
                    handler.postDelayed(timeout, 60000L)
                } else status = "PTT blocked: check station, mic permission and TX availability"
            }
        } else if (held?.id == event.deviceId && held?.mapping == key) {
            release()
        }
        return true
    }

    override fun onInputDeviceAdded(deviceId: Int) = Unit
    override fun onInputDeviceChanged(deviceId: Int) {
        if (held?.id == deviceId) release()
    }
    override fun onInputDeviceRemoved(deviceId: Int) {
        if (held?.id == deviceId) release()
        if (candidate?.id == deviceId) candidate = null
    }

    fun close() {
        release()
        cancelLearning()
        handler.removeCallbacksAndMessages(null)
        inputs.unregisterInputDeviceListener(this)
        media.release()
    }
}
