package com.example.chatxo.anonymous_chat_app

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

class PingWidgetActionReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent?) {
        if (intent?.action != PingWidgetProvider.ACTION_WIDGET_PING) return
        val chatId = intent.getStringExtra(PingWidgetProvider.EXTRA_CHAT_ID)

        val launchIntent = Intent(context, MainActivity::class.java).apply {
            action = PingWidgetProvider.ACTION_WIDGET_PING
            putExtra(PingWidgetProvider.EXTRA_CHAT_ID, chatId)
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP)
        }
        context.startActivity(launchIntent)
    }
}
