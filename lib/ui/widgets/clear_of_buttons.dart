import 'package:flutter/material.dart';

/// Keeps a page clear of the phone's own buttons and camera hole when they are
/// on its sides (phone horizontal). Without it, the page went on under the
/// buttons and its right side was cut.
class ClearOfButtons extends StatelessWidget {
  /// False for a video on the whole screen.
  final bool isOn;
  final Widget child;

  const ClearOfButtons({super.key, this.isOn = true, required this.child});

  @override
  Widget build(BuildContext context) => SafeArea(
        top: false,
        bottom: false,
        left: isOn,
        right: isOn,
        child: child,
      );
}
