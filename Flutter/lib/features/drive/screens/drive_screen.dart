// =============================================================================
// DriveScreen - "Our Memories" Gallery with Violet-Punk Design
// =============================================================================

import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import 'package:justus/all_imports.dart';

class DriveScreen extends TabScreen {
  const DriveScreen({
    super.key,
    required super.tabIndex,
    required super.tabNotifier,
  });

  @override
  State<DriveScreen> createState() => DriveScreenState();
}

class DriveScreenState extends State<DriveScreen>
    with TabScreenMixin, StateMessageListener<DriveState, DriveScreen> {
  final DriveTimelineController timelineController = DriveTimelineController();
  final ScrollController timelineScrollController = ScrollController();
  late final DriveTimelineScreenCoordinator _timeline;

  @override
  void initState() {
    super.initState();
    _timeline = DriveTimelineScreenCoordinator(
      driveState: context.read<DriveState>(),
      timelineController: timelineController,
      scrollController: timelineScrollController,
      isMounted: () => mounted,
      onStateChanged: () {
        if (mounted) setState(() {});
      },
    )..init();
  }

  @override
  void dispose() {
    _timeline.dispose();
    super.dispose();
  }

  @override
  DriveState get messageSource => context.read<DriveState>();

  @override
  Future<void> loadData({bool force = false}) async {
    if (force) {
      await CacheService.clearCheckpoints([CacheService.kDriveItems]);
    }

    if (!mounted) return;

    await context.read<DriveState>().initialLoad();
  }

  Future<void> _pickFile() async {
    final realtime = context.read<RealtimeSyncService>();
    XFile? file;
    realtime.beginExternalActivity();
    try {
      file = await MediaPickerService.showPickerSheet(context);
    } finally {
      realtime.endExternalActivity();
    }
    if (file == null || !mounted) return;

    final mimeType = file.mimeType ?? MediaService.inferMimeFromPath(file.path);
    if (mimeType == null || !mimeType.startsWith('image/')) {
      await _uploadFile(file);
      return;
    }

    // Let the user frame the photo before it is uploaded to the drive.
    final croppedPath = await PhotoCropScreen.show(
      context,
      file.path,
      avatarGuide: false,
      outputSize: 2048,
    );
    if (croppedPath == null || !mounted) return;

    try {
      await _uploadFile(XFile(croppedPath));
    } finally {
      await CompressionService.deleteGenerated(
        File(croppedPath),
        File(file.path),
      );
    }
  }

  Future<void> _uploadFile(XFile file) async {
    if (!mounted) return;
    final mimeType = file.mimeType ?? MediaService.inferMimeFromPath(file.path);
    // Use new R2-based upload: compress → signed URL → R2 → Supabase metadata.
    // DriveState rejects unsupported MIME types and owns the message.
    await context.read<DriveState>().addFileItemR2(
      filePath: file.path,
      mimeType: mimeType,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Stack(
        children: [
          SafeArea(
            child: RefreshIndicator(
              onRefresh: () => loadData(force: true),
              color: context.palette.primary,
              backgroundColor: context.palette.canvas,
              child: DriveTimelinePinchDetector(
                onZoomIn: _timeline.handlePinchZoomIn,
                onZoomOut: _timeline.handlePinchZoomOut,
                child: NotificationListener<ScrollNotification>(
                  onNotification: _timeline.handleScrollNotification,
                  child: CustomScrollView(
                    key: _timeline.viewportKey,
                    controller: timelineScrollController,
                    physics: const AlwaysScrollableScrollPhysics(),
                    slivers: [
                      SliverToBoxAdapter(
                        child: VPHeader(
                          title: context.loc.drive_title,
                          onBack: () => MainShell.of(context)?.switchToTab(0),
                        ),
                      ),
                      SliverToBoxAdapter(
                        child: DriveFilterBar(
                          selected: _timeline.filter,
                          onSelected: _timeline.selectFilter,
                        ),
                      ),
                      DriveTimelineContentSliver(
                        filter: _timeline.filter,
                        timelineController: timelineController,
                        contextManager: _timeline.contextManager,
                        onOpenItem: _openItem,
                      ),
                      DriveTimelinePaginationSliver(
                        listener: _timeline.paginationListener,
                      ),
                      const SliverToBoxAdapter(child: SizedBox(height: 160)),
                    ],
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
                child: Center(
                  child: DriveTimelineLevelSlider(
                    controller: timelineController,
                    enabled: !_timeline.timelineTransitionBlocked,
                    onLevelSelected: _timeline.handleLevelSelected,
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            // Keep clear of the floating nav, which is lifted by the inset.
            bottom:
                24 +
                MediaQuery.paddingOf(context).bottom +
                DriveTimelineLevelSlider.height +
                16,
            right: 24,
            child: DriveUploadFab(onTap: _pickFile),
          ),
          const DriveUploadProgressBanner(),
        ],
      ),
    );
  }

  void _openItem(DriveItem item) {
    context.read<DriveState>().loadSingleItem(item.id);
    unawaited(
      Navigator.pushNamed(context, AppRoutes.driveItem, arguments: item.id),
    );
  }
}
