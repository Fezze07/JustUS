import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:justus/all_imports.dart';
import 'test_helpers/mock_path_provider.dart';
import 'test_helpers/mock_secure_storage.dart';
import 'test_helpers/recording_realtime_sync_service.dart';
import 'test_helpers/root_background.dart';
import 'test_helpers/settle_helpers.dart';
import 'test_helpers/test_png.dart';

class _FakeDriveRepository extends DriveRepository {
  _FakeDriveRepository(this.items);

  final List<DriveItem> items;

  @override
  Future<ResultWrapper<DriveChangeProbe>> fetchChangeProbe() async {
    return Success(DriveChangeProbe(
      maxUpdatedAt: '2026-01-31T00:00:00.000Z',
      itemCount: items.length,
    ));
  }

  @override
  Future<ResultWrapper<List<DriveItem>>> fetchDriveItems({
    int limit = DriveRepository.drivePageSize,
    int offset = 0,
  }) async {
    return Success(items.skip(offset).take(limit).toList());
  }

  @override
  Future<ResultWrapper<List<DriveItem>>> fetchDriveItemsIncremental({
    int limit = DriveRepository.drivePageSize,
    int offset = 0,
  }) async {
    return const Success([]);
  }
}

DriveItem _item(int id, String type, {int isFavorite = 0}) {
  return DriveItem(
    id: id,
    type: type,
    content: 'uploads/$id/original.bin',
    createdAt: '2026-01-01T00:00:00.000Z',
    updatedAt: '2026-01-01T00:00:00.000Z',
    isFavorite: isFavorite,
  );
}

