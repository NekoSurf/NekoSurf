import 'dart:math';

import 'package:flutter/cupertino.dart';
import 'package:flutter/rendering.dart';

/// How much room the app's window has across, in Material's size classes:
/// a phone is [compact]; an iPad, or a tablet, is [medium] upright and
/// [expanded] or [large] on its side, and anything down to [compact] in a
/// window beside another app. Layouts go by this, never by the device.
enum WindowSize {
  compact,
  medium,
  expanded,
  large;

  static WindowSize of(BuildContext context) =>
      fromWidth(MediaQuery.sizeOf(context).width);

  static WindowSize fromWidth(double width) => width < 600
      ? compact
      : width < 840
      ? medium
      : width < 1200
      ? expanded
      : large;

  bool isAtLeast(WindowSize other) => index >= other.index;
}

/// How wide a column of text and rows gets, however wide the window: past
/// it, lines get too long to read and rows put their ends far apart.
const double kReadableWidth = 720;

/// The sides that keep [width] of content, centered, in [available].
double readableInset(double available, {double width = kReadableWidth}) =>
    max(0, (available - width) / 2);

/// [sliver], at most [width] across, in the middle of the scroll view.
class ReadableSliver extends StatelessWidget {
  const ReadableSliver({
    super.key,
    required this.sliver,
    this.width = kReadableWidth,
  });

  final Widget sliver;
  final double width;

  @override
  Widget build(BuildContext context) {
    return SliverLayoutBuilder(
      builder: (BuildContext context, SliverConstraints constraints) {
        final double side = readableInset(
          constraints.crossAxisExtent,
          width: width,
        );
        if (side == 0) {
          return sliver;
        }
        return SliverPadding(
          padding: EdgeInsets.symmetric(horizontal: side),
          sliver: sliver,
        );
      },
    );
  }
}

/// [child] laid out as if the window were the box it's given: a pane beside
/// another, or the room beside the sidebar. Pages there size their columns,
/// grids and images by [MediaQuery.sizeOf], as in a window that size.
class PaneSize extends StatelessWidget {
  const PaneSize({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final MediaQueryData media = MediaQuery.of(context);
        return MediaQuery(
          data: media.copyWith(
            size: Size(constraints.maxWidth, constraints.maxHeight),
          ),
          child: child,
        );
      },
    );
  }
}

/// [child] kept clear of what covers the window's sides, with the page's
/// color in the strip it leaves. Phones have nothing there upright, but on
/// their side they keep clear of the camera and the rounded corners, and
/// iPhone Duo's camera and status icons sit at the right edge of both its
/// screens; iOS asks for room beside them all the way down.
///
/// Pages only make room above and below themselves, so this takes care of
/// the sides for them: inside it, the window has none to keep clear of. A
/// page's tinted top and header still reach the window's edges, across the
/// strips (see [SideBleed]).
class SideSafeArea extends StatelessWidget {
  const SideSafeArea({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final EdgeInsets padding = MediaQuery.paddingOf(context);
    final bool sides = padding.left > 0 || padding.right > 0;
    // The same widgets with sides or without, so the page inside keeps its
    // state as the phone turns.
    return DecoratedBox(
      decoration: BoxDecoration(
        color: sides
            ? CupertinoTheme.of(context).scaffoldBackgroundColor
            : null,
      ),
      child: Padding(
        padding: EdgeInsets.only(left: padding.left, right: padding.right),
        child: MediaQuery.removePadding(
          context: context,
          removeLeft: true,
          removeRight: true,
          child: SideBleed.beyond(context, padding, child: child),
        ),
      ),
    );
  }
}

/// How far past its box's sides a page's backgrounds reach, its tinted top
/// and header, to meet the window's edges across the strips [SideSafeArea]
/// leaves, as bars do on iOS. What's on them stays in the box.
///
/// A page beside another, as a thread beside its list, doesn't reach on
/// that side. One beside the tabs' sidebar reaches under it, and shows
/// there as the sidebar folds away.
class SideBleed extends InheritedWidget {
  const SideBleed({
    super.key,
    required this.left,
    required this.right,
    required super.child,
  });

  /// [child] reaching past [padding] as well as what's around it does.
  SideBleed.beyond(
    BuildContext context,
    EdgeInsets padding, {
    super.key,
    required super.child,
  }) : left = of(context).left + padding.left,
       right = of(context).right + padding.right;

  final double left;
  final double right;

  /// How far, at each side; nothing outside a [SideSafeArea].
  static EdgeInsets of(BuildContext context) {
    final SideBleed? bleed = context
        .dependOnInheritedWidgetOfExactType<SideBleed>();
    return bleed == null
        ? EdgeInsets.zero
        : EdgeInsets.only(left: bleed.left, right: bleed.right);
  }

  @override
  bool updateShouldNotify(SideBleed oldWidget) =>
      left != oldWidget.left || right != oldWidget.right;
}
