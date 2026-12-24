import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:audioplayers_platform_interface/audioplayers_platform_interface.dart';
import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdfx/pdfx.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player/video_player.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

import 'package:justus/all_imports.dart';
import 'test_helpers/fake_file_picker.dart';
import 'test_helpers/mock_path_provider.dart';
import 'test_helpers/mock_secure_storage.dart';
import 'test_helpers/settle_helpers.dart';

void _noopAudioListen(Object? arguments, MockStreamHandlerEventSink events) {}

/// Resets the audioplayers global platform for each test: the package caches
/// the first `init()` future, which can stay pending when a player is created
/// inside a FakeAsync test, hanging later `setSource*` calls.
class _FakeGlobalAudioPlatform implements GlobalAudioplayersPlatformInterface {
  @override
  Future<void> init() async {}

  @override
  Future<void> setGlobalAudioContext(AudioContext ctx) async {}

  @override
  Future<void> emitGlobalLog(String message) async {}

  @override
  Future<void> emitGlobalError(String code, String message) async {}

  @override
  Stream<GlobalAudioEvent> getGlobalEventStream() => const Stream.empty();
}

/// Audio platform calls recorded so tests can assert which source is played.
final List<MethodCall> _audioCalls = [];

/// `DriveItemScreen` eagerly constructs an `AudioPlayer`, which opens the
/// audioplayers platform channels even for non-audio items.
void _mockAudioChannels() {
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  messenger.setMockMethodCallHandler(
      const MethodChannel('xyz.luan/audioplayers.global'), (_) async => null);
  messenger.setMockMethodCallHandler(
      const MethodChannel('xyz.luan/audioplayers'), (call) async {
    _audioCalls.add(call);
    if (call.method == 'create') {
      final playerId = (call.arguments as Map)['playerId'] as String;
      messenger.setMockStreamHandler(
        EventChannel('xyz.luan/audioplayers/events/$playerId'),
        const MockStreamHandler.inline(onListen: _noopAudioListen),
      );
    }
    return null;
  });
  messenger.setMockStreamHandler(
    const EventChannel('xyz.luan/audioplayers.global/events'),
    const MockStreamHandler.inline(onListen: _noopAudioListen),
  );
}

/// 1x1 PNG returned by the mocked pdfx render call.
final Uint8List _pdfPagePng = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==');

final List<MethodCall> _pdfCalls = [];

/// Fake pdfx native renderer: records calls, optionally holds the document
/// open until [openGate] completes, and optionally fails to open.
void _mockPdfChannel({Completer<void>? openGate, bool failOpen = false}) {
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(
    const MethodChannel('io.scer.pdf_renderer'),
    (call) async {
      _pdfCalls.add(call);
      switch (call.method) {
        case 'open.document.file':
          if (openGate != null) await openGate.future;
          if (failOpen) {
            throw PlatformException(code: 'corrupt', message: 'invalid pdf');
          }
          return {'id': 'doc-${call.arguments}', 'pagesCount': 3};
        case 'open.page':
          return {
            'id': 'page-${call.arguments['page']}',
            'width': 720.0,
            'height': 1280.0,
          };
        case 'render':
          return {
            'width': call.arguments['width'],
            'height': call.arguments['height'],
            'data': _pdfPagePng,
          };
        default:
          return null;
      }
    },
  );
}

/// Yields to the real async event loop, then drains the fake zone.
Future<void> _yieldToRealAsync(WidgetTester tester) async {
  await tester
      .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 2)));
  await tester.pump();
}

Future<void> _pumpUntil(
  WidgetTester tester,
  bool Function() done, {
  Duration timeout = const Duration(seconds: 5),
  String? reason,
}) async {
  final stopwatch = Stopwatch()..start();
  while (!done() && stopwatch.elapsed < timeout) {
    await _yieldToRealAsync(tester);
  }
  expect(done(), isTrue, reason: reason ?? 'Condition not met within $timeout');
}

class _FakeDriveRepository extends DriveRepository {
  _FakeDriveRepository(this.items);

  List<DriveItem> items;
  final List<String> reactionCalls = [];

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
  Future<ResultWrapper<void>> deleteDriveItem(int id) async {
    items = items.where((item) => item.id != id).toList();
    return const Success<void>(null);
  }

  @override
  Future<ResultWrapper<void>> addReaction(int itemId, String emoji) async {
    reactionCalls.add(emoji);
    return const Success<void>(null);
  }
}

