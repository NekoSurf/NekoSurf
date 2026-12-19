import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_chan/chan/api.dart';
import 'package:flutter_chan/chan/fresh_posts.dart';
import 'package:flutter_chan/chan/post.dart';
import 'package:flutter_chan/chan/post_text.dart';
import 'package:flutter_chan/history/thread_store.dart';
import 'package:flutter_chan/media/image_cache.dart';
import 'package:flutter_chan/media/local_media.dart';
import 'package:flutter_chan/media/video_server.dart';
import 'package:flutter_chan/saved/downloads.dart';
import 'package:path_provider/path_provider.dart';

/// A thread saved for offline: its images and videos, each with its
/// thumbnail, in a folder of its own. Its text is in the [ThreadStore], kept
/// for as long as it's saved.
class OfflineThread {
  OfflineThread({
    required this.board,
    required this.no,
    required this.title,
    required this.savedAt,
    required this.files,
    required this.bytes,
    required this.missing,
    this.com,
    this.thumbnailName,
    this.unfinished = false,
  });

  factory OfflineThread.fromJson(Map<String, dynamic> json) => OfflineThread(
    board: json['board'] as String,
    no: json['no'] as int,
    title: json['title'] as String? ?? '',
    com: json['com'] as String?,
    thumbnailName: json['thumb'] as String?,
    savedAt: DateTime.fromMillisecondsSinceEpoch(json['saved'] as int),
    files: (json['files'] as Map<String, dynamic>).cast<String, String>(),
    bytes: json['bytes'] as int? ?? 0,
    missing: json['missing'] as int? ?? 0,
    unfinished: json['unfinished'] as bool? ?? false,
  );

  final String board;
  final int no;
  final String title;
  final String? com;

  /// The opening post's thumbnail, to show the thread in a list.
  final String? thumbnailName;
  final DateTime savedAt;

  /// Each file's name in the thread's folder, by its address on 4chan.
  final Map<String, String> files;

  /// What the files take up.
  final int bytes;

  /// How many files couldn't be downloaded the last time it was saved.
  final int missing;

  /// Whether saving it was cut short, as when the app was closed meanwhile:
  /// it carries on at the next launch.
  final bool unfinished;

  String get key => OfflineThreads.keyOf(board, no);

  /// What to call it in a list: its subject, or else its first post's text
  /// or its number.
  String get headline {
    final String subject = plainText(title).trim();
    final String body = plainText(com ?? '').trim();
    return subject.isNotEmpty ? subject : (body.isNotEmpty ? body : 'No.$no');
  }

  /// How many images and videos it has, without their thumbnails.
  int get mediaCount =>
      files.values.toSet().where((name) => !name.endsWith('s.jpg')).length;

  /// What's known of the thread's opening post.
  Post toPost() => Post.remembered(
    board: board,
    no: no,
    sub: title.isEmpty ? null : title,
    com: com,
    thumbnailName: thumbnailName,
  );

  Map<String, dynamic> toJson() => <String, dynamic>{
    'board': board,
    'no': no,
    'title': title,
    'com': com,
    'thumb': thumbnailName,
    'saved': savedAt.millisecondsSinceEpoch,
    'files': files,
    'bytes': bytes,
    'missing': missing,
    if (unfinished) 'unfinished': true,
  };
}

/// What saving a thread for offline came to.
typedef OfflineSaveResult = ({int saved, int failed});

/// What updating the threads saved for offline came to: how many [threads]
/// had [posts] new since, and how many couldn't be asked ([failed]).
typedef OfflineUpdateResult = ({int threads, int posts, int failed});

/// Asks 4chan what's changed in a thread since [lastModified], as
/// [fetchThreadUpdate] does.
typedef ThreadFetch =
    Future<ThreadUpdate> Function(
      String board,
      int thread, {
      String? lastModified,
    });

typedef _NextSave = ({
  List<Post> posts,
  DateTime? copiedAt,
  String? source,
  String? lastModified,
  bool inBackground,
  Completer<OfflineSaveResult> done,
});

