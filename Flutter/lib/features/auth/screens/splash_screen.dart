import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:justus/all_imports.dart';

class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key});

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen> {
  String _coupleEmojis = '❤️';

  @override
  void initState() {
    super.initState();
    unawaited(_loadCoupleEmojis());
    unawaited(_checkAuth());
  }

  Future<void> _loadCoupleEmojis() async {
    final partnershipId = await StorageService.getPartnershipId();
    if (partnershipId == null) return;

    final emojis = await StorageService.getCoupleEmojis(partnershipId);
    if (emojis != null && mounted) {
      setState(() => _coupleEmojis = emojis);
    }
  }

  Future<void> _checkAuth() async {
    try {
      final authState = context.read<AuthState>();
      await authState.init().timeout(const Duration(seconds: 8));
    } catch (e, st) {
      AnsiLogger.error('Error during _checkAuth: $e\n$st', tag: 'SplashScreen');
    }

    if (!mounted) return;

    await context.read<UpdateService>().checkVersionOnStartup(context);
    if (!mounted) return;

    String routeName;
    try {
      routeName =
          await AuthNavigationUtils.determinePostAuthRouteName(context);
    } catch (e, st) {
      if (!mounted) return;
      ErrorHandler.handle(e, context: context, stackTrace: st);
      routeName = AuthNavigationUtils.fallbackPostAuthRouteName(context);
    }

    if (!mounted) return;

    unawaited(Navigator.pushReplacementNamed(context, routeName));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              _coupleEmojis,
              style: AppTypography.emojiHero.copyWith(),
            ),
            const SizedBox(height: 24),
            Text(
              context.loc.appTitle,
              style: Theme.of(context).textTheme.headlineLarge?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
            ),
            const SizedBox(height: 48),
            const CircularProgressIndicator(),
          ],
        ),
      ),
    );
  }
}
