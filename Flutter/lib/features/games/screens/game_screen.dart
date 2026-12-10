// =============================================================================
// GameScreen - Daily Couple Game with Violet-Punk Design
// =============================================================================

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';

import 'package:justus/all_imports.dart';

class GameScreen extends TabScreen {
  const GameScreen(
      {super.key, required super.tabIndex, required super.tabNotifier});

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
              title: context.loc.appTitle,
              onBack: () => MainShell.of(context)?.switchToTab(0),
              trailing: [_buildNotificationButton()],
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
                      Selector<GameState,
                          (GameNewQuestionResponse?, bool, bool, bool, bool)>(
                        selector: (_, s) => (
                          s.currentQuestion,
                          s.isFetchingQuestion,
                          s.isLoading,
                          s.noQuestionAvailable,
                          s.allQuestionsCompleted,
                        ),
                        builder: (context, _, __) =>
                            _buildDailyGameCard(context.read<GameState>()),
                      ),

                      const SizedBox(height: 32),

                      // Status Section (You vs Partner)
                      Consumer2<GameState, ProfileState>(
                        builder: (context, gs, ps, _) => _buildStatusSection(
                          gs.currentQuestion?.hasAnswered ?? false,
                          gs.currentQuestion?.partnerAnswered ?? false,
                          ps.userProfile,
                          ps.partnerProfile,
                          ps.versionedProfilePicUrl,
                        ),
                      ),

                      const SizedBox(height: 48),

