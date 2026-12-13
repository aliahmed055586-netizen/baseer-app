package com.scribe_me.app

import android.app.*
import android.content.*
import android.content.pm.ServiceInfo
import android.graphics.Bitmap
import android.graphics.PixelFormat
import android.hardware.display.DisplayManager
import android.hardware.display.VirtualDisplay
import android.media.ImageReader
import android.media.projection.MediaProjection
import android.media.projection.MediaProjectionManager
import android.os.*
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.util.concurrent.Executors
import kotlin.math.abs
import kotlin.math.max

/** User-authorized, bounded projection. No storage, no accessibility privileges,
 * no microphone. Consent tokens are one-shot and never survive a restart. */
class ScreenCaptureService : Service() {
    companion object {
        private const val CHANNEL = "baseer_screen_description"
        private const val ID = 1001
        private const val READ = "read"
        private const val STOP = "stop"
        var channel: MethodChannel? = null
        var hostVisible = true
        private var instance: ScreenCaptureService? = null
        private var consent: Intent? = null
        private var auto = false
        val isRunning get() = instance?.projection != null
        var lastError: String? = null
            private set

        fun start(context: Context, data: Intent, automatic: Boolean) {
            if (instance != null || consent != null) return
            consent = data
            auto = automatic
            lastError = null
            try {
                ContextCompat.startForegroundService(context, Intent(context, ScreenCaptureService::class.java))
            } catch (e: Exception) {
                consent = null
                lastError = e.javaClass.simpleName
                channel?.invokeMethod("ended", true)
            }
        }
        fun describeNow(): Boolean {
            val service = instance ?: return false
            if (hostVisible || service.busy || !service.allowed()) return false
            service.capture(true)
            return true
        }
        fun stop(context: Context) {
            consent = null
            instance?.finishSession()
            context.stopService(Intent(context, ScreenCaptureService::class.java))
        }
    }

