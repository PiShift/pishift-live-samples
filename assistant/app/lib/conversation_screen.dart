import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:pishift_live/pishift_live.dart';

/// Joins the conversation with the microphone on and shows it until someone hangs up.
Future<void> openConversation(BuildContext context, {required PiShiftRoom room, required bool isCustomer}) async {
  await Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => ConversationScreen(room: room, isCustomer: isCustomer),
    ),
  );
}

/// One conversation: with the assistant first, then with a colleague.
class ConversationScreen extends StatefulWidget {
  const ConversationScreen({super.key, required this.room, required this.isCustomer});
  final PiShiftRoom room;
  final bool isCustomer;

  @override
  State<ConversationScreen> createState() => _ConversationScreenState();
}

class _ConversationScreenState extends State<ConversationScreen> {
  final List<StreamSubscription<Object?>> _subs = [];

  /// The assistant asked for a person.
  bool _handedOver = false;

  /// The microphone could not start: joining asked for it, so being muted now means no permission.
  late bool _noMicrophone = room.localParticipant?.isMuted ?? true;

  PiShiftRoom get room => widget.room;

  @override
  void initState() {
    super.initState();
    _subs
      ..add(room.participants.listen((_) => setState(() => _noMicrophone &= room.localParticipant?.isMuted ?? true)))
      ..add(room.events.listen(_onEvent));
  }

  void _onEvent(LiveEvent event) {
    if (!mounted) return;
    // Your backend sends this when it hears agent.handover; people's messages have a fromIdentity.
    if (event is DataReceived && event.topic == 'support' && event.fromIdentity == null) {
      final Object? message = jsonDecode(utf8.decode(event.data));
      if (message is Map && message['type'] == 'handover') setState(() => _handedOver = true);
    }
    if (event is Disconnected && event.reason != LiveDisconnectReason.left) Navigator.of(context).pop();
  }

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    room.dispose();
    super.dispose();
  }

  /// Who the person is talking to, when it isn't the assistant.
  String? get _line {
    final other = room.currentParticipants.where((p) => !p.isLocal && !p.isAgent).firstOrNull;
    if (other != null) return 'Talking to ${other.displayName}';
    if (_handedOver) return 'A colleague is coming. Please stay on the line.';
    if (!widget.isCustomer) return 'The customer has left.';
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final theme = PiShiftKitTheme.of(context);
    final muted = room.localParticipant?.isMuted ?? true;
    final line = _line;

    return KitScaffold(
      theme: theme,
      child: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: line != null
                  ? Text(line, key: const Key('line'), style: theme.labelStyle, textAlign: TextAlign.center)
                  : PiShiftAgentStatus(room: room),
            ),
            if (_noMicrophone)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Text(
                  'Your microphone is off. Allow it in Settings to talk.',
                  key: const Key('no-microphone'),
                  style: theme.labelStyle,
                  textAlign: TextAlign.center,
                ),
              ),
            Expanded(child: PiShiftCaptions(room: room)),
            KitControlBar(
              children: [
                KitControl(
                  key: const Key('mic'),
                  icon: muted ? Icons.mic_off : Icons.mic,
                  label: muted ? 'Unmute' : 'Mute',
                  active: muted,
                  theme: theme,
                  onPressed: () => room.setMicrophone(muted),
                ),
                KitControl(
                  key: const Key('hang-up'),
                  icon: Icons.call_end,
                  label: 'Hang up',
                  danger: true,
                  theme: theme,
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
