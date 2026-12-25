import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons_300.dart';

import '../chrome.dart';
import '../controls.dart';
import '../errors.dart';
import '../frame.dart';
import '../gestures.dart';
import '../history.dart';
import '../stage.dart' show Checkerboard, stageBleed;
import 'document.dart';
import 'ops.dart';
import 'render.dart';
import 'validate.dart';

enum _Section { stickers, grid, adjust, page }

const _sections = [
  ToolItem(_Section.stickers, 'Stickers', LucideIcons300.sticker),
  ToolItem(_Section.grid, 'Grid', LucideIcons300.grid3x3),
  ToolItem(_Section.adjust, 'Adjust', LucideIcons300.move),
  ToolItem(_Section.page, 'Page', LucideIcons300.file),
];

const _minMm = 8.0;

/// Drop-in print sheet editor. Give it a bounded height.
class PrintLayout extends StatefulWidget {
  const PrintLayout({
    super.key,
    required this.assets,
    required this.resolveAsset,
    required this.onExport,
    this.document,
    this.primary = blobPink,
    this.secondary = blobOrange,
    this.onPrimary = Colors.white,
    this.onSecondary = Colors.white,
    this.blocky = false,
    this.themeMode = BlobThemeMode.system,
    this.title,
    this.exportLabel,
    this.cancelLabel,
    this.trayActions,
    this.onCancel,
    this.onDirtyChange,
  });

  /// Stickers to choose from. Add to it at any time; the layout is kept.
  final List<PrintAssetMeta> assets;

  /// Decoded picture for an id. You still own the image; dispose it after this widget is gone.
  final Future<ui.Image?> Function(String assetId) resolveAsset;
  final Map<String, dynamic>? document;
  final Color primary;
  final Color secondary;
  final Color onPrimary;
  final Color onSecondary;
  final bool blocky;
  final BlobThemeMode themeMode;
  final Widget? title;
  final String? exportLabel;
  final String? cancelLabel;

  /// Shown above the stickers, e.g. an "Add stickers" button.
  final Widget? trayActions;

  /// May return a future: the button stays busy until it completes. Throw a `BlobEditorException`
  /// to show its message in the editor.
  final FutureOr<void> Function(PrintExportPayload payload) onExport;
  final VoidCallback? onCancel;

  /// True while there are edits that [onExport] has not received.
  final ValueChanged<bool>? onDirtyChange;

  @override
  State<PrintLayout> createState() => _PrintLayoutState();
}

class _PrintLayoutState extends State<PrintLayout> {
  final _history = History<PrintDocument>();
  late PrintDocument _saved;
  bool _dirty = false;
  String? _notice;
  String? _selectedId;
  _Section? _section = _Section.stickers;
  final _images = <String, ui.Image>{};
  final _loading = <String, Future<void>>{};
  int _rows = 3;
  int _cols = 3;
  bool _busy = false;

  /// Logical pixels per millimetre.
  double _k = 1;
  PrintItem? _held;
  Offset _from = Offset.zero;
  bool _resizing = false;

  PrintDocument get _doc => _history.present!;
  PrintItem? get _selected =>
      _selectedId == null ? null : findPrintItem(_doc, _selectedId!);
  double get _maxWidth => math.min(_doc.page.widthMm, _doc.page.heightMm);

  @override
  void initState() {
    super.initState();
    var doc = createEmptyPrintDocument(pageA4());
    if (widget.document != null) {
      try {
        doc = validatePrintDocument(widget.document);
      } on PrintValidationError {
        _notice = "The saved layout couldn't be read, so this is an empty page.";
      }
    }
    _history.reset(doc);
    _saved = doc;
    _loadAll();
  }

  @override
  void didUpdateWidget(PrintLayout old) {
    super.didUpdateWidget(old);
    _loadAll();
  }

  void _loadAll() {
    for (final a in widget.assets) {
      unawaited(_load(a.id));
    }
  }

