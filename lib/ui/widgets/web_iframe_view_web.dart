import 'dart:js_interop';
import 'dart:ui_web' as ui_web;
import 'package:flutter/widgets.dart';
import 'package:web/web.dart' as web;

class WebIframeView extends StatefulWidget {
  final String src;
  final String? title;
  final String allow;
  final String referrerPolicy;
  final BoxFit fit;

  const WebIframeView({
    super.key,
    required this.src,
    this.title,
    this.allow =
        'accelerometer; autoplay; clipboard-write; encrypted-media; gyroscope; picture-in-picture; web-share',
    this.referrerPolicy = 'strict-origin-when-cross-origin',
    this.fit = BoxFit.contain,
  });

  @override
  State<WebIframeView> createState() => WebIframeViewState();
}

class WebIframeViewState extends State<WebIframeView> {
  static int _nextViewId = 0;

  late String _viewType;
  web.HTMLIFrameElement? _iframeElement;
  Size _lastStageSize = Size.zero;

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
    } else if (oldWidget.fit != widget.fit) {
      _applyFitStyle(_lastStageSize);
    }
  }

  bool postMessage(String message, {String targetOrigin = '*'}) {
    final win = _iframeElement?.contentWindow;
    if (win == null) return false;
    try {
      win.postMessage(message.toJS, targetOrigin.toJS);
      return true;
    } catch (_) {
      return false;
    }
  }

  void _applyFitStyle(Size stageSize) {
    final iframe = _iframeElement;
    if (iframe == null) return;
    if (widget.fit == BoxFit.cover) {
      double scale = 1.34;
      if (stageSize.width > 0 && stageSize.height > 0) {
        final stageAspect = stageSize.width / stageSize.height;
        const videoAspect = 16.0 / 9.0;
        final ratioScale = stageAspect > videoAspect
            ? (stageAspect / videoAspect)
            : (videoAspect / stageAspect);
        scale = ratioScale > 1.34 ? ratioScale : 1.34;
      }
      iframe.style
        ..width = '100%'
        ..height = '100%'
        ..objectFit = 'cover'
        ..transformOrigin = 'center center'
        ..transform = 'scale(${scale.toStringAsFixed(4)})'
        ..backgroundColor = '#000000';
    } else {
      iframe.style
        ..width = '100%'
        ..height = '100%'
        ..objectFit = 'contain'
        ..transformOrigin = 'center center'
        ..transform = 'none'
        ..backgroundColor = '#000000';
    }
  }

  void _registerIframe() {
    _viewType = 'usher-iframe-${_nextViewId++}';
    _iframeElement = null;
    final src = widget.src;
    final allow = widget.allow;
    final title = widget.title ?? 'Usher Video Player';
    final referrerPolicy = widget.referrerPolicy;

    ui_web.platformViewRegistry.registerViewFactory(_viewType, (int _) {
      final container = web.HTMLDivElement();
      container.style
        ..width = '100%'
        ..height = '100%'
        ..margin = '0'
        ..padding = '0'
        ..overflow = 'hidden'
        ..display = 'flex'
        ..alignItems = 'center'
        ..justifyContent = 'center'
        ..backgroundColor = '#000000';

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

      _iframeElement = iframe;
      _applyFitStyle(_lastStageSize);
      container.appendChild(iframe);
      return container;
    });
  }

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: const Color(0xFF000000),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final size = constraints.biggest;
          if (size != _lastStageSize) {
            _lastStageSize = size;
            _applyFitStyle(size);
          }
          return HtmlElementView(
            key: ValueKey(_viewType),
            viewType: _viewType,
          );
        },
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
