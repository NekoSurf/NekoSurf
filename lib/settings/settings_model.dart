import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_chan/chan/archives.dart';
import 'package:flutter_chan/chan/board.dart';
import 'package:flutter_chan/chan/catalog.dart';
import 'package:flutter_chan/chan/post.dart';
import 'package:flutter_chan/chan/post_text.dart';
import 'package:flutter_chan/sync/cloud_sync.dart';
import 'package:flutter_chan/sync/sync_items.dart';
import 'package:flutter_chan/thread/post_hiding.dart';
import 'package:flutter_chan/ui/colors.dart';
import 'package:flutter_chan/ui/holidays.dart';
import 'package:shared_preferences/shared_preferences.dart';

const int megabyte = 1024 * 1024;

/// Where [SettingsProvider.savedFilesHidden] is kept.
const String savedFilesHiddenKey = 'savedFilesHidden';

enum ViewMode { grid, list }

/// Whether the app is light or dark.
enum Appearance {
  system,
  light,
  dark;

  /// How the app looks, given how the phone does.
  Brightness brightness(Brightness phone) => switch (this) {
    Appearance.system => phone,
    Appearance.light => Brightness.light,
    Appearance.dark => Brightness.dark,
  };
}

enum ThreadLayout { nested, flat }

/// How big the text of posts in threads is, against the phone's own text
/// size.
enum PostTextSize {
  small(0.9, 'Small'),
  standard(1, 'Default'),
  large(1.15, 'Large'),
  larger(1.3, 'Larger');

  const PostTextSize(this.scale, this.title);

  final double scale;
  final String title;
}

/// How big images and videos are in threads' posts.
/// When threads saved for offline update by themselves.
enum OfflineUpdates {
  /// Only on Wi-Fi (or a cable), not on mobile data.
  wifi('On Wi-Fi', 'Wi-Fi'),

  /// On Wi-Fi and on mobile data.
  always('Wi-Fi and mobile data', 'Always'),

  /// Never: only with Update all.
  off('Off', 'Off');

  const OfflineUpdates(this.title, this.short);

  /// As the menu lists it.
  final String title;

  /// As the settings row shows it, where there's less room.
  final String short;
}

enum PostMediaSize {
  /// As wide as the post, under its text.
  large('Large'),

  /// Smaller, on the left under the post's text.
  medium('Medium'),

  /// Only the thumbnail, beside the post's text; the full image loads when
  /// it's opened.
  small('Small');

  const PostMediaSize(this.title);

  final String title;
}

/// How big the Saved tab's cards are, pinched bigger or smaller as in
/// Photos; how many fit is the Saved tab's to say.
enum SavedTileSize {
  large,
  medium,
  small;

  /// The next size up, or down; itself at either end.
  SavedTileSize get bigger => values[(index - 1).clamp(0, values.length - 1)];
  SavedTileSize get smaller => values[(index + 1).clamp(0, values.length - 1)];
}

class Setting<T> {
  Setting._(
    this._key,
    this._value,
    this._store,
    this._toStored,
    this._fromStored,
    this._provider,
  );

  final String _key;
  T _value;
  final Future<bool> Function(String key, T value) _store;
  final Object Function(T value) _toStored;
  final T? Function(Object? stored) _fromStored;
  final SettingsProvider _provider;

  T get value => _value;

  Future<void> set(T value) async {
    _value = value;
    _provider._changed(_key, _toStored(value));
    await _store(_key, value);
  }

  /// Takes the value stored as [stored] on another device, if it's one.
  Future<void> _applyStored(Object? stored) async {
    final T? value = _fromStored(stored);
    if (value == null || value == _value) {
      return;
    }
    _value = value;
    _provider._applied();
    await _store(_key, value);
  }
}

/// The setting [key], stored as [value], as iCloud sync keeps it; changed
/// at [changedAt], or long ago.
SyncItem settingSyncItem(String key, Object value, {DateTime? changedAt}) =>
    SyncItem(SyncKind.setting, key, {
      'value': value,
    }, modifiedAt: changedAt ?? DateTime.fromMillisecondsSinceEpoch(0));

