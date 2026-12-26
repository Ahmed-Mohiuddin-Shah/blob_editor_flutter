import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:image_picker/image_picker.dart';
import 'package:lucide_icons_flutter/lucide_icons_300.dart';

import 'chrome.dart';
import 'controls.dart';
import 'document.dart' hide maxDurationMs;
import 'document.dart' as document_limits show maxDurationMs;
import 'editor_controller.dart';
import 'frame.dart';
import 'media.dart' show ResolveAsset, fileFromProvider;
import 'ops.dart';
import 'panels.dart';
import 'stage.dart';

enum _Tool { adjust, crop, cutout, text, image, background, sound }

const _tools = [
  ToolItem(_Tool.adjust, 'Adjust', LucideIcons300.move),
  ToolItem(_Tool.crop, 'Crop', LucideIcons300.crop),
  ToolItem(_Tool.cutout, 'Cutout', LucideIcons300.scissors),
  ToolItem(_Tool.text, 'Text', LucideIcons300.type),
  ToolItem(_Tool.image, 'Add image', LucideIcons300.imagePlus),
  ToolItem(_Tool.background, 'Background', LucideIcons300.paintBucket),
  ToolItem(_Tool.sound, 'Sound', LucideIcons300.volume2),
];

/// Drop-in sticker editor for images, GIFs and videos.
///
/// Give it a bounded height (a full screen, or an `Expanded`) to keep the canvas in view while the
/// settings scroll. Without a source it opens the gallery.
class BlobEditor extends StatefulWidget {
  const BlobEditor({
    super.key,
    this.sourceAsset,
    this.sourceFile,
    this.document,
    this.resolveAsset,
    this.prepareAsset,
    this.primary = blobPink,
    this.onPrimary = Colors.white,
    this.secondary = blobOrange,
    this.onSecondary = Colors.white,
    this.blocky = false,
    this.themeMode = BlobThemeMode.system,
    this.maxDurationMs = document_limits.maxDurationMs,
    this.title,
    this.exportLabel,
    this.cancelLabel,
    required this.onExport,
    this.onCancel,
    this.onDirtyChange,
  });

  /// Media to edit, or the main image of [document]. Prefer [sourceFile] for videos and for GIFs
  /// from the network: a provider that has no file only gives a still picture.
  final ImageProvider? sourceAsset;

  /// Media to edit, or the main file of [document]. Used before [sourceAsset].
  final XFile? sourceFile;

  /// A saved composition to continue editing.
  final Map<String, dynamic>? document;

  /// Returns the file behind an id in [document]. Needed to reopen designs that have cutouts or
  /// added images; [sourceFile] and [sourceAsset] only cover the main one.
  final ResolveAsset? resolveAsset;

  /// Runs on every file picked inside the editor, e.g. to compress it to your upload limit.
  final PrepareAsset? prepareAsset;

  final Color primary;
  final Color onPrimary;
  final Color secondary;
  final Color onSecondary;

  /// Square corners instead of round ones.
  final bool blocky;

  /// light | dark | system (follow platform). Default: system.
  final BlobThemeMode themeMode;

  /// Longest GIF or video, in milliseconds.
  final int maxDurationMs;

  /// Shown beside the back button.
  final Widget? title;
  final String? exportLabel;
  final String? cancelLabel;

  /// May return a future: the button stays busy until it completes. Throw a `BlobEditorException`
  /// to show its message in the editor; the work stays open either way.
  final FutureOr<void> Function(ExportPayload payload) onExport;
  final VoidCallback? onCancel;

  /// True while there are edits that [onExport] has not received.
  final ValueChanged<bool>? onDirtyChange;

  @override
  State<BlobEditor> createState() => _BlobEditorState();
}

class _BlobEditorState extends State<BlobEditor> {
  late final EditorController _ed;
  final _picker = ImagePicker();
  final _textFocus = FocusNode();
  bool _picking = false;
  bool _dirty = false;

  _Tool? _tool = _Tool.adjust;
  StageMode _cutout = StageMode.select;
  double _brushSize = 28;
  final _points = <Offset>[];
  bool _showPreviews = false;

  bool get _hasSource =>
      widget.document != null ||
      widget.sourceFile != null ||
      widget.sourceAsset != null;

