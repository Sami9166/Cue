package com.cue.cue

import android.app.UiModeManager
import android.os.Build
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var rehearsal: Rehearsal? = null

    override fun onStop() {
        rehearsal?.stop()
        super.onStop()
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        rehearsal?.close()
        rehearsal = null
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
