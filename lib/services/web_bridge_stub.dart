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

bool isWebStandalonePwa() => false;

bool isWebIosSafari() => false;

Future<bool> downloadWebBytes({
  required Uint8List bytes,
  required String fileName,
  String mimeType = 'application/octet-stream',
}) async =>
    false;

Future<Uint8List?> fetchWebBlobBytes(String blobUrl) async => null;
