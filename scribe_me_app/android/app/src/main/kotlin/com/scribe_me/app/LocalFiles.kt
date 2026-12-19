package com.scribe_me.app

import android.content.Context
import android.graphics.Bitmap
import android.media.MediaMetadataRetriever
import com.tom_roush.pdfbox.android.PDFBoxResourceLoader
import com.tom_roush.pdfbox.io.MemoryUsageSetting
import com.tom_roush.pdfbox.pdmodel.PDDocument
import com.tom_roush.pdfbox.pdmodel.PDPage
import com.tom_roush.pdfbox.text.PDFTextStripper
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.StringWriter

/** Run on a background task queue. Keep blank physical pages in the index. */
internal object LocalFiles {
    fun text(context: Context, file: File): List<String> {
        PDFBoxResourceLoader.init(context.applicationContext)
        val memory = MemoryUsageSetting.setupMixed(8L shl 20, 128L shl 20)
        memory.setTempDir(context.cacheDir)
        PDDocument.load(file, memory).use { doc ->
            require(doc.numberOfPages in 1..10000)
            val pages = MutableList(doc.numberOfPages) { "" }
            val buffer = StringWriter()
            var total = 0
            val stripper = object : PDFTextStripper() {
                override fun endPage(page: PDPage) {
                    super.endPage(page)
                    val text = buffer.toString().trim()
                    total += text.length
                    require(total <= 6_000_000)
                    pages[currentPageNo - 1] = text
                    buffer.buffer.setLength(0)
                }
            }
            stripper.writeText(doc, buffer)
            return pages
        }
    }

    // Only one scaled bitmap and one encoded sample at a time. No audio or
    // original video is sent across the Flutter channel.
    fun videoFrame(file: File, index: Int): Map<String, Any> {
        val reader = MediaMetadataRetriever()
        try {
            reader.setDataSource(file.absolutePath)
            val duration = reader.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)!!.toLong()
            val plan = VideoSamples(duration)
            val ms = plan.at(index)
            val frame = reader.getScaledFrameAtTime(ms * 1000,
                MediaMetadataRetriever.OPTION_CLOSEST, 768, 768) ?: error("missing frame")
            try {
                val bytes = ByteArrayOutputStream()
                check(frame.compress(Bitmap.CompressFormat.JPEG, 85, bytes))
                return mapOf("ms" to ms, "count" to plan.count, "jpeg" to bytes.toByteArray())
            } finally { frame.recycle() }
        } finally { reader.release() }
    }
}
