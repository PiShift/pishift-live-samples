import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:pishift_live/pishift_live.dart';

import 'session.dart';

/// Call someone, and show every call (placed or answered) on the SDK's call screen.
class HomeScreen extends StatefulWidget {
  const HomeScreen({
    super.key,
    required this.session,
    required this.onSignOut,
    this.requestPermissions = PiShiftCalls.requestPermissions,
    this.ios,
  });

  final Session session;
  final Future<void> Function() onSignOut;

  /// Asks for the microphone (and camera): replaced in tests.
  final Future<bool> Function({bool camera}) requestPermissions;

  /// Defaults to the platform; set in tests.
  final bool? ios;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  static final _identityPattern = RegExp(r'^[A-Za-z0-9_.:@-]{1,128}$');

  final _form = GlobalKey<FormState>();
  final _callee = TextEditingController();
  final _subscriptions = <StreamSubscription<Object>>[];
  bool _calling = false;
  bool _inCall = false;

  @override
  void initState() {
    super.initState();
    final calls = widget.session.calls;
    _subscriptions
      ..add(calls.calls.listen(_show))
      ..add(calls.errors.listen((e) => _message('Call failed: $e')));
    // A call answered while the app was closed is already going.
    final current = calls.current;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (current != null) {
        _show(current);
      } else {
        // Ask now, while the app is on screen: a call answered on the lock
        // screen cannot show the microphone prompt.
        unawaited(widget.requestPermissions(camera: true));
      }
    });
  }

  @override
  void dispose() {
    for (final s in _subscriptions) {
      unawaited(s.cancel());
    }
    _callee.dispose();
    super.dispose();
  }

  void _show(PiShiftCall call) {
    if (!mounted || _inCall) return;
    _inCall = true;
    unawaited(
      Navigator.of(context)
          .push(
            MaterialPageRoute<void>(
              fullscreenDialog: true,
              builder: (context) => PiShiftCallScreen(call: call, onClose: () => Navigator.of(context).pop()),
            ),
          )
          .whenComplete(() => _inCall = false),
    );
  }

  Future<void> _call({required bool video}) async {
    if (!_form.currentState!.validate()) return;
    final callee = _callee.text.trim();
    if (callee == widget.session.identity) {
      _message("That's you: call the id signed in on the other phone.");
      return;
    }
    setState(() => _calling = true);
    if (!await widget.requestPermissions(camera: video)) {
      _message('Allow the microphone for PiShift Calls in Settings to make calls.');
      if (mounted) setState(() => _calling = false);
      return;
    }
    try {
      await widget.session.call(callee, video: video);
    } catch (e) {
      _message(e.toString());
    } finally {
      if (mounted) setState(() => _calling = false);
    }
  }

  void _message(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final session = widget.session;
    return Scaffold(
      appBar: AppBar(
        title: const Text('PiShift Calls'),
        actions: [TextButton(onPressed: widget.onSignOut, child: const Text('Sign out'))],
      ),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Form(
                key: _form,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text('Signed in as', style: theme.textTheme.labelLarge),
                    Text(
                      session.name == session.identity ? session.identity : '${session.name} (${session.identity})',
                      style: theme.textTheme.headlineSmall,
                    ),
                    const SizedBox(height: 16),
                    _PushStatus(pushes: session.pushes, ios: widget.ios ?? Platform.isIOS),
                    const SizedBox(height: 32),
                    TextFormField(
                      controller: _callee,
                      decoration: const InputDecoration(
                        labelText: 'Call',
                        hintText: 'yacine',
                        helperText: 'The id signed in on the other phone.',
                        border: OutlineInputBorder(),
                      ),
                      autocorrect: false,
                      textInputAction: TextInputAction.done,
                      validator: (v) =>
                          _identityPattern.hasMatch(v?.trim() ?? '') ? null : 'Type the other phone\'s id.',
                    ),
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        Expanded(
                          child: FilledButton.icon(
                            onPressed: _calling ? null : () => _call(video: false),
                            icon: const Icon(Icons.call),
                            label: const Text('Voice call'),
                            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: FilledButton.tonalIcon(
                            onPressed: _calling ? null : () => _call(video: true),
                            icon: const Icon(Icons.videocam),
                            label: const Text('Video call'),
                            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Whether this phone can ring, and what to do when it can't.
///
/// iPhones ring through a VoIP push sent with the APNs key, so they ring
/// without Firebase; Firebase only stops a ring answered on another phone.
/// Android phones ring through Firebase alone.
class _PushStatus extends StatelessWidget {
  const _PushStatus({required this.pushes, required this.ios});
  final bool pushes;
  final bool ios;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final rings = pushes || ios;
    final (icon, title, detail) = switch ((pushes, ios)) {
      (true, true) => (
        Icons.notifications_active_outlined,
        'This phone rings when called',
        'Through CallKit, even when the app is closed.',
      ),
      (true, false) => (
        Icons.notifications_active_outlined,
        'This phone rings when called',
        'Even when the app is closed.',
      ),
      (false, true) => (
        Icons.notifications_active_outlined,
        'This phone rings when called',
        'Through CallKit. Firebase is not set up, so a call answered or cancelled elsewhere rings here until it times out.',
      ),
      (false, false) => (
        Icons.notifications_off_outlined,
        "This phone can call, but won't ring",
        'Firebase is not set up: see the sample README.',
      ),
    };
    return DecoratedBox(
      decoration: BoxDecoration(
        color: rings ? scheme.secondaryContainer : scheme.errorContainer,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            Icon(icon, color: rings ? scheme.onSecondaryContainer : scheme.onErrorContainer),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      color: rings ? scheme.onSecondaryContainer : scheme.onErrorContainer,
                    ),
                  ),
                  Text(detail, style: TextStyle(color: rings ? scheme.onSecondaryContainer : scheme.onErrorContainer)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
