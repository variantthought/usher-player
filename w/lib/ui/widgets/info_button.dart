import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../../core/services/info_texts.dart';
import '../../core/services/source_health.dart' show isHostedWeb;
import '../screens/info_screen.dart';

/// The "i" at the top right of every tab. Opens the menu of [InfoPage]s.
class InfoButton extends StatelessWidget {
  final bool? onWeb;

  const InfoButton({super.key, this.onWeb});

  static IconData _icon(InfoPage page) => switch (page) {
        InfoPage.help => Icons.help_outline,
        InfoPage.proCon => Icons.balance,
        InfoPage.download => Icons.android,
      };

  Future<void> _openMenu(BuildContext context) async {
    final button = context.findRenderObject()! as RenderBox;
    final top = button.localToGlobal(Offset(0, button.size.height)).dy;
    final page = await showGeneralDialog<InfoPage>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Close the menu',
      barrierColor: Colors.transparent,
      transitionDuration: const Duration(milliseconds: 120),
      pageBuilder: (context, _, __) => Stack(
        children: [
          const Positioned.fill(child: ClickShield()),
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => Navigator.pop(context),
            ),
          ),
          Positioned(
            top: top,
            right: 8,
            child: Material(
              color: const Color(0xFF1E1E1E),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
                side: BorderSide(color: Colors.amber.withValues(alpha: 0.6)),
              ),
              clipBehavior: Clip.antiAlias,
              child: IntrinsicWidth(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final item in InfoPage.menu(
                      onWeb: onWeb ?? isHostedWeb,
                    ))
                      ListTile(
                        leading: Icon(_icon(item), color: Colors.amber),
                        title: Text(item.title),
                        onTap: () => Navigator.pop(context, item),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
    if (page != null && context.mounted) await InfoScreen.open(context, page);
  }

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: 'Help and information',
      icon: const Icon(Icons.info_outline, color: Colors.amber),
      onPressed: () => _openMenu(context),
    );
  }
}

/// In a browser, a playing video takes the clicks meant for whatever lies over
/// it. This empty element over the video gives them back to Usher.
class ClickShield extends StatelessWidget {
  const ClickShield({super.key});

  @override
  Widget build(BuildContext context) => kIsWeb
      ? HtmlElementView.fromTagName(tagName: 'div')
      : const SizedBox.shrink();
}
