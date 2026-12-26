/// Everything the composition editor knows and can do, without any widgets.
library;

import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:image_picker/image_picker.dart' show XFile;

import 'document.dart';
import 'errors.dart';
import 'history.dart';
import 'mask.dart';
import 'media.dart';
import 'ops.dart';
import 'render.dart';
import 'validate.dart';

enum EditorStatus {
  empty,
  loading,
  failed,

  /// Some saved parts could not be loaded; the user decides whether to go on without them.
  incomplete,
  ready,
}

typedef PrepareAsset = FutureOr<XFile> Function(XFile file);

class EditorController extends ChangeNotifier {
  EditorController({required this.maxMs, this.prepareAsset});

  final int maxMs;
  final PrepareAsset? prepareAsset;

  final History<CompositionDocument> _history = History();
  final AssetMap assets = {};
  final BorderCache borders = BorderCache();

  EditorStatus status = EditorStatus.empty;

  /// Shown in place of the canvas when [status] is empty or failed.
  String? error;

  /// Shown above the canvas.
  String? notice;
  String? selectedId;
  bool exporting = false;
  CompositionDocument? _saved;
  CompositionDocument? _settled;
  VoidCallback? _skipMissing;

  /// Changes whenever new media is opened, so late results of an older load are dropped.
  int _session = 0;
  bool _disposed = false;

  CompositionDocument? get doc => _history.present;

  /// The document as of the last finished gesture, for previews.
  CompositionDocument? get settled => _settled;
  bool get canUndo => _history.canUndo;
  bool get canRedo => _history.canRedo;
  bool get dirty => doc != null && !identical(doc, _saved);

  CompositionObject? get selected {
    final d = doc, id = selectedId;
    return d == null || id == null ? null : findObject(d, id);
  }

  MediaObject? get primary => doc == null ? null : primaryMedia(doc!);

  /// False when the main video has no audio track. Sound cannot be turned back on then.
  bool get sourceHasAudio {
    final a = assets[primary?.assetId];
    return a == null || a.kind != MediaKind.video || a.hasAudio;
  }

  /// The selected image, which is the only kind of object that can be cut out.
  MediaObject? get cutoutTarget => switch (selected) {
        MediaObject(kind: MediaKind.image) && final m => m,
        _ => null,
      };

  bool get canRemove => selected != null && selected!.id != primary?.id;

  ui.Image? resolve(String id) => assets[id]?.image;
  Size? sizeOf(String id) => assets[id]?.natural;

  /// Bitmaps [doc] shows right now. They change with the playhead while the document does not.
  List<ui.Image?> shownImages(CompositionDocument doc) =>
      collectAssetIds(doc).map(resolve).toList();

  @override
  void dispose() {
    _disposed = true;
    _session++;
    _ticker?.cancel();
    borders.clear();
    for (final a in assets.values) {
      a.dispose();
    }
    unawaited(releaseVideo());
    super.dispose();
  }

  void _changed() {
    if (_disposed) return;
    if (!_history.inGesture) _settled = doc;
    _dropUnusedAssets();
    notifyListeners();
  }

  /// Undo can only reach the last few masks; free the rest.
  void _dropUnusedAssets() {
    final used = _history.reachable.expand(collectAssetIds).toSet();
    assets.removeWhere((id, a) {
      if (used.contains(id)) return false;
      a.dispose();
      return true;
    });
  }

  // ---- opening ----

  void _start(CompositionDocument doc, AssetMap loaded) {
    final primary = primaryMedia(doc);
    if (primary?.kind == MediaKind.video && loaded[primary!.assetId]?.hasAudio == false) {
      doc = setMuteSource(doc, true);
    }
    pause();
    borders.clear();
    for (final a in assets.values) {
      a.dispose();
    }
    assets
      ..clear()
      ..addAll(loaded);
    _history.reset(doc);
    _saved = doc;
    selectedId = primaryMedia(doc)?.id ?? doc.objects.firstOrNull?.id;
    playheadMs = 0;
    notice = null;
    status = EditorStatus.ready;
    _changed();
    _showFrames();
  }

  void _fail(EditorStatus to, String message) {
    status = to;
    error = message;
    notifyListeners();
  }

