import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pishift_live_assistant_sample/main.dart';
import 'package:pishift_live_assistant_sample/support_server.dart';

http.Response json(int status, Object body) => http.Response.bytes(utf8.encode(jsonEncode(body)), status);

SupportServer serverWith(Future<http.Response> Function(http.Request) handler) =>
    SupportServer(Uri.parse('http://server.test'), client: MockClient(handler));

void main() {
  test('talking to support sends the name and reads the ticket', () async {
    final server = serverWith((request) async {
      expect('${request.method} ${request.url}', 'POST http://server.test/support');
      expect(jsonDecode(request.body), {'name': 'amina'});
      return json(200, {'url': 'wss://live.test', 'token': 'jwt', 'room': 'support-1', 'api_url': 'https://api.test'});
    });

    final ticket = await server.talkToSupport('amina');
    expect(
      [ticket.url, ticket.token, ticket.room, '${ticket.apiUrl}'],
      ['wss://live.test', 'jwt', 'support-1', 'https://api.test'],
    );
  });

  testWidgets('the name is checked before the server is asked', (tester) async {
    var asked = false;
    await tester.pumpWidget(
      AssistantSampleApp(
        server: serverWith((_) async {
          asked = true;
          return json(500, {});
        }),
      ),
    );
    await tester.enterText(find.byKey(const Key('name')), 'a b');
    await tester.tap(find.byKey(const Key('talk')));
    await tester.pump();

    expect(find.text('Letters and digits only.'), findsOneWidget);
    expect(asked, isFalse);
  });

  testWidgets('a refusal is shown', (tester) async {
    await tester.pumpWidget(
      AssistantSampleApp(
        server: serverWith(
          (_) async => json(422, {
            'error': {'code': 'unknown_agent', 'message': 'This project has no agent with that key.'},
          }),
        ),
      ),
    );
    await tester.enterText(find.byKey(const Key('name')), 'amina');
    await tester.tap(find.byKey(const Key('talk')));
    await tester.pumpAndSettle();

    expect(find.text('This project has no agent with that key.'), findsOneWidget);
  });

  testWidgets('the team sees who is waiting and why, on a small phone with large text', (tester) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearAllTestValues);

    await tester.pumpWidget(
      AssistantSampleApp(
        server: serverWith((request) async {
          expect(request.headers['X-Team-Code'], '1234');
          return json(200, {
            'waiting': [
              {'room': 'support-1', 'customer': 'amina', 'reason': 'الزبون يطلب موظفا', 'summary': null},
              {
                'room': 'support-2',
                'customer': 'yacine',
                'reason': 'Wants a refund',
                'summary': 'Asked about order 4513.',
              },
            ],
          });
        }),
      ),
    );
    await tester.enterText(find.byKey(const Key('name')), 'fatou');
    await tester.drag(find.byType(ListView), const Offset(0, -400));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('I work here'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('I work here'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('code')));
    await tester.enterText(find.byKey(const Key('code')), '1234');
    await tester.ensureVisible(find.byKey(const Key('open-team')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('open-team')));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));

    expect(find.text('amina'), findsOneWidget);
    expect(tester.widget<Text>(find.text('الزبون يطلب موظفا')).textDirection, TextDirection.rtl);
    await tester.drag(find.byType(ListView).last, const Offset(0, -400));
    await tester.pump();
    expect(find.text('Wants a refund'), findsNothing); // the summary replaced it
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox()); // stops the timer
  });
}
