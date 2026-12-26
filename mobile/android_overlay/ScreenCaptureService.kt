package com.rootmote.rootmote_mobile

import android.app.Activity
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.graphics.Bitmap
import android.graphics.PixelFormat
import android.hardware.display.DisplayManager
import android.hardware.display.VirtualDisplay
import android.media.ImageReader
import android.media.projection.MediaProjection
import android.media.projection.MediaProjectionManager
import android.os.Build
import android.os.Handler
import android.os.HandlerThread
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import java.io.ByteArrayOutputStream

/**
 * Foreground Service that owns MediaProjection, VirtualDisplay and ImageReader
 * so screen sharing continues smoothly even when the user leaves the app or switches tasks.
 */
class ScreenCaptureService : Service() {
    companion object {
        const val ACTION_START = "com.rootmote.ACTION_SCREEN_START"
        const val ACTION_STOP = "com.rootmote.ACTION_SCREEN_STOP"
        const val EXTRA_RESULT_CODE = "resultCode"
        const val EXTRA_DATA = "data"
        private const val CHANNEL_ID = "rootmote_screen_share"
        private const val NOTIF_ID = 9879

        @Volatile
        var isRunning: Boolean = false
        @Volatile
        var captureQuality: Int = 72
        @Volatile
        var captureMaxWidth: Int = 960
        @Volatile
        var minFrameIntervalMs: Long = 50L
        var onFrameListener: ((ByteArray) -> Unit)? = null
        var onStoppedListener: (() -> Unit)? = null

        fun configure(quality: Int, maxWidth: Int, minFrameMs: Long) {
            captureQuality = quality.coerceIn(30, 95)
            captureMaxWidth = maxWidth.coerceIn(360, 1440)
            minFrameIntervalMs = minFrameMs.coerceIn(25L, 250L)
        }

        fun start(context: Context, resultCode: Int, data: Intent) {
            val intent = Intent(context, ScreenCaptureService::class.java).apply {
                action = ACTION_START
                putExtra(EXTRA_RESULT_CODE, resultCode)
                putExtra(EXTRA_DATA, data)
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                context.startForegroundService(intent)
            } else {
                context.startService(intent)
            }
        }

        fun stop(context: Context) {
            if (!isRunning) return
            try {
                context.stopService(Intent(context, ScreenCaptureService::class.java))
            } catch (_: Exception) {}
        }
    }

    private var mediaProjection: MediaProjection? = null
    private var virtualDisplay: VirtualDisplay? = null
    private var imageReader: ImageReader? = null
    private var screenThread: HandlerThread? = null
    private var wakeLock: PowerManager.WakeLock? = null
    private var lastFrameMs: Long = 0L
    private val mainHandler = Handler(Looper.getMainLooper())

    override fun onBind(intent: Intent?): IBinder? = null

    private fun buildNotification(): Notification {
        val mgr = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val ch = NotificationChannel(
                CHANNEL_ID,
                "RootMote Partage d'écran",
                NotificationManager.IMPORTANCE_LOW
            )
            mgr.createNotificationChannel(ch)
        }

        val launchIntent = packageManager.getLaunchIntentForPackage(packageName)
        val contentPi = PendingIntent.getActivity(
            this,
            0,
            launchIntent,
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        )

