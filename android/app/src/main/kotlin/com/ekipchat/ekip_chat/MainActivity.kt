package com.ekipchat.ekip_chat

import android.Manifest
import android.app.NotificationManager
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import android.provider.Settings
import com.google.firebase.FirebaseApp
import com.google.firebase.messaging.FirebaseMessaging
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var pushChannel: MethodChannel? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.ekipchat/device_id"
        ).setMethodCallHandler { call, result ->
            if (call.method == "getNativeDeviceId") {
                val androidId = Settings.Secure.getString(
                    contentResolver,
                    Settings.Secure.ANDROID_ID
                )
                result.success(androidId)
            } else {
                result.notImplemented()
            }
        }

        EkipChatFirebaseMessagingService.ensureChannels(this)
        if (FirebaseApp.getApps(this).isEmpty()) {
            try {
                FirebaseApp.initializeApp(this)
            } catch (_: Exception) {
            }
        }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.ekipchat/screen_capture"
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "startScreenCaptureService" -> {
                    EkipChatScreenCaptureService.start(this)
                    result.success(true)
                }
                "stopScreenCaptureService" -> {
                    EkipChatScreenCaptureService.stop(this)
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }

        val channel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.ekipchat/push"
        )
        pushChannel = channel
        EkipChatFirebaseMessagingService.tokenListener = { token ->
            runOnUiThread {
                pushChannel?.invokeMethod("onTokenRefresh", token)
            }
        }

        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "isPushConfigured" -> {
                    result.success(FirebaseApp.getApps(this).isNotEmpty())
                }
                "getPushDiagnostics" -> {
                    val manager = getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
                    val systemEnabled = manager?.areNotificationsEnabled() ?: true
                    val runtimeGranted = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                        checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) ==
                            PackageManager.PERMISSION_GRANTED
                    } else {
                        true
                    }
                    result.success(
                        mapOf(
                            "firebaseConfigured" to FirebaseApp.getApps(this).isNotEmpty(),
                            "notificationsAllowed" to (systemEnabled && runtimeGranted)
                        )
                    )
                }
                "getFcmToken" -> {
                    if (FirebaseApp.getApps(this).isEmpty()) {
                        result.success(null)
                    } else {
                        FirebaseMessaging.getInstance().token
                            .addOnSuccessListener { token -> result.success(token) }
                            .addOnFailureListener { result.success(null) }
                    }
                }
                "deleteFcmToken" -> {
                    if (FirebaseApp.getApps(this).isEmpty()) {
                        result.success(true)
                    } else {
                        FirebaseMessaging.getInstance().deleteToken()
                            .addOnCompleteListener { result.success(true) }
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    override fun onResume() {
        super.onResume()
        EkipChatFirebaseMessagingService.isAppInForeground = true
        EkipChatFirebaseMessagingService.cancelActiveCallNotifications(this)
    }

    override fun onPause() {
        EkipChatFirebaseMessagingService.isAppInForeground = false
        super.onPause()
    }

    override fun onDestroy() {
        EkipChatFirebaseMessagingService.tokenListener = null
        pushChannel = null
        super.onDestroy()
    }
}
