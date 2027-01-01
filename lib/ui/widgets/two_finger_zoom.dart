import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

/// Two fingers enlarge [child], a list that scrolls up and down with
/// [controller]. Once it is enlarged, one finger moves it to the side, and
/// still scrolls it as before. Pinching back gives its normal size.
///
/// The list keeps its width, so its cards stay the same and in the same number.
/// Only its height follows the zoom, so that its first and last cards can
/// always be reached.
class TwoFingerZoom extends StatefulWidget {
  static const double maxScale = 3;

  final ScrollController controller;
  final Widget child;

  const TwoFingerZoom({
    super.key,
    required this.controller,
    required this.child,
  });

  @override
  State<TwoFingerZoom> createState() => _TwoFingerZoomState();
}

class _TwoFingerZoomState extends State<TwoFingerZoom> {
  /// Closer than this to the normal size is the normal size.
  static const double _almostNormal = 1.06;
  static const double _leastDistance = 20;

  final Map<int, Offset> _fingers = {};
  Size _size = Size.zero;
  double _scale = 1;

  /// How far the enlarged list is moved to the side.
  double _side = 0;

  // At the start of a pinch.
  double _startScale = 1;
  double _startDistance = 1;
  Offset _startPoint = Offset.zero;

  ScrollPosition? get _position => widget.controller.positions.length == 1
      ? widget.controller.position
      : null;

  Offset get _middle {
    final two = _fingers.values.take(2).toList();
    return (two[0] + two[1]) / 2;
  }

  double get _distance {
    final two = _fingers.values.take(2).toList();
    return math.max((two[0] - two[1]).distance, _leastDistance);
  }

  double _limitSide(double side, double scale) =>
      side.clamp(0.0, _size.width * (scale - 1)).toDouble();

  void _startPinch() {
    final position = _position;
    // Stops a scroll that the first finger had already started.
    if (position != null) position.jumpTo(position.pixels);
    _startScale = _scale;
    _startDistance = _distance;
    final middle = _middle;
    // The point of the list that is between the two fingers.
    _startPoint = Offset(
      (_side + middle.dx) / _scale,
      (position?.pixels ?? 0) + middle.dy / _scale,
    );
  }

  void _pinch() {
    final scale = (_startScale * _distance / _startDistance)
        .clamp(1.0, TwoFingerZoom.maxScale)
        .toDouble();
    final middle = _middle;
    final position = _position;
    if (position != null && position.hasContentDimensions) {
      final end = position.maxScrollExtent +
          position.viewportDimension -
          _size.height / scale;
      final last = math.max(
        position.minScrollExtent,
        math.min(position.maxScrollExtent, end),
      );
      position.jumpTo(
        (_startPoint.dy - middle.dy / scale)
            .clamp(position.minScrollExtent, last)
            .toDouble(),
      );
    }
    setState(() {
      _scale = scale;
      _side = _limitSide(_startPoint.dx * scale - middle.dx, scale);
    });
  }

  void _onDown(PointerDownEvent event) {
    if (event.kind != PointerDeviceKind.touch) return;
    _fingers[event.pointer] = event.localPosition;
    if (_fingers.length == 2) _startPinch();
  }

  void _onMove(PointerMoveEvent event) {
    if (!_fingers.containsKey(event.pointer)) return;
    _fingers[event.pointer] = event.localPosition;
    if (_fingers.length >= 2) _pinch();
  }

  void _onEnd(PointerEvent event) {
    if (_fingers.remove(event.pointer) == null) return;
    if (_fingers.length >= 2) {
      _startPinch();
    } else if (_fingers.length == 1 && _scale < _almostNormal) {
      setState(() {
        _scale = 1;
        _side = 0;
      });
    }
  }

  void _moveToSide(DragUpdateDetails details) {
    if (_fingers.length > 1) return;
    setState(() => _side = _limitSide(_side - details.delta.dx, _scale));
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerDown: _onDown,
      onPointerMove: _onMove,
      onPointerUp: _onEnd,
      onPointerCancel: _onEnd,
      child: RawGestureDetector(
        gestures: {
          _TwoFingersRecognizer:
              GestureRecognizerFactoryWithHandlers<_TwoFingersRecognizer>(
            _TwoFingersRecognizer.new,
            (_) {},
          ),
          if (_scale > 1)
            HorizontalDragGestureRecognizer:
                GestureRecognizerFactoryWithHandlers<
                    HorizontalDragGestureRecognizer>(
              () => HorizontalDragGestureRecognizer(
                supportedDevices: const {PointerDeviceKind.touch},
              ),
              (drag) => drag.onUpdate = _moveToSide,
            ),
        },
        child: LayoutBuilder(
          builder: (context, constraints) {
            _size = constraints.biggest;
            // The phone may have been turned since.
            _side = _limitSide(_side, _scale);
            final height = _size.height / _scale;
            return ClipRect(
              child: Transform(
                transform: Matrix4.identity()
                  ..setEntry(0, 0, _scale)
                  ..setEntry(1, 1, _scale)
                  ..setEntry(0, 3, -_side),
                child: OverflowBox(
                  alignment: Alignment.topLeft,
                  minWidth: _size.width,
                  maxWidth: _size.width,
                  minHeight: height,
                  maxHeight: height,
                  child: widget.child,
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

/// Takes the touch as soon as a second finger is down, so that a pinch never
/// opens a card, presses a button or scrolls the list.
class _TwoFingersRecognizer extends OneSequenceGestureRecognizer {
  _TwoFingersRecognizer()
      : super(supportedDevices: const {PointerDeviceKind.touch});

  int _down = 0;

  @override
  void addAllowedPointer(PointerDownEvent event) {
    super.addAllowedPointer(event);
    _down++;
    if (_down >= 2) resolve(GestureDisposition.accepted);
  }

  @override
  void handleEvent(PointerEvent event) {
    if (event is PointerUpEvent || event is PointerCancelEvent) {
      _down--;
      stopTrackingPointer(event.pointer);
    }
  }

  @override
  void rejectGesture(int pointer) {
    // Another gesture has this finger, but it is still down.
  }

  @override
  void didStopTrackingLastPointer(int pointer) {
    _down = 0;
    resolve(GestureDisposition.rejected);
  }

  @override
  String get debugDescription => 'two fingers';
}
