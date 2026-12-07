import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Calls [onPinch] once per pinch on [child], as Photos resizes its grid:
/// bigger when the fingers move apart, smaller when they come together.
///
/// A [Listener], not a scale [GestureDetector]: it only listens, without
/// joining the gesture arena, so the page still scrolls under the fingers.
class PinchToResize extends StatefulWidget {
  const PinchToResize({super.key, required this.onPinch, required this.child});

  /// Resizes; whether anything changed, not being at that end already, for
  /// the tap felt.
  final bool Function({required bool bigger}) onPinch;
  final Widget child;

  @override
  State<PinchToResize> createState() => _PinchToResizeState();
}

class _PinchToResizeState extends State<PinchToResize> {
  final Map<int, Offset> _fingers = <int, Offset>{};
  double? _startSpread;

  /// How far apart the fingers must go, or come together, as a share of
  /// where they started.
  static const double _step = 1.3;

  double get _spread {
    final List<Offset> at = _fingers.values.toList();
    return (at[0] - at[1]).distance;
  }

  void _down(PointerDownEvent event) {
    _fingers[event.pointer] = event.position;
    // Two fingers start a pinch; a third doesn't start another.
    _startSpread = _fingers.length == 2 ? _spread : null;
  }

  void _move(PointerMoveEvent event) {
    if (!_fingers.containsKey(event.pointer)) {
      return;
    }
    _fingers[event.pointer] = event.position;
    final double? start = _startSpread;
    // Only set while two fingers are down.
    if (start == null || start == 0) {
      return;
    }
    final double scale = _spread / start;
    if (scale >= _step || scale <= 1 / _step) {
      // Once per pinch: lifting the fingers starts the next.
      _startSpread = null;
      if (widget.onPinch(bigger: scale > 1)) {
        HapticFeedback.selectionClick();
      }
    }
  }

  void _up(PointerEvent event) {
    _fingers.remove(event.pointer);
    _startSpread = null;
  }

  @override
  Widget build(BuildContext context) => Listener(
    onPointerDown: _down,
    onPointerMove: _move,
    onPointerUp: _up,
    onPointerCancel: _up,
    child: widget.child,
  );
}
