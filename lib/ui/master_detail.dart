import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_chan/ui/back_swipe_route.dart';
import 'package:flutter_chan/ui/colors.dart';
import 'package:flutter_chan/ui/dash_header.dart';
import 'package:flutter_chan/ui/open.dart';
import 'package:flutter_chan/ui/window_size.dart';

/// A list of threads, with the thread opened from it beside it once there's
/// room for both, as on an iPad, an iPhone on its side or an iPhone Duo
/// open. The list takes the page until a thread is chosen; then it narrows
/// to a column on the left, and the thread slides in beside it, where
/// threads opened from the list take each other's place. Going back from the
/// thread gives the list the page again, and the thread slides out over it.
/// Narrower, or with [DestinationPages.besideList] off, threads open over
/// the list as on a phone.
///
/// Beside the tabs' sidebar, the sidebar folds away while a thread is open
/// if the two only fit without it (see [SideBarFold]).
class MasterDetail extends StatefulWidget {
  const MasterDetail({super.key, required this.master});

  /// How wide the list is beside the pane.
  static const double masterWidth = 380;

  /// How wide it is in a window narrower than [roomyWidth], to leave the
  /// thread room.
  static const double narrowMasterWidth = 320;
  static const double roomyWidth = 1000;

  /// The narrowest a thread gets beside the list: as wide as a big phone
  /// upright, an iPhone Plus's, so its posts and images read as they do
  /// there.
  static const double minThreadWidth = 414;

  /// From this wide, the list gets a pane beside it: the list in its
  /// narrower column, and the narrowest thread. An iPhone on its side has
  /// it once the tabs' sidebar folds away, from 852 points across, less the
  /// 118 it keeps clear of the camera and the corners; an iPhone mini on its
  /// side, 812 less 100, doesn't. So do an iPhone Duo open, beside the
  /// sidebar (755), an iPad mini upright (744), and an 11" iPad upright,
  /// beside a board.
  static const double minWidth = narrowMasterWidth + minThreadWidth;

  /// How wide the list is beside the pane, in [width].
  static double masterWidthIn(double width) =>
      width < roomyWidth ? narrowMasterWidth : masterWidth;

  /// How long the tabs' sidebar takes to fold away and come back, as a
  /// thread comes in beside the list and goes.
  static const Duration duration = Duration(milliseconds: 300);
  static const Curve curve = Curves.easeOutCubic;

  final Widget master;

  @override
  State<MasterDetail> createState() => _MasterDetailState();
}

class _MasterDetailState extends State<MasterDetail> {
  final GlobalKey<NavigatorState> _pane = GlobalKey<NavigatorState>();

  /// The list, moved whole between the two layouts so it keeps its place.
  final GlobalKey _masterKey = GlobalKey();

  /// What the pane shows, from the list: when the window gets too narrow
  /// for the pane, it opens over the list instead.
  Destination? _shown;

  /// [_shown]'s page, keyed so it moves whole between the pane and over the
  /// list, still where it was in the thread rather than opening it again.
  GlobalKey? _shownKey;

  /// Whether the pane is open: a thread is there, over its empty first page,
  /// and going back closes it.
  bool _paneCanPop = false;

