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

@JS('ekipWebAudioPlay')
external JSPromise<JSBoolean> _jsWebAudioPlay(
  String slot,
  String url,
  int startMs,
  int endMs,
  bool loop,
);

@JS('ekipWebAudioResume')
external JSPromise<JSBoolean> _jsWebAudioResume(String slot, int startMs);

@JS('ekipWebAudioPause')
external void _jsWebAudioPause(String slot);

@JS('ekipWebAudioStop')
external void _jsWebAudioStop(String slot);

@JS('ekipWebAudioSeek')
external void _jsWebAudioSeek(String slot, int ms);

@JS('ekipWebAudioSetLoopRange')
external void _jsWebAudioSetLoopRange(String slot, int startMs, int endMs);

@JS('ekipWebAudioPositionMs')
external int _jsWebAudioPositionMs(String slot);

@JS('ekipWebAudioIsPlaying')
external bool _jsWebAudioIsPlaying(String slot);

@JS('ekipCreateBlobUrl')
external String? _jsCreateBlobUrl(JSUint8Array bytes, String mimeType);

@JS('ekipRevokeBlobUrl')
external void _jsRevokeBlobUrl(String url);

@JS('ekipProbeVideoBytes')
external JSPromise<JSString> _jsProbeVideoBytes(
  JSUint8Array bytes,
  String mimeType,
);

@JS('ekipConsumeDemoLogin')
external String _jsConsumeDemoLogin();

@JS('ekipResumeWebMedia')
external void _jsResumeWebMedia();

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

void resumeWebMediaPlayback() {
  try {
    _jsResumeWebMedia();
  } catch (_) {}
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

Future<bool> playWebAudio({
  required String slot,
  required String url,
  int startMs = 0,
  int endMs = 30000,
  bool loop = false,
}) async {
  try {
    final res = await _jsWebAudioPlay(slot, url, startMs, endMs, loop).toDart;
    return res.toDart;
  } catch (_) {
    return false;
  }
}

Future<bool> resumeWebAudio({
  required String slot,
  int startMs = -1,
}) async {
  try {
    final res = await _jsWebAudioResume(slot, startMs).toDart;
    return res.toDart;
  } catch (_) {
    return false;
  }
}

void pauseWebAudio(String slot) {
  try {
    _jsWebAudioPause(slot);
  } catch (_) {}
}

void stopWebAudio(String slot) {
  try {
    _jsWebAudioStop(slot);
  } catch (_) {}
}

void seekWebAudio(String slot, int ms) {
  try {
    _jsWebAudioSeek(slot, ms);
  } catch (_) {}
}

void setWebAudioLoopRange(String slot, int startMs, int endMs) {
  try {
    _jsWebAudioSetLoopRange(slot, startMs, endMs);
  } catch (_) {}
}

int getWebAudioPositionMs(String slot) {
  try {
    return _jsWebAudioPositionMs(slot);
  } catch (_) {
    return 0;
  }
}

bool isWebAudioPlaying(String slot) {
  try {
    return _jsWebAudioIsPlaying(slot);
  } catch (_) {
    return false;
  }
}

String? createWebBlobUrl(Uint8List bytes, String mimeType) {
  try {
    return _jsCreateBlobUrl(bytes.toJS, mimeType);
  } catch (_) {
    return null;
  }
}

void revokeWebBlobUrl(String url) {
  try {
    _jsRevokeBlobUrl(url);
  } catch (_) {}
}

Future<Map<String, dynamic>?> probeWebVideoBytes(
  Uint8List bytes, {
  String mimeType = 'video/mp4',
}) async {
  try {
    final jsRes = await _jsProbeVideoBytes(bytes.toJS, mimeType).toDart;
    final decoded = jsonDecode(jsRes.toDart);
    if (decoded is Map) {
      return Map<String, dynamic>.from(decoded);
    }
    return null;
  } catch (_) {
    return null;
  }
}

Map<String, String>? consumeWebDemoLogin() {
  try {
    final raw = _jsConsumeDemoLogin();
    if (raw.isEmpty) return null;
    final decoded = jsonDecode(raw);
    if (decoded is! Map) return null;
    final u = (decoded['u'] ?? '').toString().trim();
    final p = (decoded['p'] ?? '').toString();
    final ts = decoded['ts'];
    if (u.isEmpty || p.isEmpty) return null;
    if (ts is num) {
      final ageMs = DateTime.now().millisecondsSinceEpoch - ts.toInt();
      if (ageMs < -60000 || ageMs > 5 * 60 * 1000) return null;
    }
    return <String, String>{'username': u, 'password': p};
  } catch (_) {
    return null;
  }
}
