import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as sb;

import 'package:justus/all_imports.dart';

class _MockClient extends Mock implements sb.SupabaseClient {}

class _MockFrom extends Mock implements sb.SupabaseQueryBuilder {}

/// Awaiting the builder yields the canned rows; `then` is implemented because
/// mocktail's canned response never resolves under `await`. The builder is
/// `@immutable`, so the rows are read through a getter instead of a field.
class _MockFilter extends Mock
    implements sb.PostgrestFilterBuilder<sb.PostgrestList> {
  _MockFilter(this.rows);

  final sb.PostgrestList Function() rows;

  @override
  Future<R> then<R>(
    Function(sb.PostgrestList value) onValue, {
    Function? onError,
  }) async {
    try {
      return await onValue(rows()) as R;
    } catch (error, stackTrace) {
      if (onError == null) rethrow;
      return onError(error, stackTrace) as R;
    }
  }
}

sb.PostgrestList _rows() => [
      {
        'id': 1,
        'name': 'boundary.png',
        'type': 'image',
        'created_at': '2026-01-01T00:00:00.000Z',
        'updated_at': '2026-01-31T00:00:00.000Z',
        'is_favorite': 0,
      },
    ];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test(
      '10.15: an item whose updated_at equals the checkpoint is requested on '
      'the next incremental sync (gte, not gt)', () async {
    const checkpoint = '2026-01-31T00:00:00.000Z';
    await CacheService.saveCheckpoint(CacheService.kDriveItems, checkpoint);

    final client = _MockClient();
    final from = _MockFrom();
    final filter = _MockFilter(_rows);

    when(() => client.from('v_drive_active_items')).thenAnswer((_) => from);
    when(() => from.select(any())).thenAnswer((_) => filter);
    when(() => filter.gte(any(), any())).thenAnswer((_) => filter);
    when(() => filter.gt(any(), any())).thenAnswer((_) => filter);
    when(() => filter.order(any(), ascending: any(named: 'ascending')))
        .thenAnswer((_) => filter);
    when(() => filter.range(any(), any())).thenAnswer((_) => filter);

    final result =
        await DriveRepository(sbClient: client).fetchDriveItemsIncremental();

    expect(result.valueOrNull, hasLength(1));
    // The boundary row is requested: inclusive lower bound on the checkpoint.
    verify(() => filter.gte('updated_at', checkpoint)).called(1);
    verifyNever(() => filter.gt('updated_at', any()));
    verify(() => filter.range(0, DriveRepository.drivePageSize - 1)).called(1);
  });

  test('fetchDriveItems requests one bounded page ordered by created_at and id',
      () async {
    final client = _MockClient();
    final from = _MockFrom();
    final filter = _MockFilter(_rows);

    when(() => client.from('v_drive_active_items')).thenAnswer((_) => from);
    when(() => from.select(any())).thenAnswer((_) => filter);
    when(() => filter.order(any(), ascending: any(named: 'ascending')))
        .thenAnswer((_) => filter);
    when(() => filter.range(any(), any())).thenAnswer((_) => filter);

    final result = await DriveRepository(sbClient: client).fetchDriveItems();

    expect(result.valueOrNull, hasLength(1));
    verify(() => filter.order('created_at', ascending: false)).called(1);
    verify(() => filter.order('id', ascending: false)).called(1);
    verify(() => filter.range(0, DriveRepository.drivePageSize - 1)).called(1);
  });

  test('fetchDriveItems pages from the requested offset', () async {
    final client = _MockClient();
    final from = _MockFrom();
    final filter = _MockFilter(_rows);

    when(() => client.from('v_drive_active_items')).thenAnswer((_) => from);
    when(() => from.select(any())).thenAnswer((_) => filter);
    when(() => filter.order(any(), ascending: any(named: 'ascending')))
        .thenAnswer((_) => filter);
    when(() => filter.range(any(), any())).thenAnswer((_) => filter);

    await DriveRepository(sbClient: client)
        .fetchDriveItems(limit: 15, offset: 30);

    verify(() => filter.range(30, 44)).called(1);
  });

  test('fetchActiveDriveItemIds selects only id in deterministic id order',
      () async {
    final client = _MockClient();
    final from = _MockFrom();
    final filter = _MockFilter(() => [
          {'id': 1},
          {'id': 2},
        ]);

    when(() => client.from('v_drive_active_items')).thenAnswer((_) => from);
    when(() => from.select(any())).thenAnswer((_) => filter);
    when(() => filter.order(any(), ascending: any(named: 'ascending')))
        .thenAnswer((_) => filter);
    when(() => filter.range(any(), any())).thenAnswer((_) => filter);

    final result =
        await DriveRepository(sbClient: client).fetchActiveDriveItemIds();

    expect(result.valueOrNull, [1, 2]);
    verify(() => from.select('id')).called(1);
    verify(() => filter.order('id', ascending: true)).called(1);
    verify(() => filter.range(0, DriveRepository.drivePageSize - 1)).called(1);
  });

  test('fetchActiveDriveItemIds honors the bounded page offset', () async {
    final client = _MockClient();
    final from = _MockFrom();
    final filter = _MockFilter(() => const []);

    when(() => client.from('v_drive_active_items')).thenAnswer((_) => from);
    when(() => from.select(any())).thenAnswer((_) => filter);
    when(() => filter.order(any(), ascending: any(named: 'ascending')))
        .thenAnswer((_) => filter);
    when(() => filter.range(any(), any())).thenAnswer((_) => filter);

    await DriveRepository(sbClient: client)
        .fetchActiveDriveItemIds(offset: 30);

    verify(() => filter.range(30, 59)).called(1);
  });

  test(
      'fetchFavoriteDriveItems filters by favorite and requests one bounded page',
      () async {
    final client = _MockClient();
    final from = _MockFrom();
    final filter = _MockFilter(_rows);

    when(() => client.from('v_drive_active_items')).thenAnswer((_) => from);
    when(() => from.select(any())).thenAnswer((_) => filter);
    when(() => filter.eq(any(), any())).thenAnswer((_) => filter);
    when(() => filter.order(any(), ascending: any(named: 'ascending')))
        .thenAnswer((_) => filter);
    when(() => filter.range(any(), any())).thenAnswer((_) => filter);

    final result =
        await DriveRepository(sbClient: client).fetchFavoriteDriveItems();

    expect(result.valueOrNull, hasLength(1));
    verify(() => filter.eq('is_favorite', true)).called(1);
    verify(() => filter.order('created_at', ascending: false)).called(1);
    verify(() => filter.order('id', ascending: false)).called(1);
    verify(() => filter.range(0, DriveRepository.drivePageSize - 1)).called(1);
  });

  group('fetchDeletedDriveItemsIncremental', () {
    sb.PostgrestList tombstones() => [
          {
            'id': 7,
            'name': 'uploads/5/deleted.jpg',
            'metadata': {'thumbnail': 'uploads/5/deleted-thumb.jpg'},
            'updated_at': '2026-02-01T00:00:00.000Z',
            'deleted_at': '2026-02-01T00:00:00.000Z',
          },
        ];

    ({_MockFrom from, _MockFilter filter}) stubTombstoneQuery(
        _MockClient client) {
      final from = _MockFrom();
      final filter = _MockFilter(tombstones);

      when(() => client.from('v_drive_deleted_items')).thenAnswer((_) => from);
      when(() => from.select(any())).thenAnswer((_) => filter);
      when(() => filter.gte(any(), any())).thenAnswer((_) => filter);
      when(() => filter.order(any(), ascending: any(named: 'ascending')))
          .thenAnswer((_) => filter);
      when(() => filter.range(any(), any())).thenAnswer((_) => filter);

      return (from: from, filter: filter);
    }

    test(
        'queries only v_drive_deleted_items from the shared checkpoint and maps '
        'the storage keys', () async {
      const checkpoint = '2026-01-31T00:00:00.000Z';
      await CacheService.saveCheckpoint(CacheService.kDriveItems, checkpoint);

      final client = _MockClient();
      final query = stubTombstoneQuery(client);

      final result = await DriveRepository(sbClient: client)
          .fetchDeletedDriveItemsIncremental();

      final tombstone = result.valueOrNull!.single;
      expect(tombstone.id, 7);
      expect(tombstone.content, 'uploads/5/deleted.jpg');
      expect(tombstone.contentThumb, 'uploads/5/deleted-thumb.jpg');
      expect(tombstone.updatedAt, '2026-02-01T00:00:00.000Z');
      expect(tombstone.deletedAt, '2026-02-01T00:00:00.000Z');

      verifyNever(() => client.from('v_drive_active_items'));
      verify(() => query.filter.gte('updated_at', checkpoint)).called(1);
      verify(() => query.filter.order('updated_at', ascending: true)).called(1);
      verify(() => query.filter.order('id', ascending: true)).called(1);
      verify(() => query.filter.range(0, DriveRepository.drivePageSize - 1))
          .called(1);
      // Read-only: the shared checkpoint is neither advanced nor cleared.
      expect(await CacheService.getCheckpoint(CacheService.kDriveItems),
          checkpoint);
    });

    test('selects only the tombstone fields and honors limit/offset', () async {
      await CacheService.saveCheckpoint(
          CacheService.kDriveItems, '2026-01-31T00:00:00.000Z');

      final client = _MockClient();
      final query = stubTombstoneQuery(client);

      await DriveRepository(sbClient: client)
          .fetchDeletedDriveItemsIncremental(limit: 5, offset: 10);

      verify(() => query.from
          .select('id, name, metadata, updated_at, deleted_at')).called(1);
      verify(() => query.filter.range(10, 14)).called(1);
    });

    test('returns an empty page without querying when the checkpoint is null',
        () async {
      final client = _MockClient();

      final result = await DriveRepository(sbClient: client)
          .fetchDeletedDriveItemsIncremental();

      expect(result.valueOrNull, isEmpty);
      verifyNever(() => client.from(any()));
    });

    test('returns an empty page without querying for the EMPTY checkpoint',
        () async {
      await CacheService.saveCheckpoint(
          CacheService.kDriveItems, CacheService.kCheckpointEmpty);

      final client = _MockClient();

      final result = await DriveRepository(sbClient: client)
          .fetchDeletedDriveItemsIncremental();

      expect(result.valueOrNull, isEmpty);
      verifyNever(() => client.from(any()));
    });

    test('returns an error without querying for a malformed checkpoint',
        () async {
      const malformed = 'not-a-timestamp';
      await CacheService.saveCheckpoint(CacheService.kDriveItems, malformed);

      final client = _MockClient();

      final result = await DriveRepository(sbClient: client)
          .fetchDeletedDriveItemsIncremental();

      expect(result, isA<GenericError<List<DriveItemTombstone>>>());
      verifyNever(() => client.from(any()));
      expect(await CacheService.getCheckpoint(CacheService.kDriveItems),
          malformed);
    });
  });

  test('fetchChangeProbe surfaces a repository error instead of falling back',
      () async {
    final client = _MockClient();
    when(() => client.rpc('drive_change_probe')).thenThrow(
      const sb.PostgrestException(
        message: 'Could not find the function public.drive_change_probe',
        code: 'PGRST202',
      ),
    );

    final result = await DriveRepository(sbClient: client).fetchChangeProbe();

    expect(result, isA<GenericError<DriveChangeProbe>>());
    verifyNever(() => client.from(any()));
  });

  test(
      'fetchFavoriteChangeProbe surfaces a repository error instead of falling '
      'back', () async {
    final client = _MockClient();
    when(() => client.rpc('favorites_change_probe')).thenThrow(
      const sb.PostgrestException(
        message: 'Could not find the function public.favorites_change_probe',
        code: 'PGRST202',
      ),
    );

    final result =
        await DriveRepository(sbClient: client).fetchFavoriteChangeProbe();

    expect(result, isA<GenericError<DriveChangeProbe>>());
    verifyNever(() => client.from(any()));
  });
}
