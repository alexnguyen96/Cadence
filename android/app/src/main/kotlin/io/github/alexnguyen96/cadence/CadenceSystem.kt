package io.github.alexnguyen96.cadence

import android.app.Activity
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.media.AudioManager
import android.os.Build
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.PluginRegistry
import kotlin.math.roundToInt

/** Notices, the volume and the list of speakers. See lib/device/device.dart. */
class CadenceSystem :
    FlutterPlugin,
    ActivityAware,
    MethodChannel.MethodCallHandler,
    PluginRegistry.NewIntentListener,
    PluginRegistry.RequestPermissionsResultListener {

    private lateinit var context: Context
    private lateinit var channel: MethodChannel
    private var binding: ActivityPluginBinding? = null

    /** Waits for the answer to the question for permission. */
    private var asking: MethodChannel.Result? = null

    private val audio get() = context.getSystemService(AudioManager::class.java)
    private val notices get() = context.getSystemService(NotificationManager::class.java)

    private val volumeKeys = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            channel.invokeMethod("volume", volume())
        }
    }

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        channel = MethodChannel(binding.binaryMessenger, "cadence/system")
        channel.setMethodCallHandler(this)
        val filter = IntentFilter("android.media.VOLUME_CHANGED_ACTION")
        if (Build.VERSION.SDK_INT >= 33) {
            context.registerReceiver(volumeKeys, filter, Context.RECEIVER_EXPORTED)
        } else {
            context.registerReceiver(volumeKeys, filter)
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context.unregisterReceiver(volumeKeys)
        channel.setMethodCallHandler(null)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "watch" -> {
                LookJob.schedule(context)
                result.success(null)
            }
            "ask" -> ask(result)
            "notify" -> {
                call.arguments<List<Map<String, String>>>()?.forEach(::show)
                result.success(null)
            }
            "volume" -> result.success(volume())
            "setVolume" -> {
                val most = audio.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
                val to = ((call.arguments as Double) * most).roundToInt()
                audio.setStreamVolume(AudioManager.STREAM_MUSIC, to, 0)
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    /** Has Cadence look for something new, and tells when it is through. */
    fun refresh(done: () -> Unit) {
        channel.invokeMethod("refresh", null, object : MethodChannel.Result {
            override fun success(result: Any?) = done()
            override fun error(code: String, message: String?, details: Any?) = done()
            override fun notImplemented() = done()
        })
    }

    private fun volume(): Double =
        audio.getStreamVolume(AudioManager.STREAM_MUSIC).toDouble() /
            audio.getStreamMaxVolume(AudioManager.STREAM_MUSIC)

    // Notices

    private fun ask(result: MethodChannel.Result) {
        val activity = binding?.activity
        if (Build.VERSION.SDK_INT < 33 || activity == null ||
            context.checkSelfPermission(PERMISSION) == PackageManager.PERMISSION_GRANTED
        ) {
            return result.success(notices.areNotificationsEnabled())
        }
        asking?.success(false)
        asking = result
        activity.requestPermissions(arrayOf(PERMISSION), ASK)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int, permissions: Array<out String>, grantResults: IntArray
    ): Boolean {
        if (requestCode != ASK) return false
        asking?.success(grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED)
        asking = null
        return true
    }

    private fun show(notice: Map<String, String>) {
        val id = notice["id"] ?: return
        val open = Intent(context, MainActivity::class.java)
            .setAction(OPEN)
            .putExtra(OPEN, notice["open"])
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        val tap = PendingIntent.getActivity(
            context, id.hashCode(), open,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        val builder = if (Build.VERSION.SDK_INT >= 26) {
            notices.createNotificationChannel(
                NotificationChannel(
                    EPISODES, "New episodes", NotificationManager.IMPORTANCE_DEFAULT
                )
            )
            Notification.Builder(context, EPISODES)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(context)
        }
        notices.notify(
            id, 0,
            builder.setSmallIcon(R.drawable.ic_notification)
                .setContentTitle(notice["title"])
                .setContentText(notice["text"])
                .setStyle(Notification.BigTextStyle().bigText(notice["text"]))
                .setContentIntent(tap)
                .setAutoCancel(true)
                .build()
        )
    }

    private fun open(intent: Intent?): Boolean {
        val what = intent?.getStringExtra(OPEN) ?: return false
        // Coming back through the list of recent apps is no tap.
        if (intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY == 0) {
            channel.invokeMethod("open", what)
        }
        intent.removeExtra(OPEN)
        return true
    }

    // The screen comes and goes while the engine stays.

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        this.binding = binding
        binding.addOnNewIntentListener(this)
        binding.addRequestPermissionsResultListener(this)
        open(binding.activity.intent)
    }

    override fun onDetachedFromActivity() {
        binding?.removeOnNewIntentListener(this)
        binding?.removeRequestPermissionsResultListener(this)
        binding = null
        asking?.success(false)
        asking = null
    }

    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) =
        onAttachedToActivity(binding)

    override fun onDetachedFromActivityForConfigChanges() = onDetachedFromActivity()

    override fun onNewIntent(intent: Intent): Boolean = open(intent)

    companion object {
        private const val PERMISSION = "android.permission.POST_NOTIFICATIONS"
        private const val OPEN = "io.github.alexnguyen96.cadence.OPEN"
        private const val EPISODES = "episodes"
        private const val ASK = 4711

        /** The one on this engine, which may be there already. */
        fun on(engine: FlutterEngine): CadenceSystem {
            (engine.plugins.get(CadenceSystem::class.java) as? CadenceSystem)?.let { return it }
            return CadenceSystem().also { engine.plugins.add(it) }
        }
    }
}
