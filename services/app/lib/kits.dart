import 'dart:async';

import 'package:flutter/material.dart';
import 'package:pishift_live/pishift_live.dart';

import 'sample_server.dart';

/// Shows a message at the bottom of the screen.
void say(BuildContext context, String message) =>
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(message)));

/// The host's buttons, each sent to the sample server with the host key.
///
/// A refusal shows the server's message, then is thrown on so the kit knows
/// the button did not work.
class HostServer {
  HostServer(this.server, this.hostKey, this.messenger);

  final SampleServer server;
  final String hostKey;
  final ScaffoldMessengerState messenger;

  Future<void> call(String path, [Map<String, Object?> body = const {}]) async {
    try {
      await server.host(path, hostKey, body);
    } on SampleServerException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
      rethrow;
    }
  }

  PiShiftLiveHostActions live(String id) => PiShiftLiveHostActions(
    onBringUp: (identity) => call('/stage/live_$id/bring', {'identity': identity}),
    onInvite: (identity) => call('/stage/live_$id/invite', {'identity': identity}),
    onSendBack: (identity) => call('/stage/live_$id/send-back', {'identity': identity}),
    onLowerHand: (identity) => call('/stage/live_$id/lower-hand', {'identity': identity}),
    onEnd: () => call('/lives/$id/end'),
  );

  PiShiftAudioRoomHostActions audioRoom(String id) => PiShiftAudioRoomHostActions(
    onBringUp: (identity, seat) => call('/stage/audio_$id/bring', {'identity': identity, 'seat': ?seat}),
    onInvite: (identity, seat) => call('/stage/audio_$id/invite', {'identity': identity, 'seat': ?seat}),
    onSendBack: (identity) => call('/stage/audio_$id/send-back', {'identity': identity}),
    onLowerHand: (identity) => call('/stage/audio_$id/lower-hand', {'identity': identity}),
    onLockSeat: (seat, locked) => call('/stage/audio_$id/${locked ? 'lock' : 'unlock'}', {'seat': seat}),
    onMute: (identity) => call('/audio-rooms/$id/mute', {'identity': identity}),
  );

  PiShiftMeetingHostActions meeting(String id) => PiShiftMeetingHostActions(
    onAdmit: (identity) => call('/meetings/$id/admit', {'identity': identity}),
    onDeny: (identity) => call('/meetings/$id/deny', {'identity': identity}),
    onMute: (identity) => call('/meetings/$id/mute', {'identity': identity}),
    onRemove: (identity) => call('/meetings/$id/remove', {'identity': identity}),
    onMuteAll: () => call('/meetings/$id/mute-all'),
    onEnd: () => call('/meetings/$id/end'),
  );

  /// Who waits in the meeting's lobby: asked of the server now and every 3 seconds,
  /// until the meeting screen stops listening.
  Stream<List<MeetingGuest>> waiting(String meetingId) async* {
    String? lastError;
    while (true) {
      try {
        yield await server.waiting(meetingId, hostKey);
        lastError = null;
      } on SampleServerException catch (e) {
        // Say it once, not every 3 seconds.
        if (e.message != lastError) messenger.showSnackBar(SnackBar(content: Text(e.message)));
        lastError = e.message;
      }
      await Future<void>.delayed(const Duration(seconds: 3));
    }
  }
}

