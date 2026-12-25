import 'dart:convert';

import 'package:blob_editor/blob_editor.dart';
import 'package:blob_editor/src/media.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';

/// 48 × 32 pixels, red on the left and blue on the right, marked "turn 90° clockwise to show".
const _rotatedJpeg =
    '/9j/4AAQSkZJRgABAQAAAQABAAD/4QAiRXhpZgAATU0AKgAAAAgAAQESAAMAAAABAAYAAAAAAAD/2wBDAAMCAgMC'
    'AgMDAwMEAwMEBQgFBQQEBQoHBwYIDAoMDAsKCwsNDhIQDQ4RDgsLEBYQERMUFRUVDA8XGBYUGBIUFRT/2wBDAQME'
    'BAUEBQkFBQkUDQsNFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBT/wAAR'
    'CAAgADADASIAAhEBAxEB/8QAHwAAAQUBAQEBAQEAAAAAAAAAAAECAwQFBgcICQoL/8QAtRAAAgEDAwIEAwUFBAQA'
    'AAF9AQIDAAQRBRIhMUEGE1FhByJxFDKBkaEII0KxwRVS0fAkM2JyggkKFhcYGRolJicoKSo0NTY3ODk6Q0RFRkdI'
    'SUpTVFVWV1hZWmNkZWZnaGlqc3R1dnd4eXqDhIWGh4iJipKTlJWWl5iZmqKjpKWmp6ipqrKztLW2t7i5usLDxMXG'
    'x8jJytLT1NXW19jZ2uHi4+Tl5ufo6erx8vP09fb3+Pn6/8QAHwEAAwEBAQEBAQEBAQAAAAAAAAECAwQFBgcICQoL'
    '/8QAtREAAgECBAQDBAcFBAQAAQJ3AAECAxEEBSExBhJBUQdhcRMiMoEIFEKRobHBCSMzUvAVYnLRChYkNOEl8RcY'
    'GRomJygpKjU2Nzg5OkNERUZHSElKU1RVVldYWVpjZGVmZ2hpanN0dXZ3eHl6goOEhYaHiImKkpOUlZaXmJmaoqOk'
    'paanqKmqsrO0tba3uLm6wsPExcbHyMnK0tPU1dbX2Nna4uPk5ebn6Onq8vP09fb3+Pn6/9oADAMBAAIRAxEAPwD5'
    '0ooor8MP9UwrwKvfa8Cr+4/oy/8AM4/7gf8AuY/jn6Q3/Mq/7jf+4gooor+4z+Oj32iiiv8ADk/2LCvAq99rwKv7'
    'j+jL/wAzj/uB/wC5j+OfpDf8yr/uN/7iCiiiv7jP46P/2Q==';

void main() {
  testWidgets('a photo taken in portrait opens upright', (tester) async {
    await tester.runAsync(() async {
      final asset = await loadAsset(XFile.fromData(base64Decode(_rotatedJpeg)), 10000);
      expect(asset.natural, const Size(32, 48));
      final px = (await asset.image.toByteData())!;
      Color at(int x, int y) => Color(0xFF000000 | px.getUint32((y * 32 + x) * 4) >> 8);
      expect(at(16, 4).r, greaterThan(0.8));
      expect(at(16, 44).b, greaterThan(0.8));
      asset.dispose();
    });
  });
}
