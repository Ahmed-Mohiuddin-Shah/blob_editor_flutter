import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

/// Touch handling for both canvases: tap, one-finger drag, and two-finger move, resize and turn.
///
/// It takes every touch that starts on it, so a page around the editor does not scroll instead.
class StageGestures extends StatefulWidget {
  const StageGestures({
    super.key,
    required this.child,
    this.immediate = false,
    this.onTap,
    this.onDoubleTap,
    this.onDragStart,
    this.onDragUpdate,
    this.onDragEnd,
    this.onPinchStart,
    this.onPinchUpdate,
    this.onPinchEnd,
  });

  final Widget child;

  /// Start a drag on touch down, for brushes. Extra fingers are ignored.
  final bool immediate;
  final ValueChanged<Offset>? onTap;
  final ValueChanged<Offset>? onDoubleTap;

  /// Where the finger went down, before the movement that made it a drag.
  final ValueChanged<Offset>? onDragStart;
  final ValueChanged<Offset>? onDragUpdate;
  final VoidCallback? onDragEnd;
  final ValueChanged<Offset>? onPinchStart;

  /// Everything is relative to the start of the pinch: size factor, turn in radians, and movement.
  final void Function(double scale, double turn, Offset moved)? onPinchUpdate;
  final VoidCallback? onPinchEnd;

  @override
  State<StageGestures> createState() => _StageGesturesState();
}

enum _Phase { idle, pressed, drag, pinch, rest }

class _StageGesturesState extends State<StageGestures> {
  final _fingers = <int, Offset>{};
  _Phase _phase = _Phase.idle;
  late Offset _down;
  late Offset _pinchCentre;
  late Offset _pinchSpan;
  double _turn = 0;
  double _lastAngle = 0;
  Duration _lastTapAt = Duration.zero;
  Offset? _lastTap;

  Offset get _span {
    final p = _fingers.values.toList();
    return p[1] - p[0];
  }

  Offset get _centre {
    final p = _fingers.values.toList();
    return (p[0] + p[1]) / 2;
  }

  void _onDown(PointerDownEvent e) {
    if (e.kind == PointerDeviceKind.mouse && e.buttons != kPrimaryButton) return;
    if (_fingers.length >= 2 || (widget.immediate && _fingers.isNotEmpty)) return;
    _fingers[e.pointer] = e.localPosition;
    if (_fingers.length == 1) {
      _down = e.localPosition;
      _phase = _Phase.pressed;
      if (widget.immediate) {
        _phase = _Phase.drag;
        widget.onDragStart?.call(_down);
      }
      return;
    }
    if (_phase == _Phase.drag) widget.onDragEnd?.call();
    _phase = _Phase.pinch;
    _pinchCentre = _centre;
    _pinchSpan = _span;
    _turn = 0;
    _lastAngle = _pinchSpan.direction;
    widget.onPinchStart?.call(_pinchCentre);
  }

  void _onMove(PointerMoveEvent e) {
    if (!_fingers.containsKey(e.pointer)) return;
    _fingers[e.pointer] = e.localPosition;
    switch (_phase) {
      case _Phase.pressed:
        final slop = e.kind == PointerDeviceKind.touch ? 8 : 3;
        if ((e.localPosition - _down).distance < slop) return;
        _phase = _Phase.drag;
        widget.onDragStart?.call(_down);
        widget.onDragUpdate?.call(e.localPosition);
      case _Phase.drag:
        widget.onDragUpdate?.call(e.localPosition);
      case _Phase.pinch:
        final span = _span;
        // Step by step, so the turn does not jump when the angle passes 180 degrees.
        var step = span.direction - _lastAngle;
        if (step > 3.14159265) step -= 6.28318531;
        if (step < -3.14159265) step += 6.28318531;
        _turn += step;
        _lastAngle = span.direction;
        if (_pinchSpan.distance < 1) return;
        widget.onPinchUpdate?.call(
          span.distance / _pinchSpan.distance,
          _turn,
          _centre - _pinchCentre,
        );
      case _Phase.idle || _Phase.rest:
        break;
    }
  }

  void _onUp(PointerEvent e) {
    if (_fingers.remove(e.pointer) == null) return;
    switch (_phase) {
      case _Phase.pressed when e is PointerUpEvent:
        final last = _lastTap;
        final twice = last != null &&
            e.timeStamp - _lastTapAt < kDoubleTapTimeout &&
            (e.localPosition - last).distance < kDoubleTapSlop;
        _lastTap = twice ? null : e.localPosition;
        _lastTapAt = e.timeStamp;
        (twice ? widget.onDoubleTap ?? widget.onTap : widget.onTap)
            ?.call(e.localPosition);
      case _Phase.drag:
        widget.onDragEnd?.call();
      case _Phase.pinch:
        widget.onPinchEnd?.call();
      default:
        break;
    }
    // After a pinch, the finger still down does nothing until it lifts.
    _phase = _fingers.isEmpty ? _Phase.idle : _Phase.rest;
  }

  @override
  Widget build(BuildContext context) => RawGestureDetector(
        behavior: HitTestBehavior.opaque,
        gestures: {
          EagerGestureRecognizer:
              GestureRecognizerFactoryWithHandlers<EagerGestureRecognizer>(
            EagerGestureRecognizer.new,
            (_) {},
          ),
        },
        child: Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: _onDown,
          onPointerMove: _onMove,
          onPointerUp: _onUp,
          onPointerCancel: _onUp,
          child: widget.child,
        ),
      );
}
