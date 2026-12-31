// =============================================================================
// GameScreen - Daily Couple Game with Violet-Punk Design
// =============================================================================

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:justus/all_imports.dart';

class GameScreen extends TabScreen {
  const GameScreen({
    super.key,
    required super.tabIndex,
    required super.tabNotifier,
  });

  @override
  State<GameScreen> createState() => _GameScreenState();
}

class _GameScreenState extends State<GameScreen>
    with TabScreenMixin, StateMessageListener<GameState, GameScreen> {
  @override
  GameState get messageSource => context.read<GameState>();

  @override
  Future<void> loadData({bool force = false}) async {
    if (force) {
      await CacheService.clearCheckpoints([CacheService.kGameAnswers]);
    }

    if (!mounted) return;

    await context.read<GameState>().init();
  }

  @override
  Widget build(BuildContext context) {
    return VPScaffold(
      showAppBar: false,
      body: SafeArea(
        child: Column(
          children: [
            // Header
            VPHeader(
              title: context.loc.nav_games,
              onBack: () => MainShell.of(context)?.switchToTab(0),
              trailing: const [GameNotificationButton()],
            ),

            // Content
            Expanded(
              child: RefreshIndicator(
                onRefresh: () => loadData(force: true),
                color: context.palette.primary,
                backgroundColor: context.palette.canvas,
                child: SingleChildScrollView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.symmetric(horizontal: 24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const SizedBox(height: 16),

                      // Daily Game Card
                      Selector<
                        GameState,
                        (GameNewQuestionResponse?, bool, bool, bool, bool)
                      >(
                        selector: (_, s) => (
                          s.currentQuestion,
                          s.isFetchingQuestion,
                          s.isLoading,
                          s.noQuestionAvailable,
                          s.allQuestionsCompleted,
                        ),
                        builder: (context, data, _) {
                          final (
                            question,
                            isFetching,
                            isLoading,
                            noQuestionAvailable,
                            allCompleted,
                          ) = data;
                          final state = context.read<GameState>();
                          return GameDailyCard(
                            question: question,
                            isFetchingQuestion: isFetching,
                            isLoading: isLoading,
                            noQuestionAvailable: noQuestionAvailable,
                            allQuestionsCompleted: allCompleted,
                            onFetchNewQuestion: () => state.fetchNewQuestion(),
                            onSubmitAnswer: state.submitAnswer,
                          );
                        },
                      ),

                      const SizedBox(height: 32),

                      // Status Section (You vs Partner)
                      Consumer2<GameState, ProfileState>(
                        builder: (context, gs, ps, _) => GameStatusSection(
                          userDone: gs.currentQuestion?.hasAnswered ?? false,
                          partnerDone:
                              gs.currentQuestion?.partnerAnswered ?? false,
                          userProfile: ps.userProfile,
                          partnerProfile: ps.partnerProfile,
                          userPicUrl: ps.versionedProfilePicUrl,
                        ),
                      ),

                      const SizedBox(height: 48),

                      // History Section
                      _buildHistorySection(context),
                      const SizedBox(height: 32),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHistorySection(BuildContext context) {
    return Selector<GameState, (List<GameHistoryItem>, bool)>(
      selector: (_, s) => (s.history, s.hasMoreHistory),
      builder: (context, historyData, _) {
        final (history, hasMore) = historyData;
        final profile = context.read<ProfileState>();

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            VPSectionHeader(
              title: context.loc.game_historyTitle,
              padding: EdgeInsets.zero,
            ),
            const SizedBox(height: 16),
            if (history.isEmpty)
              Center(
                child: Padding(
                  padding: const EdgeInsets.all(32.0),
                  child: Text(
                    context.loc.game_noMatches,
                    style: AppTypography.body.copyWith(
                      color: context.palette.contentSecondary,
                    ),
                  ),
                ),
              )
            else
              ...history.map((item) {
                String status;
                Color badgeColor;
                IconData icon;

                if (item.isMatched) {
                  status = context.loc.game_statusBothAgreed;
                  badgeColor = context.palette.accentGreen;
                  icon = Icons.check_circle;
                } else if (item.isDisagreed) {
                  status = context.loc.game_statusDisagreed;
                  badgeColor = context.palette.accentPink;
                  icon = Icons.cancel;
                } else if (item.userOption == null &&
                    item.partnerOption != null) {
                  status = context.loc.game_statusWaitingForYou;
                  badgeColor = context.palette.accentBlue;
                  icon = Icons.access_time;
                } else {
                  status = context.loc.game_statusWaiting;
                  badgeColor = context.palette.accentBlue;
                  icon = Icons.access_time;
                }

                return Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: GameHistoryCard(
                    question: item.question,
                    status: status,
                    badgeColor: badgeColor,
                    icon: icon,
                    userImageUrl: profile.versionedProfilePicUrl,
                    partnerImageUrl: profile.partnerProfile?.profilePicUrl,
                  ),
                );
              }),
            if (hasMore)
              Center(
                child: TextButton.icon(
                  onPressed: () =>
                      unawaited(context.read<GameState>().loadMoreHistory()),
                  icon: Icon(Icons.expand_more, color: context.palette.primary),
                  label: Text(
                    context.loc.mood_showMore,
                    style: AppTypography.body.copyWith(
                      color: context.palette.primary,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}
