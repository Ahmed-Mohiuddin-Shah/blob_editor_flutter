import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';

import 'document.dart';
import 'fonts.dart';
import 'mask.dart';
import 'sizes.dart';

typedef AssetResolver = ui.Image? Function(String assetId);

/// Real size of an asset whose bitmap was decoded smaller. Crops are always in real pixels.
typedef AssetSizeResolver = Size? Function(String assetId);

/// `#RRGGBB` to a colour; null for `transparent` or anything else.
Color? parseHexColor(String v) {
  if (v.length != 7 || !v.startsWith('#')) return null;
  final n = int.tryParse(v.substring(1), radix: 16);
  return n == null ? null : Color(0xFF000000 | n);
}

final _smooth = Paint()..filterQuality = FilterQuality.medium;

/// Finished sticker borders, kept while nothing they depend on changes. They are slow to draw.
class BorderCache {
  final _entries = <String, ({List<Object?> deps, _Border border})>{};

  _Border _get(String id, List<Object?> deps, _Border Function() build) {
    final hit = _entries[id];
    if (hit != null) {
      var same = true;
      for (var i = 0; i < deps.length; i++) {
        if (deps[i] != hit.deps[i]) same = false;
      }
      if (same) return hit.border;
      hit.border.image.dispose();
    }
    final border = build();
    _entries[id] = (deps: deps, border: border);
    return border;
  }

  void clear() {
    for (final e in _entries.values) {
      e.border.image.dispose();
    }
    _entries.clear();
  }
}

/// [image] covers the crop plus [pad] source pixels on every side.
typedef _Border = ({ui.Image image, double pad});

/// Crop and mask, centred on the origin, in source pixels.
void _drawCutout(
  Canvas canvas,
  MediaObject obj,
  ui.Image image,
  ui.Image? mask,
  Size natural,
  Rect crop,
) {
  final kx = image.width / natural.width;
  final ky = image.height / natural.height;
  final src = Rect.fromLTWH(
    crop.left * kx,
    crop.top * ky,
    crop.width * kx,
    crop.height * ky,
  );
  final dst = Rect.fromCenter(
    center: Offset.zero,
    width: crop.width,
    height: crop.height,
  );
  if (mask == null) {
    canvas.drawImageRect(image, src, dst, _smooth);
    return;
  }
  canvas.saveLayer(dst.inflate(1), Paint());
  canvas.drawImageRect(image, src, dst, _smooth);
  // In a layer of its own, so it also clears the soft pixels along the picture's edge.
  canvas.saveLayer(null, Paint()..blendMode = BlendMode.dstIn);
  canvas.drawImageRect(
    mask,
    maskSourceRect(imageSize(mask), natural, obj.crop),
    dst,
    _smooth,
  );
  canvas
    ..restore()
    ..restore();
}

/// The cutout stamped around rings, then tinted.
_Border _buildBorder(
  MediaObject obj,
  ui.Image image,
  ui.Image? mask,
  Size natural,
  Rect crop,
  double k,
) {
  final w = math.max(1, (crop.width * k).ceil());
  final h = math.max(1, (crop.height * k).ceil());
  final shapeRecorder = ui.PictureRecorder();
  final shapeCanvas = Canvas(shapeRecorder)
    ..translate(w / 2, h / 2)
    ..scale(k);
  _drawCutout(shapeCanvas, obj, image, mask, natural, crop);
  final shapePicture = shapeRecorder.endRecording();
  final shape = shapePicture.toImageSync(w, h);
  shapePicture.dispose();

  final width = obj.outline!.width * k;
  final pad = width.ceil() + 1;
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder)
    ..saveLayer(
      null,
      Paint()
        ..colorFilter = ColorFilter.mode(
          parseHexColor(obj.outline!.color) ?? const Color(0xFFFFFFFF),
          BlendMode.srcIn,
        ),
    );
  for (final radius in [width, width * 2 / 3, width / 3]) {
    final steps = math.max(8, (2 * math.pi * radius / 1.5).ceil());
    for (var i = 0; i < steps; i++) {
      final a = i / steps * 2 * math.pi;
      canvas.drawImage(
        shape,
        Offset(pad + math.cos(a) * radius, pad + math.sin(a) * radius),
        Paint(),
      );
    }
  }
  canvas.restore();
  final picture = recorder.endRecording();
  final out = picture.toImageSync(w + pad * 2, h + pad * 2);
  picture.dispose();
  shape.dispose();
  return (image: out, pad: pad / k);
}

