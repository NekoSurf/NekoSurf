package com.wrngwrld.chanyan

import android.app.Activity
import android.content.Intent
import androidx.core.content.FileProvider
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File

/// Hands a downloaded update to Android's installer
/// (lib/home/update_download.dart), which asks before installing it and, the
/// first time, has the person allow NekoSurf to install apps.
class AppUpdates(private val activity: Activity) : MethodChannel.MethodCallHandler {
    companion object {
        const val CHANNEL = "nekosurf/app_updates"
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (call.method != "install") {
            result.notImplemented()
            return
        }
        try {
            val uri = FileProvider.getUriForFile(
                activity,
                "${activity.packageName}.updates",
                File(call.argument<String>("path")!!),
            )
            activity.startActivity(
                Intent(Intent.ACTION_VIEW)
                    .setDataAndType(uri, "application/vnd.android.package-archive")
                    .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                    // A task of its own: in the app's, which the update
                    // empties, the installer's Open only brought that task
                    // to the front and started nothing.
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
            )
            result.success(null)
        } catch (e: Exception) {
            result.error("failed", e.message, null)
        }
    }
}

/// Lets the installer read the downloaded update, and nothing else of the
/// app's (res/xml/update_paths.xml). A class of its own, so it doesn't clash
/// with a plugin's FileProvider.
class UpdateFiles : FileProvider()
