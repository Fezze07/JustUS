import 'package:material_ui/material_ui.dart';

import 'package:justus/all_imports.dart';

class GameDailyCard extends StatelessWidget {
  final GameNewQuestionResponse? question;
  final bool isFetchingQuestion;
  final bool isLoading;
  final bool noQuestionAvailable;
  final bool allQuestionsCompleted;
  final VoidCallback onFetchNewQuestion;
  final ValueChanged<String> onSubmitAnswer;

  const GameDailyCard({
    super.key,
    required this.question,
    required this.isFetchingQuestion,
    required this.isLoading,
    required this.noQuestionAvailable,
    required this.allQuestionsCompleted,
    required this.onFetchNewQuestion,
    required this.onSubmitAnswer,
  });

  @override
  Widget build(BuildContext context) {
    return VPCard(
      padding: EdgeInsets.zero,
      borderColor: context.palette.accentPurple.withValues(alpha: 0.3),
      showShadow: false,
      child: Stack(
        children: [
          Padding(
            padding: const EdgeInsets.all(32),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (isFetchingQuestion) ...[
                  CircularProgressIndicator(
                    color: context.palette.accentPurple,
                  ),
                  const SizedBox(height: 16),
                  Text(
                    context.loc.game_generatingQuestion,
                    textAlign: TextAlign.center,
                    style: AppTypography.heading.copyWith(
                      fontWeight: FontWeight.bold,
                      color: context.palette.contentPrimary,
                    ),
                  ),
                ] else if (question != null) ...[
                  Text(
                    question!.question,
                    textAlign: TextAlign.center,
                    style: AppTypography.heading.copyWith(
                      fontWeight: FontWeight.bold,
                      color: context.palette.contentPrimary,
                      height: 1.3,
                    ),
                  ),
                  const SizedBox(height: 32),
                  GameOptionButton(
                    answerCode: 'A',
                    text: question!.optionA,
                    color: context.palette.info,
                    disabled: isLoading || question!.hasAnswered,
                    onPressed: onSubmitAnswer,
                  ),
                  const SizedBox(height: 16),
                  GameOptionButton(
                    answerCode: 'B',
                    text: question!.optionB,
                    color: context.palette.accentPurple,
                    disabled: isLoading || question!.hasAnswered,
                    onPressed: onSubmitAnswer,
                  ),
                ] else ...[
                  Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.check_circle,
                          size: 64,
                          color: context.palette.accentGreen,
                        ),
                        const SizedBox(height: 16),
                        Text(
                          allQuestionsCompleted
                              ? context.loc.game_allQuestionsCompleted
                              : noQuestionAvailable
                              ? context.loc.game_noQuestionAvailable
                              : context.loc.game_allCaughtUp,
                          textAlign: TextAlign.center,
                          style: AppTypography.heading.copyWith(
                            fontWeight: FontWeight.bold,
                            color: context.palette.contentSecondary,
                          ),
                        ),
                        if (!allQuestionsCompleted) ...[
                          const SizedBox(height: 8),
                          TextButton(
                            onPressed: onFetchNewQuestion,
                            child: Text(
                              context.loc.game_tryFetchingAgain,
                              style: AppTypography.body.copyWith(
                                color: context.palette.accentBlue,
                              ),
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
}

class GameOptionButton extends StatelessWidget {
  final String answerCode;
  final String text;
  final Color color;
  final bool disabled;
  final ValueChanged<String> onPressed;

  const GameOptionButton({
    super.key,
    required this.answerCode,
    required this.text,
    required this.color,
    required this.disabled,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      child: FilledButton(
        onPressed: disabled ? null : () => onPressed(answerCode),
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
          style: AppTypography.bodyLarge.copyWith(
            fontWeight: FontWeight.bold,
            color: context.palette.contentPrimary,
          ),
        ),
      ),
    );
  }
}
