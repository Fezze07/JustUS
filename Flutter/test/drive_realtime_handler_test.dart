import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as sb;

import 'package:justus/all_imports.dart';

import 'test_helpers/realtime_payload_factory.dart';

class _MockDriveState extends Mock implements DriveState {}

sb.PostgresChangePayload _softDelete(
  int id, {
  String? name,
  Map<String, dynamic>? metadata,
  DateTime? at,
}) {
  return realtimePayload(
    table: 'drive_items',
    eventType: sb.PostgresChangeEvent.update,
    newRecord: {
      'id': id,
      'partnership_id': 9001,
      'name': name ?? 'uploads/$id.png',
      'deleted_at': '2026-02-01T00:00:00.000Z',
      'metadata': ?metadata,
    },
    oldRecord: {'id': id, 'partnership_id': 9001},
    commitTimestamp: at ?? DateTime.utc(2026, 1, id),
  );
}

sb.PostgresChangePayload _activeUpdate(int id, {DateTime? at}) {
  return realtimePayload(
    table: 'drive_items',
    eventType: sb.PostgresChangeEvent.update,
    newRecord: {
      'id': id,
      'partnership_id': 9001,
      'name': 'uploads/$id.png',
      'deleted_at': null,
    },
    oldRecord: {'id': id, 'partnership_id': 9001},
    commitTimestamp: at ?? DateTime.utc(2026, 2),
  );
}

sb.PostgresChangePayload _insert(int id, {DateTime? at}) {
  return realtimePayload(
    table: 'drive_items',
    eventType: sb.PostgresChangeEvent.insert,
    newRecord: {
      'id': id,
      'partnership_id': 9001,
      'name': 'uploads/$id.png',
    },
    commitTimestamp: at ?? DateTime.utc(2026, 3),
  );
}

sb.PostgresChangePayload _delete(
  int id, {
  String? name,
  Map<String, dynamic>? metadata,
  DateTime? at,
}) {
  return realtimePayload(
    table: 'drive_items',
    eventType: sb.PostgresChangeEvent.delete,
    oldRecord: {
      'id': id,
      'name': ?name,
      'metadata': ?metadata,
    },
    commitTimestamp: at ?? DateTime.utc(2026, 4),
  );
}

