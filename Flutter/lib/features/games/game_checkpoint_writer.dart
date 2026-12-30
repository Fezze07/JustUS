import 'package:justus/all_imports.dart';

/// Writes the max-timestamp checkpoints for game questions and answers.
class GameCheckpointWriter with CheckpointMixin {
  GameCheckpointWriter({
    required this._repo,
    required this._currentToken,
  });

  final GameRepository _repo;
  final int Function() _currentToken;

  Future<void> saveQuestionCheckpoint({required int epoch, int? token}) async {
    final partnershipId = await StorageService.getPartnershipId();
    if (partnershipId == null) return;

    await saveMaxTimestampCheckpoint(
      checkpointKey: CacheService.kGameQuestions,
      timestamps: [
        await _repo.fetchMaxTimestamp(
          table: 'game_questions',
          field: 'created_at',
          filterColumn: 'partnership_id',
          filterValues: [partnershipId],
        ),
      ],
      epoch: epoch,
      writerToken: token,
      currentToken: token == null ? null : _currentToken(),
    );
  }

  Future<void> saveGameAnswersCheckpoint(
      {required int epoch, int? token}) async {
    final uid = await StorageService.getUserId();
    final partnerId = await StorageService.getPartnerId();
    if (uid == null || partnerId == null) return;

    await saveMaxTimestampCheckpoint(
      checkpointKey: CacheService.kGameAnswers,
      timestamps: [
        await _repo.fetchMaxTimestamp(
          table: 'game_answers',
          field: 'updated_at',
          filterColumn: 'user_id',
          filterValues: [uid, partnerId],
        ),
      ],
      epoch: epoch,
      writerToken: token,
      currentToken: token == null ? null : _currentToken(),
    );
  }
}
