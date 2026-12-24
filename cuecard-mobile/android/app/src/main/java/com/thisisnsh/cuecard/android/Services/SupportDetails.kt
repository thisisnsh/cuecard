package com.thisisnsh.cuecard.android.services

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import android.system.ErrnoException
import androidx.core.content.ContextCompat
import com.google.mlkit.genai.common.GenAiException
import com.thisisnsh.cuecard.android.AppStrings
import com.thisisnsh.cuecard.android.BuildConfig
import com.thisisnsh.cuecard.android.R

/**
 * What a support email says about the app and the phone, under what the
 * sender writes. Always in English, for whoever reads it, and never with
 * anything from a script, a file's name or the name of a device.
 */
object SupportDetails {
    /** The app, the phone and the language, for every email. */
    val app: String
        get() = "CueCard ${BuildConfig.VERSION_NAME} (${BuildConfig.VERSION_CODE}) · ${Build.MANUFACTURER} ${Build.MODEL} · " +
            "Android ${Build.VERSION.RELEASE} · app in ${AppStrings.get(R.string.language_code)}"

    /**
     * What CueCard has been allowed to use, and whether the phone can listen
     * for Voice Control. Android doesn't say if a permission was refused or
     * never asked for.
     */
    val permissions: String
        get() {
            val context = AppStrings.context
            fun state(permission: String) =
                if (ContextCompat.checkSelfPermission(context, permission) == PackageManager.PERMISSION_GRANTED) "allowed" else "not allowed"
            return "Microphone ${state(Manifest.permission.RECORD_AUDIO)} · Camera ${state(Manifest.permission.CAMERA)} · " +
                "On-device speech ${if (VoiceFollower.isSupported(context)) "available" else "not available"}"
        }

    // MARK: Last Problem

    private const val PREFERENCES = "support"
    private const val PROBLEM = "last_problem"
    private const val PROBLEM_AT = "last_problem_at"

    /** Older than this, a problem isn't likely to be what's being reported. */
    private const val PROBLEM_LIFETIME_MILLIS = 24 * 60 * 60 * 1_000L

    private val preferences get() = AppStrings.context.getSharedPreferences(PREFERENCES, Context.MODE_PRIVATE)

    /**
     * Remembers something that went wrong, for a bug report sent soon after,
     * even if the app was closed in between. Of the error, only its kind and
     * code are kept: its message can name files. Called from any thread.
     */
    fun recordProblem(what: String, error: Throwable? = null) {
        val problem = if (error == null) what else "$what (${describe(error)})"
        preferences.edit()
            .putString(PROBLEM, problem)
            .putLong(PROBLEM_AT, System.currentTimeMillis())
            .apply()
    }

    private fun describe(error: Throwable): String {
        val code = (error as? GenAiException)?.errorCode
            ?: ((error as? ErrnoException) ?: (error.cause as? ErrnoException))?.errno
        return listOfNotNull(error.javaClass.simpleName, code).joinToString(" ")
    }

    /** The last thing that went wrong in the past day, and how long ago. */
    val lastProblem: String?
        get() {
            val problem = preferences.getString(PROBLEM, null) ?: return null
            val age = System.currentTimeMillis() - preferences.getLong(PROBLEM_AT, 0)
            if (age !in 0 until PROBLEM_LIFETIME_MILLIS) return null
            val minutes = age / 60_000
            return "Last error: $problem, " + if (minutes < 60) "$minutes min ago" else "${minutes / 60} h ago"
        }
}