/// A thread filter, as iCloud sync keeps it.
SyncItem threadFilterSyncItem(String pattern) =>
    SyncItem(SyncKind.threadFilter, pattern, {'pattern': pattern});

/// A thread highlight, as iCloud sync keeps it.
SyncItem threadHighlightSyncItem(String pattern) =>
    SyncItem(SyncKind.threadHighlight, pattern, {'pattern': pattern});

/// A post filter, as iCloud sync keeps it.
SyncItem postFilterSyncItem(PostFilter filter) =>
    SyncItem(SyncKind.postFilter, filter.stored, {'filter': filter.stored});

/// A setting is one line here; loading and storing it follow from that.
class SettingsProvider with ChangeNotifier implements SyncTarget {
  SettingsProvider(this._prefs, {CloudSync? sync})
    : _sync = sync ?? CloudSync.instance {
    // Settings that no longer exist.
    unawaited(_prefs.remove('useCachingOnVideos'));
    unawaited(_prefs.remove('inlineMediaInThreadFeed'));
    unawaited(_prefs.remove('watchedPostsRetentionDays'));
    unawaited(_prefs.remove('videoCacheMegabytes'));
    _sync.attach(this);
  }

  final SharedPreferences _prefs;
  final CloudSync _sync;

  /// The settings iCloud sync keeps the same on every device; not those
  /// that depend on the device, like how much it caches.
  static const Set<String> syncedKeys = <String>{
    'allowNSFW',
    'appearance',
    'themeColor',
    'holiday',
    'holidayColors',
    'holidayFall',
    'flatColors',
    'boardSort',
    'boardSortDirection',
    'boardViewMode',
    'threadLayout',
    'autoScrollToLastSeen',
    'quotesJumpToPost',
    'showStickyThreads',
    'hideFilteredThreads',
    'feedVideosStartMuted',
    'trackHistory',
    'savedNewestFirst',
    'savedShuffled',
    'fullscreenAutoAdvance',
    'viewerThumbnails',
    'serverFileNames',
    'nsfwEachSession',
    'blurNsfwImages',
    'showSavedTab',
    'askBeforePhotos',
    'askListOnSave',
    'offlineUpdates',
    'coverInAppSwitcher',
    'historyThisSessionOnly',
    'showContinueReading',
    'showPolls',
    'swipeAnywhereToGoBack',
    'archivesOff',
  };

  // Each setting, once it's been read (they're late).
  final Map<String, Setting<Object>> _byKey = <String, Setting<Object>>{};

  void _applied() => notifyListeners();

  void _changed(String key, Object stored) {
    notifyListeners();
    if (syncedKeys.contains(key)) {
      final DateTime now = DateTime.now();
      unawaited(_noteChangedAt(key, now));
      _sync.put(settingSyncItem(key, stored, changedAt: now));
    }
  }

  /// Where it's kept when each synced setting was last changed, here or
  /// on another device: which wins when two devices changed it.
  static const String changedAtKey = 'sync.settingsChangedAt';

  /// When the setting [key] was last changed, as kept in [prefs]; null if
  /// not since this was kept, as for one never changed.
  static DateTime? changedAt(SharedPreferences prefs, String key) {
    final int? at = _changedAts(prefs)[key];
    return at == null ? null : DateTime.fromMillisecondsSinceEpoch(at);
  }

  static Map<String, int> _changedAts(SharedPreferences prefs) {
    try {
      final Object? decoded = jsonDecode(prefs.getString(changedAtKey) ?? '{}');
      return decoded is Map
          ? <String, int>{
              for (final MapEntry<Object?, Object?> entry in decoded.entries)
                if (entry.key case final String key)
                  if (entry.value case final int at) key: at,
            }
          : <String, int>{};
    } on FormatException {
      return <String, int>{};
    }
  }

  Future<void> _noteChangedAt(String key, DateTime at) =>
      _noteChanged(_prefs, [key], at);

