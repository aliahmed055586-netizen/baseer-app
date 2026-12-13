package com.scribe_me.app

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.util.Log
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat

/**
 * Foreground service holding the MediaProjection session while the screen is
 * being shared into a Live Assist session.
 *
 * `isRunning` is exposed so Dart can reconcile native state after a hot restart.
 *
 * On Android 14+ a `mediaProjection` foreground service may only start after the
 * user has granted a projection consent token, and `startForeground` throws a
 * SecurityException otherwise — from inside the service, which kills the process.
 * The start is therefore wrapped and reported through [start] / [lastError]; Dart
 * falls back to the simulated screen-share stream when the OS refuses.
 */
class ScreenCaptureService : Service() {

    companion object {
        private const val TAG = "ScreenCaptureService"
        const val CHANNEL_ID = "screen_capture_channel"
        const val NOTIFICATION_ID = 1001

        @Volatile
        var isRunning: Boolean = false
            private set

        /** Null after a successful start, otherwise why the service did not start. */
        @Volatile
        var lastError: String? = null
            private set

        /** @return true when the service was accepted for start; see [lastError] otherwise. */
        fun start(context: Context): Boolean {
            lastError = null
            return try {
                ContextCompat.startForegroundService(
                    context,
                    Intent(context, ScreenCaptureService::class.java),
                )
                true
            } catch (e: Exception) {
                lastError = e.javaClass.simpleName
                Log.w(TAG, "startForegroundService failed: " + e.message)
                false
            }
        }

        fun stop(context: Context) {
            context.stopService(Intent(context, ScreenCaptureService::class.java))
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        createNotificationChannel()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        return try {
            val notification = createNotification()
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                startForeground(
                    NOTIFICATION_ID,
                    notification,
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION,
                )
            } else {
                startForeground(NOTIFICATION_ID, notification)
            }
            isRunning = true
            lastError = null
            Log.d(TAG, "screen capture foreground service started (SDK " + Build.VERSION.SDK_INT + ")")
            START_STICKY
        } catch (e: Exception) {
            // No projection consent (or a rejected type): degrade instead of dying.
            lastError = e.javaClass.simpleName
            Log.w(TAG, "startForeground rejected: " + e.message)
            isRunning = false
            stopSelf()
            START_NOT_STICKY
        }
    }

    override fun onDestroy() {
        isRunning = false
        Log.d(TAG, "screen capture foreground service destroyed")
        super.onDestroy()
    }

    private fun createNotificationChannel() {
        val channel = NotificationChannel(
            CHANNEL_ID,
            "Screen Sharing",
            NotificationManager.IMPORTANCE_LOW,
        ).apply {
            description = "Sharing the screen with the assistant"
            setShowBadge(false)
        }
        val manager = getSystemService(NOTIFICATION_SERVICE) as NotificationManager
        manager.createNotificationChannel(channel)
    }

    private fun createNotification(): Notification =
        NotificationCompat.Builder(this, CHANNEL_ID)
            .setContentTitle("Screen share active")
            .setContentText("Describing what is on your screen")
            .setSmallIcon(android.R.drawable.ic_menu_view)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setOngoing(true)
            .build()
}
