package com.cue.cue

import android.content.Intent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private lateinit var media: CueMedia
    private lateinit var calendar: CueCalendar
    private lateinit var reminders: CueReminders
    private lateinit var reminderChannel: MethodChannel

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        media = CueMedia(this)
        calendar = CueCalendar(this)
        reminders = CueReminders(this)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CueMedia.CHANNEL).setMethodCallHandler(media)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CueCalendar.CHANNEL).setMethodCallHandler(calendar)
        reminderChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CueReminders.CHANNEL)
        reminderChannel.setMethodCallHandler(reminders)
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
