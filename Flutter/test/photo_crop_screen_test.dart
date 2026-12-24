import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:justus/all_imports.dart';
import 'test_helpers/mock_path_provider.dart';
import 'test_helpers/test_png.dart';

/// Yields to the real event loop (image decode, rasterization, file IO), then
/// drains the fake zone.
Future<void> _yieldToRealAsync(WidgetTester tester) async {
  await tester
      .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 2)));
  await tester.pump();
}

Future<void> _pumpUntil(
  WidgetTester tester,
  bool Function() done, {
  Duration timeout = const Duration(seconds: 5),
}) async {
  final stopwatch = Stopwatch()..start();
  while (!done() && stopwatch.elapsed < timeout) {
    await _yieldToRealAsync(tester);
  }
  expect(done(), isTrue, reason: 'Condition not met within $timeout');
}

Future<File> _writePng(WidgetTester tester, Directory dir,
    Future<Uint8List> Function() create) async {
  final bytes = await tester.runAsync(create);
  final file = File('${dir.path}/source.png');
  await tester.runAsync(() => file.writeAsBytes(bytes!));
  return file;
}

/// Some hosts can keep the decoded image file locked briefly; cleanup is best
/// effort.
void _deleteTempDir(Directory dir) {
  try {
    dir.deleteSync(recursive: true);
  } catch (e) {
    if (e is! FileSystemException) rethrow;
  }
}

/// Pumps a launcher that opens the crop screen and records its result.
Future<void> _openCrop(
  WidgetTester tester,
  File source,
  void Function(String?) onResult, {
  bool avatarGuide = true,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      locale: const Locale('it'),
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () async {
                onResult(await PhotoCropScreen.show(
                  context,
                  source.path,
                  avatarGuide: avatarGuide,
                ));
              },
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  // The route transition starts on the next frame; advance past it so the crop
  // area is really painted (a zero-duration pump leaves it at opacity 0).
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 500));
  await _pumpUntil(
      tester, () => find.byType(PhotoCropScreen).evaluate().isNotEmpty);
}

bool _confirmEnabled(WidgetTester tester) =>
    tester
        .widget<FilledButton>(find.widgetWithText(FilledButton, 'Usa foto'))
        .onPressed !=
    null;

Color _pixel(ByteData rgba, int width, int x, int y) {
  final offset = (y * width + x) * 4;
  return Color.fromARGB(
    rgba.getUint8(offset + 3),
    rgba.getUint8(offset),
    rgba.getUint8(offset + 1),
    rgba.getUint8(offset + 2),
  );
}

Future<ui.Image> _decode(WidgetTester tester, String path) async {
  final decoded = await tester.runAsync(() async {
    final bytes = await File(path).readAsBytes();
    final codec = await ui.instantiateImageCodec(bytes);
    return (await codec.getNextFrame()).image;
  });
  return decoded!;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(installMockPathProvider);

  testWidgets('confirming writes the framed square as a 512px PNG',
      (tester) async {
    final dir = Directory.systemTemp.createTempSync('justus_crop');
    addTearDown(() => _deleteTempDir(dir));
    final source = await _writePng(tester, dir, createQuadrantPng);

    String? result;
    await _openCrop(tester, source, (value) => result = value);
    await _pumpUntil(tester, () => _confirmEnabled(tester));

    await tester.tap(find.widgetWithText(FilledButton, 'Usa foto'));
    await _pumpUntil(tester, () => result != null,
        timeout: const Duration(seconds: 10));

    final image = await _decode(tester, result!);
    expect(image.width, 512);
    expect(image.height, 512);

    final rgba = await tester.runAsync(() => image.toByteData());
    expect(_pixel(rgba!, 512, 128, 128), const Color(0xFFFF0000));
    expect(_pixel(rgba, 512, 384, 128), const Color(0xFF00FF00));
    expect(_pixel(rgba, 512, 128, 384), const Color(0xFF0000FF));
    expect(_pixel(rgba, 512, 384, 384), const Color(0xFFFFFF00));
    image.dispose();
  });

  testWidgets('a drive crop keeps the photo aspect ratio without the circle',
      (tester) async {
    final dir = Directory.systemTemp.createTempSync('justus_crop');
    addTearDown(() => _deleteTempDir(dir));
    final source = await _writePng(
      tester,
      dir,
      () => createTestPng(
        width: 200,
        height: 100,
        paint: (canvas) {
          canvas.drawRect(const Rect.fromLTWH(0, 0, 100, 100),
              Paint()..color = const Color(0xFFFF0000));
          canvas.drawRect(const Rect.fromLTWH(100, 0, 100, 100),
              Paint()..color = const Color(0xFF0000FF));
        },
      ),
    );

    String? result;
    await _openCrop(tester, source, (value) => result = value,
        avatarGuide: false);
    await _pumpUntil(tester, () => _confirmEnabled(tester));

    await tester.tap(find.widgetWithText(FilledButton, 'Usa foto'));
    await _pumpUntil(tester, () => result != null,
        timeout: const Duration(seconds: 10));

    final image = await _decode(tester, result!);
    expect(image.width, 512);
    expect(image.height, 256);

    final rgba = await tester.runAsync(() => image.toByteData());
    expect(_pixel(rgba!, 512, 128, 128), const Color(0xFFFF0000));
    expect(_pixel(rgba, 512, 384, 128), const Color(0xFF0000FF));
    image.dispose();
  });

  testWidgets('pinch and drag reposition the image before confirming',
      (tester) async {
    final dir = Directory.systemTemp.createTempSync('justus_crop');
    addTearDown(() => _deleteTempDir(dir));
    final source = await _writePng(tester, dir, createQuadrantPng);

    await _openCrop(tester, source, (_) {});
    final controller = tester
        .widget<InteractiveViewer>(find.byType(InteractiveViewer))
        .transformationController!;
    expect(controller.value.getMaxScaleOnAxis(), 1);

    final center = tester.getCenter(find.byType(InteractiveViewer));
    final a = await tester.startGesture(center - const Offset(30, 0));
    final b = await tester.startGesture(center + const Offset(30, 0));
    await tester.pump();
    await a.moveBy(const Offset(-40, 0));
    await b.moveBy(const Offset(40, 0));
    await tester.pump();
    await a.up();
    await b.up();
    await tester.pump();

    expect(controller.value.getMaxScaleOnAxis(), greaterThan(1),
        reason: 'pinching must zoom the crop');

    final before = controller.value.getTranslation();
    await tester.drag(find.byType(InteractiveViewer), const Offset(-30, -20));
    await tester.pump();
    expect(controller.value.getTranslation(), isNot(before),
        reason: 'dragging must reposition the crop');
  });

  testWidgets('cancelling closes the editor without producing a crop',
      (tester) async {
    final dir = Directory.systemTemp.createTempSync('justus_crop');
    addTearDown(() => _deleteTempDir(dir));
    final source = await _writePng(tester, dir, createQuadrantPng);

    String? result;
    await _openCrop(tester, source, (value) => result = value);
    await tester.tap(find.widgetWithText(OutlinedButton, 'Annulla'));
    await tester.pumpAndSettle();

    expect(result, isNull);
    expect(find.byType(PhotoCropScreen), findsNothing);
    expect(find.text('open'), findsOneWidget);
  });
}
