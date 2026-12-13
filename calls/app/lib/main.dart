import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'home_screen.dart';
import 'push.dart';
import 'sample_server.dart';
import 'session.dart';
import 'sign_in_screen.dart';

/// PiShift Live calls sample: two phones calling each other.
///
/// Sign in as someone on each phone, then call the other. The sample's server
/// (calls/server) starts the call and sends the pushes that ring the phone.
/// Point the app at your server with
///   flutter run --dart-define=SAMPLE_SERVER=http://192.168.1.20:8090 --dart-define-from-file=firebase.json
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final pushes = await startFirebase();
  if (pushes) listenToPushes();

  final prefs = await SharedPreferences.getInstance();
  // Start the saved session before anything else: a call answered while the
  // app was closed is waiting for it.
  final session = Session.restore(prefs, pushes: pushes);
  await session?.start();

  runApp(CallsSampleApp(prefs: prefs, pushes: pushes, session: session));
}

const _serverFromBuild = String.fromEnvironment('SAMPLE_SERVER');

/// The server to use when none was given at build time: the Mac running it,
/// as seen from a simulator (localhost) or an Android emulator.
String defaultServer() {
  if (_serverFromBuild.isNotEmpty) return _serverFromBuild;
  return Platform.isAndroid ? 'http://10.0.2.2:8090' : 'http://localhost:8090';
}

class CallsSampleApp extends StatefulWidget {
  const CallsSampleApp({super.key, required this.prefs, required this.pushes, this.session, this.serverFor});

  final SharedPreferences prefs;
  final bool pushes;
  final Session? session;

  /// For tests: the server client for a typed URL.
  final SampleServer Function(Uri url)? serverFor;

  @override
  State<CallsSampleApp> createState() => _CallsSampleAppState();
}

class _CallsSampleAppState extends State<CallsSampleApp> {
  late Session? _session = widget.session;

  Future<void> _signIn(String server, String identity, String name) async {
    final url = Uri.parse(server);
    final session = await Session.signIn(
      prefs: widget.prefs,
      server: widget.serverFor?.call(url) ?? SampleServer(url),
      identity: identity,
      name: name,
      pushes: widget.pushes,
    );
    await session.start();
    if (widget.pushes) unawaited(askPermissions());
    setState(() => _session = session);
  }

  Future<void> _signOut() async {
    await _session?.signOut(widget.prefs);
    setState(() => _session = null);
  }

  @override
  Widget build(BuildContext context) {
    const seed = Color(0xFF2563EB);
    return MaterialApp(
      title: 'PiShift Calls',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(colorSchemeSeed: seed, useMaterial3: true),
      darkTheme: ThemeData(colorSchemeSeed: seed, brightness: Brightness.dark, useMaterial3: true),
      home: switch (_session) {
        final session? => HomeScreen(key: ValueKey(session), session: session, onSignOut: _signOut),
        null => SignInScreen(defaultServer: defaultServer(), onSignIn: _signIn),
      },
    );
  }
}
