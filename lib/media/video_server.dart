import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_chan/chan/file_server_limit.dart';
import 'package:flutter_chan/chan/http_client.dart';
import 'package:flutter_chan/media/load_again.dart';
import 'package:flutter_chan/media/local_media.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

/// Serves videos to mpv from a local HTTP server while it caches them.
///
/// mpv opens `http://127.0.0.1:<port>/<name>`, named like the video's file
/// in the cache, and gets bytes as soon as they arrive from 4chan, so
/// playback starts right away instead of after the download, while the
/// same download fills that file. Once it is complete, videos play from it
/// directly: a video seen before starts instantly and never downloads
/// twice. Preloading starts the download without a player.
///
/// The download goes where the player reads: scrubbing past what has
/// arrived moves it there, and what it skipped is filled in after.
///
/// Videos someone is watching ([watch]) download first. Every other
/// download (preloads, and videos scrolled away from or covered by the
/// fullscreen viewer) is held while a watched one is still arriving, then
/// continues in the background, two at a time: on a slow connection the
/// video on screen gets all of it instead of a sixth.
///
/// A dropped download continues from where it stopped (HTTP ranges), with
/// a longer back-off when 4chan's image server rate-limits (429). After a
/// few tries in a row that got nothing, a video on screen is in trouble
/// ([troubleOf]) but goes on trying ([LoadAgain]); any other gives up, and
/// the next one for the same video goes on from what it got. While 4chan refuses
/// full-size files for a while ([FileServerLimit]), downloads wait for it to
/// let up instead of giving up.
class VideoServer {
  VideoServer._()
    : _retryDelay = const Duration(seconds: 1),
      _stuckAfter = const Duration(seconds: 10) {
    // iOS may close listening sockets in the background, and no player
    // exists then anyway (VideoPlayers); open a fresh one on next use.
    AppLifecycleListener(onHide: _closeServer);
  }

  @visibleForTesting
  VideoServer.forTesting(
    Directory dir, {
    Duration retryDelay = const Duration(seconds: 1),
    Duration stuckAfter = const Duration(seconds: 10),
  }) : _dir = Future<Directory>.value(dir),
       _retryDelay = retryDelay,
       _stuckAfter = stuckAfter;

  static VideoServer? _instance;

  static VideoServer get instance => _instance ??= VideoServer._();

  /// Lets tests use a server of their own.
  @visibleForTesting
  static set instance(VideoServer server) => _instance = server;

  /// Beyond this, the least recently watched videos are deleted; nothing is
  /// while it's unset. The app sets it to 300 MB on launch.
  int? _maxCacheBytes;

  Future<void> setMaxCacheBytes(int bytes) async {
    if (bytes == _maxCacheBytes) {
      return;
    }
    _maxCacheBytes = bytes;
    await _pruneSoon();
  }

  // How long a dropped download waits before its next try, longer each time
  // it got nothing.
  final Duration _retryDelay;
  // How long nothing arrives before a video on screen is in trouble.
  final Duration _stuckAfter;

  // Downloads nobody watches, at once.
  static const int _maxBackground = 2;
  // Scrolling on queues new prefetches; the ones asked for longest ago are
  // dropped.
  static const int _maxQueued = 6;

  final Map<String, _Download> _downloads = <String, _Download>{};
  final Map<String, _Notifier<double?>> _progress =
      <String, _Notifier<double?>>{};
  final Map<String, _Notifier<List<(double, double)>>> _loaded =
      <String, _Notifier<List<(double, double)>>>{};
  final Map<String, _Notifier<VideoTrouble?>> _trouble =
      <String, _Notifier<VideoTrouble?>>{};
  final Set<String> _watched = <String>{};
  // Videos being saved or shared, waiting for their download; they go first
  // like watched ones. Counted, as one may be saved and shared at once.
  final Map<String, int> _awaited = <String, int>{};
  // Background downloads waiting their turn, next first.
  final List<_Download> _queued = <_Download>[];
  // Downloads that gave up with some of the video here, by its url, oldest
  // first: what they got stays on disk, for the next one to go on from.
  final Map<String, _Download> _brokenOff = <String, _Download>{};
  static const int _maxBrokenOff = 8;

  // Downloads being sent to mpv, by their sockets; each has its file open.
  final Set<Socket> _streams = <Socket>{};

  Future<HttpServer>? _server;
  Future<Directory>? _dir;
  // Pruning lists the cache while files come and go; one pass at a time.
  Future<void> _pruning = Future<void>.value();

  @visibleForTesting
  void close() => _closeServer();

  /// How many downloads are being sent to a player right now.
  @visibleForTesting
  int get openStreams => _streams.length;

  /// What mpv should open for [url]: the cached file if it's complete,
  /// otherwise a local stream of the download, which starts now. [url]
  /// counts as watched from now on, until [unwatch].
  Future<String> source(String url) async {
    await localMediaLoaded();
    final File? offline = localMediaFile(url);
    if (offline != null) {
      _markComplete(url);
      return offline.path;
    }
    _watched.add(url);
    final File file = await _fileFor(url);
    if (await file.exists() && !_downloads.containsKey(url)) {
      _markComplete(url);
      await _touch(file);
      return file.path;
    }

    final _Download download = _downloadFor(url, file);
    _schedule();
    final HttpServer server = await (_server ??= _openServer());
    return 'http://127.0.0.1:${server.port}/'
        '${Uri.encodeComponent(download.name)}';
  }

  /// All of [url] is on the phone.
  void _markComplete(String url) {
    _progressOf(url).value = 1;
    _loadedOf(url).value = _all;
  }

