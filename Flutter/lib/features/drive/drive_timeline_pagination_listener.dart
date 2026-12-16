import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'package:justus/all_imports.dart';

class DriveTimelinePaginationListener extends ChangeNotifier {
  DriveTimelinePaginationListener({
    required ScrollController scrollController,
    required DriveState state,
    required bool Function() isMounted,
    this.threshold = defaultThreshold,
    this.isBlocked,
    this.onPageStarting,
    this.onPageSettled,
  })  : assert(threshold > 0),
        _scrollController = scrollController,
        _state = state,
        _isMounted = isMounted {
    _scrollController.addListener(_handleScroll);
  }

  static const double defaultThreshold = 600;

  final double threshold;
  final bool Function()? isBlocked;
  final void Function()? onPageStarting;
  final void Function()? onPageSettled;
  final ScrollController _scrollController;
  final DriveState _state;
  final bool Function() _isMounted;

  bool _requesting = false;
  bool _failed = false;
  bool _disposed = false;

  bool get hasFailed {
    if (_failed && !_state.hasMore) {
      _failed = false;
    }
    return _failed;
  }

  bool get canRetry =>
      hasFailed &&
      !_disposed &&
      !_requesting &&
      !_state.isLoadingMore &&
      _state.hasMore;

  void markFailed() {
    if (_disposed) return;
    _setFailed(true);
  }

  void _setFailed(bool value) {
    final next = value && _state.hasMore;
    if (_failed == next) return;
    _failed = next;
    notifyListeners();
  }

  void _handleScroll() {
    _maybeLoadMore();
  }

  void _maybeLoadMore() {
    if (_disposed || !_isMounted()) return;
    if (hasFailed) return;
    if (isBlocked?.call() ?? false) return;
    if (_requesting || _state.isLoadingMore || !_state.hasMore) return;
    if (!_scrollController.hasClients) return;

    final position = _scrollController.position;
    if (position.extentAfter >= threshold) return;

    unawaited(_requestPage());
  }

  Future<void> _requestPage() async {
    if (_disposed || !_isMounted() || _requesting) return;
    if (hasFailed) return;
    if (isBlocked?.call() ?? false) return;
    if (_state.isLoadingMore || !_state.hasMore) return;

    _requesting = true;
    final loadedCount = _state.driveItems.length;
    final maxExtent = _scrollController.hasClients
        ? _scrollController.position.maxScrollExtent
        : null;

    DrivePaginationOutcome outcome = DrivePaginationOutcome.skipped;
    try {
      onPageStarting?.call();
      outcome = await _state.loadMore();
    } finally {
      _requesting = false;
    }

    if (_disposed || !_isMounted()) return;
    if (outcome == DrivePaginationOutcome.failed) {
      _setFailed(true);
      return;
    }
    if (outcome != DrivePaginationOutcome.loaded) return;

    if (!_state.hasMore) {
      _setFailed(false);
    }
    if (_state.driveItems.length <= loadedCount) return;
    onPageSettled?.call();
    _scheduleAfterLoad(loadedCount, maxExtent);
  }

  Future<void> retry() async {
    if (_disposed || !_isMounted() || _requesting) return;
    if (!hasFailed) return;
    if (_state.isLoadingMore || !_state.hasMore) return;

    _requesting = true;
    _setFailed(false);
    final loadedCount = _state.driveItems.length;
    final maxExtent = _scrollController.hasClients
        ? _scrollController.position.maxScrollExtent
        : null;

    DrivePaginationOutcome outcome = DrivePaginationOutcome.skipped;
    try {
      onPageStarting?.call();
      outcome = await _state.loadMore();
    } finally {
      _requesting = false;
    }

    if (_disposed || !_isMounted()) return;
    if (outcome == DrivePaginationOutcome.failed) {
      _setFailed(true);
      return;
    }
    if (outcome != DrivePaginationOutcome.loaded) return;

    if (!_state.hasMore) {
      _setFailed(false);
    }
    if (_state.driveItems.length <= loadedCount) return;
    onPageSettled?.call();
    _scheduleAfterLoad(loadedCount, maxExtent);
  }

  void _scheduleAfterLoad(int loadedCount, double? maxExtent) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_disposed || !_isMounted()) return;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_disposed || !_isMounted()) return;
        if (!_scrollController.hasClients) return;
        if (maxExtent != null &&
            _scrollController.position.maxScrollExtent <= maxExtent) {
          return;
        }
        _maybeLoadMore();
      });
      WidgetsBinding.instance.ensureVisualUpdate();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _scrollController.removeListener(_handleScroll);
    super.dispose();
  }
}
