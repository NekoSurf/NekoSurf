import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_chan/ui/colors.dart';
import 'package:flutter_chan/ui/dash_header.dart';
import 'package:flutter_chan/ui/keys.dart';
import 'package:flutter_chan/ui/pull_to_refresh.dart';
import 'package:flutter_chan/ui/scrollbars.dart';
import 'package:flutter_chan/ui/status_bar_tap.dart';
import 'package:flutter_chan/ui/window_size.dart';

class DashScaffold extends StatefulWidget {
  const DashScaffold({
    super.key,
    required this.title,
    required this.slivers,
    this.subtitle,
    this.leading,
    this.actions = const [],
    this.onRefresh,
    this.onFind,
    this.reserveTabBarSpace = false,
    this.readable = false,
  });

  final String title;

  final String? subtitle;
  final Widget? leading;
  final List<Widget> slivers;

  /// Leaves room at the bottom for a tab bar drawn by the parent.
  final bool reserveTabBarSpace;

  /// Keeps [slivers] to a readable column in a wide window (see
  /// [kReadableWidth]), for a page of rows and text; grids take the width.
  final bool readable;
  final List<Widget> actions;
  final Future<void> Function()? onRefresh;

  /// Goes to the page's search field: ⌘F with a keyboard, as ⌘R refreshes.
  final VoidCallback? onFind;

  @override
  State<DashScaffold> createState() => _DashScaffoldState();
}

class _DashScaffoldState extends State<DashScaffold> {
  bool _elevated = false;

  /// How far the list is scrolled, so the tinted top goes up with it.
  final ValueNotifier<double> _scrolled = ValueNotifier<double>(0);

  @override
  void dispose() {
    _scrolled.dispose();
    super.dispose();
  }

  bool _onScroll(ScrollNotification n) {
    if (n.depth != 0) {
      return false;
    }
    _scrolled.value = n.metrics.pixels;
    final bool elevated = n.metrics.pixels > 6;
    if (elevated != _elevated) {
      setState(() => _elevated = elevated);
    }
    return false;
  }

  Widget _refreshable(double topInset, Widget list) {
    final Future<void> Function()? onRefresh = widget.onRefresh;
    if (onRefresh == null) {
      return list;
    }
    return PullToRefresh(onRefresh: onRefresh, topInset: topInset, child: list);
  }

  @override
  Widget build(BuildContext context) {
    final double top = MediaQuery.paddingOf(context).top;
    final double bottom = MediaQuery.paddingOf(context).bottom;
    final EdgeInsets bleed = SideBleed.of(context);
    final double barSpace =
        !widget.reserveTabBarSpace || !DashTabBarScope.atBottomOf(context)
        ? 0
        : kDashTabBarHeight + (bottom > 0 ? bottom : 12) + 12;

    final Future<void> Function()? onRefresh = widget.onRefresh;
    final VoidCallback? onFind = widget.onFind;
    // The list scrolls with its route's or tab's controller.
    final Widget page = StatusBarTap(
      onTap: () => scrollToTop(PrimaryScrollController.maybeOf(context)),
      child: Material(
        color: DashColors.page(context),
        child: Stack(
          // The tinted top and the header reach the window's edges.
          clipBehavior: Clip.none,
          children: [
            // The top of the page, tinted with the theme's colours and fading
            // into it, scrolling away with the list. NekoSurf's is its
            // website's grid and glow, which reach a little further down, and
            // 4chan's its fade, in the styles that have one. None when flat.
            if (!context.isFlat)
              Positioned(
                top: 0,
                left: -bleed.left,
                right: -bleed.right,
                height:
                    top +
                    kDashHeaderHeight +
                    (context.themeColor.isNekoSurf ? GridGlow.height : 320),
                child: IgnorePointer(
                  child: ValueListenableBuilder<double>(
                    valueListenable: _scrolled,
                    // Pulled down, it stays put rather than come off the top.
                    builder: (context, scrolled, child) => Transform.translate(
                      offset: Offset(0, scrolled > 0 ? -scrolled : 0),
                      child: child,
                    ),
                    child: switch (context.themeColor) {
                      ThemeColor(isNekoSurf: true) => const GridGlow(),
                      ThemeColor(
                        chanStyle: ChanStyle(fade: final Color fade?),
                      ) =>
                        _Fade(color: fade),
                      ThemeColor(chanStyle: _?) => const SizedBox.shrink(),
                      _ => _Wash(isDark: context.isDark),
                    },
                  ),
                ),
              ),
            _refreshable(
              top + kDashHeaderHeight,
              NotificationListener<ScrollNotification>(
                onNotification: _onScroll,
                child: PageScrollbar(
                  // Below the header, and above the tab bar.
                  padding: MediaQuery.paddingOf(context).copyWith(
                    top: top + kDashHeaderHeight,
                    bottom: bottom + barSpace,
                  ),
                  child: CustomScrollView(
                    primary: true,
                    keyboardDismissBehavior:
                        ScrollViewKeyboardDismissBehavior.onDrag,
                    physics: widget.onRefresh == null
                        ? null
                        : PullToRefresh.pullPhysics,
                    slivers: [
                      SliverToBoxAdapter(
                        child: SizedBox(height: top + kDashHeaderHeight + 8),
                      ),
                      for (final Widget sliver in widget.slivers)
                        if (widget.readable)
                          ReadableSliver(sliver: sliver)
                        else
                          sliver,
                      SliverToBoxAdapter(
                        child: SizedBox(height: bottom + 24 + barSpace),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            Positioned(
              top: 0,
              left: -bleed.left,
              right: -bleed.right,
              child: DashHeader(
                title: widget.title,
                subtitle: widget.subtitle,
                leading: widget.leading,
                showBack: ModalRoute.of(context)?.canPop ?? false,
                actions: widget.actions,
                elevated: _elevated || DashHeaderLine.alwaysOf(context),
                bleed: bleed,
              ),
            ),
          ],
        ),
      ),
    );
    if (onRefresh == null && onFind == null) {
      return page;
    }
    return PageKeys(
      bindings: keyBindings({
        if (onRefresh != null)
          withCommand(LogicalKeyboardKey.keyR): () => onRefresh(),
        withCommand(LogicalKeyboardKey.keyF): ?onFind,
      }),
      child: page,
    );
  }
}

class _Wash extends StatelessWidget {
  const _Wash({required this.isDark});

  final bool isDark;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            context.accent.withValues(alpha: isDark ? 0.28 : 0.3),
            context.accent2.withValues(alpha: 0.12),
            context.accent2.withValues(alpha: 0),
          ],
          stops: const [0, 0.45, 1],
        ),
      ),
    );
  }
}

/// The top of a page on 4chan: [color] fading into the page, as far down
/// below the status bar as 4chan's fade goes.
class _Fade extends StatelessWidget {
  const _Fade({required this.color});

