import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:pishift_live/pishift_live.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'push.dart';
import 'sample_server.dart';

/// Who is signed in on this phone, and their calls.
///
/// The sample has no accounts: you type who you are. A real app uses its own
/// sign-in, and its backend takes the identity from that, never from the app.
class Session {
  Session({
    required this.server,
    required this.identity,
    required this.name,
    required this.deviceId,
    required this.apiUrl,
    required this.pushes,
    @visibleForTesting NativeCallUi? ui,
  }) {
    calls = PiShiftCalls(
      // The phone rang and the person tapped Answer: accept on the server, then the SDK joins.
      answer: (push) => server.accept(push.callId, identity),
      decline: (push) => _ifStillOn(server.decline(push.callId, identity)),
      hangUp: (call) => _ifStillOn(server.end(call.callId, identity)),
      style: callStyle,
      ui: ui,
      roomFactory: () => PiShiftRoom(apiUrl: apiUrl),
    );
  }

  final SampleServer server;
  final String identity;
  final String name;
  final String deviceId;
  final Uri apiUrl;

  /// Whether Firebase is set up, so this phone can get pushes.
  final bool pushes;
  late final PiShiftCalls calls;
  final _subscriptions = <StreamSubscription<Object?>>[];

  static const _keys = ['server', 'identity', 'name', 'api_url'];

  /// Signs in: checks the server, then saves who you are on this phone.
  static Future<Session> signIn({
    required SharedPreferences prefs,
    required SampleServer server,
    required String identity,
    required String name,
    required bool pushes,
  }) async {
    final info = await server.info();
    final session = Session(
      server: server,
      identity: identity,
      name: name.isEmpty ? identity : name,
      deviceId: _deviceId(prefs),
      apiUrl: info.apiUrl,
      pushes: pushes,
    );
    await prefs.setString('server', server.baseUrl.toString());
    await prefs.setString('identity', session.identity);
    await prefs.setString('name', session.name);
    await prefs.setString('api_url', info.apiUrl.toString());
    return session;
  }

  /// The session saved on this phone, without touching the network, so a
  /// call answered while the app was closed can go on right away.
  static Session? restore(SharedPreferences prefs, {required bool pushes}) {
    final values = {for (final key in _keys) key: prefs.getString(key)};
    if (values.values.any((v) => v == null || v.isEmpty)) return null;
    return Session(
      server: SampleServer(Uri.parse(values['server']!)),
      identity: values['identity']!,
      name: values['name']!,
      deviceId: _deviceId(prefs),
      apiUrl: Uri.parse(values['api_url']!),
      pushes: pushes,
    );
  }

  /// Starts listening for calls and tells the server how to reach this phone.
  Future<void> start() async {
    await calls.start();
    _subscriptions.add(calls.voipTokenChanges.listen((_) => unawaited(register())));
    if (pushes) {
      // ignore: deprecated_member_use
      _subscriptions.add(FirebaseMessaging.instance.onTokenRefresh.listen((_) => unawaited(register())));
    }
    unawaited(register());
  }

  /// Sends this device's push tokens to the server.
  Future<void> register() async {
    try {
      await server.registerDevice(
        identity: identity,
        deviceId: deviceId,
        platform: Platform.isIOS ? 'ios' : 'android',
        fcmToken: pushes ? await fcmToken() : null,
        voipToken: Platform.isIOS ? await calls.voipToken() : null,
      );
    } catch (e) {
      debugPrint('Could not register this device: $e');
    }
  }

  /// Starts a call on the server, then joins it. The call screen comes from [PiShiftCalls.calls].
  Future<void> call(String calleeId, {required bool video}) async {
    final started = await server.startCall(
      callerId: identity,
      callerName: name,
      calleeId: calleeId,
      video: video,
      requestId: _randomId(),
    );
    await calls.place(callId: started.callId, calleeName: calleeId, join: started.join, video: video);
  }

  Future<void> signOut(SharedPreferences prefs) async {
    for (final s in _subscriptions) {
      await s.cancel();
    }
    await calls.dispose();
    for (final key in _keys) {
      await prefs.remove(key);
    }
  }

  /// Declining or hanging up a call that is already over (the other side
  /// hung up first, or it was answered on another device) is fine.
  static Future<void> _ifStillOn(Future<void> request) async {
    try {
      await request;
    } on SampleServerException catch (e) {
      if (e.code != 'invalid_transition') rethrow;
    }
  }

  static String _deviceId(SharedPreferences prefs) {
    final saved = prefs.getString('device_id');
    if (saved != null) return saved;
    final id = _randomId();
    unawaited(prefs.setString('device_id', id));
    return id;
  }

  static String _randomId() {
    final random = Random.secure();
    return List.generate(16, (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
  }
}