/// Power of two, so a border is not rebuilt on every step of a pinch.
double _borderScale(MediaObject obj, Rect crop) {
  final s = math.max(0.01, obj.transform.scaleX.abs());
  final wanted = math.pow(2, (math.log(s) / math.ln2).ceil()).toDouble();
  return math.min(math.min(1, wanted), 2048 / crop.longestSide);
}

void _drawMedia(
  Canvas canvas,
  MediaObject obj,
  AssetResolver resolver,
  AssetSizeResolver? sizes,
  BorderCache? borders,
) {
  final image = resolver(obj.assetId);
  if (image == null) return;
  final natural = sizes?.call(obj.assetId) ?? imageSize(image);
  final maskId = obj.maskAssetId;
  final mask = maskId == null ? null : resolver(maskId);
  final c = obj.crop;
  final crop = c == null
      ? Offset.zero & natural
      : Rect.fromLTWH(c.x, c.y, c.width, c.height);

  canvas.save();
  canvas.translate(obj.transform.x, obj.transform.y);
  canvas.rotate(obj.transform.rotation * math.pi / 180);
  canvas.scale(obj.transform.scaleX, obj.transform.scaleY);

  final outline = obj.outline;
  if (outline != null && outline.width > 0) {
    final k = _borderScale(obj, crop);
    _Border build() => _buildBorder(obj, image, mask, natural, crop, k);
    final border = borders?._get(
          obj.id,
          [image, mask, crop, outline.color, outline.width, k],
          build,
        ) ??
        build();
    canvas.drawImageRect(
      border.image,
      Offset.zero & imageSize(border.image),
      Rect.fromLTWH(
        -crop.width / 2 - border.pad,
        -crop.height / 2 - border.pad,
        border.image.width / k,
        border.image.height / k,
      ),
      _smooth,
    );
    if (borders == null) border.image.dispose();
  }
  _drawCutout(canvas, obj, image, mask, natural, crop);
  canvas.restore();
}

TextPainter _textPainter(TextObject obj, {Color? color, Paint? foreground}) =>
    TextPainter(
      text: TextSpan(
        // Canvas text on the web is always one line.
        text: obj.text.replaceAll(RegExp(r'[\r\n]+'), ' '),
        style: TextStyle(
          fontFamily: isMemeFont(obj.font) ? memeFont : obj.font,
          package: isMemeFont(obj.font) ? 'blob_editor' : null,
          fontSize: obj.fontSize,
          color: color,
          foreground: foreground,
        ),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();

/// Area of a text object around its own centre, before position, rotation and scale.
Size textObjectSize(TextObject obj) {
  final tp = _textPainter(obj);
  final width = tp.width;
  tp.dispose();
  return Size(
    math.max(obj.fontSize / 2, width) + obj.style.strokeWidth,
    obj.fontSize * 1.2 + obj.style.strokeWidth,
  );
}

void _drawText(Canvas canvas, TextObject obj) {
  canvas.save();
  canvas.translate(obj.transform.x, obj.transform.y);
  canvas.rotate(obj.transform.rotation * math.pi / 180);
  canvas.scale(obj.transform.scaleX, obj.transform.scaleY);

  void paint(TextPainter tp) {
    final line = tp.computeLineMetrics().firstOrNull;
    if (line != null) {
      final em = isMemeFont(obj.font)
          ? memeFontBaseline
          : (line.ascent - line.descent) / (2 * (line.ascent + line.descent));
      tp.paint(
        canvas,
        Offset(-tp.width / 2, em * obj.fontSize - line.baseline),
      );
    }
    tp.dispose();
  }

  if (obj.style.strokeWidth > 0) {
    paint(
      _textPainter(
        obj,
        foreground: Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = obj.style.strokeWidth
          ..color = parseHexColor(obj.style.stroke) ?? const Color(0xFF000000)
          ..strokeJoin = StrokeJoin.round,
      ),
    );
  }
  paint(
    _textPainter(
      obj,
      color: parseHexColor(obj.style.fill) ?? const Color(0xFFFFFFFF),
    ),
  );
  canvas.restore();
}

/// Draws one frame on a 1024 by 1024 canvas. Stage, previews and exports all go through this.
void paintComposition(
  Canvas canvas,
  CompositionDocument doc,
  AssetResolver resolver, {
  double tMs = 0,
  AssetSizeResolver? sizes,
  BorderCache? borders,
}) {
  final t = doc.durationMs > 0 ? tMs : 0.0;
  final background = parseHexColor(doc.canvas.background);
  if (background != null) {
    canvas.drawRect(
      const Rect.fromLTWH(0, 0, canvasSize * 1.0, canvasSize * 1.0),
      Paint()..color = background,
    );
  }
  for (final obj in doc.objects) {
    switch (obj) {
      case MediaObject():
        if (obj.keep != null && mapCompToSource(obj.keep, t) == null) continue;
        _drawMedia(canvas, obj, resolver, sizes, borders);
      case TextObject():
        _drawText(canvas, obj);
    }
  }
}

Future<ui.Image> renderFrameImage(
  CompositionDocument doc,
  AssetResolver resolver,
  double tMs, {
  AssetSizeResolver? sizes,
}) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder)
    ..clipRect(const Rect.fromLTWH(0, 0, canvasSize * 1.0, canvasSize * 1.0));
  paintComposition(canvas, doc, resolver, tMs: tMs, sizes: sizes);
  final picture = recorder.endRecording();
  try {
    return await picture.toImage(canvasSize, canvasSize);
  } finally {
    picture.dispose();
  }
}

