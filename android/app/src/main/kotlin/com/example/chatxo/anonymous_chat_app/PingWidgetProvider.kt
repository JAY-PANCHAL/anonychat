package com.example.chatxo.anonymous_chat_app

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.Context
import android.content.Intent
import android.widget.RemoteViews

class PingWidgetProvider : AppWidgetProvider() {
    override fun onUpdate(context: Context, appWidgetManager: AppWidgetManager, appWidgetIds: IntArray) {
        super.onUpdate(context, appWidgetManager, appWidgetIds)
        val prefs = context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
        val chatId = prefs.getString("flutter.widget_ping_chat_id", null)
        val title = prefs.getString("flutter.widget_ping_chat_title", "No target") ?: "No target"

        appWidgetIds.forEach { id ->
            val views = RemoteViews(context.packageName, R.layout.widget_ping)
            views.setTextViewText(R.id.widgetTitle, "ANONY Ping")
            views.setTextViewText(R.id.widgetSubtitle, if (chatId == null) "Select target in app" else title)

            val actionIntent = Intent(context, PingWidgetActionReceiver::class.java).apply {
                action = ACTION_WIDGET_PING
                putExtra(EXTRA_CHAT_ID, chatId)
            }
            val pending = PendingIntent.getBroadcast(
                context,
                id,
                actionIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
            views.setOnClickPendingIntent(R.id.widgetPingButton, pending)
            appWidgetManager.updateAppWidget(id, views)
        }
    }

    companion object {
        const val ACTION_WIDGET_PING = "com.example.chatxo.anonymous_chat_app.ACTION_WIDGET_PING"
        const val EXTRA_CHAT_ID = "extra_chat_id"
    }
}
