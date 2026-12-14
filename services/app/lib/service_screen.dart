import 'package:flutter/material.dart';

import 'kits.dart';
import 'sample_server.dart';

/// The open lives, audio rooms or meetings, a button to start a new one, and
/// for what you host, a button to end it.
class ServiceScreen extends StatefulWidget {
  const ServiceScreen({
    super.key,
    required this.service,
    required this.server,
    required this.name,
    required this.hostKeys,
  });

  final Service service;
  final SampleServer server;
  final String name;

  /// Host keys by `service:id`, shared with the home screen.
  final Map<String, String> hostKeys;

  @override
  State<ServiceScreen> createState() => _ServiceScreenState();
}

class _ServiceScreenState extends State<ServiceScreen> {
  List<Listing>? _listings;
  String? _error;
  bool _busy = false;

  Service get service => widget.service;
  SampleServer get server => widget.server;

  String? _hostKey(Listing listing) => widget.hostKeys['${service.name}:${listing.id}'];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final listings = await server.list(service);
      if (!mounted) return;
      setState(() {
        _listings = listings;
        _error = null;
      });
    } on SampleServerException catch (e) {
      if (!mounted) return;
      setState(() => _error = e.message);
      say(context, e.message);
    }
  }

  /// Runs one step at a time, says what went wrong, and lists again afterwards.
  Future<void> _run(Future<void> Function() step) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await step();
    } on SampleServerException catch (e) {
      if (mounted) say(context, e.message);
    } catch (e) {
      if (mounted) say(context, 'Could not join: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    await _load();
  }

  Future<void> _create() => _run(() async {
    final opened = await Navigator.of(context).push<Opened>(
      MaterialPageRoute(
        builder: (_) => CreateScreen(service: service, server: server, name: widget.name),
      ),
    );
    if (opened == null || !mounted) return;
    final hostKey = opened.hostKey;
    if (hostKey != null) widget.hostKeys['${service.name}:${opened.listing.id}'] = hostKey;

    if (service == Service.meeting) {
      // Scheduling gives no way in: the host joins like everyone, with the host key.
      final name = widget.name.isEmpty ? opened.listing.host : widget.name;
      await openMeeting(context, server, opened.listing, name: name, hostKey: hostKey);
    } else {
      await openStage(context, server, opened, hostKey: hostKey);
    }
  });

  Future<void> _join(Listing listing) => _run(() async {
    if (service == Service.meeting) {
      await openMeeting(context, server, listing, name: widget.name, hostKey: _hostKey(listing));
      return;
    }
    if (widget.name.isEmpty) {
      say(context, 'Type your name on the first screen.');
      return;
    }
    final opened = await server.join(service, listing.id, name: widget.name);
    if (mounted) await openStage(context, server, opened);
  });

  Future<void> _end(Listing listing, String hostKey) => _run(() async {
    final (path, verb) = switch (service) {
      Service.live => ('/lives/${listing.id}/end', 'End the live'),
      Service.audioRoom => ('/audio-rooms/${listing.id}/close', 'Close the room'),
      Service.meeting => ('/meetings/${listing.id}/end', 'End the meeting'),
    };
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('$verb?'),
        content: Text('“${listing.title}” ends for everyone in it.'),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.of(context).pop(true), child: Text(verb)),
        ],
      ),
    );
    if (sure != true) return;
    await server.host(path, hostKey);
    widget.hostKeys.remove('${service.name}:${listing.id}');
  });

  @override
  Widget build(BuildContext context) {
    final listings = _listings;
    return Scaffold(
      appBar: AppBar(
        title: Text(service.label),
        actions: [IconButton(tooltip: 'Refresh', onPressed: _load, icon: const Icon(Icons.refresh))],
        bottom: _busy ? const PreferredSize(preferredSize: Size.fromHeight(4), child: LinearProgressIndicator()) : null,
      ),
      floatingActionButton: FloatingActionButton.extended(
        key: const Key('create'),
        onPressed: _busy ? null : _create,
        icon: const Icon(Icons.add),
        label: Text(switch (service) {
          Service.live => 'Go live',
          Service.audioRoom => 'Open a room',
          Service.meeting => 'Schedule',
        }),
      ),
      body: RefreshIndicator(
        onRefresh: _load,
        child: listings == null
            ? ListView(
                children: [
                  Padding(
                    padding: const EdgeInsets.all(32),
                    child: Center(child: _error == null ? const CircularProgressIndicator() : Text(_error!)),
                  ),
                ],
              )
            : listings.isEmpty
            ? ListView(
                children: [
                  Padding(
                    padding: const EdgeInsets.all(32),
                    child: Text(switch (service) {
                      Service.live => 'Nobody is live. Go live, and others see you here.',
                      Service.audioRoom => 'No audio rooms are open. Open one, and others see it here.',
                      Service.meeting => 'No meetings are scheduled. Schedule one, and others see it here.',
                    }, textAlign: TextAlign.center),
                  ),
                ],
              )
            : ListView.separated(
                padding: const EdgeInsets.only(bottom: 88),
                itemCount: listings.length,
                separatorBuilder: (_, _) => const Divider(height: 1),
                itemBuilder: (context, i) {
                  final listing = listings[i];
                  final hostKey = _hostKey(listing);
                  return ListTile(
                    key: Key('listing_${listing.id}'),
                    title: Text(listing.title),
                    subtitle: Text(hostKey == null ? listing.summary : 'You host · ${listing.summary}'),
                    onTap: _busy ? null : () => _join(listing),
                    trailing: hostKey == null
                        ? const Icon(Icons.login)
                        : IconButton(
                            tooltip: service == Service.audioRoom ? 'Close' : 'End',
                            icon: const Icon(Icons.stop_circle_outlined),
                            onPressed: _busy ? null : () => _end(listing, hostKey),
                          ),
                  );
                },
              ),
      ),
    );
  }
}

