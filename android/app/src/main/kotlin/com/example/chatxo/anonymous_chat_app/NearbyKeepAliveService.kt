package com.example.chatxo.anonymous_chat_app

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.IBinder
import androidx.core.app.NotificationCompat

class NearbyKeepAliveService : Service() {
    override fun onCreate() {
        super.onCreate()
        createChannel()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_STOP -> {
                setEnabled(this, false)
                isRunning = false
                @Suppress("DEPRECATION")
                stopForeground(true)
                stopSelf()
                return START_NOT_STICKY
            }

            ACTION_START, null -> {
                val displayName = intent?.getStringExtra(EXTRA_DISPLAY_NAME) ?: "Nearby Chat"
                setEnabled(this, true)
                startForeground(NOTIFICATION_ID, buildNotification(displayName))
                isRunning = true
                return START_STICKY
            }

            else -> {
                startForeground(NOTIFICATION_ID, buildNotification("Nearby Chat"))
                isRunning = true
                return START_STICKY
            }
        }
    }

    override fun onDestroy() {
        isRunning = false
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = null

    private fun createChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                CHANNEL_ID,
                "Nearby Chat Service",
                NotificationManager.IMPORTANCE_LOW
            ).apply {
                description = "Keeps nearby chat discovery alive"
            }
            val manager = getSystemService(NotificationManager::class.java)
            manager.createNotificationChannel(channel)
        }
    }

    private fun buildNotification(displayName: String): Notification {
        val openAppIntent = Intent(this, MainActivity::class.java)
        val pendingIntent = PendingIntent.getActivity(
            this,
            0,
            openAppIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setContentTitle("Nearby Chat is active")
            .setContentText("$displayName is discoverable for offline chat")
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentIntent(pendingIntent)
            .setOngoing(true)
            .build()
    }

    companion object {
        const val ACTION_START = "com.example.chatxo.anonymous_chat_app.action.START_SERVICE"
        const val ACTION_STOP = "com.example.chatxo.anonymous_chat_app.action.STOP_SERVICE"
        const val EXTRA_DISPLAY_NAME = "display_name"

        private const val CHANNEL_ID = "nearby_chat_foreground"
        private const val PREFS_NAME = "nearby_chat_service"
        private const val KEY_ENABLED = "enabled"
        private const val NOTIFICATION_ID = 1107

        @Volatile
        var isRunning: Boolean = false

        fun isEnabled(context: Context): Boolean {
            return context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                .getBoolean(KEY_ENABLED, false)
        }

        fun setEnabled(context: Context, enabled: Boolean) {
            context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                .edit()
                .putBoolean(KEY_ENABLED, enabled)
                .apply()
        }
    }
}
