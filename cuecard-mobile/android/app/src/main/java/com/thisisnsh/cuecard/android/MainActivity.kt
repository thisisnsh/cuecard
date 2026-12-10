package com.thisisnsh.cuecard.android

import android.content.res.Configuration
import android.view.KeyEvent
import android.os.Build
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.material3.Surface
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import com.thisisnsh.cuecard.android.models.AppColors
import com.thisisnsh.cuecard.android.views.CaptureButtons
import com.thisisnsh.cuecard.android.services.OnboardingService
import com.thisisnsh.cuecard.android.services.RemoteNotificationService
import com.thisisnsh.cuecard.android.services.SettingsService
import com.thisisnsh.cuecard.android.services.TeleprompterPiPManager
import com.thisisnsh.cuecard.android.services.WhatsNewService
import com.thisisnsh.cuecard.android.views.ContentView
import com.thisisnsh.cuecard.android.services.OnDeviceModel
import androidx.lifecycle.repeatOnLifecycle

class MainActivity : ComponentActivity() {

    private val pipManager = TeleprompterPiPManager.shared

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()

        pipManager.checkPiPSupport(this)
        pipManager.attach(this)

        setContent {
            val context = LocalContext.current
            val settingsService = remember { SettingsService.getInstance(context) }
            val notifications = remember { RemoteNotificationService.getInstance(context) }
            val onboarding = remember { OnboardingService.getInstance(context) }
            val whatsNew = remember { WhatsNewService.getInstance(context) }
            val settings by settingsService.settings.collectAsState()

            LaunchedEffect(Unit) {
                settingsService.loadSettings()
                onboarding.load()
            }

            // Whether Gemini Nano is on the phone, for Suggestions AI and
            // Help AI: checked as the app opens and each time it comes back.
            val lifecycle = androidx.lifecycle.compose.LocalLifecycleOwner.current.lifecycle
            LaunchedEffect(lifecycle) {
                lifecycle.repeatOnLifecycle(androidx.lifecycle.Lifecycle.State.RESUMED) {
                    OnDeviceModel.refresh()
                }
            }

            CueCardTheme(themePreference = settings.themePreference) {
                Surface(
                    modifier = Modifier.fillMaxSize(),
                    color = AppColors.background(LocalIsDarkTheme.current)
                ) {
                    ContentView(
                        settingsService = settingsService,
                        notifications = notifications,
                        onboarding = onboarding,
                        whatsNew = whatsNew
                    )
                }
            }
        }
    }

    /**
     * A volume or headset button starts and stops a take while the camera is
     * up. Taken here, before the window turns it into a volume change.
     */
    override fun onKeyDown(keyCode: Int, event: KeyEvent): Boolean =
        CaptureButtons.handle(event) || super.onKeyDown(keyCode, event)

    override fun onKeyUp(keyCode: Int, event: KeyEvent): Boolean =
        CaptureButtons.handle(event) || super.onKeyUp(keyCode, event)

    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        // Below API 31 there is no auto-enter, so leaving the app during a run
        // opens the overlay from here instead.
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S &&
            pipManager.isPiPPossible &&
            pipManager.isPlaying
        ) {
            pipManager.enterPiP()
        }
    }

    override fun onPictureInPictureModeChanged(
        isInPictureInPictureMode: Boolean,
        newConfig: Configuration
    ) {
        super.onPictureInPictureModeChanged(isInPictureInPictureMode, newConfig)

        if (isInPictureInPictureMode) {
            pipManager.onPiPModeEntered()
        } else {
            pipManager.onPiPModeExited()
        }
    }

    override fun onDestroy() {
        pipManager.detach(this)
        super.onDestroy()
    }
}
