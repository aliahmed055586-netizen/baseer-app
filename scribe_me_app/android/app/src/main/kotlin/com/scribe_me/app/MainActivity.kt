package com.scribe_me.app

import android.Manifest
import android.app.KeyguardManager
import android.content.Intent
import android.content.pm.PackageManager
import android.media.AudioManager
import android.media.audiofx.AcousticEchoCanceler
import android.media.audiofx.NoiseSuppressor
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.PowerManager
import android.provider.OpenableColumns
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream

/**
 * Single host activity. Owns every app-specific platform channel:
 *
 *  com.scribe_me.share/pdf      getSharedPdf
 *  com.scribe_me.share/pptx     getSharedPptx
 *  com.scribe_me.share/image    getSharedImages | getSharedImage | getSharedLinks
 *  com.scribe_me.aec            enableAEC | disableAEC | enableNoiseSuppressor | disableNoiseSuppressor
 *  com.scribe_me.screen_share   startService | stopService | isRunning
 *  com.scribe_me.audio_recording startAudioService | stopAudioService
 *  com.scribe_me.audio_routing  setSpeakerphoneOn | checkBluetoothHeadset | setBluetoothPreferred
 *
 * Meta glasses live in [MetaGlassesPlugin], attached from [configureFlutterEngine].
 */
class MainActivity : FlutterFragmentActivity() {

    companion object {
        private const val CHANNEL_PDF = "com.scribe_me.share/pdf"
        private const val CHANNEL_PPTX = "com.scribe_me.share/pptx"
        private const val CHANNEL_IMAGE = "com.scribe_me.share/image"
        private const val CHANNEL_AEC = "com.scribe_me.aec"
        private const val CHANNEL_SCREEN = "com.scribe_me.screen_share"
        private const val CHANNEL_AUDIO_SVC = "com.scribe_me.audio_recording"
        private const val CHANNEL_ROUTING = "com.scribe_me.audio_routing"

        /** PDF page rasteriser — distinct from CHANNEL_PDF, which carries shared files. */
        private const val CHANNEL_PDF_PAGES = "com.scribe_me.pdf"

        /** Native vibration for hazard/confirmation alerts. */
        private const val CHANNEL_VIBRATION = "com.scribe_me.vibration"
        private const val REQUEST_CAMERA = 4711
    }

    private var sharedPdfPath: String? = null
    private var sharedPptxPath: String? = null
    private val sharedImagePaths = mutableListOf<String>()
    private val sharedLinks = mutableListOf<String>()

    private var echoCanceler: AcousticEchoCanceler? = null
    private var noiseSuppressor: NoiseSuppressor? = null

    private val scoRouter: LegacyBluetoothScoRouter by lazy { LegacyBluetoothScoRouter(this) }

    private var pendingCameraResult: MethodChannel.Result? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        handleSendIntent(intent)
        handleWakeIntent(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        handleSendIntent(intent)
        handleWakeIntent(intent)
    }