/// The threads saved for offline, kept in a folder each until they're
/// removed, so they open with their images and videos without a connection.
/// Images and videos are looked up here first ([fileFor]).
class OfflineThreads extends ChangeNotifier {
  @visibleForTesting
  OfflineThreads(
    this._root, {
    ThreadFetch fetch = fetchThreadUpdate,
    this.updateGap = const Duration(seconds: 1),
  }) : _fetch = fetch {
    // Media finds what's saved here, in whichever [instance] is the app's.
    localMediaLookup = _fileForApp;
    localMediaLoaded = _loadedForApp;
  }

  static Future<void> _loadedForApp() => instance.whenLoaded();

  static File? _fileForApp(String url) => instance.fileFor(url);

  /// The app's; tests make their own.
  static OfflineThreads instance = OfflineThreads(
    () async => Directory(
      '${(await getApplicationSupportDirectory()).path}/offline_threads',
    ),
  );

  final Future<Directory> Function() _root;

  final ThreadFetch _fetch;

  /// Between asking 4chan about one thread and the next, as 4chan asks of
  /// apps: at most one request a second.
  @visibleForTesting
  final Duration updateGap;

  /// Files being downloaded at once.
  static const int _parallel = 2;

  static const String _manifest = 'thread.json';

  /// Where versions before the [ThreadStore] kept the thread's text, as
  /// [encodeThreadCopy] writes it.
  static const String _oldText = 'posts.json';

  final Map<String, OfflineThread> _threads = <String, OfflineThread>{};

  /// Every saved file's path, by its address on 4chan.
  final Map<String, String> _paths = <String, String>{};

  /// Every saved file's path, by its name (`<tim>.jpg`, `<tim>s.jpg`), which
  /// is the same on 4chan and the archives: a thread read from an archive
  /// finds the files saved from 4chan, and the other way round.
  final Map<String, String> _byName = <String, String>{};

  static String _nameOf(String url) =>
      Uri.tryParse(url)?.pathSegments.lastOrNull ?? url;

  /// How far along each thread being saved is, from 0 to 1.
  final Map<String, double> _saving = <String, double>{};

  /// Those of them being saved in the background, as an open thread's new
  /// files are: how far along isn't shown.
  final Set<String> _inBackground = <String>{};

  /// What to save once the save going on of each thread is done: it was
  /// asked to be saved again meanwhile, with these posts.
  final Map<String, _NextSave> _next = <String, _NextSave>{};

  /// Newest first.
  List<OfflineThread> get threads =>
      _threads.values.toList()..sort((a, b) => b.savedAt.compareTo(a.savedAt));

  /// What every saved thread takes up.
  int get bytes => bytesOf(_threads.values);

  /// What [threads] take up.
  static int bytesOf(Iterable<OfflineThread> threads) =>
      threads.fold(0, (int sum, OfflineThread t) => sum + t.bytes);

  static String keyOf(String board, int no) => '$board/$no';

  OfflineThread? thread(String board, int no) => _threads[keyOf(board, no)];

  bool isSaved(String board, int no) => _threads.containsKey(keyOf(board, no));

  /// How far along saving [board]'s [no] is, from 0 to 1, while it's saved,
  /// unless that's in the background.
  double? savingProgress(String board, int no) {
    final String key = keyOf(board, no);
    return _inBackground.contains(key) ? null : _saving[key];
  }

  /// The threads being saved now (`board/number`), listed or not yet.
  Iterable<String> get savingKeys => _saving.keys;

  /// Saved threads whose list of what's in them couldn't be read
  /// (`board/number`): their files are kept as they are, and so is their
  /// text, as a later version may read them.
  Iterable<String> get unreadableKeys => _unreadable;
  final Set<String> _unreadable = <String>{};

  /// The saved copy of what's at [url], on 4chan or an archive, if a saved
  /// thread has it.
  File? fileFor(String url) {
    final String? path = _paths[url] ?? _byName[_nameOf(url)];
    return path == null ? null : File(path);
  }

