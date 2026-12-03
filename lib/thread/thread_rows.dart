import 'dart:math';

import 'package:flutter_chan/chan/post.dart';
import 'package:flutter_chan/chan/post_text.dart';

class ThreadRow {
  const ThreadRow({
    required this.post,
    required this.path,
    required this.postIndex,
    this.replyCount = 0,
    this.ancestors = const <int>[],
    this.collapsed = false,
    this.isPreview = false,
    this.hidden = false,
    this.newReplies = 0,
    this.isContext = false,
    this.inFullAt,
    this.part = 0,
    this.contextOf,
  });

  final Post post;

  /// This place in the list, as a post can be listed in several.
  final String path;

  /// Where the post is in the thread, oldest first, whatever the row order.
  final int postIndex;

  /// Replies below this post, counting the replies to those replies, and a
  /// post that's there by several routes once.
  final int replyCount;

  /// The posts this one hangs under, outermost first.
  final List<int> ancestors;

  /// It's folded down to its header, with its replies.
  final bool collapsed;

  /// The post is shown in full under another post it quotes, with its replies:
  /// this is a short preview of it, and tapping moves all that here.
  final bool isPreview;

  /// The post is hidden: it's one line saying so, with its replies folded away
  /// below it.
  final bool hidden;

  /// How many unseen posts are hidden below it, while it's folded, hidden or a
  /// preview.
  final int newReplies;

  /// A preview of the post a reply answers, above the reply at the bottom,
  /// where a reply that came while the reader was away is listed: tapping it
  /// goes to that post in the thread, rather than bringing it here.
  final bool isContext;

  /// Where tapping this preview shows the post in full, if not under its
  /// [parent]: [bottom] for a reply that came while the reader was away.
  final int? inFullAt;

  /// The part of the thread it's listed in: 0 for the thread, and each
  /// later one below the one before (see [buildNestedRows]).
  final int part;

  /// For a context row ([isContext]), the reply below it that it's there
  /// for, the first if several share it.
  final int? contextOf;

  int get parent => ancestors.isEmpty ? topLevel : ancestors.last;

  /// The [parent] of a post at the top level of the list.
  static const int topLevel = -1;

  /// Where a reply that came while the reader was away is shown in full, in
  /// `primaryParents`: at the bottom, rather than under a post.
  static const int bottom = -2;
}

double _estimatedTextHeight(Post post) {
  const int charactersPerLine = 50;
  const double lineHeight = 20;
  int lines = 0;
  for (final String line in (post.com ?? '').split('<br>')) {
    lines += 1 + plainText(line).length ~/ charactersPerLine;
  }
  return lines * lineHeight;
}

