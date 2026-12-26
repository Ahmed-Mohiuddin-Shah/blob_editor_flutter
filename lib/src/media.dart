/// Turning files into bitmaps the stage can draw, and back into files on export.
library;

import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart' show XFile;

import 'document.dart';
import 'errors.dart';
import 'mask.dart';
import 'ops.dart';
import 'render.dart';
import 'temp_file_stub.dart' if (dart.library.io) 'temp_file_io.dart';

/// Returns the file behind an asset id, or null when there is none.
typedef ResolveAsset = FutureOr<XFile?> Function(String assetId);

const _channel = MethodChannel('blob_editor/video_poster');

/// Bitmaps longer than this are decoded smaller; the canvas itself is only 1024.
const _maxDecodeEdge = 4096;

/// All frames of one GIF together. 48 million pixels is about 190 MB.
const _maxGifPixels = 48000000;

const _scrubWidth = 480;
const _stillWidth = 1280;

class LoadedAsset {
  LoadedAsset._({
    required this.kind,
    required this.image,
    required this.natural,
    this.durationMs = 0,
    this.file,
    this.frames,
    this.delaysMs,
    this.videoPath,
    this.tempPath,
    this.hasAudio = false,
  });

  /// A mask painted in the editor. It becomes a file on export.
  LoadedAsset.mask(ui.Image image)
      : this._(kind: MediaKind.image, image: image, natural: imageSize(image));

  final MediaKind kind;

  /// What the stage draws now. For GIFs and videos it follows the playhead.
  ui.Image image;

  /// Real size of the file; [image] may be smaller.
  final Size natural;
  final double durationMs;
  final XFile? file;
  final List<ui.Image>? frames;
  final List<int>? delaysMs;
  final String? videoPath;
  final String? tempPath;

  /// Video only. False when the file has no audio track.
  final bool hasAudio;

  void dispose() {
    final frames = this.frames;
    if (frames == null) {
      image.dispose();
    } else {
      for (final f in frames) {
        f.dispose();
      }
    }
    if (tempPath case final path?) unawaited(deleteTempFile(path));
  }
}

typedef AssetMap = Map<String, LoadedAsset>;

/// Trust the bytes, not the name: files often arrive without a useful extension.
Future<MediaKind> sniffKind(XFile file) async {
  if (file.mimeType?.startsWith('video/') ?? false) return MediaKind.video;
  final head = <int>[];
  await for (final chunk in file.openRead(0, math.min(12, await file.length()))) {
    head.addAll(chunk);
  }
  final ascii = String.fromCharCodes(head.take(12));
  if (ascii.startsWith('GIF8')) return MediaKind.gif;
  if (ascii.length == 12 && ascii.substring(4, 8) == 'ftyp') {
    final stillPhoto = RegExp('avif|avis|mif1|msf1|hei|hev');
    if (!stillPhoto.hasMatch(ascii.substring(8))) return MediaKind.video;
  }
  const matroska = [0x1a, 0x45, 0xdf, 0xa3];
  if (head.length >= 4 &&
      [for (var i = 0; i < 4; i++) head[i] == matroska[i]].every((b) => b)) {
    return MediaKind.video;
  }
  return MediaKind.image;
}

Future<LoadedAsset> loadAsset(XFile file, int maxDurationMs) async {
  final MediaKind kind;
  try {
    kind = await sniffKind(file);
  } catch (_) {
    throw const BlobEditorException("This file couldn't be read.");
  }
  return switch (kind) {
    MediaKind.image => _loadImage(file),
    MediaKind.gif => _loadGif(file, maxDurationMs),
    MediaKind.video => _loadVideo(file),
  };
}

Future<LoadedAsset> _loadImage(XFile file) async {
  try {
    final decoded = await _decode(await file.readAsBytes(), _maxDecodeEdge);
    return LoadedAsset._(
      kind: MediaKind.image,
      image: decoded.image,
      natural: decoded.natural,
      file: file,
    );
  } catch (_) {
    throw const BlobEditorException(
      "This image couldn't be opened. Try a PNG, JPEG or WebP file.",
    );
  }
}

Future<({ui.Image image, Size natural})> _decode(
  Uint8List bytes,
  int maxEdge,
) async {
  var natural = Size.zero;
  final codec = await ui.instantiateImageCodecWithSize(
    await ui.ImmutableBuffer.fromUint8List(bytes),
    getTargetSize: (w, h) {
      natural = Size(w.toDouble(), h.toDouble());
      final k = maxEdge / math.max(w, h);
      return k >= 1
          ? const ui.TargetImageSize()
          : ui.TargetImageSize(
              width: math.max(1, (w * k).round()),
              height: math.max(1, (h * k).round()),
            );
    },
  );
  try {
    return (image: (await codec.getNextFrame()).image, natural: natural);
  } finally {
    codec.dispose();
  }
}