  @override
  void initState() {
    super.initState();
    _ed = EditorController(
      maxMs: widget.maxDurationMs,
      prepareAsset: widget.prepareAsset,
    )..addListener(_onChange);
    if (_hasSource) {
      _open();
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) => _pickMedia(first: true));
    }
  }

  @override
  void dispose() {
    _ed
      ..removeListener(_onChange)
      ..dispose();
    _textFocus.dispose();
    super.dispose();
  }

  void _onChange() {
    setState(() {});
    if (_ed.dirty == _dirty) return;
    _dirty = _ed.dirty;
    widget.onDirtyChange?.call(_dirty);
  }

  void _open() {
    final provider = widget.sourceAsset;
    final FutureOr<XFile>? source = widget.sourceFile ??
        (provider == null ? null : fileFromProvider(provider));
    if (widget.document case final doc?) {
      unawaited(_ed.openDocument(doc, source, widget.resolveAsset));
    } else if (source != null) {
      unawaited(_ed.openMedia(source, picked: false));
    }
  }

  Future<XFile?> _pick(Future<XFile?> Function() open) async {
    if (_picking) return null;
    _picking = true;
    try {
      return await open();
    } on PlatformException catch (e) {
      if (!mounted) return null;
      final denied = e.code.contains('denied');
      _ed.showNotice(
        denied
            ? "This app can't open your photos. Allow photo access in Settings, then try again."
            : "The gallery couldn't be opened. Try again.",
      );
      return null;
    } finally {
      _picking = false;
    }
  }

  Future<void> _pickMedia({bool first = false}) async {
    final file = await _pick(_picker.pickMedia);
    if (!mounted) return;
    if (file != null) {
      await _ed.openMedia(file);
    } else if (first && _ed.notice == null) {
      widget.onCancel?.call();
    }
  }

  Future<void> _pickImage() async {
    final file = await _pick(
      () => _picker.pickImage(source: ImageSource.gallery),
    );
    if (file == null || !mounted) return;
    await _ed.addImage(file);
    if (mounted && _ed.notice == null) _setTool(_Tool.adjust);
  }

  void _setTool(_Tool? tool) => setState(() {
        _tool = tool;
        _setCutout(StageMode.select);
      });

  void _setCutout(StageMode mode) => setState(() {
        _cutout = mode;
        _points.clear();
      });

  void _select(String? id) {
    if (id == _ed.selectedId) return;
    _ed.select(id);
    if (id != null && _tool != null) {
      _setTool(_ed.selected is TextObject ? _Tool.text : _Tool.adjust);
    }
  }

  bool _available(_Tool t) {
    final video = _ed.primary?.kind == MediaKind.video;
    return switch (t) {
      _Tool.adjust => _ed.selected != null,
      _Tool.crop => _ed.selected is MediaObject,
      _Tool.cutout => _ed.cutoutTarget != null,
      _Tool.text => true,
      _Tool.image || _Tool.background => !video,
      _Tool.sound => video && _ed.sourceHasAudio,
    };
  }

  @override
  Widget build(BuildContext context) => EditorSurface(
        themeMode: widget.themeMode,
        primary: widget.primary,
        onPrimary: widget.onPrimary,
        secondary: widget.secondary,
        blocky: widget.blocky,
        child: _ed.status == EditorStatus.ready && _ed.doc != null
            ? AbsorbPointer(absorbing: _ed.exporting, child: _editor())
            : _waiting(),
      );

  Widget _waiting() {
    final back = widget.onCancel == null
        ? null
        : BlobButton(
            label: widget.cancelLabel ?? 'Back',
            onPressed: widget.onCancel,
          );
    final retry = BlobButton(label: 'Try again', primary: true, onPressed: _open);
    final (message, buttons) = switch (_ed.status) {
      EditorStatus.failed => (_ed.error!, [retry, ?back]),
      EditorStatus.incomplete => (
          "Some added images or cutouts couldn't be loaded. "
              'If you continue without them, saving will remove them.',
          [
            retry,
            BlobButton(
              label: 'Continue without them',
              onPressed: _ed.skipMissing,
            ),
            ?back,
          ],
        ),
      EditorStatus.empty when !_hasSource => (
          _ed.error ?? _ed.notice ?? 'Pick an image, GIF or video to start.',
          [
            BlobButton(
              label: 'Choose media',
              primary: true,
              onPressed: _pickMedia,
            ),
            ?back,
          ],
        ),
      _ => (null, const <Widget>[]),
    };
    return EditorMessage(message: message, buttons: buttons);
  }

  Widget _editor() {
    final doc = _ed.doc!;
    final active = _tool != null && _available(_tool!) ? _tool : null;
    final cutting = active == _Tool.cutout ? _cutout : StageMode.select;
    return EditorFrame<_Tool>(
      header: (wide) => EditorHeader(
        title: widget.title,
        onCancel: widget.onCancel,
        cancelLabel: widget.cancelLabel,
        exportLabel: widget.exportLabel,
        exporting: _ed.exporting,
        onUndo: _ed.canUndo ? _ed.undo : null,
        onRedo: _ed.canRedo ? _ed.redo : null,
        onExport: () => _ed.exportTo((p) => widget.onExport(p)),
        actions: [
          if (!wide)
            BlobIconButton(
              icon: LucideIcons300.eye,
              label: 'Size previews',
              selected: _showPreviews,
              onPressed: () => setState(() => _showPreviews = !_showPreviews),
            ),
        ],
      ),
      notice: _ed.notice == null
          ? null
          : NoticeBar(
              message: _ed.notice!,
              onDismiss: () => _ed.showNotice(null),
            ),
      previews: (axis) => SizePreviews(_ed, axis: axis),
      showPreviews: _showPreviews,
      stage: EditorStage(
        controller: _ed,
        mode: active == _Tool.crop ? StageMode.crop : cutting,
        brushSize: _brushSize,
        shapePoints: _points,
        onShapePoint: (p) => setState(() => _points.add(p)),
        onSelect: _select,
        onEditText: (id) {
          _ed.select(id);
          _setTool(_Tool.text);
          WidgetsBinding.instance
              .addPostFrameCallback((_) => _textFocus.requestFocus());
        },
      ),
      timeline: doc.durationMs > 0 ? Timeline(_ed) : null,
      tools: _tools.where((t) => _available(t.id)).toList(),
      active: active,
      onTool: _setTool,
      panel: active == null ? const [] : _panel(active, doc),
    );
  }

  List<Widget> _panel(_Tool tool, CompositionDocument doc) {
    final selected = _ed.selected;
    final remove = [
      if (_ed.canRemove)
        BlobButton(
          icon: LucideIcons300.trash2,
          label: selected is TextObject ? 'Remove text' : 'Remove image',
          onPressed: _ed.remove,
        ),
    ];
    switch (tool) {
      case _Tool.adjust:
        return [AdjustPanel(_ed, selected!), ...remove];
      case _Tool.crop:
        final media = selected! as MediaObject;
        final natural = _ed.sizeOf(media.assetId);
        return [if (natural != null) CropPanel(_ed, media, natural)];
      case _Tool.cutout:
        return [
          CutoutPanel(
            _ed,
            _ed.cutoutTarget!,
            mode: _cutout,
            onMode: _setCutout,
            brushSize: _brushSize,
            onBrushSize: (v) => setState(() => _brushSize = v),
            points: _points.length,
            onKeepShape: () {
              _ed.cutPolygon(List.of(_points));
              _setCutout(StageMode.select);
            },
          ),
        ];
      case _Tool.text:
        return [
          BlobButton(
            label: 'Add text',
            onPressed: () {
              final id = newObjectId('text');
              _ed
                ..edit((d) => addText(d, id: id))
                ..select(id);
            },
          ),
          if (selected is TextObject) ...[
            TextPanel(
              key: ValueKey(selected.id),
              _ed,
              selected,
              focus: _textFocus,
            ),
            ...remove,
          ],
        ];
      case _Tool.image:
        return [
          const Hint('Place another image or GIF on top.'),
          BlobButton(
            icon: LucideIcons300.imagePlus,
            label: 'Choose image',
            onPressed: _pickImage,
          ),
        ];
      case _Tool.background:
        return [
          ColorField(
            label: 'Colour',
            value: doc.canvas.background,
            onChanged: (c) => _ed.edit((d) => setBackground(d, c)),
          ),
          BlobButton(
            label: 'Make transparent',
            onPressed: doc.canvas.background == 'transparent'
                ? null
                : () => _ed.edit((d) => setBackground(d, 'transparent')),
          ),
        ];
      case _Tool.sound:
        return [
          CheckField(
            label: 'Remove original sound',
            value: doc.audio?.muteSource ?? false,
            onChanged: (mute) => _ed.edit((d) => setMuteSource(d, mute)),
          ),
        ];
    }
  }
}
