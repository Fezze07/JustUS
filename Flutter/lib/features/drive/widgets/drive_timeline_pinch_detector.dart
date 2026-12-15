import 'package:material_ui/material_ui.dart';

class DriveTimelinePinchDetector extends StatefulWidget {
  static const double defaultScaleThreshold = 0.2;

  final Widget child;
  final VoidCallback onZoomIn;
  final VoidCallback onZoomOut;
  final double scaleThreshold;

  const DriveTimelinePinchDetector({
    super.key,
    required this.child,
    required this.onZoomIn,
    required this.onZoomOut,
    this.scaleThreshold = defaultScaleThreshold,
  }) : assert(scaleThreshold > 0 && scaleThreshold < 1);

  @override
  State<DriveTimelinePinchDetector> createState() =>
      _DriveTimelinePinchDetectorState();
}

class _DriveTimelinePinchDetectorState
    extends State<DriveTimelinePinchDetector> {
  final Map<int, Offset> _pointers = <int, Offset>{};
  double? _initialDistance;
  bool _handled = false;

  double _distance() {
    final points = _pointers.values.toList(growable: false);
    return (points[0] - points[1]).distance;
  }

  void _handlePointerDown(PointerDownEvent event) {
    _pointers[event.pointer] = event.position;
    if (_pointers.length == 1) {
      _handled = false;
      _initialDistance = null;
    } else if (_pointers.length == 2 && !_handled) {
      _initialDistance = _distance();
    }
  }

  void _handlePointerMove(PointerMoveEvent event) {
    if (!_pointers.containsKey(event.pointer)) return;
    _pointers[event.pointer] = event.position;
    if (_handled || _pointers.length < 2) return;

    final initial = _initialDistance ??= _distance();
    if (initial <= 0) {
      _initialDistance = _distance();
      return;
    }

    final ratio = _distance() / initial;
    if (ratio >= 1 + widget.scaleThreshold) {
      _handled = true;
      widget.onZoomIn();
    } else if (ratio <= 1 - widget.scaleThreshold) {
      _handled = true;
      widget.onZoomOut();
    }
  }

  void _handlePointerRelease(int pointer) {
    if (!_pointers.containsKey(pointer)) return;
    _pointers.remove(pointer);
    _initialDistance = null;
    if (_pointers.isEmpty) _handled = false;
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: _handlePointerDown,
      onPointerMove: _handlePointerMove,
      onPointerUp: (event) => _handlePointerRelease(event.pointer),
      onPointerCancel: (event) => _handlePointerRelease(event.pointer),
      child: widget.child,
    );
  }
}
