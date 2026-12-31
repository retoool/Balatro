package com.balatro.mobile

import android.content.res.AssetFileDescriptor
import android.content.res.AssetManager
import android.net.Uri
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import java.io.ByteArrayInputStream
import java.io.FilterInputStream
import java.io.IOException
import java.io.InputStream
import java.util.Locale

/**
 * Serves bundled game files from assets/www/ under https://balatro.local/
 * with full HTTP Range (206 Partial Content) support for synced OGG music streaming.
 */
class LocalAssetHandler(private val assets: AssetManager) {

    companion object {
        const val HOST = "balatro.local"
        const val ORIGIN = "https://$HOST"
        private const val ASSET_ROOT = "www"
    }

    fun handle(request: WebResourceRequest): WebResourceResponse? {
        val uri: Uri = request.url ?: return null
        if (!HOST.equals(uri.host, ignoreCase = true)) return null
        if (!"https".equals(uri.scheme, ignoreCase = true)) return null

        val rawPath = uri.path.orEmpty().trimStart('/')
        val cleanPath = if (rawPath.isEmpty()) "index.html" else rawPath
        if (cleanPath.contains('\\') || cleanPath.split('/').any { it == ".." }) {
            return textResponse(400, "Bad Request", "Invalid path")
        }

        val assetPath = "$ASSET_ROOT/$cleanPath"
        val mime = guessMime(cleanPath)
        val encoding = if (isTextMime(mime)) "UTF-8" else null
        val rangeHeader = request.requestHeaders?.entries
            ?.firstOrNull { it.key.equals("Range", ignoreCase = true) }
            ?.value

        if (!rangeHeader.isNullOrBlank()) {
            val partial = tryServeRange(assetPath, mime, encoding, rangeHeader)
            if (partial != null) return partial
        }

        return try {
            val stream = assets.open(assetPath)
            val headers = mutableMapOf(
                "Accept-Ranges" to "bytes",
                "Cache-Control" to if (cleanPath.endsWith(".html") || cleanPath.endsWith(".js")) "no-cache" else "max-age=86400",
            )
            WebResourceResponse(mime, encoding, 200, "OK", headers, stream)
        } catch (_: IOException) {
            textResponse(404, "Not Found", "Asset not found: $cleanPath")
        }
    }

    private fun tryServeRange(
        assetPath: String,
        mime: String,
        encoding: String?,
        rangeHeader: String
    ): WebResourceResponse? {
        val trimmed = rangeHeader.trim()
        if (!trimmed.startsWith("bytes=", ignoreCase = true)) return null
        val spec = trimmed.substring(6).substringBefore(',').trim()
        val dash = spec.indexOf('-')
        if (dash < 0) return null

        val afd: AssetFileDescriptor = try {
            assets.openFd(assetPath)
        } catch (_: IOException) {
            return null
        }

        val totalLen = afd.length
        if (totalLen <= 0) {
            afd.close()
            return null
        }

        val startStr = spec.substring(0, dash).trim()
        val endStr = spec.substring(dash + 1).trim()
        val start: Long
        val end: Long
        try {
            if (startStr.isEmpty()) {
                val suffix = endStr.toLong()
                start = (totalLen - suffix).coerceAtLeast(0L)
                end = totalLen - 1L
            } else {
                start = startStr.toLong()
                end = if (endStr.isEmpty()) totalLen - 1L else endStr.toLong().coerceAtMost(totalLen - 1L)
            }
        } catch (_: NumberFormatException) {
            afd.close()
            return null
        }

        if (start < 0 || start >= totalLen || end < start) {
            afd.close()
            return WebResourceResponse(
                "text/plain",
                "UTF-8",
                416,
                "Range Not Satisfiable",
                mapOf("Content-Range" to "bytes */$totalLen"),
                ByteArrayInputStream(ByteArray(0))
            )
        }

        val length = end - start + 1L
        return try {
            val baseStream = afd.createInputStream()
            skipFully(baseStream, start)
            val bounded = BoundedAssetStream(baseStream, afd, length)
            val headers = mapOf(
                "Accept-Ranges" to "bytes",
                "Content-Range" to "bytes $start-$end/$totalLen",
                "Content-Length" to length.toString(),
            )
            WebResourceResponse(mime, encoding, 206, "Partial Content", headers, bounded)
        } catch (_: IOException) {
            try { afd.close() } catch (_: IOException) {}
            null
        }
    }

    private fun skipFully(stream: InputStream, bytesToSkip: Long) {
        var remaining = bytesToSkip
        val buffer = ByteArray(8192)
        while (remaining > 0) {
            val skipped = stream.skip(remaining)
            if (skipped > 0) {
                remaining -= skipped
            } else {
                val read = stream.read(buffer, 0, minOf(buffer.size.toLong(), remaining).toInt())
                if (read <= 0) break
                remaining -= read
            }
        }
    }

    private fun textResponse(code: Int, reason: String, body: String): WebResourceResponse {
        return WebResourceResponse(
            "text/plain",
            "UTF-8",
            code,
            reason,
            mapOf("Cache-Control" to "no-store"),
            ByteArrayInputStream(body.toByteArray(Charsets.UTF_8))
        )
    }

    private fun isTextMime(mime: String): Boolean {
        return mime.startsWith("text/") || mime == "application/javascript" || mime == "application/json" || mime == "image/svg+xml"
    }

    private fun guessMime(path: String): String {
        val ext = path.substringAfterLast('.', "").lowercase(Locale.US)
        return when (ext) {
            "html", "htm" -> "text/html"
            "js", "mjs" -> "application/javascript"
            "css" -> "text/css"
            "json" -> "application/json"
            "png" -> "image/png"
            "jpg", "jpeg" -> "image/jpeg"
            "webp" -> "image/webp"
            "svg" -> "image/svg+xml"
            "ico" -> "image/x-icon"
            "ogg" -> "audio/ogg"
            "m4a" -> "audio/mp4"
            "mp3" -> "audio/mpeg"
            "wav" -> "audio/wav"
            "ttf" -> "font/ttf"
            "woff" -> "font/woff"
            "woff2" -> "font/woff2"
            "wasm" -> "application/wasm"
            "lua", "txt", "fs", "vs" -> "text/plain"
            else -> "application/octet-stream"
        }
    }

    private class BoundedAssetStream(
        input: InputStream,
        private val afd: AssetFileDescriptor,
        private var remaining: Long
    ) : FilterInputStream(input) {
        override fun read(): Int {
            if (remaining <= 0) return -1
            val b = super.read()
            if (b != -1) remaining--
            return b
        }

        override fun read(b: ByteArray, off: Int, len: Int): Int {
            if (remaining <= 0) return -1
            val toRead = minOf(len.toLong(), remaining).toInt()
            val n = super.read(b, off, toRead)
            if (n > 0) remaining -= n
            return n
        }

        override fun close() {
            try {
                super.close()
            } finally {
                try { afd.close() } catch (_: IOException) {}
            }
        }
    }
}
