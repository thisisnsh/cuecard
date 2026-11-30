package com.thisisnsh.cuecard.android.services

import android.app.Activity
import android.app.PendingIntent
import android.app.PictureInPictureParams
import android.app.RemoteAction
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.graphics.drawable.Icon
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.hardware.display.DisplayManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.Rational
import android.view.Display
import android.view.WindowManager
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.core.content.ContextCompat
import com.thisisnsh.cuecard.android.R
import java.lang.ref.WeakReference
import kotlin.math.abs
import kotlin.math.hypot

/**
 * Drives the floating overlay, which on Android is the activity itself in
 * picture-in-picture.
 *
 * iOS renders a second copy of the script into an AVKit window; here the same
 * window shrinks, so the teleprompter simply draws its overlay form while this
 * says the overlay is live. What the two share is the contract: the same clock,
 * the same duration, and play/pause and restart reaching the same handlers.
 */
class TeleprompterPiPManager private constructor() {

    companion object {
        val shared = TeleprompterPiPManager()

        private const val ACTION_CONTROL = "com.thisisnsh.cuecard.android.PIP_CONTROL"
        private const val EXTRA_CONTROL = "control"
        private const val CONTROL_PLAY_PAUSE = "play_pause"
        private const val CONTROL_RESTART = "restart"
        private const val REQUEST_PLAY_PAUSE = 1
        private const val REQUEST_RESTART = 2
    }

    // State
    var isPiPActive by mutableStateOf(false)
        private set

    var isPiPPossible by mutableStateOf(false)
        private set

    /**
     * Clockwise quarter turns the overlay draws its page at. The window is laid
     * out the way the app in front is, which needn't turn with the phone, so
     * the page turns to stay upright to the reader.
     */
    var pageTurns by mutableStateOf(0)
        private set

    /** The floating camera is open over the reader, and the overlay stays shut while it is. */
    var isCameraPresented by mutableStateOf(false)
        private set

    var isPlaying = false
    var elapsedTime: Double = 0.0
    var countdownValue: Int = 0
    var isCountingDown: Boolean = false

    /**
     * How long the whole script takes at the current speed, measured on the full
     * screen. The overlay wraps the same text into more lines than the full
     * screen does, so it covers its own content over this duration rather than
     * counting its own lines — that is what keeps the two on the same word.
     */
    var scriptDuration: Double = 0.0

    // Content properties
    var settings: TeleprompterSettings = TeleprompterSettings.DEFAULT
        private set
    var timerDuration: Int = 0
        private set

    // Callbacks
    var onPiPClosed: (() -> Unit)? = null
    var onPiPRestoreUI: (() -> Unit)? = null
    var onPlayPauseFromPiP: ((Boolean) -> Unit)? = null
    var onRestartFromPiP: (() -> Unit)? = null

    private var activityRef: WeakReference<Activity>? = null
    private var isConfigured = false
    private var controlReceiver: BroadcastReceiver? = null
    private var holdMonitor: DeviceHoldMonitor? = null
    private var displayListener: DisplayManager.DisplayListener? = null

    /**
     * Check if PiP is supported on this device
     */
    fun checkPiPSupport(context: Context): Boolean {
        isPiPPossible = context.packageManager.hasSystemFeature(PackageManager.FEATURE_PICTURE_IN_PICTURE)
        return isPiPPossible
    }

    /**
     * The remote kill switch. Nothing offers the overlay, and the auto-enter on
     * leaving the app stays quiet too.
     */
    fun disable() {
        isPiPPossible = false
        isConfigured = false
        applyParams()
    }

    /** The activity the overlay shrinks, held weakly. */
    fun attach(activity: Activity) {
        activityRef = WeakReference(activity)
        registerControlReceiver(activity)
    }

    fun detach(activity: Activity) {
        stopFollowingHold()
        controlReceiver?.let {
            runCatching { activity.unregisterReceiver(it) }
            controlReceiver = null
        }
        if (activityRef?.get() === activity) {
            activityRef = null
        }
    }

