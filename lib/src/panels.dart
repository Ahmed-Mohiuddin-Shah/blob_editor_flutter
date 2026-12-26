/// Settings for each tool of the composition editor.
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons_300.dart';

import 'controls.dart';
import 'document.dart';
import 'editor_controller.dart';
import 'fonts.dart';
import 'ops.dart';
import 'render.dart';
import 'sizes.dart';
import 'stage.dart';

class AdjustPanel extends StatelessWidget {
  const AdjustPanel(this.ed, this.object, {super.key});
  final EditorController ed;
  final CompositionObject object;

  @override
  Widget build(BuildContext context) {
    final id = object.id;
    final scale = object.transform.scaleX.abs();
    final rotation = (object.transform.rotation + 180) % 360 - 180;
    // Small pictures start out enlarged, so they need more room above that.
    final longest = switch (object) {
      MediaObject(:final crop?) => math.max(crop.width, crop.height),
      _ => canvasSize * 1.0,
    };
    return Column(
      children: [
        // Logarithmic: small sizes need finer steps than large ones.
        RangeField(
          label: 'Size',
          display: '${(scale * 100).round()}%',
          min: math.log(0.05),
          max: math.log(math.max(10, 4 * canvasSize / longest)),
          value: math.log(math.max(0.05, scale)),
          onChanged: (v) => ed.edit(
            (d) => updateTransform(d, id, scaleX: math.exp(v), scaleY: math.exp(v)),
            'size:$id',
          ),
          onCommit: ed.commit,
        ),
        const SizedBox(height: 8),
        RangeField(
          label: 'Rotation',
          display: '${rotation.round()}°',
          min: -180,
          max: 180,
          value: rotation,
          onChanged: (v) =>
              ed.edit((d) => updateTransform(d, id, rotation: v), 'turn:$id'),
          onCommit: ed.commit,
        ),
      ],
    );
  }
}

/// Each slider moves one edge and leaves the other three alone, like the handles on the canvas.
class CropPanel extends StatelessWidget {
  const CropPanel(this.ed, this.object, this.natural, {super.key});
  final EditorController ed;
  final MediaObject object;
  final Size natural;

  @override
  Widget build(BuildContext context) {
    final Size(width: w, height: h) = natural;
    final c = object.crop ?? CropRect(x: 0, y: 0, width: w, height: h);
    final edges = (
      left: c.x,
      top: c.y,
      right: w - c.x - c.width,
      bottom: h - c.y - c.height,
    );
    final min = math.min(8.0, natural.shortestSide);
    void set({double? left, double? top, double? right, double? bottom}) {
      final l = left ?? edges.left, t = top ?? edges.top;
      ed.edit(
        (d) => updateCropInPlace(
          d,
          object.id,
          CropRect(
            x: l,
            y: t,
            width: w - l - (right ?? edges.right),
            height: h - t - (bottom ?? edges.bottom),
          ),
        ),
        'crop:${object.id}',
      );
    }

    Widget row(
      String label,
      double value,
      double total,
      double opposite,
      ValueChanged<double> onChanged,
    ) =>
        RangeField(
          label: label,
          display: '${(value / total * 100).round()}%',
          min: 0,
          max: math.max(0, total - opposite - min),
          value: value,
          onChanged: onChanged,
          onCommit: ed.commit,
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 8,
      children: [
        const Hint('Drag the handles on the picture, or trim each side here.'),
        row('Left', edges.left, w, edges.right, (v) => set(left: v)),
        row('Right', edges.right, w, edges.left, (v) => set(right: v)),
        row('Top', edges.top, h, edges.bottom, (v) => set(top: v)),
        row('Bottom', edges.bottom, h, edges.top, (v) => set(bottom: v)),
        BlobButton(
          label: 'Reset crop',
          onPressed: () {
            set(left: 0, top: 0, right: 0, bottom: 0);
            ed.commit();
          },
        ),
      ],
    );
  }
}

class CutoutPanel extends StatelessWidget {
  const CutoutPanel(
    this.ed,
    this.object, {
    super.key,
    required this.mode,
    required this.onMode,
    required this.brushSize,
    required this.onBrushSize,
    required this.points,
    required this.onKeepShape,
  });

  final EditorController ed;
  final MediaObject object;
  final StageMode mode;
  final ValueChanged<StageMode> onMode;
  final double brushSize;
  final ValueChanged<double> onBrushSize;
  final int points;
  final VoidCallback onKeepShape;

