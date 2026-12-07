package com.ytmrs.apple_ytm

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInstaller
import android.os.Build
import android.util.Log

/** Receives PackageInstaller session results for self-updates. */
class UpdateInstallReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val status = intent.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE)
        when (status) {
            PackageInstaller.STATUS_PENDING_USER_ACTION -> {
                // Android < 12, or the system still wants a confirmation.
                val confirm: Intent? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    intent.getParcelableExtra(Intent.EXTRA_INTENT, Intent::class.java)
                } else {
                    @Suppress("DEPRECATION") intent.getParcelableExtra(Intent.EXTRA_INTENT)
                }
                if (confirm != null) {
                    val activity = AppUpdater.foregroundActivity
                    if (activity != null) {
                        AppUpdater.pendingConfirmation = confirm
                        activity.runOnUiThread { AppUpdater.showPendingConfirmation(activity) }
                    } else {
                        // Shown as soon as the user opens Apolo again.
                        AppUpdater.pendingConfirmation = confirm
                    }
                }
            }
            PackageInstaller.STATUS_SUCCESS -> Log.i(TAG, "Actualización instalada")
            else -> Log.w(
                TAG,
                "Actualización falló ($status): ${intent.getStringExtra(PackageInstaller.EXTRA_STATUS_MESSAGE)}"
            )
        }
    }

    companion object { private const val TAG = "ApoloUpdater" }
}