  final Color color;

  static const double _height = 200;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.topCenter,
      child: SizedBox(
        width: double.infinity,
        height: MediaQuery.paddingOf(context).top + _height,
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [color, color.withValues(alpha: 0)],
            ),
          ),
        ),
      ),
    );
  }
}

/// The top of NekoSurf's website, at the top of a page in its theme: a glow of
/// each of the theme's colors, one at the top left and one lower down on the
/// right, under a faint grid of [ThemeColors.accent]'s lines, clearest in
/// the middle and fading out towards the edges.
class GridGlow extends StatelessWidget {
  const GridGlow({super.key});

  /// How far below the header it reaches.
  static const double height = 440;

  @override
  Widget build(BuildContext context) {
    // Drawn once, and moved as it is when the list scrolls.
    return RepaintBoundary(
      child: CustomPaint(
        painter: _GridGlowPainter(
          accent: context.accent,
          accent2: context.accent2,
        ),
        child: const SizedBox.expand(),
      ),
    );
  }
}

class _GridGlowPainter extends CustomPainter {
  const _GridGlowPainter({required this.accent, required this.accent2});

  final Color accent;
  final Color accent2;

  /// The side of a square of the grid.
  static const double _cell = 44;

  @override
  void paint(Canvas canvas, Size size) {
    final double width = size.width;
    final double height = size.height;

    // As soft as the website's blurred ones: from the color in the middle to
    // nothing at the edge.
    void glow(Offset center, double radius, Color color, double alpha) {
      canvas.drawCircle(
        center,
        radius,
        Paint()
          ..shader = RadialGradient(
            colors: [
              color.withValues(alpha: alpha),
              color.withValues(alpha: alpha * 0.45),
              color.withValues(alpha: 0),
            ],
            stops: const [0, 0.4, 1],
          ).createShader(Rect.fromCircle(center: center, radius: radius)),
      );
    }

    glow(Offset(width * 0.18, height * 0.08), width * 0.95, accent, 0.26);
    glow(Offset(width * 0.98, height * 0.5), width * 0.75, accent2, 0.2);

    // Lines a pixel wide, lined up on the middle so the grid's even on both
    // sides, and fading out with the same gradient wherever they are.
    final Paint line = Paint()
      ..strokeWidth = 1
      ..shader = RadialGradient(
        center: const Alignment(0, -0.25),
        radius: 0.75,
        colors: [accent.withValues(alpha: 0.1), accent.withValues(alpha: 0)],
      ).createShader(Offset.zero & size);
    for (double x = (width / 2) % _cell - _cell / 2; x < width; x += _cell) {
      canvas.drawLine(Offset(x, 0), Offset(x, height), line);
    }
    for (double y = 0; y < height; y += _cell) {
      canvas.drawLine(Offset(0, y), Offset(width, y), line);
    }
  }

  @override
  bool shouldRepaint(_GridGlowPainter oldDelegate) =>
      accent != oldDelegate.accent || accent2 != oldDelegate.accent2;
}

/// Custom header around a non-sliver body (e.g. the thread list).
class DashBarScaffold extends StatelessWidget {
  const DashBarScaffold({
    super.key,
    required this.title,
    required this.body,
    this.subtitle,
    this.actions = const [],
    this.onScrollToTop,
  });

  final String title;
  final String? subtitle;
  final Widget body;
  final List<Widget> actions;

  /// Takes [body] to its top when the status bar is tapped. Without it, the
  /// list scrolling with the route's controller goes up.
  final VoidCallback? onScrollToTop;

  /// Where the header ends, from the top of the window, for the page around
  /// the scaffold. Inside [body], `MediaQuery.paddingOf(context).top` says
  /// the same: the header is part of the padding there.
  static double headerBottom(BuildContext context) =>
      MediaQuery.paddingOf(context).top + kDashHeaderHeight;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final EdgeInsets bleed = SideBleed.of(context);

    return StatusBarTap(
      onTap:
          onScrollToTop ??
          () => scrollToTop(PrimaryScrollController.maybeOf(context)),
      child: Material(
        color: DashColors.page(context),
        child: Stack(
          // The header reaches the window's edges.
          clipBehavior: Clip.none,
          children: [
            // Children keep using paddingOf(context).top to clear the header.
            MediaQuery(
              data: media.copyWith(
                padding: media.padding.copyWith(top: headerBottom(context)),
              ),
              child: body,
            ),
            Positioned(
              top: 0,
              left: -bleed.left,
              right: -bleed.right,
              child: DashHeader(
                title: title,
                subtitle: subtitle,
                showBack: ModalRoute.of(context)?.canPop ?? false,
                actions: actions,
                elevated: true,
                bleed: bleed,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
