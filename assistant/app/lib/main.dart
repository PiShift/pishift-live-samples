import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:pishift_live/pishift_live.dart';

import 'conversation_screen.dart';
import 'support_server.dart';
import 'team_screen.dart';

/// PiShift Live support assistant sample.
///
/// A customer talks to a voice assistant; when it hands over, a colleague
/// takes the conversation from the team screen. Point it at your server with
///   flutter run --dart-define=SAMPLE_SERVER=http://192.168.1.20:8092
void main() => runApp(const AssistantSampleApp());

const _serverFromBuild = String.fromEnvironment('SAMPLE_SERVER');

/// The computer running the server, as seen from a simulator (localhost) or an Android emulator.
Uri defaultServer() => Uri.parse(
  _serverFromBuild.isNotEmpty ? _serverFromBuild : 'http://${Platform.isAndroid ? '10.0.2.2' : 'localhost'}:8092',
);

class AssistantSampleApp extends StatelessWidget {
  const AssistantSampleApp({super.key, this.server});

  /// For tests.
  final SupportServer? server;

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'PiShift Assistant',
    debugShowCheckedModeBanner: false,
    theme: ThemeData(colorSchemeSeed: const Color(0xFF2563EB)),
    darkTheme: ThemeData(colorSchemeSeed: const Color(0xFF2563EB), brightness: Brightness.dark),
    home: HomeScreen(server: server ?? SupportServer(defaultServer())),
  );
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, required this.server});
  final SupportServer server;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _teamCode = TextEditingController();
  bool _joining = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _teamCode.dispose();
    super.dispose();
  }

  Future<void> _talk() async {
    if (!_form.currentState!.validate()) return;
    setState(() {
      _joining = true;
      _error = null;
    });
    try {
      final ticket = await widget.server.talkToSupport(_name.text.trim());
      final room = PiShiftRoom(apiUrl: ticket.apiUrl);
      await room.join(ticket.url, ticket.token, microphone: true);
      if (!mounted) return room.dispose();
      await openConversation(context, room: room, isCustomer: true);
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _joining = false);
    }
  }

  void _openTeam() {
    if (!_form.currentState!.validate()) return;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => TeamScreen(server: widget.server, name: _name.text.trim(), teamCode: _teamCode.text),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Support')),
    body: SafeArea(
      child: Form(
        key: _form,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            TextFormField(
              key: const Key('name'),
              controller: _name,
              autocorrect: false,
              decoration: const InputDecoration(
                labelText: 'Your name',
                helperText: 'amina has order 4512, yacine has order 4513.',
                border: OutlineInputBorder(),
              ),
              validator: (v) =>
                  RegExp(r'^[A-Za-z0-9]{1,30}$').hasMatch((v ?? '').trim()) ? null : 'Letters and digits only.',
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
              key: const Key('talk'),
              onPressed: _joining ? null : _talk,
              icon: const Icon(Icons.support_agent),
              label: Text(_joining ? 'Connecting…' : 'Talk to support'),
            ),
            const SizedBox(height: 8),
            Text(
              'An assistant answers. The conversation is written down.',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 24),
            ExpansionTile(
              key: const Key('team'),
              tilePadding: EdgeInsets.zero,
              shape: const Border(),
              title: const Text('I work here'),
              children: [
                const SizedBox(height: 8),
                TextFormField(
                  key: const Key('code'),
                  controller: _teamCode,
                  obscureText: true,
                  decoration: const InputDecoration(labelText: 'Team code', border: OutlineInputBorder()),
                ),
                const SizedBox(height: 12),
                OutlinedButton(
                  key: const Key('open-team'),
                  onPressed: _openTeam,
                  child: const Text('See who is waiting'),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
  );
}
