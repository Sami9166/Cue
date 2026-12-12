package com.cue.cue

import android.content.Intent
import android.os.Build
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private lateinit var media: CueMedia
    private lateinit var calendar: CueCalendar
    private lateinit var reminders: CueReminders
    private lateinit var reminderChannel: MethodChannel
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
        media = CueMedia(this)
        calendar = CueCalendar(this)
        reminders = CueReminders(this)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CueMedia.CHANNEL).setMethodCallHandler(media)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CueCalendar.CHANNEL).setMethodCallHandler(calendar)
        reminderChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CueReminders.CHANNEL)
        reminderChannel.setMethodCallHandler(reminders)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "cue/launch").setMethodCallHandler { call, result ->
            if (call.method != "waitUntilVisible") {
                result.notImplemented()
            } else if (launchReady) {
                window.decorView.postOnAnimation { result.success(null) }
            } else {
                launchWaiters.add(result)
            }
        }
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

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        if (::reminderChannel.isInitialized) reminderChannel.invokeMethod("opened", null)
    }

    @Deprecated("Needed for MediaStore delete requests")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (::media.isInitialized && media.onActivityResult(requestCode, resultCode)) return
        @Suppress("DEPRECATION")
        super.onActivityResult(requestCode, resultCode, data)
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        if (::reminders.isInitialized && reminders.onPermissionResult(requestCode, grantResults)) return
        if (::calendar.isInitialized && calendar.onPermissionResult(requestCode, grantResults)) return
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
    }
}
