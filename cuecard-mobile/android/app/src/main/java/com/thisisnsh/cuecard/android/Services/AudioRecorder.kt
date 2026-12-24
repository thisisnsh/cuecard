package com.thisisnsh.cuecard.android.services

import android.Manifest
import android.annotation.SuppressLint
import android.content.ContentValues
import android.content.Context
import android.content.pm.PackageManager
import android.media.AudioDeviceInfo
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioRecord
import android.media.MediaRecorder
import android.media.MediaScannerConnection
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import android.provider.MediaStore
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableDoubleStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.core.content.ContextCompat
import androidx.core.content.edit
import com.thisisnsh.cuecard.android.AppStrings
import com.thisisnsh.cuecard.android.R
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import java.io.File
import java.io.FileOutputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.nio.channels.FileChannel
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.UUID
import java.util.concurrent.Executors
import kotlin.math.abs
import kotlin.math.log10

/**
 * How the microphone records an audio take: its quality, and which
 * microphone. Chosen from the recorder's gear, for both modes.
 */
@Serializable
data class AudioSettings(
    val quality: Quality = Quality.HIGH,
    /** The chosen microphone's key, or null for the one Android picks. */
    val microphoneId: String? = null
) {
    @Serializable
    enum class Quality {
        /** AAC in mono: small files, plenty for a voice note. */
        STANDARD,
        /** AAC at its best, in stereo from a microphone that has it. */
        HIGH,
        /** WAV: every detail the microphone hears, in big files. */
        LOSSLESS
    }

    companion object {
        private const val PREFS = "audio_settings"
        private const val KEY = "settings"
        private val json = Json { ignoreUnknownKeys = true }
        private var current: MutableStateFlow<AudioSettings>? = null

        private fun state(context: Context): MutableStateFlow<AudioSettings> =
            current ?: MutableStateFlow(load(context)).also { current = it }

        /** The saved settings, kept current as Settings changes them. */
        fun flow(context: Context): StateFlow<AudioSettings> = state(context).asStateFlow()

        fun saved(context: Context): AudioSettings = state(context).value

        private fun load(context: Context): AudioSettings {
            val stored = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getString(KEY, null)
                ?: return AudioSettings()
            return runCatching { json.decodeFromString<AudioSettings>(stored) }.getOrNull() ?: AudioSettings()
        }
    }

    fun save(context: Context) {
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit { putString(KEY, json.encodeToString(this@AudioSettings)) }
        state(context).value = this
    }
}

/** A microphone Android can record from now. */
data class Microphone(val id: String, val name: String, val device: AudioDeviceInfo)

object Microphones {
    /** Kinds of microphone a recording can be pointed at without a call's routing. */
    private val recordable = setOf(
        AudioDeviceInfo.TYPE_BUILTIN_MIC,
        AudioDeviceInfo.TYPE_WIRED_HEADSET,
        AudioDeviceInfo.TYPE_USB_DEVICE,
        AudioDeviceInfo.TYPE_USB_HEADSET,
        AudioDeviceInfo.TYPE_USB_ACCESSORY
    )

    /** The microphones connected now: the phone's own, and any wired or USB ones. */
    fun connected(context: Context): List<Microphone> {
        val manager = context.getSystemService(AudioManager::class.java) ?: return emptyList()
        val found = mutableListOf<Microphone>()
        for (device in manager.getDevices(AudioManager.GET_DEVICES_INPUTS)) {
            if (device.type !in recordable) continue
            val microphone = when (device.type) {
                // A phone can list its own microphone more than once, one for
                // each place on it; recording picks among them itself.
                AudioDeviceInfo.TYPE_BUILTIN_MIC -> Microphone("builtin", AppStrings.get(R.string.phone_microphone), device)
                else -> {
                    val product = device.productName?.toString()?.trim().orEmpty()
                    val name = product.ifEmpty {
                        AppStrings.get(
                            if (device.type == AudioDeviceInfo.TYPE_WIRED_HEADSET) R.string.wired_microphone else R.string.usb_microphone
                        )
                    }
                    // Android 8 can't tell two of the same kind and name apart.
                    val address = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) device.address else ""
                    Microphone("${device.type}:$address:$product", name, device)
                }
            }
            if (found.none { it.id == microphone.id }) found.add(microphone)
        }
        // The phone's own first, as Android lists it.
        return found.sortedBy { if (it.id == "builtin") 0 else 1 }
    }
}