  /// Whether some file of [posts] isn't saved yet, as for new posts in a
  /// thread saved before they came, or one that failed. A post 4chan deleted
  /// can't have its files saved any more.
  bool lacksFilesOf(List<Post> posts) => posts.any(
    (Post post) =>
        post.hasFile &&
        !post.deleted &&
        (fileFor(post.fileUrl) == null || fileFor(post.thumbnailUrl) == null),
  );

  /// Whether [board]'s [no] is saved for offline, or may be, as it isn't
  /// known yet which threads are ([isLoaded]).
  bool mayBeSaved(String board, int no) => isSaved(board, no) || !isLoaded;

  /// The thread [board]'s [no], open, now shows [posts], after [before]
  /// (empty as it opens), from the archive named [source], or from 4chan as
  /// it was at [lastModified]. Saved for offline, it keeps its text, unless
  /// [keepText] is false as that's kept already, and saves the files it
  /// hasn't yet in the background, of posts that came since or failed
  /// before. Only saved threads keep their text: while it isn't known yet
  /// which are, one that had its text kept as it opened ([wasKept]) keeps it
  /// up to date, as it may be one.
  void threadChanged(
    String board,
    int no,
    List<Post> before,
    List<Post> posts, {
    required bool wasKept,
    bool keepText = true,
    String? source,
    String? lastModified,
  }) {
    final bool saved = isSaved(board, no);
    if (keepText && (saved || (wasKept && !isLoaded))) {
      unawaited(
        ThreadStore.instance.keep(
          board,
          no,
          posts,
          source: source,
          lastModified: lastModified,
        ),
      );
    }
    if (before.isNotEmpty && saved && lacksFilesOf(posts)) {
      unawaited(
        save(
          posts,
          source: source,
          lastModified: lastModified,
          inBackground: true,
        ),
      );
    }
  }

  Future<Directory> _folderOf(String board, int no) async =>
      Directory('${(await _root()).path}/${board}_$no');

  /// Whether what was saved before has been read ([load]): until then, which
  /// threads are saved isn't known.
  bool get isLoaded => _loaded;
  bool _loaded = false;

  /// Reads what was saved before, and carries on with saves cut short.
  /// Meant for launch, and to try again if that failed.
  Future<void> load() =>
      _loading ??= _load().whenComplete(() => _loading = null);
  Future<void>? _loading;

  /// Waits till it's known which threads are saved, while [load] reads them,
  /// as at launch, for at most [atMost]: until then, their files aren't
  /// found ([fileFor]), and were downloaded again, or failed offline.
  Future<void> whenLoaded({
    Duration atMost = const Duration(seconds: 3),
  }) async {
    final Future<void>? loading = _loading;
    if (loading != null) {
      await loading.timeout(atMost, onTimeout: () {});
    }
  }

  Future<void> _load() async {
    if (_loaded) {
      return;
    }
    try {
      await _read();
      _loaded = true;
    } catch (e) {
      debugPrint('Could not read the threads saved for offline: $e');
    }
    notifyListeners();
    for (final OfflineThread thread in threads) {
      if (thread.unfinished) {
        unawaited(_resume(thread));
      }
    }
  }

  Future<void> _resume(OfflineThread thread) async {
    final ThreadCopy? saved = await ThreadStore.instance.read(
      thread.board,
      thread.no,
    );
    if (saved != null && saved.posts.isNotEmpty) {
      await save(
        saved.posts,
        copiedAt: saved.savedAt,
        source: saved.source,
        lastModified: saved.lastModified,
      );
    }
  }

  /// Folders without a list of what's in them are left alone this long:
  /// a save may be starting there.
  static const Duration _unlistedGrace = Duration(days: 1);

