import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

/// Where one row of a [RowList] is on screen: its top and bottom edges, as
/// fractions of the list's height, 0 at the top of the screen and 1 at the
/// bottom. Rows above the screen have negative edges.
@immutable
class RowPosition {
  const RowPosition({
    required this.index,
    required this.itemLeadingEdge,
    required this.itemTrailingEdge,
  });

  final int index;
  final double itemLeadingEdge;
  final double itemTrailingEdge;

  @override
  bool operator ==(Object other) =>
      other is RowPosition &&
      other.index == index &&
      other.itemLeadingEdge == itemLeadingEdge &&
      other.itemTrailingEdge == itemTrailingEdge;

  @override
  int get hashCode => Object.hash(index, itemLeadingEdge, itemTrailingEdge);

  @override
  String toString() =>
      'RowPosition($index, $itemLeadingEdge..$itemTrailingEdge)';
}

/// Moves a [RowList] to a row, and says which rows it has laid out and where.
class RowListController {
  _RowListState? _state;

  /// The rows the list has laid out, near or on the screen, with where they
  /// are: told once the frame that moved them is done, and only when
  /// something moved.
  final ValueNotifier<List<RowPosition>> positions =
      ValueNotifier<List<RowPosition>>(const <RowPosition>[]);

  /// Whether a list is there to be told.
  bool get isAttached => _state != null;

  /// Shows the row at [index] with its top at [alignment] of the list's height
  /// (negative: partly above it), at once and exactly, before the next frame.
  void jumpTo({required int index, double alignment = 0}) {
    _state?._jumpTo(index, alignment);
  }

  /// Scrolls to the row at [index] with its top at [alignment], or as near as
  /// the ends of the list allow. A row that isn't laid out yet is too far to
  /// scroll past row by row: the list starts a screen away from it and glides
  /// the rest. Completes when it's there, or something else moved the list.
  Future<void> scrollTo({
    required int index,
    double alignment = 0,
    required Duration duration,
    Curve curve = Curves.linear,
  }) async {
    await _state?._scrollTo(index, alignment, duration, curve);
  }

  void dispose() => positions.dispose();
}

/// A vertical list of rows of any heights that knows where each row is,
/// and can be put at a row exactly: the rows before and after a row it's
/// anchored at are laid out away from it, so what's on screen doesn't depend
/// on the heights of rows it hasn't laid out. One real scroll view, so the
/// list scrolls, bounces and takes the scroll notifications of any other.
///
/// Its scroll offset counts from the anchor row, not from the top.
class RowList extends StatefulWidget {
  RowList.builder({
    super.key,
    required this.itemCount,
    required this.itemBuilder,
    required this.controller,
    this.padding = EdgeInsets.zero,
    this.physics,
  }) : assert(padding.top == 0, 'Rows start at the top: pad the first row.');

  final int itemCount;
  final NullableIndexedWidgetBuilder itemBuilder;
  final RowListController controller;

  /// Space to the sides and after the last row.
  final EdgeInsets padding;
  final ScrollPhysics? physics;

  @override
  State<RowList> createState() => _RowListState();
}

class _RowListState extends State<RowList> {
  final GlobalKey _beforeKey = GlobalKey();
  final GlobalKey _afterKey = GlobalKey();
  late final _RowScrollController _scroll = _RowScrollController(this);

  /// The row the two lists meet at, and where its top is: [_anchorAt] of the
  /// list's height when the list isn't scrolled.
  int _anchor = 0;
  double _anchorAt = 0;
  bool _updateScheduled = false;
  int _scrollTicket = 0;

  @override
  void initState() {
    super.initState();
    widget.controller._state = this;
    _scroll.addListener(_schedulePositionUpdate);
    _schedulePositionUpdate();
  }

