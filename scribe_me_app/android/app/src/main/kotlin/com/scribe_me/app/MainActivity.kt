package com.scribe_me.app

import android.Manifest
import android.media.projection.MediaProjectionManager
import androidx.activity.result.contract.ActivityResultContracts
import android.content.Intent
import android.content.pm.PackageManager
import android.media.AudioManager
import android.media.audiofx.AcousticEchoCanceler
import android.media.audiofx.NoiseSuppressor
import android.net.Uri
import android.os.Build
import android.os.Bundle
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

    private val contactsWorker = java.util.concurrent.Executors.newSingleThreadExecutor()
    private var pendingProjection: Boolean? = null
    private val projectionRequest = registerForActivityResult(ActivityResultContracts.StartActivityForResult()) { response ->
        val automatic = pendingProjection ?: return@registerForActivityResult
        pendingProjection = null
        val data = response.data
        if (response.resultCode == RESULT_OK && data != null) {
            ScreenCaptureService.start(this, data, automatic)
        } else ScreenCaptureService.channel?.invokeMethod("ended", false)
    }

    override fun onStart() {
        super.onStart()
        ScreenCaptureService.hostVisible = true
        if (ScreenCaptureService.isRunning) ScreenCaptureService.channel?.invokeMethod("hostVisible", null)
    }
    override fun onStop() {
        ScreenCaptureService.hostVisible = false
        super.onStop()
    }

    private var pendingCameraResult: MethodChannel.Result? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        handleSendIntent(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        handleSendIntent(intent)
    }

    private var liveOutput: LiveAudioOutput? = null
    private var previewProcessor: PreviewProcessor? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        liveOutput?.dispose()
        liveOutput = LiveAudioOutput(messenger)
        previewProcessor?.dispose()
        previewProcessor = PreviewProcessor(messenger)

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

        MethodChannel(messenger, "baseer/files", io.flutter.plugin.common.StandardMethodCodec.INSTANCE,
            messenger.makeBackgroundTaskQueue()).setMethodCallHandler { call, result ->
            try {
                val file = File(requireNotNull(call.argument<String>("path")))
                require(file.isFile)
                when (call.method) {
                    "pdfText" -> result.success(LocalFiles.text(applicationContext, file))
                    "videoFrame" -> result.success(LocalFiles.videoFrame(file, call.argument<Int>("index") ?: 0))
                    else -> result.notImplemented()
                }
            } catch (_: Exception) {
                result.error("FILE_UNREADABLE", null, null)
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

        MethodChannel(messenger, CHANNEL_SCREEN).also { ScreenCaptureService.channel = it }.setMethodCallHandler { call, result ->
            when (call.method) {
                "requestProjection" -> {
                    if (pendingProjection != null || ScreenCaptureService.isRunning || !lifecycle.currentState.isAtLeast(androidx.lifecycle.Lifecycle.State.STARTED)) {
                        result.success(false)
                    } else try {
                        pendingProjection = call.argument<Boolean>("automatic") == true
                        projectionRequest.launch(checkNotNull(getSystemService(MediaProjectionManager::class.java)).createScreenCaptureIntent())
                        result.success(true)
                    } catch (_: Exception) {
                        pendingProjection = null
                        result.success(false)
                    }
                }
                "startService" -> result.success(false)
                "stopService" -> {
                    pendingProjection = null
                    ScreenCaptureService.stop(this)
                    result.success(true)
                }
                "isRunning" -> result.success(ScreenCaptureService.isRunning)
                "lastError" -> result.success(ScreenCaptureService.lastError)
                else -> result.notImplemented()
            }
        }

        MethodChannel(messenger, "baseer/assistant").also { AudioRecordingService.channel = it }.setMethodCallHandler { call, result ->
            when (call.method) {
                "enabled" -> result.success(WhatsAppAssist.connected != null)
                "settings" -> {
                    try {
                        startActivity(Intent(android.provider.Settings.ACTION_ACCESSIBILITY_SETTINGS))
                        result.success(true)
                    } catch (_: Exception) { result.success(false) }
                }
                "cancel" -> { WhatsAppAssist.connected?.cancel(); result.success(true) }
                "describe" -> result.success(ScreenCaptureService.describeNow())
                "find", "confirm" -> {
                    val name = call.argument<String>("name").orEmpty()
                    val text = call.argument<String>("text").orEmpty()
                    val phone = call.argument<String>("phone").orEmpty()
                    val find = call.method == "find"
                    if (!AudioRecordingService.usable(this) || ScreenCaptureService.isRunning) {
                        result.success(null)
                    } else contactsWorker.execute {
                        val list = runCatching { LocalRecipients.find(applicationContext, name) }.getOrDefault(emptyList())
                        runOnUiThread {
                            val service = WhatsAppAssist.connected
                            if (isDestroyed || !AudioRecordingService.usable(this) || ScreenCaptureService.isRunning) {
                                result.success(null)
                            } else if (find) result.success(list)
                            else if (service == null || list.none { it["phone"] == phone && it["name"] == name }) result.success(false)
                            else service.send(name, phone, text, list.size == 1, result)
                        }
                    }
                }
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

        // The available glasses plugin renders synthetic frames, not hardware video.
        if ((applicationInfo.flags and android.content.pm.ApplicationInfo.FLAG_DEBUGGABLE) != 0) {
            MetaGlassesPlugin.getInstance(this, this).setupChannels(flutterEngine)
        }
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
        contactsWorker.shutdownNow()
        AudioRecordingService.stop(this)
        AudioRecordingService.channel = null
        pendingProjection = null
        ScreenCaptureService.stop(this)
        ScreenCaptureService.channel = null
        previewProcessor?.dispose()
        liveOutput?.dispose()
        scoRouter.unregister()
        disableEchoCanceler()
        disableNoiseSuppressor()
        super.onDestroy()
    }
}
