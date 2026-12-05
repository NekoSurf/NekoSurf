import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_chan/chan/http_client.dart';
import 'package:flutter_chan/chan/post.dart';
import 'package:flutter_chan/history/thread_store.dart';
import 'package:flutter_chan/media/image_cache.dart';
import 'package:flutter_chan/media/video_server.dart';
import 'package:flutter_chan/offline/offline_threads.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final List<String> asked = <String>[];
  Set<String> failing = <String>{};
  // Files wait for this, while it's there.
  Future<void>? held;

  setUpAll(() {
    // httpClient is made on first use, here, around this one.
    http.runWithClient(
      () => httpClient,
      () => MockClient((http.Request request) async {
        final String url = request.url.toString();
        asked.add(url);
        await held;
        return failing.contains(url)
            ? http.Response('', 404)
            : http.Response('bytes of $url', 200);
      }),
    );
  });

  late Directory dir;
  late OfflineThreads offline;
  late ThreadStore before;

  setUp(() {
    asked.clear();
    failing = <String>{};
    held = null;
    dir = Directory.systemTemp.createTempSync('offline_threads_test');
    // The caches ask where to keep their files.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (MethodCall call) async => dir.path,
        );
    offline = OfflineThreads(() async => Directory('${dir.path}/offline'));
    before = ThreadStore.instance;
    ThreadStore.instance = ThreadStore(
      () async => Directory('${dir.path}/copies'),
    );
  });

  tearDown(() {
    ThreadStore.instance = before;
    dir.deleteSync(recursive: true);
  });

  final List<Post> thread = <Post>[
    Post(board: 'g', no: 1, sub: 'Cats', tim: 100, ext: '.jpg'),
    Post(board: 'g', no: 2, resto: 1, com: 'No file'),
    Post(board: 'g', no: 3, resto: 1, tim: 300, ext: '.webm'),
  ];
  const String image = 'https://i.4cdn.org/g/100.jpg';
  const String imageThumb = 'https://i.4cdn.org/g/100s.jpg';
  const String video = 'https://i.4cdn.org/g/300.webm';
  const String videoThumb = 'https://i.4cdn.org/g/300s.jpg';

  test('saves each image and video with its thumbnail, and the text', () async {
    final List<double?> progress = <double?>[];
    offline.addListener(() => progress.add(offline.savingProgress('g', 1)));

    final OfflineSaveResult result = await offline.save(thread);

    expect(result, (saved: 4, failed: 0));
    expect(asked.toSet(), {image, imageThumb, video, videoThumb});
    expect(offline.fileFor(video)!.readAsStringSync(), 'bytes of $video');
    expect(offline.fileFor('https://i.4cdn.org/g/999.jpg'), isNull);

    final OfflineThread saved = offline.thread('g', 1)!;
    expect(saved.title, 'Cats');
    expect(saved.mediaCount, 2);
    expect(saved.missing, 0);
    expect(saved.bytes, greaterThan(0));
    expect(offline.isSaved('g', 1), isTrue);
    // Along the way, then done.
    expect(progress, contains(1.0));
    expect(offline.savingProgress('g', 1), isNull);

    final ThreadCopy? copy = await ThreadStore.instance.read('g', 1);
    expect(copy!.posts.length, 3);
  });

  test('what is saved shows from the phone', () async {
    await offline.save(thread);
    final OfflineThreads app = OfflineThreads.instance;
    OfflineThreads.instance = offline;
    addTearDown(() => OfflineThreads.instance = app);

    expect(thumbnailImage(imageThumb), isA<FileImage>());
    expect(fullImage(image), isA<FileImage>());
    expect(
      await VideoServer.instance.source(video),
      offline.fileFor(video)!.path,
    );
    expect(fullImage('https://i.4cdn.org/g/999.jpg'), isNot(isA<FileImage>()));
  });

  test('at launch, a video waits to be found among what is saved', () async {
    await offline.save(thread);
    final OfflineThreads restarted = OfflineThreads(
      () async => Directory('${dir.path}/offline'),
    );
    final OfflineThreads app = OfflineThreads.instance;
    OfflineThreads.instance = restarted;
    addTearDown(() => OfflineThreads.instance = app);

    // Asked for as the app starts, while what's saved is still being read.
    unawaited(restarted.load());
    expect(restarted.isLoaded, isFalse);
    expect(
      await VideoServer.instance.source(video),
      restarted.fileFor(video)!.path,
    );
  });

  test('saved again, it fetches only what is new or failed', () async {
    failing = {video};
    expect(await offline.save(thread), (saved: 3, failed: 1));
    expect(offline.thread('g', 1)!.missing, 1);

    asked.clear();
    failing = <String>{};
    final OfflineSaveResult result = await offline.save(<Post>[
      ...thread,
      Post(board: 'g', no: 4, resto: 1, tim: 400, ext: '.png'),
    ]);

    expect(result, (saved: 6, failed: 0));
    expect(asked.toSet(), {
      video,
      'https://i.4cdn.org/g/400.png',
      'https://i.4cdn.org/g/400s.jpg',
    });
    expect(offline.thread('g', 1)!.missing, 0);
  });

  test('is still there after the app restarts', () async {
    await offline.save(thread);
    // Saves that never got as far as their first files: one long ago, one
    // maybe starting now.
    final Directory old = Directory('${dir.path}/offline/g_9')
      ..createSync(recursive: true);
    Process.runSync('touch', ['-t', '202001010000', old.path]);
    final Directory fresh = Directory('${dir.path}/offline/g_8')
      ..createSync(recursive: true);

    final OfflineThreads restarted = OfflineThreads(
      () async => Directory('${dir.path}/offline'),
    );
    await restarted.load();

    expect(restarted.threads.map((t) => t.key), ['g/1']);
    expect(restarted.fileFor(image)!.existsSync(), isTrue);
    expect(old.existsSync(), isFalse);
    expect(fresh.existsSync(), isTrue);
    // Its text is kept for it.
    final ThreadCopy? text = await ThreadStore.instance.read('g', 1);
    expect(text!.posts.map((Post post) => post.no), [1, 2, 3]);
    expect(File('${dir.path}/offline/g_1/posts.json').existsSync(), isFalse);
  });

  test('text an older version kept with the files moves over', () async {
    await offline.save(thread);
    // As an older version left it: newer text in the folder than kept.
    File('${dir.path}/offline/g_1/posts.json').writeAsStringSync(
      encodeThreadCopy((
        posts: <Post>[
          ...thread,
          Post(board: 'g', no: 4, resto: 1),
        ],
        savedAt: DateTime.now().add(const Duration(minutes: 1)),
        source: 'warosu',
        lastModified: null,
      )),
    );

    final OfflineThreads restarted = OfflineThreads(
      () async => Directory('${dir.path}/offline'),
    );
    await restarted.load();

    final ThreadCopy text = (await ThreadStore.instance.read('g', 1))!;
    expect(text.posts.map((Post post) => post.no), [1, 2, 3, 4]);
    expect(text.source, 'warosu');
    expect(File('${dir.path}/offline/g_1/posts.json').existsSync(), isFalse);
    expect(restarted.isSaved('g', 1), isTrue);
  });

  test('older text kept with the files gives way to the newer copy', () async {
    await offline.save(thread);
    File('${dir.path}/offline/g_1/posts.json').writeAsStringSync(
      encodeThreadCopy((
        posts: thread.take(1).toList(),
        savedAt: DateTime(2026, 1, 1),
        source: null,
        lastModified: null,
      )),
    );

    await OfflineThreads(() async => Directory('${dir.path}/offline')).load();

    final ThreadCopy text = (await ThreadStore.instance.read('g', 1))!;
    expect(text.posts.map((Post post) => post.no), [1, 2, 3]);
    expect(File('${dir.path}/offline/g_1/posts.json').existsSync(), isFalse);
  });

  test('a saved thread it cannot read is kept, files and all', () async {
    await offline.save(thread);
    final File manifest = File('${dir.path}/offline/g_1/thread.json');
    // As a later version might write it.
    manifest.writeAsStringSync(
      manifest.readAsStringSync().replaceFirst('"bytes":', '"bytes":"x","b":'),
    );

    final OfflineThreads restarted = OfflineThreads(
      () async => Directory('${dir.path}/offline'),
    );
    await restarted.load();
    expect(restarted.threads, isEmpty);
    expect(File('${dir.path}/offline/g_1/100.jpg').existsSync(), isTrue);
    // So its text is kept too.
    expect(restarted.unreadableKeys, ['g/1']);
  });

  test('a save cut short carries on at the next launch', () async {
    await offline.save(thread);
    final File manifest = File('${dir.path}/offline/g_1/thread.json');
    File('${dir.path}/offline/g_1/300.webm').deleteSync();
    manifest.writeAsStringSync(
      manifest.readAsStringSync().replaceFirst('{', '{"unfinished":true,'),
    );
    asked.clear();

    final OfflineThreads restarted = OfflineThreads(
      () async => Directory('${dir.path}/offline'),
    );
    await restarted.load();
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(asked, [video]);
    expect(restarted.thread('g', 1)!.unfinished, isFalse);
    expect(restarted.fileFor(video), isNotNull);
  });

  test('a save cut short before its first file carries on too', () async {
    final Completer<void> hold = Completer<void>();
    held = hold.future;
    final Future<OfflineSaveResult> saving = offline.save(thread);
    for (int i = 0; i < 50 && asked.isEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }

    // As if the app was closed now.
    final OfflineThreads restarted = OfflineThreads(
      () async => Directory('${dir.path}/offline'),
    );
    await restarted.load();
    expect(restarted.thread('g', 1)?.unfinished, isTrue);

    hold.complete();
    await saving;
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(restarted.thread('g', 1)!.unfinished, isFalse);
  });

  test('asked again while saving, it saves the newest posts after', () async {
    final Completer<void> hold = Completer<void>();
    held = hold.future;
    final Future<OfflineSaveResult> first = offline.save(thread);
    final List<Post> more = <Post>[
      ...thread,
      Post(board: 'g', no: 4, resto: 1, tim: 400, ext: '.png'),
    ];
    final Future<OfflineSaveResult> second = offline.save(thread);
    final Future<OfflineSaveResult> third = offline.save(more);
    hold.complete();

    expect(await first, (saved: 4, failed: 0));
    // The two asked meanwhile are one more save, of the newest.
    expect(await second, (saved: 6, failed: 0));
    expect(await third, (saved: 6, failed: 0));
    expect(offline.fileFor('https://i.4cdn.org/g/400.png'), isNotNull);
    expect(offline.savingProgress('g', 1), isNull);
  });

  test('in the background, it shows no progress and leaves the text', () async {
    await offline.save(thread);
    final List<double?> progress = <double?>[];
    offline.addListener(() => progress.add(offline.savingProgress('g', 1)));
    final List<Post> more = <Post>[
      ...thread,
      Post(board: 'g', no: 4, resto: 1, tim: 400, ext: '.png'),
    ];

    expect(await offline.save(more, inBackground: true), (saved: 6, failed: 0));
    expect(offline.fileFor('https://i.4cdn.org/g/400.png'), isNotNull);
    expect(progress, isNotEmpty);
    expect(progress, everyElement(isNull));
    // The open thread keeps its text as it loads.
    expect((await ThreadStore.instance.read('g', 1))!.posts.length, 3);
  });

  test('saved by the reader after one in the background, it shows', () async {
    final Completer<void> hold = Completer<void>();
    held = hold.future;
    final List<double?> progress = <double?>[];
    offline.addListener(() => progress.add(offline.savingProgress('g', 1)));
    final Future<OfflineSaveResult> first = offline.save(
      thread,
      inBackground: true,
    );
    final Future<OfflineSaveResult> second = offline.save(thread);
    final Future<OfflineSaveResult> third = offline.save(
      thread,
      inBackground: true,
    );
    expect(offline.savingProgress('g', 1), isNull);
    hold.complete();

    await first;
    // Only the reader's: from where it starts, after the one in the
    // background.
    expect(progress.first, isNull);
    expect(progress.skipWhile((p) => p == null).first, 0.0);
    expect(await second, (saved: 4, failed: 0));
    expect(await third, (saved: 4, failed: 0));
    expect(progress, contains(1.0));
    expect((await ThreadStore.instance.read('g', 1))!.posts.length, 3);
  });

  test('files saved from 4chan are found from an archive', () async {
    await offline.save(thread);
    final Post archived = Post(
      board: 'g',
      no: 1,
      tim: 100,
      ext: '.jpg',
      archivedFileUrl: 'https://archive.example/g/image/1/00/100.jpg',
      archivedThumbnailUrl: 'https://archive.example/g/thumb/1/00/100s.jpg',
    );
    expect(offline.fileFor(archived.fileUrl), isNotNull);
    expect(offline.fileFor(archived.thumbnailUrl), isNotNull);

    // Saved again from the archive, nothing is fetched twice.
    asked.clear();
    final OfflineSaveResult result = await offline.save(<Post>[
      archived,
      thread[1],
      thread[2],
    ]);
    expect(asked, isEmpty);
    expect(result.failed, 0);
    expect(offline.thread('g', 1)!.mediaCount, 2);
  });

  test('files of posts no longer there go', () async {
    await offline.save(thread);
    await offline.save(thread.take(2).toList());
    expect(offline.fileFor(video), isNull);
    expect(File('${dir.path}/offline/g_1/300.webm').existsSync(), isFalse);
    expect(offline.thread('g', 1)!.mediaCount, 1);
  });

  test('files of posts 4chan deleted stay, and are not fetched', () async {
    failing = {video, videoThumb};
    await offline.save(thread.take(1).toList());
    asked.clear();
    final Post gone = thread.first.markedDeleted;
    final OfflineSaveResult result = await offline.save(<Post>[
      gone,
      thread[1],
      // Deleted before its files were saved: they can't be any more.
      thread[2].markedDeleted,
    ]);

    expect(asked, isEmpty);
    expect(result, (saved: 2, failed: 0));
    expect(offline.fileFor(image), isNotNull);
    expect(offline.thread('g', 1)!.missing, 0);
  });

  test('a copy saved keeps when it was loaded, and where from', () async {
    final DateTime loaded = DateTime(2026, 11, 1);
    await offline.save(thread, copiedAt: loaded, source: 'warosu');
    final ThreadCopy copy = (await ThreadStore.instance.read('g', 1))!;
    expect(copy.savedAt, loaded);
    expect(copy.source, 'warosu');
  });

  test('removing it deletes its files', () async {
    await offline.save(thread);
    final File file = offline.fileFor(image)!;

    await offline.remove('g', 1);

    expect(offline.isSaved('g', 1), isFalse);
    expect(offline.fileFor(image), isNull);
    expect(file.existsSync(), isFalse);
    expect(offline.threads, isEmpty);
  });
}
