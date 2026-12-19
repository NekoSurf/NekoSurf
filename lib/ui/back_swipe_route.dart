import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter_chan/ui/window_size.dart';
import 'package:flutter_slidable/flutter_slidable.dart';

/// A page that goes back when swiped to the right from anywhere on it, not
/// just from the screen's edge. It looks like the edge swipe, which still
/// works, and settles from the finger's speed when let go.
///
/// Drags that something on the page wants come first, so a video's scrubbing
/// keeps working. A page that needs sideways drags for itself, like the
/// fullscreen viewer, should be [edgeOnly].
///
/// Under a [BackSwipeAnywhere] that's off, only the edge swipe goes back.
class BackSwipePageRoute<T> extends MaterialPageRoute<T> {
  BackSwipePageRoute({
    required super.builder,
    super.settings,
    this.slideIn = true,
    this.edgeOnly = false,
  });

  /// Whether only a swipe from the screen's edge goes back, for a page over
  /// the whole window, its sides too.
  final bool edgeOnly;

  /// Whether it slides in when it opens. Without, it's there at once, as a
  /// thread that moves beside its list or over it as the phone turns; it
  /// still slides out when it's left.
  final bool slideIn;

  @override
  Duration get transitionDuration =>
      slideIn ? super.transitionDuration : Duration.zero;

  static const double _flingVelocity = 1; // Screen widths per second.

  // Let go, the page carries on at the finger's speed and eases to a stop. A
  // fixed curve ignores that speed, so the page jumps ahead on release.
  static final SpringDescription _settleSpring =
      SpringDescription.withDampingRatio(mass: 1, stiffness: 300);

  // Stops at under a point from the end, off screen by then, instead of
  // keeping the page around for a tail nobody can see.
  static const Tolerance _settleTolerance = Tolerance(
    distance: 0.002,
    velocity: 0.05,
  );

  /// Flutter's own swipe from the edge, which Android's back gesture takes
  /// over as it does any swipe there: Flutter's then went back too, two pages
  /// at once. On Android, [_BackSwipeDetector] has the edge instead.
  @override
  bool get popGestureEnabled => !_ownsEdge && super.popGestureEnabled;

  static bool get _ownsEdge => defaultTargetPlatform == TargetPlatform.android;

  bool get _canSwipeBack => super.popGestureEnabled;

  /// The navigator told of the swipe; told again when it's settled. Kept, as
  /// the route forgets its navigator once it's gone.
  NavigatorState? _swipingOn;

  void _swipeStart() {
    final NavigatorState? navigator = this.navigator;
    if (_swipingOn != null || navigator == null || !isCurrent) {
      return;
    }
    _swipingOn = navigator..didStartUserGesture();
  }

  /// [delta] is the finger's movement as a fraction of the page's width.
  void _swipeUpdate(double delta) {
    if (_swipingOn != null && isCurrent) {
      controller!.value -= delta;
    }
  }

  /// [velocity] is in screen widths per second, to the right. [takenAway], the
  /// page stays (see [BackDragRecognizer]).
  void _swipeEnd(double velocity, {bool takenAway = false}) {
    final NavigatorState? navigator = _swipingOn;
    if (navigator == null) {
      return;
    }
    final AnimationController controller = this.controller!;

    final bool stay;
    if (!isCurrent) {
      // Something else navigated meanwhile, which decides it.
      stay = isActive;
    } else if (takenAway) {
      stay = true;
    } else if (velocity.abs() >= _flingVelocity) {
      stay = velocity < 0;
    } else {
      stay = controller.value > 0.5;
    }

    // The page moves right as the animation's value falls.
    SpringSimulation settleTo(double end) => SpringSimulation(
      _settleSpring,
      controller.value,
      end,
      -velocity,
      tolerance: _settleTolerance,
      snapToEnd: true,
    );

    if (stay) {
      controller.animateWith(settleTo(1));
    } else {
      if (isCurrent) {
        navigator.pop();
      }
      if (controller.isAnimating) {
        controller.animateBackWith(settleTo(0));
      }
    }

    // The transition follows the value directly until the navigator hears
    // it's over, so it must not take on a curve while settling.
    if (controller.isAnimating) {
      late final AnimationStatusListener listener;
      listener = (AnimationStatus status) {
        if (!status.isAnimating) {
          controller.removeStatusListener(listener);
          _swipeDone(navigator);
        }
      };
      controller.addStatusListener(listener);
    } else {
      _swipeDone(navigator);
    }
  }

  void _swipeDone(NavigatorState navigator) {
    if (_swipingOn == navigator) {
      _swipingOn = null;
      navigator.didStopUserGesture();
    }
  }

  @override
  Widget buildContent(BuildContext context) => edgeOnly
      ? super.buildContent(context)
      : SideSafeArea(child: super.buildContent(context));

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    return _BackSwipeDetector(
      route: this,
      child: super.buildTransitions(
        context,
        animation,
        secondaryAnimation,
        child,
      ),
    );
  }

  @override
  void dispose() {
    final NavigatorState? navigator = _swipingOn;
    if (navigator != null) {
      _swipeDone(navigator);
    }
    super.dispose();
  }
}

