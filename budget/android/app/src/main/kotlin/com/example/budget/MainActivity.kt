package com.budget.tracker_app

import android.content.ComponentName
import android.content.pm.PackageManager
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity: FlutterFragmentActivity() {
    private val icons = listOf("terracotta", "orange", "olive", "green", "teal", "sky", "blue", "indigo", "violet", "magenta", "rose", "red", "slate")

    // Launcher icons are activity-aliases (one per accent hue); enable the chosen one, disable the rest.
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "pecan/launcher_icon").setMethodCallHandler { call, result ->
            if (call.method != "setIcon") { result.notImplemented(); return@setMethodCallHandler }
            val name = call.argument<String>("name")
            if (name == null || !icons.contains(name)) { result.error("bad-name", "unknown icon", name); return@setMethodCallHandler }
            try {
                val pm = packageManager
                fun comp(n: String) = ComponentName(this, "com.budget.tracker_app.Icon" + n.replaceFirstChar { it.uppercase() })
                pm.setComponentEnabledSetting(comp(name), PackageManager.COMPONENT_ENABLED_STATE_ENABLED, PackageManager.DONT_KILL_APP)
                icons.filter { it != name }.forEach {
                    pm.setComponentEnabledSetting(comp(it), PackageManager.COMPONENT_ENABLED_STATE_DISABLED, PackageManager.DONT_KILL_APP)
                }
                result.success(true)
            } catch (e: Exception) { result.error("failed", e.toString(), null) }
        }
    }
}
