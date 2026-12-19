package com.scribe_me.app

import android.app.Activity
import android.app.KeyguardManager
import android.bluetooth.BluetoothAdapter
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraManager
import android.media.AudioManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import android.util.Log
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * The Dart↔Kotlin contract for phone control:
 *
 *  MethodChannel `com.scribe_me.device_control`
 *    isAccessibilityEnabled | canDrawOverlays | isDeviceSecure | getCurrentPackage
 *    openAccessibilitySettings | openOverlaySettings | openNotificationSettings
 *    openSecuritySettings | openBatterySettings
 *    getScreenNodes | clickByText | typeIntoFocused | globalAction
 *    launchApp | setSetting | setTorch | adjustVolume
 *    getRecentNotifications
 *    startWakeWord | stopWakeWord | isWakeWordRunning
 *    startOverlay | stopOverlay | isOverlayRunning
 *    getPendingWakeEvent
 *
 *  EventChannel `com.scribe_me.wake_events`
 *    "voice_unlock"  — the wake word fired; bring Live Assist forward
 *    "overlay_open"  — the floating bubble was tapped
 *
 * A wake event that fires before Dart subscribes (cold start from the lock
 * screen) is kept as [pendingWake] and delivered on listen / via
 * `getPendingWakeEvent`, so it is never lost.
 */
