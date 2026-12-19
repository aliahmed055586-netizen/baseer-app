package com.scribe_me.app

// JVM-only test: no Android build, plugins, camera or network required.
fun main() {
    val planes = listOf(
        PreviewPixels.Plane(byteArrayOf(1,2,3,4,99,99,5,6,7,8), 6, 1),
        PreviewPixels.Plane(byteArrayOf(10,99,11), 4, 2),
        PreviewPixels.Plane(byteArrayOf(20,99,21), 4, 2)
    )
    fun verify(degrees: Int, expected: ByteArray) {
        val frame = PreviewPixels.pack(4, 2, planes, degrees, 768)
        check(frame.width == if (degrees%180 == 0) 4 else 2)
        check(frame.width * frame.height == 8)
        check(frame.bytes.contentEquals(expected)) { "rotation $degrees: ${frame.bytes.joinToString()}" }
    }
    verify(0, byteArrayOf(1,2,3,4,5,6,7,8,20,10,21,11))
    verify(90, byteArrayOf(5,1,6,2,7,3,8,4,20,10,21,11))
    verify(180, byteArrayOf(8,7,6,5,4,3,2,1,21,11,20,10))
    verify(270, byteArrayOf(4,8,3,7,2,6,1,5,21,11,20,10))
    check(runCatching { PreviewPixels.pack(4, 2, planes, 45, 768) }.isFailure)
    check(runCatching { PreviewPixels.pack(4, 2, planes.dropLast(1), 0, 768) }.isFailure)
    check(runCatching { PreviewPixels.pack(4, 2, planes.map { it.copy(bytes = byteArrayOf(0)) }, 0, 768) }.isFailure)
    val hd = listOf(PreviewPixels.Plane(ByteArray(1280*720),1280,1),
        PreviewPixels.Plane(ByteArray(640*360),640,1),PreviewPixels.Plane(ByteArray(640*360),640,1))
    with(PreviewPixels.pack(1280,720,hd,90,768)){check(width==360 && height==640)}
    with(PreviewPixels.pack(1280,720,hd,90,1280)){check(width==720 && height==1280)}
    with(PreviewPixels.pack(1280,720,hd,0,480)){check(width==426 && height==240)}
    val track = CenterTrack()
    check(!track.observe(null, 0))
    check(!track.observe(1, 10))
    check(!track.observe(2, 270))
    check(!track.observe(2, 1000)) // old frame
    check(track.observe(2, 1300))
    check(!track.observe(2, 1550)) // rate limit
    check(!track.observe(null, 6300))
    check(!track.observe(2, 6600))
    check(track.observe(2, 6900))
    println("PASS: rotation, chroma, padding, invalid planes, scene/detail limits, tracking freshness and cooldown")
}
