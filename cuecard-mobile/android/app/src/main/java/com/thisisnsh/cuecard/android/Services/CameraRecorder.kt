package com.thisisnsh.cuecard.android.services

import android.Manifest
import android.annotation.SuppressLint
import android.content.ContentValues
import android.content.Context
import android.content.pm.PackageManager
import android.hardware.camera2.CameraCaptureSession
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraMetadata
import android.hardware.camera2.CaptureRequest
import android.hardware.camera2.CaptureResult
import android.hardware.camera2.TotalCaptureResult
import android.hardware.camera2.params.Face
import android.hardware.camera2.params.MeteringRectangle
import android.graphics.Bitmap
import android.graphics.Rect
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.provider.MediaStore
import android.util.Range
import android.util.Size
import android.view.Surface
import androidx.annotation.OptIn
import androidx.camera.camera2.interop.Camera2CameraControl
import androidx.camera.camera2.interop.Camera2CameraInfo
import androidx.camera.camera2.interop.Camera2Interop
import androidx.camera.camera2.interop.CaptureRequestOptions
import androidx.camera.camera2.interop.ExperimentalCamera2Interop
import androidx.camera.core.Camera
import androidx.camera.core.CameraInfo
import androidx.camera.core.CameraSelector
import androidx.camera.core.DynamicRange
import androidx.camera.core.FocusMeteringAction
import androidx.camera.core.MirrorMode
import androidx.camera.core.Preview
import androidx.camera.lifecycle.ProcessCameraProvider
import androidx.camera.video.FallbackStrategy
import androidx.camera.video.MediaStoreOutputOptions
import androidx.camera.video.Quality
import androidx.camera.video.QualitySelector
import androidx.camera.video.Recorder
import androidx.camera.video.Recording
import androidx.camera.video.VideoCapture
import androidx.camera.video.VideoRecordEvent
import androidx.camera.view.PreviewView
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableDoubleStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.core.content.ContextCompat
import androidx.core.content.edit
import androidx.lifecycle.LifecycleOwner
import androidx.lifecycle.Observer
import com.thisisnsh.cuecard.android.AppStrings
import com.thisisnsh.cuecard.android.R
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.jsonObject
import java.util.concurrent.TimeUnit
import kotlin.coroutines.resume
import kotlin.math.abs
import kotlin.math.roundToInt

/**
 * How the camera records, as in a camera app's video settings. Chosen in the
 * camera's own settings, for both modes. Each camera records the nearest it
 * can.
 */
@Serializable
data class CameraSettings(
    // Detail and highlight latitude on new installs. Saved choices stay as
    // they were; each camera records the nearest it can.
    val resolution: Resolution = Resolution.UHD4K,
    val frameRate: Int = 30,
    val dynamicRange: Dynamic = Dynamic.HDR,
    val stabilization: Stabilization = Stabilization.STANDARD,
    /** Records the front camera as the preview shows it, like a mirror. */
    val mirrorsFrontCamera: Boolean = false,
    /**
     * Brighter or darker than the camera would choose, in stops, like a camera
     * app's exposure control. Zero leaves it to the camera. It changes without
     * starting the camera over, even mid-take.
     */
    val exposure: Float = 0f
) {
    enum class Resolution(val label: String) {
        HD720("720p"), HD1080("1080p"), UHD4K("4K");

        val quality: Quality
            get() = when (this) {
                HD720 -> Quality.HD
                HD1080 -> Quality.FHD
                UHD4K -> Quality.UHD
            }

        companion object {
            fun of(quality: Quality): Resolution? = entries.firstOrNull { it.quality == quality }
        }
    }

    enum class Dynamic(val label: String) {
        SDR("SDR"), HDR("HDR");

        val range: DynamicRange get() = if (this == HDR) DynamicRange.HLG_10_BIT else DynamicRange.SDR
    }

    enum class Stabilization { OFF, STANDARD }

    /** Everything but the exposure matches, so only the exposure needs to change. */
    fun differsOnlyInExposure(other: CameraSettings): Boolean =
        copy(exposure = other.exposure) == other && exposure != other.exposure

    companion object {
        /** The frame rates offered, where the camera has them. */
        val FRAME_RATES = listOf(24, 25, 30, 60)

        /** The stops the exposure can move, as in a camera app. */
        val EXPOSURE_RANGE = -2f..2f

        private const val PREFS = "camera"
        private const val KEY = "camera_settings"
        private val json = Json { ignoreUnknownKeys = true; encodeDefaults = true }

        /**
         * A save from before every setting was written down left out the ones
         * at their defaults then: those keep the old defaults, so a reader's
         * camera records as it did.
         */
        private val legacyDefaults = mapOf(
            "resolution" to JsonPrimitive(Resolution.HD1080.name),
            "dynamicRange" to JsonPrimitive(Dynamic.SDR.name),
            "stabilization" to JsonPrimitive(Stabilization.OFF.name)
        )

        fun saved(context: Context): CameraSettings {
            val stored = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getString(KEY, null)
                ?: return CameraSettings()
            return runCatching {
                val saved = json.parseToJsonElement(stored).jsonObject
                val complete = if ("exposure" in saved) saved else JsonObject(legacyDefaults + saved)
                json.decodeFromJsonElement(serializer(), complete)
            }.getOrNull() ?: CameraSettings()
        }
    }

    fun save(context: Context) {
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit { putString(KEY, json.encodeToString(this@CameraSettings)) }
    }
}

