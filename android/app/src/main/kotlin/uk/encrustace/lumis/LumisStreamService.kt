package uk.encrustace.lumis

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.wifi.WifiManager
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import android.util.Log
import androidx.core.app.NotificationCompat
import androidx.core.app.ServiceCompat

/**
 * Modern Android foreground service that keeps the CPU, Wi-Fi radio, and
 * UDP/DDP stream alive while the screen is locked.
 *
 * Displays a clean silent notification with a live duration timer and a
 * direct **Stop** action button.
 */
class LumisStreamService : Service() {
    companion object {
        private const val TAG = "LumisStreamService"
        const val ACTION_START = "uk.encrustace.lumis.action.START_STREAM"
        const val ACTION_STOP = "uk.encrustace.lumis.action.STOP_STREAM"
        const val EXTRA_WITH_MIC = "with_mic"
        const val BROADCAST_STOPPED = "uk.encrustace.lumis.action.STREAM_STOPPED"

        private const val CHANNEL_ID = "lumis_streaming_v2"
        private const val NOTIFICATION_ID = 4201
    }

    private var wakeLock: PowerManager.WakeLock? = null
    private var wifiLock: WifiManager.WifiLock? = null
    private var startedAtMs: Long = 0L

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        ensureChannel()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_STOP -> {
                val fromUser = intent.getBooleanExtra("from_notification", false)
                releaseLocks()
                startedAtMs = 0L
                stopForeground(STOP_FOREGROUND_REMOVE)
                stopSelf()
                if (fromUser) {
                    sendBroadcast(
                        Intent(BROADCAST_STOPPED).setPackage(packageName),
                    )
                }
                return START_NOT_STICKY
            }
            else -> {
                val withMic = intent?.getBooleanExtra(EXTRA_WITH_MIC, false) ?: false
                if (startedAtMs == 0L) startedAtMs = System.currentTimeMillis()
                ensureChannel()
                val notification = buildNotification(withMic)
                val fgsType = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                    var t = ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE
                    if (withMic) {
                        t = t or ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE
                    }
                    t
                } else {
                    0
                }
                try {
                    ServiceCompat.startForeground(this, NOTIFICATION_ID, notification, fgsType)
                    Log.d(TAG, "Foreground service started (withMic=$withMic, fgsType=$fgsType)")
                } catch (e: Exception) {
                    Log.e(TAG, "startForeground failed: ${e.message}", e)
                    stopSelf()
                    return START_NOT_STICKY
                }
                acquireLocks()
                return START_STICKY
            }
        }
    }

    private fun acquireLocks() {
        if (wakeLock?.isHeld != true) {
            val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
            wakeLock = pm.newWakeLock(
                PowerManager.PARTIAL_WAKE_LOCK,
                "uk.encrustace.lumis:StreamWakeLock",
            ).apply {
                setReferenceCounted(false)
                acquire(4 * 60 * 60 * 1000L)
            }
        }
        if (wifiLock?.isHeld != true) {
            val wm = applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
            val mode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                WifiManager.WIFI_MODE_FULL_LOW_LATENCY
            } else {
                @Suppress("DEPRECATION")
                WifiManager.WIFI_MODE_FULL_HIGH_PERF
            }
            wifiLock = wm.createWifiLock(mode, "uk.encrustace.lumis:StreamWifiLock").apply {
                setReferenceCounted(false)
                acquire()
            }
        }
    }

    private fun releaseLocks() {
        try {
            if (wakeLock?.isHeld == true) wakeLock?.release()
        } catch (_: Exception) {
        }
        wakeLock = null

        try {
            if (wifiLock?.isHeld == true) wifiLock?.release()
        } catch (_: Exception) {
        }
        wifiLock = null
    }

    private fun ensureChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val nm = getSystemService(NotificationManager::class.java)
            val channel = NotificationChannel(
                CHANNEL_ID,
                "Lumis LED Stream",
                NotificationManager.IMPORTANCE_DEFAULT,
            ).apply {
                description = "Controls and status for active LED streaming"
                setShowBadge(false)
                enableVibration(false)
                setSound(null, null)
                lockscreenVisibility = Notification.VISIBILITY_PUBLIC
            }
            nm?.createNotificationChannel(channel)
        }
    }

    private fun buildNotification(withMic: Boolean): Notification {
        val openIntent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val openPending = PendingIntent.getActivity(
            this,
            0,
            openIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

        val stopIntent = Intent(this, LumisStreamService::class.java).apply {
            action = ACTION_STOP
            putExtra("from_notification", true)
        }
        val stopPending = PendingIntent.getService(
            this,
            1,
            stopIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

        val title = if (withMic) "Music-reactive sync active" else "LED stream active"
        val body = if (withMic) {
            "Listening to mic and streaming to your lights"
        } else {
            "Streaming effects to your local lights"
        }
        val subText = if (withMic) "Mic · DDP" else "DDP"

        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_launcher_monochrome)
            .setColor(0xFF38BDF8.toInt())
            .setContentTitle(title)
            .setContentText(body)
            .setSubText(subText)
            .setCategory(NotificationCompat.CATEGORY_SERVICE)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setOngoing(true)
            .setSilent(true)
            .setOnlyAlertOnce(true)
            .setShowWhen(true)
            .setWhen(startedAtMs)
            .setUsesChronometer(true)
            .setContentIntent(openPending)
            .setPriority(NotificationCompat.PRIORITY_DEFAULT)
            .setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE)
            .addAction(
                NotificationCompat.Action.Builder(
                    0,
                    "Stop",
                    stopPending,
                ).build(),
            )
            .build()
    }

    override fun onDestroy() {
        releaseLocks()
        super.onDestroy()
    }
}
