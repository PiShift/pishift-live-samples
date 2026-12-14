import 'dart:io' show Platform;

import 'package:flutter/material.dart';

import 'kits.dart';
import 'sample_server.dart';
import 'service_screen.dart';

/// PiShift Live services sample: live streaming, audio rooms and meetings.
///
/// The sample's server (services/server) holds the API key: it starts lives,
/// opens audio rooms, schedules meetings and hands out the ways in. The app
/// shows them with the pishift_live UI kits. Point it at your server with
///   flutter run --dart-define=SAMPLE_SERVER=http://192.168.1.20:8080
void main() => runApp(const ServicesSampleApp());

const _serverFromBuild = String.fromEnvironment('SAMPLE_SERVER');

/// The server to use when none was given at build time: the Mac running it,
/// as seen from a simulator (localhost) or an Android emulator.
String defaultServer() {
  if (_serverFromBuild.isNotEmpty) return _serverFromBuild;
  return Platform.isAndroid ? 'http://10.0.2.2:8080' : 'http://localhost:8080';
}

class ServicesSampleApp extends StatelessWidget {
  const ServicesSampleApp({super.key, this.serverFor});

  /// For tests: the server client for a typed URL.
  final SampleServer Function(Uri url)? serverFor;

  @override
  Widget build(BuildContext context) {
    const seed = Color(0xFF2563EB);
    return MaterialApp(
      title: 'PiShift Services',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(colorSchemeSeed: seed, useMaterial3: true),
      darkTheme: ThemeData(colorSchemeSeed: seed, brightness: Brightness.dark, useMaterial3: true),
      home: HomeScreen(serverFor: serverFor),
    );
  }
}

/// Your name, the three services, and the token server.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, this.serverFor});
  final SampleServer Function(Uri url)? serverFor;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final _name = TextEditingController();
  final _server = TextEditingController(text: defaultServer());

  /// The host keys of what you started, by service and id. Kept in memory
  /// only: they are how the server knows you are the host.
  final _hostKeys = <String, String>{};

  void _open(Service service) {
    final url = Uri.tryParse(_server.text.trim());
    if (url == null || !url.hasScheme) {
      say(context, 'Type the server\'s URL under Token server.');
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ServiceScreen(
          service: service,
          server: widget.serverFor?.call(url) ?? SampleServer(url),
          name: _name.text.trim(),
          hostKeys: _hostKeys,
        ),
      ),
    );
  }

  @override
  void dispose() {
    _name.dispose();
    _server.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('PiShift Services')),
    body: SafeArea(
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          TextField(
            key: const Key('your_name'),
            controller: _name,
            textInputAction: TextInputAction.done,
            decoration: const InputDecoration(
              labelText: 'Your name',
              helperText: 'What the others see when you join.',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 16),
          for (final service in Service.values)
            Card(
              child: ListTile(
                key: Key('service_${service.name}'),
                leading: Icon(switch (service) {
                  Service.live => Icons.live_tv,
                  Service.audioRoom => Icons.graphic_eq,
                  Service.meeting => Icons.groups,
                }),
                title: Text(service.label),
                subtitle: Text(switch (service) {
                  Service.live => 'Go live on camera; viewers chat and ask to join you.',
                  Service.audioRoom => 'Speakers on seats, listeners who raise a hand.',
                  Service.meeting => 'Scheduled video meetings with a lobby and a passcode.',
                }),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => _open(service),
              ),
            ),
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            title: const Text('Token server'),
            children: [
              TextField(
                key: const Key('server'),
                controller: _server,
                keyboardType: TextInputType.url,
                decoration: const InputDecoration(labelText: 'Server URL', border: OutlineInputBorder()),
              ),
              const SizedBox(height: 8),
            ],
          ),
        ],
      ),
    ),
  );
}