  Future<void> _read() async {
    _unreadable.clear();
    final Directory root = await _root();
    if (!await root.exists()) {
      return;
    }
    await for (final FileSystemEntity entity in root.list()) {
      if (entity is! Directory) {
        continue;
      }
      final File manifest = File('${entity.path}/$_manifest');
      if (!await manifest.exists()) {
        // A save that never got as far as its first files, long ago.
        final bool saving = _saving.keys.any(
          (key) => entity.path.endsWith('/${key.replaceFirst('/', '_')}'),
        );
        final DateTime changed = (await entity.stat()).modified;
        if (!saving && DateTime.now().difference(changed) > _unlistedGrace) {
          await entity.delete(recursive: true);
        }
        continue;
      }
      try {
        final OfflineThread thread = OfflineThread.fromJson(
          json.decode(await manifest.readAsString()) as Map<String, dynamic>,
        );
        if (_threads.containsKey(thread.key) ||
            _saving.containsKey(thread.key)) {
          continue;
        }
        await _moveOldText(entity, thread);
        _add(thread, entity);
      } catch (e) {
        // Kept as it is, files and all: maybe a later version can read it.
        debugPrint('Could not read ${manifest.path}: $e');
        // Its folder is named board_number.
        _unreadable.add(
          entity.uri.pathSegments
              .lastWhere((String segment) => segment.isNotEmpty)
              .replaceFirst('_', '/'),
        );
      }
    }
  }

  /// Puts the text an older version kept in [thread]'s [folder] in the
  /// [ThreadStore], unless it has a newer copy, and lets go of it.
  Future<void> _moveOldText(Directory folder, OfflineThread thread) async {
    final File old = File('${folder.path}/$_oldText');
    try {
      if (!await old.exists()) {
        return;
      }
      final ThreadCopy text = await compute(decodeThreadCopy, (
        body: await old.readAsString(),
        board: thread.board,
      ));
      final ThreadCopy? kept = await ThreadStore.instance.read(
        thread.board,
        thread.no,
      );
      if (kept == null || kept.savedAt.isBefore(text.savedAt)) {
        await ThreadStore.instance.keep(
          thread.board,
          thread.no,
          text.posts,
          savedAt: text.savedAt,
          source: text.source,
          lastModified: text.lastModified,
        );
      }
      await old.delete();
    } catch (e) {
      // Left for the next launch.
      debugPrint('Could not move the text saved for offline: $e');
    }
  }

  void _add(OfflineThread thread, Directory folder) {
    final OfflineThread? before = _threads[thread.key];
    if (before != null) {
      _forget(before);
    }
    _threads[thread.key] = thread;
    for (final MapEntry<String, String> file in thread.files.entries) {
      final String path = '${folder.path}/${file.value}';
      _paths[file.key] = path;
      _byName[file.value] = path;
    }
  }

  void _forget(OfflineThread thread) {
    final String folder = '/${thread.board}_${thread.no}/';
    for (final MapEntry<String, String> file in thread.files.entries) {
      if (_paths[file.key]?.contains(folder) ?? false) {
        _paths.remove(file.key);
      }
      if (_byName[file.value]?.contains(folder) ?? false) {
        _byName.remove(file.value);
      }
    }
  }

  void _drop(String key) {
    final OfflineThread? thread = _threads.remove(key);
    if (thread != null) {
      _forget(thread);
    }
  }

