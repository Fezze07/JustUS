// =============================================================================
// JustUS App - Drive Models
// =============================================================================

/// Result of the single-round-trip revalidation probe
/// (`public.drive_change_probe()`).
///
/// [maxUpdatedAt] detects inserts/updates since the client checkpoint;
/// [itemCount] detects server-side deletions, which the `updated_at > checkpoint`
/// cursor cannot see. Both signals are needed before the drive list can be
/// served from cache.
class DriveChangeProbe {
  final String? maxUpdatedAt;
  final int? itemCount;

  const DriveChangeProbe({this.maxUpdatedAt, this.itemCount});
}

/// Newest-first ordering shared by the drive and favorites lists: `created_at`
/// descending, then `id` descending as a deterministic tie-breaker.
int compareDriveItems(DriveItem a, DriveItem b) {
  final byCreated = b.createdAt.compareTo(a.createdAt);
  return byCreated != 0 ? byCreated : b.id.compareTo(a.id);
}

/// A soft-deleted Drive item from `v_drive_deleted_items`, carrying only what
/// tombstone reconciliation needs: the ID, the original and thumbnail R2 keys,
/// and the update/deletion timestamps.
class DriveItemTombstone {
  final int id;

  /// Original R2 storage key (`name`).
  final String? content;

  /// Thumbnail R2 key derived from `metadata.thumbnail`, when present.
  final String? contentThumb;
  final String updatedAt;
  final String? deletedAt;

  const DriveItemTombstone({
    required this.id,
    this.content,
    this.contentThumb,
    this.updatedAt = '',
    this.deletedAt,
  });

  factory DriveItemTombstone.fromJson(Map<String, dynamic> json) {
    final metadata = json['metadata'];
    final thumb = metadata is Map ? metadata['thumbnail']?.toString() : null;
    final content = (json['name'] as String?)?.trim();

    return DriveItemTombstone(
      id: (json['id'] as num?)?.toInt() ?? 0,
      content: content == null || content.isEmpty ? null : content,
      contentThumb: thumb == null || thumb.isEmpty ? null : thumb,
      updatedAt: (json['updated_at'] as String?) ?? '',
      deletedAt: json['deleted_at'] as String?,
    );
  }
}

class DriveItem {
  final int id;
  final String type;

  /// filename / storage key
  final String content;

  /// The name the user uploaded the file under, when the backend recorded it.
  final String? originalName;
  final Map<String, String>? metadata;

  /// Aggregated emoji reactions from v_drive_active_items (list of emoji chars)
  final List<String> reactions;
  final String createdAt;
  final String updatedAt;
  final int isFavorite; // 0 or 1
  final int? partnershipId;

  DriveItem({
    required this.id,
    required this.type,
    required this.content,
    this.originalName,
    this.metadata,
    this.reactions = const [],
    required this.createdAt,
    required this.updatedAt,
    required this.isFavorite,
    this.partnershipId,
  });

  factory DriveItem.fromJson(Map<String, dynamic> json) {
    // reactions from v_drive_active_items come as jsonb array of emoji_char strings
    List<String> parsedReactions = [];
    if (json['reactions'] != null) {
      final raw = json['reactions'];
      if (raw is List) {
        parsedReactions = raw.map((e) {
          if (e is String) return e;
          if (e is Map) return e['emoji_char']?.toString() ?? e.toString();

          return e.toString();
        }).toList();
      }
    }

    final originalName = (json['original_name'] as String?)?.trim();

    return DriveItem(
      id: (json['id'] as num?)?.toInt() ?? 0,
      type: (json['type'] as String?) ?? '',
      content:
          ((json['name'] ?? json['filename'] ?? json['content']) as String?) ??
              '',
      originalName:
          originalName == null || originalName.isEmpty ? null : originalName,
      metadata: json['metadata'] != null
          ? Map<String, dynamic>.from(json['metadata'] as Map)
              .map((key, value) => MapEntry(key, value.toString()))
          : null,
      reactions: parsedReactions,
      createdAt: (json['created_at'] as String?) ?? '',
      updatedAt: (json['updated_at'] as String?) ?? '',
      isFavorite: json['is_favorite'] is bool
          ? (json['is_favorite'] as bool ? 1 : 0)
          : ((json['is_favorite'] as num?)?.toInt() ?? 0),
      partnershipId: (json['partnership_id'] as num?)?.toInt(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'type': type,
      'content': content,
      'original_name': originalName,
      'metadata': metadata,
      'reactions': reactions,
      'created_at': createdAt,
      'updated_at': updatedAt,
      'is_favorite': isFavorite,
      if (partnershipId != null) 'partnership_id': partnershipId,
    };
  }

  /// Grid-display R2 key of the generated thumbnail, or `null` when the item
  /// has none (the grid shows a placeholder instead of the full-size object).
  String? get contentThumb {
    final thumb = metadata?['thumbnail'];
    return (thumb != null && thumb.isNotEmpty) ? thumb : null;
  }

  /// Filename to export or display: the uploaded name, with the stored
  /// object's extension. Compression can change the container
  /// (`.mov` -> `.mp4`, `.png` -> `.jpg`), and the storage key follows the
  /// bytes actually saved.
  String get fileName {
    final stored = content.split('/').last;
    final storedDot = stored.lastIndexOf('.');
    final extension = storedDot > 0 ? stored.substring(storedDot) : '';
    final original = originalName?.trim();
    final name = (original != null && original.isNotEmpty) ? original : stored;
    if (extension.isEmpty) return name;
    final dot = name.lastIndexOf('.');
    return '${dot > 0 ? name.substring(0, dot) : name}$extension';
  }

  DriveItem copyWith({
    int? id,
    String? type,
    String? content,
    String? originalName,
    Map<String, String>? metadata,
    List<String>? reactions,
    String? createdAt,
    String? updatedAt,
    int? isFavorite,
    int? partnershipId,
  }) {
    return DriveItem(
      id: id ?? this.id,
      type: type ?? this.type,
      content: content ?? this.content,
      originalName: originalName ?? this.originalName,
      metadata: metadata ?? this.metadata,
      reactions: reactions ?? this.reactions,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      isFavorite: isFavorite ?? this.isFavorite,
      partnershipId: partnershipId ?? this.partnershipId,
    );
  }
}
