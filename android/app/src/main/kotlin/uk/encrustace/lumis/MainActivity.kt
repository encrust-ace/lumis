package uk.encrustace.lumis

import android.Manifest
import android.annotation.SuppressLint
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.MediaRecorder
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.provider.OpenableColumns
import java.io.File
import java.io.FileOutputStream
import androidx.core.app.ActivityCompat
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import kotlin.concurrent.thread
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.sin
import kotlin.math.sqrt

class MainActivity : FlutterActivity() {
    private val storageChannel = "uk.encrustace.lumis/storage"
    private val themeChannel = "uk.encrustace.lumis/theme"
    private val audioMethodChannel = "uk.encrustace.lumis/audio"
    private val audioEventChannel = "uk.encrustace.lumis/audio_stream"
    private val reqRecordAudio = 4102
    private val reqPickFile = 4103
    private val reqSaveFile = 4104
    private val statusChannelId = "lumis_status_v1"
    private val statusNotificationId = 4202
    private val broadcastStatusAction = "uk.encrustace.lumis.action.STATUS_NOTIF_ACTION"

    private var pendingPermissionResult: MethodChannel.Result? = null
    private var pendingPickFileResult: MethodChannel.Result? = null
    private var pendingSaveFileResult: MethodChannel.Result? = null
    private var pendingSaveFileContent: String? = null
    private var notificationPromptShown = false
    private var eventSink: EventChannel.EventSink? = null
    private val mainHandler = Handler(Looper.getMainLooper())

    @Volatile
    private var capturing = false
    private var audioThread: Thread? = null

    private var audioMethodChannelRef: MethodChannel? = null
    private val streamStopReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            when (intent?.action) {
                LumisStreamService.BROADCAST_STOPPED -> {
                    stopMicCapture()
                    mainHandler.post {
                        audioMethodChannelRef?.invokeMethod("onStreamStoppedFromNotification", null)
                    }
                }
                broadcastStatusAction -> {
                    val action = intent.getStringExtra("status_action") ?: return
                    mainHandler.post {
                        audioMethodChannelRef?.invokeMethod("onStatusNotificationAction", action)
                    }
                }
            }
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        val messenger = flutterEngine.dartExecutor.binaryMessenger
        val filter = IntentFilter().apply {
            addAction(LumisStreamService.BROADCAST_STOPPED)
            addAction(broadcastStatusAction)
        }
        ContextCompat.registerReceiver(
            this,
            streamStopReceiver,
            filter,
            ContextCompat.RECEIVER_NOT_EXPORTED,
        )