  /// Saves the thread [posts] make up for offline: its text, in the
  /// [ThreadStore], and each image and video with its thumbnail. Saved
  /// again, it adds what's new, tries what failed before and lets go of the
  /// files of posts no longer there. What's seen already is copied from the
  /// caches. [posts] loaded at [copiedAt], from the archive named [source]
  /// or from 4chan as it was at [lastModified], are kept as such. Asked
  /// while it's being saved, it's saved again once that's done, with the
  /// posts asked last.
  ///
  /// [inBackground], as an open thread saves its new files
  /// ([threadChanged]), how far along it is isn't shown, and the text, which
  /// [threadChanged] keeps already, isn't kept again.
  Future<OfflineSaveResult> save(
    List<Post> posts, {
    DateTime? copiedAt,
    String? source,
    String? lastModified,
    bool inBackground = false,
  }) async {
    if (posts.isEmpty) {
      return (saved: 0, failed: 0);
    }
    final Post op = posts.first;
    final String key = keyOf(op.board, op.no);
    if (_saving.containsKey(key)) {
      final _NextSave? waiting = _next[key];
      _next[key] = (
        posts: posts,
        copiedAt: copiedAt,
        source: source,
        lastModified: lastModified,
        // Asked for by the reader meanwhile, it shows.
        inBackground: (waiting?.inBackground ?? true) && inBackground,
        done: waiting?.done ?? Completer<OfflineSaveResult>(),
      );
      return _next[key]!.done.future;
    }
    _saving[key] = 0;
    if (inBackground) {
      _inBackground.add(key);
    }
    notifyListeners();
    try {
      return await _save(
        op,
        posts,
        copiedAt: copiedAt,
        source: source,
        lastModified: lastModified,
        keepText: !inBackground,
      );
    } finally {
      _saving.remove(key);
      _inBackground.remove(key);
      final _NextSave? next = _next.remove(key);
      if (next != null) {
        // Marked as being saved again at once, so it doesn't look done.
        unawaited(
          save(
            next.posts,
            copiedAt: next.copiedAt,
            source: next.source,
            lastModified: next.lastModified,
            inBackground: next.inBackground,
          ).then(next.done.complete, onError: next.done.completeError),
        );
      }
      notifyListeners();
    }
  }

  Future<OfflineSaveResult> _save(
    Post op,
    List<Post> posts, {
    DateTime? copiedAt,
    String? source,
    String? lastModified,
    required bool keepText,
  }) async {
    final String key = keyOf(op.board, op.no);
    if (keepText) {
      await ThreadStore.instance.keep(
        op.board,
        op.no,
        posts,
        savedAt: copiedAt ?? DateTime.now(),
        source: source,
        lastModified: lastModified,
      );
    }
    final Directory folder = await _folderOf(op.board, op.no);
    await folder.create(recursive: true);

    final Map<String, String> before =
        _threads[key]?.files ?? const <String, String>{};
    final List<String> urls = <String>[
      for (final Post post in posts)
        // Deleted from 4chan, a post's files are kept if they were saved,
        // but can't be fetched any more.
        if (post.hasFile &&
            (!post.deleted || before.containsKey(post.fileUrl))) ...[
          post.fileUrl,
          post.thumbnailUrl,
        ],
    ];
    final Set<String> wanted = urls.map(_nameOf).toSet();
    // Checked all at once, off the UI thread: a thread can have hundreds.
    final List<MapEntry<String, String>> kept = <MapEntry<String, String>>[
      for (final MapEntry<String, String> file in before.entries)
        if (wanted.contains(file.value)) file,
    ];
    final List<bool> there = await Future.wait(
      kept.map(
        (MapEntry<String, String> file) =>
            File('${folder.path}/${file.value}').exists(),
      ),
    );
    final Map<String, String> files = <String, String>{
      for (int i = 0; i < kept.length; i++)
        if (there[i]) kept[i].key: kept[i].value,
    };
    // Files of posts no longer in the thread go with them.
    for (final String name in before.values.toSet()) {
      if (!wanted.contains(name)) {
        try {
          await File('${folder.path}/$name').delete();
        } catch (_) {}
      }
    }
    // The same file from another server (4chan, an archive) is there once.
    final Set<String> here = files.values.toSet();
    final List<String> left = <String>[];
    for (final String url in urls) {
      if (files.containsKey(url)) {
        continue;
      }
      if (here.contains(_nameOf(url))) {
        files[url] = _nameOf(url);
      } else {
        left.add(url);
      }
    }

    // Listed before the first file comes, so a save cut short, even before
    // that, carries on at the next launch.
    if (left.isNotEmpty) {
      await _write(op, folder, files, failed: left.length, unfinished: true);
    }

    int failed = 0;
    int done = urls.length - left.length;
    // How far along each file being downloaded is.
    final Map<String, double> partly = <String, double>{};
    void report() {
      if (!_saving.containsKey(key) || _inBackground.contains(key)) {
        return;
      }
      final double progress = urls.isEmpty
          ? 1
          : (done + partly.values.fold(0.0, (a, b) => a + b)) / urls.length;
      final double whole = (progress.clamp(0, 1) * 100).floor() / 100;
      if (whole != _saving[key]) {
        _saving[key] = whole;
        notifyListeners();
      }
    }

    Future<void> worker() async {
      while (left.isNotEmpty) {
        final String url = left.removeAt(0);
        final String name = _nameOf(url);
        final File file = File('${folder.path}/$name');
        try {
          final File? cached =
              await VideoServer.instance.cachedFile(url) ??
              await cachedImageFile(url);
          if (cached != null &&
              cached.path != file.path &&
              cached.existsSync()) {
            await cached.copy(file.path);
          } else {
            await downloadFile(
              url,
              file,
              onProgress: (double? progress) {
                partly[url] = progress ?? 0;
                report();
              },
            );
          }
          files[url] = name;
          // Shows from here at once, like the rest once it's done.
          _paths[url] = file.path;
        } catch (e) {
          debugPrint('Could not save $url for offline: $e');
          failed++;
        }
        partly.remove(url);
        done++;
        report();
        // Every so often, so what's saved isn't lost if the app is closed;
        // what's left is fetched at the next launch, if it's closed.
        if (done % 10 == 0) {
          await _write(
            op,
            folder,
            files,
            failed: failed + left.length + partly.length,
            unfinished: true,
          );
        }
      }
    }

    report();
    await Future.wait([
      for (int i = 0; i < min(_parallel, max(1, left.length)); i++) worker(),
    ]);
    await _write(op, folder, files, failed: failed);
    return (saved: files.length, failed: failed);
  }