  /// [url] is on screen and playing (again): its download goes first.
  void watch(String url) {
    if (_watched.add(url)) {
      _downloads[url]?.tryNow();
      _schedule();
    }
  }

  /// Tries [url] again as if for the first time, if its download is in
  /// trouble.
  void tryAgain(String url) => _downloads[url]?.tryAgain();

  /// Nobody watches [url] anymore: its download continues in the
  /// background, after the watched ones.
  void unwatch(String url) {
    if (_watched.remove(url)) {
      _schedule();
    }
  }

  /// Downloads [url] ahead of time, before any other nobody watches.
  Future<void> prefetch(String url) => prefetchAll(<String>[url]);

  /// Downloads [urls] ahead of time, in that order, before any others nobody
  /// watches.
  Future<void> prefetchAll(List<String> urls) async {
    if (urls.isEmpty) {
      return;
    }
    final Directory dir = await (_dir ??= _openDir());
    final List<_Download> next = <_Download>[];
    for (final String url in urls) {
      if (localMediaFile(url) != null) {
        continue;
      }
      final _Download? waiting = _downloads[url];
      if (waiting != null) {
        if (_queued.remove(waiting)) {
          next.add(waiting);
        }
        continue;
      }
      final File file = File('${dir.path}/${_nameFor(url)}');
      if (!file.existsSync()) {
        next.add(_downloadFor(url, file));
      }
    }
    _queued.insertAll(0, next);

    int waiting = _queued.where((download) => !download.started).length;
    for (int i = _queued.length - 1; waiting > _maxQueued && i >= 0; i--) {
      final _Download dropped = _queued[i];
      // Held downloads have their bytes on disk already; they stay.
      if (dropped.started) {
        continue;
      }
      _queued.removeAt(i);
      waiting--;
      if (_downloads[dropped.url] == dropped) {
        _downloads.remove(dropped.url);
        _forget(dropped.url);
      }
    }
    _schedule();
  }

  /// How much of [url] has arrived, from 0 to 1; null while unknown.
  ValueListenable<double?> progressOf(String url) => _progressOf(url);

  /// Which parts of [url] have arrived, in order, as (start, end) fractions
  /// of its size: more than one after scrubbing ahead of the download.
  ValueListenable<List<(double, double)>> loadedOf(String url) =>
      _loadedOf(url);

  /// Why [url] isn't arriving; null while there's nothing wrong with its
  /// download, once more of it arrives, or a new one has started.
  ValueListenable<VideoTrouble?> troubleOf(String url) => _troubleOf(url);

  /// Whether [url] is downloading, or waiting for its turn to.
  bool isDownloading(String url) => _downloads.containsKey(url);

  /// The finished copy of [url] on disk, if it's been watched to the end
  /// of its download; null otherwise (also while it's still arriving).
  Future<File?> cachedFile(String url) async {
    final File? offline = localMediaFile(url);
    if (offline != null) {
      return offline;
    }
    try {
      final File file = await _fileFor(url);
      if (await file.exists() && !_downloads.containsKey(url)) {
        return file;
      }
    } catch (_) {}
    return null;
  }

  /// The finished copy of [url] on disk, waiting for its download to end
  /// if it's arriving now, so saving a video being watched doesn't fetch it
  /// a second time alongside the player. That download goes first while
  /// this waits, and [onProgress] hears how much of it has arrived (0 to 1,
  /// or null while unknown). Null if it isn't cached or downloading, or its
  /// download failed or is in trouble.
  Future<File?> downloadedFile(
    String url, {
    void Function(double? progress)? onProgress,
  }) async {
    final _Download? download = _downloads[url];
    if (download == null) {
      return cachedFile(url);
    }
    _awaited.update(url, (int n) => n + 1, ifAbsent: () => 1);
    _schedule();
    final ValueNotifier<double?> progress = _progressOf(url);
    void report() => onProgress?.call(progress.value);
    progress.addListener(report);
    report();
    final ValueNotifier<VideoTrouble?> trouble = download.trouble;
    final Completer<void> stuck = Completer<void>();
    void hear() {
      if (trouble.value != null && !stuck.isCompleted) {
        stuck.complete();
      }
    }

    trouble.addListener(hear);
    hear();
    try {
      await Future.any(<Future<void>>[download.done, stuck.future]);
    } finally {
      trouble.removeListener(hear);
      progress.removeListener(report);
      final int left = _awaited[url]! - 1;
      if (left == 0) {
        _awaited.remove(url);
      } else {
        _awaited[url] = left;
      }
      _schedule();
    }
    if (download.failed || trouble.value != null) {
      return null;
    }
    return cachedFile(url);
  }

  Future<void> evict(String url) async {
    _dropBrokenOff(url);
    final _Download? download = _downloads.remove(url);
    if (download != null) {
      _queued.remove(download);
      download.cancel();
      _schedule();
    }
    try {
      final File file = await _fileFor(url);
      await file.delete();
    } catch (_) {}
    _forget(url);
  }

  /// How much the finished videos on disk take up, in bytes.
  Future<int> cacheSize() async {
    try {
      final Directory dir = await (_dir ??= _openDir());
      int total = 0;
      for (final (_, FileStat stat) in await _finished(dir)) {
        total += stat.size;
      }
      return total;
    } catch (_) {
      return 0;
    }
  }

