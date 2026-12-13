package com.scribe_me.app

import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioTrack
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicInteger

/** PCM16 mono 24kHz. Never block Flutter's platform thread on playback. */
class LiveAudioOutput(messenger: BinaryMessenger) {
    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private val epoch = AtomicInteger()
    private var track: AudioTrack? = null // worker only
    private val channel = MethodChannel(messenger, "baseer/live_pcm")

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "clear" -> {
                    reset()
                    worker.execute { main.post { result.success(null) } }
                }
                "write" -> {
                    val bytes = call.arguments as? ByteArray
                    if (bytes == null || bytes.size % 2 != 0 || bytes.size > 480000) {
                        result.error("bad_pcm", null, null)
                    } else {
                        val id = epoch.get()
                        worker.execute {
                            try {
                                if (id == epoch.get()) write(bytes, id)
                                main.post { result.success(null) }
                            } catch (_: Exception) {
                                main.post { result.error("playback_failed", null, null) }
                            }
                        }
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun write(bytes: ByteArray, id: Int) {
        val stream = track ?: AudioTrack.Builder()
            .setAudioAttributes(AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_MEDIA)
                .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH).build())
            .setAudioFormat(AudioFormat.Builder().setSampleRate(24000)
                .setChannelMask(AudioFormat.CHANNEL_OUT_MONO)
                .setEncoding(AudioFormat.ENCODING_PCM_16BIT).build())
            .setBufferSizeInBytes(maxOf(4800, AudioTrack.getMinBufferSize(24000,
                AudioFormat.CHANNEL_OUT_MONO, AudioFormat.ENCODING_PCM_16BIT)))
            .build().also { track = it; it.play() }
        var offset = 0
        while (offset < bytes.size && id == epoch.get()) {
            // A stop waits for at most one small write, not an entire turn.
            val count = stream.write(bytes, offset, minOf(960, bytes.size - offset))
            check(count > 0)
            offset += count
        }
    }

    private fun reset() {
        epoch.incrementAndGet()
        worker.execute {
            val old = track
            track = null
            try { old?.pause(); old?.flush() } catch (_: IllegalStateException) {}
            finally { old?.release() }
        }
    }

    fun dispose() {
        channel.setMethodCallHandler(null)
        reset()
        worker.shutdown()
    }
}
