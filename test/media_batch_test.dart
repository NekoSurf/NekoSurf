import 'dart:async';

import 'package:flutter_chan/chan/post.dart';
import 'package:flutter_chan/saved/give_media.dart';
import 'package:flutter_chan/saved/media_batch.dart';
import 'package:flutter_test/flutter_test.dart';

List<Post> _posts(int count) => [
  for (int i = 1; i <= count; i++)
    Post(board: 'g', no: i, tim: 100 + i, ext: '.jpg'),
];

void main() {
  late MediaBatch batch;

  setUp(() => batch = MediaBatch());
  tearDown(() => batch.dispose());

  test('goes through them all in order, two at a time', () async {
    int running = 0;
    int most = 0;
    final List<int> started = <int>[];
    final BatchResult result = await batch.run(_posts(5), (post, _) async {
      started.add(post.no);
      most = ++running > most ? running : most;
      await Future<void>.delayed(const Duration(milliseconds: 5));
      running--;
    });

    expect(started, [1, 2, 3, 4, 5]);
    expect(most, 2);
    expect(result.done, {'101', '102', '103', '104', '105'});
    expect(result.failed, 0);
    expect(result.stopped, isFalse);
    expect(batch.isRunning, isFalse);
  });

  test("one that fails doesn't keep the others from working", () async {
    final BatchResult result = await batch.run(_posts(4), (post, _) async {
      if (post.no == 2) {
        throw Exception('gone');
      }
    });

    expect(result.done, {'101', '103', '104'});
    expect(result.failed, 1);
    expect(result.stopped, isFalse);
  });

  test('no access to Photos ends it', () async {
    final List<int> started = <int>[];
    await expectLater(
      batch.run(_posts(10), (post, _) async {
        started.add(post.no);
        throw const PhotosDenied();
      }),
      throwsA(isA<PhotosDenied>()),
    );

    expect(started.length, lessThanOrEqualTo(2));
    expect(batch.isRunning, isFalse);
  });

  test('stops at once, though a file is still under way', () async {
    final Completer<void> stuck = Completer<void>();
    final List<int> started = <int>[];
    final Future<BatchResult> run = batch.run(_posts(6), (post, _) {
      started.add(post.no);
      return post.no == 1 ? Future<void>.value() : stuck.future;
    });
    await pumpEventQueue();
    expect(batch.doneCount, 1);
    expect(batch.isDone('101'), isTrue);

    batch.stop();
    final BatchResult result = await run;
    expect(result.stopped, isTrue);
    expect(result.done, {'101'});

    // What finishes late counts for nothing, and starts nothing more.
    stuck.complete();
    await pumpEventQueue();
    expect(result.done, {'101'});
    expect(started, [1, 2, 3]);
  });
}
