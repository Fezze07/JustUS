import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:justus/all_imports.dart';

class PostAuthNavigationObserver extends NavigatorObserver {
  final List<Route<dynamic>> _routes = <Route<dynamic>>[];

  String? get currentRouteName =>
      _routes.isEmpty ? null : _routes.last.settings.name;

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _routes.add(route);
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _routes.remove(route);
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _routes.remove(route);
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    if (newRoute == null) return;
    if (oldRoute != null) {
      final index = _routes.indexOf(oldRoute);
      if (index != -1) {
        _routes[index] = newRoute;
        return;
      }
    }
    _routes.add(newRoute);
  }
}

class PostAuthNavigationCoordinator extends StatefulWidget {
  final Widget Function(BuildContext context, NavigatorObserver observer)
  builder;

  const PostAuthNavigationCoordinator({super.key, required this.builder});

  @override
  State<PostAuthNavigationCoordinator> createState() =>
      _PostAuthNavigationCoordinatorState();
}

class _PostAuthNavigationCoordinatorState
    extends State<PostAuthNavigationCoordinator> {
  final PostAuthNavigationObserver _observer = PostAuthNavigationObserver();
  AuthState? _authState;
  PartnerState? _partnerState;
  bool _wasAccepted = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final authState = context.read<AuthState>();
    final partnerState = context.read<PartnerState>();
    if (_authState != authState) {
      _authState?.removeListener(_onStateChanged);
      _authState = authState..addListener(_onStateChanged);
    }
    if (_partnerState != partnerState) {
      _partnerState?.removeListener(_onStateChanged);
      _partnerState = partnerState..addListener(_onStateChanged);
    }
    _wasAccepted = _hasAcceptedPartnership();
  }

  bool _hasAcceptedPartnership() {
    final authState = _authState;
    final partnerState = _partnerState;
    if (authState == null || partnerState == null || !authState.isLoggedIn) {
      return false;
    }
    final info = partnerState.partnershipInfo;
    final acceptedInfo =
        info != null &&
        info.status == 'accepted' &&
        info.partnershipId != null &&
        info.partnershipId! > 0 &&
        info.partner != null;
    return acceptedInfo || authState.hasPartner;
  }

  void _onStateChanged() {
    final accepted = _hasAcceptedPartnership();
    if (!accepted) {
      _wasAccepted = false;
      return;
    }
    if (_wasAccepted) return;
    _wasAccepted = true;
    if (!mounted || _observer.currentRouteName != AppRoutes.partner) {
      return;
    }
    unawaited(_navigateToResolvedDestination());
  }

  Future<void> _navigateToResolvedDestination() {
    return PostAuthNavigationGuard.run(() async {
      if (!mounted || _observer.currentRouteName != AppRoutes.partner) {
        return;
      }
      String routeName;
      try {
        routeName = await AuthNavigationUtils.determinePostAuthRouteName(
          context,
        );
      } catch (e, st) {
        if (!mounted) return;
        ErrorHandler.handle(e, stackTrace: st);
        if (!mounted) return;
        routeName = AuthNavigationUtils.fallbackPostAuthRouteName(context);
      }
      if (!mounted || !_hasAcceptedPartnership()) return;
      if (_observer.currentRouteName != AppRoutes.partner) return;
      if (_observer.currentRouteName == routeName) return;
      final navigator = ErrorHandler.navigatorKey.currentState;
      if (navigator == null || !navigator.mounted) return;
      unawaited(navigator.pushReplacementNamed(routeName));
    });
  }

  @override
  Widget build(BuildContext context) {
    return widget.builder(context, _observer);
  }

  @override
  void dispose() {
    _authState?.removeListener(_onStateChanged);
    _partnerState?.removeListener(_onStateChanged);
    super.dispose();
  }
}

class PostAuthNavigationGuard {
  PostAuthNavigationGuard._();

  static bool _inFlight = false;

  static Future<void> run(Future<void> Function() action) async {
    if (_inFlight) return;
    _inFlight = true;
    try {
      await action();
    } finally {
      _inFlight = false;
    }
  }
}