  /// Deletes every finished video; ones downloading now carry on. A video
  /// playing from disk keeps playing (its open file outlives the delete).
  Future<void> clearCache() async {
    _brokenOff.keys.toList().forEach(_dropBrokenOff);
    final Set<String> deleted = <String>{};
    try {
      final Directory dir = await (_dir ??= _openDir());
      await for (final FileSystemEntity entity in dir.list()) {
        if (entity is File && !entity.path.endsWith('.part')) {
          await entity.delete();
          deleted.add(_nameOf(entity));
        }
      }
    } catch (_) {}
    _forgetFiles(deleted);
  }

  _Download _downloadFor(String url, File file) {
    return _downloads.putIfAbsent(url, () {
      final _Download download = _Download(
        name: _nameFor(url),
        url: url,
        file: file,
        retryDelay: _retryDelay,
        stuckAfter: _stuckAfter,
        isWatched: () => _isWatched(url),
        isOnScreen: () => _watched.contains(url),
        onTrouble: _schedule,
        progress: _progressOf(url),
        loaded: _loadedOf(url),
        trouble: _troubleOf(url),
        onDone: (_Download download) {
          final bool current = _downloads[url] == download;
          if (current) {
            _downloads.remove(url);
          }
          _queued.remove(download);
          if (download.failed) {
            if (current) {
              _keepBrokenOff(download);
            }
            _forget(url);
          } else {
            unawaited(_pruneSoon());
          }
          _schedule();
        },
      );
      final _Download? before = _brokenOff.remove(url);
      if (before != null) {
        download.goOnFrom(before);
      }
      return download;
    });
  }

  void _keepBrokenOff(_Download download) {
    if (!download.gotSome) {
      return;
    }
    _brokenOff[download.url] = download;
    while (_brokenOff.length > _maxBrokenOff) {
      _dropBrokenOff(_brokenOff.keys.first);
    }
  }

  void _dropBrokenOff(String url) {
    try {
      // At once: the next download of it writes to a file of that name.
      _brokenOff.remove(url)?.part.deleteSync();
    } on FileSystemException {
      // Gone already.
    }
  }

  bool _isWatched(String url) =>
      _watched.contains(url) || _awaited.containsKey(url);

  void _schedule() {
    // One that's stuck needs nothing of the connection: the others go on.
    final bool watching = _downloads.values.any(
      (_Download download) =>
          _isWatched(download.url) && download.trouble.value == null,
    );
    int background = 0;
    for (final _Download download in _downloads.values) {
      if (_isWatched(download.url)) {
        _queued.remove(download);
        download.start();
      } else if (download.active) {
        if (watching || background >= _maxBackground) {
          download.hold();
          // Its bytes are on disk already: it continues first.
          _queued.insert(0, download);
        } else {
          background++;
        }
      }
    }
    if (watching) {
      return;
    }
    while (background < _maxBackground && _queued.isNotEmpty) {
      final _Download next = _queued.removeAt(0);
      if (_downloads[next.url] == next) {
        next.start();
        background++;
      }
    }
  }

  _Notifier<double?> _progressOf(String url) =>
      _progress.putIfAbsent(url, () => _Notifier<double?>(null));

  static const List<(double, double)> _all = <(double, double)>[(0, 1)];

  _Notifier<List<(double, double)>> _loadedOf(String url) => _loaded
      .putIfAbsent(url, () => _Notifier<List<(double, double)>>(const []));

  _Notifier<VideoTrouble?> _troubleOf(String url) =>
      _trouble.putIfAbsent(url, () => _Notifier<VideoTrouble?>(null));

  /// Nothing of [url] is downloading or on disk anymore. What still listens
  /// hears that; otherwise what was known of it goes, as every video seen
  /// would otherwise keep its own.
  void _forget(String url) {
    if (_downloads.containsKey(url)) {
      return;
    }
    final _Notifier<double?>? progress = _progress[url];
    if (progress != null && progress.listened) {
      progress.value = null;
    } else {
      _progress.remove(url);
    }
    final _Notifier<List<(double, double)>>? loaded = _loaded[url];
    if (loaded != null && loaded.listened) {
      loaded.value = const <(double, double)>[];
    } else {
      _loaded.remove(url);
    }
    // What went wrong still holds for who listens.
    if (!(_trouble[url]?.listened ?? false)) {
      _trouble.remove(url);
    }
  }

  /// Files named [names] were deleted: forgets the videos they held.
  void _forgetFiles(Set<String> names) {
    if (names.isEmpty) {
      return;
    }
    for (final String url in <String>{..._progress.keys, ..._loaded.keys}) {
      // Named as by _nameFor; what isn't a URL never had a file.
      if (names.contains(Uri.tryParse(url)?.pathSegments.join('_'))) {
        _forget(url);
      }
    }
  }

  Future<void> _touch(File file) async {
    try {
      // Pruning goes by age; keep what's still being watched.
      await file.setLastModified(DateTime.now());
    } catch (_) {}
  }

  /// What [url]'s file in the cache is called; mpv asks for its stream by
  /// the same name.
  static String _nameFor(String url) => Uri.parse(url).pathSegments.join('_');

  static String _nameOf(File file) => file.uri.pathSegments.last;

  Future<File> _fileFor(String url) => _fileNamed(_nameFor(url));

  Future<File> _fileNamed(String name) async {
    final Directory dir = await (_dir ??= _openDir());
    return File('${dir.path}/$name');
  }

  Future<Directory> _openDir() async {
    final Directory temp = await getTemporaryDirectory();
    final Directory dir = Directory('${temp.path}/video_cache');
    await dir.create(recursive: true);
    // Before any download starts, as it would make one of its own.
    await _deleteLeftovers(dir);
    unawaited(_prune(dir));
    return dir;
  }

