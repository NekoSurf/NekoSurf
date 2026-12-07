package com.wrngwrld.chanyan

import android.app.Activity
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/// The icon on the home screen, chosen in Settings (AppIcon in Dart). Each
/// icon is an activity-alias of MainActivity, Icon<id> in
/// AndroidManifest.xml, and only the chosen one is enabled.
///
/// Switching the alias the app was opened from can close it on some
/// Android versions, so a choice waits until the app is left ([applyChoice]).
class AppIcons(private val activity: Activity) : MethodChannel.MethodCallHandler {
    companion object {
        const val CHANNEL = "nekosurf/app_icon"
        private const val PREFIX = "Icon"
        private const val STANDARD = "Midnight"
        private const val PENDING = "pending"
    }

    // Lazily: the activity has no context yet when this is made.
    private val prefs by lazy {
        activity.getSharedPreferences("nekosurf_app_icon", Context.MODE_PRIVATE)
    }

    private fun alias(id: String) =
        ComponentName(activity, "${MainActivity::class.java.`package`!!.name}.$PREFIX$id")

    /// Every icon's id, as the manifest lists them.
    private fun ids(): List<String> {
        val flags = PackageManager.GET_ACTIVITIES or PackageManager.MATCH_DISABLED_COMPONENTS
        val info = activity.packageManager.getPackageInfo(activity.packageName, flags)
        return info.activities.orEmpty()
            .filter { it.targetActivity != null }
            .map { it.name.substringAfterLast('.') }
            .filter { it.startsWith(PREFIX) }
            .map { it.removePrefix(PREFIX) }
    }

    /// The icon on the home screen now, or about to be.
    private fun current(): String {
        prefs.getString(PENDING, null)?.let { return it }
        val launcher = Intent(Intent.ACTION_MAIN)
            .addCategory(Intent.CATEGORY_LAUNCHER)
            .setPackage(activity.packageName)
        return activity.packageManager.queryIntentActivities(launcher, 0)
            .map { it.activityInfo.name.substringAfterLast('.') }
            .firstOrNull { it.startsWith(PREFIX) }
            ?.removePrefix(PREFIX) ?: STANDARD
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "get" -> result.success(current())
            "set" -> {
                val id = call.argument<String>("id")
                if (id == null || id !in ids()) {
                    result.error("args", "No icon named $id", null)
                    return
                }
                prefs.edit().putString(PENDING, id).apply()
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    /// Puts the chosen icon on the home screen, once the app is left.
    fun applyChoice() {
        val id = prefs.getString(PENDING, null) ?: return
        val pm = activity.packageManager
        // The new one first, so there's always one to open the app from.
        pm.setComponentEnabledSetting(
            alias(id),
            PackageManager.COMPONENT_ENABLED_STATE_ENABLED,
            PackageManager.DONT_KILL_APP,
        )
        for (other in ids()) {
            if (other != id) {
                pm.setComponentEnabledSetting(
                    alias(other),
                    PackageManager.COMPONENT_ENABLED_STATE_DISABLED,
                    PackageManager.DONT_KILL_APP,
                )
            }
        }
        prefs.edit().remove(PENDING).apply()
    }
}
