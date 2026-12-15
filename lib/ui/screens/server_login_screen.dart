// ============================================================================
// TITLE: Usher Phase 2 Step 7 — PeerTube Multi-Server Login & Accounts Screen
// FILE: lib/ui/screens/server_login_screen.dart
// NOTE: Save this note in NotebookLM as: lib/ui/screens/server_login_screen.dart
//       Imports:
//         - lib/core/storage/secure_vault.dart (Step 5A)
//         - lib/providers/peertube_provider.dart (Step 6)
// ============================================================================
import 'package:flutter/material.dart';
import '../../core/storage/secure_vault.dart';
import '../../providers/peertube_provider.dart';

class ServerLoginScreen extends StatefulWidget {
  final PeerTubeProvider peerTubeProvider;

  const ServerLoginScreen({
    super.key,
    required this.peerTubeProvider,
  });

  @override
  State<ServerLoginScreen> createState() => _ServerLoginScreenState();
}

class _ServerLoginScreenState extends State<ServerLoginScreen> {
  final TextEditingController _hostController =
      TextEditingController(text: 'peertube.fr');
  final TextEditingController _usernameController = TextEditingController();
  final TextEditingController _passwordController = TextEditingController();

  List<AuthTokenRecord> _connectedAccounts = [];
  bool _isLoadingAccounts = true;
  bool _isSubmitting = false;
  bool _obscurePassword = true;
  String? _feedbackMessage;
  bool _isError = false;

  static const List<String> _suggestedInstances = [
    'peertube.fr',
    'tube.tchncs.de',
    'framatube.org',
    'tilvids.com',
  ];

  @override
  void initState() {
    super.initState();
    _loadConnectedAccounts();
  }

