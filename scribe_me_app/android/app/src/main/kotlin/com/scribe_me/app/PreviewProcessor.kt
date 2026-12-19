package com.scribe_me.app

import android.graphics.ImageFormat
import android.graphics.Rect
import android.graphics.YuvImage
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.objects.ObjectDetection
import com.google.mlkit.vision.objects.ObjectDetector
import com.google.mlkit.vision.objects.defaults.ObjectDetectorOptions
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicInteger

/** No disk I/O. The detector and JPEG encoder never run on the Android UI thread. */
internal class PreviewProcessor(messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "baseer/preview")
    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private val epoch = AtomicInteger()
    // Accessed only on the main thread.
    private var detector: ObjectDetector? = null
    private var track = CenterTrack()

    init {
        channel.setMethodCallHandler { call, result ->
            if (call.method == "clearTracker") {
                track = CenterTrack()
                result.success(null)
            } else if (call.method == "reset") {
                reset()
                result.success(null)
            } else if (call.method == "jpeg" || call.method == "detect") {
                val id = epoch.get()
                val tracker = track
                val started = SystemClock.elapsedRealtime()
                worker.execute {
                    try {
                        val detect = call.method == "detect"
                        val detail = call.argument<Boolean>("detail") == true
                        val walking = call.argument<Boolean>("walking") == true
                        val planes = call.argument<List<Map<String, Any>>>("planes")!!.map {
                            PreviewPixels.Plane(it["bytes"] as ByteArray, it["row"] as Int, it["stride"] as Int)
                        }
                        val frame = PreviewPixels.pack(call.argument<Int>("width")!!,
                            call.argument<Int>("height")!!, planes, call.argument<Int>("rotation")!!,
                            if (detect) 480 else if (detail) 1280 else if (walking) 512 else 640)
                        if (detect) {
                            main.post {
                                if (tracker !== track) result.success(false)
                                else detectObject(frame, id, started, result)
                            }
                        } else {
                            val image = YuvImage(frame.bytes, ImageFormat.NV21, frame.width, frame.height, null)
                            val stream = ByteArrayOutputStream()
                            check(image.compressToJpeg(Rect(0, 0, frame.width, frame.height),
                                if (detail) 90 else if (walking) 70 else 76, stream))
                            val bytes = stream.toByteArray()
                            main.post { result.success(if (epoch.get() == id) bytes else null) }
                        }
                    } catch (_: Exception) {
                        main.post { result.error("invalid_preview", null, null) }
                    }
                }
            } else result.notImplemented()
        }
    }

    private fun detectObject(frame: PreviewPixels.Frame, id: Int, started: Long, result: MethodChannel.Result) {
        if (epoch.get() != id) { result.success(false); return }
        try {
            val client = detector ?: ObjectDetection.getClient(ObjectDetectorOptions.Builder()
                .setDetectorMode(ObjectDetectorOptions.STREAM_MODE).build()).also { detector = it }
            val input = InputImage.fromByteArray(frame.bytes, frame.width, frame.height, 0, InputImage.IMAGE_FORMAT_NV21)
            val tracker = track
            client.process(input).addOnCompleteListener { task ->
                if (tracker !== track || epoch.get() != id || SystemClock.elapsedRealtime() - started > 450) {
                    result.success(false)
                } else if (!task.isSuccessful) {
                    result.error("detector_unavailable", null, null)
                } else {
                    val candidate = task.result.firstOrNull {
                        val b = it.boundingBox
                        b.contains(frame.width / 2, frame.height / 2) &&
                            b.width() * b.height() >= 0.28 * frame.width * frame.height
                    }
                    result.success(track.observe(candidate?.trackingId, started))
                }
            }
        } catch (_: Exception) { result.error("detector_unavailable", null, null) }
    }

    private fun reset() {
        epoch.incrementAndGet()
        track = CenterTrack()
        detector?.close()
        detector = null
    }

    fun dispose() {
        channel.setMethodCallHandler(null)
        reset()
        worker.shutdown()
    }
}
