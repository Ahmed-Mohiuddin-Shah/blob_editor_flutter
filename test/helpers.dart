import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:blob_editor/src/render.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';

/// Tests run with a placeholder font unless the real ones are loaded.
Future<void> loadPackageFonts() async {
  TestWidgetsFlutterBinding.ensureInitialized();
  Future<void> load(String family, Future<ByteData> data) =>
      (FontLoader(family)..addFont(data)).load();
  ByteData file(String path) => ByteData.sublistView(File(path).readAsBytesSync());

  await load(
    'packages/blob_editor/Anton',
    Future.value(file('assets/fonts/Anton-Regular.ttf')),
  );
  final material =
      '${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/material_fonts';
  for (final weight in ['Regular', 'Medium', 'Bold']) {
    await load('Roboto', Future.value(file('$material/Roboto-$weight.ttf')));
  }
  for (final f in jsonDecode(await rootBundle.loadString('FontManifest.json')) as List) {
    if (!(f['family'] as String).contains('Lucide300')) continue;
    await load(f['family'], rootBundle.load(f['fonts'][0]['asset']));
  }
}

/// Shows [child] on a screen of [size]. Decoding needs real time, so use [settle] afterwards.
Future<void> show(
  WidgetTester tester,
  Widget child, {
  Size size = const Size(390, 844),
}) async {
  tester.view
    ..physicalSize = size
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(debugShowCheckedModeBanner: false, home: Scaffold(body: child)),
  );
}

/// Lets image decoding finish, then draws the result.
Future<void> settle(WidgetTester tester, [int rounds = 6]) async {
  for (var i = 0; i < rounds; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await tester.pump();
  }
}

Future<XFile> pngFile(ui.Image image) async =>
    XFile.fromData(await imageToPng(image), mimeType: 'image/png');

Future<XFile> gifFile() async => XFile.fromData(base64Decode(twoFrameGif));

/// 2x2, red for 500 ms, then blue for 500 ms.
const twoFrameGif =
    'R0lGODlhAgACAIEAAP8AAAAAAAAAAAAAACH/C05FVFNDQVBFMi4wAwEAAAAh+QQAMgAAACwAAAAAAgACAAAIBgABCAQQEAAh+QQBMgABACwAAAAAAgACAIEAAP8AAAAAAAAAAAAIBgABCAQQEAA7';

ui.Image draw(ui.Size size, void Function(ui.Canvas c) paint) {
  final r = ui.PictureRecorder();
  paint(ui.Canvas(r));
  return r.endRecording().toImageSync(size.width.round(), size.height.round());
}

ui.Paint fill(int argb) => ui.Paint()..color = ui.Color(argb);

/// Red, green / blue, yellow.
ui.Image quadrants(ui.Size s) => draw(s, (c) {
      final w = s.width / 2, h = s.height / 2;
      c.drawRect(ui.Rect.fromLTWH(0, 0, w, h), fill(0xFFFF0000));
      c.drawRect(ui.Rect.fromLTWH(w, 0, w, h), fill(0xFF00FF00));
      c.drawRect(ui.Rect.fromLTWH(0, h, w, h), fill(0xFF0000FF));
      c.drawRect(ui.Rect.fromLTWH(w, h, w, h), fill(0xFFFFFF00));
    });

ui.Image solid(ui.Size s, int argb) => draw(s, (c) => c.drawRect(ui.Offset.zero & s, fill(argb)));

ui.Image keepMask(ui.Size s, ui.Rect keep) => draw(s, (c) => c.drawRect(keep, fill(0xFFFFFFFF)));

List<int> pixelAt(Uint8List px, int x, int y, {int width = 1024}) =>
    px.sublist((y * width + x) * 4, (y * width + x) * 4 + 4);

/// First and last inked pixel on each axis.
ui.Rect inkBounds(Uint8List px, {int above = 40}) {
  var l = 1024.0, t = 1024.0, r = 0.0, b = 0.0;
  for (var i = 3; i < px.length; i += 4) {
    if (px[i] <= above) continue;
    final x = (i ~/ 4) % 1024.0, y = (i ~/ 4) ~/ 1024 * 1.0;
    if (x < l) l = x;
    if (x > r) r = x;
    if (y < t) t = y;
    if (y > b) b = y;
  }
  return ui.Rect.fromLTRB(l, t, r, b);
}
