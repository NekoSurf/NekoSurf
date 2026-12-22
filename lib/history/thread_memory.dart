import 'dart:convert';

/// What's remembered about a thread that's been open.
class ThreadMemory {
  ThreadMemory({
    this.newestPost,
    this.firstNewestPost,
    this.knownReplies,
    this.bottomAfter,
    Set<int>? unseen,
    Set<String>? folded,
    Map<int, int>? primaryParents,
    Set<int>? hiddenPosts,
    Set<String>? hiddenIds,
    Set<int>? hiddenConversations,
    this.topPost,
    this.topPath,
    this.topAlignment,
    DateTime? lastRead,
    DateTime? changedAt,
  }) : unseen = unseen ?? <int>{},
       folded = folded ?? <String>{},
       primaryParents = primaryParents ?? <int, int>{},
       hiddenPosts = hiddenPosts ?? <int>{},
       hiddenIds = hiddenIds ?? <String>{},
       hiddenConversations = hiddenConversations ?? <int>{},
       lastRead = lastRead ?? DateTime.now(),
       changedAt = changedAt ?? lastRead ?? DateTime.now();

  factory ThreadMemory.fromJson(Map<String, dynamic> json) {
    return ThreadMemory(
      newestPost: json['newest'] as int?,
      firstNewestPost: json['firstNewest'] as int?,
      knownReplies: json['replies'] as int?,
      bottomAfter: json['below'] as int?,
      unseen: (json['unseen'] as List<dynamic>?)?.cast<int>().toSet(),
      folded: (json['folded'] as List<dynamic>?)?.cast<String>().toSet(),
      primaryParents: (json['primary'] as Map<String, dynamic>?)?.map(
        (String post, dynamic parent) =>
            MapEntry<int, int>(int.parse(post), parent as int),
      ),
      hiddenPosts: (json['hidden'] as List<dynamic>?)?.cast<int>().toSet(),
      hiddenIds: (json['hiddenIds'] as List<dynamic>?)?.cast<String>().toSet(),
      hiddenConversations: (json['hiddenConversations'] as List<dynamic>?)
          ?.cast<int>()
          .toSet(),
      topPost: json['topPost'] as int?,
      topPath: json['topPath'] as String?,
      topAlignment: (json['topAlignment'] as num?)?.toDouble(),
      lastRead: DateTime.tryParse(json['lastRead'] as String? ?? ''),
      changedAt: DateTime.tryParse(json['changedAt'] as String? ?? ''),
    );
  }

  int? newestPost;

  /// The newest post when it was first read: those after it are new, the
  /// rest of [unseen] were there but not read. Null if it was first read
  /// before this was kept, when [unseen] only held new posts.
  int? firstNewestPost;

  /// How many replies the thread had when it was last loaded.
  int? knownReplies;

  /// The posts after this one are listed below the thread, rather than in
  /// it: at first, those that came after the first read; null in records
  /// from before, which have all in the thread. It only moves on, to the
  /// newest post noted before, when a thread opens with something new to
  /// list there and everything there before has been read (see
  /// [WatchedPostsProvider.openThread]), so the list keeps its shape till
  /// then, and the reader's place in it.
  int? bottomAfter;

  /// Posts that haven't been on screen: those there when it was first read,
  /// other than the opening post, and those posted since.
  final Set<int> unseen;

  /// The rows folded, and where posts were moved to show in full, by their
  /// place in the nested list.
  final Set<String> folded;
  final Map<int, int> primaryParents;

  /// Posts hidden in it one by one, and the IDs whose posts are.
  final Set<int> hiddenPosts;
  final Set<String> hiddenIds;

  /// Posts hidden along with every reply below them, those to come as well.
  final Set<int> hiddenConversations;

  /// The row at the top of the screen, and how far down the screen it starts.
  int? topPost;
  String? topPath;
  double? topAlignment;

  /// When it was last open, to forget it after a while.
  DateTime lastRead;

  /// When anything in it last changed, on any device: iCloud sync keeps the
  /// newest.
  DateTime changedAt;

