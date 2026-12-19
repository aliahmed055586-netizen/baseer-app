package com.scribe_me.app

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.Vibrator
import android.os.VibratorManager
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import android.util.Log
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat

/**
 * Always-on wake-word service: keeps a speech recogniser listening for
 * "يا بصير" so a blind user can summon Baseer hands-free — including with the
 * screen off — and land straight in the live description.
 *
 * On a match it:
 *  1. emits `voice_unlock` to Dart (the shell navigates to Live Assist),
 *  2. launches MainActivity with `baseer_open_live=true`, which turns the
 *     screen on, dismisses an *unsecured* keyguard, and shows above the lock
 *     screen (see MainActivity.handleWakeIntent),
 *  3. vibrates once so the user feels the acknowledgement with no screen.
 *
 * Android forbids apps from bypassing a secure credential (PIN/password/
 * pattern/biometric), so with a secure lock this opens the prompt and waits;
 * the moment the user unlocks, `voice_unlock` + the pending event put them in
 * Live Assist. With no credential (the setup Baseer guides users toward for
 * full voice open) the whole flow is hands-free.
 *
 * The recogniser runs in short listen cycles (Android's SpeechRecognizer is
 * not a continuous stream): end/error schedules a quick retry. This is the
 * standard Android approach; it costs battery, which is why it is opt-in and
 * clearly surfaced in Settings with the mic notification always visible.
 *
 * Declared `microphone` foreground service (Android 14+ typed-FGS rules are
 * the same shape as AudioRecordingService): starting without RECORD_AUDIO
 * would throw inside the service and kill the process, so the permission is
 * checked first and reported via [lastError].
 */
class WakeWordService : Service() {

    companion object {
        private const val TAG = "WakeWordService"
        private const val CHANNEL_ID = "baseer_wake_word"
        private const val NOTIFICATION_ID = 1007
        private const val PREFS = "baseer_prefs"
        private const val PREF_WAKE_ENABLED = "wake_enabled"

        /** "بصير" after Arabic normalisation (see [normalizeArabicText]). */
        private val WAKE_WORDS = listOf("بصير", "basir", "baseer", "basaer")

        @Volatile
        var isRunning: Boolean = false
            private set

        @Volatile
        var lastError: String? = null
            private set

        fun hasMicrophonePermission(context: Context): Boolean =
            ContextCompat.checkSelfPermission(context, Manifest.permission.RECORD_AUDIO) ==
                PackageManager.PERMISSION_GRANTED

        fun start(context: Context): Boolean {
            if (!hasMicrophonePermission(context)) {
                lastError = "permission_denied"
                Log.w(TAG, "RECORD_AUDIO not granted - wake word not started")
                return false
            }
            // Remember the choice so BootReceiver can restart us after a reboot.
            context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
                .edit().putBoolean(PREF_WAKE_ENABLED, true).apply()
            lastError = null
            return try {
                ContextCompat.startForegroundService(
                    context,
                    Intent(context, WakeWordService::class.java),
                )
                true
            } catch (e: Exception) {
                lastError = e.javaClass.simpleName
                Log.w(TAG, "startForegroundService failed: " + e.message)
                false
            }
        }

        fun stop(context: Context) {
            context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
                .edit().putBoolean(PREF_WAKE_ENABLED, false).apply()
            context.stopService(Intent(context, WakeWordService::class.java))
        }
    }

    private val mainHandler = Handler(Looper.getMainLooper())
    private var recognizer: SpeechRecognizer? = null

    @Volatile
    private var stopped: Boolean = false

    private val retryRunnable = Runnable {
        if (!stopped) startListening()
    }

