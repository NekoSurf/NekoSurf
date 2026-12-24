package com.wrngwrld.chanyan

import android.app.Activity
import android.os.Build
import android.view.WindowManager
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/// Hides and shows the status bar, and only that (lib/ui/status_bar.dart). A
/// swipe from the top still shows it for a moment.
class StatusBar(private val activity: Activity) : MethodChannel.MethodCallHandler {
    companion object {
        const val CHANNEL = "nekosurf/status_bar"
    }

    private var cutoutMode: Int? = null

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (call.method != "setHidden") {
            result.notImplemented()
            return
        }
        val hidden = call.arguments as Boolean
        val window = activity.window
        stayBesideCamera(hidden)
        val controller = WindowCompat.getInsetsController(window, window.decorView)
        controller.systemBarsBehavior =
            WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
        if (hidden) {
            controller.hide(WindowInsetsCompat.Type.statusBars())
        } else {
            controller.show(WindowInsetsCompat.Type.statusBars())
        }
        result.success(null)
    }

    /// Without the status bar, Android would move the app down below the
    /// camera and leave a black strip beside it, before Android 15.
    private fun stayBesideCamera(hidden: Boolean) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.P) return
        val window = activity.window
        val attributes = window.attributes
        if (hidden) {
            if (cutoutMode == null) cutoutMode = attributes.layoutInDisplayCutoutMode
            attributes.layoutInDisplayCutoutMode =
                WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
        } else {
            attributes.layoutInDisplayCutoutMode = cutoutMode ?: return
            cutoutMode = null
        }
        window.attributes = attributes
    }
}