/// The thread with each reply under the post it answers, like comments.
///
/// [children] says which posts answer which (see `buildReplyChildrenIndex`).
/// Replies to the opening post stay at the top level: nearly every post in a
/// thread is one, and indenting them all would only waste width.
///
/// [positions] says where posts are in the thread, for when [posts] is only a
/// part of it. How deep replies go is only limited by what people post.
///
/// A reply is listed under each post in [children], and at the top level if one
/// of them is the opening post. If it's short, it's simply repeated. If it has
/// replies, an image or a lot of text, it's shown in full, with its replies,
/// under the first of them or the one in [primaryParents], and as a preview
/// ([ThreadRow.isPreview]) under the others. So there's always about one row
/// per quote, however the replies branch.
///
/// A post can have several rows: each folds on its own, by the [ThreadRow.path]
/// in [collapsed]. [unseen] are the posts to count as new when hidden.
///
/// Posts in [hidden] are a line saying so, with their replies folded away; the
/// opening post never is.
///
/// [parts] splits the posts, by the part each is in (0 if it isn't there):
/// part 0 is the thread, and each later one is listed below the one before,
/// so what's unread, or came while the list was open, isn't fitted in among
/// what's been read. A reply is only in full under a post in its own part:
/// under one in an earlier part it's a preview, which shows it in full there
/// when tapped, as other previews do. One that answers only posts in earlier
/// parts is listed in its own part, oldest first, under a preview of the
/// oldest it answers ([ThreadRow.isContext]), shared with the replies to it
/// right after, with its own replies below; once it's tapped in the thread,
/// the one in its part is a preview ([ThreadRow.bottom] in [primaryParents]).
/// A folded post still counts them as new. Without [parts], it's all one.
///
/// Posts not in [treePosts] came while the list was on screen: they're only
/// listed in their own part, at the bottom, not as previews under posts
/// further up, as fitting them in there would move the list under the reader.
List<ThreadRow> buildNestedRows(
  List<Post> posts, {
  required Map<int, List<Post>> children,
  Set<String> collapsed = const <String>{},
  Set<int> hidden = const <int>{},
  Map<int, int> primaryParents = const <int, int>{},
  Set<int> unseen = const <int>{},
  Map<int, int> parts = const <int, int>{},
  Set<int>? treePosts,
  int opReplyCount = 0,
  Map<int, int>? positions,
}) {
  if (posts.isEmpty) {
    return const <ThreadRow>[];
  }

  final int opId = posts.first.no;
  final Map<int, int> postIndex =
      positions ??
      <int, int>{
        for (int index = 0; index < posts.length; index++)
          posts[index].no: index,
      };

  // The part of the thread each post is in.
  int partOf(int postId) => parts[postId] ?? 0;

  bool inTree(Post post) => treePosts == null || treePosts.contains(post.no);

  // Only what's listed can have a reply under it: on a replies page, a reply
  // may also quote a post from outside the branch.
  final Set<int> listed = <int>{for (final Post post in posts) post.no};

  // The replies listed under each post: those in its part, and previews of
  // later ones, unless they came while the list was on screen.
  final Map<int, List<Post>> shown = <int, List<Post>>{
    for (final MapEntry<int, List<Post>> entry in children.entries)
      entry.key: <Post>[
        for (final Post reply in entry.value)
          if (inTree(reply) || partOf(reply.no) == partOf(entry.key)) reply,
      ],
  };

  List<Post> repliesTo(int postId) =>
      postId == opId ? const <Post>[] : shown[postId] ?? const <Post>[];

  final Set<int> nested = <int>{
    for (final MapEntry<int, List<Post>> entry in shown.entries)
      if (entry.key != opId && listed.contains(entry.key))
        for (final Post reply in entry.value) reply.no,
  }..remove(opId);

  final Set<int> answersOp = <int>{
    for (final Post reply in children[opId] ?? const <Post>[]) reply.no,
  };

  // The posts each listed reply answers, other than the opening post.
  final Map<int, List<int>> parentsOf = <int, List<int>>{};
  for (final MapEntry<int, List<Post>> entry in children.entries) {
    if (entry.key != opId && listed.contains(entry.key)) {
      for (final Post reply in entry.value) {
        (parentsOf[reply.no] ??= <int>[]).add(entry.key);
      }
    }
  }

  // Replies in a later part than all the posts they answer: each with the
  // post it's listed under in its part, the oldest it answers.
  final Map<int, int> late = <int, int>{
    for (final Post post in posts)
      if (partOf(post.no) > 0 &&
          !answersOp.contains(post.no) &&
          parentsOf[post.no] != null &&
          !parentsOf[post.no]!.any(
            (int parent) => partOf(parent) == partOf(post.no),
          ))
        post.no: parentsOf[post.no]!.reduce(
          (int a, int b) => (postIndex[a] ?? 0) <= (postIndex[b] ?? 0) ? a : b,
        ),
  };

  final Map<int, Set<int>> below = <int, Set<int>>{};
  Set<int> postsBelow(int postId) {
    return below[postId] ??= <int>{
      for (final Post reply in repliesTo(postId)) ...<int>[
        reply.no,
        ...postsBelow(reply.no),
      ],
    };
  }

  final Map<int, int> quoteCounts = <int, int>{};
  for (final MapEntry<int, List<Post>> entry in shown.entries) {
    if (entry.key == opId || listed.contains(entry.key)) {
      for (final Post reply in entry.value) {
        quoteCounts[reply.no] = (quoteCounts[reply.no] ?? 0) + 1;
      }
    }
  }

  bool isPreviewedWhenRepeated(Post post) {
    final int quotes = quoteCounts[post.no] ?? 0;
    return quotes > 1 &&
        (repliesTo(post.no).isNotEmpty ||
            post.hasFile ||
            _estimatedTextHeight(post) > 100 * max(quotes, 3));
  }

  // Where each post is shown in full: where the list first comes to it, whether
  // or not that's folded at the moment, so folding moves nothing elsewhere.
  final Map<int, int> firstParents = <int, int>{};
  bool isPreviewUnder(int postId, int parent) {
    int? primary = primaryParents[postId];
    // From a visit it came during; it's in the thread like any other now.
    if (primary == ThreadRow.bottom && !late.containsKey(postId)) {
      primary = null;
    }
    if (primary != null) {
      return primary != parent;
    }
    // Shown in full in its own part, below.
    if (parent != ThreadRow.topLevel && partOf(parent) < partOf(postId)) {
      return true;
    }
    final int? first = firstParents[postId];
    return first != null && first != parent;
  }

  /// A late reply shown in full at the bottom, as it is till it's tapped
  /// in the thread.
  bool atBottom(int postId) {
    final int? primary = primaryParents[postId];
    return late.containsKey(postId) &&
        (primary == null || primary == ThreadRow.bottom);
  }

  void findFirstParents(Post post, int parent) {
    final int id = post.no;
    // Never in full under a post in an earlier part.
    if (isPreviewedWhenRepeated(post) &&
        (parent == ThreadRow.topLevel || partOf(parent) >= partOf(id))) {
      firstParents.putIfAbsent(id, () => parent);
    }
    if (isPreviewUnder(id, parent)) {
      return;
    }
    for (final Post reply in repliesTo(id)) {
      if (!atBottom(reply.no)) {
        findFirstParents(reply, id);
      }
    }
  }

  final List<ThreadRow> rows = <ThreadRow>[];

  // [prefix] keeps the paths at the bottom apart from those in the thread.
  void add(
    Post post,
    List<int> ancestors, {
    bool inFull = false,
    bool asPreview = false,
    int? inFullAt,
    String prefix = '',
    required int part,
  }) {
    final int id = post.no;
    final String path = prefix + <int>[...ancestors, id].join('/');
    final bool isPreview =
        asPreview ||
        !inFull &&
            isPreviewUnder(
              id,
              ancestors.isEmpty ? ThreadRow.topLevel : ancestors.last,
            );
    final bool isHidden = id != opId && hidden.contains(id);
    final bool isCollapsed =
        !isPreview && !isHidden && id != opId && collapsed.contains(path);
    final bool showsReplies = !isCollapsed && !isPreview && !isHidden;

    rows.add(
      ThreadRow(
        post: post,
        path: path,
        postIndex: postIndex[id] ?? 0,
        replyCount: id == opId ? opReplyCount : postsBelow(id).length,
        ancestors: ancestors,
        collapsed: isCollapsed,
        isPreview: isPreview && !isHidden,
        hidden: isHidden,
        newReplies: showsReplies
            ? 0
            : postsBelow(id).where(unseen.contains).length,
        inFullAt: isPreview ? inFullAt : null,
        part: part,
      ),
    );

    if (!showsReplies) {
      return;
    }
    final List<int> belowThis = <int>[...ancestors, id];
    for (final Post reply in repliesTo(id)) {
      if (!atBottom(reply.no)) {
        add(reply, belowThis, prefix: prefix, part: part);
      } else if (!hidden.contains(reply.no)) {
        add(reply, belowThis, asPreview: true, prefix: prefix, part: part);
      }
    }
  }

  final Map<int, Post> byId = <int, Post>{
    for (final Post post in posts) post.no: post,
  };

  /// A late reply in its part, under a preview of the post it answers,
  /// unless the one before it [shares] that.
  void addLate(Post post, {required bool shares}) {
    final int parent = late[post.no]!;
    final int part = partOf(post.no);
    final Post? answered = byId[parent];
    if (answered != null && !shares) {
      // What's hidden stays out of sight here too.
      final bool isHidden = parent != opId && hidden.contains(parent);
      rows.add(
        ThreadRow(
          post: answered,
          path: 'context:${post.no}',
          postIndex: postIndex[parent] ?? 0,
          replyCount: postsBelow(parent).length,
          isPreview: !isHidden,
          hidden: isHidden,
          isContext: true,
          part: part,
          contextOf: post.no,
        ),
      );
    }
    final List<int> under = answered == null ? const <int>[] : <int>[parent];
    if (atBottom(post.no)) {
      add(post, under, inFull: true, prefix: 'new:', part: part);
    } else {
      add(
        post,
        under,
        asPreview: true,
        inFullAt: ThreadRow.bottom,
        prefix: 'new:',
        part: part,
      );
    }
  }

  // Each part after the one before, and in the order they were posted in
  // it, with its late replies among its other posts.
  final List<Post> inOrder = <Post>[
    for (final Post post in posts)
      if (late.containsKey(post.no) ||
          !nested.contains(post.no) ||
          answersOp.contains(post.no))
        post,
  ];
  final List<int> partsListed = <int>{
    for (final Post post in inOrder) partOf(post.no),
  }.toList()..sort();
  final List<Post> topLevel = <Post>[
    for (final int part in partsListed)
      for (final Post post in inOrder)
        if (partOf(post.no) == part) post,
  ];
  for (final Post post in topLevel) {
    if (atBottom(post.no)) {
      for (final Post reply in repliesTo(post.no)) {
        findFirstParents(reply, post.no);
      }
    } else if (!late.containsKey(post.no)) {
      findFirstParents(post, ThreadRow.topLevel);
    }
  }
  // The post the late reply just listed answers, and its part, to share its
  // preview.
  ({int answered, int part})? context;
  for (final Post post in topLevel) {
    final int? answered = late[post.no];
    if (answered != null) {
      final ({int answered, int part}) here = (
        answered: answered,
        part: partOf(post.no),
      );
      addLate(post, shares: here == context);
      context = here;
    } else {
      add(post, const <int>[], part: partOf(post.no));
      context = null;
    }
  }

  return rows;
}

