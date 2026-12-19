package com.scribe_me.app

import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.graphics.PixelFormat
import android.graphics.drawable.GradientDrawable
import android.os.Build
import android.provider.Settings
import android.view.Gravity
import android.view.MotionEvent
import android.view.WindowManager
import android.widget.TextView
import androidx.core.content.ContextCompat

/**
 * Floating "بصير" bubble drawn over other apps (needs the draw-over-apps
 * permission). Tap it from anywhere — WhatsApp, settings, the home screen —
 * and Baseer comes forward; this is the touch twin of the wake word for
 * moments when speaking aloud is not an option (a meeting, a quiet room).
 *
 * Dragging moves the bubble; a short tap opens the app. The bubble is a plain
 * TextView with a circular background — deliberately dependency-free.
 */
class OverlayBubbleService : android.app.Service() {

    companion object {
        @Volatile
        var isRunning: Boolean = false
            private set

        fun canDrawOverlays(context: Context): Boolean =
            Build.VERSION.SDK_INT < Build.VERSION_CODES.M ||
                Settings.canDrawOverlays(context)

        fun start(context: Context): Boolean {
            if (!canDrawOverlays(context)) return false
            return try {
                ContextCompat.startForegroundService(
                    context,
                    Intent(context, OverlayBubbleService::class.java),
                )
                true
            } catch (_: Exception) {
                false
            }
        }

        fun stop(context: Context) {
            context.stopService(Intent(context, OverlayBubbleService::class.java))
        }
    }

    private var windowManager: WindowManager? = null
    private var bubble: TextView? = null
    private var params: WindowManager.LayoutParams? = null

    override fun onBind(intent: Intent?): android.os.IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (bubble != null) return START_STICKY
        if (!canDrawOverlays(this)) {
            stopSelf()
            return START_NOT_STICKY
        }
        return try {
            startBubble()
            START_STICKY
        } catch (_: Exception) {
            stopSelf()
            START_NOT_STICKY
        }
    }

    private fun startBubble() {
        val manager = getSystemService(WINDOW_SERVICE) as WindowManager
        windowManager = manager
        val sizePx = (58 * resources.displayMetrics.density).toInt()

        val view = TextView(this).apply {
            text = "بصير"
            textSize = 15f
            gravity = Gravity.CENTER
            setTextColor(Color.WHITE)
            background = GradientDrawable().apply {
                shape = GradientDrawable.OVAL
                setColor(Color.parseColor("#1565C0"))
            }
        }

        val layoutParams = WindowManager.LayoutParams(
            sizePx,
            sizePx,
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY
            } else {
                @Suppress("DEPRECATION")
                WindowManager.LayoutParams.TYPE_PHONE
            },
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE,
            PixelFormat.TRANSLUCENT,
        ).apply {
            gravity = Gravity.TOP or Gravity.START
            x = (16 * resources.displayMetrics.density).toInt()
            y = (120 * resources.displayMetrics.density).toInt()
        }
        params = layoutParams

        var initialX = 0
        var initialY = 0
        var startRawX = 0f
        var startRawY = 0f
        var downAt = 0L
        view.setOnTouchListener { _, event ->
            when (event.action) {
                MotionEvent.ACTION_DOWN -> {
                    initialX = layoutParams.x
                    initialY = layoutParams.y
                    startRawX = event.rawX
                    startRawY = event.rawY
                    downAt = System.currentTimeMillis()
                    true
                }
                MotionEvent.ACTION_MOVE -> {
                    layoutParams.x = initialX + (event.rawX - startRawX).toInt()
                    layoutParams.y = initialY + (event.rawY - startRawY).toInt()
                    try {
                        manager.updateViewLayout(view, layoutParams)
                    } catch (_: Throwable) {
                    }
                    true
                }
                MotionEvent.ACTION_UP -> {
                    val moved = kotlin.math.abs(event.rawX - startRawX) +
                        kotlin.math.abs(event.rawY - startRawY)
                    val quick = System.currentTimeMillis() - downAt < 450
                    if (moved < 24f && quick) openApp()
                    true
                }
                else -> false
            }
        }

        // Foreground notification keeps the service (and bubble) alive.
        val channelId = "baseer_overlay"
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = android.app.NotificationChannel(
                channelId,
                "بصير — الفقاعة العائمة",
                android.app.NotificationManager.IMPORTANCE_MIN,
            )
            (getSystemService(NOTIFICATION_SERVICE) as android.app.NotificationManager)
                .createNotificationChannel(channel)
        }
        val notification = androidx.core.app.NotificationCompat.Builder(this, channelId)
            .setContentTitle("فقاعة بصير شغالة")
            .setContentText("المس الفقاعة في أي وقت عشان ترجع لبصير")
            .setSmallIcon(android.R.drawable.ic_btn_speak_now)
            .setPriority(androidx.core.app.NotificationCompat.PRIORITY_MIN)
            .setOngoing(true)
            .build()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            startForeground(
                1008,
                notification,
                android.content.pm.ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE,
            )
        } else {
            startForeground(1008, notification)
        }

        manager.addView(view, layoutParams)
        bubble = view
        isRunning = true
    }

    private fun openApp() {
        DeviceControlPlugin.emitWake("overlay_open")
        val launch = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                Intent.FLAG_ACTIVITY_CLEAR_TOP or
                Intent.FLAG_ACTIVITY_SINGLE_TOP
        }
        try {
            startActivity(launch)
        } catch (_: Throwable) {
        }
    }

    override fun onDestroy() {
        bubble?.let { view ->
            try {
                windowManager?.removeView(view)
            } catch (_: Throwable) {
            }
        }
        bubble = null
        isRunning = false
        super.onDestroy()
    }
}
