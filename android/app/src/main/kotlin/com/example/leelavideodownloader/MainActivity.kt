package com.example.leelavideodownloader

import android.content.ContentValues
import android.content.Intent
import android.content.pm.PackageManager
import android.media.MediaScannerConnection
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import android.provider.DocumentsContract
import android.net.Uri
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import com.yausername.ffmpeg.FFmpeg
import com.yausername.youtubedl_android.YoutubeDL
import com.yausername.youtubedl_android.YoutubeDLRequest
import java.io.File
import java.net.HttpURLConnection
import java.net.URL
import org.json.JSONObject
import java.util.UUID
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    private val methodChannelName = "com.example.leelavideodownloader/downloads"
    private val eventChannelName = "com.example.leelavideodownloader/download_progress"
    private val worker = Executors.newSingleThreadExecutor()
    private val updateWorker = Executors.newSingleThreadExecutor()
    @Volatile private var progressSink: EventChannel.EventSink? = null
    @Volatile private var engineInitialized = false
    private var nextYtDlpUpdateAttemptAt = 0L
    private var pendingLegacyPublish: Pair<File, MethodChannel.Result>? = null
    private var pendingFolderPickerResult: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, methodChannelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "checkAndroidUpdate" -> updateWorker.execute {
                        try {
                            val connection = URL(LATEST_RELEASE_API).openConnection() as HttpURLConnection
                            connection.connectTimeout = 8000
                            connection.readTimeout = 8000
                            connection.setRequestProperty("Accept", "application/vnd.github+json")
                            connection.setRequestProperty("User-Agent", "LeelaVideoDownloader-Android")
                            val release = connection.inputStream.bufferedReader().use { JSONObject(it.readText()) }
                            connection.disconnect()
                            val version = release.optString("tag_name").removePrefix("v")
                            val apkUrl = release.optJSONArray("assets")?.let { assets ->
                                (0 until assets.length()).asSequence()
                                    .map { assets.getJSONObject(it) }
                                    .firstOrNull { it.optString("name").endsWith(".apk", ignoreCase = true) }
                                    ?.optString("browser_download_url")
                            }
                            val currentVersion = packageManager.getPackageInfo(packageName, 0).versionName.orEmpty()
                            val prefs = getSharedPreferences(UPDATE_PREFS, MODE_PRIVATE)
                            val skippedVersion = prefs.getString("version", "").orEmpty()
                            val skipCount = if (skippedVersion == version) prefs.getInt("skip_count", 0) else 0
                            val available = !apkUrl.isNullOrBlank() && compareVersions(version, currentVersion) > 0
                            runOnUiThread {
                                result.success(mapOf(
                                    "updateAvailable" to available,
                                    "version" to version,
                                    "apkUrl" to (apkUrl ?: ""),
                                    "required" to (skipCount >= 3),
                                    "skipCount" to skipCount,
                                ))
                            }
                        } catch (error: Exception) {
                            runOnUiThread { result.success(mapOf("updateAvailable" to false)) }
                        }
                    }
                    "skipAndroidUpdate" -> {
                        val version = call.argument<String>("version").orEmpty()
                        val prefs = getSharedPreferences(UPDATE_PREFS, MODE_PRIVATE)
                        val oldCount = if (prefs.getString("version", "") == version) prefs.getInt("skip_count", 0) else 0
                        prefs.edit().putString("version", version).putInt("skip_count", oldCount + 1).apply()
                        result.success(null)
                    }
                    "openAndroidUpdate" -> try {
                        val url = call.argument<String>("url").orEmpty()
                        val uri = Uri.parse(url)
                        require(uri.scheme == "https" && uri.host == "github.com") { "Invalid update URL" }
                        startActivity(Intent(Intent.ACTION_VIEW, uri))
                        result.success(null)
                    } catch (error: Exception) {
                        result.error("UPDATE_OPEN_ERROR", error.message, null)
                    }
                    "getSaveFolder" -> {
                        val treeUri = savedFolderUri()
                        result.success(
                            mapOf(
                                "custom" to (treeUri != null),
                                "displayPath" to (treeUri?.let(::folderDisplayPath) ?: DEFAULT_SAVE_FOLDER),
                            ),
                        )
                    }
                    "chooseSaveFolder" -> {
                        if (pendingFolderPickerResult != null) {
                            result.error("FOLDER_SELECTION_BUSY", "Folder picker is already open", null)
                        } else {
                            try {
                                pendingFolderPickerResult = result
                                val intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
                                    addFlags(
                                        Intent.FLAG_GRANT_READ_URI_PERMISSION or
                                            Intent.FLAG_GRANT_WRITE_URI_PERMISSION or
                                            Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION or
                                            Intent.FLAG_GRANT_PREFIX_URI_PERMISSION,
                                    )
                                }
                                startActivityForResult(intent, SAVE_FOLDER_PICKER_REQUEST)
                            } catch (error: Exception) {
                                pendingFolderPickerResult = null
                                result.error("FOLDER_SELECTION_ERROR", error.message, null)
                            }
                        }
                    }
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
                                        addOption("--dump-single-json")
                                        addOption("--no-playlist")
                                        addOption("--no-warnings")
                                    }
                                    // Parse yt-dlp's JSON directly instead of the library's strict
                                    // VideoInfo mapper, which can reject newly added yt-dlp fields.
                                    val response = YoutubeDL.getInstance().execute(request, null, null)
                                    val output = response.out.trim()
                                    val jsonStart = output.indexOf('{')
                                    val jsonEnd = output.lastIndexOf('}')
                                    require(jsonStart >= 0 && jsonEnd > jsonStart) {
                                        "yt-dlp did not return video metadata."
                                    }
                                    val info = JSONObject(output.substring(jsonStart, jsonEnd + 1))
                                    val duration = if (info.isNull("duration")) null else
                                        info.optDouble("duration", Double.NaN).takeIf { it.isFinite() }
                                    val thumbnail = info.optString("thumbnail")
                                        .takeIf { it.isNotBlank() && it != "null" }
                                    val uploader = info.optString("uploader")
                                        .ifBlank { info.optString("channel") }
                                        .takeIf { it.isNotBlank() && it != "null" }
                                    runOnUiThread {
                                        result.success(
                                            mapOf(
                                                "title" to info.optString("title", "తెలియని వీడియో"),
                                                "thumbnail" to thumbnail,
                                                "uploader" to uploader,
                                                "duration" to duration,
                                                "width" to info.optInt("width").takeIf { info.has("width") && !info.isNull("width") },
                                                "height" to info.optInt("height").takeIf { info.has("height") && !info.isNull("height") },
                                            ),
                                        )
                                    }
                                } catch (error: Exception) {
                                    sendError(result, "VIDEO_INFO_ERROR", error)
                                } catch (error: LinkageError) {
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
                                                    // Source is already capped to <=480p by the format selector.
                                                    "VideoConvertor:-c:v mpeg4 -vtag XVID -q:v 5 -c:a libmp3lame -b:a 192k -ac 2 -ar 44100",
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
                            savedFolderUri() == null &&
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
        val selectedFolder = savedFolderUri()
        if (selectedFolder != null) {
            return publishToSelectedFolder(completedFile, safeName, selectedFolder)
        }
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

    private fun publishToSelectedFolder(source: File, safeName: String, treeUri: Uri): String {
        val hasWriteGrant = contentResolver.persistedUriPermissions.any {
            it.uri == treeUri && it.isWritePermission
        }
        check(hasWriteGrant) { "Selected folder permission expired. Please choose the folder again." }
        val documentId = DocumentsContract.getTreeDocumentId(treeUri)
        val parentUri = DocumentsContract.buildDocumentUriUsingTree(treeUri, documentId)
        val mimeType = when (source.extension.lowercase()) {
            "mp4" -> "video/mp4"
            "mkv" -> "video/x-matroska"
            "webm" -> "video/webm"
            "mov" -> "video/quicktime"
            "mp3" -> "audio/mpeg"
            "avi" -> "video/x-msvideo"
            else -> "application/octet-stream"
        }
        val destination = DocumentsContract.createDocument(contentResolver, parentUri, mimeType, safeName)
            ?: throw IllegalStateException("Android could not create the file in the selected folder")
        try {
            contentResolver.openOutputStream(destination, "w").use { output ->
                requireNotNull(output) { "Android could not open the file in the selected folder" }
                source.inputStream().use { input -> input.copyTo(output) }
            }
            source.parentFile?.deleteRecursively()
            return "${folderDisplayPath(treeUri).trimEnd('/')}/$safeName"
        } catch (error: Exception) {
            DocumentsContract.deleteDocument(contentResolver, destination)
            throw error
        }
    }

    private fun savedFolderUri(): Uri? {
        val value = getSharedPreferences(SAVE_FOLDER_PREFS, MODE_PRIVATE)
            .getString(SAVE_FOLDER_URI, null) ?: return null
        val uri = Uri.parse(value)
        val hasWriteGrant = contentResolver.persistedUriPermissions.any {
            it.uri == uri && it.isWritePermission
        }
        if (hasWriteGrant) return uri
        getSharedPreferences(SAVE_FOLDER_PREFS, MODE_PRIVATE).edit().remove(SAVE_FOLDER_URI).apply()
        return null
    }

    private fun folderDisplayPath(treeUri: Uri): String {
        val documentId = DocumentsContract.getTreeDocumentId(treeUri)
        val separator = documentId.indexOf(':')
        if (separator < 0) return "Selected folder ($documentId)"
        val volume = documentId.substring(0, separator)
        val relativePath = documentId.substring(separator + 1).trim('/')
        val root = if (volume.equals("primary", ignoreCase = true)) {
            "/storage/emulated/0"
        } else {
            "/storage/$volume"
        }
        return if (relativePath.isEmpty()) root else "$root/$relativePath"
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

    @Deprecated("Deprecated by Android, retained for the system folder picker callback")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != SAVE_FOLDER_PICKER_REQUEST) return
        val result = pendingFolderPickerResult ?: return
        pendingFolderPickerResult = null
        val uri = data?.data
        if (resultCode != RESULT_OK || uri == null) {
            result.success(null)
            return
        }
        try {
            val grantedFlags = (data?.flags ?: 0) and (
                Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION
            )
            contentResolver.takePersistableUriPermission(uri, grantedFlags)
            getSharedPreferences(SAVE_FOLDER_PREFS, MODE_PRIVATE)
                .edit()
                .putString(SAVE_FOLDER_URI, uri.toString())
                .apply()
            result.success(mapOf("displayPath" to folderDisplayPath(uri)))
        } catch (error: Exception) {
            result.error("FOLDER_SELECTION_ERROR", error.message, null)
        }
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

    private fun sendError(result: MethodChannel.Result, code: String, error: Throwable) {
        runOnUiThread { result.error(code, error.message ?: error.toString(), null) }
    }

    private fun compareVersions(left: String, right: String): Int {
        val a = left.substringBefore('-').split('.').map { it.toIntOrNull() ?: 0 }
        val b = right.substringBefore('-').split('.').map { it.toIntOrNull() ?: 0 }
        for (index in 0 until maxOf(a.size, b.size)) {
            val difference = (a.getOrElse(index) { 0 }).compareTo(b.getOrElse(index) { 0 })
            if (difference != 0) return difference
        }
        return 0
    }

    companion object {
        private const val LEGACY_STORAGE_PERMISSION_REQUEST = 2048
        private const val YTDLP_UPDATE_INTERVAL_MS = 6 * 60 * 60 * 1000L
        private const val YTDLP_UPDATE_RETRY_INTERVAL_MS = 5 * 60 * 1000L
        private const val LOG_TAG = "LeelaVideoDownloader"
        private const val UPDATE_PREFS = "android_update_prompt"
        private const val SAVE_FOLDER_PREFS = "android_save_folder"
        private const val SAVE_FOLDER_URI = "tree_uri"
        private const val DEFAULT_SAVE_FOLDER = "Downloads/LeelaVideoDownloader"
        private const val SAVE_FOLDER_PICKER_REQUEST = 2049
        private const val LATEST_RELEASE_API = "https://api.github.com/repos/sunkaraleela-hash/LeelaVideoDownloader/releases/latest"
    }
}