  /// Once per id, however often the host rebuilds. A failure is tried again on export.
  Future<void> _load(String id) => _loading[id] ??= () async {
        ui.Image? image;
        try {
          image = await widget.resolveAsset(id);
        } catch (_) {
          // Shown as a named box on the page.
        }
        if (!mounted) return;
        if (image == null) {
          unawaited(_loading.remove(id));
        } else {
          setState(() => _images[id] = image!);
        }
      }();

  void _changed() {
    if (!mounted) return;
    setState(() {});
    final dirty = !identical(_doc, _saved);
    if (dirty == _dirty) return;
    _dirty = dirty;
    widget.onDirtyChange?.call(dirty);
  }

  void _edit(PrintDocument Function(PrintDocument d) change, [String? gesture]) {
    if (_busy) return;
    _history.update(change(_doc), gesture);
    _changed();
  }

  void _step(VoidCallback move) {
    move();
    _changed();
  }

  void _add(String assetId) {
    // Step each new sticker so it does not land exactly on the last one.
    final off = (_doc.items.length % 8) * 6.0;
    final m = _doc.page.marginMm;
    final id = newPrintItemId();
    _selectedId = id;
    _edit(
      (d) => addPrintItem(
        d,
        id: id,
        assetId: assetId,
        widthMm: 40,
        xMm: m.left + off,
        yMm: m.top + off,
      ),
    );
  }

  String _labelOf(String assetId) =>
      widget.assets.where((a) => a.id == assetId).firstOrNull?.label ??
      'Sticker';

  Future<void> _export() async {
    if (_busy) return;
    _history.commit();
    final doc = _doc;
    setState(() {
      _busy = true;
      _notice = null;
    });
    try {
      for (final id in {for (final i in doc.items) i.assetId}) {
        if (_images[id] == null) await _load(id);
        if (_images[id] == null) {
          throw BlobEditorException(
            '"${_labelOf(id)}" couldn\'t be loaded. Try again, or remove it from the page.',
          );
        }
      }
      final png = await renderPrintPng(doc, (id) => _images[id], dpi: 96);
      if (!mounted) return;
      await widget.onExport(PrintExportPayload(document: doc, previewPng: png));
      _saved = doc;
    } catch (e, s) {
      if (e is! BlobEditorException) {
        debugPrint('blob_editor: print export failed: $e\n$s');
      }
      _notice = messageFor(
        e,
        'Something went wrong while saving. Your layout is still here, so try again.',
      );
    } finally {
      _busy = false;
      _changed();
    }
  }

  // ---- page ----

  double _aspect(PrintItem it) {
    final i = _images[it.assetId];
    return i == null || i.width == 0 ? 1 : i.height / i.width;
  }

  Offset _centre(PrintItem it) =>
      Offset(it.xMm + it.widthMm / 2, it.yMm + it.widthMm * _aspect(it) / 2);

  Offset _turned(Offset p, double degrees) {
    final a = degrees * math.pi / 180;
    return Offset(
      p.dx * math.cos(a) - p.dy * math.sin(a),
      p.dx * math.sin(a) + p.dy * math.cos(a),
    );
  }

  Offset _corner(PrintItem it) =>
      _centre(it) +
      _turned(
        Offset(it.widthMm / 2, it.widthMm * _aspect(it) / 2),
        it.rotationDeg,
      );

  Offset _mm(Offset local) =>
      (local - const Offset(stageBleed, stageBleed)) / _k;

  PrintItem? _itemAt(Offset p) {
    for (final it in _doc.items.reversed) {
      final d = _turned(p - _centre(it), -it.rotationDeg);
      final slack = 6 / _k;
      if (d.dx.abs() <= it.widthMm / 2 + slack &&
          d.dy.abs() <= it.widthMm * _aspect(it) / 2 + slack) {
        return it;
      }
    }
    return null;
  }

  void _select(String? id) => setState(() => _selectedId = id);

  void _dragStart(Offset local) {
    final p = _mm(local);
    _from = p;
    final selected = _selected;
    if (selected != null && (_corner(selected) - p).distance * _k <= 28) {
      _resizing = true;
      _held = selected;
      return;
    }
    _held = _itemAt(p);
    if (_held case final it?) _select(it.id);
  }

