package com.thisisnsh.cuecard.android

import androidx.annotation.StringRes
import androidx.annotation.PluralsRes
import android.net.Uri
import android.content.Context
import android.app.Activity
import android.app.Application
import android.os.Build
import android.os.Bundle
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.Typography
import androidx.compose.runtime.remember
import androidx.compose.ui.text.font.FontFamily
import com.thisisnsh.cuecard.android.models.CurrentTheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.platform.LocalView
import androidx.core.view.WindowCompat
import com.google.firebase.FirebaseApp
import com.google.firebase.analytics.FirebaseAnalytics
import com.google.firebase.analytics.ktx.analytics
import com.google.firebase.analytics.logEvent
import com.google.firebase.crashlytics.ktx.crashlytics
import com.google.firebase.ktx.Firebase
import com.thisisnsh.cuecard.android.models.AppColors
import com.thisisnsh.cuecard.android.services.ScriptImages
import com.thisisnsh.cuecard.android.services.SupportDetails
import com.thisisnsh.cuecard.android.services.ThemePreference
import com.thisisnsh.cuecard.android.services.VoiceSessionMetrics
import com.thisisnsh.cuecard.android.views.HelpChatMetrics
import com.thisisnsh.cuecard.android.services.SuggestionsMetrics

class CueCardApplication : Application() {

    lateinit var analytics: FirebaseAnalytics
        private set

    override fun onCreate() {
        super.onCreate()
        AppStrings.context = this
        ScriptImages.init(this)
        FirebaseApp.initializeApp(this)
        analytics = Firebase.analytics

        // Configure Crashlytics
        Firebase.crashlytics.setCrashlyticsCollectionEnabled(true)

        // The language the app is showing, which can differ from the phone's.
        // One event per language, so the Events report counts each one's users
        // as it is. Event names can't hold a hyphen, so pt-BR becomes pt_br.
        val language = getString(R.string.language_code).lowercase().replace('-', '_')
        analytics.logEvent("app_language_$language", null)

        // Log app open event
        analytics.logEvent(FirebaseAnalytics.Event.APP_OPEN, null)
    }
}

// MARK: - Analytics Helper

/**
 * Analytics helper for consistent event logging across the app.
 * Mirrors iOS AnalyticsEvents structure.
 */
object AnalyticsEvents {
    private val analytics = Firebase.analytics
    private val crashlytics = Firebase.crashlytics

    fun logButtonClick(buttonName: String, screen: String, parameters: Map<String, Any>? = null) {
        val params = Bundle().apply {
            putString("button_name", buttonName)
            putString("screen_name", screen)
            parameters?.forEach { (key, value) ->
                when (value) {
                    is String -> putString(key, value)
                    is Int -> putInt(key, value)
                    is Long -> putLong(key, value)
                    is Double -> putDouble(key, value)
                    is Boolean -> putBoolean(key, value)
                }
            }
        }
        analytics.logEvent("button_click", params)
        crashlytics.log("Button clicked: $buttonName on $screen")
    }

    /** Any other event, with the same parameter handling as a button click. */
    fun logEvent(name: String, parameters: Map<String, Any>? = null) {
        val params = Bundle().apply {
            parameters?.forEach { (key, value) ->
                when (value) {
                    is String -> putString(key, value)
                    is Int -> putInt(key, value)
                    is Long -> putLong(key, value)
                    is Double -> putDouble(key, value)
                    is Boolean -> putBoolean(key, value)
                }
            }
        }
        analytics.logEvent(name, params)
    }

    fun logScreenView(screenName: String) {
        analytics.logEvent(FirebaseAnalytics.Event.SCREEN_VIEW) {
            param(FirebaseAnalytics.Param.SCREEN_NAME, screenName)
        }
        crashlytics.log("Screen viewed: $screenName")
    }

    fun log(message: String) {
        crashlytics.log(message)
    }
}

// MARK: - External Links

object AppLinks {
    const val SOURCE_CODE = "https://github.com/thisisnsh/cuecard"
    const val PRIVACY_POLICY = "https://cuecard.dev/privacy/"
    val PLAY_STORE = "https://play.google.com/store/apps/details?id=${BuildConfig.APPLICATION_ID}"

