import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:pishift_live/pishift_live.dart';

import 'room_screen.dart';
import 'token_server.dart';

/// PiShift Live rooms sample.
///
/// Asks the sample's token server (rooms/server) for a ticket, then joins the
/// room with the pishift_live SDK. Point it at your server with
///   flutter run --dart-define=SAMPLE_SERVER=http://192.168.1.20:8080
void main() => runApp(const RoomsSampleApp());

const _serverFromBuild = String.fromEnvironment('SAMPLE_SERVER');

/// The token server to use when none was given at build time: the Mac running
/// the server, as seen from a simulator (localhost) or an Android emulator.
String defaultServer() {
  if (_serverFromBuild.isNotEmpty) return _serverFromBuild;
  return Platform.isAndroid ? 'http://10.0.2.2:8080' : 'http://localhost:8080';
}

class RoomsSampleApp extends StatelessWidget {
  const RoomsSampleApp({super.key, this.server});

  /// For tests: a token server to use instead of the one typed in the app.
  final TokenServer? server;

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'PiShift Rooms',
    debugShowCheckedModeBanner: false,
    theme: ThemeData(colorSchemeSeed: const Color(0xFF2563EB), useMaterial3: true),
    darkTheme: ThemeData(colorSchemeSeed: const Color(0xFF2563EB), brightness: Brightness.dark, useMaterial3: true),
    home: JoinScreen(server: server),
  );
}

class JoinScreen extends StatefulWidget {
  const JoinScreen({super.key, this.server});
  final TokenServer? server;

  @override
  State<JoinScreen> createState() => _JoinScreenState();
}

class _JoinScreenState extends State<JoinScreen> {
  final _form = GlobalKey<FormState>();
  final _server = TextEditingController(text: defaultServer());
  final _name = TextEditingController();
  final _room = TextEditingController(text: 'demo');
  final _passcode = TextEditingController();
  bool _listener = false;
  bool _joining = false;
  String? _error;
  Map<String, List<String>> _fieldErrors = {};

  Future<void> _join() async {
    _fieldErrors = {};
    if (!_form.currentState!.validate()) return;
    setState(() {
      _joining = true;
      _error = null;
    });

    PiShiftRoom? room;
    try {
      final server = widget.server ?? TokenServer(Uri.parse(_server.text.trim()));
      final ticket = await server.join(
        name: _name.text.trim(),
        room: _room.text.trim(),
        listener: _listener,
        passcode: _passcode.text,
      );

      room = PiShiftRoom(apiUrl: ticket.apiUrl);
      final failed = <String>[];
      final sub = room.events.listen((e) {
        if (e is MediaFailed) failed.add(e.source);
      });
      await room.join(ticket.url, ticket.token, microphone: !_listener, camera: !_listener);
      await sub.cancel();

      if (!mounted) return;
      if (failed.isNotEmpty) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Joined without the ${failed.join(' and ')}')));
      }
      final joined = room;
      room = null; // the room screen owns it now
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => RoomScreen(room: joined, roomName: ticket.room),
        ),
      );
    } on TokenServerException catch (e) {
      setState(() {
        _error = e.message;
        _fieldErrors = e.fields;
      });
      _form.currentState!.validate();
    } catch (e) {
      setState(() => _error = 'Could not join the room: $e');
    } finally {
      await room?.dispose();
      if (mounted) setState(() => _joining = false);
    }
  }

  String? _serverError(String field) => _fieldErrors[field]?.first;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('PiShift Rooms')),
    body: SafeArea(
      child: Form(
        key: _form,
        autovalidateMode: AutovalidateMode.onUserInteraction,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            TextFormField(
              key: const Key('name'),
              controller: _name,
              onChanged: (_) => _fieldErrors.remove('name'),
              textInputAction: TextInputAction.next,
              decoration: const InputDecoration(labelText: 'Your name', border: OutlineInputBorder()),
              validator: (v) => (v ?? '').trim().isEmpty ? 'Type your name.' : _serverError('name'),
            ),
            const SizedBox(height: 12),
            TextFormField(
              key: const Key('room'),
              controller: _room,
              onChanged: (_) => _fieldErrors.remove('room'),
              textInputAction: TextInputAction.next,
              decoration: const InputDecoration(
                labelText: 'Room',
                helperText: 'Everyone who types the same room meets there.',
                border: OutlineInputBorder(),
              ),
              validator: (v) => (v ?? '').trim().isEmpty ? 'Type a room name.' : _serverError('room'),
            ),
            const SizedBox(height: 12),
            TextFormField(
              key: const Key('passcode'),
              controller: _passcode,
              obscureText: true,
              decoration: const InputDecoration(
                labelText: 'Passcode',
                helperText: 'Only if your server sets JOIN_PASSCODE.',
                border: OutlineInputBorder(),
              ),
            ),
            SwitchListTile(
              key: const Key('listener'),
              contentPadding: EdgeInsets.zero,
              title: const Text('Listen only'),
              subtitle: const Text('Join without microphone or camera.'),
              value: _listener,
              onChanged: (v) => setState(() => _listener = v),
            ),
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              title: const Text('Token server'),
              children: [
                TextFormField(
                  key: const Key('server'),
                  controller: _server,
                  keyboardType: TextInputType.url,
                  decoration: const InputDecoration(labelText: 'Server URL', border: OutlineInputBorder()),
                  validator: (v) => Uri.tryParse((v ?? '').trim())?.hasScheme ?? false ? null : 'Type a URL.',
                ),
                const SizedBox(height: 8),
              ],
            ),
            const SizedBox(height: 16),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text(
                  _error!,
                  key: const Key('error'),
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            FilledButton.icon(
              key: const Key('join'),
              onPressed: _joining ? null : _join,
              icon: _joining
                  ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.login),
              label: Text(_joining ? 'Joining…' : 'Join room'),
            ),
          ],
        ),
      ),
    ),
  );
}
