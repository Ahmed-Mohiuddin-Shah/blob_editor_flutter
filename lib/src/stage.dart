import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'chrome.dart';
import 'controls.dart';
import 'document.dart';
import 'editor_controller.dart';
import 'gestures.dart';
import 'mask.dart';
import 'ops.dart';
import 'render.dart';

/// What the stage does with touches.
enum StageMode { select, crop, erase, restore, shape }

/// Room around the canvas so handles on its edge are not cut off.
const double stageBleed = 10;

/// How close a finger has to be to a handle.
const double _reach = 28;

/// Unscaled size of an object, around its own centre.
Size _objectSize(CompositionObject o, EditorController ed) => switch (o) {
      TextObject() => textObjectSize(o),
      MediaObject(:final crop?) => Size(crop.width, crop.height),
      MediaObject() => ed.sizeOf(o.assetId) ?? Size.zero,
    };

Offset _rotate(Offset p, double radians) => Offset(
      p.dx * math.cos(radians) - p.dy * math.sin(radians),
      p.dx * math.sin(radians) + p.dy * math.cos(radians),
    );

double _radians(double degrees) => degrees * math.pi / 180;

/// A point of the object, given in halves of its size (-1..1), on the canvas.
Offset _onCanvas(CompositionObject o, Size size, Offset unit) {
  final t = o.transform;
  final local = Offset(
    unit.dx * size.width / 2 * t.scaleX,
    unit.dy * size.height / 2 * t.scaleY,
  );
  return Offset(t.x, t.y) + _rotate(local, _radians(t.rotation));
}

const _corners = [Offset(-1, -1), Offset(1, -1), Offset(1, 1), Offset(-1, 1)];
const _cropHandles = [
  ..._corners,
  Offset(0, -1),
  Offset(1, 0),
  Offset(0, 1),
  Offset(-1, 0),
];

class EditorStage extends StatefulWidget {
  const EditorStage({
    super.key,
    required this.controller,
    required this.mode,
    required this.brushSize,
    required this.shapePoints,
    required this.onShapePoint,
    required this.onSelect,
    required this.onEditText,
  });

  final EditorController controller;
  final StageMode mode;

  /// Radius in canvas units.
  final double brushSize;
  final List<Offset> shapePoints;
  final ValueChanged<Offset> onShapePoint;
  final ValueChanged<String?> onSelect;
  final ValueChanged<String> onEditText;

  @override
  State<EditorStage> createState() => _EditorStageState();
}

class _EditorStageState extends State<EditorStage> {
  /// Logical pixels per canvas unit.
  double _k = 1;
  Offset? _brush;

  /// The object being moved, as it was when the gesture began.
  CompositionObject? _held;
  Offset _from = Offset.zero;

  /// Set while the corner handle, not the object, is dragged.
  bool _byCorner = false;
  Offset? _cropHandle;

  EditorController get _ed => widget.controller;
  bool get _brushing =>
      widget.mode == StageMode.erase || widget.mode == StageMode.restore;

  Offset _point(Offset local) =>
      (local - const Offset(stageBleed, stageBleed)) / _k;

  CompositionObject? _objectAt(Offset p) {
    final slack = 8 / _k;
    for (final o in _ed.doc!.objects.reversed) {
      final t = o.transform;
      final size = _objectSize(o, _ed);
      final d = _rotate(p - Offset(t.x, t.y), -_radians(t.rotation));
      if (d.dx.abs() <= size.width / 2 * t.scaleX.abs() + slack &&
          d.dy.abs() <= size.height / 2 * t.scaleY.abs() + slack) {
        return o;
      }
    }
    return null;
  }

  MediaObject? get _cropping {
    final o = _ed.selected;
    return widget.mode == StageMode.crop && o is MediaObject ? o : null;
  }

  void _tap(Offset local) {
    final p = _point(local);
    switch (widget.mode) {
      case StageMode.shape:
        widget.onShapePoint(p);
      case StageMode.select:
        widget.onSelect(_objectAt(p)?.id);
      default:
        break;
    }
  }

  void _dragStart(Offset local) {
    final p = _point(local);
    _from = p;
    if (_brushing) {
      _brush = p;
      _ed.brushStart(
        p,
        widget.mode == StageMode.erase ? MaskBrush.remove : MaskBrush.add,
        widget.brushSize,
      );
      return;
    }
    if (_cropping case final o?) {
      final size = _objectSize(o, _ed);
      final near = _cropHandles
          .map((u) => (u, (_onCanvas(o, size, u) - p).distance * _k))
          .reduce((a, b) => b.$2 < a.$2 ? b : a);
      if (near.$2 <= _reach) {
        _cropHandle = near.$1;
        _held = o;
      }
      return;
    }
    if (widget.mode != StageMode.select) return;
    final selected = _ed.selected;
    if (selected != null) {
      final corner =
          _onCanvas(selected, _objectSize(selected, _ed), const Offset(1, 1));
      if ((corner - p).distance * _k <= _reach) {
        _byCorner = true;
        _held = selected;
        return;
      }
    }
    _held = _objectAt(p);
    if (_held case final o?) widget.onSelect(o.id);
  }

