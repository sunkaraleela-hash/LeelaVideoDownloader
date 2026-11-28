package com.example.leelavideodownloader

import android.content.ContentValues
import android.content.pm.PackageManager
import android.media.MediaScannerConnection
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import com.yausername.ffmpeg.FFmpeg
import com.yausername.youtubedl_android.YoutubeDL
import com.yausername.youtubedl_android.YoutubeDLRequest
import java.io.File
import java.util.UUID
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    private val methodChannelName = "com.example.leelavideodownloader/downloads"
    private val eventChannelName = "com.example.leelavideodownloader/download_progress"
    private val worker = Executors.newSingleThreadExecutor()
    @Volatile private var progressSink: EventChannel.EventSink? = null
    @Volatile private var engineInitialized = false
    private var nextYtDlpUpdateAttemptAt = 0L
    private var pendingLegacyPublish: Pair<File, MethodChannel.Result>? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, methodChannelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "createStagingDirectory" -> try {
                        result.success(createStagingDirectory().absolutePath)
                    } catch (error: Exception) {
                        result.error("DOWNLOAD_STORAGE_ERROR", error.message, null)
                    }
                    "getVideoInfo" -> {
                        val url = call.argument<String>("url")
                        if (url.isNullOrBlank()) {
                            result.error("INVALID_ARGUMENT", "Missing video URL", null)
                        } else {
                            worker.execute {
                                try {
                                    ensureDownloaderInitialized()
                                    val request = YoutubeDLRequest(url).apply {
                                        addOption("--no-playlist")
                                        addOption("--no-warnings")
                                    }
                                    val info = YoutubeDL.getInstance().getInfo(request)
                                    runOnUiThread {
                                        result.success(
                                            mapOf(
                                                "title" to (info.title ?: "తెలియని వీడియో"),
                                                "thumbnail" to info.thumbnail,
                                                "uploader" to info.uploader,
                                                "duration" to info.duration,
                                                "width" to info.width,
                                                "height" to info.height,
                                            ),
                                        )
                                    }
                                } catch (error: Exception) {
                                    sendError(result, "VIDEO_INFO_ERROR", error)
                                }
                            }
                        }
                    }
                    "downloadAndroid" -> {
                        val url = call.argument<String>("url")
                        val format = call.argument<String>("format")
                        val quality = call.argument<String>("quality") ?: "Best available"
                        val outputFormat = call.argument<String>("outputFormat") ?: "mp4"
                        val stagingPath = call.argument<String>("stagingDirectory")
                        if (url.isNullOrBlank() || format.isNullOrBlank() || stagingPath.isNullOrBlank()) {
                            result.error("INVALID_ARGUMENT", "Missing download options", null)
                        } else {
                            worker.execute {
                                try {
                                    ensureDownloaderInitialized()
                                    val staging = File(stagingPath).canonicalFile
                                    val privateRoot = File(filesDir, "downloads").canonicalPath + File.separator
                                    require(staging.isDirectory && staging.path.startsWith(privateRoot)) {
                                        "Invalid app-private staging folder"
                                    }
                                    // Pass the packaged FFmpeg binary explicitly. This also keeps
                                    // format merging and the MP3/AVI post-processors working when
                                    // yt-dlp's bundled Python runtime does not discover it via PATH.
                                    val ffmpegBinary = File(applicationInfo.nativeLibraryDir, "libffmpeg.so")
                                    require(ffmpegBinary.isFile && ffmpegBinary.canExecute()) {
                                        "Bundled FFmpeg is unavailable for this Android build."
                                    }
                                    val outputTemplate = File(staging, "LeelaVideo_%(id)s.%(ext)s")
                                    val request = YoutubeDLRequest(url).apply {
                                        addOption("--newline")
                                        addOption("--no-warnings")
                                        addOption("--no-playlist")
                                        addOption("--ffmpeg-location", ffmpegBinary.absolutePath)
                                        addOption("--format", format)
                                        when (quality) {
                                            "MP3 only" -> {
                                                addOption("--extract-audio")
                                                addOption("--audio-format", "mp3")
                                                addOption("--audio-quality", "320K")
                                            }
                                            "AVI — DVD/TV" -> {
                                                addOption("--recode-video", "avi")
                                                addOption(
                                                    "--postprocessor-args",
                                                    "VideoConvertor:-c:v mpeg4 -vtag XVID -q:v 5 -vf scale='min(720,iw)':-2 -c:a libmp3lame -b:a 192k -ac 2 -ar 44100",
                                                )
                                            }
                                            else -> addOption("--remux-video", outputFormat)
                                        }
                                        addOption("--output", outputTemplate.absolutePath)
                                    }
                                    val processId = UUID.randomUUID().toString()
                                    val response = YoutubeDL.getInstance().execute(
                                        request,
                                        processId,
                                    ) { progress, _, line ->
                                        runOnUiThread {
                                            progressSink?.success(
                                                mapOf("progress" to progress, "line" to line),
                                            )
                                        }
                                    }
                                    val completed = staging.listFiles()
                                        ?.filter { it.isFile && !it.name.endsWith(".part") && !it.name.endsWith(".ytdl") }
                                        .orEmpty()
                                    require(response.exitCode == 0 && completed.size == 1) {
                                        response.err.ifBlank { "Expected one completed video in staging." }
                                    }
                                    runOnUiThread { result.success(completed.single().absolutePath) }
                                } catch (error: Exception) {
                                    sendError(result, "DOWNLOAD_ERROR", error)
                                }
                            }
                        }
                    }
                    "publishDownload" -> {
                        val path = call.argument<String>("path")
                        if (path.isNullOrBlank()) {
                            result.error("INVALID_ARGUMENT", "Missing download path", null)
                        } else if (
                            Build.VERSION.SDK_INT < Build.VERSION_CODES.Q &&
                            checkSelfPermission(android.Manifest.permission.WRITE_EXTERNAL_STORAGE) != PackageManager.PERMISSION_GRANTED
                        ) {
                            pendingLegacyPublish = File(path) to result
                            requestPermissions(
                                arrayOf(android.Manifest.permission.WRITE_EXTERNAL_STORAGE),
                                LEGACY_STORAGE_PERMISSION_REQUEST,
                            )
                        } else {
                            worker.execute {
                                try {
                                    val name = publishDownload(File(path))
                                    runOnUiThread { result.success(name) }
                                } catch (error: Exception) {
                                    sendError(result, "DOWNLOAD_STORAGE_ERROR", error)
                                }
                            }
                        }
                    }
                    else -> result.notImplemented()
                }
            }
        EventChannel(flutterEngine.dartExecutor.binaryMessenger, eventChannelName)
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    progressSink = events
                }

                override fun onCancel(arguments: Any?) {
                    progressSink = null
                }
            })
    }

    private fun ensureDownloaderInitialized() {
        if (!engineInitialized) {
            YoutubeDL.getInstance().init(applicationContext)
            FFmpeg.getInstance().init(applicationContext)
            engineInitialized = true
        }

        val now = System.currentTimeMillis()
        if (now < nextYtDlpUpdateAttemptAt) return
        try {
            val status = YoutubeDL.getInstance().updateYoutubeDL(
                applicationContext,
                YoutubeDL.UpdateChannel.STABLE,
            )
            nextYtDlpUpdateAttemptAt = now + YTDLP_UPDATE_INTERVAL_MS
            android.util.Log.i(LOG_TAG, "yt-dlp stable update: $status")
        } catch (error: Exception) {
            // Keep downloads for other supported sites usable if GitHub is unavailable.
            nextYtDlpUpdateAttemptAt = now + YTDLP_UPDATE_RETRY_INTERVAL_MS
            android.util.Log.w(LOG_TAG, "Could not update yt-dlp; using the bundled version", error)
        }
    }

    private fun createStagingDirectory(): File {
        val staging = File(filesDir, "downloads/${UUID.randomUUID()}")
        check(staging.mkdirs() || staging.isDirectory) {
            "Could not create app-private staging folder"
        }
        return staging
    }

    private fun publishDownload(source: File): String {
        val completedFile = source.canonicalFile
        val privateRoot = File(filesDir, "downloads").canonicalPath + File.separator
        require(completedFile.path.startsWith(privateRoot)) { "Source is outside app-private staging" }
        require(completedFile.isFile && completedFile.canRead()) { "Completed video is not readable" }
        val safeName = sanitizeFilename(completedFile.name)
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            return publishLegacyDownload(completedFile, safeName)
        }
        val mimeType = when (source.extension.lowercase()) {
            "mp4" -> "video/mp4"
            "mkv" -> "video/x-matroska"
            "webm" -> "video/webm"
            "mov" -> "video/quicktime"
            "mp3" -> "audio/mpeg"
            "avi" -> "video/x-msvideo"
            else -> "application/octet-stream"
        }
        val collection = MediaStore.Downloads.EXTERNAL_CONTENT_URI
        val values = ContentValues().apply {
            put(MediaStore.MediaColumns.DISPLAY_NAME, safeName)
            put(MediaStore.MediaColumns.MIME_TYPE, mimeType)
            put(MediaStore.MediaColumns.RELATIVE_PATH, "${Environment.DIRECTORY_DOWNLOADS}/LeelaVideoDownloader")
            put(MediaStore.MediaColumns.IS_PENDING, 1)
        }
        val uri = contentResolver.insert(collection, values)
            ?: throw IllegalStateException("Android could not create the Downloads entry")
        try {
            contentResolver.openOutputStream(uri, "w").use { output ->
                requireNotNull(output) { "Android could not open the Downloads entry" }
                completedFile.inputStream().use { input -> input.copyTo(output) }
            }
            val ready = ContentValues().apply {
                put(MediaStore.MediaColumns.IS_PENDING, 0)
            }
            contentResolver.update(uri, ready, null, null)
            completedFile.parentFile?.deleteRecursively()
            return File(
                Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS),
                "LeelaVideoDownloader/$safeName",
            ).absolutePath
        } catch (error: Exception) {
            contentResolver.delete(uri, null, null)
            throw error
        }
    }

    private fun publishLegacyDownload(source: File, safeName: String): String {
        val folder = File(
            Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS),
            "LeelaVideoDownloader",
        )
        check(folder.isDirectory || folder.mkdirs()) { "Could not create Downloads folder" }
        var destination = File(folder, safeName)
        var suffix = 1
        while (destination.exists()) {
            val extension = destination.extension.takeIf { it.isNotEmpty() }?.let { ".$it" }.orEmpty()
            val base = safeName.removeSuffix(extension)
            destination = File(folder, "$base ($suffix)$extension")
            suffix++
        }
        source.copyTo(destination)
        source.parentFile?.deleteRecursively()
        MediaScannerConnection.scanFile(this, arrayOf(destination.absolutePath), null, null)
        return destination.name
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != LEGACY_STORAGE_PERMISSION_REQUEST) return
        val pending = pendingLegacyPublish ?: return
        pendingLegacyPublish = null
        val (source, result) = pending
        if (grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED) {
            worker.execute {
                try {
                    val name = publishDownload(source)
                    runOnUiThread { result.success(name) }
                } catch (error: Exception) {
                    sendError(result, "DOWNLOAD_STORAGE_ERROR", error)
                }
            }
        } else {
            result.error("STORAGE_PERMISSION_DENIED", "Storage permission was denied", null)
        }
    }

    private fun sanitizeFilename(input: String): String {
        val leaf = input.substringAfterLast('/').substringAfterLast('\\')
        val safe = leaf
            .map { character ->
                if (character.code < 32 || character.code == 127 || character in "<>:\"|?*") '_'
                else character
            }
            .joinToString("")
            .trim().trim('.', ' ')
            .take(180)
        return safe.ifBlank { "LeelaVideo_download" }
    }

    private fun sendError(result: MethodChannel.Result, code: String, error: Exception) {
        runOnUiThread { result.error(code, error.message ?: error.toString(), null) }
    }

    companion object {
        private const val LEGACY_STORAGE_PERMISSION_REQUEST = 2048
        private const val YTDLP_UPDATE_INTERVAL_MS = 6 * 60 * 60 * 1000L
        private const val YTDLP_UPDATE_RETRY_INTERVAL_MS = 5 * 60 * 1000L
        private const val LOG_TAG = "LeelaVideoDownloader"
    }
}