  /// The pane's navigator says when it can go back. That's kept here, not
  /// passed on: going on, it would tell the app it can't go back at all,
  /// though the page this is on can still be left.
  bool _onPaneNavigation(NavigationNotification notification) {
    final bool canPop = notification.canHandlePop;
    if (canPop != _paneCanPop) {
      // It can come while the pane is being built.
      if (SchedulerBinding.instance.schedulerPhase ==
          SchedulerPhase.persistentCallbacks) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) {
            setState(() => _paneCanPop = canPop);
          }
        });
      } else {
        setState(() => _paneCanPop = canPop);
      }
    }
    return true;
  }

  void _show(Destination destination) {
    final NavigatorState? pane = _pane.currentState;
    if (pane == null) {
      return;
    }
    _shown = destination;
    final GlobalKey page = _shownKey = GlobalKey();
    // Over the pane's empty first page, so going back from the thread
    // closes the pane.
    pane.pushAndRemoveUntil(
      _routeFor(destination, page: page),
      (Route<dynamic> route) => route.isFirst,
    );
  }

  /// [destination]'s page, with the key [page] if it's given, coming in
  /// beside the list or over it; at once without [slideIn].
  Route<void> _routeFor(
    Destination destination, {
    GlobalKey? page,
    bool slideIn = true,
  }) {
    return BackSwipePageRoute<void>(
      settings: RouteSettings(
        name: Destination.routeName,
        arguments: destination,
      ),
      slideIn: slideIn,
      builder: (BuildContext context) => KeyedSubtree(
        key: page,
        child: DestinationPages.maybeOf(context)!.pageFor(destination),
      ),
    );
  }

  /// The pane's first page: empty, and see-through, so the list shows
  /// through as a thread goes.
  static Route<void> _emptyPage() {
    return PageRouteBuilder<void>(
      transitionDuration: Duration.zero,
      reverseTransitionDuration: Duration.zero,
      pageBuilder: (_, _, _) => const SizedBox.expand(),
    );
  }

  /// What went over the list when the window got too narrow for the pane,
  /// to take back into it when there's room again, as when an iPhone Duo is
  /// folded shut and opened again.
  Route<void>? _movedOut;

  /// Taken back from over the list, for the pane to show once it's built.
  Destination? _takenBack;

  /// Whether the tabs' sidebar folds away at once, not as a thread comes in,
  /// as when the phone turns.
  bool _foldAtOnce = false;

  /// Whether the thread in the pane is about to go over the list.
  bool _movingOut = false;

  /// Whom this asked to fold the tabs' sidebar away, to tell when it can
  /// come back.
  FoldSideBar? _folding;

  /// Asks the tabs' sidebar beside the list, through [sideBar], to fold
  /// away or come back, once this frame's built; at once, without
  /// [animate].
  void _foldSideBar(SideBarFold? sideBar, bool fold, {bool animate = true}) {
    if (fold == (_folding != null)) {
      return;
    }
    final FoldSideBar? ask = fold ? sideBar?.fold : _folding;
    if (ask == null) {
      return;
    }
    _folding = fold ? ask : null;
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => ask(fold, animate: animate),
    );
  }

  @override
  void dispose() {
    // Gone, it gives the sidebar back at once.
    _folding?.call(false);
    _folding = null;
    super.dispose();
  }

  /// Too narrow for the pane now: the thread in it goes over the list,
  /// there at once rather than sliding in, and what was opened over it in
  /// the pane closes. [room] is how wide the list is, with the tabs' sidebar
  /// beside it folded away.
  ///
  /// The thread's page moves whole, still where it was: the pane lets it go
  /// in the same frame as the page over the list takes it up (see
  /// [GlobalKey]).
  void _moveOut(double room) {
    if (_movingOut) {
      return;
    }
    _movingOut = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _movingOut = false;
      final Destination? shown = _shown;
      final GlobalKey? page = _shownKey;
      final NavigatorState? pane = _pane.currentState;
      final DestinationPages? pages = mounted
          ? DestinationPages.maybeOf(context)
          : null;
      if (shown == null || page == null || pane == null || pages == null) {
        return;
      }
      late final Route<void> route;
      route = BackSwipePageRoute<void>(
        settings: RouteSettings(name: Destination.routeName, arguments: shown),
        slideIn: false,
        builder: (_) => _MovedOut(
          room: room,
          onRoom: () => _takeBack(route, shown, page),
          child: KeyedSubtree(key: page, child: pages.pageFor(shown)),
        ),
      );
      _movedOut = route;
      pane.pushAndRemoveUntil(_emptyPage(), (_) => false);
      Navigator.of(context).push(route);
      setState(() {
        _shown = null;
        _shownKey = null;
        _paneCanPop = false;
      });
    });
  }

  /// There's room for the pane again: what went over the list goes back
  /// into it, unless something's been opened over it since; there at once
  /// rather than sliding in, with the pane open from its first frame. Its
  /// [page] moves whole, as it went (see [_moveOut]): the pane takes it up
  /// in the frame the page over the list lets it go, now or as the pane's
  /// built.
  void _takeBack(Route<void> route, Destination shown, GlobalKey page) {
    if (!mounted || route != _movedOut || !route.isCurrent) {
      return;
    }
    _movedOut = null;
    Navigator.of(context).removeRoute(route);
    final NavigatorState? pane = _pane.currentState;
    pane?.pushAndRemoveUntil(
      _routeFor(shown, page: page, slideIn: false),
      (Route<dynamic> route) => route.isFirst,
    );
    setState(() {
      _takenBack = pane == null ? shown : null;
      _shown = shown;
      _shownKey = page;
      _paneCanPop = true;
      _foldAtOnce = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    final Widget master = KeyedSubtree(key: _masterKey, child: widget.master);
    // Without the app's pages (as in a test of just this page), there's
    // nothing to show in a pane.
    final DestinationPages? pages = DestinationPages.maybeOf(context);
    if (pages == null) {
      return master;
    }

    final SideBarFold? sideBar = SideBarFold.maybeOf(context);
    final EdgeInsets bleed = SideBleed.of(context);

    // The pages below aren't beside the sidebar: the list is beside the
    // pane, and a thread in the pane beside the list.
    return SideBarFold.none(
      child: LayoutBuilder(
        builder: (BuildContext context, BoxConstraints constraints) {
          final double width = constraints.maxWidth;
          // How wide the list is with the tabs' sidebar beside it folded
          // away, and with it there; it may be on its way.
          final double room = width + (sideBar?.shownWidth ?? 0);
          final double besideSideBar = room - (sideBar?.width ?? 0);
          // Taken back from over the list, it's in the pane from the pane's
          // first frame (see _takeBack).
          final Destination? takenBack = _takenBack;
          _takenBack = null;
          final bool foldAtOnce = _foldAtOnce;
          _foldAtOnce = false;
          if (room < MasterDetail.minWidth) {
            _foldSideBar(sideBar, false, animate: false);
            if (!_paneCanPop || _shownKey == null) {
              return master;
            }
            // The thread in the pane goes over the list. Till it has, the
            // pane covers the list, as wide as the window.
            _moveOut(room);
            return Stack(
              children: [
                master,
                Positioned.fill(
                  child: _paneNavigator(
                    context,
                    bleed: bleed,
                    removeLeft: false,
                    takenBack: takenBack,
                  ),
                ),
              ],
            );
          }
          _movedOut = null;
          final bool open = _paneCanPop;
          // Turned off in Settings: threads open over the list. One in the
          // pane already stays there till it's closed.
          if (!pages.besideList && !open) {
            _foldSideBar(sideBar, false);
            return master;
          }
          // A thread fits beside the list only without the sidebar: it folds
          // away while one's open, and comes back with the list alone.
          final bool withoutSideBar = besideSideBar < MasterDetail.minWidth;
          _foldSideBar(sideBar, open && withoutSideBar, animate: !foldAtOnce);
          // How wide the list and the pane are together, once the sidebar's
          // folded away or back; the pane is that wide from the start.
          final double both = withoutSideBar ? room : besideSideBar;
          final double masterWidth = MasterDetail.masterWidthIn(both);
          // Back (Android's, or Esc) goes back in the pane first, then leaves
          // the page.
          return PopScope<Object?>(
            canPop: !open,
            onPopInvokedWithResult: (bool didPop, _) {
              if (!didPop) {
                _pane.currentState?.maybePop();
              }
            },
            child: Stack(
              // The pages' tinted tops and headers reach the window's edges
              // (see SideBleed).
              clipBehavior: Clip.none,
              children: [
                // The list narrows to its column at once as a thread opens,
                // and widens back at once as it goes: in between, its cards
                // would be laid out again at every width.
                Positioned(
                  left: 0,
                  top: 0,
                  bottom: 0,
                  width: open ? masterWidth : besideSideBar,
                  child: MediaQuery.removePadding(
                    context: context,
                    removeRight: open,
                    child: SideBleed(
                      left: bleed.left,
                      right: open ? 0 : bleed.right,
                      child: PaneSize(
                        child: DetailPane(
                          show: _show,
                          // Its header's line, as the thread's header has,
                          // so the two read as one bar.
                          child: DashHeaderLine(always: open, child: master),
                        ),
                      ),
                    ),
                  ),
                ),
                // The pane, over the list: a thread slides in over an empty
                // page beside it, and out over the list as it widens.
                Positioned(
                  left: masterWidth,
                  top: 0,
                  bottom: 0,
                  width: both - masterWidth,
                  child: IgnorePointer(
                    ignoring: !open,
                    child: ExcludeSemantics(
                      excluding: !open,
                      // A thread page's edge shadow, from the slide it comes
                      // in with, stays off the list.
                      child: ClipRect(
                        clipper: _LeftEdge(beyondRight: bleed.right),
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: open ? DashColors.page(context) : null,
                          ),
                          child: _paneNavigator(
                            context,
                            bleed: EdgeInsets.only(right: bleed.right),
                            removeLeft: true,
                            takenBack: takenBack,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                // A hairline between them, a pixel wide, like the one under
                // the header.
                if (open)
                  Positioned(
                    left: masterWidth,
                    top: 0,
                    bottom: 0,
                    width: 1 / MediaQuery.devicePixelRatioOf(context),
                    child: ColoredBox(
                      color: context.accent.withValues(alpha: 0.18),
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }

  /// The pane's navigator, reaching [bleed] past its sides (see SideBleed),
  /// with [takenBack] in it from the start.
  Widget _paneNavigator(
    BuildContext context, {
    required EdgeInsets bleed,
    required bool removeLeft,
    required Destination? takenBack,
  }) {
    return MediaQuery.removePadding(
      context: context,
      removeLeft: removeLeft,
      child: SideBleed(
        left: bleed.left,
        right: bleed.right,
        child: PaneSize(
          // The list's scroll controller is the list's alone.
          child: PrimaryScrollController.none(
            child: NotificationListener<NavigationNotification>(
              onNotification: _onPaneNavigation,
              child: Navigator(
                key: _pane,
                // A thread's header reaches the window's edge.
                clipBehavior: Clip.none,
                // The list keeps the keyboard until a thread comes.
                requestFocus: false,
                onGenerateInitialRoutes: (_, _) => [
                  _emptyPage(),
                  if (takenBack != null)
                    _routeFor(takenBack, page: _shownKey, slideIn: false),
                ],
                onGenerateRoute: (RouteSettings settings) {
                  final Object? destination = settings.arguments;
                  if (destination is! Destination) {
                    return null;
                  }
                  return _routeFor(destination);
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Clips at a pane's left edge only, past which a thread sliding in would
/// cast its shadow on the list; on the right, its header reaches
/// [beyondRight] past the pane, to the window's edge.
class _LeftEdge extends CustomClipper<Rect> {
  const _LeftEdge({required this.beyondRight});

  final double beyondRight;

  @override
  Rect getClip(Size size) =>
      Rect.fromLTRB(0, 0, size.width + beyondRight, size.height);

  @override
  bool shouldReclip(_LeftEdge oldClipper) =>
      beyondRight != oldClipper.beyondRight;
}

/// Asks the tabs' sidebar to fold away, with true, or come back; at once,
/// without [animate].
typedef FoldSideBar = void Function(bool away, {bool animate});

/// What a page beside the tabs' sidebar can ask of it: to fold away, and
/// come back. A list fits a thread beside it in a window too narrow for the
/// sidebar as well, as on an iPhone on its side, if the sidebar goes while
/// a thread's open, as Mail's does there.
class SideBarFold extends InheritedWidget {
  const SideBarFold({
    super.key,
    required this.width,
    required this.folded,
    required this.fold,
    required super.child,
  });

  /// No sidebar, for the pages below.
  const SideBarFold.none({super.key, required super.child})
    : width = 0,
      folded = kAlwaysCompleteAnimation,
      fold = null;

  /// How wide the sidebar is, there; 0 with none, as with the tabs along
  /// the bottom.
  final double width;

  /// How far it's folded away, from 0, there, to 1, gone.
  final Animation<double> folded;

  /// Asks for it folded away, or back.
  final FoldSideBar? fold;

  /// How much of it shows now.
  double get shownWidth => width * (1 - folded.value);

  static SideBarFold? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<SideBarFold>();

  @override
  bool updateShouldNotify(SideBarFold oldWidget) =>
      width != oldWidget.width ||
      folded != oldWidget.folded ||
      fold != oldWidget.fold;
}

/// A page that went over the list as the window narrowed; it says when the
/// window's wide enough for the pane again. The list it covers isn't laid
/// out meanwhile, so it can't tell; this page's width less what the list
/// lacked of it then (the room kept clear of the camera, say) stands in for
/// the list's.
class _MovedOut extends StatefulWidget {
  const _MovedOut({
    required this.room,
    required this.onRoom,
    required this.child,
  });

  /// How wide the list was when this went over it, with the tabs' sidebar
  /// beside it folded away.
  final double room;
  final VoidCallback onRoom;
  final Widget child;

  @override
  State<_MovedOut> createState() => _MovedOutState();
}

class _MovedOutState extends State<_MovedOut> {
  double? _beyondList;
  bool _told = false;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final double width = constraints.maxWidth;
        final double beyondList = _beyondList ??= width - widget.room;
        if (!_told && width - beyondList >= MasterDetail.minWidth) {
          _told = true;
          WidgetsBinding.instance.addPostFrameCallback((_) => widget.onRoom());
        }
        return widget.child;
      },
    );
  }
}