  Future<void> _loadConnectedAccounts() async {
    setState(() => _isLoadingAccounts = true);
    try {
      final accounts = await widget.peerTubeProvider.getConnectedAccounts();
      if (!mounted) return;
      setState(() {
        _connectedAccounts = accounts;
        _isLoadingAccounts = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _isLoadingAccounts = false);
    }
  }

  Future<void> _handleLogin() async {
    final host = _hostController.text.trim();
    final username = _usernameController.text.trim();
    final password = _passwordController.text;

    if (host.isEmpty || username.isEmpty || password.isEmpty) {
      setState(() {
        _isError = true;
        _feedbackMessage = 'Enter server domain, username, and password.';
      });
      return;
    }

    setState(() {
      _isSubmitting = true;
      _feedbackMessage = null;
      _isError = false;
    });

    try {
      final record = await widget.peerTubeProvider.login(
        instanceHost: host,
        username: username,
        password: password,
      );
      _passwordController.clear();
      await _loadConnectedAccounts();
      if (!mounted) return;
      setState(() {
        _isError = false;
        _feedbackMessage =
            'Connected ${record.username ?? username} on ${record.instanceHost}.';
      });
    } on PeerTubeAuthException catch (e) {
      if (!mounted) return;
      setState(() {
        _isError = true;
        _feedbackMessage = e.message;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isError = true;
        _feedbackMessage = 'Connection error: $e';
      });
    } finally {
      if (mounted) {
        setState(() => _isSubmitting = false);
      }
    }
  }

  Future<void> _handleLogout(String instanceHost) async {
    await widget.peerTubeProvider.logout(instanceHost);
    await _loadConnectedAccounts();
    if (!mounted) return;
    setState(() {
      _isError = false;
      _feedbackMessage = 'Disconnected from $instanceHost.';
    });
  }

  @override
  void dispose() {
    _hostController.dispose();
    _usernameController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF121212),
      appBar: AppBar(
        title: const Text('PeerTube Servers'),
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        elevation: 0,
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text(
            'Connect a Federated PeerTube Account',
            style: TextStyle(
              color: Colors.white,
              fontSize: 16,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 6),
          const Text(
            'Tokens are encrypted on-device. No central tracker or Google login.',
            style: TextStyle(color: Colors.white60, fontSize: 13),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: _suggestedInstances.map((domain) {
              return ActionChip(
                label: Text(domain),
                backgroundColor: const Color(0xFF1E1E1E),
                labelStyle: const TextStyle(color: Colors.amber, fontSize: 12),
                side: const BorderSide(color: Colors.white12),
                onPressed: () => _hostController.text = domain,
              );
            }).toList(),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _hostController,
            style: const TextStyle(color: Colors.white),
            keyboardType: TextInputType.url,
            autocorrect: false,
            decoration: InputDecoration(
              labelText: 'Instance Domain (e.g. peertube.fr)',
              labelStyle: const TextStyle(color: Colors.white54),
              filled: true,
              fillColor: const Color(0xFF1E1E1E),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(8),
                borderSide: BorderSide.none,
              ),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _usernameController,
            style: const TextStyle(color: Colors.white),
            autocorrect: false,
            decoration: InputDecoration(
              labelText: 'Username or Email',
              labelStyle: const TextStyle(color: Colors.white54),
              filled: true,
              fillColor: const Color(0xFF1E1E1E),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(8),
                borderSide: BorderSide.none,
              ),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _passwordController,
            obscureText: _obscurePassword,
            style: const TextStyle(color: Colors.white),
            onSubmitted: (_) => _isSubmitting ? null : _handleLogin(),
            decoration: InputDecoration(
              labelText: 'Password',
              labelStyle: const TextStyle(color: Colors.white54),
              filled: true,
              fillColor: const Color(0xFF1E1E1E),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(8),
                borderSide: BorderSide.none,
              ),
              suffixIcon: IconButton(
                icon: Icon(
                  _obscurePassword ? Icons.visibility : Icons.visibility_off,
                  color: Colors.white54,
                ),
                onPressed: () {
                  setState(() => _obscurePassword = !_obscurePassword);
                },
              ),
            ),
          ),
          const SizedBox(height: 16),
          SizedBox(
            height: 48,
            child: ElevatedButton(
              onPressed: _isSubmitting ? null : _handleLogin,
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.amber,
                foregroundColor: Colors.black,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
              child: _isSubmitting
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.black,
                      ),
                    )
                  : const Text(
                      'Connect Server',
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
            ),
          ),
          if (_feedbackMessage != null) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: _isError
                    ? Colors.redAccent.withValues(alpha: 0.15)
                    : Colors.greenAccent.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                _feedbackMessage!,
                style: TextStyle(
                  color: _isError ? Colors.redAccent : Colors.greenAccent,
                  fontSize: 13,
                ),
              ),
            ),
          ],
          const SizedBox(height: 24),
          const Divider(color: Colors.white12),
          const SizedBox(height: 12),
          const Text(
            'Connected Servers',
            style: TextStyle(
              color: Colors.white,
              fontSize: 15,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 8),
          if (_isLoadingAccounts)
            const Center(
              child: Padding(
                padding: EdgeInsets.all(16),
                child: CircularProgressIndicator(),
              ),
            )
          else if (_connectedAccounts.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: Text(
                'No PeerTube servers connected yet.',
                style: TextStyle(color: Colors.white38, fontSize: 13),
              ),
            )
          else
            ..._connectedAccounts.map((account) {
              return Card(
                color: const Color(0xFF1E1E1E),
                margin: const EdgeInsets.only(bottom: 8),
                child: ListTile(
                  leading: const Icon(Icons.dns, color: Colors.amber),
                  title: Text(
                    account.instanceHost,
                    style: const TextStyle(color: Colors.white),
                  ),
                  subtitle: Text(
                    account.username ?? 'Authenticated user',
                    style: const TextStyle(color: Colors.white60, fontSize: 12),
                  ),
                  trailing: IconButton(
                    icon: const Icon(Icons.logout, color: Colors.redAccent),
                    tooltip: 'Disconnect',
                    onPressed: () => _handleLogout(account.instanceHost),
                  ),
                ),
              );
            }),
        ],
      ),
    );
  }
}

// ============================================================================
// ENDING COMMENT — SAVE INSTRUCTIONS & NEXT STEP
// SAVE NOTE AS: lib/ui/screens/server_login_screen.dart
// DEPENDENCIES: Imports lib/core/storage/secure_vault.dart (Step 5A)
//               Imports lib/providers/peertube_provider.dart (Step 6)
// VERIFY:       flutter analyze lib/ui/screens/server_login_screen.dart
// NEXT FILE:    Phase 3 Step 8 — lib/providers/dailymotion_provider.dart
//               (Dailymotion REST API & OAuth 2.0 Feed/Search Provider)
//               Reply "next" or "yes" when ready for me to display Step 8.
// ============================================================================


