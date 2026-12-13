import 'dart:convert';

import 'package:http/http.dart' as http;

/// What the sample's token server returns from POST /token.
class JoinTicket {
  JoinTicket({required this.url, required this.token, required this.room, required this.role, required this.apiUrl});

  factory JoinTicket.fromJson(Map<String, dynamic> json) => JoinTicket(
    url: json['url'] as String,
    token: json['token'] as String,
    room: json['room'] as String,
    role: json['role'] as String,
    apiUrl: Uri.parse(json['api_url'] as String),
  );

  /// The media server to join (`wss://…`).
  final String url;

  /// The short-lived participant token.
  final String token;
  final String room;
  final String role;

  /// PiShift Live's API, where the SDK sends quality reports.
  final Uri apiUrl;
}

/// An error the token server answered with, e.g. `wrong_passcode` or `room_full`.
class TokenServerException implements Exception {
  TokenServerException(this.code, this.message, [this.fields = const {}]);
  final String code;
  final String message;
  final Map<String, List<String>> fields;

  @override
  String toString() => message;
}

/// Talks to your backend (here: rooms/server), never to PiShift Live with an API key.
class TokenServer {
  TokenServer(this.baseUrl, {http.Client? client}) : _client = client ?? http.Client();

  final Uri baseUrl;
  final http.Client _client;

  Future<JoinTicket> join({
    required String name,
    required String room,
    bool listener = false,
    String passcode = '',
  }) async {
    final http.Response response;
    try {
      response = await _client
          .post(
            baseUrl.resolve('/token'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({'name': name, 'room': room, 'listener': listener, 'passcode': passcode}),
          )
          .timeout(const Duration(seconds: 10));
    } on Exception {
      throw TokenServerException('unreachable', 'Could not reach the token server at $baseUrl.');
    }

    final Object? body;
    try {
      body = jsonDecode(utf8.decode(response.bodyBytes, allowMalformed: true));
    } on FormatException {
      throw TokenServerException(
        'bad_response',
        'The token server sent something unexpected (${response.statusCode}).',
      );
    }
    if (response.statusCode == 200 && body is Map<String, dynamic>) return JoinTicket.fromJson(body);

    final error = body is Map<String, dynamic> ? body['error'] : null;
    if (error is Map<String, dynamic>) {
      final fields = <String, List<String>>{
        for (final e in ((error['fields'] as Map<String, dynamic>?) ?? {}).entries)
          e.key: [for (final m in e.value as List<dynamic>) m.toString()],
      };
      throw TokenServerException(error['code'] as String? ?? 'error', error['message'] as String? ?? 'Error', fields);
    }
    throw TokenServerException('bad_response', 'The token server answered ${response.statusCode}.');
  }
}