/// The parts of the posts that [arrived] while the list was on screen, oldest
/// first, given the [parts] of those listed so far (see [buildNestedRows]).
///
/// They go in the last part, until a row of it has been on screen
/// ([shownParts]): after that, in a part of their own below it, so they're
/// never fitted in among what's been read. A reply to a post on the way to
/// the [lastRow] (or to the [lastRow]'s own, if its replies are listed under
/// it), or to one that arrived with it, goes in the same part as that, so
/// it's listed under it, at the end: a conversation going on at the bottom
/// stays in one branch, rather than a preview above each reply.
Map<int, int> partsOfArrivals(
  List<int> arrived, {
  required Map<int, int> parts,
  required Map<int, List<Post>> children,
  required int opId,
  required ThreadRow? lastRow,
  required Set<int> shownParts,
}) {
  final int last = parts.values.fold(0, max);
  final int live = last > 0 && !shownParts.contains(last) ? last : last + 1;
  final Set<int> arriving = arrived.toSet();
  final Map<int, List<int>> parentsOf = <int, List<int>>{};
  for (final MapEntry<int, List<Post>> entry in children.entries) {
    if (entry.key == opId) {
      continue;
    }
    for (final Post reply in entry.value) {
      if (arriving.contains(reply.no)) {
        (parentsOf[reply.no] ??= <int>[]).add(entry.key);
      }
    }
  }
  final Set<int> trailing = lastRow == null || lastRow.isContext
      ? const <int>{}
      : <int>{
          ...lastRow.ancestors,
          // Its own post only if its replies are listed under it, rather
          // than folded away, hidden, or under the post in full further up.
          if (!lastRow.isPreview && !lastRow.collapsed && !lastRow.hidden)
            lastRow.post.no,
        };
  final Map<int, int> placed = <int, int>{};
  for (final int post in arrived) {
    final List<int>? parents = parentsOf[post];
    final int? parent = parents != null && parents.length == 1
        ? parents.single
        : null;
    placed[post] = parent == null
        ? live
        : placed[parent] ??
              (trailing.contains(parent) ? lastRow!.part : live);
  }
  return placed;
}

