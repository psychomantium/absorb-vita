import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../app_state.dart';
import '../theme.dart';

class SignInScreen extends StatefulWidget {
  const SignInScreen({super.key});

  @override
  State<SignInScreen> createState() => _SignInScreenState();
}

class _SignInScreenState extends State<SignInScreen> {
  final _urlController = TextEditingController();
  final _userController = TextEditingController();
  final _passController = TextEditingController();
  bool _tokenMode = false;
  bool _obscure = true;

  @override
  void initState() {
    super.initState();
    final app = context.read<AbsAppState>();
    final initialUrl = app.api.baseUrl.isNotEmpty ? app.api.baseUrl : 'http://';
    _urlController.value = TextEditingValue(
      text: initialUrl,
      selection: TextSelection.collapsed(offset: initialUrl.length),
    );
    _userController.text = app.api.username ?? '';
  }

  @override
  void dispose() {
    _urlController.dispose();
    _userController.dispose();
    _passController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    FocusScope.of(context).unfocus();
    final app = context.read<AbsAppState>();
    final url = _urlController.text.trim();
    final secret = _passController.text.trim();
    final host = url.replaceFirst(RegExp(r'^https?://'), '');
    if (host.isEmpty || secret.isEmpty) {
      setState(() => app.authError =
          'Fill in the server address and ${_tokenMode ? 'API token' : 'password'}.');
      return;
    }
    if (_tokenMode) {
      await app.signInWithToken(url, secret);
    } else {
      await app.signIn(url, _userController.text.trim(), secret);
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AbsAppState>();
    return Scaffold(
      appBar: const VitaHeader(
          title: 'Absorb Vita',
          subtitle: 'Audiobookshelf for PlayStation Vita'),
      body: Center(
        child: SizedBox(
          width: 660,
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Icon(Icons.headphones,
                    size: 44, color: Color(0xFF6EE7B7)),
                const SizedBox(height: 10),
                const Text(
                  'Sign in to your server',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _urlController,
                  decoration: const InputDecoration(
                    labelText: 'Server URL',
                    hintText: 'http://192.168.1.50:1337',
                  ),
                  keyboardType: TextInputType.url,
                ),
                const SizedBox(height: 8),
                if (!_tokenMode)
                  TextField(
                    controller: _userController,
                    decoration: const InputDecoration(labelText: 'Username'),
                  ),
                if (!_tokenMode) const SizedBox(height: 8),
                TextField(
                  controller: _passController,
                  obscureText: _obscure && !_tokenMode,
                  decoration: InputDecoration(
                    labelText: _tokenMode ? 'API token' : 'Password',
                    suffixIcon: _tokenMode
                        ? null
                        : IconButton(
                            icon: Icon(_obscure
                                ? Icons.visibility
                                : Icons.visibility_off),
                            onPressed: () =>
                                setState(() => _obscure = !_obscure),
                          ),
                  ),
                  onSubmitted: (_) => _submit(),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    TextButton.icon(
                      onPressed: () => setState(() => _tokenMode = !_tokenMode),
                      icon: const Icon(Icons.key, size: 16),
                      label: Text(_tokenMode
                          ? 'Use username + password'
                          : 'Use an API token instead'),
                    ),
                    const Spacer(),
                    if (app.busy)
                      const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                FilledButton.icon(
                  onPressed: app.busy ? null : _submit,
                  icon: const Icon(Icons.login),
                  label: const Text('Sign in  (✕)'),
                ),
                if (app.authError != null) ...[
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: const Color(0xFF4A1E24),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      app.authError!,
                      style: const TextStyle(
                          color: Color(0xFFFFD5D8), fontSize: 13),
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                const Text(
                  'Tip: place a PEM root certificate in\nux0:data/ABSOR0001/ca.pem for a self-signed HTTPS server.',
                  style: TextStyle(fontSize: 11, color: Color(0xFF8E9AAE)),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
