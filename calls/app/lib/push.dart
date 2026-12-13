import 'dart:io';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_callkit_incoming/flutter_callkit_incoming.dart';
import 'package:pishift_live/pishift_live.dart';

/// How the phone's own incoming-call screen looks (Android; iOS uses CallKit's).
const callStyle = IncomingCallStyle(appName: 'PiShift Calls');

/// Firebase settings, from `--dart-define-from-file=firebase.json` (see firebase.example.json).
/// Firebase's own native config files work too: leave these empty and add them.
const _projectId = String.fromEnvironment('FIREBASE_PROJECT_ID');
const _senderId = String.fromEnvironment('FIREBASE_SENDER_ID');
const _androidAppId = String.fromEnvironment('FIREBASE_ANDROID_APP_ID');
const _androidApiKey = String.fromEnvironment('FIREBASE_ANDROID_API_KEY');
const _iosAppId = String.fromEnvironment('FIREBASE_IOS_APP_ID');
const _iosApiKey = String.fromEnvironment('FIREBASE_IOS_API_KEY');

FirebaseOptions? get _options {
  final ios = Platform.isIOS;
  final appId = ios ? _iosAppId : _androidAppId;
  final apiKey = ios ? _iosApiKey : _androidApiKey;
  if (_projectId.isEmpty || appId.isEmpty || apiKey.isEmpty) return null;
  return FirebaseOptions(apiKey: apiKey, appId: appId, messagingSenderId: _senderId, projectId: _projectId);
}

/// Starts Firebase. False when it isn't set up: calls can still be placed,
/// but this phone won't ring (Android) or stop ringing (iOS) from a push.
Future<bool> startFirebase() async {
  try {
    await Firebase.initializeApp(options: _options);
    return true;
  } catch (e) {
    debugPrint('Firebase is not set up, so pushes are off: $e');
    return false;
  }
}

/// FCM messages that arrive while the app is in the background or closed.
/// Runs in its own isolate on Android, so it only rings or stops the phone.
@pragma('vm:entry-point')
Future<void> onBackgroundMessage(RemoteMessage message) async {
  await PiShiftCalls.handlePush(message.data, style: callStyle);
}

/// Hooks FCM up to the SDK: ringing (Android) and stop-ringing (both) pushes.
void listenToPushes() {
  FirebaseMessaging.onBackgroundMessage(onBackgroundMessage);
  FirebaseMessaging.onMessage.listen((message) => PiShiftCalls.handlePush(message.data, style: callStyle));
}

/// Asks for what ringing needs: notifications, and on Android 14+ the full-screen call screen.
Future<void> askPermissions() async {
  await FirebaseMessaging.instance.requestPermission();
  if (!Platform.isAndroid) return;
  await FlutterCallkitIncoming.requestNotificationPermission({
    'title': 'Notifications',
    'rationaleMessagePermission': 'Incoming calls need notifications.',
    'postNotificationMessageRequired': 'Allow notifications in Settings to get calls.',
  });
  if (!await FlutterCallkitIncoming.canUseFullScreenIntent()) {
    await FlutterCallkitIncoming.requestFullIntentPermission();
  }
}

/// This device's FCM token, or null when Firebase isn't set up or the
/// token isn't ready (on iOS it needs the APNs token first).
Future<String?> fcmToken() async {
  try {
    // A registration token, sent as `message.token` with the FCM HTTP v1 API.
    // ignore: deprecated_member_use
    return await FirebaseMessaging.instance.getToken();
  } catch (e) {
    debugPrint('No FCM token yet: $e');
    return null;
  }
}
