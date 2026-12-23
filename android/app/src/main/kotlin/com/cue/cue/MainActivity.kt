package com.cue.cue

import android.app.UiModeManager
import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.ClipData
import android.content.Intent
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.provider.MediaStore
import android.provider.OpenableColumns
import android.os.Build
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var rehearsal: Rehearsal? = null
    private var paddleOcr: PaddleOcr? = null

    override fun onStop() {
        rehearsal?.stop()
        super.onStop()
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        rehearsal?.close()
        rehearsal = null
        paddleOcr?.close()
        paddleOcr = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    private var launchReady = false
    private val launchWaiters = mutableListOf<MethodChannel.Result>()

    override fun onCreate(savedInstanceState: Bundle?) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            // A platform fade would obscure the first Flutter logo frames.
            splashScreen.setOnExitAnimationListener {
                it.remove()
                finishLaunchWindow()
            }
        }
        super.onCreate(savedInstanceState)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        rehearsal = Rehearsal(applicationContext, flutterEngine.dartExecutor.binaryMessenger)
        val paddle = PaddleOcr(applicationContext)
        paddleOcr = paddle
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "cue/paddleOcr").setMethodCallHandler(paddle::handle)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "cue/galleryVideo").setMethodCallHandler(::mediaCall)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "cue/launch").setMethodCallHandler { call, result ->
            if (call.method == "nightMode") {
                // Android 12+ remembers this and draws the next launch splash in it.
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                    getSystemService(UiModeManager::class.java).setApplicationNightMode(
                        when (call.arguments) {
                            "dark" -> UiModeManager.MODE_NIGHT_YES
                            "light" -> UiModeManager.MODE_NIGHT_NO
                            else -> UiModeManager.MODE_NIGHT_AUTO
                        }
                    )
                }
                result.success(null)
            } else if (call.method != "waitUntilVisible") {
                result.notImplemented()
            } else if (launchReady) {
                window.decorView.postOnAnimation { result.success(null) }
            } else {
                launchWaiters.add(result)
            }
        }
    }

    private var videoPicker: MethodChannel.Result? = null

    private fun mediaCall(call: io.flutter.plugin.common.MethodCall, reply: MethodChannel.Result) {
        if (call.method == "pick") {
            if (videoPicker != null) {
                reply.error("busy", null, null)
                return
            }
            videoPicker = reply
            val document = Intent(Intent.ACTION_OPEN_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE).setType("video/*")
                .putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
            try {
                if (Build.VERSION.SDK_INT >= 33) {
                    try {
                        startActivityForResult(
                            Intent(MediaStore.ACTION_PICK_IMAGES).setType("video/*")
                                .putExtra(MediaStore.EXTRA_PICK_IMAGES_MAX, MediaStore.getPickImagesMaxLimit()),
                            903,
                        )
                    } catch (_: ActivityNotFoundException) {
                        startActivityForResult(document, 903)
                    }
                } else {
                    startActivityForResult(document, 903)
                }
            } catch (_: ActivityNotFoundException) {
                videoPicker = null
                reply.error("pickerUnavailable", null, null)
            }
            return
        }
        val uri = (call.arguments as? String)?.let(Uri::parse)
        if (uri == null || uri.scheme != "content") {
            reply.error("invalidVideo", null, null)
            return
        }
        when (call.method) {
            "exists" -> Thread {
                try {
                    val exists = contentResolver.openAssetFileDescriptor(uri, "r")?.use { true } ?: false
                    runOnUiThread { reply.success(exists) }
                } catch (_: java.io.FileNotFoundException) {
                    runOnUiThread { reply.success(false) }
                } catch (_: Exception) {
                    runOnUiThread { reply.error("videoUnavailable", null, null) }
                }
            }.start()
            "share" -> {
                try {
                    val send = Intent(Intent.ACTION_SEND).apply {
                        type = "video/*"
                        putExtra(Intent.EXTRA_STREAM, uri)
                        clipData = ClipData.newRawUri("video", uri)
                        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                    }
                    startActivity(Intent.createChooser(send, null))
                    reply.success(null)
                } catch (_: Exception) {
                    reply.error("shareFailed", null, null)
                }
            }
            else -> reply.notImplemented()
        }
    }

    @Deprecated("Receives the system picker result on FlutterActivity")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != 903) return
        val reply = videoPicker ?: return
        videoPicker = null
        val clip = data?.clipData
        val uris = if (clip != null) (0 until clip.itemCount).map { clip.getItemAt(it).uri } else listOfNotNull(data?.data)
        if (resultCode != Activity.RESULT_OK || uris.isEmpty()) {
            reply.success(null)
            return
        }
        Thread {
            // Unreadable videos are skipped; an error only when none can be read.
            val videos = uris.mapNotNull { uri ->
                try {
                    val title = contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
                        ?.use { if (it.moveToFirst()) it.getString(0) else null }
                    val retriever = MediaMetadataRetriever()
                    val duration = try {
                        retriever.setDataSource(this, uri)
                        retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull()
                    } finally {
                        retriever.release()
                    }
                    if (duration == null || duration <= 0) return@mapNotNull null
                    contentResolver.takePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
                    mapOf("uri" to uri.toString(), "name" to title, "duration" to duration)
                } catch (_: Exception) {
                    null
                }
            }
            runOnUiThread {
                if (videos.isEmpty()) reply.error("invalidVideo", null, null) else reply.success(videos)
            }
        }.start()
    }

    override fun onFlutterUiDisplayed() {
        super.onFlutterUiDisplayed()
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) {
            finishLaunchWindow()
        } else {
            // Android does not always show its splash (some launches from adb,
            // Android Studio or another app); then the exit listener never runs.
            window.decorView.postDelayed({ finishLaunchWindow() }, 400)
        }
    }

    /** Safe to call more than once; only the first call answers the waiters. */
    private fun finishLaunchWindow() {
        window.decorView.postOnAnimation {
            if (launchReady) return@postOnAnimation
            launchReady = true
            launchWaiters.forEach { it.success(null) }
            launchWaiters.clear()
        }
    }
}