    /** An email to support about a translation, with the language's code. */
    fun translationReport(language: String): String =
        supportEmail("CueCard Translation Mistake ($language)", AppStrings.get(R.string.translation_report_body))

    /**
     * An email to support about something that's broken, with what CueCard is
     * allowed to use and the last thing that went wrong.
     */
    val bugReport: String
        get() = supportEmail(
            "CueCard Bug Report",
            AppStrings.get(R.string.bug_report_body),
            listOf(SupportDetails.permissions, SupportDetails.lastProblem)
        )

    /** An email to support asking for something new. */
    val featureRequest: String
        get() = supportEmail("CueCard Feature Request", AppStrings.get(R.string.feature_request_body))

    /** An email to support about Voice Control, with how the session went. */
    fun followVoiceReport(metrics: VoiceSessionMetrics, stars: Int): String = supportEmail(
        "CueCard Voice Control Issue",
        AppStrings.get(R.string.ai_report_body),
        listOf(
            "Voice Control · ${metrics.mode.rawValue} · ${metrics.listenedSeconds.toInt()}s listened · " +
                "${Math.round(metrics.progress * 100)}% of script" + rating(stars),
            "Script in ${metrics.scriptLanguage ?: "?"} · listening in ${metrics.listeningLanguage ?: "?"}",
            if (metrics.usedRecorder) "Camera or audio recorder open" else "Camera and audio recorder closed",
            "Most words heard at once ${metrics.wordsHeard} · script moved ${metrics.moves} times",
            metrics.problems.takeIf { it.isNotEmpty() }?.let { "Stopped by: ${it.joinToString(", ")}" }
        )
    )

    /** An email to support about Suggestions AI, with how the review went. */
    fun suggestionsReport(metrics: SuggestionsMetrics, stars: Int): String = supportEmail(
        "CueCard Suggestions AI Issue",
        AppStrings.get(R.string.ai_report_body),
        listOf(
            "Suggestions AI · ${if (metrics.isDeck) "cards" else "teleprompter"} · " +
                "${metrics.found} found · ${metrics.accepted} accepted · ${metrics.rejected} rejected" + rating(stars),
            "Script in ${metrics.scriptLanguage ?: "?"}",
            SupportDetails.lastProblem
        )
    )

    /**
     * An email to support about Help AI, with the last question asked and its
     * answer. The sender sees both in the email, and can take them out.
     */
    fun helpAIReport(metrics: HelpChatMetrics, stars: Int): String = supportEmail(
        "CueCard Help AI Issue",
        AppStrings.get(R.string.ai_report_body),
        listOf(
            "Help AI · ${metrics.questions} asked · ${metrics.failed} failed" + rating(stars),
            metrics.lastQuestion?.let { "Last question: ${it.take(500)}" },
            metrics.lastAnswer?.let { "Answer: ${it.take(1000)}" },
            SupportDetails.lastProblem
        )
    )

    /** The stars given, to end a line with, if any were. */
    private fun rating(stars: Int): String = if (stars > 0) " · $stars/5" else ""

    /**
     * An email to support, with the details a line each under what the sender
     * writes. The subject stays English so emails sort together whatever the
     * language.
     */
    private fun supportEmail(subject: String, body: String, details: List<String?> = emptyList()): String {
        val footer = (details.filterNotNull() + SupportDetails.app).joinToString("\n")
        return "mailto:support@cuecard.dev?subject=" + Uri.encode(subject) + "&body=" + Uri.encode("$body\n\n—\n$footer")
    }

    /** What goes out when someone shares the app. */
    val shareMessage: String get() = AppStrings.get(R.string.share_message, PLAY_STORE)
}

// MARK: - Strings

/**
 * The app's text for code that runs outside a composable, which has
 * `stringResource` instead. Read from the application, which takes the app's
 * language the same as its screens do.
 */
object AppStrings {
    internal lateinit var context: Context

    fun get(@StringRes id: Int, vararg args: Any): String = context.getString(id, *args)

    fun plural(@PluralsRes id: Int, count: Int, vararg args: Any): String =
        context.resources.getQuantityString(id, count, *args)
}

// MARK: - Theme

