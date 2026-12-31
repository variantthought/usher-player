import 'dart:async';

import 'fit_mode.dart';
import 'package:flutter/widgets.dart';

class WebIframeView extends StatefulWidget {
  final String src;
  final String? title;
  final String allow;
  final String referrerPolicy;
  final FitMode fit;
  final VoidCallback? onLoad;
  final VoidCallback? onError;
  final void Function(String origin, String data)? onMessage;

  const WebIframeView({
    super.key,
    required this.src,
    this.title,
    this.allow =
        'accelerometer; autoplay; clipboard-write; encrypted-media; gyroscope; picture-in-picture; web-share',
    this.referrerPolicy = 'strict-origin-when-cross-origin',
    this.fit = FitMode.fit,
    this.onLoad,
    this.onError,
    this.onMessage,
  });

  @override
  State<WebIframeView> createState() => WebIframeViewState();
}

class WebIframeViewState extends State<WebIframeView> {
  bool postMessage(String message, {String targetOrigin = '*'}) => false;

  @override
  Widget build(BuildContext context) {
    return const ColoredBox(color: Color(0xFF000000));
  }
}

bool openExternalUrlInBrowser(String url) => false;

bool isFullTabWebMode() => false;

void closeCurrentBrowserTab() {}

Future<bool> enterBrowserFullscreen() async => false;

void exitBrowserFullscreen() {}

StreamSubscription<bool>? watchBrowserFullscreen(
  void Function(bool isFullscreen) onChanged,
) =>
    null;
