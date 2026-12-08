package com.ekipchat.ekip_chat

import android.os.Build
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.ekipchat/device_id"
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "getNativeDeviceId" -> {
                    val androidId = Settings.Secure.getString(
                        contentResolver,
                        Settings.Secure.ANDROID_ID
                    )
                    result.success(androidId)
                }
                "getSupportedAbi" -> {
                    val supported = Build.SUPPORTED_ABIS ?: emptyArray()
                    val preferred = supported.firstOrNull {
                        it == "arm64-v8a" || it == "armeabi-v7a" || it == "x86_64"
                    } ?: supported.firstOrNull() ?: ""
                    result.success(preferred)
                }
                else -> result.notImplemented()
            }
        }
    }
}
