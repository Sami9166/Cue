package com.cue.cue

import android.app.Activity
import android.content.ContentValues
import android.content.Intent
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileInputStream
import java.util.concurrent.Executors

/**
 * Gallery access for takes (design 5.5, 5.8): save into Movies/Cue, check, delete, share.
 * Channel "cue/media". Every saved video is addressed by its MediaStore content URI.
 */
class CueMedia(private val activity: Activity) : MethodChannel.MethodCallHandler {
    companion object {
        const val CHANNEL = "cue/media"
        const val DELETE_REQUEST = 4107
        private const val FOLDER = "Cue"
    }

    private var pendingDelete: MethodChannel.Result? = null
    private val resolver get() = activity.contentResolver
    private val io = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())

    /** File work runs off the main thread (a long take is hundreds of MB); replies go back on it. */
    private fun background(result: MethodChannel.Result, work: () -> Any?) = io.execute {
        try {
            val value = work()
            main.post { result.success(value) }
        } catch (e: Exception) {
            main.post { result.error("media", e.message ?: e.toString(), null) }
        }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "saveVideo" -> {
                    val path = call.argument<String>("path")!!
                    val name = call.argument<String>("name")!!
                    background(result) { saveVideo(path, name) }
                }
                "exists" -> {
                    val uri = Uri.parse(call.argument<String>("uri")!!)
                    background(result) { exists(uri) }
                }
                "durationMs" -> {
                    val path = call.argument<String>("path")!!
                    background(result) { durationMs(path) }
                }
                "delete" -> delete(call.argument<List<String>>("uris")!!.map(Uri::parse), result)
                "share" -> {
                    share(Uri.parse(call.argument<String>("uri")!!))
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        } catch (e: Exception) {
            result.error("media", e.message ?: e.toString(), null)
        }
    }

    /** Copies [path] into the gallery as "<name>.mp4" (or "<name> (2).mp4" …). Returns {uri, name}. */
    private fun saveVideo(path: String, name: String): Map<String, String> {
        val src = File(path)
        require(src.isFile && src.length() > 0) { "임시 영상 파일이 없어요." }
        val finalName = uniqueName(name)
        val uri: Uri
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val values = ContentValues().apply {
                put(MediaStore.Video.Media.DISPLAY_NAME, "$finalName.mp4")
                put(MediaStore.Video.Media.MIME_TYPE, "video/mp4")
                put(MediaStore.Video.Media.RELATIVE_PATH, "${Environment.DIRECTORY_MOVIES}/$FOLDER")
                put(MediaStore.Video.Media.IS_PENDING, 1)
            }
            uri = resolver.insert(MediaStore.Video.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY), values)
                ?: error("갤러리에 저장하지 못했어요.")
            try {
                resolver.openOutputStream(uri)!!.use { out -> FileInputStream(src).use { it.copyTo(out) } }
                resolver.update(uri, ContentValues().apply { put(MediaStore.Video.Media.IS_PENDING, 0) }, null, null)
            } catch (e: Exception) {
                resolver.delete(uri, null, null)
                throw e
            }
        } else {
            @Suppress("DEPRECATION")
            val dir = File(Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_MOVIES), FOLDER).apply { mkdirs() }
            val dst = File(dir, "$finalName.mp4")
            src.copyTo(dst)
            val values = ContentValues().apply {
                put(MediaStore.Video.Media.DISPLAY_NAME, dst.name)
                put(MediaStore.Video.Media.MIME_TYPE, "video/mp4")
                @Suppress("DEPRECATION") put(MediaStore.Video.Media.DATA, dst.absolutePath)
            }
            uri = resolver.insert(MediaStore.Video.Media.EXTERNAL_CONTENT_URI, values) ?: run {
                dst.delete()
                error("갤러리에 저장하지 못했어요.")
            }
        }
        return mapOf("uri" to uri.toString(), "name" to (displayName(uri) ?: finalName))
    }

    /** The name MediaStore actually gave the file (it renames on clashes we cannot see), without ".mp4". */
    private fun displayName(uri: Uri): String? = try {
        resolver.query(uri, arrayOf(MediaStore.Video.Media.DISPLAY_NAME), null, null, null)?.use {
            if (it.moveToFirst()) it.getString(0)?.removeSuffix(".mp4") else null
        }
    } catch (_: Exception) {
        null
    }

    private fun uniqueName(name: String): String {
        var candidate = name
        var n = 2
        while (nameTaken("$candidate.mp4")) candidate = "$name (${n++})"
        return candidate
    }

    private fun nameTaken(fileName: String): Boolean {
        val (selection, args) = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            "${MediaStore.Video.Media.DISPLAY_NAME}=? AND ${MediaStore.Video.Media.RELATIVE_PATH}=?" to
                arrayOf(fileName, "${Environment.DIRECTORY_MOVIES}/$FOLDER/")
        } else {
            @Suppress("DEPRECATION")
            "${MediaStore.Video.Media.DATA}=?" to
                arrayOf(File(File(Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_MOVIES), FOLDER), fileName).absolutePath)
        }
        resolver.query(MediaStore.Video.Media.EXTERNAL_CONTENT_URI, arrayOf(MediaStore.Video.Media._ID), selection, args, null).use {
            return it != null && it.moveToFirst()
        }
    }

    /** False only when MediaStore says the row is gone; a file we may not read counts as present. */
    private fun exists(uri: Uri): Boolean = try {
        resolver.query(uri, arrayOf(MediaStore.Video.Media._ID), null, null, null).use { it == null || it.moveToFirst() }
    } catch (_: SecurityException) {
        true
    } catch (_: Exception) {
        false
    }

    private fun durationMs(path: String): Int {
        val r = MediaMetadataRetriever()
        return try {
            r.setDataSource(path)
            r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toInt() ?: 0
        } finally {
            r.release()
        }
    }

    /** Android 11+: one system confirmation for all [uris]. Already-missing files count as deleted. */
    private fun delete(uris: List<Uri>, result: MethodChannel.Result) {
        val present = uris.filter(::exists)
        if (present.isEmpty()) return result.success(true)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            val request = MediaStore.createDeleteRequest(resolver, present)
            activity.startIntentSenderForResult(request.intentSender, DELETE_REQUEST, null, 0, 0, 0)
            // Only after the system dialog launched; a throw above is answered by onMethodCall.
            pendingDelete?.success(false)
            pendingDelete = result
        } else {
            present.forEach { resolver.delete(it, null, null) }
            result.success(true)
        }
    }

    fun onActivityResult(requestCode: Int, resultCode: Int): Boolean {
        if (requestCode != DELETE_REQUEST) return false
        pendingDelete?.success(resultCode == Activity.RESULT_OK)
        pendingDelete = null
        return true
    }

    private fun share(uri: Uri) {
        val send = Intent(Intent.ACTION_SEND).apply {
            type = "video/mp4"
            putExtra(Intent.EXTRA_STREAM, uri)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        activity.startActivity(Intent.createChooser(send, null))
    }
}
