import 'package:material_ui/material_ui.dart';
import 'package:pdfx/pdfx.dart';
import 'package:video_player/video_player.dart';

import 'package:justus/all_imports.dart';

class DriveItemErrorView extends StatelessWidget {
  const DriveItemErrorView({super.key, required this.title, this.message});

  final String title;
  final String? message;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Icon(Icons.error_outline, size: 80, color: context.palette.danger),
        const SizedBox(height: AppSpacing.md),
        Text(
          title,
          style: AppTypography.body.copyWith(
            color: context.palette.contentPrimary,
          ),
        ),
        if (message != null)
          Padding(
            padding: const EdgeInsets.all(AppSpacing.md),
            child: Text(
              message!,
              style: AppTypography.label.copyWith(
                color: context.palette.neutralText,
              ),
              textAlign: TextAlign.center,
            ),
          ),
      ],
    );
  }
}

class DriveImageContent extends StatelessWidget {
  const DriveImageContent({super.key, required this.url});

  final String url;

  @override
  Widget build(BuildContext context) {
    return InteractiveViewer(
      child: ProtectedNetworkImage(url: url, fit: BoxFit.contain),
    );
  }
}

class DriveVideoContent extends StatelessWidget {
  const DriveVideoContent({
    super.key,
    required this.controller,
    required this.hasError,
    required this.errorMessage,
    required this.onToggle,
  });

  final VideoPlayerController? controller;
  final bool hasError;
  final String? errorMessage;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    if (hasError) {
      return DriveItemErrorView(
        title: context.loc.drive_videoError,
        message: errorMessage,
      );
    }
    final active = controller;
    if (active != null && active.value.isInitialized) {
      return Semantics(
        button: true,
        label: active.value.isPlaying
            ? context.loc.drive_pauseTooltip
            : context.loc.drive_playTooltip,
        child: GestureDetector(
          onTap: onToggle,
          child: Stack(
            alignment: Alignment.center,
            children: [
              AspectRatio(
                aspectRatio: active.value.aspectRatio,
                child: VideoPlayer(active),
              ),
              if (!active.value.isPlaying)
                Icon(
                  Icons.play_circle,
                  size: 80,
                  color: context.palette.contentSecondary,
                ),
            ],
          ),
        ),
      );
    }

    return const CircularProgressIndicator();
  }
}

class DriveAudioContent extends StatelessWidget {
  const DriveAudioContent({
    super.key,
    required this.item,
    required this.hasError,
    required this.errorMessage,
    required this.isPlaying,
    required this.duration,
    required this.position,
    required this.onToggle,
    required this.onSeekSeconds,
  });

  final DriveItem item;
  final bool hasError;
  final String? errorMessage;
  final bool isPlaying;
  final Duration duration;
  final Duration position;
  final VoidCallback onToggle;
  final ValueChanged<int> onSeekSeconds;

  @override
  Widget build(BuildContext context) {
    if (hasError) {
      return DriveItemErrorView(
        title: context.loc.drive_audioError,
        message: errorMessage,
      );
    }

    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Icon(Icons.audiotrack, size: 80, color: context.palette.contentPrimary),
        const SizedBox(height: AppSpacing.lg),
        Text(
          item.metadata?['filename'] ?? context.loc.common_audio,
          style: AppTypography.bodyLarge.copyWith(
            color: context.palette.contentPrimary,
          ),
        ),
        const SizedBox(height: AppSpacing.xl),
        Semantics(
          button: true,
          label: isPlaying
              ? context.loc.drive_pauseTooltip
              : context.loc.drive_playTooltip,
          child: IconButton(
            iconSize: 64,
            tooltip: isPlaying
                ? context.loc.drive_pauseTooltip
                : context.loc.drive_playTooltip,
            icon: Icon(
              isPlaying ? Icons.pause_circle_filled : Icons.play_circle_filled,
              color: context.palette.contentPrimary,
            ),
            onPressed: onToggle,
          ),
        ),
        if (duration.inSeconds > 0)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 40),
            child: Column(
              children: [
                Slider(
                  value: position.inSeconds.toDouble().clamp(
                    0,
                    duration.inSeconds.toDouble(),
                  ),
                  max: duration.inSeconds.toDouble(),
                  onChanged: (v) => onSeekSeconds(v.toInt()),
                ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      _formatDuration(position),
                      style: AppTypography.body.copyWith(
                        color: context.palette.neutralText,
                      ),
                    ),
                    Text(
                      _formatDuration(duration),
                      style: AppTypography.body.copyWith(
                        color: context.palette.neutralText,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class DrivePdfContent extends StatelessWidget {
  const DrivePdfContent({
    super.key,
    required this.controller,
    required this.hasError,
    required this.errorMessage,
  });

  final PdfController? controller;
  final bool hasError;
  final String? errorMessage;

  @override
  Widget build(BuildContext context) {
    if (hasError) {
      return DriveItemErrorView(
        title: context.loc.drive_pdfError,
        message: errorMessage,
      );
    }
    final active = controller;
    if (active == null) {
      return const CircularProgressIndicator();
    }

    return PdfView(
      controller: active,
      builders: PdfViewBuilders<DefaultBuilderOptions>(
        options: const DefaultBuilderOptions(),
        documentLoaderBuilder: (_) =>
            const Center(child: CircularProgressIndicator()),
        pageLoaderBuilder: (_) =>
            const Center(child: CircularProgressIndicator()),
        errorBuilder: (_, _) => DriveItemErrorView(
          title: context.loc.drive_pdfInvalid,
          message: errorMessage,
        ),
      ),
    );
  }
}

class DriveFallbackContent extends StatelessWidget {
  const DriveFallbackContent({super.key, required this.item});

  final DriveItem item;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Icon(
          Icons.insert_drive_file,
          size: 100,
          color: context.palette.contentPrimary,
        ),
        const SizedBox(height: AppSpacing.md),
        Text(
          item.metadata?['filename'] ?? context.loc.common_file,
          style: AppTypography.bodyLarge.copyWith(
            color: context.palette.contentPrimary,
          ),
        ),
      ],
    );
  }
}

String _formatDuration(Duration d) {
  final min = d.inMinutes;
  final sec = d.inSeconds % 60;

  return '${min.toString().padLeft(2, '0')}:${sec.toString().padLeft(2, '0')}';
}
