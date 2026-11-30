import 'dart:collection';

import 'package:supabase_flutter/supabase_flutter.dart' as sb;
import 'package:justus/all_imports.dart';

/// Subscription scope for [RealtimeSyncService] and [RealtimeSyncConnection].
enum RealtimeSyncMode {
  unauthenticated,
  unpaired,
  paired,
}

/// Shared identity, dedup, and row-decoding context for the Realtime layer.
///
/// Owns the user/partner/partnership ids (mutated by
/// [RealtimeSyncService.configure]) and the 80-entry FIFO LRU that absorbs
/// Supabase event replays after a resubscribe. Feature handlers read these
/// ids and reuse the static row helpers instead of re-implementing payload
/// decoding.
class RealtimeSyncSession {
  int? userId;
  int? partnerId;
  int? partnershipId;
  bool suppressProcessing = false;
  int configGeneration = 0;

  RealtimeSyncMode get mode {
    if (userId == null) return RealtimeSyncMode.unauthenticated;
    if (partnershipId == null || partnershipId! <= 0) {
      return RealtimeSyncMode.unpaired;
    }
    return RealtimeSyncMode.paired;
  }

  final Queue<String> _recentEventKeys = Queue<String>();
  final Set<String> _recentEventKeySet = <String>{};

  /// Returns `true` if [payload] is new, recording its dedup key. Replayed
  /// events (same table + event type + row identity + commit timestamp) are
  /// dropped.
  ///
  /// `game_answers` has a composite PK (`game_id`, `user_id`) and no `id`
  /// column, so its row identity must be built from both columns; a key based
  /// on `user_id` alone would collide for two answers by the same user inside
  /// one transaction and drop the second event (F-RT6).
  bool markSeen(sb.PostgresChangePayload payload) {
    final row = currentRecord(payload);
    final String id;
    if (payload.table == 'game_answers') {
      id = '${row['game_id'] ?? '-'}:${row['user_id'] ?? '-'}';
    } else {
      id = '${row['id'] ?? row['partnership_id'] ?? row['user_id'] ?? ''}';
    }
    final key = [
      payload.table,
      payload.eventType.name,
      id,
      payload.commitTimestamp.toUtc().toIso8601String(),
    ].join(':');

    if (_recentEventKeySet.contains(key)) {
      AnsiLogger.realtime('_markSeen - DUPLICATE key=$key');
      return false;
    }

    AnsiLogger.realtime('_markSeen - NEW event key=$key');
    _recentEventKeys.addLast(key);
    _recentEventKeySet.add(key);
    const maxTrackedEvents = 80;
    while (_recentEventKeys.length > maxTrackedEvents) {
      _recentEventKeySet.remove(_recentEventKeys.removeFirst());
    }

    return true;
  }

  /// The post-write row if present, else the pre-write row.
  Map<String, dynamic> currentRecord(sb.PostgresChangePayload payload) {
    if (payload.newRecord.isNotEmpty) return payload.newRecord;

    return payload.oldRecord;
  }



  bool isRelevantUserProfile(sb.PostgresChangePayload payload) {
    final profileUserId = rowInt(currentRecord(payload), 'user_id');
    if (profileUserId == null) return false;

    return profileUserId == userId || profileUserId == partnerId;
  }

  bool isRelevantMood(sb.PostgresChangePayload payload) {
    final changedUserId = rowInt(currentRecord(payload), 'user_id');
    if (changedUserId == null) return false;

    return changedUserId == userId || changedUserId == partnerId;
  }

  bool isRelevantPartnership(sb.PostgresChangePayload payload) {
    if (payload.eventType.name == 'delete') {
      final row = currentRecord(payload);
      final pid = rowInt(row, 'id') ?? rowInt(row, 'partnership_id');
      if (partnershipId != null && pid == partnershipId) {
        return true;
      }
      if (partnershipId != null && pid == null) {
        return true;
      }
    }
    final row = currentRecord(payload);
    final ids = <int?>[
      rowInt(row, 'user_id_1'),
      rowInt(row, 'user_id_2'),
      rowInt(row, 'user_id_a'),
      rowInt(row, 'user_id_b'),
    ];

    if (ids.any((id) => id != null && id == userId)) {
      return true;
    }
    if (payload.eventType.name == 'delete' && userId != null) {
      return true;
    }
    return false;
  }

  bool isRelevantMissYou(sb.PostgresChangePayload payload) {
    return isPartnershipRecord(payload);
  }

  bool isPartnershipRecord(sb.PostgresChangePayload payload) {
    final partnershipId = this.partnershipId;
    if (partnershipId == null) return false;

    final eventPartnershipId = rowInt(currentRecord(payload), 'partnership_id');

    if (eventPartnershipId == null) {
      // Sparse DELETE payload: the old tuple contains only the primary key, so
      // the row cannot be attributed to a partnership from the payload itself.
      // Keep processing deletes — the feature state's known-id scoping is the
      // last safety net (an id unknown locally is a no-op for that state).
      return payload.eventType.name == 'delete';
    }

    return eventPartnershipId == partnershipId;
  }

  bool isRelevantGame(sb.PostgresChangePayload payload) {
    final row = currentRecord(payload);
    if (payload.table == 'game_questions') {
      return isPartnershipRecord(payload);
    }

    final rowUserId = rowInt(row, 'user_id');
    if (rowUserId == null) return partnershipId != null;

    return rowUserId == userId || rowUserId == partnerId;
  }

  bool isRelevantDrive(sb.PostgresChangePayload payload) {
    if (payload.table == 'drive_items') {
      return isPartnershipRecord(payload);
    }

    // `drive_item_reactions` rows carry no partnership_id, so scope by the
    // reacting user (own or partner); RLS already restricts delivery to items
    // in the active partnership. Requiring the item to be present in the
    // in-memory list used to DROP reactions on not-yet-loaded items (F-RT8) —
    // the debounced refresh now loads the item and its reaction state.
    final reactionUserId = rowInt(currentRecord(payload), 'user_id');
    if (reactionUserId == null) return partnershipId != null;

    return reactionUserId == userId || reactionUserId == partnerId;
  }
}