/// The posts only listed below [hidden] ones: every post each answers, but
/// the opening post, is hidden or only below hidden ones itself, so they
/// can't be read where they are. [children] is as in [buildNestedRows].
Set<int> postsOnlyBelow(
  Set<int> hidden,
  List<Post> posts, {
  required Map<int, List<Post>> children,
}) {
  if (hidden.isEmpty || posts.isEmpty) {
    return const <int>{};
  }
  final int opId = posts.first.no;
  final Set<int> listed = <int>{for (final Post post in posts) post.no};
  final Set<int> answersOp = <int>{
    for (final Post reply in children[opId] ?? const <Post>[]) reply.no,
  };
  final Map<int, List<int>> parentsOf = <int, List<int>>{};
  for (final MapEntry<int, List<Post>> entry in children.entries) {
    if (entry.key != opId && listed.contains(entry.key)) {
      for (final Post reply in entry.value) {
        (parentsOf[reply.no] ??= <int>[]).add(entry.key);
      }
    }
  }
  final Set<int> below = <int>{};
  // Oldest first: a post only answers older ones.
  for (final Post post in posts) {
    final List<int>? parents = parentsOf[post.no];
    if (post.no == opId ||
        answersOp.contains(post.no) ||
        hidden.contains(post.no) ||
        parents == null) {
      continue;
    }
    if (parents.every((int p) => hidden.contains(p) || below.contains(p))) {
      below.add(post.no);
    }
  }
  return below;
}