Future<LoadedAsset> _loadGif(XFile file, int maxDurationMs) async {
  final frames = <ui.Image>[];
  final delays = <int>[];
  try {
    final codec = await ui.instantiateImageCodec(await file.readAsBytes());
    late Size natural;
    for (var i = 0; i < codec.frameCount; i++) {
      final f = await codec.getNextFrame();
      if (i == 0) natural = imageSize(f.image);
      final k = math.sqrt(
        _maxGifPixels / (natural.width * natural.height * codec.frameCount),
      );
      frames.add(k >= 1 ? f.image : _shrink(f.image, k));
      // Browsers show frames without a delay for 100 ms.
      final d = f.duration.inMilliseconds;
      delays.add(d <= 0 ? 100 : d);
    }
    codec.dispose();
    if (frames.isEmpty) throw StateError('empty');
    return LoadedAsset._(
      kind: MediaKind.gif,
      image: frames.first,
      natural: natural,
      durationMs: math.min(maxDurationMs, delays.fold(0, (a, b) => a + b)) * 1.0,
      file: file,
      frames: frames,
      delaysMs: delays,
    );
  } catch (_) {
    for (final f in frames) {
      f.dispose();
    }
    throw const BlobEditorException(
      "This GIF couldn't be opened. The file may be damaged.",
    );
  }
}

ui.Image _shrink(ui.Image image, double k) {
  final w = math.max(1, (image.width * k).floor());
  final h = math.max(1, (image.height * k).floor());
  final recorder = ui.PictureRecorder();
  Canvas(recorder).drawImageRect(
    image,
    Offset.zero & imageSize(image),
    Rect.fromLTWH(0, 0, w * 1.0, h * 1.0),
    Paint()..filterQuality = FilterQuality.medium,
  );
  final picture = recorder.endRecording();
  final out = picture.toImageSync(w, h);
  picture.dispose();
  image.dispose();
  return out;
}

Future<LoadedAsset> _loadVideo(XFile file) async {
  String? temp;
  try {
    var path = file.path;
    if (path.isEmpty) {
      temp = path = await newTempPath('.mp4');
      await file.saveTo(path);
    }
    final info = (await _channel.invokeMapMethod<String, Object>(
      'durationMs',
      {'path': path},
    ))!;
    final image = await _frame(path, 0, _scrubWidth, accurate: true);
    final width = (info['width'] as num?) ?? 0;
    final height = (info['height'] as num?) ?? 0;
    return LoadedAsset._(
      kind: MediaKind.video,
      image: image,
      natural: width > 0 && height > 0
          ? Size(width.toDouble(), height.toDouble())
          : imageSize(image),
      durationMs: math.max(1, (info['durationMs'] as num?) ?? 0).toDouble(),
      file: file,
      videoPath: path,
      tempPath: temp,
      hasAudio: info['hasAudio'] != false,
    );
  } catch (_) {
    if (temp != null) unawaited(deleteTempFile(temp));
    throw const BlobEditorException(
      "This video couldn't be opened. Try an MP4 file.",
    );
  }
}

Future<ui.Image> _frame(
  String path,
  double timeMs,
  int maxWidth, {
  required bool accurate,
}) async {
  final bytes = await _channel.invokeMethod<Uint8List>('posterPng', {
    'path': path,
    'maxWidth': maxWidth,
    'timeMs': timeMs,
    'accurate': accurate,
  });
  return (await _decode(bytes!, _maxDecodeEdge)).image;
}

/// Small frame for the stage. Null when that moment can't be read; keep showing the last one then.
Future<ui.Image?> scrubFrame(
  String path,
  double timeMs, {
  required bool accurate,
}) async {
  try {
    return await _frame(path, timeMs, _scrubWidth, accurate: accurate);
  } catch (_) {
    return null;
  }
}

/// The frame to show at [timeMs] while playing, or null when it is the one shown already. [start] is
/// true for the first frame after pressing Play. Throws when this device can't decode in order.
Future<ui.Image?> playbackFrame(
  String path,
  double timeMs, {
  required bool start,
}) async {
  final frame = await _channel.invokeMapMethod<String, Object>('playbackFrame', {
    'path': path,
    'maxWidth': _scrubWidth,
    'timeMs': timeMs,
    'start': start,
  });
  if (frame == null) return null;
  final buffer =
      await ui.ImmutableBuffer.fromUint8List(frame['pixels']! as Uint8List);
  final raw = ui.ImageDescriptor.raw(
    buffer,
    width: frame['width']! as int,
    height: frame['height']! as int,
    pixelFormat: ui.PixelFormat.rgba8888,
  );
  try {
    final codec = await raw.instantiateCodec();
    try {
      return (await codec.getNextFrame()).image;
    } finally {
      codec.dispose();
    }
  } finally {
    raw.dispose();
    buffer.dispose();
  }
}

/// Sharp frame for exported stills.
Future<ui.Image> stillFrame(String path, double timeMs) =>
    _frame(path, timeMs, _stillWidth, accurate: true);

