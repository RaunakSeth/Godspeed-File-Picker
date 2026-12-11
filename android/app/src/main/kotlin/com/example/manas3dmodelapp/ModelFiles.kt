package com.example.manas3dmodelapp

import android.app.Activity
import android.content.ClipData
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.OpenableColumns
import androidx.core.content.FileProvider
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException
import java.util.concurrent.Executors

internal class ModelFiles(
    private val activity: Activity,
    messenger: BinaryMessenger
) {
    private val channel = MethodChannel(messenger, "godspeed/model_files")
    private val main = Handler(Looper.getMainLooper())
    private val io = Executors.newSingleThreadExecutor()
    private val incoming = mutableListOf<Map<String, Any>>()
    private var export: Pair<File, MethodChannel.Result>? = null

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "takeIncoming" -> {
                    result.success(incoming.toList())
                    incoming.clear()
                }
                "export", "share" -> {
                    val path = call.argument<String>("path")
                    val name = call.argument<String>("name")
                    if (path == null || name.isNullOrBlank()) {
                        result.error("BAD_INPUT", "Missing model path or name.", null)
                        return@setMethodCallHandler
                    }
                    val file = File(path)
                    if (call.method == "share") share(file, safeName(name), result)
                    else beginExport(file, safeName(name), result)
                }
                else -> result.notImplemented()
            }
        }
    }

    fun receive(intent: Intent) {
        val uris = when (intent.action) {
            Intent.ACTION_VIEW -> listOfNotNull(intent.data)
            Intent.ACTION_SEND -> listOfNotNull(stream(intent))
            Intent.ACTION_SEND_MULTIPLE -> streams(intent)
            else -> return
        }.distinct().filter { it.scheme == "content" }
        if (uris.isEmpty()) return

        io.execute {
            var directory: File? = null
            val message = try {
                val staging = temporaryDirectory(activity.cacheDir, "incoming-")
                directory = staging
                val files = uris.mapIndexed { index, uri ->
                    val name = displayName(uri)
                    val target = File(File(staging, index.toString()).apply { mkdir() }, name)
                    val input = activity.contentResolver.openInputStream(uri)
                        ?: throw IOException("The file provider did not open $name.")
                    input.use { source -> target.outputStream().use { source.copyTo(it) } }
                    mapOf("name" to name, "path" to target.path)
                }
                mapOf("directory" to staging.path, "files" to files)
            } catch (error: Exception) {
                directory?.deleteRecursively()
                mapOf("error" to (error.message ?: "Could not open shared model."))
            }
            main.post {
                incoming.add(message)
                channel.invokeMethod("incomingAvailable", null)
            }
        }
    }

    @Suppress("DEPRECATION")
    private fun stream(intent: Intent): Uri? =
        if (Build.VERSION.SDK_INT >= 33) intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
        else intent.getParcelableExtra(Intent.EXTRA_STREAM)

    @Suppress("DEPRECATION")
    private fun streams(intent: Intent): List<Uri> =
        if (Build.VERSION.SDK_INT >= 33) {
            intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM, Uri::class.java).orEmpty()
        } else {
            intent.getParcelableArrayListExtra<Uri>(Intent.EXTRA_STREAM).orEmpty()
        }

    private fun displayName(uri: Uri): String {
        val name = activity.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME),
            null, null, null)?.use { cursor ->
            if (cursor.moveToFirst()) cursor.getString(0) else null
        }
        return safeName(name ?: uri.lastPathSegment ?: "model")
    }

    private fun safeName(name: String): String =
        name.substringAfterLast('/').substringAfterLast('\\')
            .takeUnless { it.isBlank() || it == "." || it == ".." } ?: "model"

    private fun temporaryDirectory(parent: File, prefix: String): File {
        val directory = File(parent, prefix + java.util.UUID.randomUUID())
        if (!directory.mkdir()) throw IOException("Could not create a temporary folder.")
        return directory
    }

    private fun mime(name: String) = if (name.endsWith(".gltf", true)) {
        "model/gltf+json"
    } else "model/gltf-binary"

    private fun share(file: File, name: String, result: MethodChannel.Result) {
        io.execute {
            try {
                val root = File(activity.cacheDir, "model-shares").apply { mkdirs() }
                val cutoff = System.currentTimeMillis() - 86_400_000L
                root.listFiles()?.filter { it.lastModified() < cutoff }?.forEach { it.deleteRecursively() }
                val staged = File(temporaryDirectory(root, "share-"), name)
                file.copyTo(staged)
                val uri = FileProvider.getUriForFile(activity, "${activity.packageName}.models", staged)
                main.post {
                    runCatching {
                        val intent = Intent(Intent.ACTION_SEND).apply {
                            type = mime(name)
                            putExtra(Intent.EXTRA_STREAM, uri)
                            clipData = ClipData.newRawUri(name, uri)
                            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                        }
                        activity.startActivity(Intent.createChooser(intent, null))
                    }.onSuccess { result.success(true) }
                        .onFailure { result.error("SHARE_FAILED", it.message, null) }
                }
            } catch (error: Exception) {
                main.post { result.error("SHARE_FAILED", error.message, null) }
            }
        }
    }

    @Suppress("DEPRECATION")
    private fun beginExport(file: File, name: String, result: MethodChannel.Result) {
        if (export != null) {
            result.error("EXPORT_BUSY", "An export is already open.", null)
            return
        }
        val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = mime(name)
            putExtra(Intent.EXTRA_TITLE, name)
        }
        try {
            export = file to result
            activity.startActivityForResult(intent, EXPORT_REQUEST)
        } catch (error: Exception) {
            export = null
            result.error("EXPORT_FAILED", error.message, null)
        }
    }

    fun onActivityResult(request: Int, code: Int, data: Intent?) {
        if (request != EXPORT_REQUEST) return
        val (file, result) = export ?: return
        export = null
        val uri = data?.data
        if (code != Activity.RESULT_OK || uri == null) {
            result.success(false)
            return
        }
        io.execute {
            try {
                val output = activity.contentResolver.openOutputStream(uri, "wt")
                    ?: throw IOException("The destination could not be opened.")
                output.use { target -> file.inputStream().use { it.copyTo(target) } }
                main.post { result.success(true) }
            } catch (error: Exception) {
                main.post { result.error("EXPORT_FAILED", error.message, null) }
            }
        }
    }

    fun close() {
        channel.setMethodCallHandler(null)
        export?.second?.success(false)
        export = null
        io.shutdown()
    }

    companion object {
        private const val EXPORT_REQUEST = 4371
    }
}