  /// Deletes what downloads that never finished left behind.
  static Future<void> _deleteLeftovers(Directory dir) async {
    try {
      await for (final FileSystemEntity entity in dir.list()) {
        if (entity is File && entity.path.endsWith('.part')) {
          await entity.delete();
        }
      }
    } catch (_) {}
  }

  /// The finished videos in [dir], with their size and age.
  static Future<List<(File, FileStat)>> _finished(Directory dir) async {
    final List<(File, FileStat)> files = <(File, FileStat)>[];
    await for (final FileSystemEntity entity in dir.list()) {
      if (entity is File && !entity.path.endsWith('.part')) {
        final FileStat stat = await entity.stat();
        // Gone since it was listed.
        if (stat.type != FileSystemEntityType.notFound) {
          files.add((entity, stat));
        }
      }
    }
    return files;
  }

  Future<void> _pruneSoon() async {
    final Future<Directory>? dir = _dir;
    if (dir != null) {
      await _prune(await dir);
    }
  }

  /// Deletes the least recently watched videos beyond [_maxCacheBytes].
  Future<void> _prune(Directory dir) =>
      _pruning = _pruning.then((_) => _pruneNow(dir));

  Future<void> _pruneNow(Directory dir) async {
    if (_maxCacheBytes == null) {
      return;
    }
    final Set<String> deleted = <String>{};
    try {
      final List<(File, FileStat)> files = await _finished(dir);
      files.sort((a, b) => a.$2.modified.compareTo(b.$2.modified));

      int total = files.fold(0, (sum, file) => sum + file.$2.size);
      for (final (File file, FileStat stat) in files) {
        final int? max = _maxCacheBytes;
        if (max == null || total <= max) {
          break;
        }
        total -= stat.size;
        await file.delete();
        deleted.add(_nameOf(file));
      }
    } catch (_) {}
    _forgetFiles(deleted);
  }

  Future<HttpServer> _openServer() async {
    final HttpServer server = await HttpServer.bind(
      InternetAddress.loopbackIPv4,
      0,
    );
    server.listen((HttpRequest request) {
      unawaited(_handle(request));
    });
    return server;
  }

  void _closeServer() {
    final Future<HttpServer>? server = _server;
    _server = null;
    server?.then((s) => s.close(force: true)).catchError((_) {});
    // Streams left the server's hands (see _serveDownload); they end too.
    for (final Socket socket in _streams.toList()) {
      socket.destroy();
    }
  }

  Future<void> _handle(HttpRequest request) async {
    final HttpResponse response = request.response;
    try {
      // The name of the video's file in the cache (see [source]).
      final String name = request.uri.pathSegments.isEmpty
          ? ''
          : request.uri.pathSegments.first;
      for (final _Download download in _downloads.values) {
        if (download.name == name) {
          await _serveDownload(request, download);
          return;
        }
      }

      // Finished meanwhile: serve the file it left behind. Only from the
      // cache, whatever the name says.
      final File file = await _fileNamed(name);
      if (name.isEmpty || name.contains('/') || !await file.exists()) {
        response.statusCode = HttpStatus.notFound;
        await response.close();
        return;
      }
      await _serveFile(request, file);
    } catch (_) {
      try {
        await response.close();
      } catch (_) {}
    }
  }

  /// 4chan's videos are webm or mp4; [path] ends like the original.
  static ContentType _contentType(String path) =>
      path.toLowerCase().endsWith('.mp4')
      ? ContentType('video', 'mp4')
      : ContentType('video', 'webm');

  static final RegExp _rangePattern = RegExp(r'^bytes=(\d+)-(\d+)?$');

  static (int, int?)? _parseRange(HttpRequest request) {
    final Match? match = _rangePattern.firstMatch(
      request.headers.value(HttpHeaders.rangeHeader) ?? '',
    );
    if (match == null) {
      return null;
    }
    return (int.parse(match.group(1)!), int.tryParse(match.group(2) ?? ''));
  }

  Future<void> _serveFile(HttpRequest request, File file) async {
    final HttpResponse response = request.response;
    final int length = await file.length();
    final (int, int?)? range = _parseRange(request);
    final int start = range?.$1 ?? 0;
    final int end = min(range?.$2 ?? length - 1, length - 1);

    response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
    response.headers.contentType = _contentType(file.path);
    if (range != null) {
      response.statusCode = HttpStatus.partialContent;
      response.headers.set(
        HttpHeaders.contentRangeHeader,
        'bytes $start-$end/$length',
      );
    }
    response.contentLength = max(0, end - start + 1);
    if (request.method != 'HEAD') {
      await response.addStream(file.openRead(start, end + 1));
    }
    await response.close();
  }