/**
 * Whether the app is drawing in dark mode, which is what every `AppColors` call
 * needs. The parallel to SwiftUI's `@Environment(\.colorScheme)`, and it follows
 * the Theme setting rather than the system, the way `preferredColorScheme` does.
 */
val LocalIsDarkTheme = staticCompositionLocalOf { true }

@Composable
fun CueCardTheme(
    themePreference: ThemePreference = ThemePreference.SYSTEM,
    content: @Composable () -> Unit
) {
    val isDark = when (themePreference) {
        ThemePreference.SYSTEM -> isSystemInDarkTheme()
        ThemePreference.LIGHT -> false
        ThemePreference.DARK -> true
    }

    // The theme's background, text and surfaces; colors that mean something,
    // like green for go, stay the app's own.
    val palette = CurrentTheme.palette(isDark)
    val background = palette.background.color
    val text = palette.text.color
    val colorScheme = if (isDark) {
        darkColorScheme(
            primary = AppColors.Dark.green,
            secondary = AppColors.Dark.pink,
            tertiary = AppColors.Dark.yellow,
            background = background,
            surface = palette.sheet.color,
            surfaceContainer = palette.sheet.color,
            surfaceContainerLow = palette.sheet.color,
            surfaceContainerHigh = palette.card.color,
            onPrimary = background,
            onSecondary = text,
            onTertiary = background,
            onBackground = text,
            onSurface = text,
            onSurfaceVariant = palette.secondaryText.color,
            error = AppColors.Dark.red,
            onError = text
        )
    } else {
        lightColorScheme(
            primary = AppColors.Light.green,
            secondary = AppColors.Light.pink,
            tertiary = AppColors.Light.yellow,
            background = background,
            surface = palette.sheet.color,
            surfaceContainer = palette.sheet.color,
            surfaceContainerLow = palette.sheet.color,
            surfaceContainerHigh = palette.card.color,
            onPrimary = background,
            onSecondary = text,
            onTertiary = background,
            onBackground = text,
            onSurface = text,
            onSurfaceVariant = palette.secondaryText.color,
            error = AppColors.Light.red,
            onError = text
        )
    }
    val typography = remember(CurrentTheme.theme.font) { themedTypography(CurrentTheme.fontFamily) }

    val view = LocalView.current
    if (!view.isInEditMode) {
        SideEffect {
            val window = (view.context as Activity).window
            WindowCompat.getInsetsController(window, view).isAppearanceLightStatusBars = !isDark
            WindowCompat.getInsetsController(window, view).isAppearanceLightNavigationBars = !isDark
            @Suppress("DEPRECATION")
            window.statusBarColor = background.toArgb()
            @Suppress("DEPRECATION")
            window.navigationBarColor = background.toArgb()
        }
    }

    CompositionLocalProvider(LocalIsDarkTheme provides isDark) {
        MaterialTheme(
            colorScheme = colorScheme,
            typography = typography,
            content = content
        )
    }
}

/** Every text style in the theme's font. Cues and timers set their own. */
private fun themedTypography(family: FontFamily): Typography {
    val base = Typography()
    return Typography(
        displayLarge = base.displayLarge.copy(fontFamily = family),
        displayMedium = base.displayMedium.copy(fontFamily = family),
        displaySmall = base.displaySmall.copy(fontFamily = family),
        headlineLarge = base.headlineLarge.copy(fontFamily = family),
        headlineMedium = base.headlineMedium.copy(fontFamily = family),
        headlineSmall = base.headlineSmall.copy(fontFamily = family),
        titleLarge = base.titleLarge.copy(fontFamily = family),
        titleMedium = base.titleMedium.copy(fontFamily = family),
        titleSmall = base.titleSmall.copy(fontFamily = family),
        bodyLarge = base.bodyLarge.copy(fontFamily = family),
        bodyMedium = base.bodyMedium.copy(fontFamily = family),
        bodySmall = base.bodySmall.copy(fontFamily = family),
        labelLarge = base.labelLarge.copy(fontFamily = family),
        labelMedium = base.labelMedium.copy(fontFamily = family),
        labelSmall = base.labelSmall.copy(fontFamily = family)
    )
}
