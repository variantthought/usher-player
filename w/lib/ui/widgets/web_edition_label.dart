import 'package:flutter/material.dart';
import '../../core/services/source_health.dart' show isHostedWeb;

/// "Web Edition" in the center of the top bar of every tab. Usher Web only.
/// Used as an AppBar's `flexibleSpace`.
class WebEditionLabel extends StatelessWidget {
  final bool? onWeb;

  const WebEditionLabel({super.key, this.onWeb});

  @override
  Widget build(BuildContext context) {
    if (!(onWeb ?? isHostedWeb)) return const SizedBox.shrink();
    // On a narrow screen the title and the icons leave no room between them,
    // so the label stands just above their line.
    final isNarrow = MediaQuery.sizeOf(context).width < 600;
    return IgnorePointer(
      child: SafeArea(
        bottom: false,
        child: Align(
          alignment: Alignment.topCenter,
          child: SizedBox(
            height: kToolbarHeight,
            child: Align(
              alignment: isNarrow ? Alignment.topCenter : Alignment.center,
              child: Text(
                'Web Edition',
                style: TextStyle(
                  color: Colors.amber,
                  fontSize: isNarrow ? 11 : 14,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
