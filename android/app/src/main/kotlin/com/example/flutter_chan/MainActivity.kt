package com.wrngwrld.chanyan

import android.content.Context
import android.content.Intent
import android.os.Build
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity: FlutterActivity() {
    private val downloadFolder = DownloadFolder(this)
    private val appIcons = AppIcons(this)
    private val appUpdates = AppUpdates(this)
    private val statusBar = StatusBar(this)

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, DownloadFolder.CHANNEL)
            .setMethodCallHandler(downloadFolder)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, AppIcons.CHANNEL)
            .setMethodCallHandler(appIcons)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, AppUpdates.CHANNEL)
            .setMethodCallHandler(appUpdates)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, StatusBar.CHANNEL)
            .setMethodCallHandler(statusBar)
    }

    @Deprecated("Android's folder picker answers here")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (!downloadFolder.onActivityResult(requestCode, resultCode, data)) {
            super.onActivityResult(requestCode, resultCode, data)
        }
    }

    override fun onResume() {
        super.onResume()
        applyAppSwitcherCover()
    }

    override fun onPause() {
        // Before the recents screen takes its picture, with the setting as
        // it is now.
        applyAppSwitcherCover()
        super.onPause()
    }

    override fun onStop() {
        // Once the app is out of sight, so changing its launcher entry
        // can't close it while it's in use.
        appIcons.applyChoice()
        super.onStop()
    }

    /// With "Hide in the app switcher" on, recents shows nothing of the app.
    /// Before Android 13 that also blocks screenshots, the only way there.
    private fun applyAppSwitcherCover() {
        // The setting, as shared_preferences keeps it (SettingsProvider).
        val cover = getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
            .getBoolean("flutter.coverInAppSwitcher", false)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            setRecentsScreenshotEnabled(!cover)
        } else if (cover) {
            window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        } else {
            window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
        }
    }
}
