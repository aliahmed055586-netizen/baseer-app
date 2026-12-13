package com.scribe_me.app

/** Midpoints avoid requesting the frame just after the end of the stream. */
internal class VideoSamples(private val durationMs: Long) {
    init { require(durationMs in 1..Long.MAX_VALUE / 12) }
    val count = ((durationMs + 2999) / 3000).coerceIn(1L, 6L).toInt()
    fun at(index: Int): Long {
        require(index in 0 until count)
        return durationMs * (2 * index + 1) / (2 * count)
    }
}
