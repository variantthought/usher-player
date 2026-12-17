import 'dart:ui_web' as ui_web;
import 'package:flutter/widgets.dart';
import 'package:web/web.dart' as web;

class WebIframeView extends StatefulWidget {
  final String src;
  final String? title;
  final String allow;
  final String referrerPolicy;

  const WebIframeView({
    super.key,
    required this.src,
    this.title,
    this.allow =
        'accelerometer; autoplay; clipboard-write; encrypted-media; gyroscope; picture-in-picture; fullscreen',
    this.referrerPolicy = 'strict-origin-when-cross-origin',
  });

  @override
  State<WebIframeView> createState() => _WebIframeViewState();
}

class _WebIframeViewState extends State<WebIframeView> {
  static int _nextViewId = 0;

  late String _viewType;

  @override
  void initState() {
    super.initState();
    _registerIframe();
  }

  @override
  void didUpdateWidget(covariant WebIframeView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.src != widget.src ||
        oldWidget.allow != widget.allow ||
        oldWidget.title != widget.title ||
        oldWidget.referrerPolicy != widget.referrerPolicy) {
      _registerIframe();
    }
  }

  void _registerIframe() {
    _viewType = 'usher-iframe-${_nextViewId++}';
    final src = widget.src;
    final allow = widget.allow;
    final title = widget.title ?? 'Usher Video Player';
    final referrerPolicy = widget.referrerPolicy;

    ui_web.platformViewRegistry.registerViewFactory(_viewType, (int _) {
      final iframe = web.HTMLIFrameElement()
        ..title = title
        ..allow = allow
        ..allowFullscreen = true
        ..referrerPolicy = referrerPolicy
        ..setAttribute('referrerpolicy', referrerPolicy)
        ..setAttribute('frameborder', '0')
        ..src = src;

      iframe.style
        ..width = '100%'
        ..height = '100%'
        ..border = '0'
        ..display = 'block'
        ..backgroundColor = '#000000';

      return iframe;
    });
  }

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: const Color(0xFF000000),
      child: HtmlElementView(
        key: ValueKey(_viewType),
        viewType: _viewType,
      ),
    );
  }
}

bool openExternalUrlInBrowser(String url) {
  final clean = url.trim();
  if (clean.isEmpty) return false;
  try {
    web.window.open(clean, '_blank', 'noopener,noreferrer');
    return true;
  } catch (_) {
    return false;
  }
}

bool isFullTabWebMode() {
  try {
    return Uri.base.queryParameters['mode'] == 'tab';
  } catch (_) {
    return false;
  }
}

void closeCurrentBrowserTab() {
  try {
    web.window.close();
  } catch (_) {}
}
