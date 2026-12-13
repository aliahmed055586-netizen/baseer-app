package com.scribe_me.app

/** CameraX YUV_420_888 planes can be padded or interleaved. Rotate the actual
 * pixels instead of relying on EXIF or screen geometry. Back camera only. */
internal object PreviewPixels {
    data class Plane(val bytes: ByteArray, val row: Int, val stride: Int) {
        fun validate(w: Int, h: Int) {
            require(stride in 1..4 && row >= (w - 1) * stride + 1)
            require((h - 1L) * row + (w - 1L) * stride < bytes.size)
        }
    }
    data class Frame(val bytes: ByteArray, val width: Int, val height: Int)

    fun pack(w: Int, h: Int, planes: List<Plane>, degrees: Int, limit: Int): Frame {
        require(w in 2..4096 && h in 2..4096 && w % 2 == 0 && h % 2 == 0)
        require(planes.size == 3 && degrees in listOf(0, 90, 180, 270) && limit >= 2)
        val scale = (maxOf(w, h) + limit - 1) / limit
        val sw = w / scale / 2 * 2
        val sh = h / scale / 2 * 2
        require(sw > 0 && sh > 0)
        val rotated = degrees == 90 || degrees == 270
        val width = if (rotated) sh else sw
        val height = if (rotated) sw else sh
        val size = width * height
        val out = ByteArray(size + size / 2)
        for ((index, plane) in planes.withIndex()) {
            val divisor = if (index == 0) 1 else 2
            plane.validate(w / divisor, h / divisor)
            val dstW = width / divisor
            val dstH = height / divisor
            val stepX = plane.stride * scale
            val stepY = plane.row * scale
            val dx = when (degrees) { 90 -> -stepY; 180 -> -stepX; 270 -> stepY; else -> stepX }
            val dy = when (degrees) { 90 -> stepX; 180 -> -stepY; 270 -> -stepX; else -> stepY }
            val origin = maxOf(0, -dx * (dstW - 1)) + maxOf(0, -dy * (dstH - 1))
            // NV21 order is Y, then VU pairs, not UV.
            var dest = when (index) { 0 -> 0; 1 -> size + 1; else -> size }
            for (y in 0 until dstH) {
                var src = origin + dy * y
                for (x in 0 until dstW) {
                    out[dest] = plane.bytes[src]
                    dest += divisor
                    src += dx
                }
            }
        }
        return Frame(out, width, height)
    }
}

/** A large projected box isn't evidence of depth. Require the same tracked
 * object in two fresh samples; never infer a free path from an empty result. */
internal class CenterTrack {
    private var previous: Int? = null
    private var seen = 0L
    private var lastCue: Long? = null
    fun observe(id: Int?, now: Long): Boolean {
        val matched = id != null && id == previous && now - seen in 1..650L
        previous = id
        seen = now
        if (!matched || lastCue?.let { now - it < 5000 } == true) return false
        lastCue = now
        return true
    }
}