  Future<void> _serveDownload(HttpRequest request, _Download download) async {
    final (int, int?)? range = _parseRange(request);
    final bool head = request.method == 'HEAD';
    // mpv hangs up when it seeks, or reconnects after a stall, often while
    // the download it waits for is held or stalled. The response says
    // nothing of that until it's written to, so this takes the socket,
    // which does, and answers on it.
    final Socket socket = await request.response.detachSocket(
      writeHeaders: false,
    );
    _streams.add(socket);
    // Failed writes also end its stream, which is heard below.
    socket.done.ignore();
    final Completer<bool> hungUp = Completer<bool>();
    void hangUp() {
      if (!hungUp.isCompleted) {
        hungUp.complete(false);
      }
    }

    socket.listen(
      (Uint8List _) {},
      onDone: hangUp,
      onError: (Object _) => hangUp(),
      cancelOnError: true,
    );
    // True once [future] is done; false if mpv hung up first.
    Future<bool> connected(Future<void> future) =>
        Future.any(<Future<bool>>[future.then((_) => true), hungUp.future]);

    RandomAccessFile? reader;
    try {
      final Future<int> totalLength = download.totalLength;
      if (!await connected(totalLength)) {
        return;
      }
      final int total = await totalLength;
      final int start = range?.$1 ?? 0;
      final int end = min(range?.$2 ?? total - 1, total - 1);
      if (!head) {
        try {
          reader = await download.part.open();
        } on FileSystemException {
          // Finished while this request waited.
          reader = await download.file.open();
        }
      }

      final List<String> lines = <String>[
        if (range == null)
          'HTTP/1.1 200 OK'
        else
          'HTTP/1.1 206 Partial Content',
        'content-type: ${_contentType(download.url)}',
        'content-length: ${max(0, end - start + 1)}',
        if (range != null) 'content-range: bytes $start-$end/$total',
        'accept-ranges: bytes',
        // Out of the server's hands, the socket takes no other request.
        'connection: close',
      ];
      socket.write('${lines.join('\r\n')}\r\n\r\n');

      if (reader != null) {
        download.seek(start);
        int sent = start;
        // Where the next read starts without moving there (see _fetch).
        int? readerAt;
        while (sent <= end) {
          final int available = min(download.arrivedFrom(sent), end + 1);
          if (available > sent) {
            if (readerAt != sent) {
              await reader.setPosition(sent);
            }
            final Uint8List chunk = await reader.read(available - sent);
            readerAt = sent + chunk.length;
            if (chunk.isEmpty) {
              break;
            }
            socket.add(chunk);
            sent += chunk.length;
            // Waits for mpv to take it: a player that stopped reading
            // doesn't have the rest pile up in memory.
            if (!await connected(socket.flush())) {
              return;
            }
            continue;
          }
          if (download.failed) {
            break;
          }
          if (!await connected(download.changed())) {
            return;
          }
        }
      }
      await connected(socket.flush());
    } finally {
      socket.destroy();
      try {
        await reader?.close();
      } catch (_) {}
      _streams.remove(socket);
    }
  }
}

/// Why a video isn't arriving.
enum VideoTrouble {
  /// The file isn't there (anymore): it was deleted, or its thread was.
  gone,

  /// It gets nowhere: no connection, or the server has trouble. While the
  /// video is on screen its download goes on trying, if that can help.
  failed,
}

/// A [ValueNotifier] that tells whether anything listens to it.
class _Notifier<T> extends ValueNotifier<T> {
  _Notifier(super.value);

  bool get listened => hasListeners;
}

/// One video being downloaded to `<file>.part`, renamed to [file] when done.
///
/// The fetch follows the player: a reader starting where nothing has
/// arrived, and not just ahead of the fetch, moves it there ([seek]). From
/// the end it comes back for what it skipped, so the file fills in spans.
///
/// When its tries run out, or nothing arrives for [stuckAfter], it's in
/// [trouble]. While the video [isOnScreen] it then tries again whenever
/// [LoadAgain] says so, till more arrives.
class _Download {
  _Download({
    required this.name,
    required this.url,
    required this.file,
    required this.retryDelay,
    required this.stuckAfter,
    required this.isWatched,
    required this.isOnScreen,
    required this.onTrouble,
    required this.progress,
    required this.loaded,
    required this.trouble,
    required this.onDone,
  }) : part = File('${file.path}.part');

  // Tries in a row that got nothing before it gives up.
  static const int _attempts = 5;
  // A reader starting this little ahead of the fetch waits for it.
  static const int _seekAhead = 256 * 1024;
  // Scrubbing seeks over and over; moves that close together wait a
  // moment, so the fetch goes where it settles, not everywhere on the way.
  static const Duration _seekBurst = Duration(seconds: 1);
  static const Duration _seekSettle = Duration(milliseconds: 250);

  static final RegExp _contentRange = RegExp(r'^bytes (\d+)-(\d+)/(\d+)$');

  // The file's name, which its stream goes by.
  final String name;
  final String url;
  final File file;
  final File part;
  final Duration retryDelay;
  final Duration stuckAfter;
  // On screen, or awaited by a save.
  final bool Function() isWatched;
  final bool Function() isOnScreen;
  // [trouble] came or went while it runs.
  final VoidCallback onTrouble;
  final ValueNotifier<double?> progress;
  final ValueNotifier<List<(double, double)>> loaded;
  final ValueNotifier<VideoTrouble?> trouble;
  final void Function(_Download) onDone;

  bool started = false;
  bool failed = false;
  bool _cancelled = false;
  bool _held = false;
  bool _running = false;
  int? _size;
  // Where the media ends, if the video's index follows it (see
  // _trailingIndex); checked once the start of the file is here.
  int? _mediaEnd;
  bool _headChecked = false;
  // What has arrived, as sorted, separate [start, end) byte ranges.
  final List<(int, int)> _spans = <(int, int)>[];
  // The next byte the fetch writes.
  int _at = 0;
  int? _seekTo;
  DateTime? _lastMove;
  final Completer<int> _total = Completer<int>();
  Completer<void> _changed = Completer<void>();
  final Completer<void> _done = Completer<void>();

  /// Completes once the download has finished or failed.
  Future<void> get done => _done.future;

  Future<int> get totalLength => _total.future;