  @override
  Widget build(BuildContext context) {
    final id = object.id;
    final outline = object.outline;
    void setBorder(OutlineStyle? o, [String? gesture]) =>
        ed.edit((d) => setOutline(d, id, o), gesture);
    // Saved in source pixels, but chosen as it looks on the canvas; camera photos are drawn at a
    // quarter of their size or less. Drawing time grows with the saved width, hence the limit.
    final scale = math.max(0.01, object.transform.scaleX.abs());
    final widest = math.min(32.0, math.max(4.0, 64 * scale));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 8,
      children: [
        Segmented<StageMode>(
          segments: const [
            Segment(StageMode.erase, 'Erase', LucideIcons300.eraser),
            Segment(StageMode.restore, 'Restore', LucideIcons300.brush),
            Segment(StageMode.shape, 'Shape', LucideIcons300.pentagon),
          ],
          value: mode,
          onChanged: (m) => onMode(m == mode ? StageMode.select : m),
        ),
        if (mode == StageMode.erase || mode == StageMode.restore)
          RangeField(
            label: 'Brush size',
            min: 4,
            max: 120,
            value: brushSize,
            onChanged: onBrushSize,
          ),
        if (mode == StageMode.shape) ...[
          const Hint(
            'Tap around the part you want to keep. You need at least 3 points.',
          ),
          BlobButton(
            label: 'Keep this shape',
            onPressed: points < 3 ? null : onKeepShape,
          ),
        ],
        CheckField(
          label: 'White sticker border',
          value: outline != null,
          onChanged: (on) => setBorder(
            on
                ? OutlineStyle(color: '#ffffff', width: math.min(8, widest) / scale)
                : null,
          ),
        ),
        if (outline != null)
          RangeField(
            label: 'Border width',
            min: 2,
            max: widest,
            value: outline.width * scale,
            onChanged: (v) => setBorder(
              OutlineStyle(color: outline.color, width: v / scale),
              'border:$id',
            ),
            onCommit: ed.commit,
          ),
        // Always here: appearing during a stroke would move the canvas under the finger.
        BlobButton(
          label: 'Remove cutout',
          onPressed: object.maskAssetId == null
              ? null
              : () => ed.edit((d) => applyMask(d, id, null)),
        ),
      ],
    );
  }
}

class TextPanel extends StatefulWidget {
  const TextPanel(this.ed, this.object, {super.key, required this.focus});
  final EditorController ed;
  final TextObject object;
  final FocusNode focus;

  @override
  State<TextPanel> createState() => _TextPanelState();
}

class _TextPanelState extends State<TextPanel> {
  late final _text = TextEditingController(text: widget.object.text);

  @override
  void didUpdateWidget(TextPanel old) {
    super.didUpdateWidget(old);
    // Undo changes the document under the field.
    if (_text.text != widget.object.text) _text.text = widget.object.text;
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final style = BlobStyle.of(context);
    final ed = widget.ed;
    final TextObject(:id, style: look) = widget.object;
    void restyle(ObjectTextStyle s, [String? gesture]) =>
        ed.edit((d) => updateText(d, id, style: s), gesture);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 8,
      children: [
        TextField(
          controller: _text,
          focusNode: widget.focus,
          decoration: blobInput(style).copyWith(hintText: 'Your text'),
          style: TextStyle(
            fontFamily: memeFont,
            package: 'blob_editor',
            fontSize: 18,
            color: style.colors.foreground,
          ),
          cursorColor: style.primary,
          textInputAction: TextInputAction.done,
          onChanged: (v) => ed.edit((d) => updateText(d, id, text: v), 'text:$id'),
          onEditingComplete: () {
            ed.commit();
            widget.focus.unfocus();
          },
          onTapOutside: (_) {
            ed.commit();
            widget.focus.unfocus();
          },
        ),
        RangeField(
          label: 'Text size',
          min: 24,
          max: 220,
          value: widget.object.fontSize,
          onChanged: (v) =>
              ed.edit((d) => updateText(d, id, fontSize: v), 'text-size:$id'),
          onCommit: ed.commit,
        ),
        ColorField(
          label: 'Fill',
          value: look.fill,
          onChanged: (c) => restyle(look.copyWith(fill: c)),
        ),
        ColorField(
          label: 'Outline',
          value: look.stroke,
          onChanged: (c) => restyle(look.copyWith(stroke: c)),
        ),
        RangeField(
          label: 'Outline width',
          min: 0,
          max: 24,
          value: look.strokeWidth,
          onChanged: (v) =>
              restyle(look.copyWith(strokeWidth: v), 'text-outline:$id'),
          onCommit: ed.commit,
        ),
      ],
    );
  }
}

