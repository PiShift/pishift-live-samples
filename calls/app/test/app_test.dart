import 'dart:async';
import 'dart:convert';

import 'package:calls/home_screen.dart';
import 'package:calls/sample_server.dart';
import 'package:calls/session.dart';
import 'package:calls/sign_in_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pishift_live/pishift_live.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The phone's call UI, without the plugin: records what the SDK asks for and lets a test press buttons.
class FakeCallUi implements NativeCallUi {
  final _actions = StreamController<NativeCallAction>.broadcast();
  void press(NativeCallAction action) => _actions.add(action);

  @override
  Stream<NativeCallAction> get actions => _actions.stream;
  @override
  Future<void> showIncoming(CallPush push, IncomingCallStyle style) async {}
  @override
  Future<void> startOutgoing({required String callUuid, required String calleeName, required bool video}) async {}
  @override
  Future<void> setConnected(String callUuid) async {}
  @override
  Future<void> end(String callUuid) async {}
  @override
  Future<void> setMuted(String callUuid, bool muted) async {}
  @override
  Future<List<NativeCall>> activeCalls() async => const [];
  @override
  Future<String?> voipToken() async => 'voip-token-1';
}

/// A sample server that answers like calls/server and remembers what it was sent.
class FakeServer {
  final requests = <(String, Map<String, dynamic>)>[];
  http.Response? Function(String path)? override;

  late final client = MockClient((request) async {
    final body = request.body.isEmpty ? <String, dynamic>{} : jsonDecode(request.body) as Map<String, dynamic>;
    requests.add((request.url.path, body));
    final custom = override?.call(request.url.path);
    if (custom != null) return custom;
    return switch (request.url.path) {
      '/' => _json({
        'ok': true,
        'api_url': 'https://api.example',
        'push': {'apns': true, 'fcm': false},
      }),
      '/calls' => _json({
        'call_id': '01kc4m8yq5r2t7v9w3x6z8a1b0',
        'join': {'url': 'wss://media.example', 'token': 'caller-token'},
      }, 201),
      _ when request.url.path.endsWith('/accept') => _json({'url': 'wss://media.example', 'token': 'callee-token'}),
      _ => _json({'ok': true}),
    };
  });

  SampleServer get server => SampleServer(Uri.parse('http://server.test'), client: client);

  List<Map<String, dynamic>> sentTo(String path) => [
    for (final (p, body) in requests)
      if (p == path) body,
  ];
}

http.Response _json(Object body, [int status = 200]) =>
    http.Response.bytes(utf8.encode(jsonEncode(body)), status, headers: {'content-type': 'application/json'});

Session session(FakeServer fake, FakeCallUi ui) => Session(
  server: fake.server,
  identity: 'amina',
  name: 'Amina',
  deviceId: 'device-0123456789',
  apiUrl: Uri.parse('https://api.example'),
  pushes: false,
  ui: ui,
);