  static Future<void> _noteChanged(
    SharedPreferences prefs,
    Iterable<String> keys,
    DateTime at,
  ) async {
    final Map<String, int> all = _changedAts(prefs);
    for (final String key in keys) {
      all[key] = at.millisecondsSinceEpoch;
    }
    await prefs.setString(changedAtKey, jsonEncode(all));
  }

  /// Every setting in [prefs] was changed now, as when a backup's been
  /// restored: what's in it goes to iCloud over what's there.
  static Future<void> noteAllChanged(SharedPreferences prefs) =>
      _noteChanged(prefs, syncedKeys.where(prefs.containsKey), DateTime.now());

  @override
  void dispose() {
    _sync.detach(this);
    super.dispose();
  }

  late final Setting<bool> allowNSFW = _bool('allowNSFW', false);
  late final Setting<Appearance> appearance = _enum(
    'appearance',
    Appearance.values,
    Appearance.system,
  );

  /// NekoSurf's own look, unless another is chosen.
  late final Setting<ThemeColor> themeColor = _enum(
    'themeColor',
    ThemeColor.values,
    ThemeColor.nekosurf,
  );

  /// The holiday the app dresses up for: by the date, or one all year.
  late final Setting<HolidayChoice> holiday = _enum(
    'holiday',
    HolidayChoice.values,
    HolidayChoice.byDate,
  );

  /// The app wears a holiday's colors while it lasts (see Holiday).
  late final Setting<bool> holidayColors = _bool('holidayColors', true);

  /// A holiday's snow, leaves or confetti drift down every screen.
  late final Setting<bool> holidayFall = _bool('holidayFall', true);

  /// Plain colors, without gradients (see DashTheme.flat).
  late final Setting<bool> flatColors = _bool('flatColors', false);

  late final Setting<Sort> boardSort = _enum(
    'boardSort',
    Sort.values,
    Sort.byImagesCount,
  );
  late final Setting<SortDirection> boardSortDirection = _enum(
    'boardSortDirection',
    SortDirection.values,
    SortDirection.desc,
  );
  late final Setting<ViewMode> boardViewMode = _enum(
    'boardViewMode',
    ViewMode.values,
    ViewMode.grid,
  );
  late final Setting<ThreadLayout> threadLayout = _enum(
    'threadLayout',
    ThreadLayout.values,
    ThreadLayout.nested,
  );

  /// Not synced: a phone and an iPad can each want their own.
  late final Setting<PostTextSize> postTextSize = _enum(
    'postTextSize',
    PostTextSize.values,
    PostTextSize.standard,
  );

  /// Not synced: a phone and an iPad can each want their own.
  late final Setting<PostMediaSize> postMediaSize = _enum(
    'postMediaSize',
    PostMediaSize.values,
    PostMediaSize.large,
  );

  /// The archives Look in archives leaves out, by host.
  late final Setting<Set<String>> archivesOff = _names('archivesOff');

  /// The archives to look in for [board]'s deleted threads, in order.
  List<ThreadArchive> archivesToAsk(String board) => <ThreadArchive>[
    for (final ThreadArchive archive in archivesFor(board))
      if (!archivesOff.value.contains(archive.host)) archive,
  ];

  late final Setting<bool> autoScrollToLastSeen = _bool(
    'autoScrollToLastSeen',
    true,
  );
  late final Setting<bool> showStickyThreads = _bool('showStickyThreads', true);

  /// Tapping a quote goes to the post in the thread, with a button to go back;
  /// off, the post shows in a card over the thread, which stays where it was.
  late final Setting<bool> quotesJumpToPost = _bool('quotesJumpToPost', false);

  /// A swipe to the right from anywhere on a page goes back; off, only one
  /// from the screen's edge does.
  late final Setting<bool> swipeAnywhereToGoBack = _bool(
    'swipeAnywhereToGoBack',
    true,
  );