Future<void> _pumpDrive(WidgetTester tester, List<DriveItem> items,
    {DriveState? state,
    ThemeData? theme,
    RealtimeSyncService? realtime}) async {
  final driveState =
      state ?? DriveState(repository: _FakeDriveRepository(items));

  await tester.runAsync(() async {
    await StorageService.saveDriveItems(items);
    await CacheService.saveCheckpoint(
        CacheService.kDriveItems, '2026-01-31T00:00:00.000Z');
    await CacheService.saveCheckpoint(
      CacheService.kDriveLastSuccessfulSync,
      DateTime.now().toUtc().toIso8601String(),
    );
    await driveState.initialLoad();
    await settleMicrotasks();
  });

  await tester.pumpWidget(
    Provider<RealtimeSyncService>.value(
      value: realtime ?? RecordingRealtimeSyncService(),
      child: ChangeNotifierProvider<DriveState>.value(
        value: driveState,
        child: MaterialApp(
          theme: theme ?? AppTheme.dark,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('it'),
          home: DriveScreen(tabIndex: 4, tabNotifier: TabIndexNotifier()),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

/// Records uploads without touching the network.
class _RecordingDriveState extends DriveState {
  _RecordingDriveState({required super.repository});

  final List<String> uploads = [];

  @override
  Future<void> addFileItemR2({
    required String filePath,
    required String? mimeType,
  }) async {
    uploads.add(filePath);
  }
}

/// Returns a real PNG path without touching a platform picker.
class _FakeImagePickerPlatform extends ImagePickerPlatform {
  _FakeImagePickerPlatform(this.imagePath);

  final String imagePath;

  @override
  Future<XFile?> getImageFromSource({
    required ImageSource source,
    ImagePickerOptions options = const ImagePickerOptions(),
  }) async {
    return XFile(imagePath);
  }
}

/// Yields to the real event loop (image decode, rasterization, file IO).
Future<void> _pumpUntil(WidgetTester tester, bool Function() done) async {
  final stopwatch = Stopwatch()..start();
  while (!done() && stopwatch.elapsed < const Duration(seconds: 10)) {
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 2)));
    await tester.pump();
  }
  expect(done(), isTrue, reason: 'Condition not met');
}

int _gridCount(WidgetTester tester) {
  final grid = tester.widget<SliverGrid>(find.byType(SliverGrid));
  return (grid.delegate as SliverChildBuilderDelegate).estimatedChildCount!;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    installMockSecureStorage();
    installMockPathProvider();
    SharedPreferences.setMockInitialValues({});
    StorageService.resetForTest();
  });

  testWidgets('filter chips narrow the grid and the dead SELECT is gone',
      (tester) async {
    await _pumpDrive(tester, [
      _item(1, 'image'),
      _item(2, 'video'),
      _item(3, 'image', isFavorite: 1),
    ]);

    expect(find.text('SELEZIONA'), findsNothing);
    expect(_gridCount(tester), 3);

    await tester.tap(find.text('FOTO'));
    await tester.pumpAndSettle();
    expect(_gridCount(tester), 2);
    expect(find.byIcon(Icons.play_circle_outline), findsNothing);

    await tester.tap(find.text('VIDEO'));
    await tester.pumpAndSettle();
    expect(_gridCount(tester), 1);
    expect(find.byIcon(Icons.play_circle_outline), findsOneWidget);

    await tester.tap(find.text('LIKE'));
    await tester.pumpAndSettle();
    expect(_gridCount(tester), 1);
    expect(find.byIcon(Icons.image_not_supported), findsOneWidget);

    await tester.tap(find.text('TUTTI'));
    await tester.pumpAndSettle();
    expect(_gridCount(tester), 3);
  });

  testWidgets('audio and PDF filters show only their media types',
      (tester) async {
    await _pumpDrive(tester, [
      _item(1, 'image'),
      _item(2, 'audio'),
      _item(3, 'file'),
    ]);

    expect(_gridCount(tester), 3);

    await tester.tap(find.text('AUDIO'));
    await tester.pumpAndSettle();
    expect(_gridCount(tester), 1);
    expect(find.byIcon(Icons.audiotrack), findsOneWidget);

    await tester.tap(find.text('PDF'));
    await tester.pumpAndSettle();
    expect(_gridCount(tester), 1);
    expect(find.byIcon(Icons.picture_as_pdf), findsOneWidget);

    await tester.tap(find.text('FOTO'));
    await tester.pumpAndSettle();
    expect(_gridCount(tester), 1);

    await tester.tap(find.text('TUTTI'));
    await tester.pumpAndSettle();
    expect(_gridCount(tester), 3);
  });

  testWidgets('audio and PDF filters show the filtered-empty copy when empty',
      (tester) async {
    await _pumpDrive(tester, [_item(1, 'image')]);

    await tester.tap(find.text('AUDIO'));
    await tester.pumpAndSettle();
    expect(find.text('Nessun elemento corrisponde a questo filtro'),
        findsOneWidget);
    expect(find.byType(SliverGrid), findsNothing);

    await tester.tap(find.text('PDF'));
    await tester.pumpAndSettle();
    expect(find.text('Nessun elemento corrisponde a questo filtro'),
        findsOneWidget);
    expect(find.byType(SliverGrid), findsNothing);
  });

  testWidgets('a filter with no matches shows the generic filtered-empty copy',
      (tester) async {
    await _pumpDrive(tester, [_item(1, 'image')]);

    await tester.tap(find.text('VIDEO'));
    await tester.pumpAndSettle();

    expect(find.text('Nessun elemento corrisponde a questo filtro'),
        findsOneWidget);
    expect(find.byType(SliverGrid), findsNothing);
  });

  testWidgets('an empty drive shows the memories copy', (tester) async {
    await _pumpDrive(tester, const []);

    expect(find.text('Ancora nessun ricordo'), findsOneWidget);
    expect(
        find.text('Nessun elemento corrisponde a questo filtro'), findsNothing);
  });

  testWidgets('no drive tile receives a special border or glow',
      (tester) async {
    await _pumpDrive(tester, [
      _item(1, 'image'),
      _item(2, 'image'),
      _item(3, 'image'),
    ]);

    final containers = tester.widgetList<Container>(find.descendant(
      of: find.byType(SliverGrid),
      matching: find.byType(Container),
    ));
    expect(containers, isNotEmpty);
    for (final container in containers) {
      final decoration = container.decoration;
      if (decoration is BoxDecoration) {
        expect(decoration.border, isNull);
        expect(decoration.boxShadow, isNull);
      }
    }
  });

  testWidgets('the drive background is the canvas in both themes',
      (tester) async {
    for (final (theme, palette) in [
      (AppTheme.dark, AppPalette.dark),
      (AppTheme.light, AppPalette.light),
    ]) {
      await _pumpDrive(tester, [_item(1, 'image')], theme: theme);
      expect(rootScaffoldColor(tester), palette.canvas);
    }
  });

  testWidgets('a picked drive photo is cropped before it is uploaded',
      (tester) async {
    final dir = Directory.systemTemp.createTempSync('justus_drive_crop');
    addTearDown(() {
      try {
        dir.deleteSync(recursive: true);
      } catch (e) {
        if (e is! FileSystemException) rethrow;
      }
    });
    final bytes = await tester.runAsync(createQuadrantPng);
    final source = File('${dir.path}/photo.png');
    await tester.runAsync(() => source.writeAsBytes(bytes!));

    final original = ImagePickerPlatform.instance;
    ImagePickerPlatform.instance = _FakeImagePickerPlatform(source.path);
    addTearDown(() => ImagePickerPlatform.instance = original);

    final state =
        _RecordingDriveState(repository: _FakeDriveRepository(const []));
    final realtime = RecordingRealtimeSyncService();
    await _pumpDrive(tester, const [], state: state, realtime: realtime);

    await tester.tap(find.byIcon(Icons.add_photo_alternate));
    await tester.pumpAndSettle();
    expect(realtime.scopeEvents, ['begin']);
    await tester.tap(find.text('Dalla galleria'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.byType(PhotoCropScreen), findsOneWidget);
    expect(realtime.scopeEvents, ['begin', 'end'],
        reason: 'the picker scope must close when the sheet returns');
    expect(state.uploads, isEmpty,
        reason: 'nothing is uploaded before the crop is confirmed');

    await _pumpUntil(
        tester,
        () =>
            tester
                .widget<FilledButton>(
                    find.widgetWithText(FilledButton, 'Usa foto'))
                .onPressed !=
            null);
    await tester.tap(find.widgetWithText(FilledButton, 'Usa foto'));
    await _pumpUntil(
        tester,
        () =>
            state.uploads.isNotEmpty &&
            !File(state.uploads.single).existsSync());

    expect(state.uploads.single, isNot(source.path));
    expect(state.uploads.single, endsWith('.png'));
  });

  testWidgets('a cancelled drive picker closes the external-activity scope',
      (tester) async {
    final realtime = RecordingRealtimeSyncService();
    await _pumpDrive(tester, const [], realtime: realtime);

    await tester.tap(find.byIcon(Icons.add_photo_alternate));
    await tester.pumpAndSettle();
    expect(realtime.scopeEvents, ['begin']);

    await tester.tapAt(const Offset(4, 4));
    await tester.pumpAndSettle();

    expect(realtime.scopeEvents, ['begin', 'end']);
  });
}
