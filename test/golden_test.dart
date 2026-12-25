// Pictures of each screen. Update with: flutter test --update-goldens test/golden_test.dart
import 'dart:ui' as ui;

import 'package:blob_editor/blob_editor.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers.dart';

void main() {
  setUpAll(loadPackageFonts);

  ui.Image picture() => draw(const Size(500, 400), (c) {
        c.drawRect(const Rect.fromLTWH(0, 0, 500, 400), fill(0xFF38BDF8));
        c.drawCircle(const Offset(250, 210), 150, fill(0xFFFFD60A));
        c.drawCircle(const Offset(200, 170), 18, fill(0xFF000000));
        c.drawCircle(const Offset(300, 170), 18, fill(0xFF000000));
      });

  Future<Map<String, dynamic>> design(Map<String, XFile> files) async {
    var doc = createFromSource('1', 500, 400);
    final id = doc.objects.first.id;
    doc = applyMask(doc, id, '2');
    doc = setOutline(doc, id, const OutlineStyle(color: '#ffffff', width: 10));
    doc = addText(doc, text: 'GOOD MORNING');
    files['1'] = await pngFile(picture());
    files['2'] = await pngFile(draw(const Size(500, 400),
        (c) => c.drawCircle(const Offset(250, 210), 150, fill(0xFFFFFFFF))));
    return doc.toJson();
  }

  const phone = Size(390, 844);
  for (final (name, size, mode, tool) in [
    ('phone_light_adjust', phone, BlobThemeMode.light, 'Adjust'),
    ('phone_dark_cutout', phone, BlobThemeMode.dark, 'Cutout'),
    ('phone_light_text', phone, BlobThemeMode.light, 'Text'),
    ('phone_dark_crop', phone, BlobThemeMode.dark, 'Crop'),
    ('tablet_light', const Size(1180, 820), BlobThemeMode.light, 'Background'),
    ('landscape_dark', const Size(844, 390), BlobThemeMode.dark, 'Adjust'),
  ]) {
    testWidgets(name, (tester) async {
      final files = <String, XFile>{};
      final doc = (await tester.runAsync(() => design(files)))!;
      await show(
        tester,
        BlobEditor(
          document: doc,
          resolveAsset: (id) => files[id],
          themeMode: mode,
          title: const Text('New sticker'),
          exportLabel: 'Next',
          onCancel: () {},
          onExport: (_) {},
        ),
        size: size,
      );
      await settle(tester);
      if (tool != 'Adjust') await tester.tap(find.text(tool));
      await tester.pumpAndSettle();
      if (tool == 'Text') {
        await tester.tap(find.text('Add text'));
        await tester.pumpAndSettle();
      }
      await expectLater(find.byType(BlobEditor), matchesGoldenFile('goldens/$name.png'));
    });
  }

  testWidgets('gif', (tester) async {
    await show(tester, BlobEditor(
      sourceFile: await gifFile(),
      themeMode: BlobThemeMode.light,
      onExport: (_) {},
    ));
    await settle(tester);
    await tester.tap(find.bySemanticsLabel('Size previews'));
    await tester.pumpAndSettle();
    await expectLater(find.byType(BlobEditor), matchesGoldenFile('goldens/phone_light_gif.png'));
  });

  testWidgets('print', (tester) async {
    final image = picture();
    await show(tester, PrintLayout(
      themeMode: BlobThemeMode.light,
      title: const Text('Sticker sheet'),
      assets: [for (var i = 0; i < 7; i++) PrintAssetMeta(id: '$i', label: 'Sun $i')],
      resolveAsset: (_) async => image,
      onCancel: () {},
      onExport: (_) {},
    ));
    await settle(tester);
    await tester.tap(find.bySemanticsLabel('Add Sun 0'));
    await tester.pump();
    await tester.tap(find.bySemanticsLabel('Add Sun 1'));
    await tester.pumpAndSettle();
    await expectLater(find.byType(PrintLayout), matchesGoldenFile('goldens/phone_light_print.png'));
  });
}