    /**
     * Configure the manager for a run of the teleprompter.
     */
    fun configure(settings: TeleprompterSettings, timerDuration: Int) {
        this.settings = settings
        this.timerDuration = timerDuration
        this.elapsedTime = 0.0
        this.isConfigured = true
        applyParams()
    }

    /** Take settings changed mid-run, so a new layout reaches the overlay window. */
    fun update(settings: TeleprompterSettings) {
        if (this.settings == settings) return
        val rotationChanged = this.settings.pipRotation != settings.pipRotation
        this.settings = settings
        if (isConfigured) applyParams()
        if (rotationChanged) updatePageTurns()
    }

    /**
     * Update current state from the teleprompter
     */
    fun updateState(
        elapsedTime: Double,
        isPlaying: Boolean,
        countdownValue: Int = 0,
        isCountingDown: Boolean = false
    ) {
        val playingChanged = this.isPlaying != isPlaying
        this.elapsedTime = elapsedTime
        this.isPlaying = isPlaying
        this.countdownValue = countdownValue
        this.isCountingDown = isCountingDown

        // The overlay's own play/pause button has to show what the app is doing.
        if (playingChanged && isPiPActive) {
            applyParams()
        }
    }

    /**
     * Build PiP parameters for the activity
     */
    private fun buildPiPParams(activity: Activity): PictureInPictureParams {
        val pageRatio = when (settings.overlayAspectRatio) {
            OverlayAspectRatio.RATIO_16X9 -> Rational(16, 9)
            OverlayAspectRatio.RATIO_4X3 -> Rational(4, 3)
            OverlayAspectRatio.RATIO_1X1 -> Rational(1, 1)
        }
        // A 16:9 page turned a quarter asks for a 9:16 window, which reads as
        // 16:9 with the phone held sideways.
        val aspectRatio = if (pageTurns % 2 == 1) {
            Rational(pageRatio.denominator, pageRatio.numerator)
        } else {
            pageRatio
        }

        return PictureInPictureParams.Builder()
            .setAspectRatio(aspectRatio)
            .setActions(remoteActions(activity))
            .apply {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                    // Leaving the app during a run opens the overlay, the way
                    // backgrounding does on iOS.
                    setAutoEnterEnabled(isPiPPossible && isConfigured && !isCameraPresented)
                    setSeamlessResizeEnabled(true)
                }
            }
            .build()
    }

    /** Play/pause and restart, as the buttons inside the overlay window. */
    private fun remoteActions(activity: Activity): List<RemoteAction> {
        val playPauseTitle = activity.getString(if (isPlaying) R.string.pause else R.string.play)
        val playPauseIcon = if (isPlaying) R.drawable.ic_pip_pause else R.drawable.ic_pip_play

        return listOf(
            RemoteAction(
                Icon.createWithResource(activity, playPauseIcon),
                playPauseTitle,
                playPauseTitle,
                controlIntent(activity, CONTROL_PLAY_PAUSE, REQUEST_PLAY_PAUSE)
            ),
            RemoteAction(
                Icon.createWithResource(activity, R.drawable.ic_pip_restart),
                activity.getString(R.string.restart),
                activity.getString(R.string.restart),
                controlIntent(activity, CONTROL_RESTART, REQUEST_RESTART)
            )
        )
    }

    private fun controlIntent(context: Context, control: String, requestCode: Int): PendingIntent =
        PendingIntent.getBroadcast(
            context,
            requestCode,
            Intent(ACTION_CONTROL)
                .setPackage(context.packageName)
                .putExtra(EXTRA_CONTROL, control),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

    private fun registerControlReceiver(activity: Activity) {
        if (controlReceiver != null) return

        val receiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context?, intent: Intent?) {
                when (intent?.getStringExtra(EXTRA_CONTROL)) {
                    CONTROL_PLAY_PAUSE -> onPlayPauseFromPiP?.invoke(!isPlaying)
                    CONTROL_RESTART -> onRestartFromPiP?.invoke()
                }
            }
        }

        ContextCompat.registerReceiver(
            activity,
            receiver,
            IntentFilter(ACTION_CONTROL),
            ContextCompat.RECEIVER_NOT_EXPORTED
        )
        controlReceiver = receiver
    }

    /** Push the current parameters at the activity, if there is one to push at. */
    private fun applyParams() {
        val activity = activityRef?.get() ?: return
        runCatching { activity.setPictureInPictureParams(buildPiPParams(activity)) }
    }

    /**
     * Enter PiP mode
     */
    fun enterPiP(): Boolean {
        if (!isPiPPossible || !isConfigured || isCameraPresented) return false

        val activity = activityRef?.get() ?: return false

        return try {
            activity.enterPictureInPictureMode(buildPiPParams(activity))
            true
        } catch (e: Exception) {
            e.printStackTrace()
            false
        }
    }

    /** Bring the app back out of the overlay. */
    fun stopPiP() {
        val activity = activityRef?.get() ?: return
        // Relaunching the activity on top of itself is what takes an Android
        // window out of picture-in-picture.
        activity.startActivity(
            Intent(activity, activity.javaClass)
                .setFlags(Intent.FLAG_ACTIVITY_REORDER_TO_FRONT or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        )
    }

    /** The camera opened or closed over the reader. */
    fun cameraPresentationChanged(presented: Boolean) {
        isCameraPresented = presented
        applyParams()
    }

    /**
     * Called when PiP mode starts
     */
    fun onPiPModeEntered() {
        isPiPActive = true
        applyParams()
        startFollowingHold()
    }

    /**
     * Called when PiP mode ends
     */
    fun onPiPModeExited() {
        isPiPActive = false
        stopFollowingHold()
        onPiPRestoreUI?.invoke()
        onPiPClosed?.invoke()
    }

    /**
     * Cleanup resources
     */
    fun cleanup() {
        isPiPActive = false
        stopFollowingHold()
        isConfigured = false
        isCameraPresented = false
        elapsedTime = 0.0
        isPlaying = false
        scriptDuration = 0.0
        onPiPClosed = null
        onPiPRestoreUI = null
        onPlayPauseFromPiP = null
        onRestartFromPiP = null
        applyParams()
    }

    // MARK: Page turns

    /**
     * Counterclockwise quarter turns, as `DeviceHoldMonitor` counts them, of
     * the screen the overlay is laid out on. Android turns the whole display
     * for the app in front, so unlike iOS this is known rather than guessed.
     */
    private fun hostQuarterTurns(activity: Activity): Int {
        val display: Display? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            activity.display
        } else {
            @Suppress("DEPRECATION")
            (activity.getSystemService(Context.WINDOW_SERVICE) as? WindowManager)?.defaultDisplay
        }
        return display?.rotation ?: 0
    }

    private fun startFollowingHold() {
        val activity = activityRef?.get() ?: return
        if (holdMonitor == null) {
            holdMonitor = DeviceHoldMonitor(activity.applicationContext) { updatePageTurns() }
                .also { it.start() }
        }
        if (displayListener == null) {
            val displays = activity.getSystemService(Context.DISPLAY_SERVICE) as? DisplayManager
            if (displays != null) {
                val listener = object : DisplayManager.DisplayListener {
                    override fun onDisplayAdded(displayId: Int) = Unit
                    override fun onDisplayRemoved(displayId: Int) = Unit
                    override fun onDisplayChanged(displayId: Int) = updatePageTurns()
                }
                displays.registerDisplayListener(listener, Handler(Looper.getMainLooper()))
                displayListener = listener
            }
        }
        updatePageTurns()
    }

    private fun stopFollowingHold() {
        holdMonitor?.stop()
        holdMonitor = null
        displayListener?.let { listener ->
            val context = activityRef?.get()
            (context?.getSystemService(Context.DISPLAY_SERVICE) as? DisplayManager)
                ?.unregisterDisplayListener(listener)
        }
        displayListener = null
        if (pageTurns != 0) {
            pageTurns = 0
            applyParams()
        }
    }

    /**
     * Turns the page by how far the phone is turned from the screen the window
     * is on, as Settings says, and gives the window the page's shape. Only a
     * window that's up is turned.
     */
    private fun updatePageTurns() {
        val activity = activityRef?.get()
        val hold = holdMonitor
        val turns = if (isPiPActive && activity != null && hold != null) {
            val host = hostQuarterTurns(activity)
            when (settings.pipRotation) {
                // Until the first reading, the phone is taken to be held the way the screen is.
                FloatingWindowRotation.AUTO -> if (hold.hasHold) Math.floorMod(hold.quarterTurns - host, 4) else 0
                FloatingWindowRotation.PORTRAIT -> 0
                FloatingWindowRotation.LANDSCAPE -> Math.floorMod(hold.sidewaysQuarterTurns - host, 4)
            }
        } else {
            0
        }
        if (turns == pageTurns) return
        pageTurns = turns
        applyParams()
    }
}