        MethodChannel(messenger, storageChannel).setMethodCallHandler { call, result ->
            when (call.method) {
                "getFilesDir" -> result.success(filesDir.absolutePath)
                "getDownloadsDir" -> {
                    val dir = Environment.getExternalStoragePublicDirectory(
                        Environment.DIRECTORY_DOWNLOADS,
                    )
                    result.success(dir?.absolutePath ?: filesDir.absolutePath)
                }
                "pickFile" -> {
                    if (pendingPickFileResult != null) {
                        result.success(null)
                    } else {
                        pendingPickFileResult = result
                        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                            addCategory(Intent.CATEGORY_OPENABLE)
                            type = "*/*"
                        }
                        @Suppress("DEPRECATION")
                        startActivityForResult(intent, reqPickFile)
                    }
                }
                "saveFile" -> {
                    if (pendingSaveFileResult != null) {
                        result.success(false)
                    } else {
                        val fileName = call.argument<String>("fileName") ?: "lumis-backup.json"
                        val content = call.argument<String>("content") ?: ""
                        pendingSaveFileResult = result
                        pendingSaveFileContent = content
                        val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                            addCategory(Intent.CATEGORY_OPENABLE)
                            type = "application/json"
                            putExtra(Intent.EXTRA_TITLE, fileName)
                        }
                        @Suppress("DEPRECATION")
                        startActivityForResult(intent, reqSaveFile)
                    }
                }
                else -> result.notImplemented()
            }
        }

        MethodChannel(messenger, themeChannel).setMethodCallHandler { call, result ->
            if (call.method == "getTheme") {
                val uiMode = resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK
                val colorScheme = when (uiMode) {
                    Configuration.UI_MODE_NIGHT_YES -> 1
                    Configuration.UI_MODE_NIGHT_NO -> 2
                    else -> 0
                }
                val accent = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                    try {
                        ContextCompat.getColor(this, android.R.color.system_accent1_500) and 0x00FFFFFF
                    } catch (_: Exception) {
                        0
                    }
                } else {
                    0
                }
                result.success(mapOf("colorScheme" to colorScheme, "accentColor" to accent))
            } else {
                result.notImplemented()
            }
        }

        val audioChannel = MethodChannel(messenger, audioMethodChannel)
        audioMethodChannelRef = audioChannel
        audioChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "hasMicPermission" -> result.success(hasMicPermission())
                "requestMicPermission" -> {
                    if (hasMicPermission()) {
                        ensureNotificationPermission()
                        result.success(true)
                    } else if (pendingPermissionResult != null) {
                        result.success(false)
                    } else {
                        pendingPermissionResult = result
                        val perms = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
                            !hasNotificationPermission()
                        ) {
                            arrayOf(
                                Manifest.permission.RECORD_AUDIO,
                                Manifest.permission.POST_NOTIFICATIONS,
                            )
                        } else {
                            arrayOf(Manifest.permission.RECORD_AUDIO)
                        }
                        ActivityCompat.requestPermissions(this, perms, reqRecordAudio)
                    }
                }
                "startMicCapture" -> {
                    if (!hasMicPermission()) {
                        result.error("NO_PERMISSION", "RECORD_AUDIO not granted", null)
                    } else {
                        startMicCapture()
                        result.success(true)
                    }
                }
                "stopMicCapture" -> {
                    stopMicCapture()
                    result.success(true)
                }
                "startStreamService" -> {
                    val withMic = call.argument<Boolean>("withMic") ?: false
                    val intent = Intent(this, LumisStreamService::class.java).apply {
                        action = LumisStreamService.ACTION_START
                        putExtra(LumisStreamService.EXTRA_WITH_MIC, withMic && hasMicPermission())
                    }
                    try {
                        ContextCompat.startForegroundService(this, intent)
                        android.util.Log.d("LumisStreamService", "startForegroundService dispatched (withMic=$withMic)")
                        result.success(true)
                    } catch (e: Exception) {
                        android.util.Log.e("LumisStreamService", "startForegroundService failed: ${e.message}", e)
                        result.error("FGS_FAILED", e.message, null)
                    }
                }
                "stopStreamService" -> {
                    val intent = Intent(this, LumisStreamService::class.java).apply {
                        action = LumisStreamService.ACTION_STOP
                    }
                    try {
                        startService(intent)
                    } catch (_: Exception) {
                    }
                    result.success(true)
                }
                "updateStatusNotification" -> {
                    val audioStreaming = call.argument<Boolean>("audioStreaming") ?: false
                    val screenSyncActive = call.argument<Boolean>("screenSyncActive") ?: false
                    val hasMedia = call.argument<Boolean>("hasMedia") ?: false
                    val isPlaying = call.argument<Boolean>("isPlaying") ?: false
                    val title = call.argument<String>("title") ?: ""
                    val artist = call.argument<String>("artist") ?: ""
                    updateStatusNotification(
                        audioStreaming,
                        screenSyncActive,
                        hasMedia,
                        isPlaying,
                        title,
                        artist,
                    )
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }

        EventChannel(messenger, audioEventChannel).setStreamHandler(
            object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    eventSink = events
                }

                override fun onCancel(arguments: Any?) {
                    eventSink = null
                    stopMicCapture()
                }
            },
        )
    }

    private fun hasMicPermission(): Boolean =
        ContextCompat.checkSelfPermission(this, Manifest.permission.RECORD_AUDIO) ==
            PackageManager.PERMISSION_GRANTED

    private fun hasNotificationPermission(): Boolean =
        Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU ||
            ContextCompat.checkSelfPermission(this, Manifest.permission.POST_NOTIFICATIONS) ==
            PackageManager.PERMISSION_GRANTED

    private fun ensureNotificationPermission() {
        if (notificationPromptShown) return
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            !hasNotificationPermission() &&
            pendingPermissionResult == null
        ) {
            notificationPromptShown = true
            ActivityCompat.requestPermissions(
                this,
                arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                4103,
            )
        }
    }

    private fun statusActionPendingIntent(reqCode: Int, action: String): PendingIntent {
        val intent = Intent(broadcastStatusAction).apply {
            setPackage(packageName)
            putExtra("status_action", action)
        }
        return PendingIntent.getBroadcast(
            this,
            reqCode,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
    }

    private fun updateStatusNotification(
        audioStreaming: Boolean,
        screenSyncActive: Boolean,
        hasMedia: Boolean,
        isPlaying: Boolean,
        title: String,
        artist: String,
    ) {
        val nm = getSystemService(NotificationManager::class.java) ?: return
        // Keep strictly ONE Lumis notification: LumisStreamService (4201) owns
        // the shade while phone audio/effect streaming is active.
        if (audioStreaming || (!screenSyncActive && !hasMedia)) {
            nm.cancel(statusNotificationId)
            return
        }
        if (!hasNotificationPermission()) {
            ensureNotificationPermission()
            return
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            nm.createNotificationChannel(
                NotificationChannel(
                    statusChannelId,
                    "Lumis Active Controls",
                    NotificationManager.IMPORTANCE_LOW,
                ).apply {
                    description = "Dynamic controls for Screen Sync and PC media"
                    setShowBadge(false)
                    enableVibration(false)
                    setSound(null, null)
                    lockscreenVisibility = Notification.VISIBILITY_PUBLIC
                },
            )
        }

        val openIntent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val openPending = PendingIntent.getActivity(
            this,
            20,
            openIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

        val builder = NotificationCompat.Builder(this, statusChannelId)
            .setSmallIcon(R.drawable.ic_stat_lumis)
            .setColor(0xFF38BDF8.toInt())
            .setSilent(true)
            .setOnlyAlertOnce(true)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setContentIntent(openPending)
            .setPriority(NotificationCompat.PRIORITY_LOW)

        if (screenSyncActive) {
            val body = if (hasMedia && title.isNotBlank()) {
                title
            } else {
                "Mirroring desktop monitor to your lights"
            }
            builder
                .setContentTitle("Screen Sync active")
                .setContentText(body)
                .setOngoing(true)
                .setCategory(NotificationCompat.CATEGORY_STATUS)
                .addAction(0, "Stop Sync", statusActionPendingIntent(21, "stop_screen_sync"))
            if (hasMedia) {
                builder
                    .addAction(
                        0,
                        if (isPlaying) "Pause" else "Play",
                        statusActionPendingIntent(23, "media_play"),
                    )
                    .addAction(
                        0,
                        "Next",
                        statusActionPendingIntent(25, "media_next"),
                    )
            }
        } else {
            val displayTitle = title.ifBlank {
                if (isPlaying) "PC media playing" else "PC media paused"
            }
            val displayBody = artist.ifBlank { "Desktop media controls" }
            builder
                .setContentTitle(displayTitle)
                .setContentText(displayBody)
                .setOngoing(false)
                .setCategory(NotificationCompat.CATEGORY_TRANSPORT)
                .addAction(0, "Prev", statusActionPendingIntent(24, "media_prev"))
                .addAction(0, if (isPlaying) "Pause" else "Play", statusActionPendingIntent(23, "media_play"))
                .addAction(0, "Next", statusActionPendingIntent(25, "media_next"))
        }

        nm.notify(statusNotificationId, builder.build())
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == reqRecordAudio) {
            val granted = grantResults.isNotEmpty() &&
                grantResults[0] == PackageManager.PERMISSION_GRANTED
            pendingPermissionResult?.success(granted)
            pendingPermissionResult = null
        }
    }

    @SuppressLint("MissingPermission")
    private fun startMicCapture() {
        if (capturing) return
        capturing = true

        audioThread = thread(name = "lumis-mic-capture") {
            val sampleRate = 16000
            val fftSize = 256
            val bandCount = 16
            val minBuf = AudioRecord.getMinBufferSize(
                sampleRate,
                AudioFormat.CHANNEL_IN_MONO,
                AudioFormat.ENCODING_PCM_16BIT,
            )
            val bufSize = maxOf(minBuf, fftSize * 4)

            val audioSource = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                MediaRecorder.AudioSource.UNPROCESSED
            } else {
                MediaRecorder.AudioSource.MIC
            }
            val recorder = try {
                AudioRecord(
                    audioSource,
                    sampleRate,
                    AudioFormat.CHANNEL_IN_MONO,
                    AudioFormat.ENCODING_PCM_16BIT,
                    bufSize,
                )
            } catch (_: Exception) {
                capturing = false
                return@thread
            }

            if (recorder.state != AudioRecord.STATE_INITIALIZED) {
                recorder.release()
                capturing = false
                return@thread
            }

            val pcm = ShortArray(fftSize)
            val re = DoubleArray(fftSize)
            val im = DoubleArray(fftSize)
            val hann = DoubleArray(fftSize) { i ->
                0.5 * (1.0 - cos(2.0 * PI * i / (fftSize - 1)))
            }
            // Peak-hold accumulator emitted at ~33 Hz (every 30 ms) to match
            // the 30 FPS DSP engine — halves UI/channel wakeups with zero lost beats.
            val peakBands = DoubleArray(bandCount)
            var peakEnergy = 0.0
            var peakOnset = 0.0
            var prevEnergy = 0.0
            var lastEmitNs = System.nanoTime()

            try {
                recorder.startRecording()
                while (capturing) {
                    val read = recorder.read(pcm, 0, fftSize)
                    if (read <= 0) continue

                    var sumSq = 0.0
                    for (i in 0 until fftSize) {
                        val s = if (i < read) pcm[i] / 32768.0 else 0.0
                        sumSq += s * s
                        re[i] = s * hann[i]
                        im[i] = 0.0
                    }

                    // Scale RMS so normal room music / voice maps comfortably into 0..1.
                    val rms = sqrt(sumSq / fftSize)
                    val energy = (rms * 4.5).coerceIn(0.0, 1.0)

                    fft(re, im)

                    // Group positive bins (1..fftSize/2) into 16 perceptual bands.
                    val half = fftSize / 2
                    var bassSum = 0.0
                    for (b in 0 until bandCount) {
                        val startBin = (b * b * half) / (bandCount * bandCount) + 1
                        val endBin = maxOf(
                            startBin + 1,
                            ((b + 1) * (b + 1) * half) / (bandCount * bandCount) + 1,
                        ).coerceAtMost(half)
                        var magSum = 0.0
                        var count = 0
                        for (k in startBin until endBin) {
                            magSum += sqrt(re[k] * re[k] + im[k] * im[k])
                            count++
                        }
                        val avg = if (count > 0) magSum / count else 0.0
                        val v = (avg * 0.22).coerceIn(0.0, 1.0)
                        if (b < 4) bassSum += v
                        if (v > peakBands[b]) peakBands[b] = v
                    }
                    // Bass-band spectral flux detects kick drums cleanly even
                    // during loud choruses with vocals/pads.
                    val bassEnergy = bassSum / 4.0
                    val onset = ((bassEnergy - prevEnergy) * 4.5).coerceIn(0.0, 1.0)
                    prevEnergy = prevEnergy * 0.62 + bassEnergy * 0.38
                    if (energy > peakEnergy) peakEnergy = energy
                    if (onset > peakOnset) peakOnset = onset

                    val nowNs = System.nanoTime()
                    if (nowNs - lastEmitNs >= 30_000_000L) {
                        val payload = DoubleArray(bandCount + 2)
                        for (b in 0 until bandCount) {
                            payload[b] = peakBands[b]
                            peakBands[b] = 0.0
                        }
                        payload[bandCount] = peakEnergy
                        payload[bandCount + 1] = peakOnset
                        peakEnergy = 0.0
                        peakOnset = 0.0
                        lastEmitNs = nowNs

                        mainHandler.post {
                            eventSink?.success(payload)
                        }
                    }
                }
            } catch (_: Exception) {
                // Stop gracefully on audio focus loss or dispose.
            } finally {
                try {
                    recorder.stop()
                } catch (_: Exception) {
                }
                recorder.release()
                capturing = false
            }
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        @Suppress("DEPRECATION")
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == reqSaveFile) {
            val res = pendingSaveFileResult
            val content = pendingSaveFileContent ?: ""
            pendingSaveFileResult = null
            pendingSaveFileContent = null
            if (resultCode != RESULT_OK || data?.data == null) {
                res?.success(false)
                return
            }
            val uri = data.data!!
            thread {
                val ok = try {
                    contentResolver.openOutputStream(uri)?.use { out ->
                        out.write(content.toByteArray(Charsets.UTF_8))
                        out.flush()
                    }
                    true
                } catch (_: Exception) {
                    false
                }
                mainHandler.post { res?.success(ok) }
            }
            return
        }
        if (requestCode == reqPickFile) {
            val res = pendingPickFileResult
            pendingPickFileResult = null
            if (resultCode != RESULT_OK || data?.data == null) {
                res?.success(null)
                return
            }
            val uri = data.data!!
            thread {
                try {
                    val name = queryDisplayName(uri) ?: "upload.bin"
                    val cacheDir = File(cacheDir, "lumis_upload")
                    cacheDir.mkdirs()
                    val dest = File(cacheDir, name)
                    contentResolver.openInputStream(uri)?.use { input ->
                        FileOutputStream(dest).use { output ->
                            input.copyTo(output)
                        }
                    }
                    mainHandler.post {
                        res?.success(mapOf("path" to dest.absolutePath, "name" to name))
                    }
                } catch (_: Exception) {
                    mainHandler.post { res?.success(null) }
                }
            }
        }
    }

    private fun queryDisplayName(uri: Uri): String? {
        var name: String? = null
        contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
            ?.use { cursor ->
                if (cursor.moveToFirst()) {
                    val idx = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                    if (idx >= 0) name = cursor.getString(idx)
                }
            }
        return name
    }

    private fun stopMicCapture() {
        capturing = false
        audioThread?.join(250)
        audioThread = null
    }

    override fun onDestroy() {
        try {
            unregisterReceiver(streamStopReceiver)
        } catch (_: Exception) {
        }
        stopMicCapture()
        try {
            getSystemService(NotificationManager::class.java)?.cancel(statusNotificationId)
        } catch (_: Exception) {
        }
        try {
            stopService(Intent(this, LumisStreamService::class.java))
        } catch (_: Exception) {
        }
        super.onDestroy()
    }

    // Compact in-place radix-2 Cooley-Tukey FFT.
    private fun fft(re: DoubleArray, im: DoubleArray) {
        val n = re.size
        var j = 0
        for (i in 1 until n) {
            var bit = n shr 1
            while ((j and bit) != 0) {
                j = j xor bit
                bit = bit shr 1
            }
            j = j xor bit
            if (i < j) {
                val tr = re[i]; re[i] = re[j]; re[j] = tr
                val ti = im[i]; im[i] = im[j]; im[j] = ti
            }
        }
        var len = 2
        while (len <= n) {
            val ang = -2.0 * PI / len
            val wLenRe = cos(ang)
            val wLenIm = sin(ang)
            var i = 0
            while (i < n) {
                var wRe = 1.0
                var wIm = 0.0
                for (k in 0 until len / 2) {
                    val uRe = re[i + k]
                    val uIm = im[i + k]
                    val vRe = re[i + k + len / 2] * wRe - im[i + k + len / 2] * wIm
                    val vIm = re[i + k + len / 2] * wIm + im[i + k + len / 2] * wRe
                    re[i + k] = uRe + vRe
                    im[i + k] = uIm + vIm
                    re[i + k + len / 2] = uRe - vRe
                    im[i + k + len / 2] = uIm - vIm
                    val nextRe = wRe * wLenRe - wIm * wLenIm
                    wIm = wRe * wLenIm + wIm * wLenRe
                    wRe = nextRe
                }
                i += len
            }
            len = len shl 1
        }
    }
}
