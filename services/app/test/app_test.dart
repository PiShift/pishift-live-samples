import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:services/main.dart';
import 'package:services/sample_server.dart';

final _meeting = {
  'id': '01jz000000000000000000000a',
  'room': 'meeting_01jz000000000000000000000a',
  'state': 'scheduled',
  'title': 'Tajweed, lesson 4',
  'host': 'Aicha',
  'starts_at': null,
  'duration_minutes': 45,
  'lobby': true,
  'has_passcode': true,
  'participants': 0,
};

void main() {
  group('SampleServer', () {
    test('sends the host key and reads who waits in the lobby', () async {
      late http.Request seen;
      final server = SampleServer(
        Uri.parse('http://server.test'),
        client: MockClient((request) async {
          seen = request;
          return http.Response(
            jsonEncode({
              'waiting': [
                {'identity': 'user-1', 'name': 'Omar'},
              ],
            }),
            200,
          );
        }),
      );

      final guests = await server.waiting('m1', 'key-1');

      expect(seen.method, 'GET');
      expect(seen.url.toString(), 'http://server.test/meetings/m1/waiting');
      expect(seen.headers['X-Host-Key'], 'key-1');
      expect(guests.single.identity, 'user-1');
      expect(guests.single.displayName, 'Omar');
    });

    test('reads a started live with its way in and host key', () async {
      final server = SampleServer(
        Uri.parse('http://server.test'),
        client: MockClient(
          (_) async => http.Response(
            jsonEncode({
              'live': {'id': 'l1', 'room': 'live_l1', 'state': 'open', 'title': 'Hello', 'host': 'Aicha', 'viewers': 0},
              'join': {
                'url': 'wss://media.test',
                'token': 'tok',
                'room': 'live_l1',
                'identity': 'user-1',
                'role': 'host',
              },
              'host_key': 'secret',
            }),
            201,
          ),
        ),
      );

      final opened = await server.create(Service.live, {'name': 'Aicha', 'title': 'Hello'});

      expect(opened.listing.title, 'Hello');
      expect(opened.join!.role, 'host');
      expect(opened.hostKey, 'secret');
    });

    test('turns error answers into the server\'s message', () async {
      final server = SampleServer(
        Uri.parse('http://server.test'),
        client: MockClient(
          (_) async => http.Response(
            jsonEncode({
              'error': {'code': 'not_the_host', 'message': 'Only the host can do that.'},
            }),
            403,
          ),
        ),
      );

      expect(
        () => server.host('/lives/l1/end', 'wrong'),
        throwsA(
          isA<SampleServerException>()
              .having((e) => e.code, 'code', 'not_the_host')
              .having((e) => e.message, 'message', 'Only the host can do that.'),
        ),
      );
    });
  });

  group('App', () {
    testWidgets('the home screen offers the three services', (tester) async {
      await tester.pumpWidget(const ServicesSampleApp());

      expect(find.text('Live streaming'), findsOneWidget);
      expect(find.text('Audio rooms'), findsOneWidget);
      expect(find.text('Meetings'), findsOneWidget);
      expect(find.text('Token server'), findsOneWidget);
    });

    testWidgets('lists meetings, sends the schedule form and shows the server\'s error', (tester) async {
      final requests = <http.Request>[];
      await tester.pumpWidget(
        ServicesSampleApp(
          serverFor: (url) => SampleServer(
            url,
            client: MockClient((request) async {
              requests.add(request);
              if (request.method == 'GET') {
                return http.Response(
                  jsonEncode({
                    'meetings': [_meeting],
                  }),
                  200,
                );
              }
              return http.Response(
                jsonEncode({
                  'error': {'code': 'service_disabled', 'message': 'Meetings are off for this project.'},
                }),
                403,
              );
            }),
          ),
        ),
      );

      await tester.enterText(find.byKey(const Key('your_name')), 'Aicha');
      await tester.tap(find.byKey(const Key('service_meeting')));
      await tester.pumpAndSettle();

      expect(requests.single.url.path, '/meetings');
      expect(find.text('Tajweed, lesson 4'), findsOneWidget);
      expect(find.textContaining('passcode'), findsOneWidget);

      await tester.tap(find.byKey(const Key('create')));
      await tester.pumpAndSettle();

      expect(find.widgetWithText(TextFormField, 'Aicha'), findsOneWidget);
      await tester.enterText(find.byKey(const Key('title')), 'Weekly sync');
      await tester.enterText(find.byKey(const Key('starts_in')), '15');
      await tester.enterText(find.byKey(const Key('duration')), '30');
      await tester.tap(find.byKey(const Key('lobby')));
      await tester.enterText(find.byKey(const Key('passcode')), '1234');
      await tester.ensureVisible(find.byKey(const Key('submit')));
      await tester.tap(find.byKey(const Key('submit')));
      await tester.pumpAndSettle();

      final sent = requests.last;
      expect(sent.method, 'POST');
      expect(sent.url.path, '/meetings');
      expect(jsonDecode(sent.body), {
        'name': 'Aicha',
        'title': 'Weekly sync',
        'starts_in_minutes': 15,
        'duration_minutes': 30,
        'lobby': false,
        'passcode': '1234',
      });
      expect(find.text('Meetings are off for this project.'), findsOneWidget);
      expect(find.text('Schedule the meeting'), findsWidgets); // still on the form
    });

    testWidgets('checks the form before calling the server', (tester) async {
      var posts = 0;
      await tester.pumpWidget(
        ServicesSampleApp(
          serverFor: (url) => SampleServer(
            url,
            client: MockClient((request) async {
              if (request.method == 'POST') posts++;
              return http.Response(jsonEncode({'audio_rooms': []}), 200);
            }),
          ),
        ),
      );

      await tester.tap(find.byKey(const Key('service_audioRoom')));
      await tester.pumpAndSettle();
      expect(find.textContaining('No audio rooms are open'), findsOneWidget);

      await tester.tap(find.byKey(const Key('create')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('seats')), '99');
      await tester.tap(find.byKey(const Key('submit')));
      await tester.pump();

      expect(find.text('Type your name.'), findsOneWidget);
      expect(find.text('Type a number from 1 to 50.'), findsOneWidget);
      expect(posts, 0);
    });
  });
}
