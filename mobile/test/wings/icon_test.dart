// Draws the app icon: one open butterfly on the app's green ground.
// Run on purpose: ICON=1 flutter test test/wings/icon_test.dart
// Writes assets/icon/icon.png (1024, no transparency).
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:papilio/wings/wing.dart';

void main() {
  testWidgets('app icon', (tester) async {
    // not a piece: a paper-shaped wing (Papilio is the swallowtail) in a warm ink
    const wing = Wing(u: [0.13, 0.40, 0.75, 0.50, 0.50, 0.50, 0.30, 0.20, 0.30, 0.20], kind: 'arxiv');
    const side = 1024.0, w = 850.0, ground = Color(0xFFDFE4D8);
    await tester.runAsync(() async {
      final img = await paintWing(wing, width: w, ground: ground);
      final rec = ui.PictureRecorder();
      final canvas = Canvas(rec)..drawRect(const Rect.fromLTWH(0, 0, side, side), Paint()..color = ground);
      // the drawing's own centre sits a little above the middle of its box (antennae on top)
      canvas.drawImage(img, Offset((side - w) / 2, (side - w * 144 / 168) / 2 + 20), Paint());
      final out = await (await rec.endRecording().toImage(1024, 1024)).toByteData(format: ui.ImageByteFormat.png);
      File('assets/icon/icon.png').writeAsBytesSync(out!.buffer.asUint8List());
    });
  }, skip: Platform.environment['ICON'] != '1');
}