/** The settings a camera can record with, given the rest. */
data class CameraOptions(
    val resolutions: List<CameraSettings.Resolution> = listOf(CameraSettings.Resolution.HD1080),
    val frameRates: List<Int> = listOf(30),
    val dynamicRanges: List<CameraSettings.Dynamic> = listOf(CameraSettings.Dynamic.SDR),
    val stabilizations: List<CameraSettings.Stabilization> = listOf(CameraSettings.Stabilization.OFF),
    val isFrontCamera: Boolean = true
)

/** Working out what the device's cameras record with, without opening one. */
object CameraCapabilities {
    /**
     * What the cameras facing `lensFacing`, or else either way, can record
     * with: every choice one of them has, given the rest, with the reader's
     * choices moved to the nearest of those. Each camera then records the
     * nearest it can.
     */
    suspend fun offered(
        context: Context,
        preferred: CameraSettings,
        lensFacing: Int? = null
    ): Pair<CameraSettings, CameraOptions> {
        val provider = runCatching { awaitProvider(context) }.getOrNull()
            ?: return preferred to CameraOptions(isFrontCamera = false)
        val cameras = runCatching { provider.availableCameraInfos }.getOrDefault(emptyList())
            .filter { it.lensFacing == CameraSelector.LENS_FACING_FRONT || it.lensFacing == CameraSelector.LENS_FACING_BACK }
            .filter { lensFacing == null || it.lensFacing == lensFacing }
        if (cameras.isEmpty()) return preferred to CameraOptions(isFrontCamera = false)

        val resolutions = mutableSetOf<CameraSettings.Resolution>()
        val rates = mutableSetOf<Int>()
        val ranges = mutableSetOf<CameraSettings.Dynamic>()
        val stabilizations = mutableSetOf(CameraSettings.Stabilization.OFF)
        for (camera in cameras) {
            val own = options(camera, preferred)
            resolutions += own.resolutions
            rates += own.frameRates
            ranges += own.dynamicRanges
            stabilizations += own.stabilizations
        }
        val options = CameraOptions(
            resolutions = CameraSettings.Resolution.entries.filter { it in resolutions }.ifEmpty { listOf(CameraSettings.Resolution.HD1080) },
            frameRates = CameraSettings.FRAME_RATES.filter { it in rates }.ifEmpty { listOf(30) },
            dynamicRanges = CameraSettings.Dynamic.entries.filter { it in ranges }.ifEmpty { listOf(CameraSettings.Dynamic.SDR) },
            stabilizations = CameraSettings.Stabilization.entries.filter { it in stabilizations },
            isFrontCamera = cameras.any { it.lensFacing == CameraSelector.LENS_FACING_FRONT }
        )
        return nearest(preferred, options) to options
    }

    /** What one camera offers, given the dynamic range asked for. */
    fun options(camera: CameraInfo, preferred: CameraSettings): CameraOptions {
        val capabilities = runCatching { Recorder.getVideoCapabilities(camera) }.getOrNull()
            ?: return CameraOptions(isFrontCamera = camera.lensFacing == CameraSelector.LENS_FACING_FRONT)
        val ranges = CameraSettings.Dynamic.entries.filter { it.range in capabilities.supportedDynamicRanges }
            .ifEmpty { listOf(CameraSettings.Dynamic.SDR) }
        val range = if (preferred.dynamicRange in ranges) preferred.dynamicRange else ranges.first()
        val resolutions = capabilities.getSupportedQualities(range.range).mapNotNull(CameraSettings.Resolution::of)
        val frameRanges = runCatching { camera.supportedFrameRateRanges }.getOrDefault(emptySet())
        val rates = CameraSettings.FRAME_RATES.filter { rate -> frameRanges.any { it.upper == rate } }
        return CameraOptions(
            resolutions = CameraSettings.Resolution.entries.filter { it in resolutions },
            frameRates = rates.ifEmpty { listOf(30) },
            dynamicRanges = ranges,
            stabilizations = if (capabilities.isStabilizationSupported) {
                CameraSettings.Stabilization.entries.toList()
            } else {
                listOf(CameraSettings.Stabilization.OFF)
            },
            isFrontCamera = camera.lensFacing == CameraSelector.LENS_FACING_FRONT
        )
    }

