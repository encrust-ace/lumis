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
 * Lightweight Android foreground service that keeps the CPU, Wi-Fi radio,
 * and UDP/DDP stream alive while the screen is locked.
 *
 * Releases both WakeLock and WifiLock immediately when stopped.
 */
class LumisStreamService : Service() {
    companion object {
        private const val TAG = "LumisStreamService"
        const val ACTION_START = "uk.encrustace.lumis.action.START_STREAM"
        const val ACTION_STOP = "uk.encrustace.lumis.action.STOP_STREAM"
        const val EXTRA_WITH_MIC = "with_mic"

        private const val CHANNEL_ID = "lumis_streaming_v2"
        private const val NOTIFICATION_ID = 4201
    }

    private var wakeLock: PowerManager.WakeLock? = null
    private var wifiLock: WifiManager.WifiLock? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        ensureChannel()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_STOP -> {
                releaseLocks()
                stopForeground(STOP_FOREGROUND_REMOVE)
                stopSelf()
                return START_NOT_STICKY
            }
            else -> {
                val withMic = intent?.getBooleanExtra(EXTRA_WITH_MIC, false) ?: false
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
                acquire(4 * 60 * 60 * 1000L) // safety cap: 4 hours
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
                description = "Keeps real-time LED streaming active while screen is locked"
                setShowBadge(false)
                enableVibration(false)
                setSound(null, null)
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

        val text = if (withMic) {
            "Audio-reactive streaming active (mic + DDP)"
        } else {
            "Streaming LED effect in background"
        }

        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setContentTitle("Lumis")
            .setContentText(text)
            .setSmallIcon(R.drawable.ic_launcher_monochrome)
            .setOngoing(true)
            .setSilent(true)
            .setOnlyAlertOnce(true)
            .setContentIntent(openPending)
            .setPriority(NotificationCompat.PRIORITY_DEFAULT)
            .setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE)
            .build()
    }

    override fun onDestroy() {
        releaseLocks()
        super.onDestroy()
    }
}
