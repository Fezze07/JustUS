import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

/// The color the root [Scaffold] actually paints, resolving its default.
Color? rootScaffoldColor(WidgetTester tester) {
  final scaffold = find.byType(Scaffold).first;
  final material = tester.widget<Material>(
    find.descendant(of: scaffold, matching: find.byType(Material)).first,
  );
  return material.color;
}
