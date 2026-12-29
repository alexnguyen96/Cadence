package io.github.alexnguyen96.cadence

import android.content.pm.ActivityInfo
import android.content.res.Configuration
import android.os.Bundle
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine

/** Shares its Flutter engine with the playback service. */
class MainActivity : AudioServiceActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        turns(resources.configuration)
        super.onCreate(savedInstanceState)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        CadenceSystem.on(flutterEngine)
    }

    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        turns(newConfig)
    }

    /** A tablet turns as it is held. A phone, or a folded one, stays upright. */
    private fun turns(config: Configuration) {
        val to = if (config.smallestScreenWidthDp < 600) {
            ActivityInfo.SCREEN_ORIENTATION_PORTRAIT
        } else {
            ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED
        }
        if (requestedOrientation != to) requestedOrientation = to
    }
}
