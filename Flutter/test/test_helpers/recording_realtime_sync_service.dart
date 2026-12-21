import 'package:mocktail/mocktail.dart';

import 'package:justus/all_imports.dart';

/// Records the external-activity scope a screen opens around a system picker.
class RecordingRealtimeSyncService extends Mock
    implements RealtimeSyncService {
  final List<String> scopeEvents = [];

  @override
  void beginExternalActivity() => scopeEvents.add('begin');

  @override
  void endExternalActivity() => scopeEvents.add('end');
}
