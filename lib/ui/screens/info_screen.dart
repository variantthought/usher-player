import 'package:flutter/material.dart';
import '../../core/services/info_texts.dart';
import '../widgets/info_button.dart' show ClickShield;
import '../widgets/clear_of_buttons.dart';
import '../widgets/playback_restriction_overlay.dart';

/// Shows one [InfoPage].
class InfoScreen extends StatelessWidget {
  final InfoPage page;

  const InfoScreen({super.key, required this.page});

  static Future<void> open(BuildContext context, InfoPage page) {
    return Navigator.of(context).push(
      PageRouteBuilder<void>(
        // The player stays in place behind the page, so a video goes on
        // instead of starting over.
        opaque: false,
        transitionDuration: const Duration(milliseconds: 150),
        pageBuilder: (_, __, ___) => InfoScreen(page: page),
        transitionsBuilder: (_, animation, __, child) =>
            FadeTransition(opacity: animation, child: child),
      ),
    );
  }

  static const TextStyle _text =
      TextStyle(color: Color(0xFFE6E6E6), fontSize: 15.5, height: 1.5);

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        const Positioned.fill(child: ClickShield()),
        Scaffold(
          backgroundColor: const Color(0xFF121212),
          appBar: AppBar(
            title: Text(page.title),
            backgroundColor: Colors.black,
            foregroundColor: Colors.white,
            elevation: 0,
            leading: BackButton(onPressed: () => Navigator.pop(context)),
          ),
          body: ClearOfButtons(
            child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(18, 18, 18, 40),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 760),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      page.intro,
                      style: _text.copyWith(
                        color: Colors.white60,
                        fontStyle: FontStyle.italic,
                      ),
                    ),
                    if (page == InfoPage.download)
                      Padding(
                        padding: const EdgeInsets.only(top: 18),
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: ElevatedButton.icon(
                            onPressed: () =>
                                PlaybackRestrictionOverlay.openExternalUrl(
                              context,
                              InfoPage.apkUrl,
                            ),
                            icon: const Icon(Icons.download),
                            label: const Text('Download'),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: Colors.amber,
                              foregroundColor: Colors.black,
                            ),
                          ),
                        ),
                      ),
                    for (final section in page.sections) ..._section(section),
                  ],
                ),
              ),
            ),
          ),
          ),
        ),
      ],
    );
  }

  List<Widget> _section(InfoSection section) => [
        Padding(
          padding: const EdgeInsets.only(top: 26, bottom: 6),
          child: Semantics(
            header: true,
            child: Text(
              section.title,
              style: const TextStyle(
                color: Colors.amber,
                fontSize: 19,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ),
        for (final line in section.lines) _line(line),
        if (section.pros.isNotEmpty) _table(section),
        for (final line in section.after) _line(line),
      ];

  static Widget _line(String line) {
    final isBullet = line.startsWith('- ');
    final text = Text.rich(
      TextSpan(children: _spans(isBullet ? line.substring(2) : line)),
      style: _text,
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: isBullet
          ? Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('•  ', style: _text),
                Expanded(child: text),
              ],
            )
          : text,
    );
  }

  static List<TextSpan> _spans(String line) {
    final parts = line.split('**');
    return [
      for (var i = 0; i < parts.length; i++)
        TextSpan(
          text: parts[i],
          style: i.isOdd
              ? const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w700,
                )
              : null,
        ),
    ];
  }

  /// Side by side as in a book, or one under the other on a phone.
  static Widget _table(InfoSection section) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final pros = _column(section.prosTitle, section.pros);
        final cons = _column(section.consTitle, section.cons);
        if (constraints.maxWidth < 520) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [pros, const SizedBox(height: 10), cons],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: pros),
            const SizedBox(width: 24),
            Expanded(child: cons),
          ],
        );
      },
    );
  }

  static Widget _column(String title, List<String> items) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          margin: const EdgeInsets.only(top: 8),
          padding: const EdgeInsets.only(bottom: 6),
          decoration: const BoxDecoration(
            border: Border(bottom: BorderSide(color: Colors.amber, width: 1.5)),
          ),
          child: Text(
            title,
            style: _text.copyWith(
              color: Colors.white,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        for (final item in items)
          Container(
            padding: const EdgeInsets.symmetric(vertical: 3),
            decoration: const BoxDecoration(
              border: Border(bottom: BorderSide(color: Colors.white12)),
            ),
            child: _line('- $item'),
          ),
      ],
    );
  }
}
