import 'package:blob_editor/src/editor_controller.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';

import 'helpers.dart';

const channel = MethodChannel('blob_editor/video_poster');

/// Played frames are 4 wide, single frames 8, so a test can tell which one is on the stage.
Uint8List pixels(int red) => Uint8List.fromList([
      for (var i = 0; i < 4 * 2; i++) ...[red, 0, 0, 255],
    ]);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late List<MethodCall> calls;
  late Uint8List still;
  late Future<Object?> Function(MethodCall call) playback;

  Iterable<MethodCall> named(String method) => calls.where((c) => c.method == method);

  /// Real time passes in here: the player runs on a clock.
  Future<void> withVideo(
    WidgetTester tester,
    Future<void> Function(EditorController ed) body,
  ) async {
    calls = [];
    await tester.runAsync(() async {
      still = await (await pngFile(solid(const Size(8, 4), 0xFF00FF00))).readAsBytes();
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return switch (call.method) {
          'durationMs' => {'durationMs': 1000, 'width': 8, 'height': 4},
          'posterPng' => still,
          'playbackFrame' => playback(call),
          _ => null,
        };
      });
      final ed = EditorController(maxMs: 10000);
      await ed.openMedia(XFile('/v/clip.mp4', mimeType: 'video/mp4'), picked: false);
      await wait(50);
      calls.clear();
      await body(ed);
    });
  }

  Future<Object?> shade(MethodCall call) async => {
        'width': 4,
        'height': 2,
        'pixels': pixels((call.arguments['timeMs'] as double) ~/ 4),
      };

  Future<int> red(EditorController ed) async =>
      (await ed.resolve(ed.primary!.assetId)!.toByteData())!.getUint8(0);

  testWidgets('playing shows decoded frames, in order, and never key frames', (tester) async {
    playback = shade;
    await withVideo(tester, (ed) async {
      ed.togglePlay();
      await wait(300);
      final early = await red(ed);
      await wait(300);
      expect(await red(ed), greaterThan(early));
      ed.pause();
      final asked = [for (final c in named('playbackFrame')) c.arguments['timeMs'] as double];
      expect(asked.length, greaterThan(5));
      expect(asked, [...asked]..sort());
      expect(named('posterPng'), isEmpty);
      final starts = [for (final c in named('playbackFrame')) c.arguments['start']];
      expect(starts.first, isTrue);
      expect(starts.skip(1), everyElement(isFalse));
      ed.dispose();
    });
  });

  testWidgets('pausing and scrubbing ask for exact frames', (tester) async {
    playback = shade;
    await withVideo(tester, (ed) async {
      ed.togglePlay();
      await wait(200);
      ed.togglePlay();
      await wait(50);
      expect(named('posterPng').last.arguments['accurate'], isTrue);
      expect(ed.resolve(ed.primary!.assetId)!.width, 8);
      ed.seek(700);
      await wait(50);
      expect(named('posterPng').last.arguments, containsPair('timeMs', 700.0));
      expect(named('posterPng').last.arguments, containsPair('accurate', true));
      ed.dispose();
    });
  });

  testWidgets('the clock waits for a slow first frame', (tester) async {
    playback = (call) async {
      if (call.arguments['start'] == true) await wait(300);
      return shade(call);
    };
    await withVideo(tester, (ed) async {
      ed.togglePlay();
      await wait(250);
      expect(ed.playheadMs, 0);
      await wait(300);
      expect(ed.playheadMs, inInclusiveRange(1, 400));
      ed.dispose();
    });
  });

  testWidgets('an unchanged frame keeps the picture', (tester) async {
    playback = (call) => call.arguments['start'] == true ? shade(call) : Future.value();
    await withVideo(tester, (ed) async {
      ed.togglePlay();
      await wait(100);
      final shown = ed.resolve(ed.primary!.assetId);
      await wait(200);
      expect(ed.resolve(ed.primary!.assetId), same(shown));
      expect(named('posterPng'), isEmpty);
      ed.dispose();
    });
  });

  for (final (name, error) in [
    ('without in-order decoding (iOS)', MissingPluginException()),
    ('when the decoder fails', PlatformException(code: 'video_failed')),
  ]) {
    testWidgets('$name, playback falls back to nearby frames', (tester) async {
      playback = (_) => throw error;
      await withVideo(tester, (ed) async {
        ed.togglePlay();
        await wait(300);
        expect(ed.playing, isTrue);
        expect(ed.playheadMs, greaterThan(0));
        ed.pause();
        expect(named('playbackFrame'), hasLength(1));
        expect(named('posterPng').length, greaterThan(3));
        expect(named('posterPng').first.arguments['accurate'], isFalse);
        ed.dispose();
      });
    });
  }

  testWidgets('closing while playing frees the decoder and asks for nothing more', (tester) async {
    playback = shade;
    await withVideo(tester, (ed) async {
      ed.togglePlay();
      await wait(100);
      ed.dispose();
      await wait(200);
      expect(calls.last.method, 'release');
    });
  });
}

Future<void> wait(int ms) => Future<void>.delayed(Duration(milliseconds: ms));
