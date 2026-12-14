import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:justus/all_imports.dart';
import 'test_helpers/mock_path_provider.dart';

DriveItem _item(
  int id,
  String createdAt, {
  String type = 'image',
  String? thumb,
}) {
  return DriveItem(
    id: id,
    type: type,
    content: 'uploads/1/original-$id.bin',
    metadata: thumb == null ? null : {'thumbnail': thumb},
    createdAt: createdAt,
    updatedAt: createdAt,
    isFavorite: 0,
  );
}

String _utc(int year, int month, int day) =>
    DateTime.utc(year, month, day, 12).toIso8601String();

List<DriveTimelineGroup> _days(List<DriveItem> items) =>
    DriveTimelineProjection.fromItems(items).dailyGroups;

Widget _host(
  Locale locale,
  List<DriveTimelineGroup> groups, {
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
          DriveTimelineDaysView(
            groups: groups,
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

  testWidgets('renders daily sections with localized headings in order',
      (tester) async {
    final groups = _days([
      _item(2, _utc(2026, 1, 20)),
      _item(1, _utc(2026, 2, 10)),
    ]);

    await tester.pumpWidget(_host(const Locale('en'), groups));

    expect(find.text('Tuesday, February 10, 2026'), findsOneWidget);
    expect(find.text('Tuesday, January 20, 2026'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Tuesday, February 10, 2026')).dy,
      lessThan(tester.getTopLeft(find.text('Tuesday, January 20, 2026')).dy),
    );
    expect(find.byType(DriveTimelineThumbnail), findsNWidgets(2));
  });

  testWidgets('uses the active locale for headings', (tester) async {
    final groups = _days([_item(1, _utc(2026, 3, 5))]);

    await tester.pumpWidget(_host(const Locale('it'), groups));

    expect(find.text('giovedì 5 marzo 2026'), findsOneWidget);
    expect(find.text('Thursday, March 5, 2026'), findsNothing);
  });

  testWidgets('renders every item once under its day with stable keys',
      (tester) async {
    final groups = _days([
      _item(1, _utc(2026, 1, 5)),
      _item(2, _utc(2026, 1, 5)),
      _item(3, _utc(2026, 1, 6)),
    ]);

    await tester.pumpWidget(_host(const Locale('en'), groups));

    expect(find.byKey(const ValueKey('day-2026-01-05')), findsOneWidget);
    expect(find.byKey(const ValueKey('day-2026-01-06')), findsOneWidget);
    expect(find.byKey(const ValueKey('item-2026-01-05-1')), findsOneWidget);
    expect(find.byKey(const ValueKey('item-2026-01-05-2')), findsOneWidget);
    expect(find.byKey(const ValueKey('item-2026-01-06-3')), findsOneWidget);
    expect(find.byType(DriveTimelineThumbnail), findsNWidgets(3));
    expect(
      tester.getTopLeft(find.byKey(const ValueKey('item-2026-01-05-1'))).dx,
      lessThan(
        tester.getTopLeft(find.byKey(const ValueKey('item-2026-01-05-2'))).dx,
      ),
    );
  });

  testWidgets('headings are non-interactive and cells open their item',
      (tester) async {
    final item = _item(7, _utc(2026, 1, 5));
    DriveItem? opened;
    final groups = _days([item]);

    await tester.pumpWidget(
      _host(const Locale('en'), groups, onOpenItem: (value) => opened = value),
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

  testWidgets('renders thumbnails and static audio/PDF representations',
      (tester) async {
    final groups = _days([
      _item(1, _utc(2026, 1, 5), thumb: 'uploads/1/image-thumb.jpg'),
      _item(
        2,
        _utc(2026, 1, 5),
        type: 'video',
        thumb: 'uploads/1/video-thumb.jpg',
      ),
      _item(3, _utc(2026, 1, 5), type: 'audio'),
      _item(4, _utc(2026, 1, 5), type: 'file'),
    ]);

    await tester.pumpWidget(_host(const Locale('en'), groups));

    expect(find.byType(ProtectedNetworkImage), findsNWidgets(2));
    expect(find.byIcon(Icons.audiotrack), findsOneWidget);
    expect(find.byIcon(Icons.picture_as_pdf), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('empty projections render no sections and no nested scrollables',
      (tester) async {
    final groups = _days([
      _item(1, _utc(2026, 1, 5)),
    ]).where((group) => false).toList();
    final emptyGroup = DriveTimelineGroup(
      key: '2026-01-05',
      periodStart: DateTime(2026, 1, 5),
      items: const [],
    );

    await tester.pumpWidget(_host(const Locale('en'), [emptyGroup]));
    await tester.pumpWidget(_host(const Locale('en'), groups));

    expect(find.text('Monday, January 5, 2026'), findsNothing);
    expect(find.byType(DriveTimelineThumbnail), findsNothing);
    expect(find.byType(SliverGrid), findsNothing);
    expect(find.byType(Scrollable), findsOneWidget);
  });
}
