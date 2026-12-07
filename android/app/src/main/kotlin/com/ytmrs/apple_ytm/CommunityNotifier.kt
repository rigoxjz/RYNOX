package com.ytmrs.apple_ytm

import android.app.Activity
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build

/**
 * Local notifications about the user's community lyrics (approved, rejected,
 * withdrawn). Tapping one opens Apolo with the song in the intent extras.
 */
object CommunityNotifier {
    private const val CHANNEL_ID = "mx.com.softwarescobedo.apolo.channel.community"
    const val PERMISSION_REQUEST_CODE = 4712

    const val EXTRA_VIDEO_ID = "apolo_notif_video_id"
    const val EXTRA_TITLE = "apolo_notif_title"
    const val EXTRA_ARTIST = "apolo_notif_artist"
    const val EXTRA_DURATION = "apolo_notif_duration"

    fun hasPermission(context: Context): Boolean {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            context.checkSelfPermission(android.Manifest.permission.POST_NOTIFICATIONS) !=
            PackageManager.PERMISSION_GRANTED
        ) return false
        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        return nm.areNotificationsEnabled()
    }

    /** Asks for POST_NOTIFICATIONS (Android 13+). Returns false if no dialog was shown. */
    fun requestPermission(activity: Activity): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return false
        if (hasPermission(activity)) return false
        activity.requestPermissions(
            arrayOf(android.Manifest.permission.POST_NOTIFICATIONS),
            PERMISSION_REQUEST_CODE
        )
        return true
    }

    private fun ensureChannel(context: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (nm.getNotificationChannel(CHANNEL_ID) != null) return
        val channel = NotificationChannel(
            CHANNEL_ID,
            "Letras de la comunidad",
            NotificationManager.IMPORTANCE_DEFAULT
        ).apply {
            description = "Avisos cuando tus letras compartidas se aprueban o se revisan"
        }
        nm.createNotificationChannel(channel)
    }

    fun show(
        context: Context,
        id: Int,
        title: String,
        body: String,
        videoId: String?,
        songTitle: String?,
        artist: String?,
        durationSeconds: Int?
    ): Boolean {
        if (!hasPermission(context)) return false
        ensureChannel(context)

        val open = Intent(context, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
            putExtra(EXTRA_VIDEO_ID, videoId)
            putExtra(EXTRA_TITLE, songTitle)
            putExtra(EXTRA_ARTIST, artist)
            putExtra(EXTRA_DURATION, durationSeconds ?: 0)
        }
        val pending = PendingIntent.getActivity(
            context,
            id,
            open,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(context, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(context)
        }
        val notification = builder
            .setSmallIcon(R.drawable.ic_stat_apolo)
            .setColor(0xFFFA243C.toInt())
            .setContentTitle(title)
            .setContentText(body)
            .setStyle(Notification.BigTextStyle().bigText(body))
            .setContentIntent(pending)
            .setAutoCancel(true)
            .build()

        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        return try {
            nm.notify("community_lyrics", id, notification)
            true
        } catch (_: SecurityException) {
            false
        }
    }

    /** Song carried by a notification tap, or null. Clears it from [intent]. */
    fun takePayload(intent: Intent?): Map<String, Any?>? {
        val videoId = intent?.getStringExtra(EXTRA_VIDEO_ID) ?: return null
        val payload = mapOf(
            "videoId" to videoId,
            "title" to intent.getStringExtra(EXTRA_TITLE),
            "artist" to intent.getStringExtra(EXTRA_ARTIST),
            "durationSeconds" to intent.getIntExtra(EXTRA_DURATION, 0)
        )
        intent.removeExtra(EXTRA_VIDEO_ID)
        return payload
    }
}