    /**
     * Voice-open entry point: the wake-word service (and the bubble) launch
     * this activity with `baseer_open_live=true` to bring Baseer forward with
     * the screen off. We turn the screen on, show above the lock screen, and
     * dismiss the keyguard — which Android only honours when the device has
     * no secure credential (no PIN/password/pattern/biometric). With a secure
     * lock the dismiss is refused by the system and the user unlocks normally;
     * the pending `voice_unlock` event then still routes Dart to Live Assist.
     * Apps cannot bypass a secure credential, by design — this never tries.
     */
    private fun handleWakeIntent(intent: Intent?) {
        if (intent?.getBooleanExtra("baseer_open_live", false) != true) return
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
                setShowWhenLocked(true)
                setTurnScreenOn(true)
            }
            val keyguard = getSystemService(KeyguardManager::class.java)
            keyguard?.requestDismissKeyguard(
                this,
                object : KeyguardManager.KeyguardDismissCallback() {},
            )
            val power = getSystemService(POWER_SERVICE) as? PowerManager
            power?.newWakeLock(
                PowerManager.PARTIAL_WAKE_LOCK,
                "Baseer:WakeOpen",
            )?.apply {
                setReferenceCounted(false)
                acquire(15_000)
            }
        } catch (_: Throwable) {
            // Never let a wake failure take the activity down with it.
        }
        DeviceControlPlugin.emitWake("voice_unlock")
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger

        MethodChannel(messenger, CHANNEL_PDF).setMethodCallHandler { call, result ->
            when (call.method) {
                "getSharedPdf" -> {
                    val path = sharedPdfPath
                    sharedPdfPath = null
                    result.success(path)
                }
                else -> result.notImplemented()
            }
        }

        MethodChannel(messenger, CHANNEL_PPTX).setMethodCallHandler { call, result ->
            when (call.method) {
                "getSharedPptx" -> {
                    val path = sharedPptxPath
                    sharedPptxPath = null
                    result.success(path)
                }
                else -> result.notImplemented()
            }
        }

        MethodChannel(messenger, CHANNEL_IMAGE).setMethodCallHandler { call, result ->
            when (call.method) {
                "getSharedImages" -> {
                    val copy = ArrayList(sharedImagePaths)
                    sharedImagePaths.clear()
                    result.success(copy)
                }
                "getSharedImage" -> {
                    val first = sharedImagePaths.firstOrNull()
                    if (first != null) sharedImagePaths.removeAt(0)
                    result.success(first)
                }
                "getSharedLinks" -> {
                    val copy = ArrayList(sharedLinks)
                    sharedLinks.clear()
                    result.success(copy)
                }
                else -> result.notImplemented()
            }
        }

        MethodChannel(messenger, CHANNEL_PDF_PAGES).setMethodCallHandler { call, result ->
            when (call.method) {
                "renderPages" -> {
                    val path = call.argument<String>("path")
                    if (path.isNullOrBlank()) {
                        result.error("BAD_ARGS", "path is required", null)
                    } else {
                        // Renderer work off the platform thread: a 40-page document
                        // would otherwise stall the UI while it pages through.
                        Thread {
                            PdfRasterizer(cacheDir).render(
                                path = path,
                                maxDimension = call.argument<Int>("maxDimension") ?: 1600,
                                firstPage = call.argument<Int>("firstPage") ?: 0,
                                lastPage = call.argument<Int>("lastPage") ?: -1,
                                onDone = { payload ->
                                    runOnUiThread { result.success(payload) }
                                },
                                onError = { code, message ->
                                    runOnUiThread { result.error(code, message, null) }
                                },
                            )
                        }.start()
                    }
                }
                else -> result.notImplemented()
            }
        }

        MethodChannel(messenger, CHANNEL_VIBRATION).setMethodCallHandler { call, result ->
            val vibrator = VibratorBridge(this)
            when (call.method) {
                "hasVibrator" -> result.success(vibrator.hasVibrator())
                "oneShot" -> result.success(
                    vibrator.oneShot(
                        durationMs = (call.argument<Number>("durationMs") ?: 80).toLong(),
                        amplitude = call.argument<Number>("amplitude")?.toInt() ?: 255,
                    )
                )
                "waveform" -> {
                    val pattern = call.argument<List<Number>>("pattern")?.map { it.toLong() }?.toLongArray()
                    val amplitudes = call.argument<List<Number>>("amplitudes")?.map { it.toInt() }?.toIntArray()
                    result.success(
                        if (pattern == null) false else vibrator.waveform(pattern, amplitudes)
                    )
                }
                "cancel" -> result.success(vibrator.cancel())
                else -> result.notImplemented()
            }
        }

        MethodChannel(messenger, CHANNEL_AEC).setMethodCallHandler { call, result ->
            when (call.method) {
                "enableAEC" -> result.success(enableEchoCanceler())
                "disableAEC" -> result.success(disableEchoCanceler())
                "enableNoiseSuppressor" -> result.success(enableNoiseSuppressor())
                "disableNoiseSuppressor" -> result.success(disableNoiseSuppressor())
                else -> result.notImplemented()
            }
        }

        MethodChannel(messenger, CHANNEL_SCREEN).setMethodCallHandler { call, result ->
            when (call.method) {
                "startService" -> result.success(ScreenCaptureService.start(this))
                "stopService" -> {
                    ScreenCaptureService.stop(this)
                    result.success(true)
                }
                "isRunning" -> result.success(ScreenCaptureService.isRunning)
                "lastError" -> result.success(ScreenCaptureService.lastError)
                else -> result.notImplemented()
            }
        }

        MethodChannel(messenger, CHANNEL_AUDIO_SVC).setMethodCallHandler { call, result ->
            when (call.method) {
                "startAudioService" -> result.success(AudioRecordingService.start(this))
                "stopAudioService" -> {
                    AudioRecordingService.stop(this)
                    result.success(true)
                }
                "isRunning" -> result.success(AudioRecordingService.isRunning)
                "hasMicrophonePermission" ->
                    result.success(AudioRecordingService.hasMicrophonePermission(this))
                "lastError" -> result.success(AudioRecordingService.lastError)
                else -> result.notImplemented()
            }
        }

        MethodChannel(messenger, CHANNEL_ROUTING).setMethodCallHandler { call, result ->
            when (call.method) {
                "setSpeakerphoneOn" -> {
                    val enable = call.argument<Boolean>("enable") ?: false
                    if (enable) scoRouter.routeToSpeaker() else scoRouter.stopSco()
                    result.success(scoRouter.setSpeakerphone(enable))
                }
                "checkBluetoothHeadset" -> result.success(scoRouter.hasConnectedBtDevice())
                "setBluetoothPreferred" -> {
                    val enable = call.argument<Boolean>("enable") ?: false
                    val ok = if (enable) scoRouter.routeToHeadset() else {
                        scoRouter.stopSco(); true
                    }
                    result.success(if (ok) scoRouter.state.name.lowercase() else "unavailable")
                }
                else -> result.notImplemented()
            }
        }

        // Meta glasses: methods + session/frames/audio_ready event channels.
        MetaGlassesPlugin.getInstance(this, this).setupChannels(flutterEngine)

        // Phone control: accessibility automation, wake word, bubble, notifications.
        DeviceControlPlugin.getInstance(this, this).setupChannels(flutterEngine)

        // On-device object detection (fast live-description tier).
        ObjectDetectionPlugin.getInstance(this, this).setupChannels(flutterEngine)
    }

    // ------------------------------------------------------------------ audio fx

    private fun enableEchoCanceler(): Boolean {
        return try {
            val sessionId = (getSystemService(AUDIO_SERVICE) as AudioManager).generateAudioSessionId()
            disableEchoCanceler()
            echoCanceler = AcousticEchoCanceler.create(sessionId)?.apply { enabled = true }
            echoCanceler?.enabled == true
        } catch (error: Throwable) {
            false
        }
    }

    private fun disableEchoCanceler(): Boolean {
        return try {
            echoCanceler?.release()
            echoCanceler = null
            true
        } catch (error: Throwable) {
            false
        }
    }

    private fun enableNoiseSuppressor(): Boolean = try {
        val sessionId = (getSystemService(AUDIO_SERVICE) as AudioManager).generateAudioSessionId()
        disableNoiseSuppressor()
        noiseSuppressor = NoiseSuppressor.create(sessionId)?.apply { enabled = true }
        noiseSuppressor?.enabled == true
    } catch (error: Throwable) {
        false
    }

    private fun disableNoiseSuppressor(): Boolean = try {
        noiseSuppressor?.release()
        noiseSuppressor = null
        true
    } catch (error: Throwable) {
        false
    }

    // -------------------------------------------------------------- share ingest

    private fun handleSendIntent(intent: Intent?) {
        if (intent == null) return
        if (intent.action != Intent.ACTION_SEND && intent.action != Intent.ACTION_VIEW) return

        intent.getStringExtra(Intent.EXTRA_TEXT)?.let { text ->
            if (text.startsWith("http")) sharedLinks.add(text)
        }

        val uri: Uri = when {
            intent.getParcelableExtra<Uri>(Intent.EXTRA_STREAM) != null ->
                intent.getParcelableExtra(Intent.EXTRA_STREAM)
            intent.data != null -> intent.data
            else -> null
        } ?: return

        val name = queryDisplayName(uri) ?: (uri.lastPathSegment ?: "shared")
        val lowered = name.lowercase()
        when {
            lowered.endsWith(".pdf") -> sharedPdfPath = copyToCache(uri, name)
            lowered.endsWith(".ppt") || lowered.endsWith(".pptx") ->
                sharedPptxPath = copyToCache(uri, name)
            lowered.endsWith(".jpg") || lowered.endsWith(".jpeg") ||
                lowered.endsWith(".png") || lowered.endsWith(".webp") -> {
                val path = copyToCache(uri, name)
                if (path != null) sharedImagePaths.add(path)
            }
            else -> Unit
        }
    }

    private fun queryDisplayName(uri: Uri): String? = try {
        contentResolver.query(uri, null, null, null, null)?.use { cursor ->
            val index = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
            if (index >= 0 && cursor.moveToFirst()) cursor.getString(index) else null
        }
    } catch (_: Throwable) {
        null
    }

    private fun copyToCache(uri: Uri, name: String): String? = try {
        val safeName = name.replace(Regex("[^A-Za-z0-9._-]"), "_")
        val target = File(File(cacheDir, "shared").apply { mkdirs() }, safeName)
        contentResolver.openInputStream(uri)?.use { input ->
            FileOutputStream(target).use { output -> input.copyTo(output) }
        }
        target.absolutePath
    } catch (_: Throwable) {
        null
    }

    // ------------------------------------------------------------- permission

    fun requestCameraPermission(result: MethodChannel.Result) {
        if (ContextCompat.checkSelfPermission(this, Manifest.permission.CAMERA) ==
            PackageManager.PERMISSION_GRANTED
        ) {
            result.success("granted")
            return
        }
        pendingCameraResult = result
        ActivityCompat.requestPermissions(this, arrayOf(Manifest.permission.CAMERA), REQUEST_CAMERA)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == REQUEST_CAMERA) {
            val granted = grantResults.isNotEmpty() &&
                grantResults[0] == PackageManager.PERMISSION_GRANTED
            pendingCameraResult?.success(if (granted) "granted" else "denied")
            pendingCameraResult = null
        }
    }

    override fun onDestroy() {
        scoRouter.unregister()
        disableEchoCanceler()
        disableNoiseSuppressor()
        super.onDestroy()
    }
}
