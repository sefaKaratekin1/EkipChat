import 'dart:convert';
import 'dart:js_interop';
import 'dart:typed_data';

@JS('ekipGetNotifPerm')
external String _jsGetNotifPerm();

@JS('ekipRequestNotifPerm')
external JSPromise<JSString> _jsRequestNotifPerm();

@JS('ekipGetWebPushSupport')
external String _jsGetWebPushSupport();

@JS('ekipSubscribeWebPush')
external JSPromise<JSString?> _jsSubscribeWebPush(String vapidPublicKey);

@JS('ekipUnsubscribeWebPush')
external JSPromise<JSString?> _jsUnsubscribeWebPush();

@JS('ekipShowNotification')
external void _jsShowNotification(String title, String body, String tag);

@JS('ekipIsPageHidden')
external bool _jsIsPageHidden();

@JS('ekipIsStandalonePwa')
external bool _jsIsStandalonePwa();

@JS('ekipIsIosSafari')
external bool _jsIsIosSafari();

@JS('ekipDownloadBase64')
external bool _jsDownloadBase64(String b64, String fileName, String mimeType);

@JS('ekipFetchBlobBase64')
external JSPromise<JSString?> _jsFetchBlobBase64(String blobUrl);

String getWebNotificationPermission() {
  try {
    return _jsGetNotifPerm();
  } catch (_) {
    return 'unsupported';
  }
}

Future<String> requestWebNotificationPermission() async {
  try {
    final res = await _jsRequestNotifPerm().toDart;
    return res.toDart;
  } catch (_) {
    return 'unsupported';
  }
}

String getWebPushSupport() {
  try {
    return _jsGetWebPushSupport();
  } catch (_) {
    return 'unsupported';
  }
}

Future<String?> subscribeWebPush(String vapidPublicKey) async {
  try {
    final jsStr = await _jsSubscribeWebPush(vapidPublicKey).toDart;
    final val = jsStr?.toDart;
    return (val == null || val.isEmpty) ? null : val;
  } catch (_) {
    return null;
  }
}

Future<String?> unsubscribeWebPush() async {
  try {
    final jsStr = await _jsUnsubscribeWebPush().toDart;
    final val = jsStr?.toDart;
    return (val == null || val.isEmpty) ? null : val;
  } catch (_) {
    return null;
  }
}

Future<void> showWebNotification({
  required String title,
  required String body,
  String tag = 'ekipchat',
}) async {
  try {
    _jsShowNotification(title, body, tag);
  } catch (_) {}
}

bool isWebPageHidden() {
  try {
    return _jsIsPageHidden();
  } catch (_) {
    return false;
  }
}

bool isWebStandalonePwa() {
  try {
    return _jsIsStandalonePwa();
  } catch (_) {
    return false;
  }
}

bool isWebIosSafari() {
  try {
    return _jsIsIosSafari();
  } catch (_) {
    return false;
  }
}

Future<bool> downloadWebBytes({
  required Uint8List bytes,
  required String fileName,
  String mimeType = 'application/octet-stream',
}) async {
  try {
    return _jsDownloadBase64(base64Encode(bytes), fileName, mimeType);
  } catch (_) {
    return false;
  }
}

Future<Uint8List?> fetchWebBlobBytes(String blobUrl) async {
  try {
    final jsStr = await _jsFetchBlobBase64(blobUrl).toDart;
    final b64 = jsStr?.toDart;
    if (b64 == null || b64.isEmpty) return null;
    return base64Decode(b64);
  } catch (_) {
    return null;
  }
}
