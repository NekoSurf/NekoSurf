import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Hides the phone's status bar (the clock and battery) while [hidden], for as
/// long as the page it's on is the one shown: it's back as soon as that page
/// starts to close or another covers it, but not for a menu over it.
class HidesStatusBar extends StatefulWidget {
  const HidesStatusBar({super.key, required this.hidden, required this.child});

  final bool hidden;
  final Widget child;

  @override
  State<HidesStatusBar> createState() => _HidesStatusBarState();
}

class _HidesStatusBarState extends State<HidesStatusBar> {
  static const MethodChannel _android = MethodChannel('nekosurf/status_bar');

  /// Who wants it hidden now: a page closing and the one under it may change
  /// their minds in either order.
  static final Set<_HidesStatusBarState> _hiding = <_HidesStatusBarState>{};
  static bool _isHidden = false;

  Animation<double>? _route;
  Animation<double>? _covering;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final ModalRoute<dynamic>? route = ModalRoute.of(context);
    if (route?.animation != _route || route?.secondaryAnimation != _covering) {
      _stopListening();
      _route = route?.animation?..addStatusListener(_onRoute);
      _covering = route?.secondaryAnimation?..addStatusListener(_onRoute);
    }
    _update();
  }

  @override
  void didUpdateWidget(HidesStatusBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    _update();
  }

  @override
  void dispose() {
    _stopListening();
    _want(false);
    super.dispose();
  }

  void _stopListening() {
    _route?.removeStatusListener(_onRoute);
    _covering?.removeStatusListener(_onRoute);
  }

  void _onRoute(AnimationStatus _) => _update();

  void _update() => _want(
    widget.hidden &&
        (_route?.isCompleted ?? true) &&
        (_covering?.isDismissed ?? true),
  );

  void _want(bool hidden) {
    hidden ? _hiding.add(this) : _hiding.remove(this);
    if (_hiding.isNotEmpty == _isHidden) {
      return;
    }
    _isHidden = _hiding.isNotEmpty;
    unawaited(_tell(_isHidden));
  }

  static Future<void> _tell(bool hidden) async {
    try {
      switch (defaultTargetPlatform) {
        case TargetPlatform.iOS:
          await SystemChrome.setEnabledSystemUIMode(
            SystemUiMode.manual,
            overlays: [
              if (!hidden) SystemUiOverlay.top,
              SystemUiOverlay.bottom,
            ],
          );
        case TargetPlatform.android:
          // Not Flutter's: on older Androids it would leave the navigation
          // bar over the app from then on.
          await _android.invokeMethod<void>('setHidden', hidden);
        case _:
      }
    } on Exception catch (error) {
      debugPrint('HidesStatusBar: $error');
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
