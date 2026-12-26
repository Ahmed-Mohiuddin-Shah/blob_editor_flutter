import 'dart:async';
import 'dart:ui' as ui;

import 'package:blob_editor/blob_editor.dart';
import 'package:blob_editor/src/controls.dart';
import 'package:blob_editor/src/stage.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

import 'helpers.dart';

class _Gallery extends ImagePickerPlatform with MockPlatformInterfaceMixin {
  XFile? next;
  Object? error;

  @override
  Future<List<XFile>> getMedia({required MediaOptions options}) async {
    if (error != null) throw error!;
    return [?next];
  }

  @override
  Future<XFile?> getImageFromSource({
    required ImageSource source,
    ImagePickerOptions options = const ImagePickerOptions(),
  }) async =>
      next;
}

void main() {
  setUpAll(loadPackageFonts);

  late _Gallery gallery;
  late XFile photo; // 400x200 quadrants, so it fills the canvas width
  setUp(() async {
    gallery = _Gallery();
    ImagePickerPlatform.instance = gallery;
    photo = await pngFile(quadrants(const Size(400, 200)));
  });

  /// Presses Export and returns what the host got.
  Future<ExportPayload> export(WidgetTester tester, List<ExportPayload> out) async {
    final before = out.length;
    await tester.tap(find.bySemanticsLabel('Export'));
    await settle(tester, 10);
    expect(out.length, before + 1);
    return out.last;
  }

  /// Canvas units to screen.
  Offset at(WidgetTester tester, double x, double y) {
    final stage = tester.getRect(find.bySemanticsLabel('Sticker canvas'));
    final k = (stage.width - 2 * stageBleed) / canvasSize;
    return stage.topLeft + const Offset(stageBleed, stageBleed) + Offset(x, y) * k;
  }

  Future<void> tapButton(WidgetTester tester, String label) async {
    await tester.ensureVisible(find.bySemanticsLabel(label).first);
    await tester.pump();
    await tester.tap(find.bySemanticsLabel(label).first);
    await tester.pump();
  }

  bool enabled(WidgetTester tester, String label) => tester
      .widgetList<BlobIconButton>(find.byType(BlobIconButton))
      .firstWhere((b) => b.label == label)
      .onPressed != null;

  Future<List<int>> alphaAt(ExportPayload p, String id, int x, int y) async {
    final a = p.assets.firstWhere((a) => a.id == id);
    final codec = await ui.instantiateImageCodec(await a.file.readAsBytes());
    final image = (await codec.getNextFrame()).image;
    final px = (await image.toByteData())!.buffer.asUint8List();
    return pixelAt(px, x, y, width: image.width);
  }

  testWidgets('brush strokes are kept whole and undo one at a time', (tester) async {
    final out = <ExportPayload>[];
    await show(tester, BlobEditor(sourceFile: photo, onExport: out.add));
    await settle(tester);
    await tapButton(tester, 'Cutout');
    await tapButton(tester, 'Erase');

    Future<void> stroke(double y) async {
      final g = await tester.startGesture(at(tester, 200, y));
      for (var x = 220.0; x <= 800; x += 20) {
        await g.moveTo(at(tester, x, y));
        if (x % 100 == 0) await tester.pump();
      }
      await g.up();
      await tester.pump();
    }

    // The picture covers y 256 to 768; one canvas unit is 400/1024 source pixels.
    await stroke(400);
    await stroke(600);
    var payload = await export(tester, out);
    String mask() => (payload.document.objects.first as MediaObject).maskAssetId!;
    await tester.runAsync(() async {
      for (final x in [100, 200, 300]) {
        expect((await alphaAt(payload, mask(), x, 56))[3], 0, reason: 'first stroke at $x');
        expect((await alphaAt(payload, mask(), x, 134))[3], 0, reason: 'second stroke at $x');
      }
      expect((await alphaAt(payload, mask(), 200, 100))[3], 255);
    });

    await tapButton(tester, 'Undo');
    payload = await export(tester, out);
    await tester.runAsync(() async {
      expect((await alphaAt(payload, mask(), 200, 56))[3], 0);
      expect((await alphaAt(payload, mask(), 200, 134))[3], 255);
    });
    await tapButton(tester, 'Undo');
    payload = await export(tester, out);
    expect((payload.document.objects.first as MediaObject).maskAssetId, isNull);
    expect(payload.mask, isNull);
  });

  testWidgets('added images are exported, can be selected by tapping, moved and removed', (tester) async {
    final out = <ExportPayload>[];
    await show(tester, BlobEditor(sourceFile: photo, onExport: out.add));
    await settle(tester);
    gallery.next = await tester.runAsync(() => pngFile(solid(const Size(100, 100), 0xFFFFFFFF)));
    await tapButton(tester, 'Add image');
    await tapButton(tester, 'Choose image');
    await settle(tester);

    var p = await export(tester, out);
    expect(p.assets.map((a) => a.role), [ExportAssetRole.primary, ExportAssetRole.overlay]);
    expect(p.assets.map((a) => a.width), [400, 100]);
    expect(p.assets.map((a) => a.id).toSet(), hasLength(2));

    // The overlay is 512 wide in the middle. Select the photo beside it, then drag the overlay.
    await tester.tapAt(at(tester, 80, 512));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.bySemanticsLabel('Remove image'), findsNothing);
    await tester.dragFrom(at(tester, 512, 512), at(tester, 612, 612) - at(tester, 512, 512));
    await tester.pump();
    expect(find.bySemanticsLabel('Remove image'), findsOneWidget);
    p = await export(tester, out);
    expect(p.document.objects.first.transform.x, 512);
    expect(p.document.objects.last.transform.x, closeTo(612, 1));
    expect(p.document.objects.last.transform.y, closeTo(612, 1));

    await tapButton(tester, 'Remove image');
    p = await export(tester, out);
    expect(p.document.objects, hasLength(1));
    expect(p.assets, hasLength(1));
  });

  testWidgets('two fingers resize and turn the selected object as one undo step', (tester) async {
    final out = <ExportPayload>[];
    await show(tester, BlobEditor(sourceFile: photo, onExport: out.add));
    await settle(tester);
    final before = (await export(tester, out)).document.objects.first.transform;
    final a = await tester.startGesture(at(tester, 412, 512), pointer: 1);
    final b = await tester.startGesture(at(tester, 612, 512), pointer: 2);
    // Half as far apart and a quarter turn.
    await b.moveTo(at(tester, 412, 612));
    await tester.pump();
    await b.up();
    await a.up();
    await tester.pump();
    final t = (await export(tester, out)).document.objects.first.transform;
    expect(t.scaleX, closeTo(before.scaleX / 2, 0.01));
    expect(t.rotation, closeTo(90, 0.5));
    await tapButton(tester, 'Undo');
    expect(enabled(tester, 'Undo'), isFalse);
    expect((await export(tester, out)).document.objects.first.transform.rotation, 0);
  });

  testWidgets('crop handle moves one edge and keeps the picture still', (tester) async {
    final out = <ExportPayload>[];
    await show(tester, BlobEditor(sourceFile: photo, onExport: out.add));
    await settle(tester);
    await tapButton(tester, 'Crop');
    await tester.dragFrom(at(tester, 0, 512), at(tester, 256, 512) - at(tester, 0, 512));
    await tester.pump();
    final p = await export(tester, out);
    final m = p.document.objects.first as MediaObject;
    expect(m.crop!.x, closeTo(100, 1));
    expect(m.crop!.width, closeTo(300, 1));
    expect(m.transform.x, closeTo(640, 2));
    await tapButton(tester, 'Undo');
    expect((( await export(tester, out)).document.objects.first as MediaObject).crop!.width, 400);
  });

  testWidgets('a saved design reopens with its cutout and added image, unchanged', (tester) async {
    var doc = createFromSource('10', 400, 200);
    doc = applyMask(doc, doc.objects.first.id, '11');
    doc = addMedia(doc, assetId: '12', kind: MediaKind.image, naturalWidth: 50, naturalHeight: 50);
    final files = (await tester.runAsync(() async => {
          '10': photo,
          '11': await pngFile(keepMask(const Size(400, 200), const Rect.fromLTWH(0, 0, 200, 200))),
          '12': await pngFile(solid(const Size(50, 50), 0xFF00FFFF)),
        }))!;
    final out = <ExportPayload>[];
    await show(tester, BlobEditor(
      document: doc.toJson(),
      resolveAsset: (id) => files[id],
      onExport: out.add,
    ));
    await settle(tester);
    final p = await export(tester, out);
    expect(p.document.toJson(), doc.toJson());
    expect(p.assets.map((a) => (a.id, a.role.name)), [('10', 'primary'), ('11', 'mask'), ('12', 'overlay')]);
  });

  testWidgets('missing parts are never dropped without asking', (tester) async {
    var doc = createFromSource('10', 400, 200);
    doc = addMedia(doc, assetId: '12', kind: MediaKind.image, naturalWidth: 50, naturalHeight: 50);
    final out = <ExportPayload>[];
    await show(tester, BlobEditor(
      document: doc.toJson(),
      resolveAsset: (id) => id == '10' ? photo : null,
      onExport: out.add,
    ));
    await settle(tester);
    expect(find.textContaining("couldn't be loaded"), findsOneWidget);
    await tapButton(tester, 'Continue without them');
    expect((await export(tester, out)).document.objects, hasLength(1));
  });

  testWidgets('broken files and documents show a message', (tester) async {
    await show(tester, BlobEditor(
      sourceFile: XFile.fromData(Uint8List.fromList([1, 2, 3, 4])),
      onExport: (_) {},
    ));
    await settle(tester);
    expect(find.textContaining("This image couldn't be opened"), findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);

    await show(tester, BlobEditor(key: UniqueKey(), document: const {'version': 9}, onExport: (_) {}));
    await settle(tester);
    expect(find.textContaining("saved design couldn't be read"), findsOneWidget);
  });

  testWidgets('a failed save keeps the work, shows why, and stays unsaved', (tester) async {
    final dirty = <bool>[];
    var fail = true;
    await show(tester, BlobEditor(
      sourceFile: photo,
      onDirtyChange: dirty.add,
      onExport: (_) async {
        if (fail) throw const BlobEditorException('This sticker is too big to upload.');
      },
    ));
    await settle(tester);
    expect(dirty, isEmpty);
    await tapButton(tester, 'Text');
    await tapButton(tester, 'Add text');
    expect(dirty, [true]);
    await tester.tap(find.bySemanticsLabel('Export'));
    await settle(tester, 10);
    expect(find.text('This sticker is too big to upload.'), findsOneWidget);
    expect(dirty, [true]);
    fail = false;
    await tester.tap(find.bySemanticsLabel('Export'));
    await settle(tester, 10);
    expect(find.text('This sticker is too big to upload.'), findsNothing);
    expect(dirty, [true, false]);
  });

  testWidgets('typing is one undo step, and undo updates the field', (tester) async {
    final out = <ExportPayload>[];
    await show(tester, BlobEditor(sourceFile: photo, onExport: out.add));
    await settle(tester);
    await tapButton(tester, 'Text');
    await tapButton(tester, 'Add text');
    final field = find.byType(TextField).first;
    await tester.enterText(field, 'HI');
    await tester.enterText(field, 'HI MUM');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    await tapButton(tester, 'Undo');
    expect(tester.widget<TextField>(field).controller!.text, 'TOP TEXT');
    await tapButton(tester, 'Redo');
    expect(((await export(tester, out)).document.objects.last as TextObject).text, 'HI MUM');
  });

  testWidgets('GIFs play from their own frames and export the first', (tester) async {
    final out = <ExportPayload>[];
    final gif = await gifFile();
    await show(tester, BlobEditor(sourceFile: gif, onExport: out.add));
    await settle(tester);
    expect(find.text('0.0s / 1.0s'), findsOneWidget);
    final p = await export(tester, out);
    expect(p.document.durationMs, 1000);
    expect(p.assets.single.kind, MediaKind.gif);
    expect(await tester.runAsync(p.assets.single.file.readAsBytes), await tester.runAsync(gif.readAsBytes));
    await tester.runAsync(() async {
      final i = (await (await ui.instantiateImageCodec(p.full)).getNextFrame()).image;
      expect(pixelAt((await i.toByteData())!.buffer.asUint8List(), 512, 512), [255, 0, 0, 255]);
    });
    expect(find.bySemanticsLabel('Cutout'), findsNothing);
  });

  testWidgets('videos use their real size, sound stays on, and stills are sharp', (tester) async {
    final calls = <MethodCall>[];
    final frame = (await tester.runAsync(() async => (await pngFile(solid(const Size(48, 27), 0xFF00FF00))).readAsBytes()))!;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('blob_editor/video_poster'),
      (call) async {
        calls.add(call);
        return switch (call.method) {
          'durationMs' => {
            'durationMs': 14000,
            'width': 1920,
            'height': 1080,
            'hasAudio': true,
          },
          'posterPng' => frame,
          _ => null,
        };
      },
    );
    final out = <ExportPayload>[];
    await show(tester, BlobEditor(
      sourceFile: XFile('/videos/clip.mp4', mimeType: 'video/mp4'),
      maxDurationMs: 12000,
      onExport: out.add,
    ));
    await settle(tester);
    final p = await export(tester, out);
    final m = p.document.objects.single as MediaObject;
    expect((m.crop!.width, m.crop!.height), (1920, 1080));
    expect(p.document.durationMs, 12000);
    expect(p.document.audio!.muteSource, isFalse);
    expect(p.assets.single.file.path, '/videos/clip.mp4');
    final last = calls.lastWhere((c) => c.method == 'posterPng');
    expect(last.arguments['maxWidth'], 1280);
    await tester.runAsync(() async {
      final i = (await (await ui.instantiateImageCodec(p.full)).getNextFrame()).image;
      final px = (await i.toByteData())!.buffer.asUint8List();
      expect(pixelAt(px, 30, 512), [0, 255, 0, 255], reason: 'the frame fills the whole width');
      expect(pixelAt(px, 512, 100), [0, 0, 0, 255]);
    });
    expect(find.bySemanticsLabel('Sound'), findsOneWidget);
  });

  testWidgets('videos with no audio stay muted and hide Sound', (tester) async {
    final frame = (await tester.runAsync(() async => (await pngFile(solid(const Size(48, 27), 0xFF00FF00))).readAsBytes()))!;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('blob_editor/video_poster'),
      (call) async {
        return switch (call.method) {
          'durationMs' => {
            'durationMs': 2000,
            'width': 640,
            'height': 360,
            'hasAudio': false,
          },
          'posterPng' => frame,
          _ => null,
        };
      },
    );
    final out = <ExportPayload>[];
    await show(tester, BlobEditor(
      sourceFile: XFile('/videos/silent.mp4', mimeType: 'video/mp4'),
      onExport: out.add,
    ));
    await settle(tester);
    expect(find.bySemanticsLabel('Sound'), findsNothing);
    final p = await export(tester, out);
    expect(p.document.audio!.muteSource, isTrue);
  });

  testWidgets('the border looks equally wide on small and camera-sized photos', (tester) async {
    for (final width in [400.0, 2400.0]) {
      final out = <ExportPayload>[];
      final file = await tester.runAsync(() => pngFile(quadrants(Size(width, width / 2))));
      await show(tester, BlobEditor(key: UniqueKey(), sourceFile: file, onExport: out.add));
      await settle(tester, 12);
      await tapButton(tester, 'Cutout');
      await tapButton(tester, 'White sticker border');
      final media = (await export(tester, out)).document.objects.single as MediaObject;
      expect(media.outline!.width * media.transform.scaleX, closeTo(8, 0.01));
    }
  });

  testWidgets('clock and battery stay readable in both themes', (tester) async {
    for (final (mode, icons) in [
      (BlobThemeMode.dark, Brightness.light),
      (BlobThemeMode.light, Brightness.dark),
    ]) {
      await show(tester, BlobEditor(key: UniqueKey(), sourceFile: photo, themeMode: mode, onExport: (_) {}));
      await settle(tester);
      expect(SystemChrome.latestStyle!.statusBarIconBrightness, icons);
    }
  });

  testWidgets('screen readers get a name with every slider, and Play on its own', (tester) async {
    final file = await gifFile();
    await show(tester, BlobEditor(sourceFile: file, onExport: (_) {}));
    await settle(tester);
    expect(
      tester.getSemantics(find.bySemanticsLabel('Position')),
      isSemantics(isSlider: true, hasIncreaseAction: true),
    );
    expect(
      tester.getSemantics(find.bySemanticsLabel('Size')),
      isSemantics(isSlider: true, hasIncreaseAction: true),
    );
    expect(
      tester.getSemantics(find.bySemanticsLabel('Play')),
      isSemantics(isButton: true, hasTapAction: true),
    );
  });

  testWidgets('photo access refused explains itself', (tester) async {
    gallery.error = PlatformException(code: 'photo_access_denied');
    var left = false;
    await show(tester, BlobEditor(onExport: (_) {}, onCancel: () => left = true));
    await settle(tester, 2);
    expect(find.textContaining('Allow photo access'), findsOneWidget);
    expect(left, isFalse);
  });

  testWidgets('closing the gallery goes back, as before', (tester) async {
    var left = 0;
    await show(tester, BlobEditor(onExport: (_) {}, onCancel: () => left++));
    await settle(tester, 2);
    expect(left, 1);
  });

  testWidgets('touches on the canvas do not scroll the page around it', (tester) async {
    final scroll = ScrollController();
    final out = <ExportPayload>[];
    await show(tester, ListView(controller: scroll, children: [
      BlobEditor(sourceFile: photo, onExport: out.add),
      const SizedBox(height: 1000),
    ]));
    await settle(tester);
    await tester.dragFrom(at(tester, 512, 512), const Offset(0, -80));
    await tester.pump();
    expect(scroll.offset, 0);
    expect((await export(tester, out)).document.objects.first.transform.y, lessThan(400));
  });

  testWidgets('no overflow on small, large, landscape and large-text screens', (tester) async {
    for (final (size, scale) in [
      (const Size(320, 480), 1.0),
      (const Size(390, 844), 2.0),
      (const Size(844, 390), 1.0),
      (const Size(1200, 800), 1.0),
      (const Size(390, 320), 1.0),
    ]) {
      await show(
        tester,
        MediaQuery(
          data: MediaQueryData(size: size, textScaler: TextScaler.linear(scale)),
          child: BlobEditor(key: UniqueKey(), sourceFile: await gifFile(), onExport: (_) {}, onCancel: () {}),
        ),
        size: size,
      );
      await settle(tester);
      if (size.height > 340) await tapButton(tester, 'Text');
      expect(tester.takeException(), isNull, reason: '$size at $scale');
    }
  });

  testWidgets('leaving while media loads or saves is safe', (tester) async {
    final gate = Completer<void>();
    await show(tester, BlobEditor(sourceFile: photo, onExport: (_) => gate.future));
    await show(tester, const SizedBox());
    await settle(tester);
    await show(tester, BlobEditor(sourceFile: photo, onExport: (_) => gate.future));
    await settle(tester);
    await tester.tap(find.bySemanticsLabel('Export'));
    await tester.pump();
    await show(tester, const SizedBox());
    gate.complete();
    await settle(tester);
    expect(tester.takeException(), isNull);
  });
}
