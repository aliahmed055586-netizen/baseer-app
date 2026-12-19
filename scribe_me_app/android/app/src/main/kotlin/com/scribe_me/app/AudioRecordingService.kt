package com.scribe_me.app

import android.Manifest
import android.app.Notification
import android.app.PendingIntent
import android.app.KeyguardManager
import android.content.BroadcastReceiver
import android.content.IntentFilter
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.MethodChannel
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.util.Log
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat

/**
 * Foreground service that keeps the microphone alive while a Live Assist session
 * is publishing audio.
 *
 * Declared with `android:foregroundServiceType="microphone"`; on Android 14+
 * `startForeground` is called with the typed overload so the OS accepts the mic
 * while the UI is backgrounded.
 *
 * Starting a `microphone` foreground service **without RECORD_AUDIO** throws a
 * SecurityException from inside the service, which takes the whole process down.
 * The permission is therefore checked before the start, and the outcome is
 * reported to Dart through [start] and [lastError] instead of crashing.
 */
class AudioRecordingService : Service() {

    companion object {
        private const val TAG = "AudioRecordingService"
        const val CHANNEL_ID = "audio_recording_channel"
        const val NOTIFICATION_ID = 1002
        var channel: MethodChannel? = null
        fun usable(context: Context) = isRunning && hasMicrophonePermission(context) &&
            context.getSystemService(KeyguardManager::class.java)?.isDeviceLocked == false


        @Volatile
        var isRunning: Boolean = false
            private set

        /** Null after a successful start, otherwise why the service did not start. */
        @Volatile
        var lastError: String? = null
            private set

        fun hasMicrophonePermission(context: Context): Boolean =
            ContextCompat.checkSelfPermission(context, Manifest.permission.RECORD_AUDIO) ==
                PackageManager.PERMISSION_GRANTED

        /** @return true when the service was accepted for start; see [lastError] otherwise. */
        fun start(context: Context): Boolean {
            if (!hasMicrophonePermission(context)) {
                lastError = "permission_denied"
                Log.w(TAG, "RECORD_AUDIO not granted - microphone service not started")
                return false
            }
            lastError = null
            return try {
                ContextCompat.startForegroundService(
                    context,
                    Intent(context, AudioRecordingService::class.java),
                )
                true
            } catch (e: Exception) {
                lastError = e.javaClass.simpleName
                Log.w(TAG, "startForegroundService failed: " + e.message)
                false
            }
        }

        fun stop(context: Context) {
            isRunning = false
            WhatsAppAssist.connected?.cancel()
            context.stopService(Intent(context, AudioRecordingService::class.java))
        }
    }

    private val timer = Handler(Looper.getMainLooper())
    private val screenOff = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) = stop(context)
    }
    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        createNotificationChannel()
        ContextCompat.registerReceiver(this, screenOff, IntentFilter(Intent.ACTION_SCREEN_OFF), ContextCompat.RECEIVER_NOT_EXPORTED)
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == "end" || channel == null) {
            stop(this)
            return START_NOT_STICKY
        }
        if (!hasMicrophonePermission(this)) {
            lastError = "permission_denied"
            Log.w(TAG, "stopping: RECORD_AUDIO missing")
            stopSelf()
            return START_NOT_STICKY
        }
        return try {
            val manager = getSystemService(NOTIFICATION_SERVICE) as NotificationManager
            check(manager.areNotificationsEnabled() && manager.getNotificationChannel(CHANNEL_ID)?.importance != NotificationManager.IMPORTANCE_NONE)
            val notification = createNotification()
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                startForeground(
                    NOTIFICATION_ID,
                    notification,
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE,
                )
            } else {
                startForeground(NOTIFICATION_ID, notification)
            }
            isRunning = true
            lastError = null
            Log.d(TAG, "microphone foreground service started (SDK " + Build.VERSION.SDK_INT + ")")
            timer.postDelayed({ stop(this) }, 10 * 60_000L)
            START_NOT_STICKY
        } catch (e: Exception) {
            // Never let a rejected start take the process down: report and stop.
            lastError = e.javaClass.simpleName
            Log.w(TAG, "startForeground rejected: " + e.message)
            stopSelf()
            START_NOT_STICKY
        }
    }

    override fun onDestroy() {
        isRunning = false
        timer.removeCallbacksAndMessages(null)
        runCatching { unregisterReceiver(screenOff) }
        WhatsAppAssist.connected?.cancel()
        channel?.invokeMethod("ended", null)
        super.onDestroy()
    }

    private fun createNotificationChannel() {
        val channel = NotificationChannel(
            CHANNEL_ID,
            "Audio Recording",
            NotificationManager.IMPORTANCE_LOW,
        ).apply {
            description = "Recording audio during a live assist session"
            setShowBadge(false)
        }
        val manager = getSystemService(NOTIFICATION_SERVICE) as NotificationManager
        manager.createNotificationChannel(channel)
    }

    private fun createNotification(): Notification =
        NotificationCompat.Builder(this, CHANNEL_ID)
            .setContentTitle("Baseer • المساعد بيسمعك")
            .setContentText("الميكروفون شغّال • الجلسة لحد ١٠ دقايق")
            .setSmallIcon(android.R.drawable.ic_btn_speak_now)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE)
            .addAction(android.R.drawable.ic_delete, "إيقاف المساعد", PendingIntent.getService(this, 5,
                Intent(this, AudioRecordingService::class.java).setAction("end"), PendingIntent.FLAG_IMMUTABLE))
            .setDeleteIntent(PendingIntent.getService(this, 5, Intent(this, AudioRecordingService::class.java).setAction("end"), PendingIntent.FLAG_IMMUTABLE))
            .setOngoing(true)
            .build()
}
