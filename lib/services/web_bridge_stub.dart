import 'dart:typed_data';

String getWebNotificationPermission() => 'unsupported';

Future<String> requestWebNotificationPermission() async => 'unsupported';

String getWebPushSupport() => 'unsupported';

Future<String?> subscribeWebPush(String vapidPublicKey) async => null;

Future<String?> unsubscribeWebPush() async => null;

Future<void> showWebNotification({
  required String title,
  required String body,
  String tag = 'ekipchat',
}) async {}

bool isWebPageHidden() => false;

void resumeWebMediaPlayback() {}

bool isWebStandalonePwa() => false;

bool isWebIosSafari() => false;

Future<bool> downloadWebBytes({
  required Uint8List bytes,
  required String fileName,
  String mimeType = 'application/octet-stream',
}) async =>
    false;

Future<Uint8List?> fetchWebBlobBytes(String blobUrl) async => null;

Future<bool> playWebAudio({
  required String slot,
  required String url,
  int startMs = 0,
  int endMs = 30000,
  bool loop = false,
}) async =>
    false;

Future<bool> resumeWebAudio({
  required String slot,
  int startMs = -1,
}) async =>
    false;

void pauseWebAudio(String slot) {}

void stopWebAudio(String slot) {}

void seekWebAudio(String slot, int ms) {}

void setWebAudioLoopRange(String slot, int startMs, int endMs) {}

int getWebAudioPositionMs(String slot) => 0;

bool isWebAudioPlaying(String slot) => false;

String? createWebBlobUrl(Uint8List bytes, String mimeType) => null;

void revokeWebBlobUrl(String url) {}

Future<Map<String, dynamic>?> probeWebVideoBytes(
  Uint8List bytes, {
  String mimeType = 'video/mp4',
}) async =>
    null;

Map<String, String>? consumeWebDemoLogin() => null;
