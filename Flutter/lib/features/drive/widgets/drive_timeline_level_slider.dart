import 'package:google_fonts/google_fonts.dart';
import 'package:material_ui/material_ui.dart';

import 'package:justus/all_imports.dart';

class DriveTimelineLevelSlider extends StatelessWidget {
  static const List<DriveTimelineLevel> levels = <DriveTimelineLevel>[
    DriveTimelineLevel.months,
    DriveTimelineLevel.days,
    DriveTimelineLevel.photos,
  ];

  static const double height = 60;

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
        return Opacity(
          opacity: enabled ? 1 : 0.5,
          child: Container(
            height: height,
            padding: const EdgeInsets.all(4),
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
              children: [
                for (final level in levels)
                  Expanded(
                    child: Semantics(
                      key: optionKeyFor(level),
                      button: true,
                      selected: level == selectedLevel,
                      enabled: enabled,
                      label: _labelFor(context, level),
                      excludeSemantics: true,
                      onTap: enabled && level != selectedLevel
                          ? () => onLevelSelected(level)
                          : null,
                      child: Material(
                        color: Colors.transparent,
                        child: InkWell(
                          onTap: enabled && level != selectedLevel
                              ? () => onLevelSelected(level)
                              : null,
                          borderRadius: BorderRadius.circular(AppRadius.pill),
                          child: Container(
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: level == selectedLevel
                                  ? palette.primary
                                  : Colors.transparent,
                              borderRadius:
                                  BorderRadius.circular(AppRadius.pill),
                            ),
                            child: Text(
                              _labelFor(context, level),
                              style: GoogleFonts.plusJakartaSans(
                                color: level == selectedLevel
                                    ? palette.onPrimary
                                    : palette.contentSecondary,
                                fontSize: 13,
                                fontWeight: level == selectedLevel
                                    ? FontWeight.bold
                                    : FontWeight.w600,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}
