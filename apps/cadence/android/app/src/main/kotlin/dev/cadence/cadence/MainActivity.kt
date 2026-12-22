package dev.cadence.cadence

import android.view.WindowManager.LayoutParams.FLAG_SECURE
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/** A fragment activity, because the app lock's system dialog needs one. */
class MainActivity : FlutterFragmentActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "cadence/privacy")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    // Empty in the list of open apps, and no screenshots.
                    "cover" -> {
                        if (call.arguments == true) {
                            window.addFlags(FLAG_SECURE)
                        } else {
                            window.clearFlags(FLAG_SECURE)
                        }
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
    }
}
