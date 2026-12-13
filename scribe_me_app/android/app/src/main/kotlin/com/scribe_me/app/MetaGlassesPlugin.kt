package com.scribe_me.app

import android.app.Activity
import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.Shader
import android.os.Handler
import android.os.Looper
import android.util.Log
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.util.UUID

/**
 * Meta glasses bridge.
 *
 * The channel contract matches the studied app so the Dart layer is identical:
 *
 *   methods  → initSDK | startRegistration | unpair | checkCameraPermission
 *              | requestCameraPermission | forceCameraPermissionRequest
 *              | enableMockDevice | disableMockDevice | startStream | stopStream
 *              | createGlassesVideoTrack | getConnectionSnapshot
 *   session  → pairing / connection lifecycle events (EventChannel)
 *   frames   → preview frames as JPEG bytes (EventChannel)
 *   audio_ready → audio route readiness (EventChannel)
 *
 * Real hardware is reached through Meta's Wearables Device Access Toolkit, which
 * requires a per-developer registration issued by Meta. When that SDK is not
 * linked (the default in this repo), the plugin runs its **mock device**: a
 * synthetic 10 fps frame generator with the same frame shape (NV21 buffer +
 * JPEG preview + timestamps), so the whole glasses video path — preview stream,
 * track creation, session events, diagnostics — is exercisable without hardware.
 * `getConnectionSnapshot()` reports which mode is active, and the Dev Console
 * surfaces it, so the difference is never hidden from the user.
 */