  Future<void> _write(
    Post op,
    Directory folder,
    Map<String, String> files, {
    required int failed,
    bool unfinished = false,
  }) async {
    final List<int> sizes = await Future.wait(
      files.values.toSet().map(
        (String name) =>
            File('${folder.path}/$name').length().catchError((Object _) => 0),
      ),
    );
    final int bytes = sizes.fold(0, (int sum, int size) => sum + size);
    final OfflineThread thread = OfflineThread(
      board: op.board,
      no: op.no,
      title: op.title,
      com: op.com,
      thumbnailName: op.thumbnailName,
      savedAt: DateTime.now(),
      files: Map<String, String>.of(files),
      bytes: bytes,
      missing: failed,
      unfinished: unfinished,
    );
    try {
      final File manifest = File('${folder.path}/$_manifest');
      final File partial = File('${manifest.path}.part');
      await partial.writeAsString(json.encode(thread.toJson()), flush: true);
      await partial.rename(manifest.path);
    } catch (e) {
      debugPrint('Could not note what was saved for offline: $e');
    }
    _add(thread, folder);
    notifyListeners();
  }

  /// Whether [updateAll] is under way, and how far: [done] of [total]
  /// threads asked about.
  ({int done, int total})? get updating => _progress;
  ({int done, int total})? _progress;
  Future<OfflineUpdateResult>? _updating;

  /// Brings every thread saved for offline that [where] picks (all if it's
  /// left out) up to date, one after another: asks 4chan what's changed
  /// since it was saved, keeps the text and saves the files of new posts,
  /// as opening it would. Posts 4chan has deleted since stay, and a thread
  /// 4chan has deleted stays as it was. Those 4chan won't change any more
  /// (archived, or saved from an archive) aren't asked about, but files
  /// that failed before are tried again. [inBackground], how far along each
  /// is isn't shown, only [updating]. Asked again meanwhile, it waits for
  /// the update under way.
  Future<OfflineUpdateResult> updateAll({
    bool Function(OfflineThread thread)? where,
    bool inBackground = false,
  }) => _updating ??= _updateAll(where, inBackground: inBackground)
      .whenComplete(() {
        _updating = null;
        _progress = null;
        notifyListeners();
      });