  /// Threads matching a thread filter are left out; when off, they're shown
  /// dimmed, to check what the filters catch.
  late final Setting<bool> hideFilteredThreads = _bool(
    'hideFilteredThreads',
    true,
  );
  late final Setting<bool> feedVideosStartMuted = _bool(
    'feedVideosStartMuted',
    true,
  );
  late final Setting<bool> trackHistory = _bool('trackHistory', true);

  /// The Boards tab starts with Continue reading, the threads last opened.
  late final Setting<bool> showContinueReading = _bool(
    'showContinueReading',
    true,
  );

  /// The Boards tab shows the developer's polls, while one runs.
  late final Setting<bool> showPolls = _bool('showPolls', true);

  /// On Android, betas are offered as updates too. This install's own: not
  /// synced, nor backed up (see isLocalPreference).
  late final Setting<bool> betaUpdates = _bool(betaUpdatesKey, false);

  /// See [betaUpdates].
  static const String betaUpdatesKey = 'updates.betas';

  /// The Saved tab shows the latest saves first.
  late final Setting<bool> savedNewestFirst = _bool('savedNewestFirst', true);

  /// The Saved tab shows its saves in a random order, over
  /// [savedNewestFirst].
  late final Setting<bool> savedShuffled = _bool('savedShuffled', false);

  /// How big the Saved tab's tiles are. This device's own, as how many fit
  /// depends on its screen: not synced.
  late final Setting<SavedTileSize> savedTileSize = _enum(
    'savedTileSize',
    SavedTileSize.values,
    SavedTileSize.medium,
  );

  /// Fullscreen videos move on to the next item when they end, instead of
  /// looping.
  late final Setting<bool> fullscreenAutoAdvance = _bool(
    'fullscreenAutoAdvance',
    false,
  );

  /// Fullscreen videos play without sound, until it's turned on again there.
  /// This device's own: not synced.
  late final Setting<bool> fullscreenMuted = _bool('fullscreenMuted', false);

  /// In a window wide enough, threads open beside the list they're opened
  /// from; off, over it, as wide as the window. This device's own, as it
  /// depends on its screen: not synced.
  late final Setting<bool> threadsBesideList = _bool('threadsBesideList', true);

  /// The fullscreen viewer shows a row of the others' thumbnails at the
  /// bottom, to jump to one.
  late final Setting<bool> viewerThumbnails = _bool('viewerThumbnails', true);

  /// Threads show thumbnails only: full images and videos load when opened.
  late final Setting<bool> dataSaver = _bool('dataSaver', false);

  /// When threads saved for offline are brought up to date by themselves:
  /// when the app opens, and when it's back after a while.
  late final Setting<OfflineUpdates> offlineUpdates = _enum(
    'offlineUpdates',
    OfflineUpdates.values,
    OfflineUpdates.wifi,
  );

  /// Saved and shared files take 4chan's name for them, not the poster's.
  late final Setting<bool> serverFileNames = _bool('serverFileNames', false);

  /// Save from a thread asks where to put the file: Saved only, a list, or
  /// a new one. Off, it saves at once.
  late final Setting<bool> askListOnSave = _bool('askListOnSave', true);

  /// Where Save to Photos puts files on Android: a folder picked with
  /// Android's folder picker, as it names it; empty for Pictures and Movies.
  /// This phone's own, as its access to the folder is (not backed up).
  late final Setting<String> downloadFolder = _string(downloadFolderKey, '');

  /// See [downloadFolder].
  static const String downloadFolderKey = 'downloadFolder';

  /// Save to Photos from a thread, on Android, puts files in a folder named
  /// after the thread.
  late final Setting<bool> folderPerThread = _bool('folderPerThread', false);

  /// NSFW boards show only once they're turned on with the flame on Boards,
  /// until the app is closed: that's kept in memory only ([nsfwSessionOn]).
  late final Setting<bool> nsfwEachSession = _bool('nsfwEachSession', false);

  /// With [nsfwEachSession], Boards has no flame: tapping the app's logo
  /// there three times turns NSFW boards on or off instead, more discreetly.
  late final Setting<bool> nsfwByLogo = _bool('nsfwByLogo', false);

