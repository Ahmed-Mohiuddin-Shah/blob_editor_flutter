import 'dart:ui' as ui;

import 'package:blob_editor/blob_editor.dart';
import 'package:blob_editor/src/controls.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers.dart';

void main() {
  setUpAll(loadPackageFonts);

  const assets = [
    PrintAssetMeta(id: 'a', label: 'Cat'),
    PrintAssetMeta(id: 'b', label: 'Dog'),
  ];
  late List<PrintExportPayload> out;
  setUp(() => out = []);

  Future<void> tap(WidgetTester tester, String label) async {
    await tester.ensureVisible(find.bySemanticsLabel(label).first);
    await tester.pump();
    await tester.tap(find.bySemanticsLabel(label).first);
    await tester.pump();
  }

  Future<PrintDocument> export(WidgetTester tester) async {
    final before = out.length;
    await tester.tap(find.bySemanticsLabel('Export'));
    await settle(tester);
    expect(out.length, before + 1);
    return out.last.document;
  }

  ui.Image image(String id) => solid(id == 'a' ? const Size(100, 50) : const Size(50, 50), 0xFFFF0000);

  testWidgets('place, drag, undo; new stickers keep the layout and load once', (tester) async {
    final loads = <String>[];
    Widget layout(List<PrintAssetMeta> assets) => PrintLayout(
          assets: List.of(assets),
          resolveAsset: (id) async {
            loads.add(id);
            return image(id);
          },
          onExport: out.add,
        );
    await show(tester, layout(assets.take(1).toList()));
    await settle(tester, 1);
    expect(tester.widget<BlobButton>(find.byType(BlobButton).first).onPressed, isNull);
    await tap(tester, 'Add Cat');
    await show(tester, layout(assets));
    await settle(tester, 1);
    await show(tester, layout(assets));
    expect(loads, ['a', 'b']);
    var doc = await export(tester);
    expect(doc.items.single.assetId, 'a');

    // The page is as wide as its box: 210 mm. The sticker sits at 10,10 and is 40 by 20 mm.
    final page = tester.getRect(find.bySemanticsLabel(RegExp('Page, 1')));
    final mm = (page.width - 20) / 210;
    final from = page.topLeft + const Offset(10, 10) + const Offset(20, 20) * mm;
    await tester.dragFrom(from, Offset(50 * mm, 30 * mm));
    await tester.pump();
    doc = await export(tester);
    expect(doc.items.single.xMm, closeTo(60, 0.5));
    expect(doc.items.single.yMm, closeTo(40, 0.5));
    await tap(tester, 'Undo');
    expect((await export(tester)).items.single.xMm, 10);
  });

  testWidgets('page size follows the document, and grid fills it', (tester) async {
    await show(tester, PrintLayout(
      document: createEmptyPrintDocument(pageA5()).toJson(),
      assets: assets,
      resolveAsset: (id) async => image(id),
      onExport: out.add,
    ));
    await settle(tester, 1);
    await tap(tester, 'Page');
    expect(tester.widget<Segmented<String>>(find.byType(Segmented<String>)).value, 'A5');
    await tap(tester, 'Grid');
    await tap(tester, 'Fill page');
    final doc = await export(tester);
    expect(doc.page.widthMm, 148);
    expect(doc.items, hasLength(2));
  });

  testWidgets('a sticker that will not load is named, and nothing is exported', (tester) async {
    await show(tester, PrintLayout(
      assets: assets,
      resolveAsset: (id) async => id == 'a' ? throw Exception('offline') : image(id),
      onExport: out.add,
    ));
    await settle(tester, 1);
    await tap(tester, 'Add Cat');
    await tester.tap(find.bySemanticsLabel('Export'));
    await settle(tester);
    expect(out, isEmpty);
    expect(find.textContaining('"Cat" couldn\'t be loaded'), findsOneWidget);
  });

  testWidgets('unreadable layout starts empty and says so', (tester) async {
    await show(tester, PrintLayout(
      document: const {'version': 1, 'page': 3},
      assets: assets,
      resolveAsset: (id) async => image(id),
      onExport: out.add,
    ));
    expect(find.textContaining("saved layout couldn't be read"), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
