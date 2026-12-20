import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'package:justus/all_imports.dart';

/// Guards direct route entry to [AppRoutes.mainShell] by re-running the
/// centralized post-auth resolver before showing [MainShell].
///
/// Incomplete onboarding replaces `/main` with the resolved onboarding route;
/// a completed user renders [MainShell] without navigating again, so the guard
/// cannot loop when the resolver's target is already `/main`.
class MainShellEntryGuard extends StatefulWidget {
  final int initialTab;

  const MainShellEntryGuard({super.key, this.initialTab = 0});

  @override
  State<MainShellEntryGuard> createState() => _MainShellEntryGuardState();
}

class _MainShellEntryGuardState extends State<MainShellEntryGuard> {
  bool _allowed = false;

  @override
  void initState() {
    super.initState();
    unawaited(_guardEntry());
  }

  Future<void> _guardEntry() async {
    String routeName;
    try {
      routeName = await AuthNavigationUtils.determinePostAuthRouteName(context);
    } catch (e, st) {
      if (!mounted) return;
      ErrorHandler.handle(e, context: context, stackTrace: st);
      if (!mounted) return;
      routeName = AuthNavigationUtils.fallbackPostAuthRouteName(context);
    }
    if (!mounted) return;
    final currentRoute = ModalRoute.of(context)?.settings.name;
    if (routeName == AppRoutes.mainShell || routeName == currentRoute) {
      setState(() => _allowed = true);
      return;
    }
    if (ModalRoute.of(context)?.isCurrent == false) return;
    unawaited(Navigator.of(context).pushReplacementNamed(routeName));
  }

  @override
  Widget build(BuildContext context) {
    if (!_allowed) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    return MainShell(initialTab: widget.initialTab);
  }
}
