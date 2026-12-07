package com.ytmrs.apple_ytm

import android.content.Context
import android.os.Build
import java.io.File
import java.io.PrintWriter
import java.io.StringWriter
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

/**
 * Records native (Kotlin/Java) crashes that close the app. Dart can't catch
 * these, so the stack trace is written to filesDir/apolo_native_crash.txt and
 * the Dart ErrorReportDao sends it to the server the next time Apolo opens.
 */
object NativeCrashRecorder {
    const val FILE_NAME = "apolo_native_crash.txt"
    @Volatile private var installed = false

    fun install(context: Context) {
        if (installed) return
        installed = true
        val appContext = context.applicationContext
        val previous = Thread.getDefaultUncaughtExceptionHandler()
        Thread.setDefaultUncaughtExceptionHandler { thread, error ->
            try {
                val sw = StringWriter()
                error.printStackTrace(PrintWriter(sw))
                val date = SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss", Locale.US).format(Date())
                val body = buildString {
                    appendLine("type=${error.javaClass.name}")
                    appendLine("message=${(error.message ?: "").replace('\n', ' ').take(500)}")
                    appendLine("thread=${thread.name}")
                    appendLine("date=$date")
                    appendLine("device=${Build.MANUFACTURER} ${Build.MODEL}")
                    appendLine("---")
                    append(sw.toString().take(12000))
                }
                File(appContext.filesDir, FILE_NAME).writeText(body)
            } catch (_: Throwable) {
                // Never make a crash worse.
            }
            previous?.uncaughtException(thread, error)
        }
    }
}