  /// Completes the next time more bytes arrive, or the download ends.
  Future<void> changed() => _changed.future;

  void _notify() {
    final Completer<void> changed = _changed;
    _changed = Completer<void>();
    changed.complete();
  }

  bool get active => _running && !_held;

  /// Whether some of the video is here.
  bool get gotSome => _spans.isNotEmpty;

  int get _have =>
      _spans.fold(0, (int sum, (int, int) span) => sum + span.$2 - span.$1);

  /// Takes over what [before] got of the video until it gave up, if that's
  /// still on disk.
  void goOnFrom(_Download before) {
    try {
      if (part.lengthSync() < before._spans.last.$2) {
        return;
      }
    } on FileSystemException {
      return;
    }
    started = true;
    _setSize(before._size);
    _spans.addAll(before._spans);
    _at = before._at;
    _mediaEnd = before._mediaEnd;
    _headChecked = before._headChecked;
  }

  final LoadAgain _again = LoadAgain.instance;
  late FileServerRetries _retries = _newRetries();
  // How long nothing has arrived, and what checks that.
  final Stopwatch _quiet = Stopwatch();
  Timer? _quietCheck;
  // In trouble, trying again each time [_again] says so.
  bool _stuck = false;
  // Ends the pause between those tries.
  Completer<void>? _pause;
  // Ends the request that's out, and when it went out.
  Completer<void>? _abort;
  final Stopwatch _asked = Stopwatch();
  // A request that has had no answer for this long may have gone down with
  // the connection; a newer one is left alone.
  static const Duration _deaf = Duration(seconds: 5);

  FileServerRetries _newRetries() =>
      FileServerRetries(attempts: _attempts, delay: retryDelay);

  void _checkQuiet() {
    final Duration left = stuckAfter - _quiet.elapsed;
    _quietCheck?.cancel();
    _quietCheck = Timer(left > Duration.zero ? left : stuckAfter, () {
      if (!_stuck && _quiet.elapsed >= stuckAfter) {
        // Refused for now, it waits its turn; and unseen, nobody minds.
        if (!isWatched() ||
            (FileServerLimit.instance.limited && isFullFile(Uri.parse(url)))) {
          _quiet.reset();
        } else {
          _getStuck();
        }
      }
      _checkQuiet();
    });
  }

  void _getStuck() {
    if (_stuck) {
      return;
    }
    _stuck = true;
    _again.addListener(tryNow);
    trouble.value = VideoTrouble.failed;
    onTrouble();
  }

  void _getUnstuck() {
    if (!_stuck) {
      return;
    }
    _stuck = false;
    _again.removeListener(tryNow);
    trouble.value = null;
    onTrouble();
  }

  /// Stuck, it tries again now rather than at the end of its pause.
  void tryNow() {
    if (!_stuck) {
      return;
    }
    _endPause();
    final Completer<void>? abort = _abort;
    if (abort != null &&
        !abort.isCompleted &&
        _asked.elapsed > _deaf &&
        _quiet.elapsed > _deaf) {
      abort.complete();
    }
  }

  /// Stuck, it starts over with its tries, and isn't in trouble till they
  /// run out again.
  void tryAgain() {
    if (!_stuck) {
      return;
    }
    _retries = _newRetries();
    _quiet.reset();
    tryNow();
    _getUnstuck();
  }

  void _endPause() {
    final Completer<void>? pause = _pause;
    _pause = null;
    pause?.complete();
  }

  /// Where the bytes from [position] on stop being there; [position] if
  /// it hasn't arrived.
  int arrivedFrom(int position) {
    for (final (int start, int end) in _spans) {
      if (start <= position && position < end) {
        return end;
      }
    }
    return position;
  }

  void seek(int position) {
    if (arrivedFrom(position) > position ||
        (_at <= position && position < _at + _seekAhead)) {
      return;
    }
    _seekTo = position;
  }

  void start() {
    _held = false;
    if (_running || _cancelled) {
      return;
    }
    _running = true;
    // Not right away: watch() runs during builds, where [progress] must not
    // notify yet.
    scheduleMicrotask(() => unawaited(_run()));
  }

  /// Stops fetching for now, keeping what arrived; readers wait for
  /// [start].
  void hold() {
    _held = true;
    _endPause();
  }

  void cancel() {
    _cancelled = true;
    _endPause();
    if (!_running) {
      // Held or never started: no fetch is left to notice.
      _fail();
    }
  }

  Future<void> _run() async {
    trouble.value = null;
    if (!started) {
      started = true;
      progress.value = null;
      loaded.value = const <(double, double)>[];
      try {
        // Created empty before anyone learns the size, so readers can open
        // it.
        part.writeAsBytesSync(const <int>[]);
      } catch (_) {}
    } else if (gotSome) {
      _publish(always: true);
    }

    _retries = _newRetries();
    _quiet
      ..reset()
      ..start();
    _checkQuiet();
    int had = _have;
    VideoTrouble why = VideoTrouble.failed;
    while (!_cancelled && !_held) {
      try {
        final DateTime? lastMove = _lastMove;
        if (_seekTo != null &&
            lastMove != null &&
            DateTime.now().difference(lastMove) < _seekBurst) {
          await Future<void>.delayed(_seekSettle);
          if (_cancelled || _held) {
            break;
          }
        }
        final int? from = _next();
        if (from == null) {
          await part.rename(file.path);
          _quietCheck?.cancel();
          _getUnstuck();
          _running = false;
          progress.value = 1;
          loaded.value = VideoServer._all;
          _finish();
          return;
        }
        await _fetch(from);
      } catch (error) {
        if (_have > had) {
          // Each try gets further: on a bad connection it can take many.
          had = _have;
          _retries = _newRetries();
        }
        if (_cancelled) {
          break;
        }
        if (error is http.RequestAbortedException) {
          continue;
        }
        final Duration? wait = _retries.after(error);
        if (wait == null) {
          if (error is FileServerStatus && error.gone) {
            why = VideoTrouble.gone;
          }
          if (!isOnScreen() || !LoadAgain.helps(error)) {
            break;
          }
          _getStuck();
          final Completer<void> pause = _pause = Completer<void>();
          await pause.future;
          continue;
        }
        if (wait > Duration.zero) {
          await Future<void>.delayed(wait);
        }
      }
    }

    _running = false;
    _quietCheck?.cancel();
    if (_held && !_cancelled) {
      _getUnstuck();
      return;
    }
    if (_stuck) {
      _stuck = false;
      _again.removeListener(tryNow);
    }
    _fail(_cancelled ? null : why);
  }

