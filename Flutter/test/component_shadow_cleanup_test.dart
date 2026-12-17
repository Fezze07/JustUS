import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:justus/all_imports.dart';

Widget _host(Widget child, {ThemeData? theme}) => MaterialApp(
      theme: theme ?? AppTheme.dark,
      home: Scaffold(body: Center(child: child)),
    );

BoxDecoration _avatarDecoration(WidgetTester tester, Type type) {
  final box = tester.widget<DecoratedBox>(
    find
        .descendant(
          of: find.byType(type),
          matching: find.byType(DecoratedBox),
        )
        .first,
  );
  return box.decoration as BoxDecoration;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('VPAvatar glow is on by default and opt-out removes it',
      (tester) async {
    await tester.pumpWidget(_host(const VPAvatar()));
    expect(_avatarDecoration(tester, VPAvatar).boxShadow, isNotEmpty);

    await tester.pumpWidget(_host(const VPAvatar(showGlow: false)));
    expect(_avatarDecoration(tester, VPAvatar).boxShadow, isNull);
  });

  testWidgets('VPUserAvatar forwards showGlow to VPAvatar', (tester) async {
    await tester.pumpWidget(_host(const VPUserAvatar(name: 'A')));
    expect(_avatarDecoration(tester, VPUserAvatar).boxShadow, isNotEmpty);

    await tester.pumpWidget(
      _host(const VPUserAvatar(name: 'A', showGlow: false)),
    );
    expect(_avatarDecoration(tester, VPUserAvatar).boxShadow, isNull);
  });

  testWidgets('VPCard shadow is on by default and opt-out leaves it empty',
      (tester) async {
    await tester.pumpWidget(_host(const VPCard(child: SizedBox())));
    final withShadow = tester.widget<Container>(
      find
          .descendant(
            of: find.byType(VPCard),
            matching: find.byType(Container),
          )
          .first,
    );
    expect((withShadow.decoration! as BoxDecoration).boxShadow, isNotEmpty);

    await tester.pumpWidget(
      _host(const VPCard(showShadow: false, child: SizedBox())),
    );
    final withoutShadow = tester.widget<Container>(
      find
          .descendant(
            of: find.byType(VPCard),
            matching: find.byType(Container),
          )
          .first,
    );
    expect(
      (withoutShadow.decoration! as BoxDecoration).boxShadow,
      isEmpty,
    );
  });
}
