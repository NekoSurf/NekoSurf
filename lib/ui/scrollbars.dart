import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_chan/ui/colors.dart';
import 'package:flutter_chan/ui/row_list.dart';

// As CupertinoScrollbar draws it, so every list's scrollbar looks the same.
const Color _kColor = CupertinoDynamicColor.withBrightness(
  color: Color(0x59000000),
  darkColor: Color(0x80FFFFFF),
);
const double _kThickness = 3;
const double _kThicknessWhileDragging = 8;
const Radius _kRadius = Radius.circular(1.5);
const Radius _kRadiusWhileDragging = Radius.circular(4);
const double _kMargin = 3;
const double _kMinLength = 36;
const double _kMinOverscrollLength = 8;
const Duration _kTimeToFade = Duration(milliseconds: 1200);
const Duration _kFadeDuration = Duration(milliseconds: 250);
const Duration _kResizeDuration = Duration(milliseconds: 100);

/// An iOS scrollbar for [child], a vertical scroll view that's given no
/// controller: it shows while the list scrolls, and dragging its thumb
/// scrolls the list fast.
class PageScrollbar extends StatefulWidget {
  const PageScrollbar({super.key, required this.child, this.padding});

  final Widget child;

  /// What the thumb keeps clear of at each end, such as a header or tab bar
  /// over the list; the safe area if not given.
  final EdgeInsets? padding;

  @override
  State<PageScrollbar> createState() => _PageScrollbarState();
}

class _PageScrollbarState extends State<PageScrollbar> {
  // For a list with no controller from its route or tab, such as in a test.
  ScrollController? _own;

  @override
  void dispose() {
    _own?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // The list scrolls with its route's or tab's controller, which scrolls it
    // to the top when its tab is tapped again; the scrollbar follows the same.
    final ScrollController controller =
        PrimaryScrollController.maybeOf(context) ??
        (_own ??= ScrollController());
    final MediaQueryData media = MediaQuery.of(context);
    final EdgeInsets? padding = widget.padding;
    final Widget bar = CupertinoScrollbar(
      controller: controller,
      // The scrollbar takes its ends from the safe area: the list keeps its own.
      child: MediaQuery(
        data: media,
        child: PrimaryScrollController(
          controller: controller,
          automaticallyInheritForPlatforms: TargetPlatform.values.toSet(),
          child: widget.child,
        ),
      ),
    );
    return padding == null
        ? bar
        : MediaQuery(
            data: media.copyWith(padding: padding),
            child: bar,
          );
  }
}

/// An iOS scrollbar for [child], a [RowList] of [rowCount] rows, with
/// [controller] its controller.
///
/// Such a list measures from the row it last jumped to, not from its top, so
/// this goes by rows instead: the thumb is as far down as the rows on screen
/// are, and dragging it jumps to the row it points at. It keeps clear of the
/// safe area, as [CupertinoScrollbar] does.
class RowScrollbar extends StatefulWidget {
  const RowScrollbar({
    super.key,
    required this.rowCount,
    required this.controller,
    required this.child,
    this.endPadding = 0,
    this.onScrubbed,
    this.marks,
  });

  final int rowCount;
  final RowListController controller;
  final Widget child;

  /// The space the list leaves after its last row, which dragging to the end
  /// shows the last row above.
  final double endPadding;

  /// Told the rows a drag of the thumb went from and to, once it's let go.
  final void Function(int from, int to)? onScrubbed;

  /// Rows to mark along the scrollbar's track, shown with it: where what's
  /// unread, the busiest replies and the pictures and videos are.
  final ValueListenable<List<RowMark>>? marks;

  @override
  State<RowScrollbar> createState() => _RowScrollbarState();
}

/// What a [RowMark] marks.
enum RowMarkKind {
  /// A post with a picture or video.
  media,

  /// A post with many replies; the more, the stronger the mark.
  busy,

  /// A post a search found by words related to those typed.
  related,

  /// A post a search found with what was typed.
  match,

  /// A post not yet read, or folded away with unread replies.
  unread,
}

/// A row marked along a [RowScrollbar]'s track; [strength], from 0 to 1, is
/// how strongly.
typedef RowMark = ({int row, RowMarkKind kind, double strength});

/// Where a [RowScrollbar]'s list is, in rows: [top] rows are above the top of
/// the screen, and [shown] rows fit on it.
typedef RowSpan = ({double top, double shown});