  /// The flame on Boards turns NSFW boards on and off for the session.
  bool get showsNsfwFlame =>
      allowNSFW.value && nsfwEachSession.value && !nsfwByLogo.value;

  /// Tapping the logo on Boards three times turns NSFW boards on and off for
  /// the session.
  bool get nsfwOnLogo =>
      allowNSFW.value && nsfwEachSession.value && nsfwByLogo.value;

  /// Images from NSFW boards are covered until tapped.
  late final Setting<bool> blurNsfwImages = _bool('blurNsfwImages', false);

  /// Saved has a tab of its own; without, it opens from History.
  late final Setting<bool> showSavedTab = _bool('showSavedTab', true);

  /// Saved files are kept in the app's own folder, out of the Files app (or
  /// Android's Download folder). Changed by [moveSavedFiles], which moves
  /// them; this device's own (see isLocalPreference).
  late final Setting<bool> savedFilesHidden = _bool(savedFilesHiddenKey, false);

  /// Saving to Photos asks first, saying where it'll show up.
  late final Setting<bool> askBeforePhotos = _bool('askBeforePhotos', false);

  /// The app switcher shows the app blurred (iOS) or blank (Android). Read
  /// by the app's native side (AppDelegate.swift, MainActivity.kt) by this
  /// name.
  late final Setting<bool> coverInAppSwitcher = _bool(
    'coverInAppSwitcher',
    false,
  );

  /// History is only kept in memory, never stored or synced, and is
  /// forgotten when the app is left.
  late final Setting<bool> historyThisSessionOnly = _bool(
    'historyThisSessionOnly',
    false,
  );

  bool _nsfwSession = false;

  /// NSFW boards were turned on with the flame, for this session.
  bool get nsfwSessionOn => _nsfwSession;

  /// NSFW boards, their threads and images show: they're allowed, and, if
  /// only each session, turned on for this one.
  bool get showsNsfw =>
      allowNSFW.value && (!nsfwEachSession.value || _nsfwSession);

  void setNsfwSession(bool on) {
    if (on != _nsfwSession) {
      _nsfwSession = on;
      notifyListeners();
    }
  }

  /// Where the codes of 4chan's NSFW boards are kept, from the last board
  /// list, so they're known before it loads again (or offline).
  static const String nsfwBoardsKey = 'nsfwBoards';

  late Set<String> _nsfwBoards = <String>{
    ...?_prefs.getStringList(nsfwBoardsKey),
  };

  /// Notes which of [boards] are NSFW.
  void rememberBoards(List<Board> boards) {
    final Set<String> nsfw = <String>{
      for (final Board board in boards)
        if (board.isNsfw) board.board,
    };
    if (nsfw.isEmpty || setEquals(nsfw, _nsfwBoards)) {
      return;
    }
    _nsfwBoards = nsfw;
    notifyListeners();
    unawaited(_prefs.setStringList(nsfwBoardsKey, nsfw.toList()..sort()));
  }

  /// [board] is one of 4chan's NSFW boards, as far as is known.
  bool isNsfwBoard(String board) => _nsfwBoards.contains(board);

  /// [board]'s threads aren't shown: it's NSFW, and NSFW boards aren't.
  bool hidesBoard(String board) => !showsNsfw && isNsfwBoard(board);

  Setting<T> _keep<T extends Object>(Setting<T> setting) {
    _byKey[setting._key] = setting;
    return setting;
  }

  Setting<bool> _bool(String key, bool byDefault) => _keep(
    Setting<bool>._(
      key,
      _prefs.getBool(key) ?? byDefault,
      _prefs.setBool,
      (bool value) => value,
      (Object? stored) => stored is bool ? stored : null,
      this,
    ),
  );

  Setting<String> _string(String key, String byDefault) => _keep(
    Setting<String>._(
      key,
      _prefs.getString(key) ?? byDefault,
      _prefs.setString,
      (String value) => value,
      (Object? stored) => stored is String ? stored : null,
      this,
    ),
  );