/**
 * Records a take as sound alone, from the microphone chosen with its gear, at
 * the quality chosen there. The file goes into the device's recordings, under
 * Recordings/CueCard (Music/CueCard before Android 12), and the take is filed
 * with its script. Lives on the main thread; the microphone and the files,
 * which can take a moment, are worked on a queue of their own.
 *
 * The camera and it are never on together.
 */
class AudioRecorder(context: Context) {
    companion object {
        /** What recording needs, and below Android 10 what writing to Music needs too. */
        val permissions: Array<String>
            get() = buildList {
                add(Manifest.permission.RECORD_AUDIO)
                if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) add(Manifest.permission.WRITE_EXTERNAL_STORAGE)
            }.toTypedArray()

        /** The folder takes go in, as a file manager shows it. */
        val folderName: String
            get() = "${if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) Environment.DIRECTORY_RECORDINGS else Environment.DIRECTORY_MUSIC} › CueCard"

        private const val METER_MILLIS = 80L

        /** One thing at a time, in the order asked, so a stop waits for a start or a resume before it. */
        private val work = Executors.newSingleThreadExecutor { task ->
            Thread(task, "CueCard Recorder").apply { isDaemon = true }
        }
    }

    private val context = context.applicationContext
    private val handler = Handler(Looper.getMainLooper())

    var isReady by mutableStateOf(false)
        private set
    var isRecording by mutableStateOf(false)
        private set
    var isPaused by mutableStateOf(false)
        private set
    /** Waiting on the microphone to start, or to pick a paused take back up. */
    private var isStarting by mutableStateOf(false)
    /** Waiting on a take to be finished. */
    private var isStopping by mutableStateOf(false)
    /** Waiting on the microphone, for Record to say so. */
    val isBusy: Boolean get() = isStarting || isStopping
    /** How loud it is now, from 0 to 1, while recording. */
    var level by mutableDoubleStateOf(0.0)
        private set
    /** What just happened, until it fades, or why recording can't start. */
    var message by mutableStateOf<String?>(null)
        private set

    private var scriptId: String? = null
    private var scriptTitle = ""
    private var startedAt = 0L
    private var pausedAt: Long? = null
    private var pausedDuration = 0L
    /** The start being waited on. Cleared to call it off. */
    private var startId: UUID? = null
    /** The script the take under way started with. */
    private var recordingScriptId: String? = null

    private var output: Output? = null
    private var mediaRecorder: MediaRecorder? = null
    private var wav: WavRecorder? = null

    private val fadeMessage = Runnable { message = null }
    private val meter = object : Runnable {
        override fun run() {
            updateLevel()
            handler.postDelayed(this, METER_MILLIS)
        }
    }

    val hasPermissions: Boolean
        get() = permissions.all { ContextCompat.checkSelfPermission(context, it) == PackageManager.PERMISSION_GRANTED }

    /** Gets the microphone ready for a take of this script, once it's been allowed. */
    fun prepare(scriptId: String, title: String) {
        this.scriptId = scriptId
        scriptTitle = title
        if (!hasPermissions) {
            isReady = false
            show(AppStrings.get(R.string.microphone_access_needed), fadesAfterMillis = null)
            return
        }
        isReady = true
        if (!isRecording && !isBusy) show(null)
    }

    /** The microphone chosen in Settings, if it's connected. */
    private fun chosenMicrophone(): Microphone? {
        val id = AudioSettings.saved(context).microphoneId ?: return null
        return Microphones.connected(context).firstOrNull { it.id == id }
    }

    /** Starts a take, or picks up a paused one. */
    fun record() {
        if (isBusy) return
        if (isRecording) {
            resume()
            return
        }
        if (!isReady) return
        val id = UUID.randomUUID()
        startId = id
        isStarting = true
        recordingScriptId = scriptId
        show(null)
        val settings = AudioSettings.saved(context)
        val lossless = settings.quality == AudioSettings.Quality.LOSSLESS
        val name = fileName(if (lossless) "wav" else "m4a")
        work.execute {
            val take = start(name, settings.quality, lossless)
            handler.post { started(take, id) }
        }
    }

    /** A take under way: what's recording it, and where to. */
    private class Started(val output: Output, val mediaRecorder: MediaRecorder?, val wav: WavRecorder?, val at: Long) {
        fun release() {
            mediaRecorder?.release()
            wav?.release()
        }
    }

    /** Off the main thread: opens the file and the microphone. Null when either can't be. */
    private fun start(name: String, quality: AudioSettings.Quality, lossless: Boolean): Started? {
        val device = chosenMicrophone()?.device
        val output = Output.create(context, name, if (lossless) "audio/x-wav" else "audio/mp4")
        if (output == null) {
            SupportDetails.recordProblem("Audio recording file not created")
            return null
        }
        return runCatching {
            if (lossless) {
                WavRecorder.start(output.descriptor, device)?.let { Started(output, null, it, System.currentTimeMillis()) }
            } else {
                Started(output, startMediaRecorder(output, quality, device), null, System.currentTimeMillis())
            }
        }.onFailure { SupportDetails.recordProblem("Audio recording start", it) }.getOrNull() ?: run {
            output.discard(context)
            null
        }
    }

    private fun started(take: Started?, id: UUID) {
        // Called off while it was starting: nothing of it is kept.
        if (startId != id) {
            if (take != null) {
                work.execute {
                    take.wav?.finish()
                    take.release()
                    take.output.discard(context)
                }
            }
            return
        }
        startId = null
        isStarting = false
        if (take == null) {
            show(AppStrings.get(R.string.recording_not_started))
            return
        }
        output = take.output
        mediaRecorder = take.mediaRecorder
        wav = take.wav
        startedAt = take.at
        pausedAt = null
        pausedDuration = 0
        isPaused = false
        isRecording = true
        handler.post(meter)
    }

    private fun resume() {
        if (!isPaused) return
        isStarting = true
        val mediaRecorder = mediaRecorder
        val wav = wav
        work.execute {
            val resumed = runCatching {
                mediaRecorder?.resume()
                wav?.isPaused = false
            }.isSuccess
            val now = System.currentTimeMillis()
            handler.post {
                isStarting = false
                if (!resumed || !isRecording) return@post
                pausedAt?.let { pausedDuration += now - it }
                pausedAt = null
                isPaused = false
                // Stopped meanwhile: there's nothing left to show the level of.
                if (!isStopping) handler.post(meter)
            }
        }
    }

    @SuppressLint("MissingPermission")
    private fun startMediaRecorder(output: Output, quality: AudioSettings.Quality, device: AudioDeviceInfo?): MediaRecorder {
        val recorder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) MediaRecorder(context) else @Suppress("DEPRECATION") MediaRecorder()
        try {
            recorder.setAudioSource(MediaRecorder.AudioSource.MIC)
            recorder.setOutputFormat(MediaRecorder.OutputFormat.MPEG_4)
            recorder.setAudioEncoder(MediaRecorder.AudioEncoder.AAC)
            if (quality == AudioSettings.Quality.STANDARD) {
                recorder.setAudioChannels(1)
                recorder.setAudioSamplingRate(44_100)
                recorder.setAudioEncodingBitRate(96_000)
            } else {
                val stereo = device?.channelCounts?.let { it.isEmpty() || it.any { count -> count >= 2 } } ?: true
                recorder.setAudioChannels(if (stereo) 2 else 1)
                recorder.setAudioSamplingRate(48_000)
                recorder.setAudioEncodingBitRate(if (stereo) 256_000 else 160_000)
            }
            recorder.setOutputFile(output.descriptor.fileDescriptor)
            if (device != null && Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) recorder.setPreferredDevice(device)
            recorder.prepare()
            recorder.start()
        } catch (e: Exception) {
            recorder.release()
            throw e
        }
        return recorder
    }

    fun pause() {
        if (!isRecording || isPaused || isBusy) return
        val mediaRecorder = mediaRecorder
        val wav = wav
        wav?.isPaused = true
        work.execute { runCatching { mediaRecorder?.pause() } }
        pausedAt = System.currentTimeMillis()
        isPaused = true
        stopMetering()
    }

    /** Ends the take, and files it with the script it started with. One still starting is called off. */
    fun stop() {
        if (startId != null) {
            startId = null
            isStarting = false
        }
        if (!isRecording || isStopping) return
        isStopping = true
        stopMetering()
        val end = System.currentTimeMillis()
        val mediaRecorder = mediaRecorder
        val wav = wav
        val output = output
        val start = startedAt
        val scriptId = recordingScriptId
        work.execute {
            val stopped = runCatching { mediaRecorder?.stop() }.isSuccess && (wav?.finish() ?: true)
            mediaRecorder?.release()
            wav?.release()
            handler.post {
                val duration = recordedMillis(end)
                this.mediaRecorder = null
                this.wav = null
                this.output = null
                isStopping = false
                isRecording = false
                isPaused = false
                pausedAt = null
                if (output != null) file(output, stopped, start, duration, scriptId)
            }
        }
    }

    /** Keeps a finished take with its script, or throws away one with nothing in it. */
    private fun file(output: Output, stopped: Boolean, start: Long, duration: Long, scriptId: String?) {
        // Stopped too soon after starting, a recorder has nothing to keep.
        if (!stopped) {
            SupportDetails.recordProblem("Audio recording had nothing to keep")
            work.execute { output.discard(context) }
            showResult(AppStrings.get(R.string.recording_not_saved), fadesAfterMillis = 6_000)
            return
        }
        work.execute {
            output.publish(context) { uri ->
                handler.post {
                    if (uri == null) {
                        SupportDetails.recordProblem("Saving audio recording")
                        showResult(AppStrings.get(R.string.recording_not_saved), fadesAfterMillis = 6_000)
                        return@post
                    }
                    if (scriptId != null) {
                        TakeStore.getInstance(context).addAudioTake(
                            AudioTakeRecord(UUID.randomUUID().toString(), uri.toString(), start, duration),
                            scriptId
                        )
                    }
                    showResult(AppStrings.get(R.string.saved_audio_to, folderName))
                }
            }
        }
    }

    /** The recorder is put away: a take under way is kept, and one still starting is called off. */
    fun close() {
        stop()
        isReady = false
        handler.removeCallbacks(fadeMessage)
        message = null
    }

    fun recordedMillis(now: Long): Long {
        if (!isRecording) return 0
        return ((pausedAt ?: now) - startedAt - pausedDuration).coerceAtLeast(0)
    }

    /** A new file named for the script and the time, as a voice recorder names its recordings. */
    private fun fileName(extension: String): String {
        val title = scriptTitle.replace(Regex("""[/\\:?%*|"<>\n\r]"""), " ").trim().take(60)
        val time = SimpleDateFormat("yyyy-MM-dd HH.mm.ss", Locale.US).format(Date())
        return listOf(title.ifEmpty { null }, time).filterNotNull().joinToString(" ") + ".$extension"
    }

    // MARK: Level

    private fun updateLevel() {
        val peak = when {
            mediaRecorder != null -> runCatching { mediaRecorder?.maxAmplitude ?: 0 }.getOrDefault(0)
            wav != null -> wav?.takePeak() ?: 0
            else -> 0
        }
        // -50 dB and below is silence; 0 dB is as loud as it goes.
        val decibels = if (peak <= 0) -160.0 else 20 * log10(peak / 32_767.0)
        level = ((decibels + 50) / 50).coerceIn(0.0, 1.0)
    }

    private fun stopMetering() {
        handler.removeCallbacks(meter)
        level = 0.0
    }

    /** How a take ended, unless the recorder has been put away since. */
    private fun showResult(text: String, fadesAfterMillis: Long = 3_000) {
        if (isReady) show(text, fadesAfterMillis)
    }

    private fun show(text: String?, fadesAfterMillis: Long? = 3_000) {
        handler.removeCallbacks(fadeMessage)
        message = text
        if (text != null && fadesAfterMillis != null) handler.postDelayed(fadeMessage, fadesAfterMillis)
    }
}