  /// Where to fetch next: where a reader wants it, else the first gap from
  /// where it is, else the first gap; null once all of it is here.
  int? _next() {
    final int? size = _size;
    if (size == null) {
      return 0;
    }
    final int? seek = _seekTo;
    _seekTo = null;
    if (seek != null && arrivedFrom(seek) == seek && seek < size) {
      _lastMove = DateTime.now();
      return seek;
    }
    return _gapFrom(_at, size) ?? _gapFrom(0, size);
  }

  int? _gapFrom(int position, int size) {
    for (final (int start, int end) in _spans) {
      if (position < start) {
        break;
      }
      position = max(position, end);
    }
    return position < size ? position : null;
  }

  /// Ends without all of the video, for [why] unless it was cancelled.
  void _fail([VideoTrouble? why]) {
    failed = true;
    if (!_total.isCompleted) {
      _total.completeError(StateError('Download failed: $url'));
      // Nobody may be waiting for it.
      _total.future.catchError((_) => 0);
    }
    trouble.value = why;
    _finish();
  }

  void _finish() {
    onDone(this);
    _notify();
    if (!_done.isCompleted) {
      _done.complete();
    }
  }

  Future<void> _fetch(int from) async {
    _at = from;
    final Completer<void> abort = _abort = Completer<void>();
    final http.Request request = http.AbortableRequest(
      'GET',
      Uri.parse(url),
      abortTrigger: abort.future,
    );
    final int? size = _size;
    if (size != null) {
      int to = size;
      for (final (int start, _) in _spans) {
        if (start > from) {
          to = start;
          break;
        }
      }
      request.headers[HttpHeaders.rangeHeader] = 'bytes=$from-${to - 1}';
    }
    _asked
      ..reset()
      ..start();
    // While it still connects, aborting it isn't heard till that's done.
    final http.StreamedResponse response =
        await Future.any(<Future<http.StreamedResponse>>[
          httpClient.send(request),
          abort.future.then(
            (_) => throw http.RequestAbortedException(request.url),
          ),
        ]);

    final int position;
    final int end;
    if (response.statusCode == HttpStatus.ok) {
      // All of it, also when the server ignored the range.
      _setSize(response.contentLength);
      position = 0;
      end = _size!;
    } else if (response.statusCode == HttpStatus.partialContent) {
      final Match? range = _contentRange.firstMatch(
        response.headers[HttpHeaders.contentRangeHeader] ?? '',
      );
      if (range == null) {
        throw FileServerStatus(0, Uri.parse(url));
      }
      _setSize(int.parse(range.group(3)!));
      position = int.parse(range.group(1)!);
      end = int.parse(range.group(2)!) + 1;
    } else {
      throw FileServerStatus(response.statusCode, Uri.parse(url));
    }

    _at = position;
    bool stopped = false;
    final RandomAccessFile writer = await part.open(mode: FileMode.append);
    // Where the next write lands without moving there: chunks follow on.
    int? writerAt;
    try {
      await for (final List<int> chunk in response.stream) {
        if (_cancelled) {
          break;
        }
        // Readers open the file separately and see the bytes once written.
        // Each call is a round trip to the IO thread, for every chunk of
        // every video: moving there only when needed saves half of them.
        if (writerAt != _at) {
          await writer.setPosition(_at);
        }
        await writer.writeFrom(chunk);
        writerAt = _at + chunk.length;
        _arrived(_at, _at + chunk.length);
        _at += chunk.length;
        if (!_headChecked && _hasHead) {
          await _checkHead();
        }
        if (_held || _seekTo != null) {
          // Ends the request; the next one asks for the rest.
          stopped = true;
          break;
        }
      }
    } finally {
      await writer.close();
    }

    if (_at < end && !_cancelled && !stopped) {
      throw StateError('Download ended early: $url');
    }
  }

  void _setSize(int? size) {
    if (_size != null) {
      return;
    }
    if (size == null) {
      throw FileServerStatus(0, Uri.parse(url));
    }
    _size = size;
    _total.complete(size);
  }

  void _arrived(int start, int end) {
    _quiet.reset();
    _getUnstuck();
    int i = 0;
    while (i < _spans.length && _spans[i].$2 < start) {
      i++;
    }
    while (i < _spans.length && _spans[i].$1 <= end) {
      start = min(start, _spans[i].$1);
      end = max(end, _spans[i].$2);
      _spans.removeAt(i);
    }
    _spans.insert(i, (start, end));

    _publish();
    _notify();
  }