  /// A set of names, stored as one line, separated by spaces.
  Setting<Set<String>> _names(String key) {
    Set<String>? read(Object? stored) => stored is String
        ? Set<String>.unmodifiable(
            stored.split(' ').where((String name) => name.isNotEmpty),
          )
        : null;
    String write(Set<String> names) => (names.toList()..sort()).join(' ');
    return _keep(
      Setting<Set<String>>._(
        key,
        read(_prefs.getString(key)) ?? const <String>{},
        (String key, Set<String> names) => _prefs.setString(key, write(names)),
        write,
        read,
        this,
      ),
    );
  }

  Setting<T> _enum<T extends Enum>(String key, List<T> values, T byDefault) {
    T? named(Object? name) =>
        values.where((T value) => value.name == name).firstOrNull;
    return _keep(
      Setting<T>._(
        key,
        named(_prefs.getString(key)) ?? byDefault,
        (String key, T value) => _prefs.setString(key, value.name),
        (T value) => value.name,
        named,
        this,
      ),
    );
  }

  @override
  Set<SyncKind> get syncKinds => const <SyncKind>{
    SyncKind.setting,
    SyncKind.threadFilter,
    SyncKind.threadHighlight,
    SyncKind.postFilter,
  };

  @override
  Future<void> applySync(List<SyncChange> changes) async {
    List<String> patterns = _hiddenPatterns;
    List<String> highlights = _highlightPatterns;
    List<PostFilter> filters = _postFilters;
    for (final SyncChange change in changes) {
      switch (change.kind) {
        case SyncKind.setting:
          final String? key = change.key;
          final Object? value = change.data['value'];
          if (change.deleted || key == null || !syncedKeys.contains(key)) {
            continue;
          }
          if (change.modifiedAt case final DateTime at) {
            await _noteChangedAt(key, at);
          }
          final Setting<Object>? setting = _byKey[key];
          if (setting != null) {
            await setting._applyStored(value);
          } else {
            // Not read yet: it reads this when it is.
            await _storeRaw(key, value);
          }
        case SyncKind.threadFilter:
          final String? pattern = change.data['pattern'] as String?;
          patterns = change.deleted
              ? [
                  for (final String each in patterns)
                    if (!change.isFor(each)) each,
                ]
              : [
                  ...patterns,
                  if (pattern != null && !patterns.contains(pattern)) pattern,
                ];
        case SyncKind.threadHighlight:
          final String? pattern = change.data['pattern'] as String?;
          highlights = change.deleted
              ? [
                  for (final String each in highlights)
                    if (!change.isFor(each)) each,
                ]
              : [
                  ...highlights,
                  if (pattern != null && !highlights.contains(pattern)) pattern,
                ];
        case SyncKind.postFilter:
          final PostFilter? filter = PostFilter.parse(
            change.data['filter'] as String? ?? '',
          );
          filters = change.deleted
              ? [
                  for (final PostFilter each in filters)
                    if (!change.isFor(each.stored)) each,
                ]
              : [
                  ...filters,
                  if (filter != null && !filters.contains(filter)) filter,
                ];
        default:
          break;
      }
    }
    if (!listEquals(patterns, _hiddenPatterns)) {
      await _setHiddenPatterns(patterns);
    }
    if (!listEquals(highlights, _highlightPatterns)) {
      await _setHighlightPatterns(highlights);
    }
    if (!listEquals(filters, _postFilters)) {
      await _setPostFilters(filters);
    }
  }

  Future<void> _storeRaw(String key, Object? value) async {
    switch (value) {
      case bool():
        await _prefs.setBool(key, value);
      case int():
        await _prefs.setInt(key, value);
      case String():
        await _prefs.setString(key, value);
    }
  }

  /// Where the thread filters are kept in SharedPreferences.
  static const String hiddenPatternsKey = 'hiddenThreadPatterns';

