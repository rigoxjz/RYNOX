package com.ytmrs.apple_ytm

import android.app.Activity
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInstaller
import android.net.Uri
import android.os.Build
import android.provider.Settings
import java.io.File

/**
 * Installs a downloaded Apolo APK over the running app via PackageInstaller.
 * On Android 12+ (self-update + UPDATE_PACKAGES_WITHOUT_USER_ACTION) the
 * system installs it without any confirmation once the user allowed
 * "Install unknown apps" for Apolo; on older versions the system shows a
 * single "Update" confirmation.
 */
object AppUpdater {
    /** Confirmation intent the system asked for while no activity was visible. */
    @Volatile var pendingConfirmation: Intent? = null
    @Volatile var foregroundActivity: Activity? = null

    fun canInstall(context: Context): Boolean =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            context.packageManager.canRequestPackageInstalls()
        } else {
            true
        }

    fun openInstallPermissionSettings(activity: Activity) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            activity.startActivity(
                Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES)
                    .setData(Uri.parse("package:${activity.packageName}"))
            )
        }
    }

    fun install(context: Context, apkPath: String) {
        val apk = File(apkPath)
        require(apk.exists()) { "APK no encontrado: $apkPath" }
        val installer = context.packageManager.packageInstaller
        val params = PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL)
        params.setAppPackageName(context.packageName)
        params.setSize(apk.length())
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            params.setRequireUserAction(PackageInstaller.SessionParams.USER_ACTION_NOT_REQUIRED)
        }
        val sessionId = installer.createSession(params)
        installer.openSession(sessionId).use { session ->
            apk.inputStream().use { input ->
                session.openWrite("apolo.apk", 0, apk.length()).use { out ->
                    input.copyTo(out)
                    session.fsync(out)
                }
            }
            val flags = PendingIntent.FLAG_UPDATE_CURRENT or
                (if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) PendingIntent.FLAG_MUTABLE else 0)
            val callback = PendingIntent.getBroadcast(
                context,
                sessionId,
                Intent(context, UpdateInstallReceiver::class.java),
                flags
            )
            session.commit(callback.intentSender)
        }
    }

    /** Shows a confirmation the system requested while the app was in background. */
    fun showPendingConfirmation(activity: Activity) {
        val intent = pendingConfirmation ?: return
        pendingConfirmation = null
        try {
            activity.startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        } catch (_: Exception) {
        }
    }
}
