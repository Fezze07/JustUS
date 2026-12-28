import 'package:flutter_test/flutter_test.dart';

import 'package:justus/all_imports.dart';

import 'test_helpers/source_scan.dart';

void main() {
  test('all production HTTP transports reuse the shared client', () {
    expect(identical(AppHttpClient.shared, AppHttpClient.shared), isTrue);

    final violations = <String>[];
    var scanned = 0;
    for (final file in dartFilesUnder(resolveLibDir())) {
      final path = normalizePath(file.path);
      if (path == 'lib/core/network/app_http_client.dart') continue;
      scanned++;
      final source = stripComments(file.readAsStringSync());
      if (RegExp(r'\bhttp\.Client\s*\(').hasMatch(source)) {
        violations.add(path);
      }
    }

    expect(scanned, greaterThan(50));
    expect(
      violations,
      isEmpty,
      reason: 'Default HTTP transports must use AppHttpClient.shared '
          'instead of creating their own client:\n${violations.join('\n')}',
    );
  });
}
