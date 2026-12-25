import 'dart:ui' as ui;

import 'package:blob_editor/blob_editor.dart';
import 'package:blob_editor/src/mask.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers.dart';

const _size = ui.Size(64, 32);

Future<List<int>> _at(ui.Image i, int x, int y) async =>
    pixelAt((await i.toByteData())!.buffer.asUint8List(), x, y, width: i.width);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('no mask file without a cutout, even with a border', () async {
    var doc = createFromSource('a', 64, 32);
    doc = setOutline(doc, doc.objects.first.id, const OutlineStyle(color: '#ffffff', width: 4));
    expect(await renderMaskPng(doc, (_) => solid(_size, 0xFFFF0000)), isNull);
  });

  test('exported mask is source-sized and keeps its transparency when cropped', () async {
    var doc = createFromSource('a', 64, 32);
    final id = doc.objects.first.id;
    doc = applyMask(doc, id, 'm');
    doc = updateCrop(doc, id, const CropRect(x: 0, y: 0, width: 20, height: 20));
    final images = {
      'a': solid(_size, 0xFFFF0000),
      'm': keepMask(_size, const ui.Rect.fromLTWH(0, 0, 32, 32)),
    };
    final out = await renderExports(doc, (id) => images[id]);
    final codec = await ui.instantiateImageCodec(out.mask!);
    final png = (await codec.getNextFrame()).image;
    expect((png.width, png.height), (64, 32));
    expect((await _at(png, 5, 5))[3], 255);
    expect((await _at(png, 50, 5))[3], 0);
  });

  test('strokes erase and restore on new bitmaps', () async {
    final cut = drawMaskStroke(null, _size, const [ui.Offset(10, 16), ui.Offset(50, 16)], 4, MaskBrush.remove);
    expect((await _at(cut, 30, 16))[3], 0);
    expect((await _at(cut, 30, 4))[3], 255);
    final back = drawMaskStroke(cut, _size, const [ui.Offset(30, 16)], 6, MaskBrush.add);
    expect((await _at(back, 30, 16))[3], 255);
    expect((await _at(back, 12, 16))[3], 0);
    expect((await _at(cut, 30, 16))[3], 0, reason: 'the older mask is untouched');
  });

  test('a shape keeps only its inside, and only what was already kept', () async {
    final cut = drawMaskStroke(null, _size, const [ui.Offset(20, 16)], 5, MaskBrush.remove);
    final shape = drawMaskPolygon(cut, _size,
        const [ui.Offset(0, 0), ui.Offset(32, 0), ui.Offset(32, 32), ui.Offset(0, 32)]);
    expect((await _at(shape, 4, 4))[3], 255);
    expect((await _at(shape, 20, 16))[3], 0);
    expect((await _at(shape, 50, 16))[3], 0);
  });

  test('old crop-sized masks expand into source space', () async {
    const crop = CropRect(x: 32, y: 0, width: 32, height: 32);
    final old = keepMask(const ui.Size(32, 32), const ui.Rect.fromLTWH(0, 0, 16, 32));
    expect(isLegacyMask(imageSize(old), _size, crop), isTrue);
    final wide = expandLegacyMask(old, _size, crop);
    expect((await _at(wide, 40, 10))[3], 255);
    expect((await _at(wide, 56, 10))[3], 0);
    expect((await _at(wide, 10, 10))[3], 255);
  });

  test('large photos get a mask no longer than 2048', () {
    final m = drawMaskStroke(null, const ui.Size(8000, 4000), const [ui.Offset(1, 1)], 1, MaskBrush.remove);
    expect((m.width, m.height), (2048, 1024));
  });
}
