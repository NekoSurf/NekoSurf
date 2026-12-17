import 'dart:io';
import 'dart:math';

import 'package:flutter_chan/chan/post.dart';

/// The thread as 4chan has it now, [fresh], with the posts [shown] before
/// that 4chan has since deleted, marked so, oldest first. Unless [fresh] is
/// known to be [newer] than [shown], only those older than the newest it
/// has: an answer that's behind can't have the newest.
List<Post> mergeFreshPosts(
  List<Post> shown,
  List<Post> fresh, {
  bool newer = false,
}) {
  if (shown.isEmpty || fresh.isEmpty) {
    return fresh;
  }
  final Set<int> there = <int>{for (final Post post in fresh) post.no};
  final int newest = fresh.map((Post post) => post.no).reduce(max);
  final List<Post> gone = <Post>[
    for (final Post post in shown)
      if (!there.contains(post.no) && (newer || post.no < newest))
        post.markedDeleted,
  ];
  if (gone.isEmpty) {
    return fresh;
  }
  return <Post>[...fresh, ...gone]
    ..sort((Post a, Post b) => a.no.compareTo(b.no));
}

/// Whether [lastModified] is before [than], both as 4chan's headers give
/// them; false if either isn't known.
bool isModifiedBefore(String? lastModified, String? than) {
  if (lastModified == null || than == null) {
    return false;
  }
  try {
    return HttpDate.parse(lastModified).isBefore(HttpDate.parse(than));
  } on FormatException {
    return false;
  } on HttpException {
    return false;
  }
}
