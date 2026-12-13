import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pishift_live_rooms_sample/main.dart';
import 'package:pishift_live_rooms_sample/token_server.dart';

void main() {
  group('TokenServer', () {
    test('posts the form and reads the ticket', () async {
      late Map<String, dynamic> sent;
      final server = TokenServer(
        Uri.parse('http://server.test'),
        client: MockClient((request) async {
          expect(request.url.toString(), 'http://server.test/token');
          sent = jsonDecode(request.body) as Map<String, dynamic>;
          return http.Response(
            jsonEncode({
              'url': 'wss://live.example',
              'token': 'tok',
              'room': 'demo',
              'identity': 'user-1',
              'role': 'listener',
              'api_url': 'https://api.example',
            }),
            200,
          );
        }),
      );

      final ticket = await server.join(name: 'Aicha', room: 'demo', listener: true, passcode: 'p');

      expect(sent, {'name': 'Aicha', 'room': 'demo', 'listener': true, 'passcode': 'p'});
      expect(ticket.url, 'wss://live.example');
      expect(ticket.role, 'listener');
      expect(ticket.apiUrl, Uri.parse('https://api.example'));
    });

    test('turns error answers into a TokenServerException with fields', () async {
      final server = TokenServer(
        Uri.parse('http://server.test'),
        client: MockClient(
          (_) async => http.Response.bytes(
            utf8.encode(
              jsonEncode({
                'error': {
                  'code': 'validation_failed',
                  'message': 'Check the highlighted fields.',
                  'fields': {
                    'room': ['Use 1–64 letters.'],
                  },
                },
              }),
            ),
            422,
          ),
        ),
      );

      expect(
        () => server.join(name: 'A', room: 'bad room'),
        throwsA(
          isA<TokenServerException>().having((e) => e.code, 'code', 'validation_failed').having(
            (e) => e.fields['room'],
            'room',
            ['Use 1–64 letters.'],
          ),
        ),
      );
    });

    test('says when the server cannot be reached', () async {
      final server = TokenServer(
        Uri.parse('http://server.test'),
        client: MockClient((_) async => throw const SocketLikeException()),
      );

      expect(
        () => server.join(name: 'A', room: 'demo'),
        throwsA(isA<TokenServerException>().having((e) => e.code, 'code', 'unreachable')),
      );
    });
  });

  group('Join screen', () {
    testWidgets('asks for a name before calling the server', (tester) async {
      var calls = 0;
      await tester.pumpWidget(
        RoomsSampleApp(
          server: TokenServer(
            Uri.parse('http://server.test'),
            client: MockClient((_) async {
              calls++;
              return http.Response('{}', 500);
            }),
          ),
        ),
      );

      await tester.tap(find.byKey(const Key('join')));
      await tester.pump();

      expect(find.text('Type your name.'), findsOneWidget);
      expect(calls, 0);
    });

    testWidgets('shows the server\'s message and field errors', (tester) async {
      await tester.pumpWidget(
        RoomsSampleApp(
          server: TokenServer(
            Uri.parse('http://server.test'),
            client: MockClient(
              (_) async => http.Response(
                jsonEncode({
                  'error': {'code': 'wrong_passcode', 'message': 'That passcode is not right.'},
                }),
                403,
              ),
            ),
          ),
        ),
      );

      await tester.enterText(find.byKey(const Key('name')), 'Aicha');
      await tester.tap(find.byKey(const Key('join')));
      await tester.pumpAndSettle();

      expect(find.text('That passcode is not right.'), findsOneWidget);
      expect(find.text('Join room'), findsOneWidget);
    });
  });
}

class SocketLikeException implements Exception {
  const SocketLikeException();
}