  @override
  void didUpdateWidget(RowList oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller._state = null;
      widget.controller._state = this;
    }
    _schedulePositionUpdate();
  }

  @override
  void dispose() {
    if (widget.controller._state == this) {
      widget.controller._state = null;
    }
    _scroll.dispose();
    super.dispose();
  }

  int get _lastRow => math.max(0, widget.itemCount - 1);

  /// The anchor, kept to the rows there are.
  int get _anchorRow => _anchor.clamp(0, _lastRow);

  /// Anchors the list at [index], [alignment] along, and [extra] pixels
  /// further on.
  void _jumpTo(int index, double alignment, {double extra = 0}) {
    final int row = index.clamp(0, _lastRow);
    final double at = alignment.clamp(0.0, 1.0);
    final ScrollPosition? position = _scroll.hasClients
        ? _scroll.position
        : null;
    if (position == null || !position.hasViewportDimension) {
      // Not laid out yet: the part of the alignment beyond the list's edges is
      // in pixels, which are only known once it is.
      setState(() {
        _anchor = row;
        _anchorAt = at;
      });
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (mounted && _scroll.hasClients && _anchorRow == row) {
          _scroll.position.jumpTo(
            extra - (alignment - at) * _scroll.position.viewportDimension,
          );
        }
      });
      return;
    }
    _scrollTicket++;
    _anchor = row;
    _anchorAt = at;
    // Once laid out around the new anchor, the list is put inside its ends.
    _scroll.fitAtNextLayout = true;
    setState(() {});
    position.jumpTo(extra - (alignment - at) * position.viewportDimension);
    _schedulePositionUpdate();
  }

  Future<void> _scrollTo(
    int index,
    double alignment,
    Duration duration,
    Curve curve,
  ) async {
    if (!_scroll.hasClients || !_scroll.position.hasViewportDimension) {
      _jumpTo(index, alignment);
      return;
    }
    final ScrollPosition position = _scroll.position;
    final double height = position.viewportDimension;
    final int row = index.clamp(0, _lastRow);

    final RowPosition? laidOut = widget.controller.positions.value
        .where((RowPosition p) => p.index == row)
        .firstOrNull;
    if (laidOut != null) {
      final int ticket = ++_scrollTicket;
      final double destination =
          (position.pixels + (laidOut.itemLeadingEdge - alignment) * height)
              .clamp(position.minScrollExtent, position.maxScrollExtent);
      await position.animateTo(destination, duration: duration, curve: curve);
      if (ticket == _scrollTicket) {
        _schedulePositionUpdate();
      }
      return;
    }

    // Too far to know the way: start a screen from the row, on the side the
    // reader is coming from, and glide the rest.
    final int shownBelow = widget.controller.positions.value.fold<int>(
      0,
      (int top, RowPosition p) => math.max(top, p.index),
    );
    final bool comingFromAbove = row > shownBelow;
    final double rest = -(alignment - alignment.clamp(0.0, 1.0)) * height;
    _jumpTo(row, alignment, extra: comingFromAbove ? -height : height);
    final int ticket = _scrollTicket;
    final Completer<void> laidOutAround = Completer<void>();
    SchedulerBinding.instance.addPostFrameCallback((_) {
      laidOutAround.complete();
    });
    SchedulerBinding.instance.scheduleFrame();
    await laidOutAround.future;
    if (!mounted || ticket != _scrollTicket || !_scroll.hasClients) {
      return;
    }
    await _scroll.position.animateTo(
      rest.clamp(
        _scroll.position.minScrollExtent,
        _scroll.position.maxScrollExtent,
      ),
      duration: duration,
      curve: curve,
    );
    if (mounted && ticket == _scrollTicket) {
      _schedulePositionUpdate();
    }
  }

  void _schedulePositionUpdate() {
    if (_updateScheduled) {
      return;
    }
    _updateScheduled = true;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _updateScheduled = false;
      if (mounted) {
        _updatePositions();
      }
    });
  }

  /// Reads where every laid out row is, as the list lays them out: one pass
  /// over the few rows it has built.
  void _updatePositions() {
    if (!_scroll.hasClients || !_scroll.position.hasViewportDimension) {
      return;
    }
    final double height = _scroll.position.viewportDimension;
    if (height <= 0) {
      return;
    }
    final List<RowPosition> positions = <RowPosition>[];
    void collect(GlobalKey key, int Function(int) rowOf) {
      final RenderObject? padded = key.currentContext?.findRenderObject();
      if (padded is! RenderSliverPadding) {
        return;
      }
      final RenderSliver? list = padded.child;
      final RenderAbstractViewport? viewport = RenderAbstractViewport.maybeOf(
        padded,
      );
      if (list is! RenderSliverMultiBoxAdaptor || viewport is! RenderBox) {
        return;
      }
      for (
        RenderBox? child = list.firstChild;
        child != null;
        child = list.childAfter(child)
      ) {
        final int? at =
            (child.parentData as SliverMultiBoxAdaptorParentData?)?.index;
        if (at == null || !child.hasSize) {
          continue;
        }
        final double top = child
            .localToGlobal(Offset.zero, ancestor: viewport)
            .dy;
        if (!top.isFinite) {
          continue;
        }
        positions.add(
          RowPosition(
            index: rowOf(at),
            itemLeadingEdge: top.round() / height,
            itemTrailingEdge: (top + child.size.height).round() / height,
          ),
        );
      }
    }

    final int anchor = _anchorRow;
    collect(_beforeKey, (int at) => anchor - 1 - at);
    collect(_afterKey, (int at) => anchor + at);
    if (!listEquals(positions, widget.controller.positions.value)) {
      widget.controller.positions.value = positions;
    }
  }

  @override
  Widget build(BuildContext context) {
    final EdgeInsets padding = widget.padding;
    final int count = widget.itemCount;
    final int anchor = _anchorRow;
    final EdgeInsets sides = EdgeInsets.only(
      left: padding.left,
      right: padding.right,
    );
    return NotificationListener<ScrollMetricsNotification>(
      onNotification: (_) {
        _schedulePositionUpdate();
        return false;
      },
      // Rows are laid out two screens ahead of what's shown, and behind it, so
      // what they load (images) is there by the time they come into view.
      child: CustomScrollView(
        controller: _scroll,
        scrollCacheExtent: const ScrollCacheExtent.viewport(_screensToLayOut),
        physics: widget.physics,
        center: _afterKey,
        anchor: _anchorAt,
        slivers: <Widget>[
          // Before the anchor: the row just above it comes first, the list
          // growing upwards.
          SliverPadding(
            key: _beforeKey,
            padding: sides,
            sliver: SliverList(
              key: ValueKey<String>('rows from $anchor'),
              delegate: SliverChildBuilderDelegate(
                (BuildContext context, int at) =>
                    widget.itemBuilder(context, anchor - 1 - at),
                childCount: count == 0 ? 0 : anchor,
                addSemanticIndexes: false,
              ),
            ),
          ),
          SliverPadding(
            key: _afterKey,
            padding: sides.copyWith(bottom: padding.bottom),
            sliver: SliverList(
              key: ValueKey<String>('rows from $anchor'),
              delegate: SliverChildBuilderDelegate(
                (BuildContext context, int at) =>
                    widget.itemBuilder(context, anchor + at),
                childCount: count == 0 ? 0 : count - anchor,
                addSemanticIndexes: false,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// How many screens of rows are laid out ahead of the one shown, and behind it.
const double _screensToLayOut = 2;

/// Counts from the anchor row, and knows the ends of the list: a viewport
/// leaves a gap above the first row, or below the last, when what's on that
/// side of the anchor is shorter than the screen, which this closes.
class _RowScrollController extends ScrollController {
  _RowScrollController(this._list);

  final _RowListState _list;

  /// Put the list inside its ends, as soon as it's laid out around a new
  /// anchor; a reader can still pull past them after that.
  bool fitAtNextLayout = false;

  @override
  ScrollPosition createScrollPosition(
    ScrollPhysics physics,
    ScrollContext context,
    ScrollPosition? oldPosition,
  ) => _RowScrollPosition(
    this,
    physics: physics,
    context: context,
    oldPosition: oldPosition,
  );
}

class _RowScrollPosition extends ScrollPositionWithSingleContext {
  _RowScrollPosition(
    this._owner, {
    required super.physics,
    required super.context,
    super.oldPosition,
  });

  final _RowScrollController _owner;

  @override
  bool applyContentDimensions(double minScrollExtent, double maxScrollExtent) {
    double min = minScrollExtent;
    double max = maxScrollExtent;
    final RenderSliver? before =
        _owner._list._beforeKey.currentContext?.findRenderObject()
            as RenderSliver?;
    final RenderSliver? after =
        _owner._list._afterKey.currentContext?.findRenderObject()
            as RenderSliver?;
    if (hasViewportDimension && after?.geometry != null) {
      final double at = _owner._list._anchorAt;
      // Where the list is when the first row is at the top, and when the last
      // is at the bottom. A viewport doesn't go past 0 for either.
      final double first =
          at * viewportDimension - (before?.geometry?.scrollExtent ?? 0);
      final double last =
          after!.geometry!.scrollExtent - (1 - at) * viewportDimension;
      if (first > 0) {
        min = first;
      }
      if (last < 0) {
        max = last;
      }
      if (min > max) {
        // Shorter than the screen: rests with its first row at the top.
        max = min;
      }
    }
    final bool fit = _owner.fitAtNextLayout;
    _owner.fitAtNextLayout = false;
    if (fit && hasPixels && (pixels < min || pixels > max)) {
      correctPixels(pixels.clamp(min, max));
      super.applyContentDimensions(min, max);
      return false;
    }
    return super.applyContentDimensions(min, max);
  }
}
