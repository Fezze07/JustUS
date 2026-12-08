import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:material_ui/material_ui.dart';

import 'package:justus/all_imports.dart';

class ProtectedNetworkImage extends StatefulWidget {
  final String url;
  final BoxFit? fit;
  final Widget Function(BuildContext, String)? placeholder;
  final Widget Function(BuildContext, String, dynamic)? errorWidget;
  final double? width;
  final double? height;

  const ProtectedNetworkImage({
    super.key,
    required this.url,
    this.fit,
    this.placeholder,
    this.errorWidget,
    this.width,
    this.height,
  });

  @override
  State<ProtectedNetworkImage> createState() => _ProtectedNetworkImageState();
}

class _ProtectedNetworkImageState extends State<ProtectedNetworkImage> {
  late String _cacheKey;

  @override
  void initState() {
    super.initState();
    _cacheKey = MediaCacheService().acquire(widget.url);
  }

  @override
  void didUpdateWidget(ProtectedNetworkImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url == widget.url) return;
    unawaited(MediaCacheService().release(_cacheKey));
    _cacheKey = MediaCacheService().acquire(widget.url);
  }

  @override
  void dispose() {
    unawaited(MediaCacheService().release(_cacheKey));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final resolvedUrl =
        ApiService.resolveProtectedMediaUrl(widget.url) ?? widget.url;

    return CachedNetworkImage(
      imageUrl: resolvedUrl,
      cacheKey: _cacheKey,
      httpHeaders: ApiService.authHeaders,
      fit: widget.fit,
      width: widget.width,
      height: widget.height,
      cacheManager: MediaCacheService().manager,
      placeholder: widget.placeholder ??
          (_, __) => const Center(child: CircularProgressIndicator()),
      errorWidget: widget.errorWidget ??
          (_, __, ___) =>
              const Center(child: Icon(Icons.broken_image, size: 64)),
    );
  }
}
