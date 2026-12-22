import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:justus/all_imports.dart';

/// Consumes the system back action while the mandatory update gate is active.
/// Wraps the root `MaterialApp` so it registers before the app's navigator.
class UpdateGateHost extends StatefulWidget {
  final Widget child;

  const UpdateGateHost({super.key, required this.child});

  @override
  State<UpdateGateHost> createState() => _UpdateGateHostState();
}

class _UpdateGateHostState extends State<UpdateGateHost>
    with WidgetsBindingObserver {
  UpdateService? _service;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _service = context.read<UpdateService>();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Future<bool> didPopRoute() async => _service?.mandatoryUpdate.value != null;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    final service = _service;
    if (service == null) return;

    final navigatorContext = ErrorHandler.navigatorKey.currentContext;
    final context = navigatorContext ?? (mounted ? this.context : null);
    if (context == null) return;

    unawaited(service.retryFailedStartupCheckOnResume(context));
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Paints the mandatory update gate above every route and overlay.
class UpdateGateOverlay extends StatelessWidget {
  final Widget child;

  const UpdateGateOverlay({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    final service = context.read<UpdateService>();
    return Stack(
      fit: StackFit.expand,
      children: [
        child,
        ValueListenableBuilder<AppVersionResponse?>(
          valueListenable: service.mandatoryUpdate,
          builder: (context, versionInfo, _) {
            if (versionInfo == null) return const SizedBox.shrink();
            return Stack(
              fit: StackFit.expand,
              children: [
                ModalBarrier(dismissible: false, color: context.palette.scrim),
                Center(
                  child: service.buildUpdateDialog(
                    versionInfo,
                    mandatory: true,
                  ),
                ),
              ],
            );
          },
        ),
      ],
    );
  }
}