/// Minimal video platform: records the data source and reports the player as
/// initialized so `VideoPlayerController.file` completes in tests.
class _FakeVideoPlayerPlatform extends VideoPlayerPlatform {
  final List<DataSource> sources = [];
  int _nextId = 0;

  @override
  Future<void> init() async {}

  @override
  Future<int?> createWithOptions(VideoCreationOptions options) async {
    sources.add(options.dataSource);
    return _nextId++;
  }

  @override
  Stream<VideoEvent> videoEventsFor(int playerId) {
    return Stream<VideoEvent>.value(VideoEvent(
      eventType: VideoEventType.initialized,
      duration: const Duration(seconds: 1),
      size: const Size(320, 240),
    ));
  }

  @override
  Future<void> dispose(int playerId) async {}

  @override
  Future<void> setLooping(int playerId, bool looping) async {}

  @override
  Future<void> setVolume(int playerId, double volume) async {}

  @override
  Future<void> play(int playerId) async {}

  @override
  Future<void> pause(int playerId) async {}

  @override
  Future<void> seekTo(int playerId, Duration position) async {}

  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) async {}

  @override
  Widget buildViewWithOptions(VideoViewOptions options) =>
      const SizedBox.shrink();
}

DriveItem _fileItem(
  int id,
  String filename, {
  List<String> reactions = const [],
}) {
  return DriveItem(
    id: id,
    type: 'file',
    content: 'uploads/$id/$filename',
    metadata: {'filename': filename},
    createdAt: '2026-01-01T00:00:00.000Z',
    updatedAt: '2026-01-01T00:00:00.000Z',
    isFavorite: 0,
    reactions: reactions,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    installMockSecureStorage();
    installMockPathProvider();
    SharedPreferences.setMockInitialValues({});
    StorageService.resetForTest();
    await CacheService.saveCheckpoint(
      CacheService.kDriveLastSuccessfulSync,
      DateTime.now().toUtc().toIso8601String(),
    );
    ApiService.readAccessTokenForTest = () => null;
    _audioCalls.clear();
    _pdfCalls.clear();
    GlobalAudioplayersPlatformInterface.instance = _FakeGlobalAudioPlatform();
    _mockAudioChannels();
    _mockPdfChannel();
  });

  tearDown(() {
    ApiService.readAccessTokenForTest = null;
  });

  testWidgets('deleting the open item shows the deleted state, not a spinner',
      (tester) async {
    final item = _fileItem(1, 'notes.pdf');
    final state = DriveState(repository: _FakeDriveRepository([item]));

    await tester.runAsync(() async {
      await MediaCacheService()
          .manager
          .putFile(item.content, Uint8List.fromList([1, 2, 3]));
      await StorageService.saveDriveItems([item]);
      await CacheService.saveCheckpoint(
          CacheService.kDriveItems, '2026-01-31T00:00:00.000Z');
      await state.initialLoad();
      await settleMicrotasks();
    });
    state.loadSingleItem(1);

    await tester.pumpWidget(
      ChangeNotifierProvider<DriveState>.value(
        value: state,
        child: const MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: Locale('it'),
          home: DriveItemScreen(itemId: 1),
        ),
      ),
    );
    await _pumpUntil(tester, () => find.byType(PdfView).evaluate().isNotEmpty);

    expect(find.byType(PdfView), findsOneWidget);

    expect(await tester.runAsync(() => state.deleteItem(1)), isTrue);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 5));

    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.text(LanguageHelper.appLoc.drive_deleted), findsOneWidget);
  });

  testWidgets('reaction chips clear the bottom system inset', (tester) async {
    const bottomInset = 48.0;
    const screenHeight = 800.0;
    tester.view.physicalSize = const Size(360, screenHeight);
    tester.view.devicePixelRatio = 1;
    tester.view.padding = const FakeViewPadding(bottom: bottomInset);
    addTearDown(tester.view.reset);

    final item = _fileItem(1, 'notes.pdf', reactions: const ['❤️', '🔥']);
    final state = DriveState(repository: _FakeDriveRepository([item]));
    await tester.runAsync(() async {
      await MediaCacheService()
          .manager
          .putFile(item.content, Uint8List.fromList([1, 2, 3]));
      await StorageService.saveDriveItems([item]);
      await CacheService.saveCheckpoint(
          CacheService.kDriveItems, '2026-01-31T00:00:00.000Z');
      await state.initialLoad();
      await settleMicrotasks();
    });
    state.loadSingleItem(1);

    await tester.pumpWidget(
      ChangeNotifierProvider<DriveState>.value(
        value: state,
        child: const MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: Locale('it'),
          home: DriveItemScreen(itemId: 1),
        ),
      ),
    );
    await _pumpUntil(tester, () => find.byType(PdfView).evaluate().isNotEmpty);

    expect(find.byType(Chip), findsNWidgets(2));
    final chipBottom = tester.getBottomLeft(find.byType(Chip).last).dy;
    expect(chipBottom, lessThanOrEqualTo(screenHeight - bottomInset),
        reason: 'reaction chips must stay above the system navigation bar');
  });

  testWidgets('the reaction action uses the shared picker and saves the pick',
      (tester) async {
    final item = _fileItem(1, 'notes.pdf');
    final repo = _FakeDriveRepository([item]);
    final state = DriveState(repository: repo);

    await tester.runAsync(() async {
      await MediaCacheService()
          .manager
          .putFile(item.content, Uint8List.fromList([1, 2, 3]));
      await StorageService.saveDriveItems([item]);
      await CacheService.saveCheckpoint(
          CacheService.kDriveItems, '2026-01-31T00:00:00.000Z');
      await state.initialLoad();
      await settleMicrotasks();
    });
    state.loadSingleItem(1);

    await tester.pumpWidget(
      ChangeNotifierProvider<DriveState>.value(
        value: state,
        child: const MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: Locale('it'),
          home: DriveItemScreen(itemId: 1),
        ),
      ),
    );
    await _pumpUntil(tester, () => find.byType(PdfView).evaluate().isNotEmpty);

    await tester.tap(find.byIcon(Icons.add_reaction_outlined));
    await tester.pumpAndSettle();

    expect(find.byType(EmojiPickerSheet), findsOneWidget);

    await tester.tap(find.text('🔥').first);
    await tester.pumpAndSettle();

    expect(repo.reactionCalls, ['🔥']);
    expect(state.singleItem?.reactions, contains('🔥'));
  });

  testWidgets('a video plays from the cached local file, not the network',
      (tester) async {
    final originalPlatform = VideoPlayerPlatform.instance;
    final platform = _FakeVideoPlayerPlatform();
    VideoPlayerPlatform.instance = platform;
    addTearDown(() => VideoPlayerPlatform.instance = originalPlatform);

    final item = DriveItem(
      id: 3,
      type: 'video',
      content: 'uploads/5/clip.mp4',
      metadata: {'filename': 'clip.mp4'},
      createdAt: '2026-01-01T00:00:00.000Z',
      updatedAt: '2026-01-01T00:00:00.000Z',
      isFavorite: 0,
    );
    final state = DriveState(repository: _FakeDriveRepository([item]));

    late File cached;
    await tester.runAsync(() async {
      cached = await MediaCacheService()
          .manager
          .putFile('uploads/5/clip.mp4', Uint8List.fromList([1, 2, 3]));
      await StorageService.saveDriveItems([item]);
      await CacheService.saveCheckpoint(
          CacheService.kDriveItems, '2026-01-31T00:00:00.000Z');
      await state.initialLoad();
      await settleMicrotasks();
    });
    state.loadSingleItem(3);

    // initState reads the cached file with real file I/O, so mount inside
    // runAsync and wait for the player to be created.
    await tester.runAsync(() async {
      await tester.pumpWidget(
        ChangeNotifierProvider<DriveState>.value(
          value: state,
          child: const MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            locale: Locale('it'),
            home: DriveItemScreen(itemId: 3),
          ),
        ),
      );
      for (var i = 0; i < 100 && platform.sources.isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });
    await tester.pumpAndSettle();

    final player = tester.widget<VideoPlayer>(find.byType(VideoPlayer));
    expect(player.controller.dataSourceType, DataSourceType.file);
    expect(player.controller.dataSource,
        Uri.file(cached.absolute.path).toString());

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('an audio item plays from the cached local file, not the network',
      (tester) async {
    final item = DriveItem(
      id: 4,
      type: 'audio',
      content: 'uploads/5/song.aac',
      metadata: {'filename': 'song.aac'},
      createdAt: '2026-01-01T00:00:00.000Z',
      updatedAt: '2026-01-01T00:00:00.000Z',
      isFavorite: 0,
    );
    final state = DriveState(repository: _FakeDriveRepository([item]));

    late File cached;
    await tester.runAsync(() async {
      cached = await MediaCacheService()
          .manager
          .putFile('uploads/5/song.aac', Uint8List.fromList([1, 2, 3]));
      await StorageService.saveDriveItems([item]);
      await CacheService.saveCheckpoint(
          CacheService.kDriveItems, '2026-01-31T00:00:00.000Z');
      await state.initialLoad();
      await settleMicrotasks();
    });
    state.loadSingleItem(4);

    // initState reads the cached file with real file I/O, so mount inside
    // runAsync and wait for the player source to be set.
    await tester.runAsync(() async {
      await tester.pumpWidget(
        ChangeNotifierProvider<DriveState>.value(
          value: state,
          child: const MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            locale: Locale('it'),
            home: DriveItemScreen(itemId: 4),
          ),
        ),
      );
      for (var i = 0;
          i < 100 && !_audioCalls.any((call) => call.method == 'setSourceUrl');
          i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });
    await tester.pumpAndSettle();

    expect(find.text('song.aac'), findsOneWidget);
    expect(find.byIcon(Icons.audiotrack), findsOneWidget);
    expect(find.byIcon(Icons.picture_as_pdf), findsNothing);

    final call = _audioCalls.lastWhere((call) => call.method == 'setSourceUrl');
    final args = call.arguments as Map;
    expect(args['isLocal'], isTrue);
    expect(args['url'], cached.path);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a PDF renders cached pages and navigates between them',
      (tester) async {
    final item = _fileItem(6, 'contract.pdf');
    final state = DriveState(repository: _FakeDriveRepository([item]));

    await tester.runAsync(() async {
      await MediaCacheService()
          .manager
          .putFile(item.content, Uint8List.fromList([1, 2, 3]));
      await StorageService.saveDriveItems([item]);
      await CacheService.saveCheckpoint(
          CacheService.kDriveItems, '2026-01-31T00:00:00.000Z');
      await state.initialLoad();
      await settleMicrotasks();
    });
    state.loadSingleItem(6);

    await tester.pumpWidget(
      ChangeNotifierProvider<DriveState>.value(
        value: state,
        child: const MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: Locale('it'),
          home: DriveItemScreen(itemId: 6),
        ),
      ),
    );
    await _pumpUntil(tester, () => find.byType(PdfView).evaluate().isNotEmpty);
    await _pumpUntil(tester, () => find.byType(Image).evaluate().isNotEmpty,
        reason: 'the rendered PDF page image must be displayed');

    final cached = await tester
        .runAsync(() => MediaCacheService().getCachedFile(item.content));
    expect(cached, isNotNull);
    final openCall = _pdfCalls
        .lastWhere((call) => call.method == 'open.document.file')
        .arguments
        .toString();
    expect(openCall, contains(cached!.path),
        reason: 'the viewer must open the local cache file, not a download');

    final controller = tester.widget<PdfView>(find.byType(PdfView)).controller;
    expect(controller.pagesCount, 3);
    expect(controller.page, 1);

    await tester.drag(find.byType(PdfView), const Offset(-700, 0));
    await _pumpUntil(tester, () => controller.page == 2,
        reason: 'swiping must move to the next page');
    await tester.pump(const Duration(milliseconds: 50));
    expect(controller.page, 2);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a PDF shows loading until the document is open', (tester) async {
    final gate = Completer<void>();
    _mockPdfChannel(openGate: gate);

    final item = _fileItem(7, 'slow.pdf');
    final state = DriveState(repository: _FakeDriveRepository([item]));
    await tester.runAsync(() async {
      await MediaCacheService()
          .manager
          .putFile(item.content, Uint8List.fromList([1, 2, 3]));
      await StorageService.saveDriveItems([item]);
      await CacheService.saveCheckpoint(
          CacheService.kDriveItems, '2026-01-31T00:00:00.000Z');
      await state.initialLoad();
      await settleMicrotasks();
    });
    state.loadSingleItem(7);

    await tester.pumpWidget(
      ChangeNotifierProvider<DriveState>.value(
        value: state,
        child: const MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: Locale('it'),
          home: DriveItemScreen(itemId: 7),
        ),
      ),
    );
    await _pumpUntil(tester,
        () => _pdfCalls.any((call) => call.method == 'open.document.file'));
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.byType(PdfView), findsNothing);

    gate.complete();
    await _pumpUntil(tester, () => find.byType(PdfView).evaluate().isNotEmpty);
    final controller = tester.widget<PdfView>(find.byType(PdfView)).controller;
    await _pumpUntil(tester, () => controller.pagesCount != null);
    expect(controller.pagesCount, 3);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('an invalid PDF shows the invalid-document state',
      (tester) async {
    _mockPdfChannel(failOpen: true);

    final item = _fileItem(8, 'broken.pdf');
    final state = DriveState(repository: _FakeDriveRepository([item]));
    await tester.runAsync(() async {
      await MediaCacheService()
          .manager
          .putFile(item.content, Uint8List.fromList([1, 2, 3]));
      await StorageService.saveDriveItems([item]);
      await CacheService.saveCheckpoint(
          CacheService.kDriveItems, '2026-01-31T00:00:00.000Z');
      await state.initialLoad();
      await settleMicrotasks();
    });
    state.loadSingleItem(8);

    await tester.pumpWidget(
      ChangeNotifierProvider<DriveState>.value(
        value: state,
        child: const MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: Locale('it'),
          home: DriveItemScreen(itemId: 8),
        ),
      ),
    );
    await _pumpUntil(
        tester,
        () => find
            .text(LanguageHelper.appLoc.drive_pdfInvalid)
            .evaluate()
            .isNotEmpty);

    expect(find.text(LanguageHelper.appLoc.drive_pdfInvalid), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a PDF download failure shows the error state', (tester) async {
    final item = DriveItem(
      id: 9,
      type: 'file',
      content: 'uploads/9/missing.pdf',
      metadata: {'filename': 'missing.pdf'},
      createdAt: '2026-01-01T00:00:00.000Z',
      updatedAt: '2026-01-01T00:00:00.000Z',
      isFavorite: 0,
    );
    final state = DriveState(repository: _FakeDriveRepository([item]));
    await tester.runAsync(() async {
      await StorageService.saveDriveItems([item]);
      await CacheService.saveCheckpoint(
          CacheService.kDriveItems, '2026-01-31T00:00:00.000Z');
      await state.initialLoad();
      await settleMicrotasks();
    });
    state.loadSingleItem(9);

    await tester.pumpWidget(
      ChangeNotifierProvider<DriveState>.value(
        value: state,
        child: const MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: Locale('it'),
          home: DriveItemScreen(itemId: 9),
        ),
      ),
    );
    await _pumpUntil(
        tester,
        () => find
            .text(LanguageHelper.appLoc.drive_pdfError)
            .evaluate()
            .isNotEmpty);

    expect(find.text(LanguageHelper.appLoc.drive_pdfError), findsOneWidget);
    expect(find.byType(PdfView), findsNothing);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('exporting an item saves the cached file under its original name',
      (tester) async {
    final originalPicker = FilePickerPlatform.instance;
    final picker = FakeFilePickerPlatform(savedUri: Uri.file('/saved/doc.pdf'));
    FilePickerPlatform.instance = picker;
    addTearDown(() => FilePickerPlatform.instance = originalPicker);

    final bytes = Uint8List.fromList([7, 8, 9]);
    final item = DriveItem(
      id: 5,
      type: 'file',
      content: 'uploads/5/doc.pdf',
      originalName: 'My Document.pdf',
      createdAt: '2026-01-01T00:00:00.000Z',
      updatedAt: '2026-01-01T00:00:00.000Z',
      isFavorite: 0,
    );
    final state = DriveState(repository: _FakeDriveRepository([item]));

    await tester.runAsync(() async {
      await MediaCacheService().manager.putFile('uploads/5/doc.pdf', bytes);
      await StorageService.saveDriveItems([item]);
      await CacheService.saveCheckpoint(
          CacheService.kDriveItems, '2026-01-31T00:00:00.000Z');
      await state.initialLoad();
      await settleMicrotasks();
    });
    state.loadSingleItem(5);

    await tester.pumpWidget(
      ChangeNotifierProvider<DriveState>.value(
        value: state,
        child: const MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: Locale('it'),
          home: DriveItemScreen(itemId: 5),
        ),
      ),
    );
    await _pumpUntil(tester, () => find.byType(PdfView).evaluate().isNotEmpty);

    // The export reads the cached file with real file I/O, so run it outside
    // the FakeAsync zone and wait for the save call.
    await tester.runAsync(() async {
      await tester.tap(find.byIcon(Icons.save_alt));
      for (var i = 0; i < 100 && picker.bytes == null; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    });
    await _pumpUntil(
        tester,
        () => find
            .text(LanguageHelper.appLoc.drive_exportComplete)
            .evaluate()
            .isNotEmpty);

    expect(picker.fileName, 'My Document.pdf');
    expect(picker.mimeType, 'application/pdf');
    expect(picker.bytes, bytes);
    expect(
        find.text(LanguageHelper.appLoc.drive_exportComplete), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
  });
}
