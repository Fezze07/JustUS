import 'package:cached_network_image/cached_network_image.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:video_player/video_player.dart';

import 'package:justus/all_imports.dart';
import 'test_helpers/mock_path_provider.dart';

DriveItem _item(
  int id,
  String createdAt, {
  String type = 'image',
  String? thumb,
  String content = 'uploads/1/original.bin',
}) {
  return DriveItem(
    id: id,
    type: type,
    content: content,
    metadata: thumb == null ? null : {'thumbnail': thumb},
    createdAt: createdAt,
    updatedAt: createdAt,
    isFavorite: 0,
  );
}

String _utc(int year, int month, int day) =>
    DateTime.utc(year, month, day, 12).toIso8601String();

DriveTimelineGroup _day(List<DriveItem> items) {
  final groups = DriveTimelineProjection.fromItems(items).dailyGroups;
  return groups.single;
}

Widget _host(
  Locale locale,
  DriveTimelineGroup group, {
  void Function(DriveItem)? onOpenItem,
}) {
  return MaterialApp(
    theme: AppTheme.dark,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    locale: locale,
    home: Scaffold(
      body: CustomScrollView(
        slivers: [
          DriveTimelinePhotosView(
            group: group,
            onOpenItem: onOpenItem ?? (_) {},
          ),
        ],
      ),
    ),
  );
}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'https://example.supabase.co',
      publishableKey: 'test-anon-key',
    );
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    installMockPathProvider();
  });

  testWidgets('renders only the supplied day with a localized heading',
      (tester) async {
    final selected = _day([
      _item(1, _utc(2026, 1, 5)),
      _item(2, _utc(2026, 1, 5)),
    ]);
    expect(selected.items, hasLength(2));

    await tester.pumpWidget(_host(const Locale('en'), selected));

    expect(find.text('Monday, January 5, 2026'), findsOneWidget);
    expect(find.byKey(const ValueKey('item-2026-01-05-1')), findsOneWidget);
    expect(find.byKey(const ValueKey('item-2026-01-05-2')), findsOneWidget);
    expect(find.byType(DriveTimelineThumbnail), findsNWidgets(2));
  });

  testWidgets('uses the active locale for the day heading', (tester) async {
    final selected = _day([
      _item(1, _utc(2026, 3, 5)),
      _item(2, _utc(2026, 3, 5)),
    ]);

    await tester.pumpWidget(_host(const Locale('it'), selected));

    expect(find.text('giovedì 5 marzo 2026'), findsOneWidget);
    expect(find.text('Thursday, March 5, 2026'), findsNothing);
  });

  testWidgets('keeps the supplied item order and renders each item once',
      (tester) async {
    final selected = _day([
      _item(1, _utc(2026, 1, 5)),
      _item(2, _utc(2026, 1, 5)),
      _item(3, _utc(2026, 1, 5)),
    ]);

    await tester.pumpWidget(_host(const Locale('en'), selected));

    expect(find.byType(DriveTimelineThumbnail), findsNWidgets(3));
    expect(
      tester.getTopLeft(find.byKey(const ValueKey('item-2026-01-05-1'))).dx,
      lessThan(
        tester.getTopLeft(find.byKey(const ValueKey('item-2026-01-05-2'))).dx,
      ),
    );
    expect(
      tester.getTopLeft(find.byKey(const ValueKey('item-2026-01-05-3'))).dy,
      greaterThan(
        tester.getTopLeft(find.byKey(const ValueKey('item-2026-01-05-1'))).dy,
      ),
    );
  });

  testWidgets('uses a two-column grid with larger cells than the daily grid',
      (tester) async {
    final selected = _day([
      _item(1, _utc(2026, 1, 5)),
      _item(2, _utc(2026, 1, 5)),
    ]);

    await tester.pumpWidget(_host(const Locale('en'), selected));

    final grid = tester.widget<SliverGrid>(find.byType(SliverGrid));
    final delegate =
        grid.gridDelegate as SliverGridDelegateWithFixedCrossAxisCount;
    expect(delegate.crossAxisCount, 2);
    expect(delegate.mainAxisSpacing, 6);
    expect(delegate.crossAxisSpacing, 6);

    final photoSize =
        tester.getSize(find.byKey(const ValueKey('item-2026-01-05-1')));
    expect(photoSize.width, photoSize.height);

    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.dark,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      locale: const Locale('en'),
      home: Scaffold(
        body: CustomScrollView(
          slivers: [
            DriveTimelineDaysView(
              groups: [selected],
              onOpenItem: (_) {},
            ),
          ],
        ),
      ),
    ));

    final dailySize =
        tester.getSize(find.byKey(const ValueKey('item-2026-01-05-1')));
    expect(photoSize.width, greaterThan(dailySize.width));

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('media cells open their original item and headings are static',
      (tester) async {
    final item = _item(7, _utc(2026, 1, 5));
    DriveItem? opened;
    final selected = _day([item, _item(8, _utc(2026, 1, 5))]);

    await tester.pumpWidget(
      _host(const Locale('en'), selected,
          onOpenItem: (value) => opened = value),
    );

    expect(
      find.ancestor(
        of: find.text('Monday, January 5, 2026'),
        matching: find.byType(GestureDetector),
      ),
      findsNothing,
    );

    await tester.tap(find.byKey(const ValueKey('item-2026-01-05-7')));

    expect(identical(opened, item), isTrue);
  });

  testWidgets('renders thumbnails and static audio/PDF cells without originals',
      (tester) async {
    final selected = _day([
      _item(1, _utc(2026, 1, 5),
          thumb: 'uploads/1/image-thumb.jpg',
          content: 'uploads/1/image-original.jpg'),
      _item(2, _utc(2026, 1, 5),
          type: 'video',
          thumb: 'uploads/1/video-thumb.jpg',
          content: 'uploads/1/video-original.mp4'),
      _item(3, _utc(2026, 1, 5), type: 'audio'),
      _item(4, _utc(2026, 1, 5), type: 'file'),
    ]);

    await tester.pumpWidget(_host(const Locale('en'), selected));

    expect(find.byType(ProtectedNetworkImage), findsNWidgets(2));
    expect(find.byIcon(Icons.audiotrack), findsOneWidget);
    expect(find.byIcon(Icons.picture_as_pdf), findsOneWidget);
    expect(find.byType(VideoPlayer), findsNothing);
    expect(
      find.byWidgetPredicate((widget) =>
          widget is CachedNetworkImage && widget.imageUrl.contains('original')),
      findsNothing,
    );

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('an empty selected day renders no media in one scrollable',
      (tester) async {
    final emptyGroup = DriveTimelineGroup(
      key: '2026-01-05',
      periodStart: DateTime(2026, 1, 5),
      items: const [],
    );

    await tester.pumpWidget(_host(const Locale('en'), emptyGroup));

    expect(find.text('Monday, January 5, 2026'), findsNothing);
    expect(find.byType(DriveTimelineThumbnail), findsNothing);
    expect(find.byType(SliverGrid), findsNothing);
    expect(find.byType(Scrollable), findsOneWidget);
  });
}
