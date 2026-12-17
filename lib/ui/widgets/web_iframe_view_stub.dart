import 'package:flutter/widgets.dart';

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
  bool postMessage(String message, {String targetOrigin = '*'}) => false;

  @override
  Widget build(BuildContext context) {
    return const ColoredBox(color: Color(0xFF000000));
  }
}

bool openExternalUrlInBrowser(String url) => false;

bool isFullTabWebMode() => false;

void closeCurrentBrowserTab() {}