    private val listener = object : RecognitionListener {
        override fun onReadyForSpeech(params: Bundle?) = Unit
        override fun onBeginningOfSpeech() = Unit
        override fun onRmsChanged(rmsdB: Float) = Unit
        override fun onBufferReceived(buffer: ByteArray?) = Unit
        override fun onEndOfSpeech() = Unit
        override fun onEvent(eventType: Int, params: Bundle?) = Unit

        override fun onPartialResults(partialResults: Bundle?) {
            if (containsWakeWord(partialResults)) onWakeWordHeard()
        }

        override fun onResults(results: Bundle?) {
            if (containsWakeWord(results)) {
                onWakeWordHeard()
            } else {
                scheduleRetry()
            }
        }

        override fun onError(error: Int) {
            // NO_MATCH / SPEECH_TIMEOUT / network: the recogniser has stopped
            // by definition; a short delay before listening again avoids a
            // hot loop when the mic is unusable.
            scheduleRetry()
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        createNotificationChannel()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (!hasMicrophonePermission(this)) {
            lastError = "permission_denied"
            Log.w(TAG, "stopping: RECORD_AUDIO missing")
            stopSelf()
            return START_NOT_STICKY
        }
        return try {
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
            stopped = false
            startListening()
            START_STICKY
        } catch (e: Exception) {
            lastError = e.javaClass.simpleName
            Log.w(TAG, "startForeground rejected: " + e.message)
            stopSelf()
            START_NOT_STICKY
        }
    }

    override fun onDestroy() {
        stopped = true
        isRunning = false
        mainHandler.removeCallbacks(retryRunnable)
        try {
            recognizer?.destroy()
        } catch (_: Throwable) {
        }
        recognizer = null
        super.onDestroy()
    }

    private fun startListening() {
        if (stopped) return
        try {
            if (recognizer == null) {
                recognizer = SpeechRecognizer.createSpeechRecognizer(this)
                recognizer?.setRecognitionListener(listener)
            }
            val intent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
                putExtra(
                    RecognizerIntent.EXTRA_LANGUAGE_MODEL,
                    RecognizerIntent.LANGUAGE_MODEL_FREE_FORM,
                )
                putExtra(RecognizerIntent.EXTRA_LANGUAGE, "ar-EG")
                putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, true)
                putExtra(RecognizerIntent.EXTRA_MAX_RESULTS, 3)
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                    putExtra(RecognizerIntent.EXTRA_PREFER_OFFLINE, true)
                }
            }
            recognizer?.startListening(intent)
        } catch (e: Exception) {
            Log.w(TAG, "startListening failed: " + e.message)
            scheduleRetry()
        }
    }

    private fun scheduleRetry() {
        if (stopped) return
        mainHandler.removeCallbacks(retryRunnable)
        mainHandler.postDelayed(retryRunnable, 400)
    }

    private fun containsWakeWord(results: Bundle?): Boolean {
        val candidates = results?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)
            ?: return false
        return candidates.any { candidate ->
            val normalized = normalizeArabicText(candidate)
            WAKE_WORDS.any { normalized.contains(it) }
        }
    }

    private fun onWakeWordHeard() {
        // Feel it first: haptic confirmation works with eyes closed and screen off.
        try {
            val vibrator: Vibrator? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                getSystemService(VibratorManager::class.java)?.defaultVibrator
            } else {
                @Suppress("DEPRECATION")
                getSystemService(Context.VIBRATOR_SERVICE) as? Vibrator
            }
            vibrator?.vibrate(120)
        } catch (_: Throwable) {
        }

        DeviceControlPlugin.emitWake("voice_unlock")

        val launch = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                Intent.FLAG_ACTIVITY_CLEAR_TOP or
                Intent.FLAG_ACTIVITY_SINGLE_TOP
            putExtra("baseer_open_live", true)
        }
        try {
            startActivity(launch)
        } catch (e: Exception) {
            Log.w(TAG, "bring-forward failed: " + e.message)
        }

        // Resume wake listening shortly after, so the word works again from
        // inside the app without the user re-enabling anything.
        try {
            recognizer?.cancel()
        } catch (_: Throwable) {
        }
        mainHandler.postDelayed(retryRunnable, 1500)
    }

    private fun createNotificationChannel() {
        val channel = NotificationChannel(
            CHANNEL_ID,
            "بصير — الاستماع الدائم",
            NotificationManager.IMPORTANCE_LOW,
        ).apply {
            description = "بصير بيسمع كلمة «يا بصير» عشان يفتحلك من غير لمس"
            setShowBadge(false)
        }
        val manager = getSystemService(NOTIFICATION_SERVICE) as NotificationManager
        manager.createNotificationChannel(channel)
    }

    private fun createNotification(): Notification {
        val openIntent = PendingIntent.getActivity(
            this,
            0,
            Intent(this, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
            },
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setContentTitle("بصير بيسمع «يا بصير»")
            .setContentText("قول يا بصير في أي وقت هنفتحلك الوصف المباشر")
            .setSmallIcon(android.R.drawable.ic_btn_speak_now)
            .setContentIntent(openIntent)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setOngoing(true)
            .build()
    }
}