  void _dragUpdate(Offset local) {
    final p = _point(local);
    if (_brushing) {
      _brush = p;
      _ed.brushMove(p);
      return;
    }
    final o = _held;
    if (o == null) return;
    final t = o.transform;
    final centre = Offset(t.x, t.y);
    if (_cropHandle case final handle?) {
      _dragCrop(o as MediaObject, handle, p);
    } else if (_byCorner) {
      final a = _from - centre, b = p - centre;
      if (a.distance < 1) return;
      _transform(o, scale: b.distance / a.distance, turn: b.direction - a.direction);
    } else {
      final to = centre + p - _from;
      _ed.edit(
        (d) => updateTransform(d, o.id, x: to.dx, y: to.dy),
        'move:${o.id}',
      );
    }
  }

  /// Measured against the crop at the start, so the picture does not slide under the finger.
  void _dragCrop(MediaObject o, Offset handle, Offset p) {
    final natural = _ed.sizeOf(o.assetId);
    if (natural == null) return;
    final c = o.crop ??
        CropRect(x: 0, y: 0, width: natural.width, height: natural.height);
    final s = canvasToSource(o, natural, p);
    var (l, t, r, b) = (c.x, c.y, c.x + c.width, c.y + c.height);
    final min = math.min(8.0, natural.shortestSide);
    if (handle.dx < 0) l = s.dx.clamp(0, r - min);
    if (handle.dx > 0) r = s.dx.clamp(l + min, natural.width);
    if (handle.dy < 0) t = s.dy.clamp(0, b - min);
    if (handle.dy > 0) b = s.dy.clamp(t + min, natural.height);
    _ed.edit(
      (d) => updateCropInPlace(
        d,
        o.id,
        CropRect(x: l, y: t, width: r - l, height: b - t),
      ),
      'crop:${o.id}',
    );
  }

  void _transform(
    CompositionObject o, {
    required double scale,
    required double turn,
    Offset moved = Offset.zero,
  }) {
    final t = o.transform;
    final longest = _objectSize(o, _ed).longestSide * t.scaleX.abs();
    // Between a 16-pixel dot and far larger than the canvas.
    final k = longest <= 0
        ? 1.0
        : scale.clamp(
            math.min(1.0, 16 / longest),
            math.max(1.0, 16 * canvasSize / longest),
          );
    _ed.edit(
      (d) => updateTransform(
        d,
        o.id,
        x: t.x + moved.dx,
        y: t.y + moved.dy,
        scaleX: t.scaleX * k,
        scaleY: t.scaleY * k,
        rotation: t.rotation + turn * 180 / math.pi,
      ),
      'move:${o.id}',
    );
  }

  void _end() {
    _held = null;
    _byCorner = false;
    _cropHandle = null;
    if (_brush != null) {
      setState(() => _brush = null);
      _ed.brushEnd();
    } else {
      _ed.commit();
    }
  }

