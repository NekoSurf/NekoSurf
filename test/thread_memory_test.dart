import 'package:flutter_chan/history/thread_memory.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final DateTime earlier = DateTime(2026, 12, 1, 10);
  final DateTime later = DateTime(2026, 12, 1, 11);

  ThreadMemory memory({
    required int newest,
    required Set<int> unseen,
    int? firstNewest,
    String? path,
    DateTime? changedAt,
  }) => ThreadMemory(
    newestPost: newest,
    firstNewestPost: firstNewest,
    knownReplies: newest - 1,
    unseen: unseen,
    topPath: path,
    lastRead: changedAt ?? earlier,
    changedAt: changedAt ?? earlier,
  );

  group('two devices merged', () {
    test('a post read on either is read', () {
      final ThreadMemory here = memory(newest: 10, unseen: {4, 5, 6});
      final ThreadMemory there = memory(newest: 10, unseen: {5, 6, 7});
      expect(here.mergedWith(there).unseen, {5, 6});
    });

    test('a post only one of them had takes what that one says', () {
      final ThreadMemory here = memory(newest: 12, unseen: {11, 12});
      final ThreadMemory there = memory(newest: 10, unseen: {9});
      final ThreadMemory merged = here.mergedWith(there);
      expect(merged.unseen, {11, 12});
      expect(merged.newestPost, 12);
      expect(merged.knownReplies, 11);
    });

    test('the newest post never goes down, nor the first newest up', () {
      final ThreadMemory here = memory(newest: 30, unseen: {}, firstNewest: 8);
      final ThreadMemory there = memory(
        newest: 20,
        unseen: {},
        firstNewest: 5,
        changedAt: later,
      );
      final ThreadMemory merged = here.mergedWith(there);
      expect(merged.newestPost, 30);
      expect(merged.firstNewestPost, 5);
    });

    test('what is listed below the thread is the later of the two', () {
      final ThreadMemory here = ThreadMemory(newestPost: 30, bottomAfter: 20);
      final ThreadMemory there = ThreadMemory(
        newestPost: 30,
        bottomAfter: 10,
        changedAt: later,
      );
      expect(here.mergedWith(there).bottomAfter, 20);
      expect(there.mergedWith(here).bottomAfter, 20);
      expect(ThreadMemory(newestPost: 30).mergedWith(there).bottomAfter, 10);
    });

    test('where it was left comes from the one changed last', () {
      final ThreadMemory here = memory(newest: 10, unseen: {}, path: '3');
      final ThreadMemory there = memory(
        newest: 10,
        unseen: {},
        path: '7',
        changedAt: later,
      );
      expect(here.mergedWith(there).topPath, '7');
      expect(there.mergedWith(here).topPath, '7');
    });

    test('come to the same whichever way round', () {
      final ThreadMemory a = memory(newest: 12, unseen: {3, 11}, path: '3');
      final ThreadMemory b = memory(newest: 10, unseen: {3, 4}, path: '4');
      expect(a.mergedWith(b).isSameAs(b.mergedWith(a)), isTrue);
      // And once merged, again changes nothing.
      final ThreadMemory merged = a.mergedWith(b);
      expect(merged.mergedWith(b).isSameAs(merged), isTrue);
      expect(merged.mergedWith(a).isSameAs(merged), isTrue);
    });
  });
}
