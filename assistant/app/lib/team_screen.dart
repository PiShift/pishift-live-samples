import 'dart:async';

import 'package:flutter/material.dart';
import 'package:pishift_live/pishift_live.dart';

import 'conversation_screen.dart';
import 'support_server.dart';

/// For your colleagues: the customers the assistant handed over.
class TeamScreen extends StatefulWidget {
  const TeamScreen({super.key, required this.server, required this.name, required this.teamCode});
  final SupportServer server;
  final String name;
  final String teamCode;

  @override
  State<TeamScreen> createState() => _TeamScreenState();
}

class _TeamScreenState extends State<TeamScreen> {
  List<WaitingCustomer>? _waiting;
  String? _error;
  String? _joining;
  late final Timer _timer;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
    // A real app sends its team a push instead of asking every few seconds.
    _timer = Timer.periodic(const Duration(seconds: 3), (_) => unawaited(_load()));
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final waiting = await widget.server.waiting(widget.teamCode);
      if (mounted) {
        setState(() {
          _waiting = waiting;
          _error = null;
        });
      }
    } on SupportServerException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _take(WaitingCustomer customer) async {
    setState(() => _joining = customer.room);
    try {
      final ticket = await widget.server.takeOver(customer.room, widget.name, widget.teamCode);
      final room = PiShiftRoom(apiUrl: ticket.apiUrl);
      await room.join(ticket.url, ticket.token, microphone: true);
      if (!mounted) return room.dispose();
      await openConversation(context, room: room, isCustomer: false);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    } finally {
      if (mounted) setState(() => _joining = null);
      unawaited(_load());
    }
  }

  @override
  Widget build(BuildContext context) {
    final waiting = _waiting;
    return Scaffold(
      appBar: AppBar(title: const Text('Waiting for a person')),
      body: SafeArea(
        child: _error != null
            ? _Message(_error!)
            : waiting == null
            ? const Center(child: CircularProgressIndicator())
            : waiting.isEmpty
            ? const _Message('Nobody is waiting. Customers appear here when the assistant hands them over.')
            : ListView.separated(
                padding: const EdgeInsets.all(16),
                itemCount: waiting.length,
                separatorBuilder: (_, _) => const SizedBox(height: 12),
                itemBuilder: (context, i) => _CustomerCard(
                  customer: waiting[i],
                  joining: _joining == waiting[i].room,
                  onTake: _joining == null ? () => _take(waiting[i]) : null,
                ),
              ),
      ),
    );
  }
}

class _Message extends StatelessWidget {
  const _Message(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Text(text, textAlign: TextAlign.center),
    ),
  );
}

class _CustomerCard extends StatelessWidget {
  const _CustomerCard({required this.customer, required this.joining, required this.onTake});
  final WaitingCustomer customer;
  final bool joining;
  final VoidCallback? onTake;

  @override
  Widget build(BuildContext context) => Card(
    margin: EdgeInsets.zero,
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(customer.customer, style: Theme.of(context).textTheme.titleMedium),
          // The summary says more than the reason, once it is there.
          if (customer.summary ?? customer.reason case final text?) ...[
            const SizedBox(height: 8),
            Text(text, textDirection: _isArabic(text) ? TextDirection.rtl : TextDirection.ltr),
          ],
          const SizedBox(height: 12),
          FilledButton(onPressed: onTake, child: Text(joining ? 'Joining…' : 'Take over')),
        ],
      ),
    ),
  );
}

bool _isArabic(String text) => RegExp(r'^[^\p{L}]*[\u0600-\u06FF]', unicode: true).hasMatch(text);
