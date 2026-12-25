import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:blob_editor/blob_editor.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers.dart';

void main() {
  setUpAll(loadPackageFonts);

  final shared = jsonDecode(File('test/render-cases.json').readAsStringSync());
  group('render cases shared with the npm package', () {
    for (final c in shared['cases'] as List) {
      test(c['name'], () async {
        final images = <String, ui.Image>{};
        for (final e in (c['assets'] as Map).entries) {
          final a = e.value as Map;
          final size = ui.Size(a['width'] * 1.0, a['height'] * 1.0);
          images[e.key as String] = a['keep'] == null
              ? quadrants(size)
              : keepMask(size, _rect(a['keep']));
        }
        final doc = validateDocument(c['document']);
        final px = await pixels(await renderFrameImage(doc, (id) => images[id], 0));
        for (final s in c['samples'] as List) {
          final got = pixelAt(px, s['x'], s['y']);
          final want = (s['rgba'] as List).cast<int>();
          final off = want[3] == 0
              ? got[3]
              : [for (var i = 0; i < 4; i++) (got[i] - want[i]).abs()].reduce(math.max);
          expect(off, lessThan(12), reason: '(${s['x']}, ${s['y']}) was $got, expected $want');
        }
        final ink = c['ink_centre'];
        if (ink != null) {
          final b = inkBounds(px);
          expect(b.center.dx, closeTo(ink['x'], ink['tolerance'] * 1.0));
          expect(b.center.dy, closeTo(ink['y'], ink['tolerance'] * 1.0));
        }
      });
    }
  });

  test('text lands where the web editor puts it', () async {
    final doc = addText(
      createEmptyDocument(),
      text: 'HHHH',
      fontSize: 120,
      transform: const Transform2D(x: 400, y: 300, scaleX: 1, scaleY: 1, rotation: 0),
      style: const ObjectTextStyle(fill: '#ffffff', stroke: '#000000', strokeWidth: 0),
    );
    final b = inkBounds(await pixels(await renderFrameImage(doc, (_) => null, 0)));
    // Measured in Chromium with the same font.
    expect(b.left, closeTo(284, 2));
    expect(b.top, closeTo(230, 2));
    expect(b.right, closeTo(515, 2));
    expect(b.bottom, closeTo(333, 2));
  });

  test('a bitmap decoded smaller than the file still crops in real pixels', () async {
    // 400x200 file, decoded at half size; crop the right half.
    final small = quadrants(const ui.Size(200, 100));
    var doc = createFromSource('v', 400, 200);
    final id = doc.objects.first.id;
    doc = updateCrop(doc, id, const CropRect(x: 200, y: 0, width: 200, height: 200));
    doc = updateTransform(doc, id, scaleX: 2, scaleY: 2);
    final px = await pixels(await renderFrameImage(doc, (_) => small, 0,
        sizes: (_) => const ui.Size(400, 200)));
    expect(pixelAt(px, 512, 400), [0, 255, 0, 255]);
    expect(pixelAt(px, 512, 620), [255, 255, 0, 255]);
    expect(pixelAt(px, 300, 512)[3], 0);
  });

  test('nothing is left along the edge of a masked picture', () async {
    var doc = createFromSource('a', 500, 333);
    final id = doc.objects.first.id;
    doc = applyMask(doc, id, 'm');
    doc = updateTransform(doc, id, y: 512.4, rotation: 3);
    const size = ui.Size(500, 333);
    final images = {
      'a': solid(size, 0xFF0000FF),
      'm': keepMask(size, const ui.Rect.fromLTWH(200, 100, 100, 100)),
    };
    final b = inkBounds(await pixels(await renderFrameImage(doc, (id) => images[id], 0)), above: 0);
    expect(b.width, lessThan(240));
    expect(b.height, lessThan(240));
  });
}

ui.Rect _rect(Map r) =>
    ui.Rect.fromLTWH(r['x'] * 1.0, r['y'] * 1.0, r['width'] * 1.0, r['height'] * 1.0);

Future<Uint8List> pixels(ui.Image i) async => (await i.toByteData())!.buffer.asUint8List();
