import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:pishift_live/pishift_live.dart';

/// What `GET /` says about the server.
class ServerInfo {
  ServerInfo({required this.apiUrl, required this.apns, required this.fcm});

  /// PiShift Live's API, where the SDK sends call quality reports.
  final Uri apiUrl;

  /// Whether the server can ring iPhones (APNs) and Android phones (FCM).
  final bool apns;
  final bool fcm;
}

/// A call the server started: the caller's app joins it with [join].
class StartedCall {
  StartedCall(this.callId, this.join);
  final String callId;
  final CallJoin join;
}

/// An error the server answered with, e.g. `invalid_transition` or `not_in_call`.
class SampleServerException implements Exception {
  SampleServerException(this.code, this.message);
  final String code;
  final String message;

  @override
  String toString() => message;
}

/// Talks to your backend (here: calls/server). The app never holds the API key.
class SampleServer {
  SampleServer(this.baseUrl, {http.Client? client}) : _client = client ?? http.Client();

  final Uri baseUrl;
  final http.Client _client;

  Future<ServerInfo> info() async {
    final body = await _send('GET', '/');
    final push = body['push'] as Map<String, dynamic>? ?? const {};
    return ServerInfo(
      apiUrl: Uri.parse(body['api_url'] as String),
      apns: push['apns'] == true,
      fcm: push['fcm'] == true,
    );
  }

  /// Saves where this device can be reached: the FCM token, and on iOS the PushKit (VoIP) token.
  Future<void> registerDevice({
    required String identity,
    required String deviceId,
    required String platform,
    String? fcmToken,
    String? voipToken,
  }) => _send('POST', '/devices', {
    'identity': identity,
    'device_id': deviceId,
    'platform': platform,
    'fcm_token': ?fcmToken,
    'voip_token': ?voipToken,
  });

  Future<StartedCall> startCall({
    required String callerId,
    required String callerName,
    required String calleeId,
    required bool video,
    required String requestId,
  }) async {
    final body = await _send('POST', '/calls', {
      'caller': {'identity': callerId, 'name': callerName},
      'callee': {'identity': calleeId},
      'video': video,
      'request_id': requestId,
    });
    return StartedCall(body['call_id'] as String, CallJoin.fromJson(body['join'] as Map<String, dynamic>));
  }

  Future<CallJoin> accept(String callId, String identity) async =>
      CallJoin.fromJson(await _send('POST', '/calls/$callId/accept', {'identity': identity}));

  Future<void> decline(String callId, String identity) =>
      _send('POST', '/calls/$callId/decline', {'identity': identity});

  Future<void> end(String callId, String identity) => _send('POST', '/calls/$callId/end', {'identity': identity});

  Future<Map<String, dynamic>> _send(String method, String path, [Map<String, Object?>? json]) async {
    final http.Response response;
    try {
      final uri = baseUrl.resolve(path);
      final request = method == 'GET'
          ? _client.get(uri)
          : _client.post(uri, headers: {'Content-Type': 'application/json'}, body: jsonEncode(json ?? const {}));
      response = await request.timeout(const Duration(seconds: 10));
    } on Exception {
      throw SampleServerException('unreachable', 'Could not reach the sample server at $baseUrl.');
    }

    Object? body;
    try {
      body = jsonDecode(utf8.decode(response.bodyBytes, allowMalformed: true));
    } on FormatException {
      body = null;
    }
    if (response.statusCode >= 200 && response.statusCode < 300 && body is Map<String, dynamic>) return body;

    final error = body is Map<String, dynamic> ? body['error'] : null;
    if (error is Map<String, dynamic>) {
      throw SampleServerException(
        error['code'] as String? ?? 'error',
        error['message'] as String? ?? 'The sample server answered ${response.statusCode}.',
      );
    }
    throw SampleServerException('bad_response', 'The sample server answered ${response.statusCode}.');
  }
}