/// Whether [path] is a row's at the bottom, for a reply listed in a later part
/// than the post it answers; see [buildNestedRows].
bool isLatePath(String path) =>
    path.startsWith('new:') || path.startsWith('context:');

/// The thread with every post in the order it was posted, for
/// [ThreadLayout.flat].
///
/// [replyCounts] says how many replies are below each post, wherever they're
/// listed, and [positions] where posts are in the thread, for when [posts] is
/// only a part of it. A post in [collapsed] folds on its own, as its replies
/// aren't below it here; the first one, the post the list is about, doesn't.
/// Neither is it [hidden], whatever the others are.
List<ThreadRow> buildFlatRows(
  List<Post> posts, {
  required Map<int, int> replyCounts,
  Set<String> collapsed = const <String>{},
  Set<int> hidden = const <int>{},
  Map<int, int>? positions,
}) {
  return <ThreadRow>[
    for (int index = 0; index < posts.length; index++)
      ThreadRow(
        post: posts[index],
        path: '${posts[index].no}',
        postIndex: positions?[posts[index].no] ?? index,
        replyCount: replyCounts[posts[index].no] ?? 0,
        collapsed:
            index > 0 &&
            !hidden.contains(posts[index].no) &&
            collapsed.contains('${posts[index].no}'),
        hidden: index > 0 && hidden.contains(posts[index].no),
      ),
  ];
}
