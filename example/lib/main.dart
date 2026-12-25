import 'dart:ui' as ui;

import 'package:blob_editor/blob_editor.dart';
import 'package:flutter/material.dart';

void main() => runApp(const BlobEditorDemo());

class BlobEditorDemo extends StatefulWidget {
  const BlobEditorDemo({super.key});

  @override
  State<BlobEditorDemo> createState() => _BlobEditorDemoState();
}

class _BlobEditorDemoState extends State<BlobEditorDemo> {
  BlobThemeMode _theme = BlobThemeMode.system;

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'blob_editor example',
        themeMode: ThemeMode.values.byName(_theme.name),
        theme: ThemeData(colorSchemeSeed: const Color(0xFFF10EA0)),
        darkTheme: ThemeData(
          colorSchemeSeed: const Color(0xFFF10EA0),
          brightness: Brightness.dark,
        ),
        home: _Home(
          theme: _theme,
          onTheme: (t) => setState(() => _theme = t),
        ),
      );
}

class _Home extends StatefulWidget {
  const _Home({required this.theme, required this.onTheme});
  final BlobThemeMode theme;
  final ValueChanged<BlobThemeMode> onTheme;

  @override
  State<_Home> createState() => _HomeState();
}

class _HomeState extends State<_Home> {
  /// A real app uploads these, then calls `remapAssetIds` with the ids it stored them under.
  ExportPayload? _saved;
  final _files = <String, XFile>{};
  PrintDocument? _sheet;

  Future<void> _open(Widget Function(ValueChanged<bool> onDirty) editor) =>
      Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => EditorPage(editor: editor)),
      );

  void _edit({bool reopen = false}) => _open(
        (onDirty) => BlobEditor(
          themeMode: widget.theme,
          title: const Text('New sticker'),
          exportLabel: 'Save',
          document: reopen ? _saved!.document.toJson() : null,
          resolveAsset: (id) => _files[id],
          onDirtyChange: onDirty,
          onCancel: () => Navigator.of(context).maybePop(),
          onExport: (payload) {
            setState(() {
              _saved = payload;
              for (final a in payload.assets) {
                _files[a.id] = a.file;
              }
            });
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) Navigator.of(context).popUntil((r) => r.isFirst);
            });
          },
        ),
      );

  Future<void> _print() async {
    final images = await _demoStickers();
    if (!mounted) return;
    await _open(
      (onDirty) => PrintLayout(
        themeMode: widget.theme,
        title: const Text('Sticker sheet'),
        exportLabel: 'Save',
        document: _sheet?.toJson(),
        assets: [
          for (final name in images.keys) PrintAssetMeta(id: name, label: name),
        ],
        resolveAsset: (id) async => images[id],
        onDirtyChange: onDirty,
        onCancel: () => Navigator.of(context).maybePop(),
        onExport: (payload) => setState(() => _sheet = payload.document),
      ),
    );
    for (final i in images.values) {
      i.dispose();
    }
  }

  @override
  Widget build(BuildContext context) {
    final saved = _saved;
    return Scaffold(
      appBar: AppBar(title: const Text('blob editor')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          SegmentedButton<BlobThemeMode>(
            segments: [
              for (final m in BlobThemeMode.values)
                ButtonSegment(value: m, label: Text(m.name)),
            ],
            selected: {widget.theme},
            onSelectionChanged: (s) => widget.onTheme(s.single),
          ),
          const SizedBox(height: 16),
          FilledButton(onPressed: _edit, child: const Text('Make a sticker')),
          const SizedBox(height: 8),
          FilledButton.tonal(
            onPressed: _print,
            child: const Text('Lay out a print sheet'),
          ),
          if (saved != null) ...[
            const SizedBox(height: 24),
            Image.memory(saved.full, height: 240),
            const SizedBox(height: 8),
            for (final a in saved.assets)
              Text('${a.role.name}: ${a.kind.name}, ${a.width} × ${a.height}'),
            const SizedBox(height: 8),
            OutlinedButton(
              onPressed: () => _edit(reopen: true),
              child: const Text('Edit again'),
            ),
          ],
        ],
      ),
    );
  }
}

/// Full-screen editor that asks before unsaved edits are lost.
class EditorPage extends StatefulWidget {
  const EditorPage({super.key, required this.editor});
  final Widget Function(ValueChanged<bool> onDirty) editor;

  @override
  State<EditorPage> createState() => _EditorPageState();
}

class _EditorPageState extends State<EditorPage> {
  bool _dirty = false;

  // Built once: the editor keeps its own state, and the home page behind it may rebuild.
  late final _editor = widget.editor((d) => setState(() => _dirty = d));

  Future<void> _askToLeave() async {
    final leave = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Leave without saving?'),
        content: const Text('Your edits will be lost.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Keep editing'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Leave'),
          ),
        ],
      ),
    );
    if ((leave ?? false) && mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: !_dirty,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _askToLeave();
        },
        child: Scaffold(body: _editor),
      );
}

Future<Map<String, ui.Image>> _demoStickers() async => {
      for (final (name, color) in const [
        ('Pink', Color(0xFFF10EA0)),
        ('Orange', Color(0xFFE95214)),
        ('Teal', Color(0xFF0AABB5)),
        ('Violet', Color(0xFF7C3AED)),
        ('Lime', Color(0xFF84CC16)),
        ('Sky', Color(0xFF38BDF8)),
      ])
        name: await _dot(color),
    };

Future<ui.Image> _dot(Color color) {
  final recorder = ui.PictureRecorder();
  Canvas(recorder)
    ..drawCircle(const Offset(128, 128), 120, Paint()..color = color)
    ..drawCircle(
      const Offset(128, 128),
      108,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 8,
    );
  return recorder.endRecording().toImage(256, 256);
}