  /// Whether the start of the file is here, to tell where its index is.
  bool get _hasHead =>
      _spans.isNotEmpty &&
      _spans.first.$1 == 0 &&
      _spans.first.$2 >= min(_size!, _headBytes);

  Future<void> _checkHead() async {
    _headChecked = true;
    try {
      final RandomAccessFile head = await part.open();
      try {
        _mediaEnd = _trailingIndex(await head.read(_headBytes), _size!);
      } finally {
        await head.close();
      }
    } catch (_) {}
    _publish(always: true);
  }

  // How many parts had arrived when [progress] and [loaded] were last told,
  // and when.
  int _publishedSpans = 0;
  final Stopwatch _sincePublished = Stopwatch();

  /// Tells [progress] and [loaded] what has arrived: each percent, a new
  /// part (after scrubbing ahead), or what came in a quarter second, not
  /// each chunk of tens of KB, as every progress bar and ring showing it is
  /// drawn again each time. A slow download still moves on within the
  /// player's wait for a first frame.
  void _publish({bool always = false}) {
    final int size = _size!;
    if (size <= 0) {
      return;
    }
    final int have = _have;
    final double? shown = progress.value;
    if (!always &&
        shown != null &&
        _spans.length == _publishedSpans &&
        have < size &&
        have / size - shown < 0.01 &&
        _sincePublished.elapsedMilliseconds < 250) {
      return;
    }
    _publishedSpans = _spans.length;
    _sincePublished
      ..reset()
      ..start();
    progress.value = have / size;
    // The index at the end isn't video: the bar showed it as a sliver of
    // the last seconds.
    final int media = _mediaEnd ?? size;
    loaded.value = <(double, double)>[
      for (final (int from, int to) in _spans)
        if (from < media) (from / media, min(to, media) / media),
    ];
  }

  static const int _headBytes = 4096;

  /// Where the index of a video starts when it comes after the media, as
  /// mpv reads it first: an mp4's moov after its mdat, or a webm's cues
  /// after its clusters. Null if it comes first or [head] doesn't tell.
  static int? _trailingIndex(Uint8List head, int size) {
    final ByteData data = ByteData.sublistView(head);
    if (head.length >= 8 && String.fromCharCodes(head, 4, 8) == 'ftyp') {
      int at = 0;
      while (at + 8 <= head.length) {
        int box = data.getUint32(at);
        final String type = String.fromCharCodes(head, at + 4, at + 8);
        if (box == 1 && at + 16 <= head.length) {
          box = data.getUint64(at + 8);
        }
        if (type == 'moov' || box < 8) {
          return null;
        }
        if (type == 'mdat') {
          return at + box < size ? at + box : null;
        }
        at += box;
      }
      return null;
    }

    // EBML: an element is an ID and a size, both variable-length.
    (int, int)? vint(int at, {bool keepMarker = false}) {
      if (at >= head.length) {
        return null;
      }
      final int first = head[at];
      int length = 1;
      while (length <= 8 && first & (0x80 >> (length - 1)) == 0) {
        length++;
      }
      if (length > 8 || at + length > head.length) {
        return null;
      }
      int value = keepMarker ? first : first & ((0x80 >> (length - 1)) - 1);
      for (int i = 1; i < length; i++) {
        value = (value << 8) | head[at + i];
      }
      return (value, length);
    }

    // The element at [at]: its ID, where its body starts, and its size.
    ({int id, int body, int size})? element(int at) {
      final (int, int)? id = vint(at, keepMarker: true);
      final (int, int)? length = id == null ? null : vint(at + id.$2);
      if (id == null || length == null) {
        return null;
      }
      return (id: id.$1, body: at + id.$2 + length.$2, size: length.$1);
    }

    const int segmentId = 0x18538067;
    const int seekHeadId = 0x114D9B74;
    const int clusterId = 0x1F43B675;
    const int cuesId = 0x1C53BB6B;
    int at = 0;
    int? segment;
    int? cues;
    while (at < head.length) {
      final ({int id, int body, int size})? top = element(at);
      if (top == null) {
        break;
      }
      if (top.id == segmentId) {
        // Its children follow; positions in the seek head count from here.
        segment = top.body;
        at = top.body;
        continue;
      }
      if (top.id == clusterId) {
        // Media first: the cues come after it if they're further on.
        return segment != null && cues != null && cues > at ? cues : null;
      }
      if (top.id == seekHeadId && segment != null) {
        // Seek entries: an ID and the position of a top-level element.
        int seek = top.body;
        while (seek < top.body + top.size && seek < head.length) {
          final ({int id, int body, int size})? entry = element(seek);
          if (entry == null) {
            break;
          }
          int? target;
          int? position;
          int field = entry.body;
          while (field < entry.body + entry.size && field < head.length) {
            final ({int id, int body, int size})? value = element(field);
            if (value == null) {
              break;
            }
            int number = 0;
            for (
              int i = 0;
              i < value.size && value.body + i < head.length;
              i++
            ) {
              number = (number << 8) | head[value.body + i];
            }
            if (value.id == 0x53AB) {
              target = number;
            } else if (value.id == 0x53AC) {
              position = number;
            }
            field = value.body + value.size;
          }
          if (target == cuesId && position != null) {
            cues = segment + position;
          }
          seek = entry.body + entry.size;
        }
      }
      at = top.body + top.size;
    }
    // No cluster within the head: cues past the middle come after it.
    return cues != null && cues > size ~/ 2 && cues < size ? cues : null;
  }
}
