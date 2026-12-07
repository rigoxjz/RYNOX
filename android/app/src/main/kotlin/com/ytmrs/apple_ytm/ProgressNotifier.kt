package com.ytmrs.apple_ytm

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import io.flutter.plugin.common.MethodChannel

/**
 * Progress notifications for song downloads and app updates.
 *
 * Song downloads run inside [DownloadService], a short-lived foreground
 * service (type dataSync) that only exists so Android keeps Apolo alive while
 * the Dart side downloads: the notification it shows is the progress bar.
 * App updates use a plain notification (they take a few seconds).
 */
object ProgressNotifier {
    private const val CHANNEL_ID = "mx.com.softwarescobedo.apolo.channel.downloads"
    const val DOWNLOAD_ID = 7301
    const val UPDATE_ID = 7302
    const val DONE_ID = 7303
    const val ACTION_CANCEL = "mx.com.softwarescobedo.apolo.CANCEL_DOWNLOADS"

    /** Dart side (`apolo/progress`), used for the "Detener" button. */
    @Volatile var channel: MethodChannel? = null

    @Volatile var lastDownload: Notification? = null

    private fun ensureChannel(context: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (nm.getNotificationChannel(CHANNEL_ID) != null) return
        val channel = NotificationChannel(
            CHANNEL_ID,
            "Descargas",
            NotificationManager.IMPORTANCE_LOW
        ).apply {
            description = "Progreso de canciones, playlists y actualizaciones de Apolo"
            setShowBadge(false)
        }
        nm.createNotificationChannel(channel)
    }

    private fun builder(context: Context): Notification.Builder {
        ensureChannel(context)
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(context, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(context).setPriority(Notification.PRIORITY_LOW)
        }
    }

    private fun openApp(context: Context): PendingIntent {
        val open = Intent(context, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
        }
        return PendingIntent.getActivity(
            context,
            0,
            open,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
    }

    private fun build(
        context: Context,
        title: String,
        text: String,
        progress: Double?,
        cancellable: Boolean
    ): Notification {
        val b = builder(context)
            .setSmallIcon(R.drawable.ic_stat_apolo)
            .setColor(0xFFFA243C.toInt())
            .setContentTitle(title)
            .setContentText(text)
            .setContentIntent(openApp(context))
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setShowWhen(false)
        if (progress == null) {
            b.setProgress(0, 0, true)
        } else {
            b.setProgress(1000, (progress.coerceIn(0.0, 1.0) * 1000).toInt(), false)
        }
        if (cancellable) {
            val cancel = PendingIntent.getService(
                context,
                1,
                Intent(context, DownloadService::class.java).setAction(ACTION_CANCEL),
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
            b.addAction(
                Notification.Action.Builder(
                    null as android.graphics.drawable.Icon?,
                    "Detener",
                    cancel
                ).build()
            )
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            b.setForegroundServiceBehavior(Notification.FOREGROUND_SERVICE_IMMEDIATE)
        }
        return b.build()
    }

    private fun nm(context: Context) =
        context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager

    /** Shows / updates the song-download progress (starts the service once). */
    fun downloadProgress(context: Context, title: String, text: String, progress: Double?) {
        val n = build(context, title, text, progress, cancellable = true)
        lastDownload = n
        if (DownloadService.running) {
            try {
                nm(context).notify(DOWNLOAD_ID, n)
            } catch (_: SecurityException) {
            }
            return
        }
        try {
            val intent = Intent(context, DownloadService::class.java)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                context.startForegroundService(intent)
            } else {
                context.startService(intent)
            }
        } catch (_: Exception) {
            // Background start not allowed: at least show the notification.
            try {
                nm(context).notify(DOWNLOAD_ID, n)
            } catch (_: SecurityException) {
            }
        }
    }

    /** Ends the download notification and shows a short summary (if any). */
    fun downloadDone(context: Context, title: String?, text: String?) {
        lastDownload = null
        DownloadService.stop(context)
        nm(context).cancel(DOWNLOAD_ID)
        if (title.isNullOrEmpty()) return
        val n = builder(context)
            .setSmallIcon(R.drawable.ic_stat_apolo)
            .setColor(0xFFFA243C.toInt())
            .setContentTitle(title)
            .setContentText(text ?: "")
            .setContentIntent(openApp(context))
            .setAutoCancel(true)
            .build()
        try {
            nm(context).notify(DONE_ID, n)
        } catch (_: SecurityException) {
        }
    }

    fun updateProgress(context: Context, title: String, text: String, progress: Double?) {
        try {
            nm(context).notify(UPDATE_ID, build(context, title, text, progress, cancellable = false))
        } catch (_: SecurityException) {
        }
    }

    fun updateDone(context: Context) {
        nm(context).cancel(UPDATE_ID)
    }
}

/** Keeps Apolo's process alive while songs download (see [ProgressNotifier]). */
class DownloadService : Service() {
    companion object {
        @Volatile var running = false

        fun stop(context: Context) {
            if (!running) return
            try {
                context.stopService(Intent(context, DownloadService::class.java))
            } catch (_: Exception) {
            }
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ProgressNotifier.ACTION_CANCEL) {
            ProgressNotifier.channel?.let { ch ->
                android.os.Handler(mainLooper).post { ch.invokeMethod("cancelDownloads", null) }
            }
            if (!running) stopSelf()
            return START_NOT_STICKY
        }
        val n = ProgressNotifier.lastDownload
        if (n == null) {
            stopSelf()
            return START_NOT_STICKY
        }
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                startForeground(
                    ProgressNotifier.DOWNLOAD_ID,
                    n,
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC
                )
            } else {
                startForeground(ProgressNotifier.DOWNLOAD_ID, n)
            }
            running = true
        } catch (_: Exception) {
            stopSelf()
        }
        return START_NOT_STICKY
    }

    // Android 15 caps dataSync services; Dart keeps going while the app lives.
    override fun onTimeout(startId: Int, fgsType: Int) {
        stopSelf()
    }

    override fun onDestroy() {
        running = false
        super.onDestroy()
    }
}
