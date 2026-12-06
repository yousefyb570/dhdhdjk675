package com.example.drop_download
import android.app.*
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.media.AudioManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.IBinder
import android.os.PowerManager
import android.provider.Settings
import android.util.Rational
import android.view.WindowManager
import androidx.core.app.NotificationCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val CHANNEL = "com.dropdownload/native"
    private var sharedLink: String? = null
    private var initialTorrent: String? = null
    private var torrentBridge: TorrentBridge? = null
    override fun onCreate(savedInstanceState: Bundle?) { super.onCreate(savedInstanceState); handleIncomingIntent(intent) }
    override fun onNewIntent(intent: Intent) { super.onNewIntent(intent); setIntent(intent); handleIncomingIntent(intent) }
    private fun handleIncomingIntent(intent: Intent?) {
        if (intent?.action == Intent.ACTION_VIEW) {
            val data = intent.data
            if (data != null) {
                var src: String? = null
                if (data.scheme == "magnet") {
                    src = data.toString()
                } else if ((intent.type ?: "").contains("bittorrent") || (data.path ?: "").endsWith(".torrent")) {
                    try { src = torrentBridge?.copyUriToCache(data) } catch (e: Exception) { }
                }
                if (src != null) {
                    initialTorrent = src
                    val payload: String = src
                    flutterEngine?.dartExecutor?.binaryMessenger?.let { MethodChannel(it, CHANNEL).invokeMethod("onTorrentIntent", payload) }
                }
            }
        }
        if (intent?.action == Intent.ACTION_SEND && intent.type == "text/plain") {
            intent.getStringExtra(Intent.EXTRA_TEXT)?.let { text ->
                sharedLink = text
                flutterEngine?.dartExecutor?.binaryMessenger?.let { MethodChannel(it, CHANNEL).invokeMethod("onSharedText", text) }
            }
        }
    }
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (torrentBridge?.handleActivityResult(requestCode, resultCode, data) == true) return
        super.onActivityResult(requestCode, resultCode, data)
    }
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        torrentBridge = TorrentBridge(this, flutterEngine.dartExecutor.binaryMessenger)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "startKeepAlive" -> {
                    val i = Intent(this, DownloadKeepAliveService::class.java)
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) startForegroundService(i) else startService(i)
                    result.success(true)
                }
                "stopKeepAlive" -> { stopService(Intent(this, DownloadKeepAliveService::class.java)); result.success(true) }
                "enterPiP" -> {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                        enterPictureInPictureMode(PictureInPictureParams.Builder().setAspectRatio(Rational(16, 9)).build())
                        result.success(true)
                    } else result.success(false)
                }
                "requestIgnoreBattery" -> {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                        val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
                        if (!pm.isIgnoringBatteryOptimizations(packageName)) {
                            startActivity(Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS).apply { data = Uri.parse("package:$packageName") })
                        }
                    }
                    result.success(true)
                }
                "getBrightness" -> {
                    val b = window.attributes.screenBrightness
                    if (b >= 0f) {
                        result.success(b.toDouble())
                    } else {
                        var v = 0.5
                        try { v = Settings.System.getInt(contentResolver, Settings.System.SCREEN_BRIGHTNESS) / 255.0 } catch (e: Exception) { }
                        result.success(v)
                    }
                }
                "setBrightness" -> {
                    val v = (call.arguments as? Number)?.toFloat() ?: 0.5f
                    val lp = window.attributes
                    lp.screenBrightness = v.coerceIn(0.01f, 1f)
                    window.attributes = lp
                    result.success(true)
                }
                "resetBrightness" -> {
                    val lp = window.attributes
                    lp.screenBrightness = WindowManager.LayoutParams.BRIGHTNESS_OVERRIDE_NONE
                    window.attributes = lp
                    result.success(true)
                }
                "getVolume" -> {
                    val am = getSystemService(Context.AUDIO_SERVICE) as AudioManager
                    val max = am.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
                    val cur = am.getStreamVolume(AudioManager.STREAM_MUSIC)
                    result.success(if (max > 0) cur.toDouble() / max.toDouble() else 0.5)
                }
                "setVolume" -> {
                    val v = (call.arguments as? Number)?.toDouble() ?: 0.5
                    val am = getSystemService(Context.AUDIO_SERVICE) as AudioManager
                    val max = am.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
                    val target = Math.round(v * max).toInt().coerceIn(0, max)
                    am.setStreamVolume(AudioManager.STREAM_MUSIC, target, 0)
                    result.success(true)
                }
                "keepScreenOn" -> {
                    val on = (call.arguments as? Boolean) ?: false
                    if (on) window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON) else window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                    result.success(true)
                }
                "getInitialSharedText" -> { result.success(sharedLink); sharedLink = null }
                "getInitialTorrent" -> { result.success(initialTorrent); initialTorrent = null }
                else -> result.notImplemented()
            }
        }
    }
}

class DownloadKeepAliveService : Service() {
    private var wakeLock: PowerManager.WakeLock? = null
    override fun onCreate() {
        super.onCreate()
        val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
        wakeLock = pm.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "DropDownload::DownloadWakeLock")
        wakeLock?.acquire(6 * 60 * 60 * 1000L)
        val channelId = "drop_keep_alive_channel"
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            getSystemService(NotificationManager::class.java).createNotificationChannel(NotificationChannel(channelId, "Background Download", NotificationManager.IMPORTANCE_LOW))
        }
        val notification = NotificationCompat.Builder(this, channelId).setContentTitle("Drop Download Pro").setContentText("Downloading in background...").setSmallIcon(android.R.drawable.stat_sys_download).setOngoing(true).build()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) startForeground(9991, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC) else startForeground(9991, notification)
    }
    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int = START_STICKY
    override fun onDestroy() { wakeLock?.let { if (it.isHeld) it.release() }; super.onDestroy() }
    override fun onBind(intent: Intent?): IBinder? = null
}
