package dev.papero.papero_scan

import android.content.ContentValues
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    private val channelName = "dev.papero.papero_scan/storage"

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "savePdfToDownloads" -> {
                        val bytes = call.argument<ByteArray>("bytes")
                        val rawName = call.argument<String>("fileName") ?: "papero_scan.pdf"
                        if (bytes == null) {
                            result.error("INVALID_ARGS", "Missing PDF bytes.", null)
                            return@setMethodCallHandler
                        }
                        try {
                            val saved = savePdfToDownloads(bytes, rawName)
                            result.success(saved)
                        } catch (e: Exception) {
                            result.error("SAVE_FAILED", e.message ?: "Failed to save PDF.", null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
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
                val base = fileName.removeSuffix(".pdf")
                var counter = 1
                while (outFile.exists()) {
                    outFile = File(targetDir, "${base}_$counter.pdf")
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