  void _dragUpdate(Offset local) {
    final it = _held;
    if (it == null) return;
    final p = _mm(local);
    if (_resizing) {
      final centre = _centre(it);
      final start = (_from - centre).distance;
      if (start > 0) _resize(it, (p - centre).distance / start);
      return;
    }
    final moved = p - _from;
    _edit(
      (d) => movePrintItem(d, it.id, it.xMm + moved.dx, it.yMm + moved.dy),
      'move:${it.id}',
    );
  }

  /// Around the centre, so it grows evenly under two fingers.
  void _resize(
    PrintItem it,
    double scale, {
    double turn = 0,
    Offset moved = Offset.zero,
  }) {
    final w = (it.widthMm * scale).clamp(_minMm, math.max(_minMm, _maxWidth));
    final grow = (w - it.widthMm) / 2;
    final rotation = it.rotationDeg + turn * 180 / math.pi;
    _edit(
      (d) => updatePrintItem(
        d,
        it.id,
        widthMm: w.toDouble(),
        xMm: it.xMm - grow + moved.dx,
        yMm: it.yMm - grow * _aspect(it) + moved.dy,
        rotationDeg: (rotation + 180) % 360 - 180,
      ),
      'move:${it.id}',
    );
  }

  void _end() {
    _held = null;
    _resizing = false;
    _step(_history.commit);
  }

  @override
  Widget build(BuildContext context) => EditorSurface(
        themeMode: widget.themeMode,
        primary: widget.primary,
        onPrimary: widget.onPrimary,
        secondary: widget.secondary,
        blocky: widget.blocky,
        child: AbsorbPointer(
          absorbing: _busy,
          child: EditorFrame<_Section>(
            header: (_) => EditorHeader(
              title: widget.title,
              onCancel: widget.onCancel,
              cancelLabel: widget.cancelLabel,
              exportLabel: widget.exportLabel,
              exporting: _busy,
              onUndo: _history.canUndo ? () => _step(_history.undo) : null,
              onRedo: _history.canRedo ? () => _step(_history.redo) : null,
              onExport: _doc.items.isEmpty ? null : _export,
            ),
            notice: _notice == null
                ? null
                : NoticeBar(
                    message: _notice!,
                    onDismiss: () => setState(() => _notice = null),
                  ),
            stage: LayoutBuilder(builder: _page),
            tools: _sections,
            active: _section,
            onTool: (s) => setState(() => _section = s),
            panel: _panel(),
          ),
        ),
      );