  void _loading() {
    status = EditorStatus.loading;
    error = null;
    notifyListeners();
  }

  /// [picked] files go through [prepareAsset], and a failure returns to the empty state.
  Future<void> openMedia(FutureOr<XFile> source, {bool picked = true}) async {
    final mine = ++_session;
    _loading();
    try {
      var file = await source;
      if (picked) file = await prepareAsset?.call(file) ?? file;
      final asset = await loadAsset(file, maxMs);
      if (mine != _session) return asset.dispose();
      final id = newObjectId('local');
      final delays = asset.delaysMs;
      final doc = createFromSource(
        id,
        asset.natural.width,
        asset.natural.height,
        kind: asset.kind,
        durationMs: asset.durationMs,
        maxDurationMs: maxMs,
        fps: delays == null
            ? null
            : math.max(
                1,
                (1000 * delays.length / delays.fold(0, (a, b) => a + b))
                    .roundToDouble(),
              ),
      );
      _start(doc, {id: asset});
    } catch (e) {
      if (mine != _session) return;
      _fail(
        picked ? EditorStatus.empty : EditorStatus.failed,
        messageFor(e, "This file couldn't be opened."),
      );
    }
  }

  Future<void> openDocument(
    Map<String, dynamic> raw,
    FutureOr<XFile>? source,
    ResolveAsset? resolveAsset,
  ) async {
    final mine = ++_session;
    _loading();
    final CompositionDocument doc;
    try {
      doc = validateDocument(raw, maxDurationMs: maxMs);
    } on DocumentValidationException {
      if (source is Future<XFile>) source.ignore();
      return _fail(
        EditorStatus.failed,
        "This sticker's saved design couldn't be read.",
      );
    }
    XFile? file;
    try {
      file = await source;
    } catch (_) {
      // Reported below as a missing original.
    }
    final (assets: loaded, :missing) =
        await loadDocumentAssets(doc, file, resolveAsset, maxMs);
    void discard() {
      for (final a in loaded.values) {
        a.dispose();
      }
    }

    if (mine != _session) return discard();
    if (missing.contains(primaryMedia(doc)?.assetId)) {
      discard();
      _fail(
        EditorStatus.failed,
        "The original file for this sticker couldn't be loaded.",
      );
    } else if (missing.isNotEmpty) {
      status = EditorStatus.incomplete;
      _skipMissing = () {
        _skipMissing = null;
        _start(upgradeMasks(withoutAssets(doc, missing), loaded), loaded);
      };
      notifyListeners();
    } else {
      _start(upgradeMasks(doc, loaded), loaded);
    }
  }

  void skipMissing() => _skipMissing?.call();

  Future<void> addImage(FutureOr<XFile> source) async {
    final mine = _session;
    notice = null;
    try {
      var file = await source;
      file = await prepareAsset?.call(file) ?? file;
      final asset = await loadAsset(file, maxMs);
      if (mine != _session) return asset.dispose();
      if (asset.kind == MediaKind.video) {
        asset.dispose();
        throw const BlobEditorException(
          "Videos can't be added on top of a sticker. Pick an image or GIF.",
        );
      }
      final id = newObjectId('ov');
      final objectId = newObjectId('media');
      assets[id] = asset;
      selectedId = objectId;
      edit(
        (d) => addMedia(
          d,
          id: objectId,
          assetId: id,
          kind: asset.kind,
          naturalWidth: asset.natural.width,
          naturalHeight: asset.natural.height,
        ),
      );
      _showFrames();
    } catch (e) {
      if (mine != _session) return;
      showNotice(messageFor(e, "This image couldn't be added."));
    }
  }

  void showNotice(String? message) {
    notice = message;
    notifyListeners();
  }

  // ---- editing ----

  void edit(
    CompositionDocument Function(CompositionDocument d) change, [
    String? gesture,
  ]) {
    final d = doc;
    if (d == null || exporting) return;
    _history.update(change(d), gesture);
    _changed();
  }

  void commit() {
    _history.commit();
    _changed();
  }

