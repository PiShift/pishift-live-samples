import 'package:flutter/material.dart';

/// Who you are on this phone. The other phone calls you by this id.
class SignInScreen extends StatefulWidget {
  const SignInScreen({super.key, required this.defaultServer, required this.onSignIn});

  final String defaultServer;

  /// Signs in; throws with a message to show when it can't.
  final Future<void> Function(String server, String identity, String name) onSignIn;

  @override
  State<SignInScreen> createState() => _SignInScreenState();
}

class _SignInScreenState extends State<SignInScreen> {
  static final _identityPattern = RegExp(r'^[A-Za-z0-9_.:@-]{1,128}$');

  final _form = GlobalKey<FormState>();
  late final _server = TextEditingController(text: widget.defaultServer);
  final _identity = TextEditingController();
  final _name = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _server.dispose();
    _identity.dispose();
    _name.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_form.currentState!.validate()) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.onSignIn(_server.text.trim(), _identity.text.trim(), _name.text.trim());
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Form(
                key: _form,
                autovalidateMode: AutovalidateMode.onUserInteraction,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text('PiShift Calls', style: theme.textTheme.headlineMedium),
                    const SizedBox(height: 8),
                    Text(
                      'Sign in on two phones with different ids, then call one from the other.',
                      style: theme.textTheme.bodyLarge?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                    ),
                    const SizedBox(height: 32),
                    TextFormField(
                      controller: _identity,
                      decoration: const InputDecoration(
                        labelText: 'Your id',
                        hintText: 'amina',
                        helperText: 'The other phone calls you by this.',
                        border: OutlineInputBorder(),
                      ),
                      autocorrect: false,
                      textInputAction: TextInputAction.next,
                      validator: (v) => _identityPattern.hasMatch(v?.trim() ?? '')
                          ? null
                          : 'Use letters, digits or _ . : @ - (no spaces).',
                    ),
                    const SizedBox(height: 16),
                    TextFormField(
                      controller: _name,
                      decoration: const InputDecoration(
                        labelText: 'Your name',
                        hintText: 'Amina',
                        helperText: 'Shown on the other phone when you call.',
                        border: OutlineInputBorder(),
                      ),
                      textCapitalization: TextCapitalization.words,
                      textInputAction: TextInputAction.done,
                      validator: (v) => (v?.trim().length ?? 0) > 60 ? 'Keep it to 60 characters.' : null,
                      onFieldSubmitted: (_) => _busy ? null : _submit(),
                    ),
                    const SizedBox(height: 16),
                    ExpansionTile(
                      title: const Text('Sample server'),
                      subtitle: Text(_server.text, maxLines: 1, overflow: TextOverflow.ellipsis),
                      tilePadding: EdgeInsets.zero,
                      childrenPadding: const EdgeInsets.only(bottom: 8),
                      children: [
                        TextFormField(
                          controller: _server,
                          decoration: const InputDecoration(
                            labelText: 'Server address',
                            helperText: "On a real phone, your computer's address on the same Wi-Fi.",
                            border: OutlineInputBorder(),
                          ),
                          keyboardType: TextInputType.url,
                          autocorrect: false,
                          onChanged: (_) => setState(() {}),
                          validator: (v) {
                            final uri = Uri.tryParse(v?.trim() ?? '');
                            return uri != null && uri.hasScheme && uri.host.isNotEmpty
                                ? null
                                : 'Use an address like http://192.168.1.20:8090.';
                          },
                        ),
                      ],
                    ),
                    if (_error != null) ...[
                      const SizedBox(height: 8),
                      Text(_error!, style: TextStyle(color: theme.colorScheme.error)),
                    ],
                    const SizedBox(height: 24),
                    FilledButton(
                      onPressed: _busy ? null : _submit,
                      style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                      child: _busy
                          ? const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2))
                          : const Text('Sign in'),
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