  @override
  Widget build(BuildContext context) {
    final style = BlobStyle.of(context);
    final selecting = widget.mode == StageMode.select;
    return LayoutBuilder(
      builder: (context, box) {
        final side = math.max(
          1.0,
          math.min(math.min(box.maxWidth, box.maxHeight) - 2 * stageBleed, 880.0),
        );
        _k = side / canvasSize;
        return Center(
          child: Semantics(
            container: true,
            label: 'Sticker canvas',
            child: SizedBox.square(
              dimension: side + 2 * stageBleed,
              child: StageGestures(
                immediate: _brushing,
                onTap: _tap,
                onDoubleTap: (local) {
                  final o = selecting ? _objectAt(_point(local)) : null;
                  o is TextObject ? widget.onEditText(o.id) : _tap(local);
                },
                onDragStart: _dragStart,
                onDragUpdate: _dragUpdate,
                onDragEnd: _end,
                onPinchStart: (centre) {
                  if (!selecting) return;
                  _held = _ed.selected ?? _objectAt(_point(centre));
                  if (_held case final o?) widget.onSelect(o.id);
                },
                onPinchUpdate: (scale, turn, moved) {
                  if (_held case final o?) {
                    _transform(o, scale: scale, turn: turn, moved: moved / _k);
                  }
                },
                onPinchEnd: _end,
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: Padding(
                        padding: const EdgeInsets.all(stageBleed),
                        child: Checkerboard(radius: style.radius(24)),
                      ),
                    ),
                    Positioned.fill(
                      child: CustomPaint(
                        painter: _StagePainter(
                          _ed,
                          mode: widget.mode,
                          k: _k,
                          radius: style.blocky ? 0 : 24,
                          accent: style.primary,
                          brush: _brush,
                          brushSize: widget.brushSize,
                          points: widget.shapePoints,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _StagePainter extends CustomPainter {
  _StagePainter(
    this.ed, {
    required this.mode,
    required this.k,
    required this.radius,
    required this.accent,
    required this.brush,
    required this.brushSize,
    required this.points,
  });

  final EditorController ed;
  final StageMode mode;
  final double k;
  final double radius;
  final Color accent;
  final Offset? brush;
  final double brushSize;
  final List<Offset> points;

  @override
  void paint(Canvas canvas, Size size) {
    var doc = ed.doc;
    if (doc == null) return;
    canvas.translate(stageBleed, stageBleed);
    final selected = ed.selected;
    final cropping =
        mode == StageMode.crop && selected is MediaObject ? selected : null;

    canvas.save();
    canvas.clipRRect(
      RRect.fromRectAndRadius(
        Offset.zero & Size.square(canvasSize * k),
        Radius.circular(radius),
      ),
    );
    canvas.scale(k);
    if (cropping != null) _paintUncropped(canvas, cropping);
    if (ed.painting) {
      doc = doc.copyWith(
        objects: [
          for (final o in doc.objects)
            o is MediaObject ? o.copyWith(clearOutline: true) : o,
        ],
      );
    }
    paintComposition(
      canvas,
      doc,
      ed.resolve,
      tMs: ed.paintMs,
      sizes: ed.sizeOf,
      borders: ed.painting ? null : ed.borders,
    );
    canvas.restore();

    final line = Paint()
      ..color = accent
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    if (cropping != null) {
      _paintFrame(canvas, cropping, line, _cropHandles);
    } else if (mode == StageMode.select && selected != null) {
      _paintFrame(canvas, selected, line, const [Offset(1, 1)]);
    }
    if (mode == StageMode.shape && points.isNotEmpty) {
      final at = [for (final p in points) p * k];
      canvas.drawPath(Path()..addPolygon(at, at.length > 2), line);
      for (final p in at) {
        canvas.drawCircle(p, 5, Paint()..color = accent);
      }
    }
    if (brush case final p?) {
      // Light under dark, so the ring shows on any picture.
      canvas
        ..drawCircle(p * k, brushSize * k, line..color = Colors.white..strokeWidth = 4)
        ..drawCircle(p * k, brushSize * k, line..color = accent..strokeWidth = 2);
    }
  }

  /// The whole picture, faint, to show what the crop leaves out.
  void _paintUncropped(Canvas canvas, MediaObject o) {
    final natural = ed.sizeOf(o.assetId);
    final image = ed.resolve(o.assetId);
    if (natural == null || image == null) return;
    final c = o.crop ??
        CropRect(x: 0, y: 0, width: natural.width, height: natural.height);
    canvas
      ..save()
      ..translate(o.transform.x, o.transform.y)
      ..rotate(_radians(o.transform.rotation))
      ..scale(o.transform.scaleX, o.transform.scaleY)
      ..drawImageRect(
        image,
        Offset.zero & imageSize(image),
        Offset(-c.x - c.width / 2, -c.y - c.height / 2) & natural,
        Paint()
          ..color = const Color(0x4D000000)
          ..filterQuality = FilterQuality.medium,
      )
      ..restore();
  }

  void _paintFrame(
    Canvas canvas,
    CompositionObject o,
    Paint line,
    List<Offset> handles,
  ) {
    final size = _objectSize(o, ed);
    canvas.drawPath(
      Path()
        ..addPolygon([for (final u in _corners) _onCanvas(o, size, u) * k], true),
      line,
    );
    for (final u in handles) {
      final p = _onCanvas(o, size, u) * k;
      canvas
        ..drawCircle(p, 8, Paint()..color = Colors.white)
        ..drawCircle(p, 8, line);
    }
  }

  @override
  bool shouldRepaint(_StagePainter old) => true;
}

/// Stands for transparency behind a canvas.
class Checkerboard extends StatelessWidget {
  const Checkerboard({super.key, required this.radius, this.square = 10});

  final BorderRadius radius;
  final double square;

  @override
  Widget build(BuildContext context) => RepaintBoundary(
        child: ClipRRect(
          borderRadius: radius,
          child: CustomPaint(
            size: Size.infinite,
            painter: _CheckerPainter(BlobStyle.of(context).colors, square),
          ),
        ),
      );
}

class _CheckerPainter extends CustomPainter {
  _CheckerPainter(BlobChromeColors colors, this.square) : dark = colors.isDark;

  final bool dark;
  final double square;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = dark ? const Color(0xFF1A1A1A) : Colors.white,
    );
    final cells = <Offset>[];
    for (var y = 0; y * square < size.height; y++) {
      for (var x = y % 2; x * square < size.width; x += 2) {
        cells.add(Offset((x + 0.5) * square, (y + 0.5) * square));
      }
    }
    canvas.drawPoints(
      ui.PointMode.points,
      cells,
      Paint()
        ..color = dark ? const Color(0xFF2B2B2B) : const Color(0xFFE2E2E2)
        ..strokeWidth = square,
    );
  }

  @override
  bool shouldRepaint(_CheckerPainter old) =>
      dark != old.dark || square != old.square;
}
