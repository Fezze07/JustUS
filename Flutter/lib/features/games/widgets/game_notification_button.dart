import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:justus/all_imports.dart';

class GameNotificationButton extends StatelessWidget {
  const GameNotificationButton({super.key});

  @override
  Widget build(BuildContext context) {
    return Selector<GameState, (bool, Duration?)>(
      selector: (_, state) => (state.canRemindPartner, state.reminderRemaining),
      builder: (context, data, _) {
        final (canRemind, remaining) = data;
        final countdown = remaining == null
            ? null
            : _formatCountdown(remaining);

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
                  color: context.palette.accentPurple.withValues(alpha: 0.2),
                ),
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
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: context.palette.accentPurple,
                    borderRadius: BorderRadius.circular(AppRadius.pill),
                    border: Border.all(color: context.palette.canvas, width: 2),
                  ),
                  child: Text(
                    countdown,
                    style: AppTypography.caption.copyWith(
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
                      border: Border.all(
                        color: context.palette.canvas,
                        width: 2,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  String _formatCountdown(Duration remaining) {
    final minutes = remaining.inMinutes.toString().padLeft(2, '0');
    final seconds = (remaining.inSeconds % 60).toString().padLeft(2, '0');
    return '$minutes:$seconds';
  }
}
