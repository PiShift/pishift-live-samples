import 'dart:async';

import 'package:flutter/material.dart';
import 'package:pishift_live/pishift_live.dart';

/// The room: everyone's video or avatar, who is talking, and the controls.
class RoomScreen extends StatefulWidget {
  const RoomScreen({super.key, required this.room, required this.roomName});
  final PiShiftRoom room;
  final String roomName;

  @override
  State<RoomScreen> createState() => _RoomScreenState();
}

class _RoomScreenState extends State<RoomScreen> {
  late List<LiveParticipant> _people = widget.room.currentParticipants;
  late LiveConnectionState _connection = widget.room.currentConnectionState;
  final List<StreamSubscription<Object?>> _subs = [];

  PiShiftRoom get room => widget.room;
  LiveParticipant? get _me => _people.where((p) => p.isLocal).firstOrNull;

  @override
  void initState() {
    super.initState();
    _subs
      ..add(room.participants.listen((p) => setState(() => _people = p)))
      ..add(room.connectionState.listen((c) => setState(() => _connection = c)))
      ..add(room.events.listen(_onEvent));
  }

  void _onEvent(LiveEvent event) {
    final message = switch (event) {
      ParticipantJoined(:final participant) => '${participant.displayName} joined',
      ParticipantLeft(:final participant) => '${participant.displayName} left',
      Reconnected(:final reconnects) => 'Reconnected ($reconnects)',
      Disconnected(:final reason) => 'Left the room: ${reason.name}',
      MediaFailed(:final source) => 'Could not start the $source',
      _ => null,
    };
    if (message != null && mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message), duration: const Duration(seconds: 2)));
    }
    if (event is Disconnected && event.reason != LiveDisconnectReason.left && mounted) Navigator.of(context).pop();
  }

  /// Runs a mic or camera change and says so when the device refuses.
  Future<void> _try(String what, Future<void> Function() change) async {
    try {
      await change();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not $what: $e')));
    }
  }

  Future<void> _leave() async {
    await room.leave();
    if (mounted) Navigator.of(context).pop();
  }

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    room.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final me = _me;
    return Scaffold(
      appBar: AppBar(
        title: Text('${widget.roomName} · ${_people.length} here'),
        automaticallyImplyLeading: false,
        bottom: _connection == LiveConnectionState.reconnecting
            ? PreferredSize(
                preferredSize: const Size.fromHeight(28),
                child: Container(
                  key: const Key('reconnecting'),
                  width: double.infinity,
                  color: Colors.amber.shade700,
                  padding: const EdgeInsets.all(4),
                  child: const Text('Reconnecting…', textAlign: TextAlign.center),
                ),
              )
            : null,
      ),
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, size) {
            final columns = size.maxWidth > 700 ? 3 : (_people.length > 1 ? 2 : 1);
            return GridView.builder(
              padding: const EdgeInsets.all(8),
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: columns,
                mainAxisSpacing: 8,
                crossAxisSpacing: 8,
                childAspectRatio: 3 / 4,
              ),
              itemCount: _people.length,
              itemBuilder: (_, i) => ParticipantTile(participant: _people[i]),
            );
          },
        ),
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              if (me?.canPublish ?? false) ...[
                _Control(
                  key: const Key('mic'),
                  icon: me?.microphoneEnabled ?? false ? Icons.mic : Icons.mic_off,
                  label: me?.microphoneEnabled ?? false ? 'Mute' : 'Unmute',
                  onPressed: () =>
                      _try('change the microphone', () => room.setMicrophone(!(me?.microphoneEnabled ?? false))),
                ),
                _Control(
                  key: const Key('camera'),
                  icon: me?.cameraEnabled ?? false ? Icons.videocam : Icons.videocam_off,
                  label: me?.cameraEnabled ?? false ? 'Stop video' : 'Start video',
                  onPressed: () => _try('change the camera', () => room.setCamera(!(me?.cameraEnabled ?? false))),
                ),
                _Control(
                  icon: Icons.cameraswitch,
                  label: 'Flip',
                  onPressed: () => _try('flip the camera', room.switchCamera),
                ),
              ],
              _Control(
                icon: room.speakerOn ? Icons.volume_up : Icons.phone_in_talk,
                label: room.speakerOn ? 'Speaker' : 'Earpiece',
                onPressed: () async {
                  await room.setSpeakerOn(!room.speakerOn);
                  setState(() {});
                },
              ),
              _Control(key: const Key('leave'), icon: Icons.call_end, label: 'Leave', danger: true, onPressed: _leave),
            ],
          ),
        ),
      ),
    );
  }
}

class _Control extends StatelessWidget {
  const _Control({super.key, required this.icon, required this.label, required this.onPressed, this.danger = false});
  final IconData icon;
  final String label;
  final VoidCallback onPressed;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton.filledTonal(
          tooltip: label,
          onPressed: onPressed,
          icon: Icon(icon),
          style: danger ? IconButton.styleFrom(backgroundColor: scheme.error, foregroundColor: scheme.onError) : null,
        ),
        Text(label, style: Theme.of(context).textTheme.labelSmall),
      ],
    );
  }
}

class ParticipantTile extends StatelessWidget {
  const ParticipantTile({super.key, required this.participant});
  final LiveParticipant participant;

  @override
  Widget build(BuildContext context) {
    final p = participant;
    final scheme = Theme.of(context).colorScheme;
    final track = p.screenShareTrack ?? p.cameraTrack;

    return AnimatedContainer(
      duration: const Duration(milliseconds: 150),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: p.isSpeaking ? scheme.primary : Colors.transparent, width: 3),
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (track != null)
            VideoTrackRenderer(track, fit: VideoViewFit.cover)
          else
            Center(
              child: CircleAvatar(
                radius: 32,
                child: Text(p.displayName.characters.first.toUpperCase(), style: const TextStyle(fontSize: 28)),
              ),
            ),
          Positioned(
            left: 8,
            right: 8,
            bottom: 8,
            child: Row(
              children: [
                Icon(
                  p.microphoneEnabled ? Icons.mic : Icons.mic_off,
                  size: 16,
                  color: p.microphoneEnabled ? null : scheme.error,
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: Text(
                    '${p.displayName}${p.isLocal ? ' (you)' : ''}${p.role != null ? ' · ${p.role}' : ''}',
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w600, shadows: [Shadow(blurRadius: 4)]),
                  ),
                ),
                _QualityDot(p.connectionQuality),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _QualityDot extends StatelessWidget {
  const _QualityDot(this.quality);
  final LiveConnectionQuality quality;

  @override
  Widget build(BuildContext context) {
    final color = switch (quality) {
      LiveConnectionQuality.excellent || LiveConnectionQuality.good => Colors.green,
      LiveConnectionQuality.poor => Colors.orange,
      LiveConnectionQuality.lost => Colors.red,
      LiveConnectionQuality.unknown => Colors.grey,
    };
    return Tooltip(
      message: 'Connection: ${quality.name}',
      child: Icon(Icons.circle, size: 10, color: color),
    );
  }
}