  late List<String> _hiddenPatterns = List<String>.unmodifiable(
    _prefs.getStringList(hiddenPatternsKey) ?? const <String>[],
  );
  late List<RegExp> _hiddenRegexes = _compileAll(_hiddenPatterns);

  /// Thread filters: threads matching any of these aren't shown.
  List<String> get hiddenThreadPatterns => _hiddenPatterns;

  static List<RegExp> _compileAll(List<String> patterns) => [
    for (final String pattern in patterns) _compile(pattern),
  ];

  static RegExp _compile(String pattern) {
    try {
      return RegExp(pattern, caseSensitive: false);
    } on FormatException {
      return RegExp(RegExp.escape(pattern), caseSensitive: false);
    }
  }

  /// Whether [post] is left out of boards, the feed and search: it matches a
  /// thread filter, and they're on.
  bool isThreadHidden(Post post) =>
      hideFilteredThreads.value && matchesThreadFilter(post);

  /// Whether [post] matches a thread filter, whether or not they're on.
  bool matchesThreadFilter(Post post) {
    if (_hiddenRegexes.isEmpty) {
      return false;
    }

    final String text = plainText('${post.sub ?? ''}\n${post.com ?? ''}');
    return _hiddenRegexes.any((RegExp filter) => filter.hasMatch(text));
  }

  /// Whether a board or the feed lists [post].
  bool isThreadListed(Post post) =>
      !isThreadHidden(post) && (showStickyThreads.value || !post.isSticky);

  Future<void> addHiddenThreadPattern(String pattern) async {
    final String trimmed = pattern.trim();
    if (trimmed.isNotEmpty && !_hiddenPatterns.contains(trimmed)) {
      _sync.put(threadFilterSyncItem(trimmed));
      await _setHiddenPatterns([..._hiddenPatterns, trimmed]);
    }
  }

  /// Changes thread filter [pattern] to [edited], keeping its place in the
  /// list. Clearing it removes it.
  Future<void> editHiddenThreadPattern(String pattern, String edited) async {
    final String trimmed = edited.trim();
    if (!_hiddenPatterns.contains(pattern) || trimmed == pattern) {
      return;
    }
    if (trimmed.isEmpty) {
      return removeHiddenThreadPattern(pattern);
    }
    _sync.remove(SyncKind.threadFilter, pattern);
    final bool isKept = !_hiddenPatterns.contains(trimmed);
    if (isKept) {
      _sync.put(threadFilterSyncItem(trimmed));
    }
    await _setHiddenPatterns([
      for (final String p in _hiddenPatterns)
        if (p != pattern) p else if (isKept) trimmed,
    ]);
  }

  Future<void> removeHiddenThreadPattern(String pattern) async {
    if (_hiddenPatterns.contains(pattern)) {
      _sync.remove(SyncKind.threadFilter, pattern);
      await _setHiddenPatterns([
        for (final String p in _hiddenPatterns)
          if (p != pattern) p,
      ]);
    }
  }

  Future<void> _setHiddenPatterns(List<String> patterns) async {
    _hiddenPatterns = List<String>.unmodifiable(patterns);
    _hiddenRegexes = _compileAll(_hiddenPatterns);
    notifyListeners();
    await _prefs.setStringList(hiddenPatternsKey, patterns);
  }

  /// Where the thread highlights are kept in SharedPreferences.
  static const String highlightPatternsKey = 'highlightThreadPatterns';

  late List<String> _highlightPatterns = List<String>.unmodifiable(
    _prefs.getStringList(highlightPatternsKey) ?? const <String>[],
  );
  late List<RegExp> _highlightRegexes = _compileAll(_highlightPatterns);

  /// Thread highlights: threads matching any of these are marked, and listed
  /// first on boards and in the feed.
  List<String> get highlightThreadPatterns => _highlightPatterns;

  /// Whether [post] matches a thread highlight.
  bool isThreadHighlighted(Post post) {
    if (_highlightRegexes.isEmpty) {
      return false;
    }
    final String text = plainText('${post.sub ?? ''}\n${post.com ?? ''}');
    return _highlightRegexes.any((RegExp regex) => regex.hasMatch(text));
  }

