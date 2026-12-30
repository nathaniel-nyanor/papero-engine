package dev.papero.papero_scan

import android.content.ContentValues
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Matrix
import android.media.ExifInterface
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream
import java.util.concurrent.Executors
import kotlin.math.max
import kotlin.math.roundToInt

class MainActivity : FlutterActivity() {
    private val channelName = "dev.papero.papero_scan/storage"
    private val ioExecutor = Executors.newFixedThreadPool(2)

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "savePdfToDownloads" -> {
                        val bytes = call.argument<ByteArray>("bytes")
                        val rawName = call.argument<String>("fileName") ?: "Papero Scan.pdf"
                        if (bytes == null) {
                            result.error("INVALID_ARGS", "Missing PDF bytes.", null)
                            return@setMethodCallHandler
                        }
                        runAsync(result, "SAVE_FAILED") { savePdfToDownloads(bytes, rawName) }
                    }

                    "readOrientedSize" -> {
                        val path = call.argument<String>("path")
                        val turns = call.argument<Int>("rotationQuarterTurns") ?: 0
                        if (path == null) {
                            result.error("INVALID_ARGS", "Missing image path.", null)
                            return@setMethodCallHandler
                        }
                        runAsync(result, "SIZE_FAILED") { readOrientedSize(path, turns) }
                    }

                    "decodeOrientedRgba" -> {
                        val path = call.argument<String>("path")
                        val turns = call.argument<Int>("rotationQuarterTurns") ?: 0
                        val maxEdge = call.argument<Int>("maxEdge") ?: 1900
                        if (path == null) {
                            result.error("INVALID_ARGS", "Missing image path.", null)
                            return@setMethodCallHandler
                        }
                        runAsync(result, "DECODE_FAILED") {
                            decodeOrientedRgba(path, turns, maxEdge)
                        }
                    }

                    "encodeRgbaPair" -> {
                        val rgba = call.argument<ByteArray>("rgba")
                        val width = call.argument<Int>("width")
                        val height = call.argument<Int>("height")
                        val restoredPath = call.argument<String>("restoredPath")
                        val restoredQuality = call.argument<Int>("restoredQuality") ?: 92
                        val thumbnailPath = call.argument<String>("thumbnailPath")
                        val thumbMaxEdge = call.argument<Int>("thumbMaxEdge") ?: 480
                        val thumbQuality = call.argument<Int>("thumbQuality") ?: 82
                        if (rgba == null || width == null || height == null ||
                            restoredPath == null || thumbnailPath == null
                        ) {
                            result.error("INVALID_ARGS", "Missing encode arguments.", null)
                            return@setMethodCallHandler
                        }
                        runAsync(result, "ENCODE_FAILED") {
                            encodeRgbaPair(
                                rgba,
                                width,
                                height,
                                restoredPath,
                                restoredQuality,
                                thumbnailPath,
                                thumbMaxEdge,
                                thumbQuality,
                            )
                        }
                    }