Future<void> releaseVideo() async {
  try {
    await _channel.invokeMethod<void>('release');
  } on MissingPluginException {
    // Platforms without the plugin never opened a video.
  } on PlatformException {
    // Nothing left to free.
  }
}

ui.Image gifFrameAt(List<ui.Image> frames, List<int> delaysMs, double tMs) {
  final total = delaysMs.fold<int>(0, (a, b) => a + b);
  if (frames.length == 1 || total <= 0) return frames.first;
  final t = tMs % total;
  var end = 0;
  for (var i = 0; i < frames.length; i++) {
    end += delaysMs[i];
    if (t < end) return frames[i];
  }
  return frames.last;
}

/// Original bytes when the provider has them, so GIFs stay animated; otherwise a PNG of the picture.
Future<XFile> fileFromProvider(ImageProvider provider) async {
  switch (provider) {
    case ResizeImage():
      return fileFromProvider(provider.imageProvider);
    case MemoryImage():
      return XFile.fromData(provider.bytes);
    case FileImage():
      return XFile(provider.file.path);
    case AssetBundleImageProvider():
      final key = await provider.obtainKey(ImageConfiguration.empty);
      final data = await key.bundle.load(key.name);
      return XFile.fromData(Uint8List.sublistView(data));
    default:
      final done = Completer<ui.Image>();
      final stream = provider.resolve(ImageConfiguration.empty);
      final listener = ImageStreamListener(
        (info, _) {
          if (!done.isCompleted) done.complete(info.image.clone());
          info.dispose();
        },
        onError: (e, s) {
          if (!done.isCompleted) done.completeError(e, s);
        },
      );
      stream.addListener(listener);
      try {
        final image = await done.future;
        final bytes = await imageToPng(image);
        image.dispose();
        return XFile.fromData(bytes, mimeType: 'image/png');
      } finally {
        stream.removeListener(listener);
      }
  }
}

/// Load every asset a saved document needs. `missing` lists the ids that could not be loaded.
Future<({AssetMap assets, Set<String> missing})> loadDocumentAssets(
  CompositionDocument doc,
  XFile? primaryFile,
  ResolveAsset? resolveAsset,
  int maxDurationMs,
) async {
  final primaryId = primaryMedia(doc)?.assetId;
  final assets = <String, LoadedAsset>{};
  final missing = <String>{};
  await Future.wait([
    for (final id in collectAssetIds(doc))
      () async {
        try {
          final file = id == primaryId && primaryFile != null
              ? primaryFile
              : await resolveAsset?.call(id);
          if (file == null) throw const BlobEditorException('missing');
          assets[id] = await loadAsset(file, maxDurationMs);
        } catch (_) {
          missing.add(id);
        }
      }(),
  ]);
  return (assets: assets, missing: missing);
}

/// Rewrite crop-sized masks from older versions so they stay put when the crop changes.
CompositionDocument upgradeMasks(CompositionDocument doc, AssetMap assets) {
  var next = doc;
  for (final o in doc.objects.whereType<MediaObject>()) {
    final crop = o.crop;
    final src = assets[o.assetId];
    final mask = assets[o.maskAssetId];
    if (crop == null || src == null || mask == null) continue;
    if (!isLegacyMask(mask.natural, src.natural, crop)) continue;
    final id = newObjectId('mask');
    assets[id] = LoadedAsset.mask(
      expandLegacyMask(mask.image, src.natural, crop),
    );
    next = applyMask(next, o.id, id);
  }
  return next;
}

/// Drop what could not be loaded, for someone who chooses to continue without it.
CompositionDocument withoutAssets(CompositionDocument doc, Set<String> missing) {
  var next = doc;
  for (final o in doc.objects.whereType<MediaObject>()) {
    if (missing.contains(o.assetId)) {
      next = removeObject(next, o.id);
    } else if (missing.contains(o.maskAssetId)) {
      next = applyMask(next, o.id, null);
    }
  }
  return next;
}

Future<List<ExportAsset>> exportAssets(
  CompositionDocument doc,
  AssetMap assets,
) async {
  final out = <ExportAsset>[];
  Future<void> add(String id, ExportAssetRole role) async {
    final a = assets[id];
    if (a == null || out.any((x) => x.id == id)) return;
    var file = a.file;
    if (file == null) {
      final image = a.image.clone();
      try {
        file = XFile.fromData(
          await imageToPng(image),
          mimeType: 'image/png',
          name: '$id.png',
        );
      } finally {
        image.dispose();
      }
    }
    out.add(
      ExportAsset(
        id: id,
        file: file,
        kind: a.kind,
        role: role,
        width: a.natural.width.round(),
        height: a.natural.height.round(),
      ),
    );
  }

  final media = doc.objects.whereType<MediaObject>().toList();
  for (final o in media) {
    await add(
      o.assetId,
      o == media.first ? ExportAssetRole.primary : ExportAssetRole.overlay,
    );
    if (o.maskAssetId case final mask?) await add(mask, ExportAssetRole.mask);
  }
  return out;
}
