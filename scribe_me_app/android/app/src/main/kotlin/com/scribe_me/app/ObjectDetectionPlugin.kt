package com.scribe_me.app

import android.app.Activity
import android.content.Context
import android.net.Uri
import android.util.Log
import com.google.android.gms.tasks.Tasks
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.objects.ObjectDetection
import com.google.mlkit.vision.objects.defaults.ObjectDetectorOptions
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

/**
 * On-device object detection bridge:
 *   MethodChannel `com.scribe_me.object_detection`
 *     detect { path } -> [{label, confidence, left, top, right, bottom}] (0..1)
 *
 * This is the fast tier of live description: ML Kit runs entirely on the
 * phone (bundled model, ~15-30 fps capable in stream mode), so the *position*
 * and *size* of each detected object are known instantly — from which Dart
 * derives direction ("على شمالك") and an approximate distance, then speaks
 * right away while the cloud vision model composes the rich sentence.
 *
 * Coordinates are relative to the image (0..1) so Dart never needs to know
 * the frame size. Detection runs on a background executor; the reply is
 * posted back on the platform thread as MethodChannel requires.
 */
class ObjectDetectionPlugin(
    private val context: Context,
    private val activity: Activity,
) {

    companion object {
        private const val TAG = "ObjectDetectionPlugin"
        const val METHOD_CHANNEL = "com.scribe_me.object_detection"

        @Volatile
        private var instanceRef: ObjectDetectionPlugin? = null

        fun getInstance(context: Context, activity: Activity): ObjectDetectionPlugin =
            instanceRef ?: ObjectDetectionPlugin(context, activity).also { instanceRef = it }
    }

    private val executor = Executors.newSingleThreadExecutor()

    private val detector by lazy {
        val options = ObjectDetectorOptions.Builder()
            .setDetectorMode(ObjectDetectorOptions.STREAM_MODE)
            .enableMultipleObjects()
            .enableClassification()
            .build()
        ObjectDetection.getClient(options)
    }

    fun setupChannels(flutterEngine: FlutterEngine) {
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        MethodChannel(messenger, METHOD_CHANNEL).setMethodCallHandler { call, result ->
            handleMethod(call, result)
        }
    }

    private fun handleMethod(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "detect" -> {
                val path = call.argument<String>("path") ?: ""
                if (path.isEmpty() || !File(path).exists()) {
                    result.success(emptyList<Map<String, Any?>>())
                    return
                }
                executor.execute {
                    try {
                        val image = InputImage.fromFilePath(context, Uri.fromFile(File(path)))
                        val task = detector.process(image)
                        val detected =
                            Tasks.await(task, 20, TimeUnit.SECONDS)
                        val width = image.width.toFloat().coerceAtLeast(1f)
                        val height = image.height.toFloat().coerceAtLeast(1f)
                        val out = detected.mapNotNull { obj ->
                            val category = obj.labels.maxByOrNull { it.confidence }
                                ?: return@mapNotNull null
                            val box = obj.boundingBox
                            mapOf(
                                "label" to category.text,
                                "confidence" to category.confidence.toDouble(),
                                "left" to (box.left / width).toDouble(),
                                "top" to (box.top / height).toDouble(),
                                "right" to (box.right / width).toDouble(),
                                "bottom" to (box.bottom / height).toDouble(),
                            )
                        }
                        activity.runOnUiThread { result.success(out) }
                    } catch (e: Exception) {
                        Log.w(TAG, "detect failed: " + e.message)
                        activity.runOnUiThread {
                            result.success(emptyList<Map<String, Any?>>())
                        }
                    }
                }
            }
            else -> result.notImplemented()
        }
    }
}