/**
 * How the phone is held, from the accelerometer, which keeps reporting while
 * the app is a floating window over another.
 */
private class DeviceHoldMonitor(context: Context, private val onChange: () -> Unit) : SensorEventListener {
    /**
     * Counterclockwise quarter turns from upright: 1 is the top pointing left,
     * 2 upside down, 3 the top pointing right — as `Display.getRotation` counts.
     */
    var quarterTurns = 0
        private set

    /**
     * The last sideways hold, 1 or 3, for a page kept sideways while the phone
     * is upright. Top pointing left until the phone is first turned.
     */
    var sidewaysQuarterTurns = 1
        private set

    private val sensors = context.getSystemService(Context.SENSOR_SERVICE) as? SensorManager
    private var gravityX = 0.0
    private var gravityY = 0.0
    private var hasGravity = false
    /** Whether a reading has said how the phone is held yet. */
    var hasHold = false
        private set
    private var candidate = 0
    private var candidateSince = 0L

    fun start() {
        val accelerometer = sensors?.getDefaultSensor(Sensor.TYPE_ACCELEROMETER) ?: return
        hasGravity = false
        hasHold = false
        sensors.registerListener(this, accelerometer, SAMPLING_PERIOD_US)
    }

    fun stop() {
        sensors?.unregisterListener(this)
    }

