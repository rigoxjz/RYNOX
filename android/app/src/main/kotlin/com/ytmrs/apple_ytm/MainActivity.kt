package com.ytmrs.apple_ytm

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.media.AudioManager
import android.media.MediaScannerConnection
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.Settings
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

class MainActivity : AudioServiceActivity() {
    private var volumeReceiver: BroadcastReceiver? = null
    private var pendingStorageResult: MethodChannel.Result? = null
    private var pendingNotifPermResult: MethodChannel.Result? = null
    private var notificationsChannel: MethodChannel? = null
    private var shareChannel: MethodChannel? = null
    private var pendingFolderResult: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        NativeCrashRecorder.install(this)
        createMediaChannel()
        val audioManager = getSystemService(Context.AUDIO_SERVICE) as AudioManager
        val messenger = flutterEngine.dartExecutor.binaryMessenger

        // Connection state for streaming quality (Wi-Fi vs mobile data) and
        // for skipping straight to downloads when offline.
        MethodChannel(messenger, NETWORK_CHANNEL).setMethodCallHandler { call, result ->
            if (call.method == "status") {
                result.success(networkStatus())
            } else {
                result.notImplemented()
            }
        }

        // Device (STREAM_MUSIC) volume control for the Now Playing volume slider.
        MethodChannel(messenger, VOLUME_CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "getVolume" -> result.success(currentVolume(audioManager))
                "setVolume" -> {
                    val value = (call.argument<Double>("value") ?: 0.0).coerceIn(0.0, 1.0)
                    val max = audioManager.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
                    val index = Math.round(value * max).toInt().coerceIn(0, max)
                    try {
                        // flags = 0 -> no system volume panel, our slider is the UI.
                        audioManager.setStreamVolume(AudioManager.STREAM_MUSIC, index, 0)
                    } catch (_: SecurityException) {
                        // Do Not Disturb may block volume changes; ignore.
                    }
                    result.success(currentVolume(audioManager))
                }
                else -> result.notImplemented()
            }
        }

        // Shared-storage access so downloaded music and the local DB backup live
        // outside the app sandbox and survive uninstalls / reinstalls.
        MethodChannel(messenger, STORAGE_CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "hasAccess" -> result.success(hasStorageAccess())
                "requestAccess" -> requestStorageAccess(result)
                // Re-index paths (e.g. after adding a .nomedia) so the gallery
                // drops images it had already picked up.
                "rescan" -> {
                    val paths = call.argument<List<String>>("paths").orEmpty()
                    if (paths.isNotEmpty()) {
                        MediaScannerConnection.scanFile(applicationContext, paths.toTypedArray(), null, null)
                    }
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }

        // In-app self-update (see AppUpdater).
        MethodChannel(messenger, UPDATER_CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "versionInfo" -> {
                    val info = packageManager.getPackageInfo(packageName, 0)
                    val code = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                        info.longVersionCode
                    } else {
                        @Suppress("DEPRECATION") info.versionCode.toLong()
                    }
                    result.success(
                        mapOf(
                            "versionName" to info.versionName,
                            "versionCode" to code,
                            "sdkInt" to Build.VERSION.SDK_INT,
                            "model" to "${Build.MANUFACTURER} ${Build.MODEL}"
                        )
                    )
                }
                "canInstall" -> result.success(AppUpdater.canInstall(this))
                "openInstallSettings" -> {
                    AppUpdater.openInstallPermissionSettings(this)
                    result.success(null)
                }
                "install" -> {
                    val path = call.argument<String>("path")
                    if (path == null) {
                        result.error("ARG", "path requerido", null)
                    } else {
                        Thread {
                            try {
                                AppUpdater.install(applicationContext, path)
                                runOnUiThread { result.success(true) }
                            } catch (e: Exception) {
                                runOnUiThread { result.error("INSTALL", e.message, null) }
                            }
                        }.start()
                    }
                }
                else -> result.notImplemented()
            }
        }

        // Home-screen widget state (title, artist, playing, artwork path).
        MethodChannel(messenger, WIDGET_CHANNEL).setMethodCallHandler { call, result ->
            if (call.method == "update") {
                RynoxWidgetProvider.save(
                    applicationContext,
                    call.argument<String>("title"),
                    call.argument<String>("artist"),
                    call.argument<Boolean>("playing") ?: false,
                    call.argument<String>("artPath")
                )
                result.success(null)
            } else {
                result.notImplemented()
            }
        }

        // Community-lyrics notifications (approved / rejected / withdrawn).
        notificationsChannel = MethodChannel(messenger, NOTIFICATIONS_CHANNEL).apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    "hasPermission" -> result.success(CommunityNotifier.hasPermission(this@MainActivity))
                    "requestPermission" -> {
                        if (CommunityNotifier.requestPermission(this@MainActivity)) {
                            pendingNotifPermResult?.success(false)
                            pendingNotifPermResult = result
                        } else {
                            result.success(CommunityNotifier.hasPermission(this@MainActivity))
                        }
                    }
                    "show" -> result.success(
                        CommunityNotifier.show(
                            applicationContext,
                            call.argument<Int>("id") ?: 0,
                            call.argument<String>("title") ?: "Rynox",
                            call.argument<String>("body") ?: "",
                            call.argument<String>("videoId"),
                            call.argument<String>("songTitle"),
                            call.argument<String>("artist"),
                            call.argument<Int>("durationSeconds")
                        )
                    )
                    // Phones like Huawei / Honor / Xiaomi kill background audio and
                    // hide its notification unless the app is exempt from battery
                    // optimization. Asked once only.
                    "requestIgnoreBatteryOptimizations" -> {
                        try {
                            val prefs = getSharedPreferences("rynox_prefs", Context.MODE_PRIVATE)
                            val pm = getSystemService(Context.POWER_SERVICE) as android.os.PowerManager
                            if (!prefs.getBoolean("asked_battery", false) &&
                                !pm.isIgnoringBatteryOptimizations(packageName)
                            ) {
                                prefs.edit().putBoolean("asked_battery", true).apply()
                                startActivity(
                                    Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS).apply {
                                        data = Uri.parse("package:$packageName")
                                    }
                                )
                            }
                            result.success(true)
                        } catch (_: Exception) {
                            result.success(false)
                        }
                    }
                    "takeLaunchPayload" -> result.success(CommunityNotifier.takePayload(intent))
                    else -> result.notImplemented()
                }
            }
        }

        // Download / update progress in the notification shade (see ProgressNotifier).
        ProgressNotifier.channel = MethodChannel(messenger, PROGRESS_CHANNEL).apply {
            setMethodCallHandler { call, result ->
                val title = call.argument<String>("title") ?: "Rynox"
                val text = call.argument<String>("text") ?: ""
                val progress = call.argument<Double>("progress")
                when (call.method) {
                    "downloadProgress" -> {
                        ProgressNotifier.downloadProgress(applicationContext, title, text, progress)
                        result.success(null)
                    }
                    "downloadDone" -> {
                        ProgressNotifier.downloadDone(
                            applicationContext,
                            call.argument<String>("title"),
                            call.argument<String>("text")
                        )
                        result.success(null)
                    }
                    "updateProgress" -> {
                        ProgressNotifier.updateProgress(applicationContext, title, text, progress)
                        result.success(null)
                    }
                    "updateDone" -> {
                        ProgressNotifier.updateDone(applicationContext)
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
        }

        // "Música local": folder picker + scan (see LocalMusicScanner).
        MethodChannel(messenger, LOCAL_MUSIC_CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "pickFolder" -> pickFolder(result)
                "scan" -> {
                    val folders = call.argument<List<String>>("folders") ?: emptyList()
                    val artDir = java.io.File(filesDir, "local_art")
                    Thread {
                        try {
                            val list = LocalMusicScanner.scan(applicationContext, folders, artDir)
                            runOnUiThread { result.success(list) }
                        } catch (e: Exception) {
                            runOnUiThread { result.error("SCAN", e.message, null) }
                        }
                    }.start()
                }
                else -> result.notImplemented()
            }
        }

        // Links shared to Rynox (TikTok "Compartir" → Rynox).
        shareChannel = MethodChannel(messenger, SHARE_CHANNEL).apply {
            setMethodCallHandler { call, result ->
                if (call.method == "takeSharedText") {
                    result.success(takeSharedText(intent))
                } else {
                    result.notImplemented()
                }
            }
        }

        // Pushes hardware-button / system volume changes back to Flutter.
        EventChannel(messenger, VOLUME_EVENTS_CHANNEL).setStreamHandler(
            object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
                    unregisterVolumeReceiver()
                    val receiver = object : BroadcastReceiver() {
                        override fun onReceive(context: Context?, intent: Intent?) {
                            val stream = intent?.getIntExtra(EXTRA_VOLUME_STREAM_TYPE, -1) ?: -1
                            if (stream == -1 || stream == AudioManager.STREAM_MUSIC) {
                                events.success(currentVolume(audioManager))
                            }
                        }
                    }
                    val filter = IntentFilter(VOLUME_CHANGED_ACTION)
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                        registerReceiver(receiver, filter, Context.RECEIVER_EXPORTED)
                    } else {
                        @Suppress("UnspecifiedRegisterReceiverFlag")
                        registerReceiver(receiver, filter)
                    }
                    volumeReceiver = receiver
                    events.success(currentVolume(audioManager))
                }

                override fun onCancel(arguments: Any?) {
                    unregisterVolumeReceiver()
                }
            }
        )
    }

    private fun networkStatus(): Map<String, Boolean> {
        return try {
            val cm = applicationContext.getSystemService(Context.CONNECTIVITY_SERVICE)
                as ConnectivityManager
            val caps = cm.getNetworkCapabilities(cm.activeNetwork)
            val connected = caps != null &&
                caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
            mapOf("connected" to connected, "metered" to cm.isActiveNetworkMetered)
        } catch (_: Exception) {
            // Unknown: behave as before (online, unmetered).
            mapOf("connected" to true, "metered" to false)
        }
    }

    private fun hasStorageAccess(): Boolean =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            Environment.isExternalStorageManager()
        } else {
            checkSelfPermission(android.Manifest.permission.WRITE_EXTERNAL_STORAGE) ==
                PackageManager.PERMISSION_GRANTED
        }

    private fun requestStorageAccess(result: MethodChannel.Result) {
        if (hasStorageAccess()) {
            result.success(true)
            return
        }
        pendingStorageResult?.success(false)
        pendingStorageResult = result
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            val intent = try {
                Intent(Settings.ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION)
                    .setData(Uri.parse("package:$packageName"))
            } catch (_: Exception) {
                Intent(Settings.ACTION_MANAGE_ALL_FILES_ACCESS_PERMISSION)
            }
            try {
                startActivityForResult(intent, STORAGE_REQUEST_CODE)
            } catch (_: Exception) {
                startActivityForResult(
                    Intent(Settings.ACTION_MANAGE_ALL_FILES_ACCESS_PERMISSION),
                    STORAGE_REQUEST_CODE
                )
            }
        } else {
            requestPermissions(
                arrayOf(
                    android.Manifest.permission.WRITE_EXTERNAL_STORAGE,
                    android.Manifest.permission.READ_EXTERNAL_STORAGE
                ),
                STORAGE_REQUEST_CODE
            )
        }
    }

    private fun pickFolder(result: MethodChannel.Result) {
        pendingFolderResult?.success(null)
        pendingFolderResult = result
        try {
            startActivityForResult(Intent(Intent.ACTION_OPEN_DOCUMENT_TREE), FOLDER_REQUEST_CODE)
        } catch (_: Exception) {
            pendingFolderResult = null
            result.success(null)
        }
    }

    /** Text shared to Rynox via ACTION_SEND, or null. Clears it from [intent]. */
    private fun takeSharedText(intent: Intent?): String? {
        if (intent?.action != Intent.ACTION_SEND) return null
        val text = intent.getStringExtra(Intent.EXTRA_TEXT)
            ?: intent.getStringExtra(Intent.EXTRA_SUBJECT)
        intent.action = null
        intent.removeExtra(Intent.EXTRA_TEXT)
        return text?.takeIf { it.isNotBlank() }
    }

    private fun completeStorageRequest() {
        pendingStorageResult?.success(hasStorageAccess())
        pendingStorageResult = null
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == STORAGE_REQUEST_CODE) completeStorageRequest()
        if (requestCode == FOLDER_REQUEST_CODE) {
            val uri = if (resultCode == RESULT_OK) data?.data else null
            pendingFolderResult?.success(uri?.let { LocalMusicScanner.treeUriToPath(it) })
            pendingFolderResult = null
        }
    }

    /**
     * Playback notification channel, created before audio_service so it is
     * visible on the lock screen (some phones hide it otherwise).
     */
    private fun createMediaChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as android.app.NotificationManager
        if (nm.getNotificationChannel(MEDIA_CHANNEL_ID) != null) return
        val channel = android.app.NotificationChannel(
            MEDIA_CHANNEL_ID,
            "Rynox",
            android.app.NotificationManager.IMPORTANCE_LOW
        ).apply {
            description = "Controles de reproducción de Rynox"
            lockscreenVisibility = android.app.Notification.VISIBILITY_PUBLIC
            setShowBadge(false)
        }
        nm.createNotificationChannel(channel)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == STORAGE_REQUEST_CODE) completeStorageRequest()
        if (requestCode == CommunityNotifier.PERMISSION_REQUEST_CODE) {
            pendingNotifPermResult?.success(CommunityNotifier.hasPermission(this))
            pendingNotifPermResult = null
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        // Notification tapped while Rynox was already open.
        CommunityNotifier.takePayload(intent)?.let {
            notificationsChannel?.invokeMethod("onTap", it)
        }
        // Link shared while Rynox was already open.
        takeSharedText(intent)?.let { shareChannel?.invokeMethod("onShared", it) }
    }

    override fun onPause() {
        if (AppUpdater.foregroundActivity === this) AppUpdater.foregroundActivity = null
        super.onPause()
    }

    override fun onResume() {
        super.onResume()
        AppUpdater.foregroundActivity = this
        AppUpdater.showPendingConfirmation(this)
        // Some OEM settings screens don't deliver onActivityResult reliably.
        if (pendingStorageResult != null && hasStorageAccess()) completeStorageRequest()
    }

    override fun onDestroy() {
        unregisterVolumeReceiver()
        super.onDestroy()
    }

    private fun unregisterVolumeReceiver() {
        volumeReceiver?.let {
            try {
                unregisterReceiver(it)
            } catch (_: IllegalArgumentException) {
            }
        }
        volumeReceiver = null
    }

    private fun currentVolume(audioManager: AudioManager): Double {
        val max = audioManager.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
        if (max <= 0) return 0.0
        return audioManager.getStreamVolume(AudioManager.STREAM_MUSIC).toDouble() / max
    }

    companion object {
        private const val NETWORK_CHANNEL = "rynox/network"
        private const val VOLUME_CHANNEL = "rynox/volume"
        private const val STORAGE_CHANNEL = "rynox/storage"
        private const val UPDATER_CHANNEL = "rynox/updater"
        private const val WIDGET_CHANNEL = "rynox/widget"
        private const val MEDIA_CHANNEL_ID = "com.rynox.channel.audio"
        private const val NOTIFICATIONS_CHANNEL = "rynox/notifications"
        private const val PROGRESS_CHANNEL = "rynox/progress"
        private const val LOCAL_MUSIC_CHANNEL = "rynox/local_music"
        private const val SHARE_CHANNEL = "rynox/share"
        private const val STORAGE_REQUEST_CODE = 4711
        private const val FOLDER_REQUEST_CODE = 4713
        private const val VOLUME_EVENTS_CHANNEL = "rynox/volume_events"
        private const val VOLUME_CHANGED_ACTION = "android.media.VOLUME_CHANGED_ACTION"
        private const val EXTRA_VOLUME_STREAM_TYPE = "android.media.EXTRA_VOLUME_STREAM_TYPE"
    }
}
