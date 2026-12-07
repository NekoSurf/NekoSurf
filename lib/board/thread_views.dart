import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_chan/board/grid_post.dart';
import 'package:flutter_chan/board/list_post.dart';
import 'package:flutter_chan/chan/post.dart';
import 'package:flutter_chan/chan/thread_status.dart';
import 'package:flutter_chan/ui/colors.dart';
import 'package:flutter_chan/ui/open.dart';

/// How threads are laid out on a page, as a grid of tiles or a list of cards.
class ThreadsLayout extends StatelessWidget {
  const ThreadsLayout({
    super.key,
    required this.grid,
    required this.itemCount,
    required this.itemBuilder,
    this.sideInset = _cardInset,
  });

  /// How far list cards keep from the sides of their own.
  static const double _cardInset = 10;
  static const double _gridSpacing = DashColors.cardGap;

  /// How far tiles and cards are from the sides of the page: a board's are
  /// close to them, a tab's in line with its header.
  final double sideInset;

  final bool grid;
  final int itemCount;
  final NullableIndexedWidgetBuilder itemBuilder;

  @override
  Widget build(BuildContext context) {
    if (!grid) {
      return SliverPadding(
        padding: EdgeInsets.fromLTRB(
          sideInset - _cardInset,
          6,
          sideInset - _cardInset,
          16,
        ),
        sliver: SliverList.builder(
          itemCount: itemCount,
          itemBuilder: itemBuilder,
        ),
      );
    }
    // As wide as the list it's in, which in a wide window can be a pane
    // beside another, not the whole window.
    return SliverLayoutBuilder(
      builder: (BuildContext context, SliverConstraints constraints) {
        final double pageWidth = constraints.crossAxisExtent;
        // Two at least, as on a phone; but in the list's narrow column
        // beside a thread, as on an iPhone Duo open, one, so the tiles have
        // room for their board and title.
        final bool besideThread = DetailPane.maybeOf(context) != null;
        final int columns = besideThread && pageWidth < 340
            ? 1
            : max(2, (pageWidth / 230).floor());
        final double tileWidth =
            (pageWidth - 2 * sideInset - (columns - 1) * _gridSpacing) /
            columns;
        return SliverPadding(
          padding: EdgeInsets.fromLTRB(sideInset, 6, sideInset, 18),
          sliver: SliverGrid.builder(
            itemCount: itemCount,
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: columns,
              crossAxisSpacing: _gridSpacing,
              mainAxisSpacing: _gridSpacing,
              // Only one row of pills under the image, however wide the tile.
              mainAxisExtent:
                  tileWidth / 0.82 -
                  (MediaQuery.textScalerOf(context).scale(25) + 8),
            ),
            itemBuilder: itemBuilder,
          ),
        );
      },
    );
  }
}

/// [threads], each on its tile or card. With [showBoard], those say their board.
class ThreadsView extends StatelessWidget {
  const ThreadsView({
    super.key,
    required this.threads,
    required this.grid,
    this.showBoard = false,
    this.statusOf,
    this.isDimmed,
    this.sideInset = 10,
  });

  /// See [ThreadsLayout.sideInset].
  final double sideInset;

  final List<Post> threads;
  final bool grid;
  final bool showBoard;

  /// Whether each thread is still up, where that's been checked.
  final ThreadStatus Function(Post post)? statusOf;

  /// Which threads are shown faded: those a thread filter would hide, while
  /// the filters are off.
  final bool Function(Post post)? isDimmed;

  @override
  Widget build(BuildContext context) {
    return ThreadsLayout(
      grid: grid,
      sideInset: sideInset,
      itemCount: threads.length,
      itemBuilder: (BuildContext context, int index) {
        final Post post = threads[index];
        final Key key = ValueKey('${post.board}-${post.no}');
        final ThreadStatus status = statusOf?.call(post) ?? ThreadStatus.online;
        final Widget tile = grid
            ? GridPost(
                key: key,
                post: post,
                showBoard: showBoard,
                status: status,
              )
            : ListPost(
                key: key,
                post: post,
                showBoard: showBoard,
                status: status,
              );
        return isDimmed?.call(post) ?? false
            ? Opacity(opacity: 0.35, child: tile)
            : tile;
      },
    );
  }
}
