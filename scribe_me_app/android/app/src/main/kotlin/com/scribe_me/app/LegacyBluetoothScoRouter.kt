package com.scribe_me.app

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.media.AudioManager
import android.os.Build
import android.util.Log

/**
 * Routes playback/capture to a Bluetooth headset (or glasses) using the legacy
 * SCO API, with an explicit state machine so a headset that fails to connect
 * does not leave the audio session in a half-configured state.
 *
 * IDLE ──routeToHeadset()──▶ CONNECTING ──onScoConnected()──▶ CONNECTED
 *                                  └──────onScoFailed()────▶ FAILED
 */
class LegacyBluetoothScoRouter(private val context: Context) {

    enum class State { IDLE, CONNECTING, CONNECTED, FAILED }

    private val audioManager: AudioManager =
        context.getSystemService(Context.AUDIO_SERVICE) as AudioManager

    private var receiver: BroadcastReceiver? = null
    private var sawConnecting = false

    var state: State = State.IDLE
        private set

    val isHeadsetConnected: Boolean
        get() = runCatching { audioManager.isBluetoothScoAvailableOffCall }.getOrDefault(false)

    /** True when a BT device that can host SCO is currently connected. */
    fun hasConnectedBtDevice(): Boolean {
        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                val manager = context.getSystemService(Context.BLUETOOTH_SERVICE) as? android.bluetooth.BluetoothManager
                val adapter = manager?.adapter
                adapter?.isEnabled == true && adapter.bondedDevices.any { device ->
                    try {
                        device.javaClass.getMethod("isConnected").invoke(device) as? Boolean == true
                    } catch (_: Throwable) {
                        false
                    }
                }
            } else {
                audioManager.isBluetoothScoOn || audioManager.isBluetoothA2dpOn
            }
        } catch (error: Throwable) {
            Log.w(TAG, "hasConnectedBtDevice failed: ${error.message}")
            false
        }
    }

    fun register() {
        if (receiver != null) return
        receiver = object : BroadcastReceiver() {
            override fun onReceive(ctx: Context?, intent: Intent?) {
                when (intent?.getIntExtra(AudioManager.EXTRA_SCO_AUDIO_STATE, -1)) {
                    AudioManager.SCO_AUDIO_STATE_CONNECTING -> {
                        sawConnecting = true
                    }
                    AudioManager.SCO_AUDIO_STATE_CONNECTED -> onScoConnected()
                    AudioManager.SCO_AUDIO_STATE_DISCONNECTED -> {
                        if (state == State.CONNECTING) onScoFailed("disconnected")
                    }
                    else -> Unit
                }
            }
        }
        val filter = IntentFilter(AudioManager.ACTION_SCO_AUDIO_STATE_UPDATED)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            context.registerReceiver(receiver, filter, Context.RECEIVER_NOT_EXPORTED)
        } else {
            @Suppress("UnspecifiedRegisterReceiverFlag")
            context.registerReceiver(receiver, filter)
        }
    }

    fun unregister() {
        receiver?.let {
            runCatching { context.unregisterReceiver(it) }
        }
        receiver = null
    }

    /** Requests SCO; returns false when no headset is available. */
    fun routeToHeadset(): Boolean {
        if (state == State.CONNECTED) return true
        if (!hasConnectedBtDevice()) {
            state = State.IDLE
            return false
        }
        return try {
            register()
            state = State.CONNECTING
            sawConnecting = false
            audioManager.mode = AudioManager.MODE_IN_COMMUNICATION
            audioManager.startBluetoothSco()
            audioManager.isBluetoothScoOn = false
            true
        } catch (error: Throwable) {
            Log.w(TAG, "routeToHeadset failed: ${error.message}")
            state = State.FAILED
            false
        }
    }

    fun routeToSpeaker() {
        try {
            audioManager.stopBluetoothSco()
            audioManager.isBluetoothScoOn = false
            audioManager.isSpeakerphoneOn = true
            audioManager.mode = AudioManager.MODE_NORMAL
        } catch (error: Throwable) {
            Log.w(TAG, "routeToSpeaker failed: ${error.message}")
        }
        state = State.IDLE
    }

    fun stopSco() {
        if (state == State.CONNECTING || state == State.CONNECTED) {
            runCatching { audioManager.stopBluetoothSco() }
        }
        state = State.IDLE
    }

    fun onScoConnected() {
        if (state != State.CONNECTING && !sawConnecting) return
        state = State.CONNECTED
        runCatching { audioManager.isBluetoothScoOn = true }
    }

    fun onScoFailed(reason: String) {
        Log.w(TAG, "SCO failed: $reason")
        state = State.FAILED
        runCatching { audioManager.isBluetoothScoOn = false }
    }

    fun setSpeakerphone(on: Boolean): Boolean = try {
        audioManager.isSpeakerphoneOn = on
        if (on) {
            runCatching { audioManager.mode = AudioManager.MODE_NORMAL }
        }
        true
    } catch (error: Throwable) {
        Log.w(TAG, "setSpeakerphone failed: ${error.message}")
        false
    }

    private companion object {
        const val TAG = "BT-SCO"
    }
}