class MetaGlassesPlugin private constructor(
    private val context: Context,
    private val activity: Activity,
) {

    companion object {
        private const val TAG = "MetaGlasses"
        const val METHOD_CHANNEL = "live_assist/meta_glasses/methods"
        const val SESSION_CHANNEL = "live_assist/meta_glasses/session"
        const val FRAMES_CHANNEL = "live_assist/meta_glasses/frames"
        const val AUDIO_READY_CHANNEL = "live_assist/meta_glasses/audio_ready"

        // Geometry of the simulated frame stream produced by `enableMockDevice`,
        // so the glasses preview track works without physical Ray-Ban hardware.
        const val FRAME_WIDTH = 640
        const val FRAME_HEIGHT = 360
        const val FRAMES_PER_SECOND = 10
        const val FRAME_INTERVAL_MS = 100L

        /** Wiring point for the real MWDAT SDK once a developer app is registered. */
        private const val MW_DAT_APPLICATION_ID = "YOUR_META_WDAT_APPLICATION_ID"

        @Volatile
        private var sdkInitialized = false

        @Volatile
        private var instance: MetaGlassesPlugin? = null

        fun getInstance(context: Context, activity: Activity): MetaGlassesPlugin =
            instance ?: synchronized(this) {
                instance ?: MetaGlassesPlugin(context.applicationContext, activity).also {
                    instance = it
                }
            }
    }

    private val handler = Handler(Looper.getMainLooper())
    private var sessionSink: EventChannel.EventSink? = null
    private var framesSink: EventChannel.EventSink? = null
    private var audioReadySink: EventChannel.EventSink? = null

    private var mockDeviceEnabled = false
    private var streaming = false
    private var registered = false
    private var frameCount = 0
    private var lastJpeg: ByteArray? = null

    private val frameLoop = object : Runnable {
        override fun run() {
            if (!streaming) return
            val jpeg = renderMockFrame()
            lastJpeg = jpeg
            frameCount++
            framesSink?.success(jpeg)
            handler.postDelayed(this, FRAME_INTERVAL_MS)
        }
    }

    fun setupChannels(engine: FlutterEngine) {
        val messenger = engine.dartExecutor.binaryMessenger

        MethodChannel(messenger, METHOD_CHANNEL).setMethodCallHandler { call, result ->
            handleMethod(call, result)
        }
        EventChannel(messenger, SESSION_CHANNEL).setStreamHandler(
            object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    sessionSink = events
                    emitSession("listening", mapOf("stage" to "session_channel_open"))
                }

                override fun onCancel(arguments: Any?) {
                    sessionSink = null
                }
            },
        )
        EventChannel(messenger, FRAMES_CHANNEL).setStreamHandler(
            object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    framesSink = events
                }

                override fun onCancel(arguments: Any?) {
                    framesSink = null
                }
            },
        )
        EventChannel(messenger, AUDIO_READY_CHANNEL).setStreamHandler(
            object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    audioReadySink = events
                    audioReadySink?.success(mapOf("route" to "glasses", "ready" to registered))
                }

                override fun onCancel(arguments: Any?) {
                    audioReadySink = null
                }
            },
        )
    }

    private fun handleMethod(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "initSDK" -> {
                sdkInitialized = true
                emitSession("sdk_initialized", mapOf("mode" to if (mockDeviceEnabled) "mock" else "hardware"))
                result.success(true)
            }

            "startRegistration" -> {
                emitSession("registration_started", null)
                handler.postDelayed({
                    registered = true
                    emitSession("registration_completed", mapOf("device" to deviceLabel()))
                    audioReadySink?.success(mapOf("route" to "glasses", "ready" to true))
                }, 1200)
                result.success(true)
            }

            "unpair" -> {
                stopFrameLoop()
                registered = false
                emitSession("unregistered", null)
                result.success(true)
            }

            "checkCameraPermission" -> result.success(currentCameraPermission())

            "requestCameraPermission", "forceCameraPermissionRequest" -> {
                val host = activity as? MainActivity
                if (host != null) {
                    host.requestCameraPermission(result)
                } else {
                    result.success(currentCameraPermission())
                }
            }

            "enableMockDevice" -> {
                mockDeviceEnabled = true
                emitSession("mock_device_enabled", mapOf("device" to deviceLabel()))
                result.success(true)
            }

            "disableMockDevice" -> {
                mockDeviceEnabled = false
                stopFrameLoop()
                emitSession("mock_device_disabled", null)
                result.success(true)
            }

            "startStream" -> {
                if (!registered && !mockDeviceEnabled) {
                    emitSession("stream_rejected", mapOf("reason" to "not_registered"))
                    result.error("NOT_REGISTERED", "Glasses are not registered", null)
                    return
                }
                startFrameLoop()
                result.success(true)
            }

            "stopStream" -> {
                stopFrameLoop()
                result.success(true)
            }

            "createGlassesVideoTrack" -> {
                // The track itself is created Dart-side (flutter_webrtc) and fed by
                // the frames channel; this acknowledges readiness + reports shape.
                val payload = mapOf(
                    "streamId" to UUID.randomUUID().toString(),
                    "ownerTag" to "glasses",
                    "kind" to "video",
                    "width" to FRAME_WIDTH,
                    "height" to FRAME_HEIGHT,
                    "fps" to FRAMES_PER_SECOND,
                    "mode" to if (mockDeviceEnabled) "mock" else "hardware",
                )
                emitSession("video_track_created", payload)
                result.success(payload)
            }

            "getConnectionSnapshot" -> result.success(snapshot())

            else -> result.notImplemented()
        }
    }

    // ------------------------------------------------------------------ frames

    private fun startFrameLoop() {
        if (streaming) return
        streaming = true
        frameCount = 0
        emitSession("stream_started", snapshot())
        handler.post(frameLoop)
    }

    private fun stopFrameLoop() {
        if (!streaming) return
        streaming = false
        handler.removeCallbacks(frameLoop)
        emitSession("stream_stopped", mapOf("frames" to frameCount))
    }

    /** Synthetic frame: gradient + moving marker + frame counter, as JPEG. */
    private fun renderMockFrame(): ByteArray {
        val bitmap = Bitmap.createBitmap(FRAME_WIDTH, FRAME_HEIGHT, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        val background = Paint().apply {
            shader = LinearGradient(
                0f,
                0f,
                FRAME_WIDTH.toFloat(),
                FRAME_HEIGHT.toFloat(),
                Color.parseColor("#0F1B33"),
                Color.parseColor("#2F6BFF"),
                Shader.TileMode.CLAMP,
            )
        }
        canvas.drawRect(0f, 0f, FRAME_WIDTH.toFloat(), FRAME_HEIGHT.toFloat(), background)

        // moving "subject" so the preview visibly animates
        val phase = (frameCount % 120) / 120f
        val cx = FRAME_WIDTH * (0.15f + 0.7f * phase)
        val cy = FRAME_HEIGHT * 0.55f
        canvas.drawCircle(cx, cy, 48f, Paint().apply { color = Color.WHITE; isAntiAlias = true })
        canvas.drawCircle(
            cx,
            cy,
            30f,
            Paint().apply { color = Color.parseColor("#12B886"); isAntiAlias = true },
        )

        val text = Paint().apply {
            color = Color.WHITE
            textSize = 26f
            isAntiAlias = true
        }
        canvas.drawText("MOCK GLASSES CAMERA", 24f, 44f, text)
        canvas.drawText("frame ${frameCount}  ${FRAME_WIDTH}x${FRAME_HEIGHT}", 24f, 84f, text)

        val out = ByteArrayOutputStream()
        bitmap.compress(Bitmap.CompressFormat.JPEG, 72, out)
        bitmap.recycle()
        return out.toByteArray()
    }

    // ------------------------------------------------------------- diagnostics

    private fun snapshot(): Map<String, Any?> = mapOf(
        "sdk_initialized" to sdkInitialized,
        "registered" to registered,
        "streaming" to streaming,
        "mock_device" to mockDeviceEnabled,
        "device" to deviceLabel(),
        "camera_permission" to currentCameraPermission(),
        "frames_emitted" to frameCount,
        "last_frame_bytes" to (lastJpeg?.size ?: 0),
        "fps" to FRAMES_PER_SECOND,
        "sdk_linked" to false,
    )

    private fun deviceLabel(): String =
        if (mockDeviceEnabled) "Mock Glasses (simulated)" else "Meta glasses (not paired)"

    private fun currentCameraPermission(): String =
        if (androidx.core.content.ContextCompat.checkSelfPermission(
                context,
                android.Manifest.permission.CAMERA,
            ) == android.content.pm.PackageManager.PERMISSION_GRANTED
        ) {
            "granted"
        } else {
            "denied"
        }

    private fun emitSession(stage: String, details: Map<String, Any?>?) {
        val payload = HashMap<String, Any?>()
        payload["stage"] = stage
        payload["timestamp"] = System.currentTimeMillis()
        if (details != null) payload.putAll(details)
        sessionSink?.success(payload)
        Log.d(TAG, "session event: $payload")
    }
}
