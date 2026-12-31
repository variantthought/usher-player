import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'fit_mode.dart';
import 'dart:ui_web' as ui_web;
import 'package:flutter/widgets.dart';
import 'package:web/web.dart' as web;

/// Dart's own `==` looks inside both objects, which the browser forbids for
/// the window of another site. The message was then lost.
@JS('Object.is')
external bool _isSameObject(JSAny? a, JSAny? b);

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
  static int _nextViewId = 0;

  late String _viewType;
  web.HTMLIFrameElement? _iframeElement;
  Size _lastStageSize = Size.zero;
  StreamSubscription<web.Event>? _loadSub;
  StreamSubscription<web.Event>? _errorSub;
  StreamSubscription<web.MessageEvent>? _messageSub;

  @override
  void initState() {
    super.initState();
    _syncMessageListener();
    _registerIframe();
  }

  @override
  void didUpdateWidget(covariant WebIframeView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.onMessage != widget.onMessage) {
      _syncMessageListener();
    }
    if (oldWidget.src != widget.src ||
        oldWidget.allow != widget.allow ||
        oldWidget.title != widget.title ||
        oldWidget.referrerPolicy != widget.referrerPolicy) {
      _registerIframe();
    } else if (oldWidget.fit != widget.fit) {
      _applyFitStyle(_lastStageSize);
    }
  }

  void _syncMessageListener() {
    _messageSub?.cancel();
    _messageSub = null;
    if (widget.onMessage == null) return;
    _messageSub = web.window.onMessage.listen((web.MessageEvent event) {
      final iframeWin = _iframeElement?.contentWindow;
      if (iframeWin != null && !_isSameObject(event.source, iframeWin)) return;
      final raw = event.data;
      if (raw == null) return;
      String text;
      if (raw.isA<JSString>()) {
        text = (raw as JSString).toDart;
      } else {
        try {
          text = jsonEncode(raw.dartify());
        } catch (_) {
          text = raw.toString();
        }
      }
      widget.onMessage?.call(event.origin, text);
    });
  }

  void _cancelIframeListeners() {
    _loadSub?.cancel();
    _loadSub = null;
    _errorSub?.cancel();
    _errorSub = null;
  }

  @override
  void dispose() {
    _cancelIframeListeners();
    _messageSub?.cancel();
    _messageSub = null;
    super.dispose();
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
    iframe.style
      ..width = '100%'
      ..height = '100%'
      ..transformOrigin = 'center center'
      ..backgroundColor = '#000000';
    switch (widget.fit) {
      case FitMode.fit:
        iframe.style
          ..objectFit = 'contain'
          ..transform = 'none';
      case FitMode.zoom:
        // Enlarge a little, cropping about 10% of the width and height.
        iframe.style
          ..objectFit = 'cover'
          ..transform = 'scale(1.11)';
      case FitMode.fill:
        // Enlarge as much as needed (at least 1.34), cropping more at the
        // edges even when there is no black bar.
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
          ..objectFit = 'cover'
          ..transform = 'scale(${scale.toStringAsFixed(4)})';
    }
  }

  void _registerIframe() {
    _cancelIframeListeners();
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

      _cancelIframeListeners();
      if (widget.onLoad != null) {
        _loadSub = iframe.onLoad.listen((_) => widget.onLoad?.call());
      }
      if (widget.onError != null) {
        _errorSub = iframe.onError.listen((_) => widget.onError?.call());
      }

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

/// True only when the whole Usher page is full screen, not when a video's own
/// player has taken the screen by itself.
bool _isPageFullscreen() => _isSameObject(
      web.document.fullscreenElement,
      web.document.documentElement,
    );

/// Asks the browser for real full screen, without its address bar. Must be
/// called straight from a tap. False when the browser refuses (iPhone).
Future<bool> enterBrowserFullscreen() async {
  try {
    final page = web.document.documentElement;
    if (page == null || !web.document.fullscreenEnabled) return false;
    await page
        .requestFullscreen(web.FullscreenOptions(navigationUI: 'hide'))
        .toDart;
    return true;
  } catch (_) {
    return false;
  }
}

void exitBrowserFullscreen() {
  try {
    if (_isPageFullscreen()) {
      web.document.exitFullscreen().toDart.catchError((Object _) => null);
    }
  } catch (_) {}
}

/// Tells when the page enters or leaves full screen, also when the person
/// leaves with the Back button or Esc.
StreamSubscription<bool>? watchBrowserFullscreen(
  void Function(bool isFullscreen) onChanged,
) =>
    const web.EventStreamProvider<web.Event>('fullscreenchange')
        .forTarget(web.document)
        .map((_) => _isPageFullscreen())
        .listen(onChanged);
