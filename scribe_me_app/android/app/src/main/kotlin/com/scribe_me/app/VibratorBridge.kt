package com.scribe_me.app

import android.content.Context
import android.os.Build
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager

/**
 * Native vibration backend for hazard and confirmation alerts.
 *
 * Deliberately not `HapticFeedback`: those calls are routed through the system's
 * *touch feedback* setting, which users (and some OEM skins, HyperOS included)
 * switch off — and a hazard alert a blind user cannot feel is not an alert. The
 * platform `Vibrator` works independently of that setting, and `VibrationEffect`
 * gives us real patterns rather than the three canned haptic strengths.
 */
class VibratorBridge(private val context: Context) {

    private val vibrator: Vibrator? = try {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            (context.getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as? VibratorManager)
                ?.defaultVibrator
        } else {
            @Suppress("DEPRECATION")
            context.getSystemService(Context.VIBRATOR_SERVICE) as? Vibrator
        }
    } catch (e: Throwable) {
        null
    }

    fun hasVibrator(): Boolean = try {
        vibrator?.hasVibrator() == true
    } catch (e: Throwable) {
        false
    }

    private fun hasAmplitudeControl(): Boolean = try {
        vibrator?.hasAmplitudeControl() == true
    } catch (e: Throwable) {
        false
    }

    /** A single pulse. [amplitude] is 1..255 (255 = full strength). */
    fun oneShot(durationMs: Long, amplitude: Int): Boolean {
        val v = vibrator ?: return false
        if (!hasVibrator()) return false
        return try {
            val safeDuration = durationMs.coerceIn(1L, 10_000L)
            if (hasAmplitudeControl()) {
                v.vibrate(
                    VibrationEffect.createOneShot(
                        safeDuration,
                        amplitude.coerceIn(1, 255),
                    )
                )
            } else {
                // Devices without amplitude control still vibrate, just not
                // proportionally; dropping the pulse would be worse than a
                // uniform buzz.
                v.vibrate(VibrationEffect.createOneShot(safeDuration, VibrationEffect.DEFAULT_AMPLITUDE))
            }
            true
        } catch (e: Throwable) {
            false
        }
    }

    /**
     * A timed pattern: `pattern[i]` is a delay in milliseconds, alternating
     * off/on starting with off (the platform's own convention).
     */
    fun waveform(pattern: LongArray, amplitudes: IntArray?): Boolean {
        val v = vibrator ?: return false
        if (!hasVibrator() || pattern.isEmpty()) return false
        return try {
            val amps = if (amplitudes != null && amplitudes.size == pattern.size && hasAmplitudeControl()) {
                IntArray(amplitudes.size) { amplitudes[it].coerceIn(1, 255) }
            } else {
                null
            }
            val effect = if (amps != null) {
                VibrationEffect.createWaveform(pattern, amps, -1)
            } else {
                VibrationEffect.createWaveform(pattern, -1)
            }
            v.vibrate(effect)
            true
        } catch (e: Throwable) {
            false
        }
    }

    fun cancel(): Boolean = try {
        vibrator?.cancel()
        true
    } catch (e: Throwable) {
        false
    }
}
