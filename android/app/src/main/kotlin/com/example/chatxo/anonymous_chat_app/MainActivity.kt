package com.example.chatxo.anonymous_chat_app

import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.content.Intent
import android.os.Build
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val bgChannelName = "offline_chat/background_service"
    private val widgetChannelName = "offline_chat/widget"

    companion object {
        @Volatile
        var pendingWidgetPingChatId: String? = null
    }

    override fun onCreate(savedInstanceState: android.os.Bundle?) {
        super.onCreate(savedInstanceState)
        captureWidgetPingIntent(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        captureWidgetPingIntent(intent)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, bgChannelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "startService" -> {
                        val displayName = call.argument<String>("displayName") ?: "Nearby Chat"
                        startKeepAliveService(displayName)
                        result.success(true)
                    }

                    "stopService" -> {
                        stopKeepAliveService()
                        result.success(true)
                    }

                    "isServiceRunning" -> {
                        result.success(NearbyKeepAliveService.isRunning)
                    }

                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, widgetChannelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "refreshWidget" -> {
                        refreshPingWidget()
                        result.success(true)
                    }

                    "consumePendingWidgetPing" -> {
                        val value = pendingWidgetPingChatId
                        pendingWidgetPingChatId = null
                        result.success(value)
                    }

                    else -> result.notImplemented()
                }
            }
    }

    private fun captureWidgetPingIntent(intent: Intent?) {
        if (intent?.action != PingWidgetProvider.ACTION_WIDGET_PING) return
        val chatId = intent.getStringExtra(PingWidgetProvider.EXTRA_CHAT_ID)
        if (!chatId.isNullOrBlank()) {
            pendingWidgetPingChatId = chatId
        }
    }

    private fun refreshPingWidget() {
        val manager = AppWidgetManager.getInstance(this)
        val componentName = ComponentName(this, PingWidgetProvider::class.java)
        val ids = manager.getAppWidgetIds(componentName)
        if (ids.isNotEmpty()) {
            val intent = Intent(this, PingWidgetProvider::class.java).apply {
                action = AppWidgetManager.ACTION_APPWIDGET_UPDATE
                putExtra(AppWidgetManager.EXTRA_APPWIDGET_IDS, ids)
            }
            sendBroadcast(intent)
        }
    }

    private fun startKeepAliveService(displayName: String) {
        val intent = Intent(this, NearbyKeepAliveService::class.java).apply {
            action = NearbyKeepAliveService.ACTION_START
            putExtra(NearbyKeepAliveService.EXTRA_DISPLAY_NAME, displayName)
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            ContextCompat.startForegroundService(this, intent)
        } else {
            startService(intent)
        }
    }

    private fun stopKeepAliveService() {
        val intent = Intent(this, NearbyKeepAliveService::class.java).apply {
            action = NearbyKeepAliveService.ACTION_STOP
        }
        startService(intent)
    }
}
