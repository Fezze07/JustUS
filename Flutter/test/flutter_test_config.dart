import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:material_ui/material_ui.dart' show FontStyle, FontWeight;

Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  TestWidgetsFlutterBinding.ensureInitialized();
  await GoogleFonts.pendingFonts([
    for (final weight in const [
      FontWeight.w200,
      FontWeight.w300,
      FontWeight.w400,
      FontWeight.w500,
      FontWeight.w600,
      FontWeight.w700,
      FontWeight.w800,
    ]) ...[
      GoogleFonts.plusJakartaSans(fontWeight: weight),
      GoogleFonts.plusJakartaSans(
        fontWeight: weight,
        fontStyle: FontStyle.italic,
      ),
    ],
  ]);
  await testMain();
}
