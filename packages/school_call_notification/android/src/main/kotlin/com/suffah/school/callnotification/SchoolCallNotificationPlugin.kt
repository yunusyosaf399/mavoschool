package com.suffah.school.callnotification

import android.app.Notification
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Person
import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.graphics.drawable.Icon
import android.net.Uri
import android.os.Build
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodChannel
import org.json.JSONObject

class SchoolCallNotificationPlugin : FlutterPlugin {
    private lateinit var context: Context
    private var channel: MethodChannel? = null
    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        channel = MethodChannel(binding.binaryMessenger, "suffah/native_call_notification")
        channel?.setMethodCallHandler { call, result ->
            if (call.method != "show") { result.notImplemented(); return@setMethodCallHandler }
            try {
                result.success(show(call.argument<String>("payload") ?: "",
                    call.argument<String>("channel") ?: "", call.argument<Int>("id") ?: 0,
                    call.argument<Int>("timeout") ?: 0))
            } catch (_: Exception) { result.success(false) }
        }
    }
    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel?.setMethodCallHandler(null)
        channel = null
    }
    private fun show(payload: String, channelId: String, id: Int, timeout: Int): Boolean {
        if (Build.VERSION.SDK_INT < 31 || timeout <= 0 || !Regex("^school_calls[A-Za-z0-9_]{0,80}$").matches(channelId)) return false
        val data = JSONObject(payload)
        val account = context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
            .getString("flutter.school_incoming_call_account", null)
        if (account.isNullOrEmpty() || data.optString("recipientUid") != account ||
            data.optString("type") != "office_call_v2" ||
            !Regex("^[A-Za-z0-9_-]{20}$").matches(data.optString("callId"))) return false
        val manager = context.getSystemService(NotificationManager::class.java)
        if (manager.getNotificationChannel(channelId) == null) return false
        fun intent(action: String): PendingIntent {
            val body = JSONObject(payload)
            if (action != "open") body.put("actionId", action)
            val target = Intent().setClassName(context.packageName, context.packageName + ".MainActivity").apply {
                this.action = "SELECT_NOTIFICATION"
                this.data = Uri.parse("suffah-call://" + data.optString("callId") + "/" + action)
                putExtra("payload", body.toString())
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP)
            }
            return PendingIntent.getActivity(context, id, target, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        }
        val open = intent("open")
        val person = Person.Builder().setName("Suffah High School")
            .setIcon(Icon.createWithResource(context, context.resources.getIdentifier("ic_launcher", "mipmap", context.packageName))).setImportant(true).build()
        val style = Notification.CallStyle.forIncomingCall(person, intent("decline_call"), intent("answer_call"))
            .setAnswerButtonColorHint(Color.rgb(46,125,50))
            .setDeclineButtonColorHint(Color.rgb(211,47,47))
        val notification = Notification.Builder(context, channelId)
            .setSmallIcon(context.resources.getIdentifier("ic_school_call", "drawable", context.packageName))
            .setContentTitle("Suffah High School").setContentText("Incoming voice call")
            .setCategory(Notification.CATEGORY_CALL).setVisibility(Notification.VISIBILITY_PRIVATE)
            .setOngoing(true).setAutoCancel(false).setTimeoutAfter(timeout.toLong())
            .setContentIntent(open).setFullScreenIntent(open, true).setStyle(style).build()
        notification.flags = notification.flags or Notification.FLAG_INSISTENT
        manager.notify(id, notification)
        return true
    }
}