/// Whether the pages below go back when swiped from anywhere on them; off,
/// only a swipe from the screen's edge does, so a sideways drag while
/// scrolling stays on the page. On where there's none.
class BackSwipeAnywhere extends InheritedWidget {
  const BackSwipeAnywhere({
    super.key,
    required this.enabled,
    required super.child,
  });

  final bool enabled;

  /// Read as a swipe starts, so a page needn't be rebuilt when it changes.
  static bool isEnabled(BuildContext context) =>
      context.getInheritedWidgetOfExactType<BackSwipeAnywhere>()?.enabled ??
      true;

  @override
  bool updateShouldNotify(BackSwipeAnywhere oldWidget) =>
      enabled != oldWidget.enabled;
}

class _BackSwipeDetector extends StatefulWidget {
  const _BackSwipeDetector({required this.route, required this.child});

  final BackSwipePageRoute<dynamic> route;
  final Widget child;

  @override
  State<_BackSwipeDetector> createState() => _BackSwipeDetectorState();
}

class _BackSwipeDetectorState extends State<_BackSwipeDetector> {
  late final _RightwardDragRecognizer _recognizer;

  int? _addedFirst;

  double get _width => context.size!.width;

  /// As wide as the edge Flutter's own swipe starts from.
  static const double _edgeWidth = 20;

  bool get _canSwipe =>
      widget.route._canSwipeBack &&
      !widget.route.edgeOnly &&
      BackSwipeAnywhere.isEnabled(context);

  void _addPointerFirst(PointerDownEvent event, {bool atEdge = false}) {
    if (atEdge ? widget.route._canSwipeBack : _canSwipe) {
      _addedFirst = event.pointer;
      _recognizer.addPointer(event);
    }
  }

  @override
  void initState() {
    super.initState();
    _recognizer = _RightwardDragRecognizer(debugOwner: this)
      ..onStart = ((_) => widget.route._swipeStart())
      ..onUpdate = ((DragUpdateDetails details) {
        widget.route._swipeUpdate(details.primaryDelta! / _width);
      })
      ..onEnd = ((DragEndDetails details) {
        widget.route._swipeEnd(
          (details.primaryVelocity ?? 0) / _width,
          takenAway: _recognizer.takenAway,
        );
      })
      ..onCancel = (() => widget.route._swipeEnd(0));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _recognizer.gestureSettings = MediaQuery.maybeGestureSettingsOf(context);
  }

  @override
  void dispose() {
    _recognizer.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Around the page rather than on top of it: pointers reach what's on the
    // page first, so a drag it can also use goes to it.
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (PointerDownEvent event) {
        if (event.pointer != _addedFirst && _canSwipe) {
          _recognizer.addPointer(event);
        }
      },
      child: !BackSwipePageRoute._ownsEdge
          ? widget.child
          : Stack(
              fit: StackFit.passthrough,
              children: [
                widget.child,
                // Over the page, as Flutter's is: from the edge, going back
                // comes before what the page does with the drag.
                Positioned(
                  left: 0,
                  top: 0,
                  bottom: 0,
                  width: max(_edgeWidth, MediaQuery.paddingOf(context).left),
                  child: Listener(
                    behavior: HitTestBehavior.translucent,
                    onPointerDown: (PointerDownEvent event) =>
                        _addPointerFirst(event, atEdge: true),
                  ),
                ),
              ],
            ),
    );
  }
}

/// Goes inside a [Slidable] row whose actions open to the left. Such a row
/// claims drags to the right too, doing nothing with them, which would stop
/// the back swipe on most of a list. While it's closed the back swipe goes
/// first, and only takes what goes right; open, a drag to the right closes it.
class SlidableBackSwipe extends StatelessWidget {
  const SlidableBackSwipe({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerDown: (PointerDownEvent event) {
        if ((Slidable.of(context)?.ratio ?? 0) == 0) {
          context
              .findAncestorStateOfType<_BackSwipeDetectorState>()
              ?._addPointerFirst(event);
        }
      },
      child: child,
    );
  }
}

/// A sideways drag that knows when the system took it away, as Android does
/// with a swipe from the screen's edge once it's its own back gesture.
/// Flutter ends such a drag as if it had been let go, with its speed, so a
/// page that goes back then goes back twice: once for that, and once as
/// Android says so.
class BackDragRecognizer extends HorizontalDragGestureRecognizer {
  BackDragRecognizer({super.debugOwner, super.supportedDevices});

  /// In [onEnd], whether the drag was taken away rather than let go.
  bool get takenAway => _takenAway;
  bool _takenAway = false;

  @override
  void handleEvent(PointerEvent event) {
    _takenAway = event is PointerCancelEvent;
    super.handleEvent(event);
  }
}

class _RightwardDragRecognizer extends BackDragRecognizer {
  _RightwardDragRecognizer({super.debugOwner})
    : super(
        supportedDevices: const <PointerDeviceKind>{PointerDeviceKind.touch},
      );

  @override
  bool hasSufficientGlobalDistanceToAccept(
    PointerDeviceKind pointerDeviceKind,
    double? deviceTouchSlop,
  ) {
    return globalDistanceMoved >
        computeHitSlop(pointerDeviceKind, gestureSettings);
  }
}