/// Where a list showing [positions] is: see [RowSpan]. Null while it shows no
/// rows.
RowSpan? measureRows(Iterable<RowPosition> positions) {
  double? top;
  int? first;
  double shown = 0;
  for (final RowPosition position in positions) {
    final double size = position.itemTrailingEdge - position.itemLeadingEdge;
    if (size <= 0 ||
        position.itemTrailingEdge <= 0 ||
        position.itemLeadingEdge >= 1) {
      continue;
    }
    shown +=
        (math.min(position.itemTrailingEdge, 1) -
            math.max(position.itemLeadingEdge, 0)) /
        size;
    if (position.itemLeadingEdge <= 0) {
      top = position.index - position.itemLeadingEdge / size;
    }
    if (first == null || position.index < first) {
      first = position.index;
    }
  }
  if (first == null || shown == 0) {
    return null;
  }
  return (top: top ?? first.toDouble(), shown: shown);
}

class _RowScrollbarState extends State<RowScrollbar>
    with TickerProviderStateMixin {
  final GlobalKey _paintKey = GlobalKey();
  late final AnimationController _fade = AnimationController(
    vsync: this,
    duration: _kFadeDuration,
  );
  late final AnimationController _thicken = AnimationController(
    vsync: this,
    duration: _kResizeDuration,
  );
  late final ScrollbarPainter _painter = ScrollbarPainter(
    color: const Color(0x00000000),
    fadeoutOpacityAnimation: CurvedAnimation(
      parent: _fade,
      curve: Curves.fastOutSlowIn,
    ),
    thickness: _kThickness,
    radius: _kRadius,
    mainAxisMargin: _kMargin,
    crossAxisMargin: _kMargin,
    minLength: _kMinLength,
    minOverscrollLength: _kMinOverscrollLength,
  );
  Timer? _fadeTimer;
  double _viewport = 0;
  double _pixelRatio = 1;

  /// Where the list was when the thumb was taken, and how far the thumb was
  /// along its track then: the drag goes by these, not by the rows it passes,
  /// whose sizes differ.
  RowSpan? _dragFrom;
  double _dragThumb = 0;
  double _dragStartY = 0;
  int? _jumpedRow;
  double? _jumpedAlignment;

  /// Whether the thumb was taken to the end, to show the last row at the
  /// bottom, however tall the rows before it are.
  bool _toEnd = false;

  /// Whether the last row is still kept at the bottom, while the thumb is
  /// dragged and for a few frames after, until the last jump has landed.
  bool _keepingEnd = false;

  /// Frames left before the last row is let go of, after a drag.
  int _framesToLetGo = 0;

  @override
  void initState() {
    super.initState();
    widget.controller.positions.addListener(_onPositions);
    _thicken.addListener(_updateThickness);
  }

  @override
  void didUpdateWidget(RowScrollbar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.positions.removeListener(_onPositions);
      widget.controller.positions.addListener(_onPositions);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _painter
      ..color = CupertinoDynamicColor.resolve(_kColor, context)
      ..textDirection = Directionality.of(context)
      ..padding = MediaQuery.paddingOf(context);
    _pixelRatio = MediaQuery.devicePixelRatioOf(context);
  }

  void _updateThickness() {
    final double t = _thicken.value;
    _painter.updateThickness(
      _kThickness + (_kThicknessWhileDragging - _kThickness) * t,
      Radius.lerp(_kRadius, _kRadiusWhileDragging, t)!,
    );
  }

  /// The list as [ScrollMetrics] the painter knows, in pixels: rows count as
  /// the average height of those on screen.
  void _paint(RowSpan span) {
    if (_viewport <= 0) {
      return;
    }
    final double perRow = _viewport / span.shown;
    _painter.update(
      FixedScrollMetrics(
        minScrollExtent: 0,
        maxScrollExtent: math.max(0, widget.rowCount - span.shown) * perRow,
        pixels: span.top * perRow,
        viewportDimension: _viewport,
        axisDirection: AxisDirection.down,
        devicePixelRatio: _pixelRatio,
      ),
      AxisDirection.down,
    );
  }

  void _onPositions() {
    if (_keepingEnd) {
      _keepEndInPlace();
    }
    if (_dragFrom != null) {
      return;
    }
    final RowSpan? span = measureRows(widget.controller.positions.value);
    if (span != null) {
      _paint(span);
    }
  }

  bool _onScroll(ScrollNotification notification) {
    if (notification.depth != 0) {
      return false;
    }
    if (notification is ScrollUpdateNotification ||
        notification is OverscrollNotification) {
      _show();
      if (_dragFrom == null) {
        _hideSoon();
      }
    }
    return false;
  }

  void _show() {
    _fadeTimer?.cancel();
    if (_fade.status != AnimationStatus.forward &&
        _fade.status != AnimationStatus.completed) {
      _fade.forward();
    }
  }

  void _hideSoon() {
    _fadeTimer?.cancel();
    _fadeTimer = Timer(_kTimeToFade, () {
      if (mounted && _dragFrom == null) {
        _fade.reverse();
      }
    });
  }

  bool _onThumb(PointerEvent event) {
    final RenderBox? box =
        _paintKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) {
      return false;
    }
    return _painter.hitTestOnlyThumbInteractive(
      box.globalToLocal(event.position),
      event.kind,
    );
  }

  void _onPressStart(DragStartDetails details) {
    final RowSpan? span = measureRows(widget.controller.positions.value);
    if (span == null || widget.rowCount - span.shown <= 0) {
      return;
    }
    _fadeTimer?.cancel();
    _dragFrom = span;
    _dragThumb = _painter.getThumbScrollOffset();
    _dragStartY = details.localPosition.dy;
    _jumpedRow = null;
    _jumpedAlignment = null;
    _toEnd = false;
    _keepingEnd = true;
    _thicken.forward().then<void>((_) => HapticFeedback.mediumImpact());
  }

  void _onPressMove(DragUpdateDetails details) {
    final RowSpan? from = _dragFrom;
    if (from == null) {
      return;
    }
    final double rowsOff = widget.rowCount - from.shown;
    final double perRow = _viewport / from.shown;
    final double maxScroll = rowsOff * perRow;
    final double scroll = _painter
        .getTrackToScroll(_dragThumb + details.localPosition.dy - _dragStartY)
        .clamp(0, maxScroll);
    final double top = scroll / perRow;
    // The thumb follows the finger, while the list goes row by row.
    _paint((top: top, shown: from.shown));

    _toEnd = scroll >= maxScroll;
    if (_toEnd) {
      if (_jumpedRow != widget.rowCount - 1) {
        _jumpToEnd(1 / from.shown);
      }
      return;
    }
    final int row = math.min(top.floor(), widget.rowCount - 1);
    // Part of the row is above the screen, as much as is past its top: by its
    // own height once it's laid out, so the list moves smoothly from one row
    // to the next; until then, by the average.
    final RowPosition? laidOut = widget.controller.positions.value
        .where((RowPosition position) => position.index == row)
        .firstOrNull;
    final double size = laidOut == null
        ? 1 / from.shown
        : laidOut.itemTrailingEdge - laidOut.itemLeadingEdge;
    final double alignment = -(top - row) * size;
    // Not for less than a couple of pixels.
    if (row == _jumpedRow &&
        (alignment - (_jumpedAlignment ?? 0)).abs() * _viewport < 2) {
      return;
    }
    _jumpedRow = row;
    _jumpedAlignment = alignment;
    if (widget.controller.isAttached) {
      widget.controller.jumpTo(index: row, alignment: alignment);
    }
  }

  /// Shows the last row at the bottom, taking it to be [size] of the screen
  /// tall until it's laid out.
  void _jumpToEnd(double size) {
    if (_viewport <= 0 || !widget.controller.isAttached) {
      return;
    }
    final double bottom = 1 - widget.endPadding / _viewport;
    _jumpedRow = widget.rowCount - 1;
    _jumpedAlignment = bottom - size;
    widget.controller.jumpTo(
      index: widget.rowCount - 1,
      alignment: bottom - size,
    );
  }

  /// Rows count as the same height while dragging, so near the end, the last
  /// row can come up short of the bottom, leaving space below it, or at the
  /// end, run past it: this puts it at the bottom, once it's laid out.
  void _keepEndInPlace() {
    if (_viewport <= 0) {
      return;
    }
    final RowPosition? end = widget.controller.positions.value
        .where((RowPosition position) => position.index == widget.rowCount - 1)
        .firstOrNull;
    if (end == null) {
      return;
    }
    final double bottom = 1 - widget.endPadding / _viewport;
    final double off = end.itemTrailingEdge - bottom;
    if (off.abs() < 0.001 || (off > 0 && !_toEnd)) {
      return;
    }
    _jumpToEnd(end.itemTrailingEdge - end.itemLeadingEdge);
  }

  void _onPressEnd() {
    final RowSpan? from = _dragFrom;
    if (from == null) {
      return;
    }
    _dragFrom = null;
    final int? to = _toEnd ? widget.rowCount - 1 : _jumpedRow;
    if (to != null) {
      widget.onScrubbed?.call(from.top.floor(), to);
    }
    _thicken.reverse();
    HapticFeedback.mediumImpact();
    _onPositions();
    _hideSoon();
    _letGoOfEndSoon();
  }

  /// Stops keeping the last row at the bottom once the drag's last jump, and
  /// any correction of it, has landed: each takes two frames to show in the
  /// positions. After that, the list goes where it's told, such as a folded
  /// post staying put.
  void _letGoOfEndSoon() {
    _framesToLetGo = 6;
    void countDown(Duration _) {
      if (!mounted || _dragFrom != null || !_keepingEnd) {
        return;
      }
      if (--_framesToLetGo > 0) {
        WidgetsBinding.instance
          ..addPostFrameCallback(countDown)
          ..scheduleFrame();
        return;
      }
      _keepingEnd = false;
    }

    WidgetsBinding.instance
      ..addPostFrameCallback(countDown)
      ..scheduleFrame();
  }

  Widget _withMarks(Widget list) {
    final ValueListenable<List<RowMark>>? marks = widget.marks;
    if (marks == null) {
      return list;
    }
    return CustomPaint(
      foregroundPainter: _MarksPainter(
        marks: marks,
        rowCount: widget.rowCount,
        fade: CurvedAnimation(parent: _fade, curve: Curves.fastOutSlowIn),
        thicken: _thicken,
        padding: MediaQuery.paddingOf(context),
        textDirection: Directionality.of(context),
        unread: context.accent,
        busy: const Color(0xFFFF9F0A),
        match: const Color(0xFFFFD60A),
        media: CupertinoDynamicColor.resolve(_kColor, context),
      ),
      child: list,
    );
  }

  @override
  void dispose() {
    widget.controller.positions.removeListener(_onPositions);
    _fadeTimer?.cancel();
    _fade.dispose();
    _thicken.dispose();
    _painter.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return NotificationListener<ScrollNotification>(
      onNotification: _onScroll,
      child: LayoutBuilder(
        builder: (BuildContext context, BoxConstraints constraints) {
          _viewport = constraints.maxHeight;
          return RawGestureDetector(
            gestures: <Type, GestureRecognizerFactory>{
              _ThumbPress: GestureRecognizerFactoryWithHandlers<_ThumbPress>(
                () => _ThumbPress(onThumb: _onThumb),
                (_ThumbPress press) => press
                  ..onStart = _onPressStart
                  ..onUpdate = _onPressMove
                  ..onEnd = ((_) => _onPressEnd())
                  ..onCancel = _onPressEnd,
              ),
            },
            child: CustomPaint(
              key: _paintKey,
              foregroundPainter: _painter,
              child: _withMarks(RepaintBoundary(child: widget.child)),
            ),
          );
        },
      ),
    );
  }
}

