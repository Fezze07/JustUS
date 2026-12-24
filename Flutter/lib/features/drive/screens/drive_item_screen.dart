// =============================================================================
// DriveItemScreen - Full screen view of a drive item
// =============================================================================

import 'dart:async';

import 'package:audioplayers/audioplayers.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pdfx/pdfx.dart';
import 'package:provider/provider.dart';
import 'package:video_player/video_player.dart';

import 'package:justus/all_imports.dart';

class DriveItemScreen extends StatefulWidget {
  final int itemId;

  const DriveItemScreen({super.key, required this.itemId});

  @override
  State<DriveItemScreen> createState() => _DriveItemScreenState();
}

class _DriveItemScreenState extends State<DriveItemScreen>
    with StateMessageListener<DriveState, DriveItemScreen> {
  @override
  DriveState get messageSource => context.read<DriveState>();

  // Video handles
  VideoPlayerController? _videoController;

  // Audio handles
  final AudioPlayer _audioPlayer = AudioPlayer();
  String? _audioPath;
  bool _isAudioPlaying = false;
  Duration _audioMsgDuration = Duration.zero;
  Duration _audioMsgPosition = Duration.zero;

  // PDF handles
  PdfController? _pdfController;
  PdfDocument? _pdfDocument;

  // General state
  bool _hasError = false;
  String? _errorMessage;
  final Set<String> _mediaKeys = <String>{};

  @override
  void initState() {
    super.initState();
    unawaited(_initMedia());
  }

  Future<void> _initMedia() async {
    final driveState = context.read<DriveState>();
    final item = driveState.singleItem;

    if (item == null) {
      return;
    }

    if (item.type == 'video') {
      unawaited(_setupVideo(item.content));
      return;
    }

    if (item.type == 'audio') {
      unawaited(_setupAudio(item.content));
      return;
    }

    if (item.type == 'file') {
      unawaited(_setupPdf(item.content));
    }
  }

  Future<void> _setupVideo(String key) async {
    try {
      final cache = MediaCacheService();
      _mediaKeys.add(cache.acquire(key));
      final file = await cache.getFile(key);
      if (!mounted) return;

      final controller = VideoPlayerController.file(file);
      _videoController = controller;
      controller.addListener(() {
        if (mounted) {
          setState(() {});
        }
      });
      await controller.initialize();
      if (mounted) {
        setState(() => _hasError = false);
      }
    } catch (error) {
      AnsiLogger.error('Video Init Error: $error', tag: 'DriveItemScreen');
      if (mounted) {
        setState(() {
          _hasError = true;
          _errorMessage = context.loc.drive_videoError;
        });
      }
    }
  }

  Future<void> _setupAudio(String key) async {
    _audioPlayer.onPlayerStateChanged.listen((state) {
      if (mounted) {
        setState(() => _isAudioPlaying = state == PlayerState.playing);
      }
    });

    _audioPlayer.onDurationChanged.listen((d) {
      if (mounted) {
        setState(() => _audioMsgDuration = d);
      }
    });

    _audioPlayer.onPositionChanged.listen((p) {
      if (mounted) {
        setState(() => _audioMsgPosition = p);
      }
    });

    _audioPlayer.onPlayerComplete.listen((_) {
      if (mounted) {
        setState(() {
          _isAudioPlaying = false;
          _audioMsgPosition = Duration.zero;
        });
      }
    });

    // Attempt to set source immediately
    try {
      final cache = MediaCacheService();
      _mediaKeys.add(cache.acquire(key));
      final file = await cache.getFile(key);
      if (!mounted) return;
      _audioPath = file.path;
      await _audioPlayer.setSourceDeviceFile(file.path);
    } catch (e) {
      AnsiLogger.error('Audio Source Error: $e', tag: 'DriveItemScreen');
      if (mounted) {
        setState(() {
          _hasError = true;
          _errorMessage = context.loc.drive_audioError;
        });
      }
    }
  }

  Future<void> _setupPdf(String key) async {
    final cache = MediaCacheService();
    _mediaKeys.add(cache.acquire(key));
    final String path;
    try {
      path = (await cache.getFile(key)).path;
    } catch (error) {
      AnsiLogger.error('PDF Download Error: $error', tag: 'DriveItemScreen');
      if (mounted) {
        setState(() {
          _hasError = true;
        });
      }
      return;
    }
    if (!mounted) return;

    try {
      final document = await PdfDocument.openFile(path);
      if (!mounted) {
        unawaited(document.close());
        return;
      }
      setState(() {
        _pdfDocument = document;
        _pdfController = PdfController(document: Future.value(document));
      });
    } catch (error) {
      AnsiLogger.error('PDF Open Error: $error', tag: 'DriveItemScreen');
      if (mounted) {
        setState(() {
          _hasError = true;
          _errorMessage = context.loc.drive_pdfInvalid;
        });
      }
    }
  }

  Future<void> _toggleAudio() async {
    final path = _audioPath;
    if (path == null) return; // Source still downloading.
    try {
      if (_isAudioPlaying) {
        await _audioPlayer.pause();
      } else {
        if (_audioPlayer.state == PlayerState.paused ||
            _audioPlayer.state == PlayerState.completed) {
          await _audioPlayer.resume();
        } else {
          await _audioPlayer.play(DeviceFileSource(path));
        }
      }
    } catch (e) {
      AnsiLogger.error('Audio Player Error: $e', tag: 'DriveItemScreen');
    }
  }

  Future<void> _export(DriveItem item) async {
    final driveState = context.read<DriveState>();
    try {
      final saved = await MediaExportService()
          .export(item.content, fileName: item.fileName);
      if (!mounted || !saved) return;
      driveState.setMessage(LanguageHelper.appLoc.drive_exportComplete);
      showPendingMessage();
    } catch (e) {
      AnsiLogger.error('Export Error: $e', tag: 'DriveItemScreen');
      if (!mounted) return;
      driveState.setMessage(LanguageHelper.appLoc.drive_exportFailed);
      showPendingMessage();
    }
  }

  @override
  void dispose() {
    final cache = MediaCacheService();
    for (final key in _mediaKeys) {
      unawaited(cache.release(key));
    }
    unawaited(_videoController?.dispose());
    unawaited(_audioPlayer.dispose());
    _pdfController?.dispose();
    unawaited(_pdfDocument?.close());
    super.dispose();
  }

  void _showReactionPicker() {
    final driveState = context.read<DriveState>();

    unawaited(showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (context) => EmojiPickerSheet(
        title: context.loc.drive_reactTooltip,
        recentEmojis: const ['❤️', '😍', '🔥', '😂', '😮', '👏', '💯', '🥰'],
        onEmojiSelected: (emoji) {
          unawaited(driveState.addReaction(widget.itemId, emoji));

          return true;
        },
      ),
    ));
  }

  void _confirmDelete() {
    unawaited(showDialog(
      context: context,
      builder: (dialogContext) => VPDialog(
        title: dialogContext.loc.drive_deleteTitle,
        content: Text(dialogContext.loc.drive_deleteConfirm),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: Text(dialogContext.loc.common_cancel),
          ),
          FilledButton(
            onPressed: () async {
              final navigator = Navigator.of(dialogContext);
              final deleted =
                  await context.read<DriveState>().deleteItem(widget.itemId);
              if (!mounted) return;
              // Drain the confirmation before popping: `setMessage` delivers on
              // the next frame, so the listener would be gone by then.
              if (deleted) showPendingMessage();
              // The barrier/back can dismiss the dialog while the delete is in
              // flight; only pop the routes that are actually still up.
              if (dialogContext.mounted) navigator.pop(); // Close dialog
              if (deleted && mounted) navigator.pop(); // Leave detail
            },
            child: Text(dialogContext.loc.common_delete),
          ),
        ],
      ),
    ));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: context.palette.backdrop,
      appBar: AppBar(
        backgroundColor: context.palette.backdrop,
        foregroundColor: context.palette.contentPrimary,
        actions: [
          Selector<DriveState, DriveItem?>(
            selector: (_, s) => s.singleItem,
            builder: (context, item, _) {
              if (item == null) return const SizedBox.shrink();
              final isFav = item.isFavorite == 1;
              final driveState = context.read<DriveState>();
              return Row(
                children: [
                  IconButton(
                    tooltip: context.loc.drive_exportTooltip,
                    icon: const Icon(Icons.save_alt),
                    onPressed: () => unawaited(_export(item)),
                  ),
                  IconButton(
                    tooltip: isFav
                        ? context.loc.drive_removeFavoriteTooltip
                        : context.loc.drive_addFavoriteTooltip,
                    icon: Icon(
                      isFav ? Icons.favorite : Icons.favorite_border,
                      color: isFav
                          ? context.palette.danger
                          : context.palette.contentPrimary,
                    ),
                    onPressed: () =>
                        unawaited(driveState.toggleFavorite(widget.itemId)),
                  ),
                  IconButton(
                    tooltip: context.loc.drive_reactTooltip,
                    icon: const Icon(Icons.add_reaction_outlined),
                    onPressed: _showReactionPicker,
                  ),
                  IconButton(
                    tooltip: context.loc.common_delete,
                    icon: const Icon(Icons.delete_outline),
                    onPressed: _confirmDelete,
                  ),
                ],
              );
            },
          ),
        ],
      ),
      body: Selector<DriveState, DriveItem?>(
        selector: (_, s) => s.singleItem,
        builder: (context, item, _) {
          if (item == null) {
            return Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.delete_outline,
                      size: 80, color: context.palette.neutralText),
                  const SizedBox(height: AppSpacing.md),
                  Text(
                    context.loc.drive_deleted,
                    style: AppTypography.body.copyWith(
                      color: context.palette.contentPrimary,
                    ),
                  ),
                ],
              ),
            );
          }

          return Column(
            children: [
              Expanded(
                child: Center(
                  child: _buildContent(item),
                ),
              ),
              if (item.reactions.isNotEmpty)
                SafeArea(
                  top: false,
                  child: Container(
                    padding: const EdgeInsets.all(AppSpacing.md),
                    child: Wrap(
                      spacing: 8,
                      children: item.reactions.map((emoji) {
                        return Chip(label: Text(emoji));
                      }).toList(),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildContent(DriveItem item) {
    switch (item.type) {
      case 'image':
        return InteractiveViewer(
          child: ProtectedNetworkImage(
            url: item.content,
            fit: BoxFit.contain,
          ),
        );

      case 'video':
        if (_hasError) {
          return _buildErrorWidget(context.loc.drive_videoError);
        }
        if (_videoController != null && _videoController!.value.isInitialized) {
          return Semantics(
            button: true,
            label: _videoController!.value.isPlaying
                ? context.loc.drive_pauseTooltip
                : context.loc.drive_playTooltip,
            child: GestureDetector(
              onTap: () {
                if (_videoController!.value.isPlaying) {
                  unawaited(_videoController!.pause());
                } else {
                  unawaited(_videoController!.play());
                }
                setState(() {});
              },
              child: Stack(
                alignment: Alignment.center,
                children: [
                  AspectRatio(
                    aspectRatio: _videoController!.value.aspectRatio,
                    child: VideoPlayer(_videoController!),
                  ),
                  if (!_videoController!.value.isPlaying)
                    Icon(Icons.play_circle,
                        size: 80, color: context.palette.contentSecondary),
                ],
              ),
            ),
          );
        }

        return const CircularProgressIndicator();

      case 'audio':
        if (_hasError) {
          return _buildErrorWidget(context.loc.drive_audioError);
        }

        return Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.audiotrack,
                size: 80, color: context.palette.contentPrimary),
            const SizedBox(height: AppSpacing.lg),
            Text(
              item.metadata?['filename'] ?? context.loc.common_audio,
              style: AppTypography.bodyLarge
                  .copyWith(color: context.palette.contentPrimary),
            ),
            const SizedBox(height: AppSpacing.xl),
            Semantics(
              button: true,
              label: _isAudioPlaying
                  ? context.loc.drive_pauseTooltip
                  : context.loc.drive_playTooltip,
              child: IconButton(
                iconSize: 64,
                tooltip: _isAudioPlaying
                    ? context.loc.drive_pauseTooltip
                    : context.loc.drive_playTooltip,
                icon: Icon(
                  _isAudioPlaying
                      ? Icons.pause_circle_filled
                      : Icons.play_circle_filled,
                  color: context.palette.contentPrimary,
                ),
                onPressed: () => _toggleAudio(),
              ),
            ),
            if (_audioMsgDuration.inSeconds > 0)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 40),
                child: Column(
                  children: [
                    Slider(
                      value: _audioMsgPosition.inSeconds
                          .toDouble()
                          .clamp(0, _audioMsgDuration.inSeconds.toDouble()),
                      max: _audioMsgDuration.inSeconds.toDouble(),
                      onChanged: (v) => unawaited(
                          _audioPlayer.seek(Duration(seconds: v.toInt()))),
                    ),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(_formatDuration(_audioMsgPosition),
                            style: AppTypography.body
                                .copyWith(color: context.palette.neutralText)),
                        Text(_formatDuration(_audioMsgDuration),
                            style: AppTypography.body
                                .copyWith(color: context.palette.neutralText)),
                      ],
                    ),
                  ],
                ),
              ),
          ],
        );

      case 'file':
        if (_hasError) {
          return _buildErrorWidget(context.loc.drive_pdfError);
        }
        if (_pdfController == null) {
          return const CircularProgressIndicator();
        }

        return PdfView(
          controller: _pdfController!,
          builders: PdfViewBuilders<DefaultBuilderOptions>(
            options: const DefaultBuilderOptions(),
            documentLoaderBuilder: (_) =>
                const Center(child: CircularProgressIndicator()),
            pageLoaderBuilder: (_) =>
                const Center(child: CircularProgressIndicator()),
            errorBuilder: (_, _) =>
                _buildErrorWidget(context.loc.drive_pdfInvalid),
          ),
        );

      default:
        return Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.insert_drive_file,
                size: 100, color: context.palette.contentPrimary),
            const SizedBox(height: AppSpacing.md),
            Text(
              item.metadata?['filename'] ?? context.loc.common_file,
              style: AppTypography.bodyLarge
                  .copyWith(color: context.palette.contentPrimary),
            ),
          ],
        );
    }
  }

  Widget _buildErrorWidget(String title) {
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Icon(Icons.error_outline, size: 80, color: context.palette.danger),
        const SizedBox(height: AppSpacing.md),
        Text(title,
            style: AppTypography.body
                .copyWith(color: context.palette.contentPrimary)),
        if (_errorMessage != null)
          Padding(
            padding: const EdgeInsets.all(AppSpacing.md),
            child: Text(_errorMessage!,
                style: AppTypography.label
                    .copyWith(color: context.palette.neutralText),
                textAlign: TextAlign.center),
          ),
      ],
    );
  }

  String _formatDuration(Duration d) {
    final min = d.inMinutes;
    final sec = d.inSeconds % 60;

    return '${min.toString().padLeft(2, '0')}:${sec.toString().padLeft(2, '0')}';
  }
}
