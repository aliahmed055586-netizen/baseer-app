package com.scribe_me.app

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

/**
 * Restarts the wake-word service after a reboot, but only when the user left
 * it on. The choice is mirrored in SharedPreferences by
 * [WakeWordService.start]/[WakeWordService.stop]; a system-killed service
 * (START_STICKY) also comes back on its own, so this covers the reboot case
 * where process death is total.
 *
 * Android 12+ restricts starting microphone foreground services from boot —
 * [WakeWordService.start] already degrades to `false` + [WakeWordService.lastError]
 * in that case rather than crashing, and the in-app toggle will simply show
 * "off" until the user re-enables it.
 */
class BootReceiver : BroadcastReceiver() {

    override fun onReceive(context: Context, intent: Intent?) {
        val action = intent?.action
        if (action != Intent.ACTION_BOOT_COMPLETED &&
            action != "android.intent.action.QUICKBOOT_POWERON"
        ) {
            return
        }
        val prefs = context.getSharedPreferences("baseer_prefs", Context.MODE_PRIVATE)
        if (prefs.getBoolean("wake_enabled", false)) {
            WakeWordService.start(context.applicationContext)
        }
    }
}