String _seconds(double ms) => '${(ms / 1000).toStringAsFixed(1)}s';

/// Play, scrub and trim, for GIFs and videos.
class Timeline extends StatelessWidget {
  const Timeline(this.ed, {super.key});
  final EditorController ed;

  static const _shortest = 100;

  @override
  Widget build(BuildContext context) {
    final duration = ed.doc!.durationMs;
    final keep = ed.primary?.keep ?? TimeRange(startMs: 0, endMs: duration);
    final head = math.min(ed.playheadMs, duration);
    final at = keep.startMs + head;
    return Semantics(
      container: true,
      explicitChildNodes: true,
      label: 'Timeline',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 4,
        children: [
          Row(
            children: [
              BlobIconButton(
                icon: ed.playing ? LucideIcons300.pause : LucideIcons300.play,
                label: ed.playing ? 'Pause' : 'Play',
                onPressed: ed.togglePlay,
              ),
              Expanded(
                child: BlobSlider(
                  label: 'Position',
                  value: head,
                  min: 0,
                  max: duration,
                  semanticValue: '${_seconds(head)} of ${_seconds(duration)}',
                  onChanged: ed.seek,
                ),
              ),
              ExcludeSemantics(
                child: Text(
                  '${_seconds(head)} / ${_seconds(duration)}',
                  style: TextStyle(
                    color: BlobStyle.of(context).colors.muted,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ],
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              spacing: 8,
              children: [
                BlobButton(
                  label: 'Start here',
                  onPressed: head < 1 || keep.endMs - at < _shortest
                      ? null
                      : () => ed.trim(at, keep.endMs),
                ),
                BlobButton(
                  label: 'End here',
                  onPressed: head < _shortest || at >= keep.endMs
                      ? null
                      : () => ed.trim(keep.startMs, at),
                ),
                BlobButton(label: 'Reset trim', onPressed: ed.resetTrim),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The sticker as it will look at each saved size.
class SizePreviews extends StatelessWidget {
  const SizePreviews(this.ed, {super.key, required this.axis});
  final EditorController ed;
  final Axis axis;

  static const _shown = [
    ('Chat', 'chat', 48.0),
    ('Thumbnail', 'thumbnail', 80.0),
    ('Full size', 'full', 136.0),
  ];

  @override
  Widget build(BuildContext context) {
    final style = BlobStyle.of(context);
    return Semantics(
      container: true,
      label: 'Size previews',
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Flex(
          direction: axis,
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: axis == Axis.horizontal
              ? CrossAxisAlignment.end
              : CrossAxisAlignment.center,
          spacing: 20,
          children: [
            for (final (label, size, side) in _shown)
              Column(
                mainAxisSize: MainAxisSize.min,
                spacing: 4,
                children: [
                  SizedBox.square(
                    dimension: side,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        Checkerboard(radius: style.radius(12), square: 6),
                        ClipRRect(
                          borderRadius: style.radius(12),
                          child: RepaintBoundary(
                            child: CustomPaint(
                              painter: _PreviewPainter(ed, ed.settled!),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Text.rich(
                    TextSpan(
                      text: '$label ',
                      children: [
                        TextSpan(
                          text: '${exportSizes[size]}px',
                          style: TextStyle(color: style.colors.muted),
                        ),
                      ],
                    ),
                    style: const TextStyle(fontSize: 12),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

class _PreviewPainter extends CustomPainter {
  _PreviewPainter(this.ed, this.doc) : images = ed.shownImages(doc);
  final EditorController ed;
  final CompositionDocument doc;
  final List<Object?> images;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / canvasSize);
    paintComposition(
      canvas,
      doc,
      ed.resolve,
      tMs: ed.paintMs,
      sizes: ed.sizeOf,
      borders: ed.borders,
    );
  }

  @override
  bool shouldRepaint(_PreviewPainter old) {
    if (!identical(doc, old.doc)) return true;
    for (var i = 0; i < images.length; i++) {
      if (!identical(images[i], old.images[i])) return true;
    }
    return false;
  }
}