  Map<String, dynamic> toJson() {
    return {
      if (newestPost != null) 'newest': newestPost,
      if (firstNewestPost != null) 'firstNewest': firstNewestPost,
      if (knownReplies != null) 'replies': knownReplies,
      if (bottomAfter != null) 'below': bottomAfter,
      'unseen': unseen.toList(),
      'folded': folded.toList(),
      'primary': <String, int>{
        for (final MapEntry<int, int> entry in primaryParents.entries)
          '${entry.key}': entry.value,
      },
      if (hiddenPosts.isNotEmpty) 'hidden': hiddenPosts.toList(),
      if (hiddenIds.isNotEmpty) 'hiddenIds': hiddenIds.toList(),
      if (hiddenConversations.isNotEmpty)
        'hiddenConversations': hiddenConversations.toList(),
      if (topPost != null) 'topPost': topPost,
      if (topPath != null) 'topPath': topPath,
      if (topAlignment != null) 'topAlignment': topAlignment,
      'lastRead': lastRead.toIso8601String(),
      'changedAt': changedAt.toIso8601String(),
    };
  }

  /// What's known of the thread here and on another device ([other]), as
  /// one: a post's read if it's been read on either, as long as both had it;
  /// one only one of them had takes what that one says. The newest post is
  /// the newer of the two, so it only goes forward, as does what's listed
  /// below the thread. Where it was left, what's folded and what's hidden
  /// come from the one changed last.
  ThreadMemory mergedWith(ThreadMemory other) {
    // The same on each device, even when both changed at once, so they
    // come to the same.
    final ThreadMemory newer = other.changedAt.isAfter(changedAt)
        ? other
        : changedAt.isAfter(other.changedAt)
        ? this
        : _key(other).compareTo(_key(this)) > 0
        ? other
        : this;
    bool knows(ThreadMemory memory, int post) =>
        memory.newestPost != null && post <= memory.newestPost!;
    final Set<int> unseen = <int>{
      for (final int post in <int>{...this.unseen, ...other.unseen})
        if (knows(this, post) && knows(other, post)
            ? this.unseen.contains(post) && other.unseen.contains(post)
            : knows(this, post)
            ? this.unseen.contains(post)
            : knows(other, post)
            ? other.unseen.contains(post)
            : this.unseen.contains(post) && other.unseen.contains(post))
          post,
    };
    int? larger(int? a, int? b) => a == null ? b : (b == null || a > b ? a : b);
    int? smaller(int? a, int? b) =>
        a == null ? b : (b == null || a < b ? a : b);
    final int? newest = larger(newestPost, other.newestPost);
    return ThreadMemory(
      newestPost: newest,
      firstNewestPost: smaller(firstNewestPost, other.firstNewestPost),
      // As of the one that knew the most posts.
      knownReplies: (other.newestPost ?? 0) > (newestPost ?? 0)
          ? other.knownReplies ?? knownReplies
          : (newestPost ?? 0) > (other.newestPost ?? 0)
          ? knownReplies ?? other.knownReplies
          : larger(knownReplies, other.knownReplies),
      bottomAfter: larger(bottomAfter, other.bottomAfter),
      unseen: unseen,
      folded: Set<String>.of(newer.folded),
      primaryParents: Map<int, int>.of(newer.primaryParents),
      hiddenPosts: Set<int>.of(newer.hiddenPosts),
      hiddenIds: Set<String>.of(newer.hiddenIds),
      hiddenConversations: Set<int>.of(newer.hiddenConversations),
      topPost: newer.topPost,
      topPath: newer.topPath,
      topAlignment: newer.topAlignment,
      lastRead: lastRead.isAfter(other.lastRead) ? lastRead : other.lastRead,
      changedAt: newer.changedAt,
    );
  }

  /// Whether [other] says the same of the thread.
  bool isSameAs(ThreadMemory other) => _key(this) == _key(other);

  static String _key(ThreadMemory memory) =>
      jsonEncode(_sorted(memory.toJson()));

  static Map<String, dynamic> _sorted(Map<String, dynamic> json) =>
      <String, dynamic>{
        for (final MapEntry<String, dynamic> entry in json.entries)
          entry.key: entry.value is List
              ? (List<Object?>.of(entry.value as List)
                  ..sort((Object? a, Object? b) => '$a'.compareTo('$b')))
              : entry.value is Map
              ? Map<String, dynamic>.fromEntries(
                  (entry.value as Map<String, dynamic>).entries.toList()
                    ..sort((a, b) => a.key.compareTo(b.key)),
                )
              : entry.value,
      };
}