  void undo() => _step(_history.undo);
  void redo() => _step(_history.redo);
  void cancelGesture() => _step(_history.cancelGesture);

  void _step(VoidCallback move) {
    if (exporting) return;
    _stroke = null;
    move();
    if (selected == null) selectedId = null;
    playheadMs = math.min(playheadMs, doc?.durationMs ?? 0);
    _changed();
    _showFrames();
  }

  void select(String? id) {
    if (id == selectedId) return;
    _history.commit();
    selectedId = id;
    _changed();
  }

  void remove() {
    final id = selectedId;
    if (!canRemove || id == null) return;
    selectedId = null;
    edit((d) => removeObject(d, id));
  }

  void trim(double startMs, double endMs) {
    final id = primary?.id;
    if (id == null) return;
    pause();
    playheadMs = 0;
    edit(
      (d) => syncDurationFromPrimary(
        setTrim(d, id, startMs, endMs),
        maxDurationMs: maxMs,
      ),
    );
    _showFrames();
  }

  void resetTrim() {
    final asset = assets[primary?.assetId];
    if (asset != null) trim(0, math.min(maxMs * 1.0, asset.durationMs));
  }

  // ---- cutout ----

  ({
    MediaObject media,
    Size natural,
    ui.Image? prev,
    String maskId,
    List<Offset> points,
    double radius,
    MaskBrush mode,
  })? _stroke;

  /// True during a brush stroke. The border is left out until it ends, because it is slow to draw.
  bool get painting => _stroke != null;

  void brushStart(Offset canvasPoint, MaskBrush mode, double size) {
    final media = cutoutTarget;
    final src = assets[media?.assetId];
    if (media == null || src == null || exporting) return;
    // A new mask per stroke, so undo goes back to the pixels before it.
    _stroke = (
      media: media,
      natural: src.natural,
      prev: assets[media.maskAssetId]?.image,
      maskId: newObjectId('mask'),
      points: [canvasToSource(media, src.natural, canvasPoint)],
      radius: size / math.max(media.transform.scaleX.abs(), 0.01),
      mode: mode,
    );
    _paintStroke();
    edit((d) => applyMask(d, media.id, _stroke!.maskId), 'brush');
  }

  void brushMove(Offset canvasPoint) {
    final s = _stroke;
    if (s == null) return;
    s.points.add(canvasToSource(s.media, s.natural, canvasPoint));
    _paintStroke();
    notifyListeners();
  }

  void brushEnd() {
    if (_stroke == null) return;
    _stroke = null;
    commit();
  }

  void _paintStroke() {
    final s = _stroke!;
    final old = assets[s.maskId];
    assets[s.maskId] = LoadedAsset.mask(
      drawMaskStroke(s.prev, s.natural, s.points, s.radius, s.mode),
    );
    old?.dispose();
  }

  void cutPolygon(List<Offset> canvasPoints) {
    final media = cutoutTarget;
    final src = assets[media?.assetId];
    if (media == null || src == null || canvasPoints.length < 3 || exporting) {
      return;
    }
    final id = newObjectId('mask');
    assets[id] = LoadedAsset.mask(
      drawMaskPolygon(
        assets[media.maskAssetId]?.image,
        src.natural,
        [for (final p in canvasPoints) canvasToSource(media, src.natural, p)],
      ),
    );
    edit((d) => applyMask(d, media.id, id));
  }

  // ---- playback ----

  double playheadMs = 0;
  Timer? _ticker;
  bool get playing => _ticker != null;

  /// Runs from the first shown frame, so a slow start does not skip part of the video.
  final Stopwatch _clock = Stopwatch();

  /// False once this device failed to decode in order; key frames have to do then.
  bool _decodesInOrder = true;

  /// The end of the clip shows its last frame, not nothing.
  double get paintMs {
    final duration = doc?.durationMs ?? 0;
    return duration <= 0 ? 0 : math.min(playheadMs, duration - 1);
  }