                    else -> result.notImplemented()
                }
            }
    }

    override fun onDestroy() {
        ioExecutor.shutdown()
        super.onDestroy()
    }

    private fun runAsync(
        result: MethodChannel.Result,
        errorCode: String,
        block: () -> Any?,
    ) {
        ioExecutor.execute {
            try {
                val value = block()
                runOnUiThread { result.success(value) }
            } catch (e: Exception) {
                runOnUiThread {
                    result.error(errorCode, e.message ?: "Operation failed.", null)
                }
            }
        }
    }

    private fun readExifOrientation(path: String): Int {
        return try {
            ExifInterface(path).getAttributeInt(
                ExifInterface.TAG_ORIENTATION,
                ExifInterface.ORIENTATION_NORMAL,
            )
        } catch (_: Exception) {
            ExifInterface.ORIENTATION_NORMAL
        }
    }

    private fun isExifTransposed(orientation: Int): Boolean {
        return orientation == ExifInterface.ORIENTATION_ROTATE_90 ||
            orientation == ExifInterface.ORIENTATION_ROTATE_270 ||
            orientation == ExifInterface.ORIENTATION_TRANSPOSE ||
            orientation == ExifInterface.ORIENTATION_TRANSVERSE
    }

    private fun readOrientedSize(path: String, rotationQuarterTurns: Int): Map<String, Int> {
        val opts = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(path, opts)
        var w = opts.outWidth
        var h = opts.outHeight
        if (w <= 0 || h <= 0) {
            throw IllegalArgumentException("Could not read image dimensions.")
        }
        val exif = readExifOrientation(path)
        if (isExifTransposed(exif)) {
            val tmp = w
            w = h
            h = tmp
        }
        val turns = ((rotationQuarterTurns % 4) + 4) % 4
        if (turns % 2 == 1) {
            val tmp = w
            w = h
            h = tmp
        }
        return mapOf("width" to w, "height" to h)
    }

    private fun decodeOrientedRgba(
        path: String,
        rotationQuarterTurns: Int,
        maxEdge: Int,
    ): Map<String, Any> {
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(path, bounds)
        if (bounds.outWidth <= 0 || bounds.outHeight <= 0) {
            throw IllegalArgumentException("Could not decode image file.")
        }

        val rawLong = max(bounds.outWidth, bounds.outHeight)
        var sample = 1
        while (rawLong / (sample * 2) >= maxEdge) {
            sample *= 2
        }

        val decodeOpts = BitmapFactory.Options().apply {
            inSampleSize = sample
            inPreferredConfig = Bitmap.Config.ARGB_8888
        }
        val raw = BitmapFactory.decodeFile(path, decodeOpts)
            ?: throw IllegalStateException("BitmapFactory failed to decode image.")

        val exif = readExifOrientation(path)
        val matrix = Matrix()
        when (exif) {
            ExifInterface.ORIENTATION_FLIP_HORIZONTAL -> matrix.postScale(-1f, 1f)
            ExifInterface.ORIENTATION_ROTATE_180 -> matrix.postRotate(180f)
            ExifInterface.ORIENTATION_FLIP_VERTICAL -> matrix.postScale(1f, -1f)
            ExifInterface.ORIENTATION_TRANSPOSE -> {
                matrix.postRotate(90f)
                matrix.postScale(-1f, 1f)
            }
            ExifInterface.ORIENTATION_ROTATE_90 -> matrix.postRotate(90f)
            ExifInterface.ORIENTATION_TRANSVERSE -> {
                matrix.postRotate(270f)
                matrix.postScale(-1f, 1f)
            }
            ExifInterface.ORIENTATION_ROTATE_270 -> matrix.postRotate(270f)
        }
        val turns = ((rotationQuarterTurns % 4) + 4) % 4
        if (turns != 0) {
            matrix.postRotate(turns * 90f)
        }

        val orientedW = if (isExifTransposed(exif) xor (turns % 2 == 1)) raw.height else raw.width
        val orientedH = if (isExifTransposed(exif) xor (turns % 2 == 1)) raw.width else raw.height
        val orientedLong = max(orientedW, orientedH)
        if (orientedLong > maxEdge && maxEdge > 0) {
            val scale = maxEdge.toFloat() / orientedLong.toFloat()
            matrix.postScale(scale, scale)
        }

        val transformed = if (matrix.isIdentity) {
            raw
        } else {
            Bitmap.createBitmap(raw, 0, 0, raw.width, raw.height, matrix, true)
        }
        val w = transformed.width
        val h = transformed.height
        val pixels = IntArray(w * h)
        transformed.getPixels(pixels, 0, w, 0, 0, w, h)
        if (transformed !== raw) {
            raw.recycle()
        }
        transformed.recycle()

        val rgba = ByteArray(w * h * 4)
        var outIdx = 0
        for (px in pixels) {
            rgba[outIdx++] = ((px ushr 16) and 0xFF).toByte()
            rgba[outIdx++] = ((px ushr 8) and 0xFF).toByte()
            rgba[outIdx++] = (px and 0xFF).toByte()
            rgba[outIdx++] = 0xFF.toByte()
        }

        return mapOf("width" to w, "height" to h, "rgba" to rgba)
    }

    private fun encodeRgbaPair(
        rgba: ByteArray,
        width: Int,
        height: Int,
        restoredPath: String,
        restoredQuality: Int,
        thumbnailPath: String,
        thumbMaxEdge: Int,
        thumbQuality: Int,
    ): Boolean {
        val count = width * height
        if (rgba.size < count * 4) {
            throw IllegalArgumentException("RGBA buffer is smaller than width * height * 4.")
        }
        val pixels = IntArray(count)
        var srcIdx = 0
        for (i in 0 until count) {
            val r = rgba[srcIdx++].toInt() and 0xFF
            val g = rgba[srcIdx++].toInt() and 0xFF
            val b = rgba[srcIdx++].toInt() and 0xFF
            srcIdx++ // skip alpha
            pixels[i] = (0xFF shl 24) or (r shl 16) or (g shl 8) or b
        }

        val bitmap = Bitmap.createBitmap(pixels, width, height, Bitmap.Config.ARGB_8888)
        File(restoredPath).parentFile?.mkdirs()
        FileOutputStream(restoredPath).use { out ->
            if (!bitmap.compress(Bitmap.CompressFormat.JPEG, restoredQuality.coerceIn(1, 100), out)) {
                bitmap.recycle()
                throw IllegalStateException("Failed to compress restored JPEG.")
            }
            out.flush()
        }

        val longest = max(width, height)
        val thumbBitmap = if (longest > thumbMaxEdge && thumbMaxEdge > 0) {
            val scale = thumbMaxEdge.toFloat() / longest.toFloat()
            val tw = max(1, (width * scale).roundToInt())
            val th = max(1, (height * scale).roundToInt())
            Bitmap.createScaledBitmap(bitmap, tw, th, true)
        } else {
            bitmap
        }

        File(thumbnailPath).parentFile?.mkdirs()
        FileOutputStream(thumbnailPath).use { out ->
            if (!thumbBitmap.compress(Bitmap.CompressFormat.JPEG, thumbQuality.coerceIn(1, 100), out)) {
                if (thumbBitmap !== bitmap) thumbBitmap.recycle()
                bitmap.recycle()
                throw IllegalStateException("Failed to compress thumbnail JPEG.")
            }
            out.flush()
        }
        if (thumbBitmap !== bitmap) thumbBitmap.recycle()
        bitmap.recycle()
        return true
    }

    private fun savePdfToDownloads(bytes: ByteArray, rawName: String): Map<String, String> {
        val fileName = if (rawName.lowercase().endsWith(".pdf")) rawName else "$rawName.pdf"
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val resolver = applicationContext.contentResolver
            val values = ContentValues().apply {
                put(MediaStore.MediaColumns.DISPLAY_NAME, fileName)
                put(MediaStore.MediaColumns.MIME_TYPE, "application/pdf")
                put(MediaStore.MediaColumns.RELATIVE_PATH, "${Environment.DIRECTORY_DOWNLOADS}/Papero")
                put(MediaStore.MediaColumns.IS_PENDING, 1)
            }
            val uri = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
                ?: throw IllegalStateException("Could not create file in Downloads/Papero.")
            resolver.openOutputStream(uri)?.use { stream ->
                stream.write(bytes)
                stream.flush()
            } ?: throw IllegalStateException("Could not open output stream for PDF.")

            values.clear()
            values.put(MediaStore.MediaColumns.IS_PENDING, 0)
            resolver.update(uri, values, null, null)

            var resolvedName = fileName
            resolver.query(
                uri,
                arrayOf(MediaStore.MediaColumns.DISPLAY_NAME),
                null,
                null,
                null,
            )?.use { cursor ->
                if (cursor.moveToFirst()) {
                    val idx = cursor.getColumnIndex(MediaStore.MediaColumns.DISPLAY_NAME)
                    if (idx >= 0 && !cursor.isNull(idx)) {
                        resolvedName = cursor.getString(idx)
                    }
                }
            }
            mapOf(
                "displayPath" to "Downloads/Papero/$resolvedName",
                "uri" to uri.toString(),
            )
        } else {
            @Suppress("DEPRECATION")
            val downloads = Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS)
            val targetDir = File(downloads, "Papero")
            if (!targetDir.exists()) targetDir.mkdirs()
            var outFile = File(targetDir, fileName)
            if (outFile.exists()) {
                val base = fileName.replace(Regex("\\.pdf$", RegexOption.IGNORE_CASE), "")
                var counter = 1
                while (outFile.exists()) {
                    outFile = File(targetDir, "$base ($counter).pdf")
                    counter++
                }
            }
            outFile.writeBytes(bytes)
            mapOf(
                "displayPath" to "Downloads/Papero/${outFile.name}",
                "uri" to outFile.absolutePath,
            )
        }
    }
}