CallPush ringing() => CallPush.parse({
  'type': 'pishift.call',
  'event': 'ringing',
  'call_id': '01kc4m8yq5r2t7v9w3x6z8a1b0',
  'call_uuid': '019b0944-7ae5-c0b4-7da7-83e9be850560',
  'seq': '1',
  'caller': 'yacine',
  'caller_name': 'Yacine',
  'video': '0',
  'ring_expires_at': DateTime.now().add(const Duration(seconds: 40)).toUtc().toIso8601String(),
})!;

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('SampleServer', () {
    test('starts a call with the caller, the callee and a request id', () async {
      final fake = FakeServer();
      final started = await fake.server.startCall(
        callerId: 'amina',
        callerName: 'Amina',
        calleeId: 'yacine',
        video: true,
        requestId: 'tap-1',
      );

      expect(fake.sentTo('/calls').single, {
        'caller': {'identity': 'amina', 'name': 'Amina'},
        'callee': {'identity': 'yacine'},
        'video': true,
        'request_id': 'tap-1',
      });
      expect(started.callId, '01kc4m8yq5r2t7v9w3x6z8a1b0');
      expect(started.join.token, 'caller-token');
    });

    test('turns error answers into SampleServerException with the code', () async {
      final fake = FakeServer()
        ..override = (_) => _json({
          'error': {'code': 'invalid_transition', 'message': 'You can\'t accept this call: it is already ended.'},
        }, 409);

      await expectLater(
        fake.server.accept('01kc4m8yq5r2t7v9w3x6z8a1b0', 'amina'),
        throwsA(isA<SampleServerException>().having((e) => e.code, 'code', 'invalid_transition')),
      );
    });

    test('says when the server cannot be reached', () async {
      final server = SampleServer(
        Uri.parse('http://server.test'),
        client: MockClient((_) async => throw const SocketLikeException()),
      );
      await expectLater(
        server.info(),
        throwsA(isA<SampleServerException>().having((e) => e.code, 'code', 'unreachable')),
      );
    });
  });

  group('Session', () {
    test('signing in checks the server and is restored from the phone', () async {
      final prefs = await SharedPreferences.getInstance();
      final fake = FakeServer();
      final signedIn = await Session.signIn(
        prefs: prefs,
        server: fake.server,
        identity: 'amina',
        name: '',
        pushes: false,
      );
      expect(signedIn.name, 'amina', reason: 'no name: the id is shown');
      expect(signedIn.apiUrl, Uri.parse('https://api.example'));

      final restored = Session.restore(prefs, pushes: false)!;
      expect(restored.identity, 'amina');
      expect(restored.server.baseUrl, Uri.parse('http://server.test'));
      expect(restored.deviceId, signedIn.deviceId, reason: 'one id per install');
      await restored.calls.dispose();
      await signedIn.calls.dispose();
    });

    test('nothing is restored before signing in', () async {
      expect(Session.restore(await SharedPreferences.getInstance(), pushes: false), isNull);
    });

    test('starting registers this device with the server', () async {
      final fake = FakeServer();
      final s = session(fake, FakeCallUi());
      await s.start();
      await pumpEventQueue();

      final device = fake.sentTo('/devices').single;
      expect(device['identity'], 'amina');
      expect(device['device_id'], 'device-0123456789');
      expect(device.containsKey('fcm_token'), isFalse, reason: 'Firebase is off in tests');
      await s.calls.dispose();
    });

    test('Decline on the ringing phone declines on the server for this person', () async {
      final fake = FakeServer();
      final ui = FakeCallUi();
      final s = session(fake, ui);
      await s.start();

      ui.press(NativeCallDeclined('019b0944-7ae5-c0b4-7da7-83e9be850560', ringing()));
      await pumpEventQueue();

      expect(fake.sentTo('/calls/01kc4m8yq5r2t7v9w3x6z8a1b0/decline').single, {'identity': 'amina'});
      await s.calls.dispose();
    });

    test('Answer on the ringing phone accepts on the server for this person', () async {
      final fake = FakeServer();
      final ui = FakeCallUi();
      final s = session(fake, ui);
      await s.start();

      ui.press(NativeCallAccepted('019b0944-7ae5-c0b4-7da7-83e9be850560', ringing()));
      await pumpEventQueue();

      expect(fake.sentTo('/calls/01kc4m8yq5r2t7v9w3x6z8a1b0/accept').single, {'identity': 'amina'});
      await s.calls.dispose();
    });
  });

  test('declining a call that is already over is not an error', () async {
    final fake = FakeServer()
      ..override = (path) => path.endsWith('/decline')
          ? _json({
              'error': {'code': 'invalid_transition', 'message': 'The call is already cancelled.'},
            }, 409)
          : null;
    final ui = FakeCallUi();
    final s = session(fake, ui);
    final errors = <Object>[];
    s.calls.errors.listen(errors.add);
    await s.start();

    ui.press(NativeCallDeclined('019b0944-7ae5-c0b4-7da7-83e9be850560', ringing()));
    await pumpEventQueue();

    expect(fake.sentTo('/calls/01kc4m8yq5r2t7v9w3x6z8a1b0/decline'), hasLength(1));
    expect(errors, isEmpty);
    await s.calls.dispose();
  });

  test('other decline failures still reach the errors stream', () async {
    final fake = FakeServer()
      ..override = (path) => path.endsWith('/decline')
          ? _json({
              'error': {'code': 'media_unavailable', 'message': 'Try again.'},
            }, 503)
          : null;
    final ui = FakeCallUi();
    final s = session(fake, ui);
    final errors = <Object>[];
    s.calls.errors.listen(errors.add);
    await s.start();

    ui.press(NativeCallDeclined('019b0944-7ae5-c0b4-7da7-83e9be850560', ringing()));
    await pumpEventQueue();

    expect(errors.single, isA<SampleServerException>().having((e) => e.code, 'code', 'media_unavailable'));
    await s.calls.dispose();
  });

  group('SignInScreen', () {
    Future<List<String>> pumpSignIn(WidgetTester tester, {Future<void> Function()? onSignIn}) async {
      final signedIn = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          home: SignInScreen(
            defaultServer: 'http://localhost:8090',
            onSignIn: (server, identity, name) async {
              signedIn.addAll([server, identity, name]);
              await onSignIn?.call();
            },
          ),
        ),
      );
      return signedIn;
    }

    testWidgets('asks for an id without spaces', (tester) async {
      final signedIn = await pumpSignIn(tester);
      await tester.enterText(find.widgetWithText(TextFormField, 'Your id'), 'a b');
      await tester.tap(find.text('Sign in'));
      await tester.pump();

      expect(find.text('Use letters, digits or _ . : @ - (no spaces).'), findsOneWidget);
      expect(signedIn, isEmpty);
    });

    testWidgets('signs in with the trimmed id, name and server', (tester) async {
      final signedIn = await pumpSignIn(tester);
      await tester.enterText(find.widgetWithText(TextFormField, 'Your id'), ' amina ');
      await tester.enterText(find.widgetWithText(TextFormField, 'Your name'), 'Amina ');
      await tester.tap(find.text('Sign in'));
      await tester.pump();

      expect(signedIn, ['http://localhost:8090', 'amina', 'Amina']);
    });

    testWidgets('shows why signing in failed', (tester) async {
      await pumpSignIn(
        tester,
        onSignIn: () async => throw SampleServerException('unreachable', 'Could not reach the sample server.'),
      );
      await tester.enterText(find.widgetWithText(TextFormField, 'Your id'), 'amina');
      await tester.tap(find.text('Sign in'));
      await tester.pumpAndSettle();

      expect(find.text('Could not reach the sample server.'), findsOneWidget);
    });
  });

  group('HomeScreen', () {
    late List<bool> asked;
    var allowed = true;

    Future<FakeServer> pumpHome(WidgetTester tester, {bool ios = false}) async {
      asked = [];
      final fake = FakeServer();
      final s = session(fake, FakeCallUi());
      await tester.pumpWidget(
        MaterialApp(
          home: HomeScreen(
            session: s,
            onSignOut: () async {},
            ios: ios,
            requestPermissions: ({bool camera = false}) async {
              asked.add(camera);
              return allowed;
            },
          ),
        ),
      );
      await tester.pump();
      addTearDown(s.calls.dispose);
      return fake;
    }

    testWidgets("says when this phone can't ring", (tester) async {
      await pumpHome(tester);
      expect(find.text('Amina (amina)'), findsOneWidget);
      expect(find.text("This phone can call, but won't ring"), findsOneWidget);
    });

    testWidgets('an iPhone rings without Firebase, through its VoIP push', (tester) async {
      await pumpHome(tester, ios: true);
      expect(find.text('This phone rings when called'), findsOneWidget);
      expect(find.textContaining('rings here until it times out'), findsOneWidget);
    });

    testWidgets('asks for the microphone and camera as soon as it opens', (tester) async {
      await pumpHome(tester);
      expect(asked, [true]);
    });

    testWidgets("won't place a call without the microphone", (tester) async {
      allowed = false;
      addTearDown(() => allowed = true);
      final fake = await pumpHome(tester);
      await tester.enterText(find.widgetWithText(TextFormField, 'Call'), 'yacine');
      await tester.tap(find.text('Voice call'));
      await tester.pump();

      expect(asked.last, isFalse);
      expect(find.text('Allow the microphone for PiShift Calls in Settings to make calls.'), findsOneWidget);
      expect(fake.sentTo('/calls'), isEmpty);
    });

    testWidgets("won't call yourself", (tester) async {
      final fake = await pumpHome(tester);
      await tester.enterText(find.widgetWithText(TextFormField, 'Call'), 'amina');
      await tester.tap(find.text('Voice call'));
      await tester.pump();

      expect(find.text("That's you: call the id signed in on the other phone."), findsOneWidget);
      expect(fake.sentTo('/calls'), isEmpty);
    });

    testWidgets('shows what went wrong when the call cannot start', (tester) async {
      final fake = await pumpHome(tester);
      fake.override = (path) => path == '/calls'
          ? _json({
              'error': {'code': 'service_disabled', 'message': 'Calls are not switched on for this project.'},
            }, 403)
          : null;
      await tester.enterText(find.widgetWithText(TextFormField, 'Call'), 'yacine');
      await tester.tap(find.text('Video call'));
      await tester.runAsync(pumpEventQueue);
      await tester.pump();

      expect(fake.sentTo('/calls').single['video'], isTrue);
      expect(find.text('Calls are not switched on for this project.'), findsOneWidget);
    });
  });
}

class SocketLikeException implements Exception {
  const SocketLikeException();
}
