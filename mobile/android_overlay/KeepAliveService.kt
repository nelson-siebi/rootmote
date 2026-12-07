package com.rootmote.rootmote_mobile

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder

class KeepAliveService : Service() {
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

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val pcName = intent?.getStringExtra("pcName") ?: "PC"
        val channelId = "rootmote_keep_alive"
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val mgr = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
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

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(9881, notif, ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
        } else {
            startForeground(9881, notif)
        }
        return START_STICKY
    }
}
