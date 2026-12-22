import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_chan/history/thread_memory.dart';
import 'package:flutter_chan/sync/cloud_sync.dart';
import 'package:flutter_chan/sync/sync_items.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// What's remembered of [thread], as iCloud sync keeps it.
SyncItem threadMemorySyncItem(int thread, ThreadMemory memory) => SyncItem(
  SyncKind.threadMemory,
  '$thread',
  memory.toJson(),
  modifiedAt: memory.changedAt,
);

class WatchedPostsProvider
    with ChangeNotifier, WidgetsBindingObserver
    implements SyncTarget {
  WatchedPostsProvider(
    this._prefs, {
    CloudSync? sync,
    @visibleForTesting Duration saveDelay = const Duration(seconds: 2),
    @visibleForTesting Duration syncInterval = const Duration(seconds: 20),
  }) : _sync = sync ?? CloudSync.instance,
       _saveDebounceDelay = saveDelay,
       _syncInterval = syncInterval {
    _load();

    WidgetsBinding.instance.addObserver(this);
    _sync.attach(this);
  }

  final SharedPreferences _prefs;
  final CloudSync _sync;

  // Threads changed since they last went to iCloud: they go at most every
  // [_syncInterval] while they're read, and when one's left or the app is,
  // not on every scroll. Each that goes is a request here, and a fetch on
  // every other device.
  final Set<int> _changed = <int>{};
  Timer? _saveDebounceTimer;
  bool _hasPendingSave = false;
  Timer? _syncTimer;
  DateTime _lastSynced = DateTime.fromMillisecondsSinceEpoch(0);

  static const String _threadMemoryStorageKey = 'threadMemory';

  /// How long what's known of a thread is kept after it was last read,
  /// unless it's one of [_keptThreads].
  static const Duration _keptFor = Duration(days: 7);

  /// The threads bookmarked or saved for offline, whose memory is kept
  /// however long ago they were read ([keepThreads]); null till that's
  /// known, and till then none is forgotten.
  Set<int>? _keptThreads;
  final Duration _saveDebounceDelay;
  final Duration _syncInterval;

  void _schedulePersist() {
    _hasPendingSave = true;
    _saveDebounceTimer?.cancel();
    _saveDebounceTimer = Timer(_saveDebounceDelay, () {
      _persistNow();
    });
  }

  Future<void> _persistNow() async {
    _saveDebounceTimer?.cancel();
    _saveDebounceTimer = null;

    if (!_hasPendingSave) {
      return;
    }

    _hasPendingSave = false;
    await _save();
  }

  /// A thread was left: what changed of it goes to iCloud now.
  void leftThread() {
    unawaited(_persistNow());
    _syncNow();
  }

  void _syncSoon() {
    if (!_sync.isOn) {
      // Turning it on sends everything.
      _changed.clear();
      return;
    }
    if (_changed.isEmpty || _syncTimer != null) {
      return;
    }
    final Duration wait = _lastSynced
        .add(_syncInterval)
        .difference(DateTime.now());
    if (wait <= Duration.zero) {
      _syncNow();
    } else {
      _syncTimer = Timer(wait, _syncNow);
    }
  }

  void _syncNow() {
    _syncTimer?.cancel();
    _syncTimer = null;
    if (_changed.isEmpty) {
      return;
    }
    _sync.putAll(<SyncItem>[
      for (final int thread in _changed)
        if (_threadMemory[thread] case final ThreadMemory memory)
          threadMemorySyncItem(thread, memory),
    ]);
    _changed.clear();
    _lastSynced = DateTime.now();
  }

  @override
  void dispose() {
    if (_hasPendingSave) {
      _save();
      _hasPendingSave = false;
    }
    _syncNow();
    _saveDebounceTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _sync.detach(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _clearOldWatchedPosts();
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.detached) {
      _persistNow();
      _syncNow();
    }
  }

  final Map<int, ThreadMemory> _threadMemory = {};

  void _load() {
    // What older versions kept instead.
    unawaited(_prefs.remove('watchedPosts'));

    for (final (int thread, ThreadMemory memory) in storedMemories(_prefs)) {
      _threadMemory[thread] = memory;
    }

    _clearOldWatchedPosts();
  }

  /// What's remembered of each thread, as it's stored in [prefs].
  static List<(int, ThreadMemory)> storedMemories(SharedPreferences prefs) {
    final String? stored = prefs.getString(_threadMemoryStorageKey);
    if (stored == null) {
      return const [];
    }
    try {
      final Map<String, dynamic> threads =
          json.decode(stored) as Map<String, dynamic>;
      return <(int, ThreadMemory)>[
        for (final MapEntry<String, dynamic> entry in threads.entries)
          (
            int.parse(entry.key),
            ThreadMemory.fromJson(entry.value as Map<String, dynamic>),
          ),
      ];
    } catch (e) {
      debugPrint('Error parsing thread memory: $e');
      return const [];
    }
  }

  /// [thread]'s memory, to be changed now.
  ThreadMemory _memoryOf(int thread) {
    _changed.add(thread);
    return _threadMemory.putIfAbsent(thread, ThreadMemory.new)
      ..changedAt = DateTime.now();
  }

  /// Which posts in [thread] are listed below it as it opens with [posts],
  /// oldest first, as 4chan has them now, before they're noted: those after
  /// [ThreadMemory.bottomAfter]. When there's something new to list there,
  /// and everything there was before has been read, what was there moves
  /// into the thread, and only what's new is listed below: [movedFrom] says
  /// which posts were there, those after it. Posts that can't be read where
  /// they are, [unreadable] (hidden, or only below hidden ones), count as
  /// read, so they don't keep it from moving.
  ({int? bottomAfter, int? movedFrom}) openThread(
    int thread,
    List<int> posts, {
    Set<int> unreadable = const <int>{},
  }) {
    markPostsSeen(thread, unreadable);
    final ThreadMemory? memory = _threadMemory[thread];
    final int? newest = memory?.newestPost;
    // The first time, it's all the thread.
    if (memory == null || newest == null) {
      return (bottomAfter: null, movedFrom: null);
    }
    // Noted before anything was listed below: it's all in the thread.
    final int after = memory.bottomAfter ?? newest;
    final bool somethingNew = posts.any((int post) => post > newest);
    final bool belowRead = !memory.unseen.any((int post) => post > after);
    final int bottomAfter = somethingNew && belowRead ? newest : after;
    if (bottomAfter != memory.bottomAfter) {
      _memoryOf(thread).bottomAfter = bottomAfter;
      _schedulePersist();
    }
    return (
      bottomAfter: bottomAfter,
      movedFrom: bottomAfter != after ? after : null,
    );
  }

  /// Takes note of the [posts] in [thread], oldest first, as 4chan has them
  /// now (not an older copy). The first time, all but the opening post are
  /// unseen till they've been on screen, but none is new, and they make up
  /// the thread ([ThreadMemory.bottomAfter]); after that, those posted since
  /// the newest noted are unseen and new. What's noted only
  /// goes forward: posts noted before, here or on another device, never
  /// come back as new, and unseen ones newer than these, noted on another
  /// device or from a later answer, stay unseen. Posts 4chan has [deleted]
  /// are still listed, but don't count as unread, or as replies.
  void noteThreadPosts(
    int thread,
    List<int> posts, {
    Set<int> deleted = const <int>{},
  }) {
    if (posts.isEmpty) {
      return;
    }
    final ThreadMemory memory = _memoryOf(thread);
    final int? newest = memory.newestPost;
    final int last = posts.reduce(max);
    if (newest == null) {
      memory.unseen.addAll(posts.skip(1));
      memory.firstNewestPost = last;
      // What comes while it's open is listed below it the next time.
      memory.bottomAfter ??= last;
    } else {
      memory.unseen.addAll(posts.where((int post) => post > newest));
    }
    // Gone from among them before they were shown, so never to be read.
    final Set<int> listed = posts.toSet();
    memory.unseen
      ..removeWhere((int post) => post < last && !listed.contains(post))
      ..removeAll(deleted);
    memory.newestPost = max(newest ?? 0, last);
    memory.knownReplies =
        posts.length - 1 - posts.where(deleted.contains).length;
    memory.lastRead = DateTime.now();
    _schedulePersist();
    notifyListeners();
  }

  /// The posts in [thread] that haven't been on screen yet: unread ones
  /// that were there when it was first read, and new ones since.
  ///
  /// A view, not a copy: it's read on every scrolled frame. It changes as
  /// posts are seen.
  Set<int> unseenPosts(int thread) =>
      UnmodifiableSetView(_threadMemory[thread]?.unseen ?? const <int>{});

  /// The [unseenPosts] posted since [thread] was first read.
  Set<int> newPosts(int thread) {
    final ThreadMemory? memory = _threadMemory[thread];
    if (memory == null) {
      return const <int>{};
    }
    final int? first = memory.firstNewestPost;
    return first == null
        ? UnmodifiableSetView(memory.unseen)
        : Set<int>.unmodifiable(memory.unseen.where((p) => p > first));
  }

  void markPostsSeen(int thread, Iterable<int> posts) {
    final ThreadMemory? memory = _threadMemory[thread];
    if (memory == null || !memory.unseen.any(posts.contains)) {
      return;
    }
    _memoryOf(thread).unseen.removeAll(posts);
    _schedulePersist();
    notifyListeners();
  }

  /// Counts every post in [thread] as seen, wherever the reader got to.
  void markThreadSeen(int thread) {
    if (_threadMemory[thread]?.unseen.isEmpty ?? true) {
      return;
    }
    _memoryOf(thread).unseen.clear();
    _schedulePersist();
    notifyListeners();
  }

  /// Remembers the row at the top of the screen in [thread], and how far down
  /// the screen it starts.
  void rememberPlace(
    int thread, {
    required int post,
    required String path,
    required double alignment,
  }) {
    _memoryOf(thread)
      ..topPost = post
      ..topPath = path
      ..topAlignment = alignment
      ..lastRead = DateTime.now();
    _schedulePersist();
  }

  /// Remembers what's folded in [thread], and where posts were moved to.
  void rememberFolds(
    int thread, {
    required Set<String> folded,
    required Map<int, int> primaryParents,
  }) {
    _memoryOf(thread)
      ..folded.clear()
      ..folded.addAll(folded)
      ..primaryParents.clear()
      ..primaryParents.addAll(primaryParents);
    _schedulePersist();
  }

  /// What's remembered about [thread], if it's been open.
  ThreadMemory? threadMemory(int thread) => _threadMemory[thread];

  /// Goes up each time a post or ID is hidden or shown again, in any thread.
  int get hidingChanges => _hidingChanges;
  int _hidingChanges = 0;

  /// Hides [post] in [thread], or shows it again.
  void setPostHidden(int thread, int post, {required bool hidden}) {
    final Set<int> posts = _memoryOf(thread).hiddenPosts;
    _changeHiding(hidden ? posts.add(post) : posts.remove(post));
  }

  /// Hides the posts by [id] in [thread], or shows them again.
  void setIdHidden(int thread, String id, {required bool hidden}) {
    final Set<String> ids = _memoryOf(thread).hiddenIds;
    _changeHiding(hidden ? ids.add(id) : ids.remove(id));
  }

  /// Hides [post] in [thread] with every reply below it.
  void hideConversation(int thread, int post) =>
      _changeHiding(_memoryOf(thread).hiddenConversations.add(post));

  /// Stops hiding the conversations in [thread] that start at [posts].
  void showConversations(int thread, Set<int> posts) {
    final Set<int> hidden = _memoryOf(thread).hiddenConversations;
    final int before = hidden.length;
    hidden.removeAll(posts);
    _changeHiding(hidden.length != before);
  }

  void _changeHiding(bool changed) {
    if (changed) {
      _hidingChanges++;
      _schedulePersist();
      notifyListeners();
    }
  }

  /// The replies in [thread] not seen yet, given its current reply count: those
  /// known to be unseen, and any posted since it was last loaded. Null if it
  /// hasn't been open (or that's been forgotten), so unread threads don't show a
  /// misleading count.
  int? newReplies(int thread, int replies) {
    final ThreadMemory? memory = _threadMemory[thread];
    final int? knownReplies = memory?.knownReplies;
    if (memory == null || knownReplies == null) {
      return null;
    }
    return memory.unseen.length + max(0, replies - knownReplies);
  }

  Future<void> _save() {
    _syncSoon();
    return _store();
  }

  /// Stores every thread's memory, as one JSON object by thread. Each is
  /// only encoded again once it's changed ([ThreadMemory.changedAt], or
  /// another memory in its place, from iCloud): encoding a week's threads
  /// every time held up the UI while a thread was read.
  Future<void> _store() {
    final StringBuffer stored = StringBuffer('{');
    for (final MapEntry<int, ThreadMemory> entry in _threadMemory.entries) {
      final ThreadMemory memory = entry.value;
      _Encoded? encoded = _encoded[entry.key];
      if (encoded == null ||
          !identical(encoded.memory, memory) ||
          encoded.changedAt != memory.changedAt) {
        encoded = (
          memory: memory,
          changedAt: memory.changedAt,
          json: json.encode(memory.toJson()),
        );
        _encoded[entry.key] = encoded;
      }
      if (stored.length > 1) {
        stored.write(',');
      }
      stored
        ..write(json.encode('${entry.key}'))
        ..write(':')
        ..write(encoded.json);
    }
    stored.write('}');
    _encoded.removeWhere((int thread, _) => !_threadMemory.containsKey(thread));
    return _prefs.setString(_threadMemoryStorageKey, stored.toString());
  }

  // Each thread's memory as it was last stored.
  final Map<int, _Encoded> _encoded = <int, _Encoded>{};

  /// Keeps what's known of [threads] for as long as they're among them,
  /// however long ago they were read, as they're bookmarked or saved for
  /// offline; the others' is forgotten a week after they were last read.
  void keepThreads(Set<int> threads) {
    _keptThreads = threads;
    unawaited(_clearOldWatchedPosts());
  }

  /// Forgets what's known of threads not read for [_keptFor], here and in
  /// iCloud. Not till what changed elsewhere is here ([CloudSync.isCaughtUp]):
  /// a phone opened after weeks would otherwise go by what it knew then,
  /// and delete from iCloud what another device read, bookmarked or saved
  /// since. [keepThreads] is called again once it is.
  Future<void> _clearOldWatchedPosts() async {
    final Set<int>? kept = _keptThreads;
    // Till it's known which are bookmarked or saved, theirs might go.
    if (kept == null || !_sync.isCaughtUp) {
      return;
    }
    final DateTime cutoffDate = DateTime.now().subtract(_keptFor);

    final List<int> old = <int>[
      for (final MapEntry<int, ThreadMemory> entry in _threadMemory.entries)
        if (entry.value.lastRead.isBefore(cutoffDate) &&
            !kept.contains(entry.key))
          entry.key,
    ];
    if (old.isNotEmpty) {
      old.forEach(_threadMemory.remove);
      _changed.removeAll(old);
      _sync.removeAll(SyncKind.threadMemory, [
        for (final int thread in old) '$thread',
      ]);
      notifyListeners();
      await _save();
    }
  }

  @override
  Set<SyncKind> get syncKinds => const <SyncKind>{SyncKind.threadMemory};

  /// What's remembered of a thread on another device is merged with what's
  /// here, unless it's older than this device keeps it for. One that device
  /// forgot stays here, if it's bookmarked or saved here.
  @override
  Future<void> applySync(List<SyncChange> changes) async {
    final DateTime cutoff = DateTime.now().subtract(_keptFor);
    bool changed = false;
    // Whether any post or ID was hidden or shown again: an open thread is
    // listed again only then.
    bool hidingChanged = false;
    bool hidesAny(ThreadMemory? memory) =>
        memory != null &&
        (memory.hiddenPosts.isNotEmpty ||
            memory.hiddenIds.isNotEmpty ||
            memory.hiddenConversations.isNotEmpty);
    for (final SyncChange change in changes) {
      final int? thread = int.tryParse(change.key ?? '');
      if (thread == null) {
        continue;
      }
      final bool kept = _keptThreads?.contains(thread) ?? false;
      if (change.deleted) {
        if (!kept) {
          final ThreadMemory? gone = _threadMemory.remove(thread);
          changed |= gone != null;
          hidingChanged |= hidesAny(gone);
          _changed.remove(thread);
        }
        continue;
      }
      final ThreadMemory remote;
      try {
        remote = ThreadMemory.fromJson(change.data.cast<String, dynamic>());
      } catch (_) {
        continue;
      }
      final ThreadMemory? here = _threadMemory[thread];
      if (remote.lastRead.isBefore(cutoff) && here == null && !kept) {
        continue;
      }
      // Merged, so what's read on one device isn't unread again for the
      // other's older or newer record.
      final ThreadMemory merged = here == null
          ? remote
          : here.mergedWith(remote);
      if (merged.isSameAs(remote)) {
        _changed.remove(thread);
      } else {
        // The other devices are told what this one knew that it didn't.
        _changed.add(thread);
      }
      if (here != null && merged.isSameAs(here)) {
        continue;
      }
      hidingChanged |= here == null
          ? hidesAny(merged)
          : !setEquals(here.hiddenPosts, merged.hiddenPosts) ||
                !setEquals(here.hiddenIds, merged.hiddenIds) ||
                !setEquals(
                  here.hiddenConversations,
                  merged.hiddenConversations,
                );
      _threadMemory[thread] = merged;
      changed = true;
    }
    if (changed) {
      if (hidingChanged) {
        _hidingChanges++;
      }
      notifyListeners();
      await _store();
    }
    _syncSoon();
  }
}

/// A thread's memory, encoded as JSON as it was when it last changed.
typedef _Encoded = ({ThreadMemory memory, DateTime changedAt, String json});
