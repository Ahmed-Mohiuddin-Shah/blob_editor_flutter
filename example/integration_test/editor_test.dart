// Runs on a device or simulator, where the video plugin exists:
//   flutter test integration_test
import 'dart:ui' as ui;

import 'package:blob_editor/blob_editor.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

Future<Color> pixel(Uint8List png, int x, int y) async {
  final image = (await (await ui.instantiateImageCodec(png)).getNextFrame()).image;
  final px = (await image.toByteData())!;
  final i = (y * image.width + x) * 4;
  return Color.fromARGB(
    px.getUint8(i + 3),
    px.getUint8(i),
    px.getUint8(i + 1),
    px.getUint8(i + 2),
  );
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  Future<void> waitFor(WidgetTester tester, bool Function() done) async {
    for (var i = 0; i < 100 && !done(); i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(done(), isTrue, reason: 'timed out');
  }

  // Two seconds: one red, one green.
  for (final (name, width, height) in [('flat', 320, 180), ('portrait', 180, 320)]) {
    testWidgets('$name video: real size, trim, sharp still', (tester) async {
      final data = await rootBundle.load('integration_test/assets/$name.mp4');
      final out = <ExportPayload>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: BlobEditor(
              sourceFile: XFile.fromData(Uint8List.sublistView(data)),
              onExport: out.add,
            ),
          ),
        ),
      );
      await waitFor(tester, () => find.text('Start here').evaluate().isNotEmpty);

      await tester.tap(find.text('Export'));
      await waitFor(tester, () => out.length == 1);
      final media = out.first.document.objects.single as MediaObject;
      expect((media.crop!.width, media.crop!.height), (width, height));
      expect(out.first.document.durationMs, closeTo(2000, 100));
      final first = await pixel(out.first.full, 512, 512);
      expect(first.r, greaterThan(0.8));
      expect(first.g, lessThan(0.2));

      // Start the clip in its second half.
      final slider = tester.getRect(find.byType(Slider).first);
      await tester.tapAt(Offset(slider.left + slider.width * 0.75, slider.center.dy));
      await tester.pump(const Duration(milliseconds: 500));
      await tester.tap(find.text('Start here'));
      await tester.pump(const Duration(milliseconds: 500));
      await tester.tap(find.text('Export'));
      await waitFor(tester, () => out.length == 2);
      expect(out.last.document.durationMs, lessThan(1000));
      final later = await pixel(out.last.full, 512, 512);
      expect(later.g, greaterThan(0.8));
      expect(later.r, lessThan(0.2));
    });
  }

  testWidgets('a picture can be painted on and exported', (tester) async {
    final recorder = ui.PictureRecorder();
    Canvas(recorder).drawColor(const Color(0xFFF10EA0), BlendMode.src);
    final image = await recorder.endRecording().toImage(600, 600);
    final png = (await image.toByteData(format: ui.ImageByteFormat.png))!;
    final out = <ExportPayload>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: BlobEditor(
            sourceFile: XFile.fromData(Uint8List.sublistView(png)),
            onExport: out.add,
          ),
        ),
      ),
    );
    await waitFor(tester, () => find.text('Cutout').evaluate().isNotEmpty);
    await tester.tap(find.text('Cutout'));
    await tester.pump();
    await tester.tap(find.text('Erase'));
    await tester.pump();
    final stage = tester.getCenter(find.bySemanticsLabel('Sticker canvas'));
    await tester.timedDragFrom(
      stage - const Offset(60, 0),
      const Offset(120, 0),
      const Duration(milliseconds: 400),
    );
    await tester.pump();
    await tester.tap(find.text('Export'));
    await waitFor(tester, () => out.isNotEmpty);
    expect((await pixel(out.single.full, 512, 512)).a, 0);
    expect((await pixel(out.single.full, 512, 100)).a, 1);
  });
}