/// A drag that starts on the thumb takes it at once, as on the pages with
/// [CupertinoScrollbar]; anywhere else, the list has the touch.
class _ThumbPress extends VerticalDragGestureRecognizer {
  _ThumbPress({required this.onThumb}) {
    gestureSettings = const DeviceGestureSettings(touchSlop: 0);
    dragStartBehavior = DragStartBehavior.down;
  }

  final bool Function(PointerEvent event) onThumb;

  @override
  bool isPointerPanZoomAllowed(PointerPanZoomStartEvent event) => false;

  @override
  bool isPointerAllowed(PointerEvent event) =>
      onThumb(event) && super.isPointerAllowed(event);
}

/// Draws a [RowScrollbar]'s [RowMark]s along its track: as far down the
/// track as their rows are down the list, fading in and out with the thumb.
/// What's busy and what has media are marked in the thumb's own lane, under
/// it and as wide; what's unread in a thin lane of its own beside it, as
/// most of a thread can be unread, which would leave nothing else to see.
class _MarksPainter extends CustomPainter {
  _MarksPainter({
    required this.marks,
    required this.rowCount,
    required this.fade,
    required this.thicken,
    required this.padding,
    required this.textDirection,
    required this.unread,
    required this.busy,
    required this.media,
    required this.match,
  }) : super(repaint: Listenable.merge(<Listenable>[marks, fade, thicken]));

