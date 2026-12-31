import 'dart:async';

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Tells once when [child] was really seen: at least half of it on the screen
/// for a second. A list also builds cards that are still below the screen, and
/// a fast scroll passes many that nobody looked at. Neither counts.
///
/// On a low screen that cannot hold half a card, half of the screen is enough.
class SeenOnScreen extends StatefulWidget {
  final VoidCallback onSeen;

  /// False while something else covers the list.
  final bool Function() isActive;
  final Widget child;

  const SeenOnScreen({
    super.key,
    required this.onSeen,
    required this.isActive,
    required this.child,
  });

  @override
  State<SeenOnScreen> createState() => _SeenOnScreenState();
}

class _SeenOnScreenState extends State<SeenOnScreen> {
  static const Duration _step = Duration(milliseconds: 250);
  static const int _stepsNeeded = 4;

  Timer? _timer;
  int _steps = 0;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(_step, (_) => _look());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _look() {
    if (!mounted) return;
    if (!widget.isActive() || !_isHalfVisible()) {
      _steps = 0;
      return;
    }
    // The first look only starts the second.
    if (_steps++ < _stepsNeeded) return;
    _timer?.cancel();
    widget.onSeen();
  }

  bool _isHalfVisible() {
    final card = context.findRenderObject();
    final list = context
        .findAncestorStateOfType<ScrollableState>()
        ?.context
        .findRenderObject();
    if (card is! RenderBox || !card.attached || !card.hasSize) return false;
    if (list is! RenderBox || !list.attached || !list.hasSize) return false;
    final top = card.localToGlobal(Offset.zero, ancestor: list).dy;
    final bottom = top + card.size.height;
    final screen = list.size.height;
    final visible = bottom.clamp(0.0, screen) - top.clamp(0.0, screen);
    final most = card.size.height < screen ? card.size.height : screen;
    return most > 0 && visible >= most / 2;
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