Future<ui.Image> renderFullImage(
  CompositionDocument doc,
  AssetResolver resolver, {
  AssetSizeResolver? sizes,
}) =>
    renderFrameImage(doc, resolver, 0, sizes: sizes);

Future<Uint8List> imageToPng(ui.Image image) async {
  final bd = await image.toByteData(format: ui.ImageByteFormat.png);
  if (bd == null) throw StateError('png encode failed');
  return bd.buffer.asUint8List();
}

Future<Uint8List> _scalePng(ui.Image source, int size) async {
  if (size == source.width) return imageToPng(source);
  final recorder = ui.PictureRecorder();
  Canvas(recorder).drawImageRect(
    source,
    Offset.zero & imageSize(source),
    Rect.fromLTWH(0, 0, size.toDouble(), size.toDouble()),
    _smooth,
  );
  final picture = recorder.endRecording();
  final scaled = await picture.toImage(size, size);
  picture.dispose();
  try {
    return await imageToPng(scaled);
  } finally {
    scaled.dispose();
  }
}

/// The first media object's cutout mask as a PNG in source space, or null when it has none.
/// White = keep, alpha carries the cut. The outline is not included; it lives in the document.
Future<Uint8List?> renderMaskPng(
  CompositionDocument doc,
  AssetResolver resolver,
) async {
  final media = doc.objects.whereType<MediaObject>().firstOrNull;
  final id = media?.maskAssetId;
  final mask = id == null ? null : resolver(id)?.clone();
  if (mask == null) return null;
  try {
    return await imageToPng(mask);
  } finally {
    mask.dispose();
  }
}

/// One full render, then scaled. What the editor shows is what this returns.
Future<ExportPayload> renderExports(
  CompositionDocument doc,
  AssetResolver resolver, {
  AssetSizeResolver? sizes,
  List<ExportAsset> assets = const [],
}) async {
  final image = await renderFullImage(doc, resolver, sizes: sizes);
  try {
    return ExportPayload(
      document: doc,
      assets: assets,
      chat: await _scalePng(image, exportSizes['chat']!),
      thumbnail: await _scalePng(image, exportSizes['thumbnail']!),
      full: await _scalePng(image, exportSizes['full']!),
      mask: await renderMaskPng(doc, resolver),
      background: doc.canvas.background,
    );
  } finally {
    image.dispose();
  }
}
