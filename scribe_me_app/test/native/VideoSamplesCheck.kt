package com.scribe_me.app

fun main() {
    check(runCatching { VideoSamples(0) }.isFailure)
    check(runCatching { VideoSamples(-1) }.isFailure)
    check(VideoSamples(60000).let { plan -> (0 until plan.count).map(plan::at) } ==
        listOf(5000L, 15000L, 25000L, 35000L, 45000L, 55000L))
    for (duration in listOf(1L, 200, 3000, 3001, 15000, 18000, 3_600_000, 86_400_000)) {
        val plan = VideoSamples(duration)
        check(plan.count in 1..6)
        val times = (0 until plan.count).map(plan::at)
        check(times.all { it in 0 until duration })
        check(times.zipWithNext().all { (a,b) -> a < b })
        check(runCatching { plan.at(plan.count) }.isFailure)
    }
    println("PASS: sample limits, offsets, ordering, short and long clips, invalid inputs")
}
