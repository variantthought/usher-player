import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:receive_sharing_intent/receive_sharing_intent.dart';
import 'core/services/share_link.dart';
import 'ui/screens/usher_home_shell.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  // Screen readers need these labels, and browsers do not turn them on alone.
  if (kIsWeb) SemanticsBinding.instance.ensureSemantics();
  runApp(const UsherApp());
}

class UsherApp extends StatefulWidget {
  const UsherApp({super.key});

  @override
  State<UsherApp> createState() => _UsherAppState();
}

class _UsherAppState extends State<UsherApp> {
  StreamSubscription? _intentSub;
  String? _sharedUrl;
  int _sharedUrlNonce = 0;

  @override
  void initState() {
    super.initState();
    // A shared link to Usher Web names the video to open.
    if (kIsWeb) _sharedUrl = ShareLink.videoIn(Uri.base);
    _initSharing();
  }

  Future<void> _initSharing() async {
    if (kIsWeb) return;
    try {
      _intentSub = ReceiveSharingIntent.instance.getMediaStream().listen(
        (files) {
          if (files.isNotEmpty && mounted) {
            final incoming = files.first.path.trim();
            if (incoming.isNotEmpty) {
              setState(() {
                _sharedUrl = incoming;
                _sharedUrlNonce++;
              });
            }
          }
        },
        onError: (_) {},
      );

      final initialFiles = await ReceiveSharingIntent.instance
          .getInitialMedia()
          .timeout(const Duration(seconds: 2), onTimeout: () => []);
      if (initialFiles.isNotEmpty && mounted) {
        final incoming = initialFiles.first.path.trim();
        if (incoming.isNotEmpty) {
          setState(() {
            _sharedUrl = incoming;
            _sharedUrlNonce++;
          });
        }
        ReceiveSharingIntent.instance.reset();
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    _intentSub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Usher',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark(useMaterial3: true),
      home: UsherHomeShell(
        initialSharedUrl: _sharedUrl,
        sharedUrlNonce: _sharedUrlNonce,
      ),
    );
  }
}
