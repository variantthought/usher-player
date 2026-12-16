import 'package:flutter/widgets.dart';

class WebIframeView extends StatelessWidget {
  final String src;
  final String? title;
  final String allow;

  const WebIframeView({
    super.key,
    required this.src,
    this.title,
    this.allow =
        'accelerometer; autoplay; clipboard-write; encrypted-media; gyroscope; picture-in-picture; fullscreen',
  });

  @override
  Widget build(BuildContext context) {
    return const ColoredBox(color: Color(0xFF000000));
  }
}

bool openExternalUrlInBrowser(String url) => false;
