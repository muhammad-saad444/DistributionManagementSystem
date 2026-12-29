package com.example.an_agency

import android.content.Intent
import android.net.Uri
import android.os.Build
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

// Used by lib/ui/site_version_app.dart. Automatic updates can't change this file: anything added
// here needs a new APK.
class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "depotos/app").setMethodCallHandler { call, result ->
            when (call.method) {
                "build" -> result.success(buildNumber())
                "open" -> result.success(open(call.arguments as? String))
                "restart" -> restart()
                else -> result.notImplemented()
            }
        }
    }

    private fun buildNumber(): Int {
        val info = packageManager.getPackageInfo(packageName, 0)
        @Suppress("DEPRECATION")
        val code = if (Build.VERSION.SDK_INT >= 28) info.longVersionCode.toInt() else info.versionCode
        return code % 1000 // an APK for one kind of phone has 1000, 2000… added to its number
    }

    /** False when no app on the phone opens this kind of link. */
    private fun open(link: String?): Boolean = try {
        startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(link)))
        true
    } catch (e: Exception) {
        false
    }

    // An update starts only in a new process, so this one has to end.
    private fun restart() {
        val start = packageManager.getLaunchIntentForPackage(packageName)?.component ?: return
        startActivity(Intent.makeRestartActivityTask(start))
        Runtime.getRuntime().exit(0)
    }
}
