# Keep TensorFlow Lite / LiteRT classes and native JNI bindings used by nsfw_detect
-keep class org.tensorflow.lite.** { *; }
-dontwarn org.tensorflow.lite.**
-keep class com.google.ai.edge.litert.** { *; }
-dontwarn com.google.ai.edge.litert.**

# Keep EkipChat native entrypoints and FCM service
-keep class com.ekipchat.ekip_chat.** { *; }

# Keep JNI native methods and reflection attributes
-keepclasseswithmembernames class * {
    native <methods>;
}
-keepattributes *Annotation*,Signature,InnerClasses,EnclosingMethod
