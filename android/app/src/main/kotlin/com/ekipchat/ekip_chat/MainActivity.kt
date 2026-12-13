package com.ekipchat.ekip_chat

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