class DeviceControlPlugin(
    private val context: Context,
    private val activity: Activity,
) {

    companion object {
        private const val TAG = "DeviceControlPlugin"
        const val METHOD_CHANNEL = "com.scribe_me.device_control"
        const val WAKE_CHANNEL = "com.scribe_me.wake_events"

        @Volatile
        private var wakeSink: EventChannel.EventSink? = null

        @Volatile
        private var pendingWake: String? = null

        @Volatile
        private var instanceRef: DeviceControlPlugin? = null

        fun getInstance(context: Context, activity: Activity): DeviceControlPlugin =
            instanceRef ?: DeviceControlPlugin(context, activity).also { instanceRef = it }

        /** Called by the wake-word service and the overlay bubble. */
        fun emitWake(event: String) {
            pendingWake = event
            val sink = wakeSink ?: return // Dart not listening yet: stays pending
            try {
                sink.success(event)
                pendingWake = null
            } catch (e: Throwable) {
                Log.w(TAG, "emitWake delivery failed, kept pending: " + e.message)
            }
        }
    }

    fun setupChannels(flutterEngine: FlutterEngine) {
        val messenger = flutterEngine.dartExecutor.binaryMessenger

        MethodChannel(messenger, METHOD_CHANNEL).setMethodCallHandler { call, result ->
            handleMethod(call, result)
        }

        EventChannel(messenger, WAKE_CHANNEL).setStreamHandler(
            object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    wakeSink = events
                    val pending = pendingWake
                    if (pending != null) {
                        pendingWake = null
                        try {
                            events?.success(pending)
                        } catch (_: Throwable) {
                        }
                    }
                }

                override fun onCancel(arguments: Any?) {
                    wakeSink = null
                }
            },
        )
    }

    private fun handleMethod(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "isAccessibilityEnabled" -> result.success(isAccessibilityEnabled())
            "canDrawOverlays" -> result.success(OverlayBubbleService.canDrawOverlays(context))
            "isDeviceSecure" -> result.success(isDeviceSecure())
            "isNotificationAccessEnabled" ->
                result.success(isNotificationAccessEnabled())
            "getCurrentPackage" ->
                result.success(BaseerAccessibilityService.instance?.currentPackage)

            "openAccessibilitySettings" ->
                result.success(openIntent(Settings.ACTION_ACCESSIBILITY_SETTINGS))
            "openOverlaySettings" -> result.success(openOverlaySettings())
            "openNotificationSettings" ->
                result.success(openIntent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS))
            "openSecuritySettings" ->
                result.success(openIntent(Settings.ACTION_SECURITY_SETTINGS))
            "openBatterySettings" -> result.success(openBatterySettings())

            "getScreenNodes" -> {
                val limit = call.argument<Int>("limit") ?: 40
                val service = BaseerAccessibilityService.instance
                result.success(service?.dumpNodes(limit) ?: emptyList<Map<String, Any?>>())
            }
            "clickByText" -> {
                val target = call.argument<String>("target") ?: ""
                result.success(BaseerAccessibilityService.instance?.clickByText(target) ?: false)
            }
            "typeIntoFocused" -> {
                val text = call.argument<String>("text") ?: ""
                result.success(
                    BaseerAccessibilityService.instance?.typeIntoFocused(text) ?: false,
                )
            }
            "globalAction" -> {
                val action = call.argument<String>("action") ?: ""
                result.success(
                    BaseerAccessibilityService.instance?.performNamedGlobalAction(action) ?: false,
                )
            }
            "launchApp" -> result.success(launchApp(call.argument<String>("name") ?: ""))
            "setSetting" -> result.success(
                setSetting(
                    call.argument<String>("setting") ?: "",
                    call.argument<Boolean>("enabled") ?: true,
                ),
            )
            "setTorch" -> result.success(setTorch(call.argument<Boolean>("on") ?: false))
            "adjustVolume" ->
                result.success(adjustVolume(call.argument<Boolean>("up") ?: true))

            "getRecentNotifications" -> result.success(NotificationCollectorService.snapshot())

            "startWakeWord" -> result.success(WakeWordService.start(context))
            "stopWakeWord" -> {
                WakeWordService.stop(context)
                result.success(true)
            }
            "isWakeWordRunning" -> result.success(WakeWordService.isRunning)

            "startOverlay" -> result.success(OverlayBubbleService.start(context))
            "stopOverlay" -> {
                OverlayBubbleService.stop(context)
                result.success(true)
            }
            "isOverlayRunning" -> result.success(OverlayBubbleService.isRunning)

            "getPendingWakeEvent" -> {
                val pending = pendingWake
                pendingWake = null
                result.success(pending)
            }

            else -> result.notImplemented()
        }
    }

    // ------------------------------------------------------------- status

    private fun isAccessibilityEnabled(): Boolean {
        if (BaseerAccessibilityService.instance != null) return true
        val enabled = Settings.Secure.getString(
            context.contentResolver,
            Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES,
        ) ?: return false
        val component = "${context.packageName}/${BaseerAccessibilityService::class.java.name}"
        return enabled.contains(component)
    }

    private fun isNotificationAccessEnabled(): Boolean {
        val enabled = Settings.Secure.getString(
            context.contentResolver,
            "enabled_notification_listeners",
        ) ?: return false
        return enabled.contains(context.packageName)
    }

    private fun isDeviceSecure(): Boolean {
        val keyguard = context.getSystemService(Context.KEYGUARD_SERVICE) as? KeyguardManager
            ?: return true
        // Assume secure when unknown: claiming "unlocked" wrongly would be the
        // worse failure for the settings guidance.
        return try {
            keyguard.isDeviceSecure
        } catch (_: Throwable) {
            true
        }
    }

    // ------------------------------------------------------------- intents

    private fun openIntent(action: String, uri: Uri? = null): Boolean {
        return try {
            val intent = Intent(action).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK
                if (uri != null) data = uri
            }
            activity.startActivity(intent)
            true
        } catch (e: Exception) {
            Log.w(TAG, "openIntent($action) failed: " + e.message)
            false
        }
    }

    private fun openOverlaySettings(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return false
        return openIntent(
            Settings.ACTION_MANAGE_OVERLAY_PERMISSION,
            Uri.parse("package:${context.packageName}"),
        )
    }

    private fun openBatterySettings(): Boolean {
        if (openIntent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS)) return true
        return openIntent(
            Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
            Uri.parse("package:${context.packageName}"),
        )
    }

    // -------------------------------------------------------- app launching

    /**
     * Resolves [name] — a package name, a Latin label, or an Arabic spoken
     * name — to a launchable app and starts it. Returns a small map Dart can
     * turn into a spoken confirmation, or ok=false when nothing matched.
     */
    @Suppress("DEPRECATION")
    private fun launchApp(name: String): Map<String, Any?> {
        val trimmed = name.trim()
        if (trimmed.isEmpty()) return mapOf("ok" to false)

        fun launch(packageName: String): Boolean {
            val intent = context.packageManager.getLaunchIntentForPackage(packageName)
                ?: return false
            intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            return try {
                context.startActivity(intent)
                true
            } catch (e: Exception) {
                Log.w(TAG, "launch($packageName) failed: " + e.message)
                false
            }
        }

        // Direct package name first ("com.whatsapp").
        if (trimmed.contains('.') && launch(trimmed)) {
            return mapOf("ok" to true, "packageName" to trimmed)
        }

        val pm = context.packageManager
        val launcher = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER)
        val apps = try {
            pm.queryIntentActivities(launcher, 0)
        } catch (_: Throwable) {
            emptyList()
        }
        val spoken = normalizeArabicText(trimmed)
        val exact = apps.firstOrNull {
            normalizeArabicText(it.loadLabel(pm).toString()) == spoken ||
                it.activityInfo.packageName.equals(trimmed, ignoreCase = true)
        }
        val partial = apps.firstOrNull {
            val label = normalizeArabicText(it.loadLabel(pm).toString())
            spoken.isNotEmpty() && (label.contains(spoken) || spoken.contains(label))
        }
        val match = exact ?: partial ?: return mapOf("ok" to false)
        val pkg = match.activityInfo.packageName
        return if (launch(pkg)) {
            mapOf(
                "ok" to true,
                "packageName" to pkg,
                "label" to match.loadLabel(pm).toString(),
            )
        } else {
            mapOf("ok" to false)
        }
    }

    // ------------------------------------------------------------- settings

    /**
     * Returns "done" | "opened_settings" | "unsupported" | "failed".
     * Wi-Fi and airplane mode cannot be toggled by apps since Android 10/12,
     * so those open the system panel and say so honestly instead of lying.
     */
    @Suppress("DEPRECATION")
    private fun setSetting(setting: String, enabled: Boolean): String {
        return when (setting) {
            "torch" -> if (setTorch(enabled)) "done" else "failed"
            "volumeUp" -> if (adjustVolume(true)) "done" else "failed"
            "volumeDown" -> if (adjustVolume(false)) "done" else "failed"
            "wifi" -> {
                openIntent(Settings.ACTION_WIFI_SETTINGS)
                "opened_settings"
            }
            "airplane" -> {
                openIntent(Settings.ACTION_AIRPLANE_MODE_SETTINGS)
                "opened_settings"
            }
            "bluetooth" -> {
                val adapter = BluetoothAdapter.getDefaultAdapter()
                    ?: return "unsupported"
                try {
                    if (enabled) adapter.enable() else adapter.disable()
                    "done"
                } catch (e: SecurityException) {
                    Log.w(TAG, "bluetooth toggle denied: " + e.message)
                    "failed"
                } catch (e: Exception) {
                    Log.w(TAG, "bluetooth toggle failed: " + e.message)
                    "failed"
                }
            }
            else -> "unsupported"
        }
    }

    fun setTorch(on: Boolean): Boolean {
        return try {
            val manager = context.getSystemService(Context.CAMERA_SERVICE) as? CameraManager
                ?: return false
            val cameraId = manager.cameraIdList.firstOrNull { id ->
                val hasFlash = manager.getCameraCharacteristics(id)
                    .get(CameraCharacteristics.FLASH_INFO_AVAILABLE) == true
                hasFlash
            } ?: return false
            manager.setTorchMode(cameraId, on)
            true
        } catch (e: Exception) {
            Log.w(TAG, "setTorch failed: " + e.message)
            false
        }
    }

    fun adjustVolume(up: Boolean): Boolean {
        return try {
            val audio = context.getSystemService(Context.AUDIO_SERVICE) as? AudioManager
                ?: return false
            audio.adjustStreamVolume(
                AudioManager.STREAM_MUSIC,
                if (up) AudioManager.ADJUST_RAISE else AudioManager.ADJUST_LOWER,
                AudioManager.FLAG_SHOW_UI,
            )
            true
        } catch (e: Exception) {
            Log.w(TAG, "adjustVolume failed: " + e.message)
            false
        }
    }
}