        val stopIntent = Intent(this, ScreenCaptureService::class.java).apply {
            action = ACTION_STOP
        }
        val stopPi = PendingIntent.getService(
            this,
            1,
            stopIntent,
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        )

        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }

        return builder
            .setContentTitle("RootMote · Partage d'écran actif")
            .setContentText("Diffusion en arrière-plan vers le PC")
            .setSmallIcon(android.R.drawable.ic_menu_view)
            .setContentIntent(contentPi)
            .setOngoing(true)
            .addAction(
                Notification.Action.Builder(
                    android.R.drawable.ic_menu_close_clear_cancel,
                    "Arrêter",
                    stopPi
                ).build()
            )
            .build()
    }

    private fun acquireWakeLock() {
        try {
            if (wakeLock == null) {
                val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
                wakeLock = pm.newWakeLock(
                    PowerManager.PARTIAL_WAKE_LOCK,
                    "RootMote::ScreenCapture"
                )
                wakeLock?.acquire(6 * 60 * 60 * 1000L)
            }
        } catch (_: Exception) {}
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_STOP) {
            releaseCapture()
            onStoppedListener?.let { cb -> mainHandler.post { cb() } }
            stopSelf()
            return START_NOT_STICKY
        }

        val notif = buildNotification()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(NOTIF_ID, notif, ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION)
        } else {
            startForeground(NOTIF_ID, notif)
        }

        val resultCode = intent?.getIntExtra(EXTRA_RESULT_CODE, Activity.RESULT_CANCELED)
            ?: Activity.RESULT_CANCELED
        @Suppress("DEPRECATION")
        val data: Intent? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            intent?.getParcelableExtra(EXTRA_DATA, Intent::class.java)
        } else {
            intent?.getParcelableExtra(EXTRA_DATA)
        }

        if (resultCode == Activity.RESULT_OK && data != null) {
            acquireWakeLock()
            beginMediaProjection(resultCode, data)
        } else if (!isRunning) {
            stopSelf()
        }
        return START_NOT_STICKY
    }

    private fun beginMediaProjection(resultCode: Int, data: Intent) {
        releaseCapture()
        try {
            val metrics = resources.displayMetrics
            val maxW = captureMaxWidth.coerceIn(360, 1440)
            val ratio = (metrics.heightPixels.toFloat() / metrics.widthPixels.coerceAtLeast(1).toFloat())
            val w = (metrics.widthPixels.coerceAtMost(maxW)).coerceIn(360, maxW)
            val h = (w * ratio).toInt().coerceIn(480, 2400)
            val dpi = metrics.densityDpi

            val ht = HandlerThread("RootMoteScreenSvc").apply { start() }
            screenThread = ht
            val handler = Handler(ht.looper)

            val mpm = getSystemService(Context.MEDIA_PROJECTION_SERVICE) as MediaProjectionManager
            val proj = mpm.getMediaProjection(resultCode, data) ?: run {
                stopSelf()
                return
            }
            mediaProjection = proj
            isRunning = true

            proj.registerCallback(object : MediaProjection.Callback() {
                override fun onStop() {
                    releaseCapture()
                    onStoppedListener?.let { cb -> mainHandler.post { cb() } }
                    stopSelf()
                }
            }, handler)

            val reader = ImageReader.newInstance(w, h, PixelFormat.RGBA_8888, 2)
            imageReader = reader
            reader.setOnImageAvailableListener({ r ->
                val img = r.acquireLatestImage() ?: return@setOnImageAvailableListener
                try {
                    val now = System.currentTimeMillis()
                    if (now - lastFrameMs < minFrameIntervalMs) return@setOnImageAvailableListener
                    lastFrameMs = now

                    val plane = img.planes[0]
                    val rowStride = plane.rowStride
                    val pixelStride = plane.pixelStride
                    val rowPadding = rowStride - pixelStride * w
                    val bmp = Bitmap.createBitmap(
                        w + rowPadding / pixelStride,
                        h,
                        Bitmap.Config.ARGB_8888
                    )
                    bmp.copyPixelsFromBuffer(plane.buffer)
                    val cropped = Bitmap.createBitmap(bmp, 0, 0, w, h)
                    bmp.recycle()

                    val out = ByteArrayOutputStream()
                    cropped.compress(Bitmap.CompressFormat.JPEG, captureQuality.coerceIn(30, 95), out)
                    cropped.recycle()
                    val bytes = out.toByteArray()
                    onFrameListener?.let { cb ->
                        mainHandler.post { cb(bytes) }
                    }
                } catch (_: Exception) {
                } finally {
                    img.close()
                }
            }, handler)

            virtualDisplay = proj.createVirtualDisplay(
                "RootMoteMirror",
                w,
                h,
                dpi,
                DisplayManager.VIRTUAL_DISPLAY_FLAG_AUTO_MIRROR,
                reader.surface,
                null,
                handler
            )
        } catch (_: Exception) {
            releaseCapture()
            onStoppedListener?.let { cb -> mainHandler.post { cb() } }
            stopSelf()
        }
    }

    private fun releaseCapture() {
        isRunning = false
        try { virtualDisplay?.release() } catch (_: Exception) {}
        try { imageReader?.close() } catch (_: Exception) {}
        try { mediaProjection?.stop() } catch (_: Exception) {}
        try { screenThread?.quitSafely() } catch (_: Exception) {}
        virtualDisplay = null
        imageReader = null
        mediaProjection = null
        screenThread = null
    }

    override fun onDestroy() {
        releaseCapture()
        try {
            if (wakeLock?.isHeld == true) wakeLock?.release()
        } catch (_: Exception) {}
        wakeLock = null
        super.onDestroy()
    }
}