    private val main = Handler(Looper.getMainLooper())
    private val worker = Executors.newSingleThreadExecutor()
    private var projection: MediaProjection? = null
    private var display: VirtualDisplay? = null
    private var reader: ImageReader? = null
    private var width = 1
    private var height = 1
    private var closed = false
    private var busy = false
    private var automatic = false
    private var previous: IntArray? = null
    private var failures = 0
    private val locked = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) = finishSession()
    }
    private val callback = object : MediaProjection.Callback() {
        override fun onStop() = finishSession()
    }
    private val notifications get() = checkNotNull(getSystemService(NotificationManager::class.java))
    private fun allowed() = !closed && channel != null &&
        checkNotNull(getSystemService(PowerManager::class.java)).isInteractive &&
        !checkNotNull(getSystemService(KeyguardManager::class.java)).isDeviceLocked &&
        notifications.areNotificationsEnabled() &&
        notifications.getNotificationChannel(CHANNEL)?.importance != NotificationManager.IMPORTANCE_NONE

    override fun onBind(intent: Intent?): IBinder? = null
    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == STOP || closed) {
            finishSession()
            return START_NOT_STICKY
        }
        if (intent?.action == READ) {
            if (!isRunning) finishSession() else if (!busy) {
                busy = true
                status("اقفل لوحة الإشعارات. هالتقط الشاشة بعد ٣ ثواني.")
                main.postDelayed({ busy = false; capture(true) }, 3000)
            }
            return START_NOT_STICKY
        }
        val data = consent
        consent = null
        if (data == null || projection != null) {
            finishSession()
            return START_NOT_STICKY
        }
        instance = this
        automatic = auto
        try {
            notifications.createNotificationChannel(NotificationChannel(CHANNEL,
                "وصف الشاشة", NotificationManager.IMPORTANCE_LOW))
            check(allowed())
            startForeground(ID, notification(defaultText()), ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION)
            val session = checkNotNull(checkNotNull(getSystemService(MediaProjectionManager::class.java))
                .getMediaProjection(Activity.RESULT_OK, data))
            projection = session
            session.registerCallback(callback, main)
            ContextCompat.registerReceiver(this, locked, IntentFilter(Intent.ACTION_SCREEN_OFF),
                ContextCompat.RECEIVER_NOT_EXPORTED)
            val metrics = resources.displayMetrics
            val scale = minOf(1.0, 1280.0 / max(metrics.widthPixels, metrics.heightPixels))
            width = (metrics.widthPixels * scale).toInt().coerceAtLeast(1)
            height = (metrics.heightPixels * scale).toInt().coerceAtLeast(1)
            display = checkNotNull(session.createVirtualDisplay("Baseer", width, height,
                metrics.densityDpi, DisplayManager.VIRTUAL_DISPLAY_FLAG_AUTO_MIRROR,
                null, null, main))
            channel?.invokeMethod("started", automatic)
            main.postDelayed({ finishSession() }, 10 * 60_000L)
            main.postDelayed(object : Runnable {
                override fun run() {
                    if (!allowed()) { finishSession(); return }
                    if (automatic && !busy && !hostVisible) capture(false)
                    if (!closed) main.postDelayed(this, 6000)
                }
            }, 4500)
        } catch (e: Exception) {
            lastError = e.javaClass.simpleName
            finishSession(true)
        }
        return START_NOT_STICKY
    }

    private fun capture(manual: Boolean) {
        if (!allowed()) { finishSession(); return }
        if (hostVisible || busy) { status(defaultText()); return }
        // Keep the projection surface detached between requests. Otherwise the
        // buffer queue can fill with old frames (including the consent UI).
        // Reuse the one virtual display permitted by the projection token.
        busy = true
        try {
            val frames = ImageReader.newInstance(width, height, PixelFormat.RGBA_8888, 2)
            reader = frames
            frames.setOnImageAvailableListener({ source ->
                if (closed || source !== reader) return@setOnImageAvailableListener
                source.setOnImageAvailableListener(null, null)
                reader = null
                runCatching { display?.surface = null }
                if (!allowed() || hostVisible) {
                    source.close()
                    busy = false
                    return@setOnImageAvailableListener
                }
                encode(source, manual)
            }, main)
            display?.surface = frames.surface
            main.postDelayed({
                if (reader === frames) {
                    reader = null
                    runCatching { display?.surface = null }
                    frames.close()
                    busy = false
                    if (manual) status("الشاشة مش متاحة للوصف.")
                }
            }, 2000)
        } catch (_: Exception) { finishSession(true) }
    }

    private fun encode(frames: ImageReader, manual: Boolean) {
        val baseline = previous
        worker.execute {
            val result = runCatching {
                frames.acquireLatestImage()?.use { image ->
                    val plane = image.planes.first()
                    val stride = plane.rowStride / plane.pixelStride
                    val raw = Bitmap.createBitmap(stride, image.height, Bitmap.Config.ARGB_8888)
                    raw.copyPixelsFromBuffer(plane.buffer)
                    val bitmap = Bitmap.createBitmap(raw, 0, 0, image.width, image.height)
                    if (raw !== bitmap) raw.recycle()
                    try {
                        val thumb = Bitmap.createScaledBitmap(bitmap, 32, 48, true)
                        val pixels = IntArray(32 * 48)
                        thumb.getPixels(pixels, 0, 32, 0, 0, 32, 48)
                        if (thumb !== bitmap) thumb.recycle()
                        if (pixels.all { (it and 0xffffff) == 0 }) return@use null
                        if (!manual && baseline != null && pixels.indices.count { i ->
                            val a = pixels[i]; val b = baseline[i]
                            abs((a and 255) - (b and 255)) + abs((a shr 8 and 255) - (b shr 8 and 255)) +
                                abs((a shr 16 and 255) - (b shr 16 and 255)) > 54
                        } < 32) return@use null
                        val bytes = ByteArrayOutputStream()
                        check(bitmap.compress(Bitmap.CompressFormat.JPEG, 80, bytes))
                        Pair(pixels, bytes.toByteArray())
                    } finally { bitmap.recycle() }
                }
            }.getOrNull()
            frames.close()
            main.post {
                if (!allowed()) { finishSession(); return@post }
                if (result == null || hostVisible) {
                    busy = false
                    if (manual) status("مفيش لقطة متاحة. اقفل الإشعارات وجرّب تاني.")
                    return@post
                }
                status("بوصف الشاشة…")
                channel?.invokeMethod("frame", result.second, object : MethodChannel.Result {
                    override fun success(value: Any?) {
                        if (closed) return
                        busy = false
                        if (value == true) {
                            previous = result.first
                            failures = 0
                            status(defaultText())
                        } else if (++failures >= 3) finishSession(true)
                        else status("الوصف مش متاح. راجع الاتصال والباقة.")
                    }
                    override fun error(code: String, message: String?, details: Any?) = finishSession(true)
                    override fun notImplemented() = finishSession(true)
                })
            }
        }
    }

    private fun defaultText() = if (automatic) "تلقائي عند التغيير • إيقاف بعد ١٠ دقايق" else "عند الطلب • اقفل الإشعارات بعد الضغط"
    private fun status(text: String) {
        if (!closed) notifications.notify(ID, notification(text))
    }
    private fun action(name: String) = PendingIntent.getService(this, 0,
        Intent(this, ScreenCaptureService::class.java).setAction(name),
        PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
    private fun notification(text: String) = NotificationCompat.Builder(this, CHANNEL)
        .setContentTitle("Baseer • مشاركة الشاشة شغّالة")
        .setContentText(text).setSmallIcon(android.R.drawable.ic_menu_view)
        .setOnlyAlertOnce(true).setOngoing(true).setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
        .setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE)
        .addAction(android.R.drawable.ic_menu_view, "اوصف دلوقتي", action(READ))
        .addAction(android.R.drawable.ic_delete, "إيقاف", action(STOP))
        .setDeleteIntent(action(STOP)).build()

    private fun finishSession(failed: Boolean = false) {
        if (closed) return
        closed = true
        main.removeCallbacksAndMessages(null)
        runCatching { unregisterReceiver(locked) }
        runCatching { display?.release() }
        runCatching { projection?.unregisterCallback(callback); projection?.stop() }
        projection = null
        worker.shutdown()
        reader?.close()
        previous = null
        if (instance === this) {
            instance = null
            channel?.invokeMethod("ended", failed)
        }
        stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelf()
    }
    override fun onTaskRemoved(rootIntent: Intent?) = finishSession()
    override fun onDestroy() { finishSession(); super.onDestroy() }
}