/// Joins a live or an audio room with [opened]'s `join` and shows its kit
/// until the person leaves. [hostKey] wires the host's buttons.
Future<void> openStage(BuildContext context, SampleServer server, Opened opened, {String? hostKey}) async {
  final join = opened.join!;
  final listing = opened.listing;
  final isLive = listing.service == Service.live;
  final speaks = join.role == 'host';

  final room = PiShiftRoom(apiUrl: join.apiUrl);
  try {
    await room.join(join.url, join.token, microphone: speaks, camera: speaks && isLive);
  } catch (_) {
    await room.dispose();
    rethrow;
  }
  final stage = PiShiftStage(room: room, token: join.token, apiUrl: join.apiUrl);
  if (!context.mounted) {
    await stage.dispose();
    await room.dispose();
    return;
  }

  final host = hostKey == null ? null : HostServer(server, hostKey, ScaffoldMessenger.of(context));
  await Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (context) {
        void leave() => Navigator.of(context).maybePop();
        return Scaffold(
          body: isLive
              ? PiShiftLiveScreen(
                  room: room,
                  stage: stage,
                  title: listing.title,
                  onLeave: leave,
                  hostActions: host?.live(listing.id) ?? const PiShiftLiveHostActions(),
                )
              : PiShiftAudioRoomScreen(
                  room: room,
                  stage: stage,
                  title: listing.title,
                  onLeave: leave,
                  hostActions: host?.audioRoom(listing.id) ?? const PiShiftAudioRoomHostActions(),
                ),
        );
      },
    ),
  );
  await stage.dispose();
  await room.dispose();
}

/// The meeting kit: pre-join (camera preview, microphone, camera, name),
/// then the meeting, lobby included. With [hostKey] you join as its host,
/// see the lobby and get the host's buttons.
Future<void> openMeeting(
  BuildContext context,
  SampleServer server,
  Listing meeting, {
  required String name,
  String? hostKey,
}) async {
  var passcode = '';
  if (hostKey == null && meeting.hasPasscode) {
    final typed = await askPasscode(context);
    if (typed == null) return;
    passcode = typed;
  }
  if (!context.mounted) return;

  final navigator = Navigator.of(context);
  final messenger = ScaffoldMessenger.of(context);
  final host = hostKey == null ? null : HostServer(server, hostKey, messenger);

  await navigator.push(
    MaterialPageRoute<void>(
      builder: (context) => Scaffold(
        body: PiShiftMeetingPreJoin(
          title: meeting.title,
          initialName: name,
          onJoin: (choices) async {
            final Join join;
            try {
              final opened = await server.join(
                Service.meeting,
                meeting.id,
                name: choices.name,
                passcode: passcode,
                hostKey: hostKey,
              );
              join = opened.join!;
            } on SampleServerException catch (e) {
              messenger.showSnackBar(SnackBar(content: Text(e.message)));
              rethrow;
            }

            final room = PiShiftRoom(apiUrl: join.apiUrl);
            // In the lobby nothing can be published yet: the kit turns them on once admitted.
            final inLobby = join.role == 'waiting';
            try {
              await room.join(
                join.url,
                join.token,
                microphone: choices.microphone && !inLobby,
                camera: choices.camera && !inLobby,
              );
            } catch (_) {
              await room.dispose();
              rethrow;
            }

            unawaited(
              navigator
                  .pushReplacement(
                    MaterialPageRoute<void>(
                      builder: (context) => Scaffold(
                        body: PiShiftMeetingScreen(
                          room: room,
                          title: meeting.title,
                          startMicrophone: choices.microphone,
                          startCamera: choices.camera,
                          waiting: host?.waiting(meeting.id),
                          hostActions: host?.meeting(meeting.id) ?? const PiShiftMeetingHostActions(),
                          onLeave: () => navigator.maybePop(),
                        ),
                      ),
                    ),
                  )
                  .then((_) => room.dispose()),
            );
          },
        ),
      ),
    ),
  );
}

/// Asks for a meeting's passcode; null when cancelled.
Future<String?> askPasscode(BuildContext context) {
  final passcode = TextEditingController();
  return showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('This meeting has a passcode'),
      content: TextField(
        key: const Key('meeting_passcode'),
        controller: passcode,
        autofocus: true,
        obscureText: true,
        decoration: const InputDecoration(labelText: 'Passcode'),
        onSubmitted: (value) => Navigator.of(context).pop(value),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.of(context).pop(passcode.text), child: const Text('Continue')),
      ],
    ),
  );
}
