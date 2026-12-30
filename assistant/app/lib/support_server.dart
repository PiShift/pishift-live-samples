import 'dart:convert';

import 'package:http/http.dart' as http;

/// What the backend gives to join a conversation.
class Ticket {
  Ticket({required this.url, required this.token, required this.room, required this.apiUrl});

  factory Ticket.fromJson(Map<String, dynamic> json) => Ticket(
    url: json['url'] as String,
    token: json['token'] as String,
    room: json['room'] as String,
    apiUrl: Uri.parse(json['api_url'] as String),
  );

  final String url;
  final String token;
  final String room;

  /// PiShift Live's API, where the SDK sends quality reports.
  final Uri apiUrl;
}

/// A customer the assistant handed over.
class WaitingCustomer {
  WaitingCustomer({required this.room, required this.customer, this.reason, this.summary});

  factory WaitingCustomer.fromJson(Map<String, dynamic> json) => WaitingCustomer(
    room: json['room'] as String,
    customer: json['customer'] as String,
    reason: json['reason'] as String?,
    summary: json['summary'] as String?,
  );

  final String room;
  final String customer;

  /// Why the assistant asked for a person, in its own words.
  final String? reason;

  /// What was said so far; comes some seconds after the handover.
  final String? summary;
}

/// An error the backend answered with, e.g. `wrong_code` or `unknown_agent`.
class SupportServerException implements Exception {
  SupportServerException(this.code, this.message);
  final String code;
  final String message;

  @override
  String toString() => message;
}

/// Talks to your backend (here: assistant/server), never to PiShift Live with an API key.
class SupportServer {
  SupportServer(this.baseUrl, {http.Client? client}) : _client = client ?? http.Client();

  final Uri baseUrl;
  final http.Client _client;

  /// A customer talks to the assistant.
  Future<Ticket> talkToSupport(String name) async => Ticket.fromJson(await _send('POST', '/support', {'name': name}));

  /// Customers waiting for a person.
  Future<List<WaitingCustomer>> waiting(String teamCode) async {
    final json = await _send('GET', '/team', null, teamCode);
    return [for (final w in json['waiting'] as List<dynamic>) WaitingCustomer.fromJson(w as Map<String, dynamic>)];
  }

  /// A colleague takes one over.
  Future<Ticket> takeOver(String room, String name, String teamCode) async =>
      Ticket.fromJson(await _send('POST', '/team/$room/join', {'name': name}, teamCode));

  Future<Map<String, dynamic>> _send(String method, String path, [Map<String, Object>? body, String? teamCode]) async {
    final request = http.Request(method, baseUrl.resolve(path));
    if (teamCode != null) request.headers['X-Team-Code'] = teamCode;
    if (body != null) {
      request.headers['Content-Type'] = 'application/json';
      request.body = jsonEncode(body);
    }

    final http.Response response;
    try {
      response = await http.Response.fromStream(await _client.send(request)).timeout(const Duration(seconds: 10));
    } on Exception {
      throw SupportServerException('unreachable', 'Could not reach the server at $baseUrl.');
    }

    Object? json;
    try {
      json = jsonDecode(utf8.decode(response.bodyBytes, allowMalformed: true));
    } on FormatException {
      json = null;
    }
    if (json is Map<String, dynamic>) {
      if (response.statusCode == 200) return json;
      if (json['error'] case {'code': final String code, 'message': final String message}) {
        throw SupportServerException(code, message);
      }
    }
    throw SupportServerException('bad_response', 'The server answered ${response.statusCode}.');
  }
}