                      // History Section
                      Selector<GameState, (List<GameHistoryItem>, bool)>(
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
                                      style: VpWidgets.googleFont(
                                        color:
                                            context.palette.contentSecondary,
                                        fontSize: 14,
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
                                    status =
                                        context.loc.game_statusWaitingForYou;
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
                                      userImageUrl:
                                          profile.versionedProfilePicUrl,
                                      partnerImageUrl:
                                          profile.partnerProfile?.profilePicUrl,
                                    ),
                                  );
                                }),
                              if (hasMore)
                                Center(
                                  child: TextButton.icon(
                                    onPressed: () => unawaited(context
                                        .read<GameState>()
                                        .loadMoreHistory()),
                                    icon: Icon(Icons.expand_more,
                                        color: context.palette.primary),
                                    label: Text(
                                      context.loc.mood_showMore,
                                      style: VpWidgets.googleFont(
                                        color: context.palette.primary,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          );
                        },
                      ),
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

  Widget _buildNotificationButton() {
    return Selector<GameState, (bool, Duration?)>(
      selector: (_, state) => (state.canRemindPartner, state.reminderRemaining),
      builder: (context, data, _) {
        final (canRemind, remaining) = data;
        final countdown =
            remaining == null ? null : _formatReminderCountdown(remaining);

        return Stack(
          clipBehavior: Clip.none,
          children: [
            Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                color: context.palette.surface,
                shape: BoxShape.circle,
                border: Border.all(
                    color: context.palette.accentPurple.withValues(alpha: 0.2)),
                boxShadow: [
                  BoxShadow(
                      color: context.palette.shadowStrong,
                      blurRadius: 8,
                      offset: const Offset(0, 4)),
                ],
              ),
              child: IconButton(
                tooltip: countdown == null
                    ? context.loc.game_remindPartner
                    : context.loc.game_reminderAvailableIn(countdown),
                onPressed: canRemind
                    ? () => unawaited(context.read<GameState>().remindPartner())
                    : null,
                icon: Icon(
                  Icons.notifications,
                  color: canRemind
                      ? context.palette.contentPrimary
                      : context.palette.contentDisabled,
                  size: 24,
                ),
              ),
            ),
            if (countdown != null)
              Positioned(
                top: -6,
                right: -10,
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: context.palette.accentPurple,
                    borderRadius: BorderRadius.circular(AppRadius.pill),
                    border: Border.all(color: context.palette.canvas, width: 2),
                  ),
                  child: Text(
                    countdown,
                    style: VpWidgets.googleFont(
                      fontSize: 9,
                      fontWeight: FontWeight.w900,
                      color: context.palette.onPrimary,
                    ),
                  ),
                ),
              )
            else if (canRemind)
              Positioned(
                top: 12,
                right: 12,
                child: IgnorePointer(
                  child: Container(
                    width: 10,
                    height: 10,
                    decoration: BoxDecoration(
                      color: context.palette.accentBlue,
                      shape: BoxShape.circle,
                      border:
                          Border.all(color: context.palette.canvas, width: 2),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  String _formatReminderCountdown(Duration remaining) {
    final minutes = remaining.inMinutes.toString().padLeft(2, '0');
    final seconds = (remaining.inSeconds % 60).toString().padLeft(2, '0');
    return '$minutes:$seconds';
  }

  Widget _buildDailyGameCard(GameState state) {
    return VPCard(
      padding: EdgeInsets.zero,
      borderColor: context.palette.accentPurple.withValues(alpha: 0.3),
      shadowColor: context.palette.accentPurple.withValues(alpha: 0.2),
      child: Stack(
        children: [
          Padding(
            padding: const EdgeInsets.all(32),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                  decoration: BoxDecoration(
                    color: context.palette.accentPurple.withValues(alpha: 0.2),
                    borderRadius: BorderRadius.circular(AppRadius.pill),
                    border: Border.all(
                        color: context.palette.accentPurple
                            .withValues(alpha: 0.3)),
                  ),
                  child: Text(
                    context.loc.game_dailyGame,
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 10,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 1.5,
                      color: context.palette.accentPurple,
                    ),
                  ),
                ),
                const SizedBox(height: 24),
                if (state.isFetchingQuestion) ...[
                  CircularProgressIndicator(
                      color: context.palette.accentPurple),
                  const SizedBox(height: 16),
                  Text(
                    context.loc.game_generatingQuestion,
                    textAlign: TextAlign.center,
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                      color: context.palette.contentPrimary,
                    ),
                  ),
                ] else if (state.currentQuestion != null) ...[
                  Text(
                    context.loc.game_questionOfDay,
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 14,
                      fontWeight: FontWeight.bold,
                      color: context.palette.contentTertiary,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    state.currentQuestion!.question,
                    textAlign: TextAlign.center,
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 20,
                      fontWeight: FontWeight.bold,
                      color: context.palette.contentPrimary,
                      height: 1.3,
                    ),
                  ),
                  const SizedBox(height: 32),
                  _buildOptionButton(context, state, 'A',
                      state.currentQuestion!.optionA, context.palette.info),
                  const SizedBox(height: 16),
                  _buildOptionButton(
                      context,
                      state,
                      'B',
                      state.currentQuestion!.optionB,
                      context.palette.accentPurple),
                ] else ...[
                  Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.check_circle,
                            size: 64, color: context.palette.accentGreen),
                        const SizedBox(height: 16),
                        Text(
                          state.allQuestionsCompleted
                              ? context.loc.game_allQuestionsCompleted
                              : state.noQuestionAvailable
                                  ? context.loc.game_noQuestionAvailable
                                  : context.loc.game_allCaughtUp,
                          textAlign: TextAlign.center,
                          style: GoogleFonts.plusJakartaSans(
                              fontSize: 18,
                              fontWeight: FontWeight.bold,
                              color: context.palette.contentSecondary),
                        ),
                        if (!state.allQuestionsCompleted) ...[
                          const SizedBox(height: 8),
                          TextButton(
                            onPressed: () => state.fetchNewQuestion(),
                            child: Text(
                              context.loc.game_tryFetchingAgain,
                              style:
                                  TextStyle(color: context.palette.accentBlue),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildOptionButton(BuildContext context, GameState state,
      String answerCode, String text, Color color) {
    final hasAnswered = state.currentQuestion?.hasAnswered ?? false;
    return SizedBox(
      width: double.infinity,
      child: FilledButton(
        onPressed: (state.isLoading || hasAnswered)
            ? null
            : () => state.submitAnswer(answerCode),
        style: FilledButton.styleFrom(
          backgroundColor: color.withValues(alpha: 0.2),
          foregroundColor: color.withValues(alpha: 0.8),
          disabledBackgroundColor: context.palette.overlay,
          padding: AppButtonStyle.padding,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadius.md),
            side: BorderSide(color: color.withValues(alpha: 0.5)),
          ),
        ),
        child: Text(
          text,
          style: GoogleFonts.plusJakartaSans(
              fontSize: 16,
              fontWeight: FontWeight.bold,
              color: context.palette.contentPrimary),
        ),
      ),
    );
  }

  Widget _buildStatusSection(bool userDone, bool partnerDone, User? userProfile,
      User? partnerProfile, String? userPicUrl) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      children: [
        _buildStatusAvatar(
          name: userProfile?.username ?? context.loc.common_youTitle,
          imageUrl: userPicUrl,
          isDone: userDone,
        ),
        _buildStatusAvatar(
          name: partnerProfile?.username ?? context.loc.common_partner,
          imageUrl: partnerProfile?.profilePicUrl,
          isDone: partnerDone,
        ),
      ],
    );
  }

  Widget _buildStatusAvatar({
    required String name,
    required String? imageUrl,
    required bool isDone,
  }) {
    return VPUserAvatar(
      name: name,
      imageUrl: imageUrl,
      indicator: Container(
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(
          color: context.palette.canvas,
          shape: BoxShape.circle,
        ),
        child: Icon(
          isDone ? Icons.check_circle : Icons.access_time,
          color: isDone
              ? context.palette.accentPurple
              : context.palette.contentDisabled,
          size: 24,
        ),
      ),
    );
  }
}
