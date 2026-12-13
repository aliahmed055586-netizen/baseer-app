package com.scribe_me.app

import android.graphics.Bitmap
import android.graphics.Color
import android.graphics.pdf.PdfRenderer
import android.os.ParcelFileDescriptor
import java.io.File
import java.io.FileOutputStream

/**
 * Rasterises PDF pages with the platform renderer — the local half of the
 * document-reading pipeline.
 *
 * Scanned, image-only or heavily-laid-out Arabic PDFs either extract as empty text
 * or as reversed/garbled codepoints, so the pages are rendered to images and read
 * by the vision model instead. `android.graphics.pdf.PdfRenderer` is part of the
 * platform: no new dependency, and it works with the Gradle cache forced offline.
 */
class PdfRasterizer(private val cacheDir: File) {

    /**
     * Renders [firstPage]..[lastPage] (0-based, -1 = last) scaled so the longer edge
     * is at most [maxDimension] pixels. Returns page count + one file per page.
     */
    fun render(
        path: String,
        maxDimension: Int,
        firstPage: Int,
        lastPage: Int,
        onDone: (Map<String, Any>) -> Unit,
        onError: (String, String) -> Unit,
    ) {
        var descriptor: ParcelFileDescriptor? = null
        var renderer: PdfRenderer? = null
        try {
            val source = File(path)
            if (!source.exists()) {
                onError("PDF_NOT_FOUND", "no file at $path")
                return
            }
            descriptor = ParcelFileDescriptor.open(source, ParcelFileDescriptor.MODE_READ_ONLY)
            renderer = PdfRenderer(descriptor)
            val total = renderer.pageCount
            if (total <= 0) {
                onError("PDF_EMPTY", "document has no pages")
                return
            }
            val from = firstPage.coerceIn(0, total - 1)
            val to = if (lastPage < 0) total - 1 else lastPage.coerceIn(from, total - 1)
            val pages = ArrayList<Map<String, Any>>(to - from + 1)

            for (index in from..to) {
                val page = renderer.openPage(index)
                try {
                    val longer = maxOf(page.width, page.height).toFloat()
                    val scale = if (longer > 0f && maxDimension > 0) maxDimension / longer else 1f
                    val width = maxOf(1, (page.width * scale).toInt())
                    val height = maxOf(1, (page.height * scale).toInt())
                    val bitmap = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
                    // PdfRenderer leaves the background transparent for pages that
                    // do not paint one; a JPEG of that comes out black.
                    bitmap.eraseColor(Color.WHITE)
                    page.render(bitmap, null, null, PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY)
                    val out = File.createTempFile("baseer_pdf_", ".jpg", cacheDir)
                    FileOutputStream(out).use { stream ->
                        bitmap.compress(Bitmap.CompressFormat.JPEG, 88, stream)
                    }
                    bitmap.recycle()
                    pages.add(
                        mapOf(
                            "path" to out.absolutePath,
                            "page" to index,
                            "width" to width,
                            "height" to height,
                        )
                    )
                } finally {
                    try {
                        page.close()
                    } catch (_: Throwable) {
                    }
                }
            }
            onDone(mapOf("pageCount" to total, "pages" to pages))
        } catch (e: Throwable) {
            // Password-protected or corrupt files land here: report, never crash.
            onError("PDF_RENDER_FAILED", e.message ?: e.javaClass.simpleName)
        } finally {
            try {
                renderer?.close()
            } catch (_: Throwable) {
            }
            try {
                descriptor?.close()
            } catch (_: Throwable) {
            }
        }
    }
}
