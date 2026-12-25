/// Mask geometry shared by stage and render. Mirrors `blob-editor` (TS) `core/mask.ts`.
///
/// A mask covers the whole source image (any resolution, same proportions) and never includes the
/// outline. Masks saved before 0.2 / npm 0.5 were exactly crop-sized; those are still read as such.
library;

import 'dart:math' as math;
import 'dart:ui' as ui;
import 'dart:ui' show Canvas, Offset, Paint, Path, Rect, Size;

import 'document.dart';

enum MaskBrush { add, remove }

/// Longest mask edge. Undo keeps several masks, so full-resolution photos would use too much memory.
const int maxMaskEdge = 2048;

/// Old-style mask: exactly the size of the crop, and the crop is not the whole image.
bool isLegacyMask(Size mask, Size natural, CropRect? crop) {
  if (crop == null || mask == natural) return false;
  return mask.width == math.max(1, crop.width.round()) &&
      mask.height == math.max(1, crop.height.round());
}

/// Part of the mask bitmap that covers [crop].
Rect maskSourceRect(Size mask, Size natural, CropRect? crop) {
  if (crop == null || isLegacyMask(mask, natural, crop)) {
    return Offset.zero & mask;
  }
  final kx = mask.width / natural.width;
  final ky = mask.height / natural.height;
  return Rect.fromLTWH(
    crop.x * kx,
    crop.y * ky,
    crop.width * kx,
    crop.height * ky,
  );
}

double _nonZero(double v) => v.abs() < 0.01 ? (v < 0 ? -0.01 : 0.01) : v;

/// Canvas-space point to source-image pixel, undoing position, rotation, scale and crop.
Offset canvasToSource(MediaObject media, Size natural, Offset p) {
  final t = media.transform;
  final a = -t.rotation * math.pi / 180;
  final d = p - Offset(t.x, t.y);
  final lx = (d.dx * math.cos(a) - d.dy * math.sin(a)) / _nonZero(t.scaleX);
  final ly = (d.dx * math.sin(a) + d.dy * math.cos(a)) / _nonZero(t.scaleY);
  final c = media.crop ??
      CropRect(x: 0, y: 0, width: natural.width, height: natural.height);
  return Offset(lx + c.width / 2 + c.x, ly + c.height / 2 + c.y);
}

final _white = Paint()..color = const ui.Color(0xFFFFFFFF);

/// Draws in source pixels onto a new mask bitmap.
ui.Image _paintMask(Size natural, void Function(Canvas canvas, Rect all) draw) {
  final k = math.min(1.0, maxMaskEdge / natural.longestSide);
  final w = math.max(1, (natural.width * k).round());
  final h = math.max(1, (natural.height * k).round());
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder)
    ..scale(w / natural.width, h / natural.height);
  draw(canvas, Offset.zero & natural);
  final picture = recorder.endRecording();
  final image = picture.toImageSync(w, h);
  picture.dispose();
  return image;
}

void _drawBase(Canvas canvas, ui.Image? prev, Rect all) {
  if (prev == null) {
    canvas.drawRect(all, _white);
  } else {
    canvas.drawImageRect(prev, Offset.zero & imageSize(prev), all, Paint());
  }
}

Size imageSize(ui.Image i) => Size(i.width.toDouble(), i.height.toDouble());

/// One whole stroke on a new mask, so undo can return to [prev]. Points and radius are source pixels.
ui.Image drawMaskStroke(
  ui.Image? prev,
  Size natural,
  List<Offset> points,
  double radius,
  MaskBrush mode,
) =>
    _paintMask(natural, (canvas, all) {
      _drawBase(canvas, prev, all);
      if (points.isEmpty) return;
      final paint = Paint()
        ..color = const ui.Color(0xFFFFFFFF)
        ..blendMode =
            mode == MaskBrush.add ? ui.BlendMode.srcOver : ui.BlendMode.dstOut
        ..strokeWidth = radius * 2
        ..strokeCap = ui.StrokeCap.round
        ..strokeJoin = ui.StrokeJoin.round;
      if (points.length == 1) {
        canvas.drawCircle(points.first, radius, paint);
      } else {
        canvas.drawPath(
          Path()..addPolygon(points, false),
          paint..style = ui.PaintingStyle.stroke,
        );
      }
    });

/// Keep only what is inside the closed polygon, on a new mask.
ui.Image drawMaskPolygon(ui.Image? prev, Size natural, List<Offset> points) =>
    _paintMask(natural, (canvas, all) {
      canvas.clipPath(Path()..addPolygon(points, true));
      _drawBase(canvas, prev, all);
    });

/// Rewrite a crop-sized mask in source space so later crop edits do not move it.
ui.Image expandLegacyMask(ui.Image mask, Size natural, CropRect crop) =>
    _paintMask(natural, (canvas, all) {
      final to = Rect.fromLTWH(crop.x, crop.y, crop.width, crop.height);
      canvas
        ..drawRect(all, _white)
        ..drawRect(to, Paint()..blendMode = ui.BlendMode.clear)
        ..drawImageRect(mask, Offset.zero & imageSize(mask), to, Paint());
    });