  Future<OfflineUpdateResult> _updateAll(
    bool Function(OfflineThread thread)? where, {
    required bool inBackground,
  }) async {
    await load();
    final List<OfflineThread> picked = <OfflineThread>[
      for (final OfflineThread thread in threads)
        if (where?.call(thread) ?? true) thread,
    ];
    int threadsWithNew = 0;
    int posts = 0;
    int failed = 0;
    bool asked = false;
    for (int i = 0; i < picked.length; i++) {
      _progress = (done: i, total: picked.length);
      notifyListeners();
      final OfflineThread thread = picked[i];
      // Removed meanwhile.
      if (!isSaved(thread.board, thread.no)) {
        continue;
      }
      try {
        final ThreadCopy? copy = await ThreadStore.instance.read(
          thread.board,
          thread.no,
        );
        final bool settled =
            copy != null &&
            copy.posts.isNotEmpty &&
            (copy.source != null ||
                copy.posts.first.isArchived ||
                copy.posts.first.isClosed);
        if (settled) {
          if (thread.missing > 0) {
            await _saveAgain(copy, inBackground: inBackground);
          }
          continue;
        }
        if (asked) {
          await Future<void>.delayed(updateGap);
        }
        asked = true;
        final ThreadUpdate answer = await _fetch(
          thread.board,
          thread.no,
          lastModified: copy?.lastModified,
        );
        final List<Post>? fresh = answer.posts;
        if (answer.status == 200 && fresh != null && fresh.isNotEmpty) {
          final List<Post> before = copy?.posts ?? const <Post>[];
          final Set<int> had = <int>{for (final Post post in before) post.no};
          final int added = before.isEmpty
              ? 0
              : fresh.where((Post post) => !had.contains(post.no)).length;
          final List<Post> merged = mergeFreshPosts(
            before,
            fresh,
            newer: isModifiedBefore(copy?.lastModified, answer.lastModified),
          );
          if (inBackground) {
            await ThreadStore.instance.keep(
              thread.board,
              thread.no,
              merged,
              lastModified: answer.lastModified,
            );
          }
          await save(
            merged,
            lastModified: answer.lastModified,
            inBackground: inBackground,
          );
          if (added > 0) {
            threadsWithNew++;
            posts += added;
          }
        } else if (answer.status == 304 || answer.status == 404) {
          // Nothing new, or deleted from 4chan: kept as it was.
          if (copy != null && copy.posts.isNotEmpty && thread.missing > 0) {
            await _saveAgain(copy, inBackground: inBackground);
          }
        } else {
          failed++;
        }
      } catch (e) {
        debugPrint('Could not update ${thread.key} saved for offline: $e');
        failed++;
      }
    }
    return (threads: threadsWithNew, posts: posts, failed: failed);
  }

  /// Saves [copy] again as it is, to fetch the files that failed before.
  Future<void> _saveAgain(ThreadCopy copy, {required bool inBackground}) =>
      save(
        copy.posts,
        copiedAt: copy.savedAt,
        source: copy.source,
        lastModified: copy.lastModified,
        inBackground: inBackground,
      );

  /// Deletes [board]'s [no] and its files.
  Future<void> remove(String board, int no) async {
    _drop(keyOf(board, no));
    notifyListeners();
    try {
      final Directory folder = await _folderOf(board, no);
      if (await folder.exists()) {
        await folder.delete(recursive: true);
      }
    } catch (e) {
      debugPrint('Could not delete the thread saved for offline: $e');
    }
  }

  /// Deletes every thread saved for offline that [where] picks (all if it's
  /// left out), but ones being saved now.
  Future<void> removeAll({bool Function(OfflineThread thread)? where}) async {
    for (final OfflineThread thread in threads) {
      if (!_saving.containsKey(thread.key) && (where?.call(thread) ?? true)) {
        await remove(thread.board, thread.no);
      }
    }
  }
}