/**
 * Where a take is written as it records: an entry in the device's audio,
 * hidden until it's finished, or below Android 10 a file in Music.
 */
private class Output(
    val descriptor: ParcelFileDescriptor,
    private val uri: Uri?,
    private val file: File?,
    private val mimeType: String
) {
    companion object {
        fun create(context: Context, name: String, mimeType: String): Output? = runCatching {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                val folder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                    Environment.DIRECTORY_RECORDINGS
                } else {
                    Environment.DIRECTORY_MUSIC
                }
                val values = ContentValues().apply {
                    put(MediaStore.MediaColumns.DISPLAY_NAME, name)
                    put(MediaStore.MediaColumns.MIME_TYPE, mimeType)
                    put(MediaStore.MediaColumns.RELATIVE_PATH, "$folder/CueCard")
                    put(MediaStore.MediaColumns.IS_PENDING, 1)
                }
                val collection = MediaStore.Audio.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
                val uri = context.contentResolver.insert(collection, values) ?: return@runCatching null
                val descriptor = context.contentResolver.openFileDescriptor(uri, "rw")
                if (descriptor == null) {
                    context.contentResolver.delete(uri, null, null)
                    return@runCatching null
                }
                Output(descriptor, uri, null, mimeType)
            } else {
                @Suppress("DEPRECATION")
                val folder = File(Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_MUSIC), "CueCard")
                folder.mkdirs()
                var file = File(folder, name)
                var copy = 2
                while (file.exists()) {
                    file = File(folder, "${name.substringBeforeLast('.')} $copy.${name.substringAfterLast('.')}")
                    copy += 1
                }
                val descriptor = ParcelFileDescriptor.open(
                    file,
                    ParcelFileDescriptor.MODE_READ_WRITE or ParcelFileDescriptor.MODE_CREATE or ParcelFileDescriptor.MODE_TRUNCATE
                )
                Output(descriptor, null, file, mimeType)
            }
        }.getOrNull()
    }

    /** The take is finished: shows it with the device's other recordings, and hands back where it is. */
    fun publish(context: Context, done: (Uri?) -> Unit) {
        runCatching { descriptor.close() }
        val entry = uri
        if (entry != null) {
            val values = ContentValues().apply { put(MediaStore.MediaColumns.IS_PENDING, 0) }
            val published = runCatching { context.contentResolver.update(entry, values, null, null) }.isSuccess
            done(if (published) entry else null)
            return
        }
        val file = file ?: return done(null)
        val main = Handler(Looper.getMainLooper())
        MediaScannerConnection.scanFile(context, arrayOf(file.absolutePath), arrayOf(mimeType)) { _, scanned ->
            main.post { done(scanned ?: Uri.fromFile(file)) }
        }
    }

    /** Nothing worth keeping was recorded. */
    fun discard(context: Context) {
        runCatching { descriptor.close() }
        uri?.let { runCatching { context.contentResolver.delete(it, null, null) } }
        file?.delete()
    }
}

