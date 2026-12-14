import 'package:flutter_chan/chan/post.dart';
import 'package:flutter_chan/thread/thread_digest.dart';
import 'package:flutter_chan/thread/thread_posts.dart';
import 'package:flutter_test/flutter_test.dart';

ThreadPosts _thread(List<String> texts, {String? subject}) => ThreadPosts(
  board: 'g',
  number: 100,
  posts: <Post>[
    for (int i = 0; i < texts.length; i++)
      Post(
        board: 'g',
        no: 100 + i,
        com: texts[i],
        sub: i == 0 ? subject : null,
      ),
  ],
);

String _quote(int no) => '<a href="#p$no" class="quotelink">&gt;&gt;$no</a>';

void main() {
  group('digestPrompt', () {
    test('heads posts by place, with what they answer and their replies', () {
      final ThreadPosts thread = _thread(<String>[
        'Which editor?',
        '${_quote(100)}<br>vim',
        '${_quote(101)}<br>emacs is better',
      ], subject: 'Editors');
      expect(
        digestPrompt(thread),
        '[Post 0 | 1 reply]\nEditors: Which editor?\n\n'
        '[Post 1 | 1 reply | answers 0]\nvim\n\n'
        '[Post 2 | answers 1]\nemacs is better',
      );
    });

    test("keeps the most replied-to posts when they don't all fit", () {
      final ThreadPosts thread = _thread(<String>[
        'op',
        'ignored one',
        'popular',
        '${_quote(102)} yes',
        '${_quote(102)} no',
      ]);
      final String prompt = digestPrompt(thread, budget: 60);
      expect(prompt, contains('[Post 2 | 2 replies]\npopular'));
      expect(prompt, isNot(contains('ignored one')));
      expect(prompt.length, lessThanOrEqualTo(60));
    });

    test('cuts long posts', () {
      final ThreadPosts thread = _thread(<String>['op', 'x' * 1000]);
      expect(
        digestPrompt(thread, perPost: 10).split('\n\n')[1],
        '[Post 1]\n${'x' * 10}…',
      );
    });
  });

  group('parseDigest', () {
    final ThreadPosts thread = _thread(<String>['a', 'b', 'c']);

    test('reads the overview and points, linked to the post they end with', () {
      final ThreadDigest digest = parseDigest(
        'People argue about **editors**.\n'
        '- Vim is fast (1)\n'
        '• Emacs does everything [#2].\n'
        '- Post 1 started it, nobody agrees\n',
        thread,
      );
      expect(digest.overview, 'People argue about editors.');
      expect(digest.points, const <DigestPoint>[
        DigestPoint('Vim is fast', post: 101),
        DigestPoint('Emacs does everything', post: 102),
        DigestPoint('Post 1 started it, nobody agrees'),
      ]);
      expect(digest.complete, isFalse);
    });

    test('drops what the model put before a point', () {
      final ThreadDigest digest = parseDigest('x\n- : y (2)', thread);
      expect(digest.points.single, const DigestPoint('y', post: 102));
    });

    test('takes every post a point ends with off it, linking the first', () {
      final ThreadDigest digest = parseDigest('x\n- y (1) (2).\n', thread);
      expect(digest.points.single, const DigestPoint('y', post: 101));
    });

    test("leaves a post that isn't in the thread unlinked", () {
      final ThreadDigest digest = parseDigest('x\n- y (9)', thread);
      expect(digest.points.single, const DigestPoint('y'));
    });

    test('is complete where the model stops writing points', () {
      final ThreadDigest copied = parseDigest(
        'x\n- y (1)\n[Post 2 | answers 1]\nsome post',
        thread,
      );
      expect(copied.points, const <DigestPoint>[DigestPoint('y', post: 101)]);
      expect(copied.complete, isTrue);

      final ThreadDigest ranOn = parseDigest('x\n- y (1)\nmore text\n', thread);
      expect(ranOn.points.length, 1);
      expect(ranOn.complete, isTrue);
    });

    test('is complete at the most points', () {
      final String answer =
          'x\n${List<String>.generate(8, (int i) => '- p$i').join('\n')}';
      final ThreadDigest digest = parseDigest(answer, thread);
      expect(digest.points.length, maxDigestPoints);
      expect(digest.complete, isTrue);
    });

    test("isn't complete at an unfinished line after a point", () {
      for (final String unfinished in <String>['-', '[Po', 'Oth']) {
        final ThreadDigest digest = parseDigest(
          'x\n- y (1)\n$unfinished',
          thread,
        );
        expect(digest.points.length, 1, reason: unfinished);
        expect(digest.complete, isFalse, reason: unfinished);
      }
    });

    test("reads the model's answer as it writes it", () {
      final ThreadPosts long = _thread(<String>[
        for (int i = 0; i < 100; i++) 'post $i',
      ]);
      final ThreadDigest digest = parseDigest(
        'The thread discusses reactions to the show.\n\n'
        '- Some posters believe it is tragic (58).  \n'
        '- Others argue it matters less (91).  \n'
        '- One post (12) started a fight\n',
        long,
      );
      expect(digest.points, const <DigestPoint>[
        DigestPoint('Some posters believe it is tragic', post: 158),
        DigestPoint('Others argue it matters less', post: 191),
        DigestPoint('One post started a fight', post: 112),
      ]);
    });

    test('reads an answer still coming in', () {
      expect(parseDigest('', thread).isEmpty, isTrue);
      expect(parseDigest('About edi', thread).overview, 'About edi');
    });
  });

  group('checkLinks', () {
    final ThreadPosts thread = _thread(<String>[
      'Which editor do you use?',
      'Rampits',
      'vim is fast and light',
      'emacs can do everything with packages',
      '${_quote(103)} emacs packages are everything',
    ]);

    test('keeps a link to a post that says something of the point', () {
      final ThreadDigest digest = checkLinks(
        const ThreadDigest(
          overview: 'x',
          points: <DigestPoint>[DigestPoint('Vim is fast', post: 102)],
        ),
        thread,
      );
      expect(digest.points.single.post, 102);
    });

    test('moves a link to the post that says most of the point', () {
      final ThreadDigest digest = checkLinks(
        const ThreadDigest(
          overview: 'x',
          points: <DigestPoint>[
            DigestPoint('Emacs does everything with packages', post: 101),
          ],
        ),
        thread,
      );
      // Both say as much: the one with replies.
      expect(digest.points.single.post, 103);
    });

    test('moves a link to a reply that says clearly more', () {
      final ThreadPosts feet = _thread(<String>[
        'Happy birthday',
        'Feet desu',
        '${_quote(101)} pledging feet on the Union Jack',
      ]);
      final ThreadDigest digest = checkLinks(
        const ThreadDigest(
          overview: 'x',
          points: <DigestPoint>[
            DigestPoint('One pledges the feet on the Union Jack', post: 101),
          ],
        ),
        feet,
      );
      expect(digest.points.single.post, 102);
    });

    test('drops a link when no post says the point', () {
      final ThreadDigest digest = checkLinks(
        const ThreadDigest(
          overview: 'x',
          points: <DigestPoint>[DigestPoint('Nano is underrated', post: 101)],
        ),
        thread,
      );
      expect(digest.points.single.post, isNull);
    });
  });
}
