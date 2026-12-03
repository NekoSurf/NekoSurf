import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_chan/chan/post.dart';
import 'package:path_provider/path_provider.dart';

/// A thread as it was when it last loaded, and the archive it came from,
/// if it was read from one (its [ThreadArchive.name]); [lastModified] is
/// when 4chan last changed it then (its Last-Modified header), to ask only
/// for what changed since.
typedef ThreadCopy = ({
  List<Post> posts,
  DateTime savedAt,
  String? source,
  String? lastModified,
});

/// The text of each thread saved for offline, as it last loaded, one file
/// each, so it can still be read without a connection, or once 4chan has
/// deleted it. Its images and videos are kept with the rest of what's saved
/// ([OfflineThreads]). Which are kept is up to [tidy]'s caller.
class ThreadStore {
  ThreadStore(this._directory);

  /// The app's store; tests put theirs somewhere else.
  static ThreadStore instance = ThreadStore(
    () async => Directory(
      '${(await getApplicationSupportDirectory()).path}/thread_copies',
    ),
  );

  final Future<Directory> Function() _directory;

  /// Writes of the same thread one after another, so an older one can't land
  /// last.
  final Map<String, Future<void>> _writing = <String, Future<void>>{};

  /// For each [tidy] going on, the copies kept since it started: a thread
  /// saved meanwhile isn't in what it was told to keep.
  final List<Set<String>> _keptWhileTidying = <Set<String>>[];

  static String _fileName(String board, int thread) => '${board}_$thread.json';

  Future<File> _file(String board, int thread) async =>
      File('${(await _directory()).path}/${_fileName(board, thread)}');

  /// Keeps [posts] as [board]'s [thread], in place of the copy before: as
  /// they are now, or as they were at [savedAt] when that's when they were
  /// loaded; from the archive named [source], if they came from one, or
  /// from 4chan as it was at [lastModified].
  Future<void> keep(
    String board,
    int thread,
    List<Post> posts, {
    DateTime? savedAt,
    String? source,
    String? lastModified,
  }) {
    if (posts.isEmpty) {
      return Future<void>.value();
    }
    for (final Set<String> kept in _keptWhileTidying) {
      kept.add(_fileName(board, thread));
    }
    return _after(board, thread, (File file) async {
      await file.parent.create(recursive: true);
      final String encoded = await compute(encodeThreadCopy, (
        posts: posts,
        savedAt: savedAt ?? DateTime.now(),
        source: source,
        lastModified: lastModified,
      ));
      // Whole or not at all: a copy cut short can't be read.
      final File partial = File('${file.path}.part');
      await partial.writeAsString(encoded, flush: true);
      await partial.rename(file.path);
    });
  }

  /// Runs [write] on the thread's file once the writes before it are done.
  Future<void> _after(
    String board,
    int thread,
    Future<void> Function(File file) write,
  ) {
    final String key = _fileName(board, thread);
    final Future<void> done = (_writing[key] ?? Future<void>.value()).then((
      _,
    ) async {
      try {
        await write(await _file(board, thread));
      } catch (e) {
        debugPrint('Could not keep a copy of the thread: $e');
      }
    });
    _writing[key] = done;
    unawaited(
      done.whenComplete(() {
        if (identical(_writing[key], done)) {
          _writing.remove(key);
        }
      }),
    );
    return done;
  }

  /// The copy of [board]'s [thread]; null if there's none.
  Future<ThreadCopy?> read(String board, int thread) async {
    try {
      await _writing[_fileName(board, thread)];
      final File file = await _file(board, thread);
      if (!await file.exists()) {
        return null;
      }
      return await compute(decodeThreadCopy, (
        body: await file.readAsString(),
        board: board,
      ));
    } catch (e) {
      debugPrint('Could not read the copy of the thread: $e');
      return null;
    }
  }

  /// Deletes the copies of all threads but [keep] (`board/number`), as those
  /// of threads opened before, which versions before kept for a while too.
  /// Copies cut short as they were written go too, and those kept meanwhile
  /// stay.
  Future<void> tidy(Set<String> keep) async {
    final Set<String> kept = <String>{
      for (final String key in keep) '${key.replaceFirst('/', '_')}.json',
    };
    _keptWhileTidying.add(kept);
    try {
      final Directory dir = await _directory();
      if (!await dir.exists()) {
        return;
      }
      await for (final FileSystemEntity entity in dir.list()) {
        final String name = entity.uri.pathSegments.last;
        if (entity is File && name.endsWith('.json.part')) {
          // Left by a write the app didn't get to finish.
          final String copy = name.substring(0, name.length - '.part'.length);
          await _writing[copy];
          if (!_writing.containsKey(copy) && await entity.exists()) {
            await entity.delete();
          }
          continue;
        }
        if (entity is! File || !name.endsWith('.json') || kept.contains(name)) {
          continue;
        }
        // A copy being written is finished first.
        await _writing[name];
        if (!kept.contains(name)) {
          await entity.delete();
        }
      }
    } catch (e) {
      debugPrint('Could not tidy up the copies of threads: $e');
    } finally {
      _keptWhileTidying.remove(kept);
    }
  }
}

/// [copy] as it's kept in a file.
String encodeThreadCopy(ThreadCopy copy) => json.encode(<String, dynamic>{
  'saved': copy.savedAt.millisecondsSinceEpoch,
  'source': ?copy.source,
  'modified': ?copy.lastModified,
  'posts': <Map<String, dynamic>>[
    for (final Post post in copy.posts) post.toJson(),
  ],
});

/// A copy of a [file] of [encodeThreadCopy]'s, of a thread on its board.
ThreadCopy decodeThreadCopy(({String body, String board}) file) {
  final Map<String, dynamic> decoded =
      json.decode(file.body) as Map<String, dynamic>;
  return (
    posts: <Post>[
      for (final dynamic post in decoded['posts'] as List<dynamic>)
        Post.fromJson(post as Map<String, dynamic>, file.board),
    ],
    savedAt: DateTime.fromMillisecondsSinceEpoch(decoded['saved'] as int),
    source: decoded['source'] as String?,
    lastModified: decoded['modified'] as String?,
  );
}
