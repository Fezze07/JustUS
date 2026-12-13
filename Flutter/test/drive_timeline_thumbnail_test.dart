import 'package:cached_network_image/cached_network_image.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:video_player/video_player.dart';

import 'package:justus/all_imports.dart';
import 'test_helpers/mock_path_provider.dart';

DriveItem _item(
  String type, {
  int id = 1,
  String? thumb,
  String content = 'uploads/1/original.bin',
}) {
  return DriveItem(
    id: id,
    type: type,
    content: content,
    metadata: thumb == null ? null : {'thumbnail': thumb},
    createdAt: '2026-01-01T00:00:00.000Z',
    updatedAt: '2026-01-01T00:00:00.000Z',
    isFavorite: 0,
  );
}

Widget _host(Widget child) {
  return MaterialApp(
    theme: AppTheme.dark,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    locale: const Locale('it'),
    home: Scaffold(
      body: Center(
        child: SizedBox(width: 120, height: 120, child: child),
      ),
    ),
  );
}

CachedNetworkImage _image(WidgetTester tester) =>
    tester.widget<CachedNetworkImage>(find.byType(CachedNetworkImage));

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

  testWidgets('an image thumbnail renders through ProtectedNetworkImage',
      (tester) async {
    const thumb = 'uploads/1/thumb.jpg';

    await tester.pumpWidget(_host(DriveTimelineThumbnail(
      item: _item('image', thumb: thumb),
    )));

    final protectedImage = tester
        .widget<ProtectedNetworkImage>(find.byType(ProtectedNetworkImage));
    expect(protectedImage.url, thumb);
    expect(_image(tester).fit, BoxFit.cover);
    expect(
        _image(tester).imageUrl, contains('filename=uploads%2F1%2Fthumb.jpg'));
    expect(_image(tester).cacheKey, thumb);
    expect(_image(tester).cacheManager, same(MediaCacheService().manager));

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a video thumbnail renders without a video player',
      (tester) async {
    await tester.pumpWidget(_host(DriveTimelineThumbnail(
      item: _item('video', thumb: 'uploads/1/thumb.jpg'),
    )));

    expect(find.byType(ProtectedNetworkImage), findsOneWidget);
    expect(_image(tester).cacheKey, 'uploads/1/thumb.jpg');
    expect(find.byType(VideoPlayer), findsNothing);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('an image without a thumbnail shows its placeholder',
      (tester) async {
    await tester.pumpWidget(_host(DriveTimelineThumbnail(
      item: _item('image'),
    )));

    expect(find.byType(ProtectedNetworkImage), findsNothing);
    expect(find.byType(CachedNetworkImage), findsNothing);
    expect(find.byIcon(Icons.image_not_supported), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a video without a thumbnail shows its placeholder',
      (tester) async {
    await tester.pumpWidget(_host(DriveTimelineThumbnail(
      item: _item('video'),
    )));

    expect(find.byType(ProtectedNetworkImage), findsNothing);
    expect(find.byType(CachedNetworkImage), findsNothing);
    expect(find.byIcon(Icons.play_circle_outline), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('missing thumbnails never request the original media',
      (tester) async {
    await tester.pumpWidget(_host(DriveTimelineThumbnail(
      item: _item('image', content: 'uploads/1/original.jpg'),
    )));

    expect(find.byType(CachedNetworkImage), findsNothing);
    expect(
      find.byWidgetPredicate((widget) =>
          widget is CachedNetworkImage && widget.imageUrl.contains('original')),
      findsNothing,
    );

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('audio is a static icon without a media request', (tester) async {
    await tester.pumpWidget(_host(DriveTimelineThumbnail(
      item: _item('audio', thumb: 'uploads/1/thumb.jpg'),
    )));

    expect(find.byIcon(Icons.audiotrack), findsOneWidget);
    expect(find.byType(ProtectedNetworkImage), findsNothing);
    expect(find.byType(CachedNetworkImage), findsNothing);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('PDF is a static icon without a media request', (tester) async {
    await tester.pumpWidget(_host(DriveTimelineThumbnail(
      item: _item('file', thumb: 'uploads/1/thumb.jpg'),
    )));

    expect(find.byIcon(Icons.picture_as_pdf), findsOneWidget);
    expect(find.byType(ProtectedNetworkImage), findsNothing);
    expect(find.byType(CachedNetworkImage), findsNothing);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a replaced thumbnail drops the previous source', (tester) async {
    const first = 'uploads/1/first.jpg';
    const second = 'uploads/1/second.jpg';

    await tester.pumpWidget(_host(DriveTimelineThumbnail(
      item: _item('image', thumb: first),
    )));
    expect(_image(tester).cacheKey, first);

    await tester.pumpWidget(_host(DriveTimelineThumbnail(
      item: _item('image', thumb: second),
    )));

    expect(
      tester
          .widget<ProtectedNetworkImage>(find.byType(ProtectedNetworkImage))
          .url,
      second,
    );
    expect(_image(tester).cacheKey, second);
    expect(_image(tester).imageUrl, isNot(contains('first.jpg')));

    await tester.pumpWidget(const SizedBox());
  });
}
