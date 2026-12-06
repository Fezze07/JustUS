import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:path_provider/path_provider.dart';

import 'package:justus/all_imports.dart';

/// Square profile-photo editor: pan/pinch the image inside a 1:1 crop area,
/// then confirm to write the framed crop to a temporary PNG.
class ProfilePhotoCropScreen extends StatefulWidget {
  const ProfilePhotoCropScreen({super.key, required this.imagePath});

  final String imagePath;

  /// Opens the editor and returns the cropped temp file path, or `null`.
  static Future<String?> show(BuildContext context, String imagePath) {
    return Navigator.of(context).push<String>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => ProfilePhotoCropScreen(imagePath: imagePath),
      ),
    );
  }

  @override
  State<ProfilePhotoCropScreen> createState() => _ProfilePhotoCropScreenState();
}

class _ProfilePhotoCropScreenState extends State<ProfilePhotoCropScreen> {
  static const double _outputSize = 512;

  final GlobalKey _cropKey = GlobalKey();
  final TransformationController _transform = TransformationController();
  bool _imageReady = false;
  bool _saving = false;

  @override
  void dispose() {
    _transform.dispose();
    super.dispose();
  }

  Future<void> _confirm() async {
    if (_saving || !_imageReady) return;
    setState(() => _saving = true);
    try {
      // A tap can land in the same frame the first decoded frame was scheduled;
      // wait for a painted frame before rasterizing the boundary.
      await WidgetsBinding.instance.endOfFrame;
      final boundary =
          _cropKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      // Re-rasterize the framed square at a fixed avatar resolution.
      final image = await boundary.toImage(
          pixelRatio: _outputSize / boundary.size.width);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();

      final dir = await getTemporaryDirectory();
      final file = File(
          '${dir.path}/profile_crop_${DateTime.now().millisecondsSinceEpoch}.png');
      await file.writeAsBytes(data!.buffer.asUint8List(), flush: true);

      if (mounted) Navigator.pop(context, file.path);
    } catch (error) {
      AnsiLogger.error('profile crop failed: $error', tag: 'ProfilePhotoCrop');
      if (!mounted) return;
      setState(() => _saving = false);
      ErrorHandler.showSnackBar(context, context.loc.profile_photoCropFailed);
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return VPScaffold(
      showAppBar: false,
      backgroundColor: palette.canvas,
      body: SafeArea(
        child: Column(
          children: [
            SizedBox(
              height: 56,
              child: Row(
                children: [
                  IconButton(
                    tooltip: context.loc.common_cancel,
                    icon: Icon(Icons.close, color: palette.contentPrimary),
                    onPressed: () => Navigator.pop(context),
                  ),
                  Expanded(
                    child: Text(
                      context.loc.profile_photoCropTitle,
                      textAlign: TextAlign.center,
                      style: VpWidgets.googleFont(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                        color: palette.contentPrimary,
                      ),
                    ),
                  ),
                  const SizedBox(width: 48),
                ],
              ),
            ),
            Expanded(
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 24),
                  child: AspectRatio(
                    aspectRatio: 1,
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        final side = constraints.maxWidth;
                        return Stack(
                          fit: StackFit.expand,
                          children: [
                            RepaintBoundary(
                              key: _cropKey,
                              child: InteractiveViewer(
                                transformationController: _transform,
                                minScale: 1,
                                maxScale: 4,
                                child: SizedBox(
                                  width: side,
                                  height: side,
                                  child: Image.file(
                                    File(widget.imagePath),
                                    fit: BoxFit.cover,
                                    frameBuilder:
                                        (context, child, frame, syncLoaded) {
                                      if (frame == null) {
                                        return const Center(
                                          child: CircularProgressIndicator(),
                                        );
                                      }
                                      if (!_imageReady) {
                                        WidgetsBinding.instance
                                            .addPostFrameCallback((_) {
                                          if (mounted) {
                                            setState(() => _imageReady = true);
                                          }
                                        });
                                      }
                                      return child;
                                    },
                                    errorBuilder: (_, __, ___) => Center(
                                      child: Icon(Icons.broken_image,
                                          color: palette.contentTertiary, size: 48),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            IgnorePointer(
                              child: CustomPaint(
                                painter: _CropGuidePainter(
                                  scrim: palette.scrim,
                                  stroke: palette.contentTertiary,
                                ),
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 16),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: Text(
                context.loc.profile_photoCropHint,
                textAlign: TextAlign.center,
                style: TextStyle(color: palette.contentTertiary, fontSize: 12),
              ),
            ),
            const SizedBox(height: 20),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
              child: Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: _saving ? null : () => Navigator.pop(context),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: palette.contentPrimary,
                        side: BorderSide(color: palette.border),
                      ),
                      child: Text(context.loc.common_cancel),
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: FilledButton(
                      onPressed: _imageReady && !_saving ? _confirm : null,
                      child: _saving
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : Text(context.loc.profile_photoCropConfirm),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Dims the corners outside the circle a profile avatar actually shows.
class _CropGuidePainter extends CustomPainter {
  const _CropGuidePainter({required this.scrim, required this.stroke});

  final Color scrim;
  final Color stroke;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final center = rect.center;
    final radius = size.width / 2;
    final outside = Path.combine(
      PathOperation.difference,
      Path()..addRect(rect),
      Path()..addOval(Rect.fromCircle(center: center, radius: radius)),
    );
    canvas.drawPath(outside, Paint()..color = scrim);
    canvas.drawCircle(
      center,
      radius - 1,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = stroke,
    );
  }

  @override
  bool shouldRepaint(covariant _CropGuidePainter oldDelegate) =>
      oldDelegate.scrim != scrim || oldDelegate.stroke != stroke;
}
