package com.budget.tracker_app

import android.content.ComponentName
import android.content.pm.PackageManager
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity: FlutterFragmentActivity() {
    private val defaultIcon = "terracotta" // enabled="true" in AndroidManifest.xml
    private val icons = listOf("terracotta", "orange", "olive", "green", "teal", "sky", "blue", "indigo", "violet", "magenta", "rose", "red", "slate")

    private fun comp(n: String) = ComponentName(this, "com.budget.tracker_app.Icon" + n.replaceFirstChar { it.uppercase() })

    private fun isEnabled(n: String): Boolean = when (packageManager.getComponentEnabledSetting(comp(n))) {
        PackageManager.COMPONENT_ENABLED_STATE_ENABLED -> true
        PackageManager.COMPONENT_ENABLED_STATE_DISABLED -> false
        else -> n == defaultIcon
    }

    // Launcher icons are activity-aliases (one per accent hue); enable the chosen one, disable the rest.
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "pecan/launcher_icon").setMethodCallHandler { call, result ->
            if (call.method != "setIcon") { result.notImplemented(); return@setMethodCallHandler }
            val name = call.argument<String>("name")
            if (name == null || !icons.contains(name)) { result.error("bad-name", "unknown icon", name); return@setMethodCallHandler }
            try {
                // only touch aliases whose state differs (a no-op call must not make the launcher refresh);
                // enable the target first so there is never a moment without a launcher entry
                (listOf(name) + icons.filter { it != name }).forEach { n ->
                    val want = n == name
                    if (isEnabled(n) != want) {
                        packageManager.setComponentEnabledSetting(
                            comp(n),
                            if (want) PackageManager.COMPONENT_ENABLED_STATE_ENABLED else PackageManager.COMPONENT_ENABLED_STATE_DISABLED,
                            PackageManager.DONT_KILL_APP
                        )
                    }
                }
                result.success(true)
            } catch (e: Exception) { result.error("failed", e.toString(), null) }
        }
    }
}