sb.PostgresChangePayload _reaction(int id, {int userId = 77, DateTime? at}) {
  return realtimePayload(
    table: 'drive_item_reactions',
    eventType: sb.PostgresChangeEvent.insert,
    newRecord: {'id': id, 'item_id': id, 'user_id': userId, 'emoji_id': 1},
    commitTimestamp: at ?? DateTime.utc(2026, 5),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    registerFallbackValue(const <DriveItemTombstone>[]);
  });

  late RealtimeSyncSession session;
  late _MockDriveState driveState;
  late List<List<DriveItemTombstone>> applied;
  late int refreshes;
  late Completer<void>? applyGate;
  late Set<int> loadedIds;
  late int uploadWaits;
  late Completer<void>? uploadGate;

  DriveRealtimeHandler build() => DriveRealtimeHandler(
        session: session,
        driveState: driveState,
      );

  setUp(() {
    session = RealtimeSyncSession()
      ..userId = 42
      ..partnerId = 77
      ..partnershipId = 9001;
    driveState = _MockDriveState();
    applied = [];
    refreshes = 0;
    applyGate = null;
    loadedIds = <int>{};
    uploadWaits = 0;
    uploadGate = null;

    when(() => driveState.applyTombstones(any())).thenAnswer((invocation) async {
      applied.add(
        (invocation.positionalArguments[0] as Iterable<DriveItemTombstone>)
            .toList(),
      );
      final gate = applyGate;
      if (gate != null) await gate.future;
      return true;
    });
    when(driveState.refreshFromRealtime).thenAnswer((_) async => refreshes++);
    when(() => driveState.containsItem(any())).thenAnswer(
      (invocation) =>
          loadedIds.contains(invocation.positionalArguments[0] as int),
    );
    when(driveState.waitForInFlightUploads).thenAnswer((_) async {
      uploadWaits++;
      final gate = uploadGate;
      if (gate != null) await gate.future;
    });
  });

  group('DriveRealtimeHandler tombstone batching (41.8)', () {
    test('a soft-delete UPDATE burst applies deduplicated tombstones once '
        'and skips the full refresh', () {
      fakeAsync((async) {
        final handler = build();
        handler.handle(_softDelete(1));
        handler.handle(_softDelete(1, at: DateTime.utc(2026, 1, 2)));
        handler.handle(_softDelete(2, at: DateTime.utc(2026, 1, 3)));

        async.elapse(const Duration(milliseconds: 149));
        expect(applied, isEmpty);

        async.elapse(const Duration(milliseconds: 1));
        async.flushMicrotasks();

        expect(applied, hasLength(1));
        expect(applied.single.map((t) => t.id).toSet(), {1, 2});
        expect(refreshes, 0,
            reason: 'a tombstone-only burst must not refresh the drive');
      });
    });

    test('a permanent DELETE from the retention job keeps its media metadata',
        () {
      fakeAsync((async) {
        final handler = build();
        handler.handle(_delete(
          7,
          name: 'uploads/7.mp4',
          metadata: {'thumbnail': 'uploads/7-thumb.jpg'},
        ));

        async.elapse(const Duration(milliseconds: 150));
        async.flushMicrotasks();

        final tombstone = applied.single.single;
        expect(tombstone.id, 7);
        expect(tombstone.content, 'uploads/7.mp4');
        expect(tombstone.contentThumb, 'uploads/7-thumb.jpg');
        expect(refreshes, 0);
      });
    });

    test('a sparse DELETE payload keeps only the id and lets the state supply '
        'the media keys', () {
      fakeAsync((async) {
        final handler = build();
        handler.handle(_delete(9));

        async.elapse(const Duration(milliseconds: 150));
        async.flushMicrotasks();

        final tombstone = applied.single.single;
        expect(tombstone.id, 9);
        expect(tombstone.content, isNull);
        expect(tombstone.contentThumb, isNull);
        expect(refreshes, 0);
      });
    });

    test('partner inserts, active updates and reactions collapse into one '
        'refresh without a tombstone batch', () {
      fakeAsync((async) {
        final handler = build();
        handler.handle(_insert(10));
        handler.handle(_activeUpdate(11));
        handler.handle(_reaction(1));

        async.elapse(const Duration(milliseconds: 150));
        async.flushMicrotasks();

        expect(applied, isEmpty);
        expect(uploadWaits, 1);
        expect(refreshes, 1);
      });
    });

    test('an INSERT whose id is already local performs no refresh', () {
      fakeAsync((async) {
        loadedIds.add(10);
        final handler = build();
        handler.handle(_insert(10));

        async.elapse(const Duration(milliseconds: 150));
        async.flushMicrotasks();

        expect(applied, isEmpty);
        expect(uploadWaits, 1);
        expect(refreshes, 0);
      });
    });

    test('an INSERT arriving before its upload completes waits and then '
        'recognizes the local item', () {
      fakeAsync((async) {
        uploadGate = Completer<void>();
        final handler = build();
        handler.handle(_insert(20));

        async.elapse(const Duration(milliseconds: 150));
        async.flushMicrotasks();
        expect(uploadWaits, 1);
        expect(refreshes, 0);

        loadedIds.add(20);
        uploadGate!.complete();
        async.flushMicrotasks();

        expect(refreshes, 0);
      });
    });

    test('an INSERT not local after its upload settles triggers one refresh',
        () {
      fakeAsync((async) {
        uploadGate = Completer<void>();
        final handler = build();
        handler.handle(_insert(21));

        async.elapse(const Duration(milliseconds: 150));
        async.flushMicrotasks();
        expect(uploadWaits, 1);
        expect(refreshes, 0);

        uploadGate!.complete();
        async.flushMicrotasks();

        expect(refreshes, 1);
      });
    });

    test('a burst of local and remote INSERT ids produces one refresh', () {
      fakeAsync((async) {
        loadedIds.addAll([1, 2]);
        final handler = build();
        handler.handle(_insert(1));
        handler.handle(_insert(2));
        handler.handle(_insert(3, at: DateTime.utc(2026, 3, 2)));
        handler.handle(_insert(4, at: DateTime.utc(2026, 3, 3)));
        handler.handle(_insert(4, at: DateTime.utc(2026, 3, 4)));

        async.elapse(const Duration(milliseconds: 150));
        async.flushMicrotasks();

        expect(uploadWaits, 1);
        expect(refreshes, 1);
      });
    });

    test('an INSERT without a parseable id falls back to a refresh', () {
      fakeAsync((async) {
        final handler = build();
        handler.handle(realtimePayload(
          table: 'drive_items',
          eventType: sb.PostgresChangeEvent.insert,
          newRecord: {'partnership_id': 9001, 'name': 'uploads/unknown.png'},
          commitTimestamp: DateTime.utc(2026, 6),
        ));

        async.elapse(const Duration(milliseconds: 150));
        async.flushMicrotasks();

        expect(uploadWaits, 0);
        expect(refreshes, 1);
      });
    });

    test('a parseable string id is checked like a numeric id', () {
      fakeAsync((async) {
        loadedIds.add(15);
        final handler = build();
        handler.handle(realtimePayload(
          table: 'drive_items',
          eventType: sb.PostgresChangeEvent.insert,
          newRecord: {'id': '15', 'partnership_id': 9001},
          commitTimestamp: DateTime.utc(2026, 6, 2),
        ));

        async.elapse(const Duration(milliseconds: 150));
        async.flushMicrotasks();

        expect(uploadWaits, 1);
        expect(refreshes, 0);
      });
    });

    test('a mixed burst with a local insert applies tombstones without '
        'refreshing', () {
      fakeAsync((async) {
        loadedIds.add(12);
        final handler = build();
        handler.handle(_softDelete(4));
        handler.handle(_insert(12));

        async.elapse(const Duration(milliseconds: 150));
        async.flushMicrotasks();

        expect(applied.single.map((t) => t.id), [4]);
        expect(uploadWaits, 1);
        expect(refreshes, 0);
      });
    });

    test('a mixed burst with a partner insert applies its tombstones and '
        'performs one refresh', () {
      fakeAsync((async) {
        final handler = build();
        handler.handle(_softDelete(4));
        handler.handle(_insert(12));

        async.elapse(const Duration(milliseconds: 150));
        async.flushMicrotasks();

        expect(applied.single.map((t) => t.id), [4]);
        expect(uploadWaits, 1);
        expect(refreshes, 1);
      });
    });

    test('bursts outside the 150 ms window flush separately', () {
      fakeAsync((async) {
        final handler = build();
        handler.handle(_softDelete(1));
        async.elapse(const Duration(milliseconds: 150));
        async.flushMicrotasks();

        handler.handle(_softDelete(2));
        async.elapse(const Duration(milliseconds: 150));
        async.flushMicrotasks();

        expect(applied.map((batch) => batch.single.id), [1, 2]);
        expect(refreshes, 0);
      });
    });

    test('a tombstone arriving during an in-flight reconciliation is not lost',
        () {
      fakeAsync((async) {
        applyGate = Completer<void>();
        final handler = build();

        handler.handle(_softDelete(1));
        async.elapse(const Duration(milliseconds: 150));
        expect(applied.map((batch) => batch.single.id), [1]);

        handler.handle(_softDelete(2));
        async.elapse(const Duration(milliseconds: 150));
        expect(applied.map((batch) => batch.single.id), [1, 2]);

        applyGate!.complete();
        async.flushMicrotasks();
      });
    });

    test('an identity change during reconciliation skips the stale refresh',
        () {
      fakeAsync((async) {
        applyGate = Completer<void>();
        final handler = build();

        handler.handle(_softDelete(5));
        handler.handle(_insert(6));
        async.elapse(const Duration(milliseconds: 150));
        expect(applied, hasLength(1));

        session.configGeneration++;
        applyGate!.complete();
        async.flushMicrotasks();

        expect(refreshes, 0,
            reason: 'the refresh belongs to the previous identity');
      });
    });

    test('a pending batch from the previous identity is discarded', () {
      fakeAsync((async) {
        final handler = build();
        handler.handle(_softDelete(1));

        session.configGeneration++;
        handler.handle(_softDelete(2));

        async.elapse(const Duration(milliseconds: 150));
        async.flushMicrotasks();

        expect(applied.single.map((t) => t.id), [2]);
        expect(refreshes, 0);
      });
    });

    test('clear() and dispose() drop a pending batch', () {
      fakeAsync((async) {
        final cleared = build();
        cleared.handle(_softDelete(1));
        cleared.handle(_insert(11));
        cleared.clear();

        final disposed = build();
        disposed.handle(_softDelete(2));
        disposed.handle(_insert(12));
        disposed.dispose();

        async.elapse(const Duration(milliseconds: 300));
        async.flushMicrotasks();

        expect(applied, isEmpty);
        expect(uploadWaits, 0);
        expect(refreshes, 0);
      });
    });

    test('a foreign-partnership soft delete never reaches the batch', () {
      fakeAsync((async) {
        final handler = build();
        handler.handle(realtimePayload(
          table: 'drive_items',
          eventType: sb.PostgresChangeEvent.update,
          newRecord: {
            'id': 1,
            'partnership_id': 1,
            'name': 'uploads/1.png',
            'deleted_at': '2026-02-01T00:00:00.000Z',
          },
          oldRecord: {'id': 1, 'partnership_id': 1},
          commitTimestamp: DateTime.utc(2026, 6),
        ));

        async.elapse(const Duration(milliseconds: 150));
        async.flushMicrotasks();

        expect(applied, isEmpty);
        expect(refreshes, 0);
      });
    });
  });

  group('DriveTombstoneBatch insert ids', () {
    test('a failed flush re-buffers tombstones, insert ids and refresh', () {
      fakeAsync((async) {
        final calls = <List<Object?>>[];
        var fail = true;
        final batch = DriveTombstoneBatch(
          sink: (tombstones, insertIds, refresh, generation) async {
            calls.add([
              tombstones.map((t) => t.id).toList(),
              insertIds,
              refresh,
            ]);
            if (fail) throw StateError('flush failed');
          },
        );
        batch
          ..useGeneration(1)
          ..addTombstone(const DriveItemTombstone(id: 4))
          ..addInsert(10)
          ..addInsert(10)
          ..markRefresh();
        async.elapse(const Duration(milliseconds: 150));
        async.flushMicrotasks();

        expect(calls, hasLength(1));
        expect(calls.single[0], [4]);
        expect(calls.single[1], [10]);
        expect(calls.single[2], isTrue);

        fail = false;
        batch.addInsert(11);
        async.elapse(const Duration(milliseconds: 150));
        async.flushMicrotasks();

        expect(calls, hasLength(2));
        expect(calls.last[0], [4]);
        expect(calls.last[1], [10, 11]);
        expect(calls.last[2], isTrue);
      });
    });
  });
}