/**
 * Lossless takes: 16-bit PCM straight from the microphone into a WAV file,
 * its header written once the length is known.
 */
private class WavRecorder private constructor(
    private val record: AudioRecord,
    private val channel: FileChannel,
    private val sampleRate: Int,
    private val channels: Int
) {
    companion object {
        private const val HEADER = 44

        @SuppressLint("MissingPermission")
        fun start(descriptor: ParcelFileDescriptor, device: AudioDeviceInfo?): WavRecorder? {
            val stereo = device?.channelCounts?.let { it.isEmpty() || it.any { count -> count >= 2 } } ?: true
            for (rate in intArrayOf(48_000, 44_100)) {
                for (channels in if (stereo) intArrayOf(2, 1) else intArrayOf(1)) {
                    val mask = if (channels == 2) AudioFormat.CHANNEL_IN_STEREO else AudioFormat.CHANNEL_IN_MONO
                    val minimum = AudioRecord.getMinBufferSize(rate, mask, AudioFormat.ENCODING_PCM_16BIT)
                    if (minimum <= 0) continue
                    val record = runCatching {
                        AudioRecord(MediaRecorder.AudioSource.MIC, rate, mask, AudioFormat.ENCODING_PCM_16BIT, minimum * 4)
                    }.getOrNull() ?: continue
                    if (record.state != AudioRecord.STATE_INITIALIZED) {
                        record.release()
                        continue
                    }
                    device?.let { record.preferredDevice = it }
                    val channel = FileOutputStream(descriptor.fileDescriptor).channel
                    channel.position(HEADER.toLong())
                    val recorder = WavRecorder(record, channel, rate, channels)
                    record.startRecording()
                    if (record.recordingState != AudioRecord.RECORDSTATE_RECORDING) {
                        record.release()
                        return null
                    }
                    recorder.thread.start()
                    return recorder
                }
            }
            return null
        }
    }

    @Volatile var isPaused = false
    @Volatile private var isRunning = true
    @Volatile private var peak = 0
    private var bytes = 0L

    private val thread = Thread({
        val buffer = ShortArray(sampleRate * channels / 10)
        val out = ByteBuffer.allocate(buffer.size * 2).order(ByteOrder.LITTLE_ENDIAN)
        while (isRunning) {
            val read = record.read(buffer, 0, buffer.size)
            if (read <= 0) continue
            // Paused, the microphone keeps being read so it's ready, but none of it is kept.
            if (isPaused) continue
            out.clear()
            var loudest = 0
            for (i in 0 until read) {
                val sample = buffer[i]
                out.putShort(sample)
                val size = abs(sample.toInt())
                if (size > loudest) loudest = size
            }
            out.flip()
            runCatching {
                while (out.hasRemaining()) bytes += channel.write(out)
            }
            if (loudest > peak) peak = loudest
        }
    }, "CueCard WAV")

    /** The loudest sample since last asked. */
    fun takePeak(): Int = peak.also { peak = 0 }

    /** Stops recording and writes the header. Whether there's a take to keep. */
    fun finish(): Boolean {
        isRunning = false
        runCatching { record.stop() }
        runCatching { thread.join(1_000) }
        return runCatching {
            val header = ByteBuffer.allocate(HEADER).order(ByteOrder.LITTLE_ENDIAN)
            val byteRate = sampleRate * channels * 2
            header.put("RIFF".toByteArray()).putInt((36 + bytes).toInt())
            header.put("WAVE".toByteArray())
            header.put("fmt ".toByteArray()).putInt(16).putShort(1).putShort(channels.toShort())
            header.putInt(sampleRate).putInt(byteRate).putShort((channels * 2).toShort()).putShort(16)
            header.put("data".toByteArray()).putInt(bytes.toInt())
            header.flip()
            channel.write(header, 0)
            channel.force(true)
            bytes > 0
        }.getOrDefault(false)
    }

    /** The file itself is closed by its owner, `Output`. */
    fun release() {
        isRunning = false
        runCatching { record.release() }
    }
}
