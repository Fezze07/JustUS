import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

/// Renders a PNG through the real rasterizer for tests that hand image files
/// to widgets. Call inside `tester.runAsync`.
Future<Uint8List> createTestPng({
  required int width,
  required int height,
  required void Function(Canvas canvas) paint,
}) async {
  final recorder = ui.PictureRecorder();
  paint(Canvas(recorder));
  final image = await recorder.endRecording().toImage(width, height);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  return data!.buffer.asUint8List();
}

/// Red top-left, green top-right, blue bottom-left, yellow bottom-right.
Future<Uint8List> createQuadrantPng({int size = 100}) {
  final half = size / 2;
  return createTestPng(
    width: size,
    height: size,
    paint: (canvas) {
      canvas.drawRect(Rect.fromLTWH(0, 0, half, half),
          Paint()..color = const Color(0xFFFF0000));
      canvas.drawRect(Rect.fromLTWH(half, 0, half, half),
          Paint()..color = const Color(0xFF00FF00));
      canvas.drawRect(Rect.fromLTWH(0, half, half, half),
          Paint()..color = const Color(0xFF0000FF));
      canvas.drawRect(Rect.fromLTWH(half, half, half, half),
          Paint()..color = const Color(0xFFFFFF00));
    },
  );
}