  final ValueListenable<List<RowMark>> marks;
  final int rowCount;
  final Animation<double> fade;
  final Animation<double> thicken;
  final EdgeInsets padding;
  final TextDirection textDirection;
  final Color unread;
  final Color busy;
  final Color media;

  /// For what a search found: [RowMarkKind.match], and fainter,
  /// [RowMarkKind.related].
  final Color match;

  /// The unread lane's width, and its gap from the thumb's.
  static const double _unreadWidth = 2;
  static const double _unreadGap = 2;

  @override
  void paint(Canvas canvas, Size size) {
    final double opacity = fade.value;
    if (opacity <= 0 || rowCount <= 0) {
      return;
    }
    final double top = padding.top + _kMargin;
    final double track = size.height - padding.bottom - _kMargin - top;
    if (track <= 0) {
      return;
    }
    final double width =
        _kThickness + (_kThicknessWhileDragging - _kThickness) * thicken.value;
    final bool rtl = textDirection == TextDirection.rtl;
    final double lane = rtl
        ? padding.left + _kMargin
        : size.width - padding.right - _kMargin - width;
    final double unreadLane = rtl
        ? lane + width + _unreadGap
        : lane - _unreadGap - _unreadWidth;
    final double perRow = track / rowCount;
    final Paint paint = Paint();
    // Each kind over those before it: what a search found over the rest.
    for (final RowMarkKind kind in RowMarkKind.values) {
      final (
        Color color,
        double left,
        double markWidth,
        double least,
      ) = switch (kind) {
        RowMarkKind.media => (media, lane, width, 2.0),
        RowMarkKind.busy => (busy, lane, width, 4.0),
        RowMarkKind.related => (match, lane, width, 3.0),
        RowMarkKind.match => (match, lane, width, 3.0),
        RowMarkKind.unread => (unread, unreadLane, _unreadWidth, 2.0),
      };
      final double length = math.max(perRow, least);
      for (final RowMark mark in marks.value) {
        if (mark.kind != kind) {
          continue;
        }
        final double alpha = switch (kind) {
          RowMarkKind.media => 0.6,
          RowMarkKind.busy => 0.55 + 0.45 * mark.strength,
          RowMarkKind.related => 0.45,
          RowMarkKind.match => 1.0,
          RowMarkKind.unread => 0.75,
        };
        paint.color = color.withValues(alpha: color.a * alpha * opacity);
        final double y = top + (mark.row + 0.5) * perRow - length / 2;
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(
              left,
              y.clamp(top, top + track - length),
              markWidth,
              length,
            ),
            const Radius.circular(1),
          ),
          paint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_MarksPainter oldDelegate) =>
      oldDelegate.marks != marks ||
      oldDelegate.rowCount != rowCount ||
      oldDelegate.padding != padding ||
      oldDelegate.textDirection != textDirection ||
      oldDelegate.unread != unread ||
      oldDelegate.busy != busy ||
      oldDelegate.media != media ||
      oldDelegate.match != match;
}

/// The [RowMark]s for a list of rows, each told by its index: [isUnread] for
/// an unread one, [isMedia] for one showing a picture or video, and
/// [replies] for how many replies are below it, if it's one to count (not
/// the opening post, whose replies are the whole thread).
///
/// Given [isMatch] or [isRelated], a search is open: what it found is
/// marked instead of what's busy and what has media.
///
/// The busiest are the few with the most replies, at least [minBusy]. Media
/// is only marked when fewer than half the rows have it: where nearly every
/// post does, the marks would say nothing.
List<RowMark> rowMarks(
  int rowCount, {
  required bool Function(int row) isUnread,
  required bool Function(int row) isMedia,
  required int? Function(int row) replies,
  int minBusy = 5,
  int busiest = 8,
  bool Function(int row)? isMatch,
  bool Function(int row)? isRelated,
}) {
  // While searching, what's found, and what's unread.
  if (isMatch != null || isRelated != null) {
    return <RowMark>[
      for (int row = 0; row < rowCount; row++) ...<RowMark>[
        if (isUnread(row)) (row: row, kind: RowMarkKind.unread, strength: 1),
        if (isMatch?.call(row) ?? false)
          (row: row, kind: RowMarkKind.match, strength: 1)
        else if (isRelated?.call(row) ?? false)
          (row: row, kind: RowMarkKind.related, strength: 1),
      ],
    ];
  }
  final List<RowMark> marks = <RowMark>[];
  final List<int> mediaRows = <int>[];
  final List<(int, int)> counted = <(int, int)>[];
  for (int row = 0; row < rowCount; row++) {
    if (isUnread(row)) {
      marks.add((row: row, kind: RowMarkKind.unread, strength: 1));
    }
    if (isMedia(row)) {
      mediaRows.add(row);
    }
    final int? count = replies(row);
    if (count != null && count >= minBusy) {
      counted.add((row, count));
    }
  }
  if (mediaRows.length * 2 < rowCount) {
    for (final int row in mediaRows) {
      marks.add((row: row, kind: RowMarkKind.media, strength: 1));
    }
  }
  counted.sort(((int, int) a, (int, int) b) => b.$2.compareTo(a.$2));
  if (counted.isNotEmpty) {
    final int most = counted.first.$2;
    for (final (int row, int count) in counted.take(busiest)) {
      marks.add((row: row, kind: RowMarkKind.busy, strength: count / most));
    }
  }
  return marks;
}