    override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) = Unit

    override fun onSensorChanged(event: SensorEvent) {
        // In g, pointing the way gravity pulls: upright reads y = -1.
        val x = -event.values[0] / SensorManager.GRAVITY_EARTH.toDouble()
        val y = -event.values[1] / SensorManager.GRAVITY_EARTH.toDouble()
        if (!hasGravity) {
            gravityX = x
            gravityY = y
            hasGravity = true
        }
        gravityX += (x - gravityX) * 0.3
        gravityY += (y - gravityY) * 0.3
        // Lying near flat, or tilted between two edges, keeps the hold it had.
        if (hypot(gravityX, gravityY) <= 0.45) return
        val turns = when {
            abs(gravityY) > abs(gravityX) * 1.5 -> if (gravityY < 0) 0 else 2
            abs(gravityX) > abs(gravityY) * 1.5 -> if (gravityX < 0) 1 else 3
            else -> return
        }
        if (!hasHold) {
            // The first clear reading is how the phone is already held.
            hasHold = true
            candidate = turns
            commit(turns)
            return
        }
        if (turns == quarterTurns) {
            candidate = turns
            return
        }
        if (turns != candidate) {
            candidate = turns
            candidateSince = event.timestamp
        } else if (event.timestamp - candidateSince >= SETTLE_TIME_NANOS) {
            commit(turns)
        }
    }

    private fun commit(turns: Int) {
        if (turns == quarterTurns) return
        quarterTurns = turns
        if (turns % 2 == 1) sidewaysQuarterTurns = turns
        onChange()
    }

    private companion object {
        const val SAMPLING_PERIOD_US = 100_000
        /**
         * A new hold counts once it has lasted this long, so passing through one
         * on the way to another, or a wobble, doesn't turn the page.
         */
        const val SETTLE_TIME_NANOS = 500_000_000L
    }
}