  void togglePlay() {
    if (playing) {
      pause();
      _showFrames();
      return;
    }
    final duration = doc?.durationMs ?? 0;
    if (duration <= 0) return;
    if (playheadMs >= duration) playheadMs = 0;
    final from = playheadMs;
    _clock
      ..stop()
      ..reset();
    _decodesInOrder = true;
    if (assets[primary?.assetId]?.videoPath == null) _clock.start();
    _ticker = Timer.periodic(const Duration(milliseconds: 33), (_) {
      playheadMs = from + _clock.elapsedMilliseconds;
      if (playheadMs >= (doc?.durationMs ?? 0)) {
        pause();
        playheadMs = 0;
      }
      _showFrames();
      notifyListeners();
    });
    notifyListeners();
  }

  void pause() {
    if (_ticker == null) return;
    _ticker!.cancel();
    _ticker = null;
    notifyListeners();
  }

  void seek(double ms) {
    pause();
    playheadMs = ms.clamp(0, doc?.durationMs ?? 0);
    _showFrames();
    notifyListeners();
  }

  double _sourceTime(MediaObject o, double t) =>
      mapCompToSource(o.keep, t) ?? o.keep!.startMs;

  bool _fetching = false;
  bool _again = false;

  /// Points every GIF and video at the playhead.
  void _showFrames() {
    final d = doc;
    if (d == null || d.durationMs <= 0) return;
    for (final o in d.objects.whereType<MediaObject>()) {
      final a = assets[o.assetId];
      if (a?.frames case final frames?) {
        a!.image = gifFrameAt(frames, a.delaysMs!, _sourceTime(o, paintMs));
      }
    }
    unawaited(_showVideoFrame());
  }

  /// One request at a time; positions passed while it runs are skipped, except the last.
  Future<void> _showVideoFrame() async {
    final o = primary;
    final asset = assets[o?.assetId];
    if (o == null || asset?.videoPath == null) return;
    if (_fetching) {
      _again = true;
      return;
    }
    _fetching = true;
    final mine = _session;
    final ticker = _ticker;
    final image = await _videoFrame(asset!.videoPath!, _sourceTime(o, paintMs));
    _fetching = false;
    if (ticker != null && identical(ticker, _ticker)) _clock.start();
    if (mine != _session || !identical(assets[o.assetId], asset)) {
      image?.dispose();
    } else if (image != null) {
      asset.image.dispose();
      asset.image = image;
      notifyListeners();
    }
    if (_again && !_disposed) {
      _again = false;
      unawaited(_showVideoFrame());
    }
  }

  Future<ui.Image?> _videoFrame(String path, double timeMs) async {
    if (playing && _decodesInOrder) {
      try {
        return await playbackFrame(path, timeMs, start: !_clock.isRunning);
      } catch (_) {
        _decodesInOrder = false;
      }
    }
    return scrubFrame(path, timeMs, accurate: !playing);
  }

  // ---- output ----

  Future<void> exportTo(
    FutureOr<void> Function(ExportPayload payload) onExport,
  ) async {
    if (doc == null || exporting) return;
    pause();
    _stroke = null;
    commit();
    final d = doc!;
    exporting = true;
    notice = null;
    notifyListeners();
    ui.Image? still;
    try {
      final video = primary;
      final path = assets[video?.assetId]?.videoPath;
      if (path != null) {
        still = await stillFrame(path, _sourceTime(video!, 0));
      }
      if (_disposed) return;
      final files = await exportAssets(d, assets);
      if (_disposed) return;
      final payload = await renderExports(
        d,
        (id) {
          final a = assets[id];
          if (a?.videoPath != null) return still;
          if (a?.frames case final frames?) {
            final o = d.objects
                .whereType<MediaObject>()
                .firstWhere((o) => o.assetId == id);
            return gifFrameAt(frames, a!.delaysMs!, _sourceTime(o, 0));
          }
          return a?.image;
        },
        sizes: sizeOf,
        assets: files,
      );
      if (_disposed) return;
      await onExport(payload);
      _saved = d;
    } catch (e, s) {
      if (e is! BlobEditorException) {
        debugPrint('blob_editor: export failed: $e\n$s');
      }
      notice = messageFor(
        e,
        'Something went wrong while saving. Your work is still here, so try again.',
      );
    } finally {
      still?.dispose();
      exporting = false;
      if (!_disposed) notifyListeners();
    }
  }
}