  Widget _page(BuildContext context, BoxConstraints box) {
    final page = _doc.page;
    _k = math.max(
      0.01,
      math.min(
        (box.maxWidth - 2 * stageBleed) / page.widthMm,
        (box.maxHeight - 2 * stageBleed) / page.heightMm,
      ),
    );
    final style = BlobStyle.of(context);
    return Center(
      child: Semantics(
        container: true,
        label: 'Page, ${_doc.items.length} stickers',
        child: SizedBox(
          width: page.widthMm * _k + 2 * stageBleed,
          height: page.heightMm * _k + 2 * stageBleed,
          child: StageGestures(
            onTap: (local) => _select(_itemAt(_mm(local))?.id),
            onDragStart: _dragStart,
            onDragUpdate: _dragUpdate,
            onDragEnd: _end,
            onPinchStart: (centre) {
              _held = _selected ?? _itemAt(_mm(centre));
              if (_held case final it?) _select(it.id);
            },
            onPinchUpdate: (scale, turn, moved) {
              if (_held case final it?) {
                _resize(it, scale, turn: turn, moved: moved / _k);
              }
            },
            onPinchEnd: _end,
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (page.background == 'transparent')
                  const Padding(
                    padding: EdgeInsets.all(stageBleed),
                    child: Checkerboard(radius: BorderRadius.zero, square: 8),
                  ),
                CustomPaint(
                  painter: _PagePainter(
                    doc: _doc,
                    k: _k,
                    images: _images,
                    labelOf: _labelOf,
                    selected: _selected,
                    centre: _centre,
                    corner: _corner,
                    turned: _turned,
                    accent: style.primary,
                    line: style.colors.line,
                  ),
                ),
                if (_doc.items.isEmpty)
                  const Center(
                    child: Padding(
                      padding: EdgeInsets.all(32),
                      child: Text(
                        'Pick a sticker to place it here, or use Grid to fill the page.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: Color(0xFF595959)),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _panel() {
    final colors = BlobChromeColors.resolve(
      widget.themeMode,
      MediaQuery.platformBrightnessOf(context),
    );
    switch (_section) {
      case null:
        return const [];
      case _Section.stickers:
        return [
          ?widget.trayActions,
          if (widget.assets.isEmpty) const Hint('No stickers yet.'),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final a in widget.assets)
                Semantics(
                  button: true,
                  label: 'Add ${a.label ?? 'sticker'}',
                  excludeSemantics: true,
                  onTap: () => _add(a.id),
                  child: Material(
                    color: colors.background,
                    borderRadius:
                        BorderRadius.circular(widget.blocky ? 0 : 16),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: () => _add(a.id),
                      child: SizedBox.square(
                        dimension: 68,
                        child: Padding(
                          padding: const EdgeInsets.all(6),
                          child: _images[a.id] == null
                              ? Center(
                                  child: Text(
                                    a.label ?? '…',
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    textAlign: TextAlign.center,
                                    style: const TextStyle(fontSize: 12),
                                  ),
                                )
                              : RawImage(
                                  image: _images[a.id],
                                  fit: BoxFit.contain,
                                  filterQuality: FilterQuality.medium,
                                ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ];
      case _Section.grid:
        final cells = _rows * _cols;
        final count = widget.assets.length;
        return [
          RangeField(
            label: 'Rows',
            min: 1,
            max: 8,
            divisions: 7,
            value: _rows * 1.0,
            onChanged: (v) => setState(() => _rows = v.round()),
          ),
          RangeField(
            label: 'Columns',
            min: 1,
            max: 8,
            divisions: 7,
            value: _cols * 1.0,
            onChanged: (v) => setState(() => _cols = v.round()),
          ),
          if (count > cells)
            Hint('$cells of your $count stickers fit in this grid.'),
          BlobButton(
            label: _doc.items.isEmpty ? 'Fill page' : 'Replace with grid',
            onPressed: count == 0
                ? null
                : () {
                    _selectedId = null;
                    _edit(
                      (d) => layoutGrid(
                        [for (final a in widget.assets) a.id],
                        d.page,
                        LayoutGridOptions(rows: _rows, columns: _cols),
                      ),
                    );
                  },
          ),
        ];
      case _Section.adjust:
        final it = _selected;
        if (it == null) {
          return const [Hint('Select a sticker on the page to change it.')];
        }
        return [
          RangeField(
            label: 'Width',
            display: '${it.widthMm.round()} mm',
            min: _minMm,
            max: _maxWidth,
            value: it.widthMm,
            onChanged: (v) =>
                _edit((d) => resizePrintItem(d, it.id, v), 'width:${it.id}'),
            onCommit: () => _step(_history.commit),
          ),
          RangeField(
            label: 'Rotation',
            display: '${it.rotationDeg.round()}°',
            min: -180,
            max: 180,
            value: it.rotationDeg,
            onChanged: (v) =>
                _edit((d) => rotatePrintItem(d, it.id, v), 'turn:${it.id}'),
            onCommit: () => _step(_history.commit),
          ),
          BlobButton(
            icon: LucideIcons300.trash2,
            label: 'Remove sticker',
            onPressed: () {
              _selectedId = null;
              _edit((d) => removePrintItem(d, it.id));
            },
          ),
        ];
      case _Section.page:
        final page = _doc.page;
        bool same(PrintPage p) =>
            (p.widthMm - page.widthMm).abs() < 0.5 &&
            (p.heightMm - page.heightMm).abs() < 0.5;
        final sizes = {
          'A4': pageA4(),
          'A5': pageA5(),
          'Square': pageCustom(210, 210),
        };
        return [
          Segmented<String>(
            segments: [for (final n in sizes.keys) Segment(n, n)],
            value: sizes.entries.where((e) => same(e.value)).firstOrNull?.key,
            onChanged: (n) => _edit(
              (d) => setPrintPage(
                d,
                sizes[n]!.copyWith(
                  cutMarks: d.page.cutMarks,
                  background: d.page.background,
                ),
              ),
            ),
          ),
          CheckField(
            label: 'Cut marks',
            value: page.cutMarks,
            onChanged: (on) => _edit(
              (d) => setPrintPage(d, d.page.copyWith(cutMarks: on)),
            ),
          ),
          CheckField(
            label: 'White background',
            value: page.background != 'transparent',
            onChanged: (on) => _edit(
              (d) => setPrintPage(
                d,
                d.page.copyWith(background: on ? '#FFFFFF' : 'transparent'),
              ),
            ),
          ),
        ];
    }
  }
}

class _PagePainter extends CustomPainter {
  _PagePainter({
    required this.doc,
    required this.k,
    required this.images,
    required this.labelOf,
    required this.selected,
    required this.centre,
    required this.corner,
    required this.turned,
    required this.accent,
    required this.line,
  });

  final PrintDocument doc;
  final double k;
  final Map<String, ui.Image> images;
  final String Function(String assetId) labelOf;
  final PrintItem? selected;
  final Offset Function(PrintItem) centre;
  final Offset Function(PrintItem) corner;
  final Offset Function(Offset, double degrees) turned;
  final Color accent;
  final Color line;

  @override
  void paint(Canvas canvas, Size size) {
    final page = Offset.zero & Size(doc.page.widthMm * k, doc.page.heightMm * k);
    canvas
      ..translate(stageBleed, stageBleed)
      ..save()
      ..clipRect(page);
    paintPrintPage(canvas, doc, (id) => images[id], dpi: k * 25.4);
    for (final it in doc.items) {
      if (images[it.assetId] == null) _paintMissing(canvas, it);
    }
    canvas
      ..restore()
      ..drawRect(
        page.deflate(0.5),
        Paint()
          ..color = line
          ..style = PaintingStyle.stroke,
      );
    final it = selected;
    if (it == null) return;
    final c = centre(it);
    final half = turned(corner(it) - c, -it.rotationDeg);
    final frame = Paint()
      ..color = accent
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    canvas.drawPath(
      Path()
        ..addPolygon(
          [
            for (final (x, y) in const [(-1, -1), (1, -1), (1, 1), (-1, 1)])
              (c + turned(Offset(half.dx * x, half.dy * y), it.rotationDeg)) * k,
          ],
          true,
        ),
      frame,
    );
    canvas
      ..drawCircle(corner(it) * k, 8, Paint()..color = Colors.white)
      ..drawCircle(corner(it) * k, 8, frame);
  }

  void _paintMissing(Canvas canvas, PrintItem it) {
    final side = it.widthMm * k;
    final text = TextPainter(
      text: TextSpan(
        text: labelOf(it.assetId),
        style: const TextStyle(color: Colors.black, fontSize: 12),
      ),
      textAlign: TextAlign.center,
      textDirection: TextDirection.ltr,
      maxLines: 2,
      ellipsis: '…',
    )..layout(maxWidth: side);
    final c = centre(it) * k;
    canvas
      ..save()
      ..translate(c.dx, c.dy)
      ..rotate(it.rotationDeg * math.pi / 180)
      ..drawRect(
        Rect.fromCenter(center: Offset.zero, width: side, height: side),
        Paint()..color = const Color(0xFFE8E8E8),
      );
    text.paint(canvas, Offset(-text.width / 2, -text.height / 2));
    canvas.restore();
    text.dispose();
  }

  @override
  bool shouldRepaint(_PagePainter old) => true;
}