  Future<void> addHighlightPattern(String pattern) async {
    final String trimmed = pattern.trim();
    if (trimmed.isNotEmpty && !_highlightPatterns.contains(trimmed)) {
      _sync.put(threadHighlightSyncItem(trimmed));
      await _setHighlightPatterns([..._highlightPatterns, trimmed]);
    }
  }

  /// Changes highlight [pattern] to [edited], keeping its place in the list.
  /// Clearing it removes it.
  Future<void> editHighlightPattern(String pattern, String edited) async {
    final String trimmed = edited.trim();
    if (!_highlightPatterns.contains(pattern) || trimmed == pattern) {
      return;
    }
    if (trimmed.isEmpty) {
      return removeHighlightPattern(pattern);
    }
    _sync.remove(SyncKind.threadHighlight, pattern);
    final bool isKept = !_highlightPatterns.contains(trimmed);
    if (isKept) {
      _sync.put(threadHighlightSyncItem(trimmed));
    }
    await _setHighlightPatterns([
      for (final String p in _highlightPatterns)
        if (p != pattern) p else if (isKept) trimmed,
    ]);
  }

  Future<void> removeHighlightPattern(String pattern) async {
    if (_highlightPatterns.contains(pattern)) {
      _sync.remove(SyncKind.threadHighlight, pattern);
      await _setHighlightPatterns([
        for (final String p in _highlightPatterns)
          if (p != pattern) p,
      ]);
    }
  }

  Future<void> _setHighlightPatterns(List<String> patterns) async {
    _highlightPatterns = List<String>.unmodifiable(patterns);
    _highlightRegexes = _compileAll(_highlightPatterns);
    notifyListeners();
    await _prefs.setStringList(highlightPatternsKey, patterns);
  }

  /// Where the post filters are kept in SharedPreferences.
  static const String postFiltersKey = 'postFilters';

  late List<PostFilter> _postFilters =
      List<PostFilter>.unmodifiable(<PostFilter>[
        for (final String stored
            in _prefs.getStringList(postFiltersKey) ?? const <String>[])
          ?PostFilter.parse(stored),
      ]);

  /// Filters that hide posts in every thread. A new list each time they change.
  List<PostFilter> get postFilters => _postFilters;

  Future<void> addPostFilter(PostFilter filter) async {
    if (filter.value.isNotEmpty && !_postFilters.contains(filter)) {
      _sync.put(postFilterSyncItem(filter));
      await _setPostFilters([..._postFilters, filter]);
    }
  }

  /// Changes [filter]'s value to [edited], keeping its kind and its place in
  /// the list. Clearing it removes it.
  Future<void> editPostFilter(PostFilter filter, String edited) async {
    final PostFilter changed = PostFilter(filter.kind, edited);
    if (!_postFilters.contains(filter) || changed == filter) {
      return;
    }
    if (changed.value.isEmpty) {
      return removePostFilter(filter);
    }
    _sync.remove(SyncKind.postFilter, filter.stored);
    final bool isKept = !_postFilters.contains(changed);
    if (isKept) {
      _sync.put(postFilterSyncItem(changed));
    }
    await _setPostFilters([
      for (final PostFilter each in _postFilters)
        if (each != filter) each else if (isKept) changed,
    ]);
  }

  Future<void> removePostFilter(PostFilter filter) async {
    if (_postFilters.contains(filter)) {
      _sync.remove(SyncKind.postFilter, filter.stored);
      await _setPostFilters([
        for (final PostFilter each in _postFilters)
          if (each != filter) each,
      ]);
    }
  }

  Future<void> _setPostFilters(List<PostFilter> filters) async {
    _postFilters = List<PostFilter>.unmodifiable(filters);
    notifyListeners();
    await _prefs.setStringList(postFiltersKey, <String>[
      for (final PostFilter filter in filters) filter.stored,
    ]);
  }
}
