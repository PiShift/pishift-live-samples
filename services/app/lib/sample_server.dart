import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:pishift_live/pishift_live.dart';

/// The three services the sample shows, and where the server keeps each.
enum Service {
  live(path: '/lives', listKey: 'lives', itemKey: 'live', label: 'Live streaming'),
  audioRoom(path: '/audio-rooms', listKey: 'audio_rooms', itemKey: 'audio_room', label: 'Audio rooms'),
  meeting(path: '/meetings', listKey: 'meetings', itemKey: 'meeting', label: 'Meetings');

  const Service({required this.path, required this.listKey, required this.itemKey, required this.label});

  final String path;
  final String listKey;
  final String itemKey;
  final String label;
}

/// A live, audio room or meeting as the server lists it.
class Listing {
  Listing(this.service, this.json);

  final Service service;
  final Map<String, dynamic> json;

  String get id => json['id'] as String;
  String get title => json['title'] as String? ?? '';
  String get host => json['host'] as String? ?? '';
  String get state => json['state'] as String? ?? '';
  bool get hasPasscode => json['has_passcode'] == true;
  int get seats => (json['seats'] as num?)?.toInt() ?? 0;
  DateTime? get startsAt => DateTime.tryParse(json['starts_at'] as String? ?? '')?.toLocal();

  /// One line under the title: who hosts it and how many are there.
  String get summary => switch (service) {
    Service.live => '$host · ${json['viewers'] ?? 0} watching',
    Service.audioRoom => '$host · ${json['speakers'] ?? 0} speaking, ${json['listeners'] ?? 0} listening',
    Service.meeting => [
      host,
      if (startsAt case final at?) 'starts ${_time(at)}',
      '${json['duration_minutes'] ?? 0} min',
      if (json['lobby'] == true) 'lobby',
      if (hasPasscode) 'passcode',
    ].join(' · '),
  };

  static String _time(DateTime at) {
    String two(int n) => n.toString().padLeft(2, '0');
    final today = DateTime.now();
    final day = at.year == today.year && at.month == today.month && at.day == today.day
        ? ''
        : '${at.year}-${two(at.month)}-${two(at.day)} ';
    return '$day${two(at.hour)}:${two(at.minute)}';
  }
}

/// The way into a room: the media server, a short-lived participant token and your role there.
class Join {
  Join({
    required this.url,
    required this.token,
    required this.room,
    required this.identity,
    required this.role,
    this.apiUrl,
  });

  factory Join.fromJson(Map<String, dynamic> json) => Join(
    url: json['url'] as String,
    token: json['token'] as String,
    room: json['room'] as String,
    identity: json['identity'] as String,
    role: json['role'] as String,
    apiUrl: json['api_url'] is String ? Uri.parse(json['api_url'] as String) : null,
  );

  final String url;
  final String token;
  final String room;
  final String identity;
  final String role;

  /// The PiShift Live API the server uses: the SDK sends quality reports and stage actions there.
  final Uri? apiUrl;
}

/// What starting, opening, scheduling or joining answers. [hostKey] only comes
/// back to whoever started it; keep it in memory for the host's buttons.
class Opened {
  Opened({required this.listing, this.join, this.hostKey});

  final Listing listing;
  final Join? join;
  final String? hostKey;
}

/// An error the server answered with (`error.message`), e.g. `not_the_host` or `meeting_not_open`.
class SampleServerException implements Exception {
  SampleServerException(this.code, this.message);
  final String code;
  final String message;

  @override
  String toString() => message;
}

/// Talks to your backend (here: services/server), never to PiShift Live with an API key.
class SampleServer {
  SampleServer(this.baseUrl, {http.Client? client}) : _client = client ?? http.Client();

  final Uri baseUrl;
  final http.Client _client;

  /// The open lives, active audio rooms or open meetings.
  Future<List<Listing>> list(Service service) async {
    final body = await _send('GET', service.path);
    return [for (final item in body[service.listKey] as List<dynamic>) Listing(service, item as Map<String, dynamic>)];
  }

  /// Starts a live, opens an audio room or schedules a meeting. The fields are
  /// the server's: `name` and `title`, for audio rooms `seats`, for meetings
  /// `starts_in_minutes`, `duration_minutes`, `lobby` and `passcode`.
  Future<Opened> create(Service service, Map<String, Object?> fields) async =>
      _opened(service, await _send('POST', service.path, body: fields));

  /// Joins one. The meeting's host joins with their [hostKey], so they come in as the host.
  Future<Opened> join(
    Service service,
    String id, {
    required String name,
    String passcode = '',
    String? hostKey,
  }) async => _opened(
    service,
    await _send(
      'POST',
      '${service.path}/$id/join',
      body: {'name': name, if (passcode.isNotEmpty) 'passcode': passcode},
      hostKey: hostKey,
    ),
  );

  /// A host action, e.g. `/lives/{id}/end` or `/stage/live_{id}/bring`.
  Future<void> host(String path, String hostKey, [Map<String, Object?> body = const {}]) =>
      _send('POST', path, body: body, hostKey: hostKey);

  /// Who waits in a meeting's lobby (for its host).
  Future<List<MeetingGuest>> waiting(String meetingId, String hostKey) async {
    final body = await _send('GET', '/meetings/$meetingId/waiting', hostKey: hostKey);
    return [
      for (final guest in body['waiting'] as List<dynamic>)
        MeetingGuest(
          identity: (guest as Map<String, dynamic>)['identity'] as String,
          name: guest['name'] as String? ?? '',
        ),
    ];
  }

  Opened _opened(Service service, Map<String, dynamic> body) => Opened(
    listing: Listing(service, body[service.itemKey] as Map<String, dynamic>),
    join: body['join'] is Map<String, dynamic> ? Join.fromJson(body['join'] as Map<String, dynamic>) : null,
    hostKey: body['host_key'] as String?,
  );

  Future<Map<String, dynamic>> _send(String method, String path, {Map<String, Object?>? body, String? hostKey}) async {
    final http.Response response;
    try {
      final uri = baseUrl.resolve(path);
      final headers = {'Accept': 'application/json', 'X-Host-Key': ?hostKey};
      final request = method == 'GET'
          ? _client.get(uri, headers: headers)
          : _client.post(
              uri,
              headers: {...headers, 'Content-Type': 'application/json'},
              body: jsonEncode(body ?? const {}),
            );
      response = await request.timeout(const Duration(seconds: 10));
    } on Exception {
      throw SampleServerException('unreachable', 'Could not reach the sample server at $baseUrl.');
    }

    Object? json;
    try {
      json = jsonDecode(utf8.decode(response.bodyBytes, allowMalformed: true));
    } on FormatException {
      json = null;
    }
    if (response.statusCode >= 200 && response.statusCode < 300 && json is Map<String, dynamic>) return json;

    final error = json is Map<String, dynamic> ? json['error'] : null;
    if (error is Map<String, dynamic>) {
      throw SampleServerException(
        error['code'] as String? ?? 'error',
        error['message'] as String? ?? 'The sample server answered ${response.statusCode}.',
      );
    }
    throw SampleServerException('bad_response', 'The sample server answered ${response.statusCode}.');
  }
}
