import 'package:material_ui/material_ui.dart';

import 'package:justus/all_imports.dart';

class DriveTimelineLevelSlider extends StatelessWidget {
  static const List<DriveTimelineLevel> levels = <DriveTimelineLevel>[
    DriveTimelineLevel.months,
    DriveTimelineLevel.days,
    DriveTimelineLevel.photos,
  ];

  static const double height = 50;

  static const double _dotSize = 10;
  static const double _dotSlotWidth = 40;
  static const double _buttonSize = 44;

  static const ValueKey<String> zoomOutKey =
      ValueKey<String>('timeline-level-zoom-out');
  static const ValueKey<String> zoomInKey =
      ValueKey<String>('timeline-level-zoom-in');

  static ValueKey<String> optionKeyFor(DriveTimelineLevel level) =>
      ValueKey<String>('timeline-level-${level.name}');

  final DriveTimelineController controller;
  final ValueChanged<DriveTimelineLevel> onLevelSelected;
  final bool enabled;

  const DriveTimelineLevelSlider({
    super.key,
    required this.controller,
    required this.onLevelSelected,
    this.enabled = true,
  });

  String _labelFor(BuildContext context, DriveTimelineLevel level) {
    return switch (level) {
      DriveTimelineLevel.months => context.loc.drive_timelineMonths,
      DriveTimelineLevel.days => context.loc.drive_timelineDays,
      DriveTimelineLevel.photos => context.loc.drive_timelinePhotos,
    };
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;

    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) {
        final selectedLevel = controller.level;
        final index = levels.indexOf(selectedLevel);

        return Opacity(
          opacity: enabled ? 1 : 0.5,
          child: Container(
            height: height,
            padding: const EdgeInsets.symmetric(horizontal: 4),
            decoration: BoxDecoration(
              color: palette.surfaceElevated,
              borderRadius: BorderRadius.circular(AppRadius.pill),
              border: Border.all(color: palette.border),
              boxShadow: [
                BoxShadow(
                  color: palette.shadowStrong,
                  blurRadius: 20,
                  offset: const Offset(0, 8),
                ),
              ],
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _ZoomButton(
                  buttonKey: zoomOutKey,
                  icon: Icons.remove,
                  label: context.loc.drive_timelineZoomOut,
                  enabled: enabled && index > 0,
                  color: palette.contentSecondary,
                  disabledColor: palette.contentDisabled,
                  onTap: () => onLevelSelected(levels[index - 1]),
                ),
                for (final level in levels)
                  _LevelDot(
                    level: level,
                    selected: level == selectedLevel,
                    enabled: enabled,
                    label: _labelFor(context, level),
                    palette: palette,
                    onTap: () => onLevelSelected(level),
                  ),
                _ZoomButton(
                  buttonKey: zoomInKey,
                  icon: Icons.add,
                  label: context.loc.drive_timelineZoomIn,
                  enabled: enabled && index < levels.length - 1,
                  color: palette.contentSecondary,
                  disabledColor: palette.contentDisabled,
                  onTap: () => onLevelSelected(levels[index + 1]),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _ZoomButton extends StatelessWidget {
  final ValueKey<String> buttonKey;
  final IconData icon;
  final String label;
  final bool enabled;
  final Color color;
  final Color disabledColor;
  final VoidCallback onTap;

  const _ZoomButton({
    required this.buttonKey,
    required this.icon,
    required this.label,
    required this.enabled,
    required this.color,
    required this.disabledColor,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: DriveTimelineLevelSlider._buttonSize,
      height: DriveTimelineLevelSlider._buttonSize,
      child: IconButton(
        key: buttonKey,
        onPressed: enabled ? onTap : null,
        icon: Icon(icon),
        iconSize: 18,
        color: color,
        disabledColor: disabledColor,
        padding: EdgeInsets.zero,
        constraints: const BoxConstraints.tightFor(
          width: DriveTimelineLevelSlider._buttonSize,
          height: DriveTimelineLevelSlider._buttonSize,
        ),
        tooltip: label,
      ),
    );
  }
}

class _LevelDot extends StatelessWidget {
  final DriveTimelineLevel level;
  final bool selected;
  final bool enabled;
  final String label;
  final AppPalette palette;
  final VoidCallback onTap;

  const _LevelDot({
    required this.level,
    required this.selected,
    required this.enabled,
    required this.label,
    required this.palette,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final active = enabled && !selected;
    return SizedBox(
      width: DriveTimelineLevelSlider._dotSlotWidth,
      height: DriveTimelineLevelSlider.height,
      child: Semantics(
        key: DriveTimelineLevelSlider.optionKeyFor(level),
        button: true,
        selected: selected,
        enabled: enabled,
        label: label,
        onTap: active ? onTap : null,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: active ? onTap : null,
          child: Center(
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 150),
              curve: Curves.easeOut,
              width: selected
                  ? DriveTimelineLevelSlider._dotSize
                  : DriveTimelineLevelSlider._dotSize - 2,
              height: selected
                  ? DriveTimelineLevelSlider._dotSize
                  : DriveTimelineLevelSlider._dotSize - 2,
              decoration: BoxDecoration(
                color: selected
                    ? palette.primary
                    : palette.primary.withValues(alpha: 0.28),
                shape: BoxShape.circle,
                boxShadow: selected
                    ? [
                        BoxShadow(
                          color: palette.primary.withValues(alpha: 0.45),
                          blurRadius: 8,
                        ),
                      ]
                    : null,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
