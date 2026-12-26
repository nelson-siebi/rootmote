package com.rootmote.rootmote_mobile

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

class KeepAliveService : Service() {
    private var wakeLock: PowerManager.WakeLock? = null
    private var wifiLock: WifiManager.WifiLock? = null

    override fun onBind(intent: Intent?): IBinder? = null

    private fun mediaAction(reqCode: Int, title: String, iconRes: Int, vk: Int): Notification.Action {
        val i = Intent("com.rootmote.MEDIA_ACTION").apply {
            setPackage(packageName)
            putExtra("vk", vk)
        }
        val pi = PendingIntent.getBroadcast(
            this,
            reqCode,
            i,
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        )
        return Notification.Action.Builder(iconRes, title, pi).build()
    }

    private fun acquireLocks() {
        try {
            if (wakeLock == null) {
                val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
                wakeLock = pm.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "RootMote::KeepAlive")
                wakeLock?.acquire(6 * 60 * 60 * 1000L)
            }
            if (wifiLock == null) {
                val wm = applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
                @Suppress("DEPRECATION")
                wifiLock = wm.createWifiLock(WifiManager.WIFI_MODE_FULL_HIGH_PERF, "RootMote::WifiLock")
                wifiLock?.acquire()
            }
        } catch (_: Exception) {}
    }

    override fun onDestroy() {
        try {
            if (wakeLock?.isHeld == true) wakeLock?.release()
            if (wifiLock?.isHeld == true) wifiLock?.release()
        } catch (_: Exception) {}
        wakeLock = null
        wifiLock = null
        super.onDestroy()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val action = intent?.action ?: ""
        val mgr = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager

        if (action == "com.rootmote.UPDATE_TRANSFER") {
            val chId = "rootmote_transfers"
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val ch = NotificationChannel(
                    chId,
                    "RootMote Transferts",
                    NotificationManager.IMPORTANCE_LOW
                )
                mgr.createNotificationChannel(ch)
            }
            val title = intent?.getStringExtra("title") ?: "Transfert RootMote"
            val sub = intent?.getStringExtra("subtitle") ?: ""
            val pct = intent?.getIntExtra("progress", 0) ?: 0
            val b = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                Notification.Builder(this, chId)
            } else {
                @Suppress("DEPRECATION")
                Notification.Builder(this)
            }
            val notif = b
                .setContentTitle(title)
                .setContentText(sub)
                .setSmallIcon(android.R.drawable.stat_sys_download)
                .setProgress(100, pct.coerceIn(0, 100), false)
                .setOngoing(pct < 100)
                .build()
            mgr.notify(9882, notif)
            return START_STICKY
        } else if (action == "com.rootmote.CLEAR_TRANSFER") {
            mgr.cancel(9882)
            return START_STICKY
        }

        acquireLocks()
        val pcName = intent?.getStringExtra("pcName") ?: "PC"
        val channelId = "rootmote_keep_alive"
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val ch = NotificationChannel(
                channelId,
                "RootMote Connexion Active",
                NotificationManager.IMPORTANCE_LOW
            )
            mgr.createNotificationChannel(ch)
        }

        val launchIntent = packageManager.getLaunchIntentForPackage(packageName)
        val pi = PendingIntent.getActivity(
            this,
            0,
            launchIntent,
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        )

        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, channelId)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }

        val notif = builder
            .setContentTitle("RootMote · Connecté à $pcName")
            .setContentText("Synchronisation active · Contrôles média prêts")
            .setSmallIcon(android.R.drawable.stat_sys_data_bluetooth)
            .setContentIntent(pi)
            .setOngoing(true)
            .addAction(mediaAction(101, "Précédent", android.R.drawable.ic_media_previous, 0xB1))
            .addAction(mediaAction(102, "Play/Pause", android.R.drawable.ic_media_play, 0xB3))
            .addAction(mediaAction(103, "Suivant", android.R.drawable.ic_media_next, 0xB0))
            .build()

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            var fgsType =
                ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC or
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE
            val hasCam = checkSelfPermission(android.Manifest.permission.CAMERA) ==
                android.content.pm.PackageManager.PERMISSION_GRANTED
            if (hasCam) {
                fgsType = fgsType or ServiceInfo.FOREGROUND_SERVICE_TYPE_CAMERA
            }
            try {
                startForeground(9881, notif, fgsType)
            } catch (_: SecurityException) {
                startForeground(9881, notif, ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
            }
        } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(9881, notif, ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
        } else {
            startForeground(9881, notif)
        }
        return START_STICKY
    }
}