    /** The reader's choices moved to the nearest of `options`: the next one down, or else the lowest. */
    fun nearest(preferred: CameraSettings, options: CameraOptions): CameraSettings = preferred.copy(
        resolution = nearest(preferred.resolution, options.resolutions, CameraSettings.Resolution.entries),
        frameRate = if (preferred.frameRate in options.frameRates) {
            preferred.frameRate
        } else {
            options.frameRates.lastOrNull { it <= preferred.frameRate } ?: options.frameRates.first()
        },
        dynamicRange = if (preferred.dynamicRange in options.dynamicRanges) preferred.dynamicRange else options.dynamicRanges.first(),
        stabilization = nearest(preferred.stabilization, options.stabilizations, CameraSettings.Stabilization.entries)
    )

    private fun <T> nearest(value: T, available: List<T>, all: List<T>): T {
        if (value in available || available.isEmpty()) return value
        val index = all.indexOf(value)
        return available.lastOrNull { all.indexOf(it) < index } ?: available.first()
    }

    suspend fun awaitProvider(context: Context): ProcessCameraProvider = suspendCancellableCoroutine { continuation ->
        val future = ProcessCameraProvider.getInstance(context.applicationContext)
        future.addListener({ continuation.resume(future.get()) }, ContextCompat.getMainExecutor(context))
    }
}

/**
 * The camera behind a reader: a preview filling the screen, and a recording
 * that goes straight into the device's videos, under Movies/CueCard. Lives on
 * the main thread; CameraX does its own work off it.
 *
 * Focus and brightness follow the biggest face in the picture, as a camera
 * app does, so hands moved in front of it don't take the focus. A tap focuses
 * somewhere else instead, and touch and hold locks focus and brightness there.
 */
@OptIn(ExperimentalCamera2Interop::class)
class CameraRecorder(context: Context) {
    companion object {
        /** What recording needs, and below Android 10 what writing to Movies needs too. */
        val permissions: Array<String>
            get() = buildList {
                add(Manifest.permission.CAMERA)
                add(Manifest.permission.RECORD_AUDIO)
                if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) add(Manifest.permission.WRITE_EXTERNAL_STORAGE)
            }.toTypedArray()

        /** The furthest zoom offered, as far as a lens is useful for a talking head. */
        private const val MAX_ZOOM = 10.0
        /** As far as a pinch goes on the front camera, which only crops. */
        private const val FRONT_MAX_ZOOM = 2.0

        /** How long a tap's focus holds before the face is followed again. */
        private const val POINT_FOCUS_SECONDS = 5L

        /** How often the faces found are looked at, at most. */
        private const val FACE_INTERVAL_MILLIS = 250L