/// The form to start a live, open an audio room or schedule a meeting.
/// Pops with what the server answered.
class CreateScreen extends StatefulWidget {
  const CreateScreen({super.key, required this.service, required this.server, required this.name});

  final Service service;
  final SampleServer server;
  final String name;

  @override
  State<CreateScreen> createState() => _CreateScreenState();
}

class _CreateScreenState extends State<CreateScreen> {
  final _form = GlobalKey<FormState>();
  late final _name = TextEditingController(text: widget.name);
  final _title = TextEditingController();
  final _seats = TextEditingController(text: '6');
  final _startsIn = TextEditingController(text: '0');
  final _duration = TextEditingController(text: '60');
  final _passcode = TextEditingController();
  bool _lobby = true;
  bool _sending = false;

  Service get service => widget.service;

  String get _action => switch (service) {
    Service.live => 'Go live',
    Service.audioRoom => 'Open the room',
    Service.meeting => 'Schedule the meeting',
  };

  Future<void> _submit() async {
    if (!_form.currentState!.validate()) return;
    setState(() => _sending = true);
    try {
      final opened = await widget.server.create(service, {
        'name': _name.text.trim(),
        'title': _title.text.trim(),
        if (service == Service.audioRoom) 'seats': int.parse(_seats.text.trim()),
        if (service == Service.meeting) ...{
          'starts_in_minutes': int.parse(_startsIn.text.trim()),
          'duration_minutes': int.parse(_duration.text.trim()),
          'lobby': _lobby,
          'passcode': _passcode.text,
        },
      });
      if (mounted) Navigator.of(context).pop(opened);
    } on SampleServerException catch (e) {
      if (mounted) say(context, e.message);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  /// A whole number from [min] to [max].
  FormFieldValidator<String> _number(int min, int max) => (value) {
    final n = int.tryParse((value ?? '').trim());
    return n == null || n < min || n > max ? 'Type a number from $min to $max.' : null;
  };

  Widget _field(String key, TextEditingController controller, String label, {String? helper, int? min, int? max}) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: TextFormField(
          key: Key(key),
          controller: controller,
          keyboardType: min != null ? TextInputType.number : null,
          decoration: InputDecoration(labelText: label, helperText: helper, border: const OutlineInputBorder()),
          validator: min != null ? _number(min, max!) : null,
        ),
      );

  @override
  void dispose() {
    for (final c in [_name, _title, _seats, _startsIn, _duration, _passcode]) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(_action)),
    body: SafeArea(
      child: Form(
        key: _form,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: TextFormField(
                key: const Key('name'),
                controller: _name,
                decoration: const InputDecoration(labelText: 'Your name', border: OutlineInputBorder()),
                validator: (v) => (v ?? '').trim().isEmpty ? 'Type your name.' : null,
              ),
            ),
            _field('title', _title, 'Title', helper: 'What the others see in the list.'),
            if (service == Service.audioRoom)
              _field('seats', _seats, 'Seats', helper: 'Speakers besides you.', min: 1, max: 50),
            if (service == Service.meeting) ...[
              _field('starts_in', _startsIn, 'Starts in (minutes)', helper: '0 starts it now.', min: 0, max: 43200),
              _field('duration', _duration, 'Duration (minutes)', min: 5, max: 1440),
              SwitchListTile(
                key: const Key('lobby'),
                contentPadding: EdgeInsets.zero,
                title: const Text('Lobby'),
                subtitle: const Text('You let each person in.'),
                value: _lobby,
                onChanged: (v) => setState(() => _lobby = v),
              ),
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: TextFormField(
                  key: const Key('passcode'),
                  controller: _passcode,
                  decoration: const InputDecoration(
                    labelText: 'Passcode',
                    helperText: 'Optional. Guests type it to join.',
                    border: OutlineInputBorder(),
                  ),
                ),
              ),
            ],
            const SizedBox(height: 4),
            FilledButton(
              key: const Key('submit'),
              onPressed: _sending ? null : _submit,
              child: Text(_sending ? 'Sending…' : _action),
            ),
          ],
        ),
      ),
    ),
  );
}
