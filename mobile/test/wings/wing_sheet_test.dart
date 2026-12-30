// Draws the 24 pieces of the design sheet with the
// Dart port, open, folded and as flowers, into one picture to compare by eye:
// mobile/test/wings/sheet.png. The genomes are the prototype's own numbers.
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:papilio/wings/wing.dart';

void main() {
  test('oklch matches the CSS colours of the prototype', () {
    expect(wingBlack.toARGB32() & 0xFFFFFF, 0x161B20 & 0xFFFFFF, skip: 'value read from the browser below');
    final c = oklch(0.22, 0.015, 250);
    expect((c.r * 255).round(), inInclusiveRange(18, 26));
    expect((c.b * 255).round(), inInclusiveRange(26, 36));
  });

  testWidgets('sheet of 24', (tester) async {
    final list = (jsonDecode(File('test/wings/genomes.json').readAsStringSync()) as List).cast<Map<String, dynamic>>();
    final wings = [for (final e in list) Wing.fromJson(e['wing'] as Map<String, dynamic>)];
    expect(wings.length, 24);
    const cell = 150.0, cols = 8;
    final rec = ui.PictureRecorder();
    final size = Size(cols * cell, 3 * cell + 2 * 90 + 20);
    final canvas = Canvas(rec)..drawRect(Offset.zero & size, Paint()..color = const Color(0xFFDFE4D8));
    await tester.runAsync(() async {
      for (var i = 0; i < wings.length; i++) {
        final w = 128 * wings[i].size;
        final img = await paintWing(wings[i], width: w * 2);
        final at = Offset((i % cols) * cell + (cell - w) / 2, (i ~/ cols) * cell + (cell - w * 144 / 168) / 2);
        canvas.drawImageRect(img, Offset.zero & Size(img.width.toDouble(), img.height.toDouble()), at & Size(w, w * 144 / 168), Paint()..filterQuality = FilterQuality.medium);
      }
      for (var i = 0; i < 16; i++) {
        final closed = await paintWing(wings[i], width: 160, open: false);
        canvas.drawImageRect(closed, Offset.zero & Size(closed.width.toDouble(), closed.height.toDouble()), Offset(i * 75.0 + 10, 3 * cell + 10) & const Size(56, 48), Paint()..filterQuality = FilterQuality.medium);
        final fl = await paintWing(wings[i], width: 120, flower: true);
        canvas.drawImageRect(fl, Offset.zero & const Size(120, 120), Offset(i * 75.0 + 14, 3 * cell + 100) & const Size(44, 44), Paint()..filterQuality = FilterQuality.medium);
      }
      final picture = await rec.endRecording().toImage(size.width.round(), size.height.round());
      final bytes = await picture.toByteData(format: ui.ImageByteFormat.png);
      File('test/wings/sheet.png').writeAsBytesSync(bytes!.buffer.asUint8List());
    });
  });
}