        /**
         * How far, as a share of the picture, the face followed moves before
         * focus moves with it, so small moves don't send the lens hunting.
         */
        private const val FACE_MOVE = 0.04f
    }

    /** What a touch did to the focus. */
    enum class Focus {
        /** Focused there, until the face is followed again. */
        POINT,
        /** Focus and brightness held where they are. */
        LOCKED
    }

    private val context = context.applicationContext
    private val handler = Handler(Looper.getMainLooper())

    var isReady by mutableStateOf(false)
        private set
    var isRecording by mutableStateOf(false)
        private set
    var isPaused by mutableStateOf(false)
        private set
    /** Waiting on the camera to start, pause, resume or flip. */
    var isBusy by mutableStateOf(false)
        private set
    /** How long the take has recorded, pauses left out, in seconds. */
    var recordedSeconds by mutableLongStateOf(0L)
        private set
    /** As the Camera app counts it: 1× is the main lens. */
    var zoom by mutableDoubleStateOf(1.0)
        private set
    /** The zoom stops the camera has, smallest first. */
    var zoomSteps by mutableStateOf(listOf(1.0))
        private set
    /** What the camera on screen records with now; none with the camera off. */
    var activeSettings by mutableStateOf<CameraSettings?>(null)
        private set
    /** Which way the camera on screen faces. */
    var lensFacing by mutableStateOf(LastCamera.lensFacing(context))
        private set
    /**
     * A note over the camera: what just happened, until it fades, or how
     * things stand, for as long as they do.
     */
    var message by mutableStateOf<String?>(null)
        private set
    /** The take just saved, by its ID in the gallery, while the note saying so is up. */
    var savedTakeId by mutableStateOf<String?>(null)
        private set
    private val fadeMessage = Runnable {
        message = null
        savedTakeId = null
    }
    /**
     * From the flip until the other camera's picture is showing. The last
     * picture, `lastPicture`, covers the switch meanwhile, so it never shows
     * half-turned frames.
     */
    var isSwitchingCamera by mutableStateOf(false)
        private set
    /** The picture as it was shown just before the last flip. */
    var lastPicture by mutableStateOf<Bitmap?>(null)
        private set
    private val endSwitch = Runnable { isSwitchingCamera = false }
    /** The size of the picture the camera sends, as its sensor sees it; null until it first shows. */
    private var pictureSize by mutableStateOf<Size?>(null)

    private var provider: ProcessCameraProvider? = null
    private var camera: Camera? = null
    /** Made again each time a camera opens, to find faces where the camera can. */
    private var preview: Preview = Preview.Builder().build()
    /** Made again each time a camera opens, with the settings it records with. */
    private var videoCapture: VideoCapture<Recorder> = videoCapture(null, CameraSettings())
    private var recording: Recording? = null
    private var owner: LifecycleOwner? = null
    private var scriptId: String? = null
    /** When the take started, for the session it's filed under. */
    private var startedAt = 0L
    private var isVisible = false
    /** The saved settings the camera on screen was opened with. */
    private var boundWith = CameraSettings()
    private var minZoom = 1.0
    private var maxZoom = 1.0

    // Following faces. Set on the main thread; the capture callback only reads.

    /** Off once the reader focuses somewhere of their own, until focus starts over. */
    @Volatile private var followsFace = true
    @Volatile private var lastFaceCheck = 0L
    /** Where the followed face was when focus last moved to it. */
    private var followedFace: Rect? = null
    private var activeArray: Rect? = null
    private var focusRegions = 0
    private var exposureRegions = 0
    private val followAgain = Runnable { resetFocus() }

    val hasPermissions: Boolean
        get() = permissions.all {
            ContextCompat.checkSelfPermission(context, it) == PackageManager.PERMISSION_GRANTED
        }

    /** Where the picture is shown, and which way up the screen is. */
    var previewView: PreviewView? = null
        private set

    /** The picture showing, for its shape, and after a flip, that the other camera is in place. */
    private val streamObserver = Observer<PreviewView.StreamState> { state ->
        if (state != PreviewView.StreamState.STREAMING) return@Observer
        preview.resolutionInfo?.resolution?.let { pictureSize = it }
        if (isSwitchingCamera) {
            handler.removeCallbacks(endSwitch)
            isSwitchingCamera = false
        }
    }

    fun attach(view: PreviewView) {
        previewView = view
        preview.surfaceProvider = view.surfaceProvider
        view.previewStreamState.observeForever(streamObserver)
    }

    fun detach(view: PreviewView) {
        view.previewStreamState.removeObserver(streamObserver)
        if (previewView === view) previewView = null
    }

    /**
     * The width of the picture over its height, as it shows on a screen turned
     * to `displayRotation`. Null until the camera's picture has shown.
     */
    fun pictureAspect(displayRotation: Int): Float? {
        val size = pictureSize ?: return null
        val camera = camera ?: return null
        if (size.width <= 0 || size.height <= 0) return null
        val turned = camera.cameraInfo.getSensorRotationDegrees(displayRotation) % 180 != 0
        return if (turned) size.height.toFloat() / size.width else size.width.toFloat() / size.height
    }

    /** Open the camera for `owner`, which closes it whenever it stops. */
    suspend fun prepare(owner: LifecycleOwner, scriptId: String?) {
        isVisible = true
        this.owner = owner
        this.scriptId = scriptId
        if (!hasPermissions) {
            show(AppStrings.get(R.string.camera_access_needed), fadesAfterMillis = null)
            return
        }
        val provider = provider ?: CameraCapabilities.awaitProvider(context).also { provider = it }
        if (!isVisible) return
        bind(provider, owner)
    }

    /**
     * Recording at the nearest `camera` has to `saved`. Without a camera, the
     * defaults.
     */
    private fun videoCapture(camera: CameraInfo?, settings: CameraSettings): VideoCapture<Recorder> {
        val recorder = Recorder.Builder()
            .setQualitySelector(
                QualitySelector.from(settings.resolution.quality, FallbackStrategy.lowerQualityOrHigherThan(Quality.SD))
            )
            .build()
        return VideoCapture.Builder(recorder).apply {
            if (camera != null) {
                setDynamicRange(settings.dynamicRange.range)
                setTargetFrameRate(Range(settings.frameRate, settings.frameRate))
                setVideoStabilizationEnabled(settings.stabilization == CameraSettings.Stabilization.STANDARD)
            }
            setMirrorMode(if (settings.mirrorsFrontCamera) MirrorMode.MIRROR_MODE_ON_FRONT_ONLY else MirrorMode.MIRROR_MODE_OFF)
        }.build()
    }

    /** A preview that reports the faces it finds, on a camera that finds them. */
    private fun preview(camera: CameraInfo?): Preview {
        val builder = Preview.Builder()
        val characteristics = camera?.let { runCatching { Camera2CameraInfo.from(it) }.getOrNull() }
        val faceModes = characteristics?.getCameraCharacteristic(CameraCharacteristics.STATISTICS_INFO_AVAILABLE_FACE_DETECT_MODES)
        activeArray = characteristics?.getCameraCharacteristic(CameraCharacteristics.SENSOR_INFO_ACTIVE_ARRAY_SIZE)
        focusRegions = characteristics?.getCameraCharacteristic(CameraCharacteristics.CONTROL_MAX_REGIONS_AF) ?: 0
        exposureRegions = characteristics?.getCameraCharacteristic(CameraCharacteristics.CONTROL_MAX_REGIONS_AE) ?: 0
        val findsFaces = faceModes?.contains(CameraMetadata.STATISTICS_FACE_DETECT_MODE_SIMPLE) == true &&
            activeArray != null && (focusRegions > 0 || exposureRegions > 0)
        if (findsFaces) {
            Camera2Interop.Extender(builder)
                .setCaptureRequestOption(
                    CaptureRequest.STATISTICS_FACE_DETECT_MODE,
                    CameraMetadata.STATISTICS_FACE_DETECT_MODE_SIMPLE
                )
                .setSessionCaptureCallback(faceCallback)
        }
        return builder.build()
    }

    /** Hands the faces found to the main thread, a few times a second. */
    private val faceCallback = object : CameraCaptureSession.CaptureCallback() {
        override fun onCaptureCompleted(session: CameraCaptureSession, request: CaptureRequest, result: TotalCaptureResult) {
            if (!followsFace) return
            val now = SystemClock.elapsedRealtime()
            if (now - lastFaceCheck < FACE_INTERVAL_MILLIS) return
            lastFaceCheck = now
            val faces = result.get(CaptureResult.STATISTICS_FACES) ?: return
            handler.post { follow(faces) }
        }
    }

    private fun bind(provider: ProcessCameraProvider, owner: LifecycleOwner) {
        val selector = CameraSelector.Builder().requireLensFacing(lensFacing).build()
        val info = runCatching { provider.availableCameraInfos.firstOrNull { it.lensFacing == lensFacing } }.getOrNull()
        // Settings may have changed since the camera was last on.
        val saved = CameraSettings.saved(context)
        boundWith = saved
        // Opened again, the camera comes back as it was left.
        val keptZoom = when {
            isReady -> zoom
            lensFacing == LastCamera.lensFacing(context) -> LastCamera.zoom(context)
            else -> 1.0
        }
        try {
            provider.unbindAll()
            preview = preview(info)
            previewView?.let { preview.surfaceProvider = it.surfaceProvider }
            val (camera, settings) = try {
                val settings = info?.let { CameraCapabilities.nearest(saved, CameraCapabilities.options(it, saved)) } ?: saved
                videoCapture = videoCapture(info, settings)
                provider.bindToLifecycle(owner, selector, preview, videoCapture) to settings
            } catch (e: Exception) {
                // A combination this camera turned down: record as it would by default.
                provider.unbindAll()
                val fallback = CameraSettings(
                    resolution = CameraSettings.Resolution.HD1080,
                    dynamicRange = CameraSettings.Dynamic.SDR,
                    stabilization = CameraSettings.Stabilization.OFF,
                    mirrorsFrontCamera = saved.mirrorsFrontCamera,
                    exposure = saved.exposure
                )
                videoCapture = videoCapture(null, fallback)
                provider.bindToLifecycle(owner, selector, preview, videoCapture) to fallback
            }
            this.camera = camera
            camera.cameraInfo.zoomState.value?.let { state ->
                minZoom = state.minZoomRatio.toDouble()
                maxZoom = maxOf(minOf(state.maxZoomRatio.toDouble(), MAX_ZOOM), minZoom)
                if (lensFacing == CameraSelector.LENS_FACING_FRONT) {
                    // The front camera has one lens, so every stop is a crop:
                    // the whole of its picture, 1× and 2×, and a pinch goes no further.
                    maxZoom = maxOf(minOf(state.maxZoomRatio.toDouble(), FRONT_MAX_ZOOM), minZoom)
                    zoomSteps = listOf(minZoom, 1.0, 2.0)
                        .map { (it * 10).roundToInt() / 10.0 }
                        .filter { it >= minZoom - 0.01 && it <= maxZoom + 0.01 }
                        .distinct()
                        .sorted()
                        .ifEmpty { listOf(minZoom) }
                } else {
                    // The stops a camera app offers, rounded the way it labels them.
                    zoomSteps = listOf(minZoom, 1.0, 2.0, 5.0)
                        .map { (it * 10).roundToInt() / 10.0 }
                        .filter { it >= minZoom - 0.01 && it <= maxZoom + 0.01 }
                        .distinct()
                        .sorted()
                        .ifEmpty { listOf(minZoom) }
                }
            }
            zoom = keptZoom.coerceIn(minZoom, maxZoom)
            camera.cameraControl.setZoomRatio(zoom.toFloat())
            activeSettings = settings.copy(exposure = setExposure(camera, settings.exposure))
            resetFocus()
            isReady = true
            show(null)
        } catch (e: Exception) {
            isReady = false
            activeSettings = null
            handler.removeCallbacks(endSwitch)
            isSwitchingCamera = false
            SupportDetails.recordProblem("Camera start", e)
            // The only word on why there's no picture.
            show(AppStrings.get(R.string.camera_unavailable), fadesAfterMillis = null)
        }
    }

    /**
     * Takes up `settings`, just saved. The exposure follows at once, even
     * mid-take; anything else starts the camera over with it, unless a take
     * is under way, which a new format would end. That waits for the next
     * time the camera opens.
     */
    fun settingsChanged(settings: CameraSettings) {
        val camera = camera ?: return
        val active = activeSettings ?: return
        if (!isReady) return
        if (settings.copy(exposure = 0f) == boundWith.copy(exposure = 0f)) {
            boundWith = settings
            activeSettings = active.copy(exposure = setExposure(camera, settings.exposure))
            return
        }
        if (isRecording || isBusy) return
        val provider = provider ?: return
        val owner = owner ?: return
        bind(provider, owner)
    }

    /** Brighter or darker than the camera chooses, in stops: the reader's choice. */
    val exposure: Float get() = boundWith.exposure

    /**
     * Makes the picture brighter or darker at once, mid-take too. Kept for
     * next time once `saves` says the reader has let go.
     */
    fun setExposure(stops: Float, saves: Boolean) {
        val camera = camera ?: return
        if (!isReady) return
        val clamped = if (stops.isFinite()) stops.coerceIn(CameraSettings.EXPOSURE_RANGE) else 0f
        if (clamped != boundWith.exposure) {
            boundWith = boundWith.copy(exposure = clamped)
            activeSettings = activeSettings?.copy(exposure = setExposure(camera, clamped))
        }
        if (!saves) return
        val saved = CameraSettings.saved(context)
        if (saved.exposure != clamped) saved.copy(exposure = clamped).save(context)
    }

    /** Brighter or darker by `stops`, as near as the camera's steps go. Returns the stops set. */
    private fun setExposure(camera: Camera, stops: Float): Float {
        val state = camera.cameraInfo.exposureState
        if (!state.isExposureCompensationSupported) return 0f
        val step = state.exposureCompensationStep.toFloat()
        if (step <= 0f) return 0f
        val range = state.exposureCompensationRange
        val index = (stops / step).roundToInt().coerceIn(range.lower, range.upper)
        camera.cameraControl.setExposureCompensationIndex(index)
        return index * step
    }

    // MARK: Focus

    /**
     * Focuses, and sets the brightness, where the reader touched: a point in
     * the preview's own coordinates. Locked holds both there until the next
     * touch. Null when the camera can't.
     */
    fun focus(x: Float, y: Float, locks: Boolean): Focus? {
        val camera = camera ?: return null
        val view = previewView ?: return null
        if (!isReady) return null
        val point = view.meteringPointFactory.createPoint(x, y)
        val action = FocusMeteringAction.Builder(point, FocusMeteringAction.FLAG_AF or FocusMeteringAction.FLAG_AE)
            .apply { if (locks) disableAutoCancel() else setAutoCancelDuration(POINT_FOCUS_SECONDS, TimeUnit.SECONDS) }
            .build()
        if (!camera.cameraInfo.isFocusMeteringSupported(action)) return null
        // The reader's subject, not the face, until focus starts over.
        followsFace = false
        followedFace = null
        handler.removeCallbacks(followAgain)
        val interop = Camera2CameraControl.from(camera.cameraControl)
        interop.clearCaptureRequestOptions()
        val result = camera.cameraControl.startFocusAndMetering(action)
        if (locks) {
            // Once the brightness has settled there, it's held.
            result.addListener({
                if (this.camera === camera && !followsFace) {
                    interop.setCaptureRequestOptions(
                        CaptureRequestOptions.Builder()
                            .setCaptureRequestOption(CaptureRequest.CONTROL_AE_LOCK, true)
                            .build()
                    )
                }
            }, ContextCompat.getMainExecutor(context))
        } else {
            // As focus goes back to the camera, the face is followed again.
            handler.postDelayed(followAgain, TimeUnit.SECONDS.toMillis(POINT_FOCUS_SECONDS))
        }
        return if (locks) Focus.LOCKED else Focus.POINT
    }

    /** Back to focusing and exposing on its own, following a face, as the camera starts. */
    fun resetFocus() {
        handler.removeCallbacks(followAgain)
        followedFace = null
        followsFace = true
        val camera = camera ?: return
        Camera2CameraControl.from(camera.cameraControl).clearCaptureRequestOptions()
        camera.cameraControl.cancelFocusAndMetering()
    }

    /**
     * Holds focus and brightness on the face followed, or else the biggest.
     * While none is found, focus stays where it was: a face turned away for a
     * moment doesn't pull focus to the background.
     */
    private fun follow(faces: Array<Face>) {
        val camera = camera ?: return
        val array = activeArray ?: return
        if (!followsFace || !isReady) return
        val face = faces.maxByOrNull { it.bounds.width() * it.bounds.height() } ?: return
        val bounds = Rect(face.bounds)
        if (!bounds.intersect(0, 0, array.width(), array.height())) return
        followedFace?.let { last ->
            val dx = abs(bounds.exactCenterX() - last.exactCenterX()) / array.width()
            val dy = abs(bounds.exactCenterY() - last.exactCenterY()) / array.height()
            if (dx < FACE_MOVE && dy < FACE_MOVE) return
        }
        val region = arrayOf(MeteringRectangle(bounds, MeteringRectangle.METERING_WEIGHT_MAX - 1))
        val options = CaptureRequestOptions.Builder().apply {
            if (focusRegions > 0) setCaptureRequestOption(CaptureRequest.CONTROL_AF_REGIONS, region)
            if (exposureRegions > 0) setCaptureRequestOption(CaptureRequest.CONTROL_AE_REGIONS, region)
        }.build()
        Camera2CameraControl.from(camera.cameraControl).setCaptureRequestOptions(options)
        followedFace = bounds
    }

    // MARK: Recording

    /** Starts a recording, or resumes a paused one. */
    fun record() {
        if (isRecording) setRecordingPaused(false) else start()
    }

    @SuppressLint("MissingPermission")
    fun start() {
        if (!isReady || isBusy || isRecording) return
        if (!hasPermissions) {
            show(AppStrings.get(R.string.camera_access_needed), fadesAfterMillis = null)
            return
        }
        val values = ContentValues().apply {
            put(MediaStore.MediaColumns.DISPLAY_NAME, "CueCard ${System.currentTimeMillis()}")
            put(MediaStore.MediaColumns.MIME_TYPE, "video/mp4")
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                put(MediaStore.MediaColumns.RELATIVE_PATH, "Movies/CueCard")
            }
        }
        val options = MediaStoreOutputOptions.Builder(context.contentResolver, MediaStore.Video.Media.EXTERNAL_CONTENT_URI)
            .setContentValues(values)
            .build()

        // Level with the screen as the app is held now.
        videoCapture.targetRotation = previewView?.display?.rotation ?: Surface.ROTATION_0
        show(null)
        isBusy = true
        isPaused = false
        recordedSeconds = 0
        recording = try {
            videoCapture.output.prepareRecording(context, options)
                .withAudioEnabled()
                .start(ContextCompat.getMainExecutor(context), ::handle)
        } catch (e: Exception) {
            isBusy = false
            SupportDetails.recordProblem("Video recording start", e)
            show(AppStrings.get(R.string.camera_not_ready))
            null
        }
    }

    fun togglePause() {
        setRecordingPaused(!isPaused)
    }

    fun setRecordingPaused(paused: Boolean) {
        val recording = recording ?: return
        if (!isRecording || isBusy || paused == isPaused) return
        isBusy = true
        if (paused) recording.pause() else recording.resume()
    }

    fun stop() {
        val recording = recording ?: return
        isBusy = true
        // The camera has stopped; only the file is still being finished.
        show(AppStrings.get(R.string.saving_video), fadesAfterMillis = null)
        recording.stop()
    }

    // MARK: Zoom and cameras

    /** Zooms to `value`, as the Camera app counts it, within what the camera has. */
    fun zoomTo(value: Double) {
        val camera = camera ?: return
        // Nothing to move between, as on the front camera.
        if (!isReady || maxZoom <= zoomSteps.first()) return
        zoom = value.coerceIn(minZoom, maxZoom)
        camera.cameraControl.setZoomRatio(zoom.toFloat())
        LastCamera.save(context, lensFacing, zoom)
    }

    fun switchCamera() {
        val provider = provider ?: return
        val owner = owner ?: return
        if (!isReady || isBusy || isRecording) return
        lensFacing = if (lensFacing == CameraSelector.LENS_FACING_FRONT) {
            CameraSelector.LENS_FACING_BACK
        } else {
            CameraSelector.LENS_FACING_FRONT
        }
        // The last picture holds, until the other camera's shows.
        lastPicture = previewView?.bitmap
        isSwitchingCamera = true
        handler.removeCallbacks(endSwitch)
        handler.postDelayed(endSwitch, 3_000)
        // Each camera starts at its main lens.
        isReady = false
        zoom = 1.0
        LastCamera.save(context, lensFacing, zoom)
        bind(provider, owner)
    }

    /**
     * Close the camera. A take still recording stops and is saved, even once
     * the reader it was recorded over has gone.
     */
    fun suspend() {
        isVisible = false
        isReady = false
        activeSettings = null
        handler.removeCallbacks(followAgain)
        handler.removeCallbacks(endSwitch)
        isSwitchingCamera = false
        lastPicture = null
        recording?.stop()
        provider?.unbindAll()
        camera = null
    }

    /**
     * Shows `text` over the camera, in place of any note before it. One about
     * something that just happened fades after a few seconds; one about how
     * things stand, with `fadesAfterMillis` null, stays until replaced.
     */
    private fun show(text: String?, fadesAfterMillis: Long? = 3_000) {
        handler.removeCallbacks(fadeMessage)
        savedTakeId = null
        message = text
        if (text != null && fadesAfterMillis != null) handler.postDelayed(fadeMessage, fadesAfterMillis)
    }

    private fun handle(event: VideoRecordEvent) {
        recordedSeconds = event.recordingStats.recordedDurationNanos / 1_000_000_000
        when (event) {
            is VideoRecordEvent.Start -> {
                startedAt = System.currentTimeMillis()
                isRecording = true
                isBusy = false
            }
            is VideoRecordEvent.Pause -> {
                isPaused = true
                isBusy = false
            }
            is VideoRecordEvent.Resume -> {
                isPaused = false
                isBusy = false
            }
            is VideoRecordEvent.Finalize -> {
                recording = null
                isRecording = false
                isPaused = false
                isBusy = false
                // A camera closed mid-take still leaves its video behind.
                val kept = event.error == VideoRecordEvent.Finalize.ERROR_NONE ||
                    event.error == VideoRecordEvent.Finalize.ERROR_SOURCE_INACTIVE
                if (!kept) SupportDetails.recordProblem("Video recording, error ${event.error}", event.cause)
                if (kept && event.outputResults.outputUri != android.net.Uri.EMPTY) {
                    scriptId?.let {
                        TakeStore.getInstance(context).recordSession(it, startedAt, System.currentTimeMillis())
                    }
                    if (isVisible) {
                        // Up for longer than most, to be in time for Watch.
                        show(AppStrings.get(R.string.video_saved), fadesAfterMillis = 8_000)
                        savedTakeId = event.outputResults.outputUri.lastPathSegment
                    }
                } else if (isVisible) {
                    show(AppStrings.get(R.string.camera_stopped), fadesAfterMillis = 6_000)
                }
            }
            is VideoRecordEvent.Status -> Unit
        }
    }
}

/**
 * Which camera was last on, and how far it was zoomed, so the camera opens
 * again as it was left. The front until the camera is first flipped.
 */
object LastCamera {
    private const val PREFS = "camera"
    private const val FACING_KEY = "camera_lens_facing"
    private const val ZOOM_KEY = "camera_zoom"

    fun lensFacing(context: Context): Int =
        if (context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getString(FACING_KEY, null) == "back") {
            CameraSelector.LENS_FACING_BACK
        } else {
            CameraSelector.LENS_FACING_FRONT
        }

    /** As the Camera app counts it, 1× being the main lens. */
    fun zoom(context: Context): Double =
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getFloat(ZOOM_KEY, 1f).toDouble()

    fun save(context: Context, lensFacing: Int, zoom: Double) {
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit {
            putString(FACING_KEY, if (lensFacing == CameraSelector.LENS_FACING_BACK) "back" else "front")
            putFloat(ZOOM_KEY, zoom.toFloat())
        }
    }
}
