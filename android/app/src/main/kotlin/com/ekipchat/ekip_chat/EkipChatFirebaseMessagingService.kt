package com.ekipchat.ekip_chat

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.media.AudioAttributes
import android.media.RingtoneManager
import android.os.Build
import com.google.firebase.messaging.FirebaseMessagingService
import com.google.firebase.messaging.RemoteMessage
import java.util.concurrent.CopyOnWriteArraySet

class EkipChatFirebaseMessagingService : FirebaseMessagingService() {

    companion object {
        @Volatile
        var isAppInForeground: Boolean = false

        @Volatile
        var tokenListener: ((String) -> Unit)? = null

        const val CHANNEL_MESSAGES = "ekipchat_messages"
        const val CHANNEL_CALLS = "ekipchat_calls_ring_v2"
        val activeCallNotificationIds = CopyOnWriteArraySet<Int>()

        fun cancelActiveCallNotifications(context: Context) {
            try {
                val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
                    ?: return
                for (id in activeCallNotificationIds) {
                    manager.cancel(id)
                }
                activeCallNotificationIds.clear()
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                    for (sbn in manager.activeNotifications) {
                        val tag = sbn.tag
                        if (tag != null && tag.startsWith("call:")) {
                            manager.cancel(tag, sbn.id)
                        }
                    }
                }
            } catch (_: Throwable) {
            }
        }

        fun ensureChannels(context: Context) {
            try {
                val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
                    ?: return
                ensureChannels(manager)
            } catch (_: Throwable) {
            }
        }

        fun ensureChannels(manager: NotificationManager) {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return

            if (manager.getNotificationChannel(CHANNEL_MESSAGES) == null) {
                val msgChannel = NotificationChannel(
                    CHANNEL_MESSAGES,
                    "Şifreli Mesajlar",
                    NotificationManager.IMPORTANCE_HIGH
                ).apply {
                    description = "Gelen uçtan uca şifreli mesaj bildirimleri"
                    lockscreenVisibility = Notification.VISIBILITY_PUBLIC
                }
                manager.createNotificationChannel(msgChannel)
            }

            if (manager.getNotificationChannel(CHANNEL_CALLS) == null) {
                val ringtoneUri = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_RINGTONE)
                val audioAttrs = AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_NOTIFICATION_RINGTONE)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                    .build()
                val callChannel = NotificationChannel(
                    CHANNEL_CALLS,
                    "Gelen Aramalar",
                    NotificationManager.IMPORTANCE_HIGH
                ).apply {
                    description = "Sesli ve görüntülü arama bildirimleri"
                    setSound(ringtoneUri, audioAttrs)
                    enableVibration(true)
                    vibrationPattern = longArrayOf(0, 600, 400, 600, 400)
                    lockscreenVisibility = Notification.VISIBILITY_PUBLIC
                }
                manager.createNotificationChannel(callChannel)
            }
        }
    }

    override fun onNewToken(token: String) {
        super.onNewToken(token)
        tokenListener?.invoke(token)
    }

    override fun onMessageReceived(remoteMessage: RemoteMessage) {
        super.onMessageReceived(remoteMessage)

        val data = remoteMessage.data
        val type = data["type"] ?: "message"
        val callId = data["call_id"] ?: ""

        if (type == "call_cancel") {
            val manager = getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
                ?: return
            if (callId.isNotEmpty()) {
                val callTag = "call:$callId"
                val nid = callTag.hashCode() and 0x7FFFFFFF
                manager.cancel(nid)
                manager.cancel(callTag, 0)
                activeCallNotificationIds.remove(nid)
            } else {
                cancelActiveCallNotifications(this)
            }
            return
        }

        val prefs = getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
        val enabled = prefs.getBoolean("flutter.ekipchat_notifications_enabled", true)
        if (!enabled || isAppInForeground) return

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            val granted = checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) ==
                PackageManager.PERMISSION_GRANTED
            if (!granted) return
        }

        val title = data["title"]?.takeIf { it.isNotBlank() }
            ?: remoteMessage.notification?.title?.takeIf { it.isNotBlank() }
            ?: "EkipChat"
        val body = data["body"]?.takeIf { it.isNotBlank() }
            ?: remoteMessage.notification?.body?.takeIf { it.isNotBlank() }
            ?: "Yeni mesaj"
        val conversationId = data["conversation_id"] ?: ""

        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
            ?: return
        ensureChannels(manager)

        val isCall = type == "call"
        val channelId = if (isCall) CHANNEL_CALLS else CHANNEL_MESSAGES

        val launchIntent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
            if (conversationId.isNotEmpty()) {
                putExtra("conversation_id", conversationId)
            }
            if (callId.isNotEmpty()) {
                putExtra("call_id", callId)
            }
        }

        val notifIdKey = if (isCall && callId.isNotEmpty()) {
            "call:$callId"
        } else {
            conversationId.ifEmpty { "ekipchat" }
        }
        val notificationId = notifIdKey.hashCode() and 0x7FFFFFFF

        val pendingIntent = PendingIntent.getActivity(
            this,
            notificationId,
            launchIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, channelId)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }

        builder
            .setSmallIcon(applicationInfo.icon)
            .setContentTitle(title)
            .setContentText(body)
            .setStyle(Notification.BigTextStyle().bigText(body))
            .setAutoCancel(true)
            .setCategory(if (isCall) Notification.CATEGORY_CALL else Notification.CATEGORY_MESSAGE)
            .setContentIntent(pendingIntent)

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.LOLLIPOP) {
            builder.setVisibility(Notification.VISIBILITY_PUBLIC)
        }

        if (isCall) {
            builder.setFullScreenIntent(pendingIntent, true)
            builder.setOngoing(true)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                builder.setTimeoutAfter(60_000L)
            }
        }

        val notification = builder.build()
        if (isCall) {
            notification.flags = notification.flags or Notification.FLAG_INSISTENT
            activeCallNotificationIds.add(notificationId)
        }

        manager.notify(notificationId, notification)
    }
}
