import 'package:flutter/widgets.dart';

import 'package:justus/all_imports.dart';

/// Loads the cached active game question (re-resolving option labels for the
/// current locale) and evaluates the game-activity change gate.
class GameCacheLoader {
  GameCacheLoader({required this._repo});

  final GameRepository _repo;

  Future<GameNewQuestionResponse?> loadQuestion(int? uid) async {
    final cached = await StorageService.getCachedGameQuestion();
    if (cached == null || uid == null) return cached;

    final locale = await LanguageHelper.currentLocaleCode();
    final myName = await StorageService.getUsername();
    final partnershipData = await _repo.getActivePartnership();
    final loc = await AppLocalizations.delegate.load(Locale(locale));
    final partnerName = partnershipData?['partner_display_name'] as String?;

    String name(int userId) => resolvePlayerName(
          userId: userId,
          currentUserId: uid,
          myName: myName,
          partnerName: partnerName,
          youFallback: loc.common_youTitle,
          partnerFallback: loc.common_partner,
        );

    return cached.copyWith(
      optionA: optionLabelFor(cached.userIdA, loc.game_optionA, name),
      optionB: optionLabelFor(cached.userIdB, loc.game_optionB, name),
    );
  }

  Future<bool> hasChanges() async {
    final uid = await StorageService.getUserId();
    final partnerId = await StorageService.getPartnerId();
    if (uid == null) return false;
    if (partnerId == null) return true;

    final partnershipId = await StorageService.getPartnershipId();
    return _repo.hasNewGameActivity(uid, partnerId, partnershipId);
  }
}
