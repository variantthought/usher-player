import 'dart:async';

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Tells when [child] comes on the screen and when the user goes on from it:
/// he had stopped on it for [stopTime], or it only flew by. On the screen means
/// at least half of it, or half of the screen for a card taller than that.
///
/// A list also builds cards below the screen, which nobody has seen.
class SeenOnScreen extends StatefulWidget {
  static const Duration stopTime = Duration(seconds: 2);

  final VoidCallback onEnter;

  /// The user scrolled the card away.
  final void Function({required bool hasStopped}) onLeave;

  /// The list itself went away with the card on the screen.
  final VoidCallback? onGone;

  /// False while something else covers the list: that time does not count.
  final bool Function() isActive;
  final Widget child;

  const SeenOnScreen({
    super.key,
    required this.onEnter,
    required this.onLeave,
    required this.isActive,
    required this.child,
    this.onGone,
  });

  @override
  State<SeenOnScreen> createState() => _SeenOnScreenState();
}

class _SeenOnScreenState extends State<SeenOnScreen> {
  static const Duration _step = Duration(milliseconds: 250);

  Timer? _timer;
  ScrollPosition? _position;
  Duration _stopped = Duration.zero;
  bool _isOn = false;

  /// Where the list was at the last look.
  double _place = 0;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(_step, (_) {
      _look();
      if (_isOn && (_position?.hasPixels ?? false)) _place = _position!.pixels;
      if (_isOn && widget.isActive()) _stopped += _step;
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final position = Scrollable.maybeOf(context)?.position;
    if (identical(position, _position)) return;
    _position?.removeListener(_look);
    // At each movement, so that a fast scroll misses no card.
    _position = position?..addListener(_look);
  }

  @override
  void dispose() {
    _timer?.cancel();
    _position?.removeListener(_look);
    if (_isOn) {
      // A jump of the list takes a card away before it can be looked at again.
      final position = _position;
      final hasMoved = position != null &&
          position.hasPixels &&
          (position.pixels - _place).abs() > 1;
      if (hasMoved) {
        widget.onLeave(hasStopped: _stopped >= SeenOnScreen.stopTime);
      } else {
        widget.onGone?.call();
      }
    }
    super.dispose();
  }

  void _look() {
    if (!mounted || !widget.isActive()) return;
    final isOn = _isHalfVisible();
    if (isOn == _isOn) return;
    _isOn = isOn;
    if (isOn) {
      _stopped = Duration.zero;
      widget.onEnter();
    } else {
      widget.onLeave(hasStopped: _stopped >= SeenOnScreen.stopTime);
    }
  }

  bool _isHalfVisible() {
    final card = context.findRenderObject();
    final list = Scrollable.maybeOf(context)?.context.findRenderObject();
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
