import 'package:flutter_chan/chan/post.dart';
import 'package:flutter_chan/thread/thread_digest.dart';
import 'package:flutter_chan/thread/thread_posts.dart';
import 'package:flutter_chan/thread/thread_search.dart';
import 'package:flutter_test/flutter_test.dart';

ThreadPosts _thread(List<String> texts) => ThreadPosts(
  board: 'a',
  number: 100,
  posts: <Post>[
    for (int i = 0; i < texts.length; i++)
      Post(board: 'a', no: 100 + i, com: texts[i]),
  ],
);

String _quote(int no) => '<a href="#p$no" class="quotelink">&gt;&gt;$no</a>';

void main() {
  test('searchTerms splits words, keeping quoted ones together', () {
    expect(searchTerms('  Next "Light Novel"  vol '), <String>[
      'next',
      'light novel',
      'vol',
    ]);
    expect(searchTerms('   '), isEmpty);
  });

  test('searchableText reads text across lines, without quote links', () {
    final Post post = Post(
      board: 'a',
      no: 1,
      sub: 'Editors',
      com: '${_quote(5)}<br>Vim &amp;<br>Emacs',
      filename: 'Cat',
      ext: '.png',
    );
    expect(searchableText(post), 'editors vim & emacs');
  });

  group('ThreadSearch', () {
    final ThreadPosts thread = _thread(<String>[
      'Re:Zero thread, what about the next volume?',
      'The next volume releases in March',
      'Volume 40 is out next month, per the publisher',
      'Emilia best girl',
      '${_quote(101)} March? I heard April',
      'Re:Zero is great',
    ]);

    test('finds the posts with every word typed, in order', () {
      final ThreadSearch search = ThreadSearch(thread);
      expect(search.exact('next VOLUME'), <int>[100, 101, 102]);
      expect(search.exact('"next volume"'), <int>[100, 101]);
      expect(search.exact('nothing here'), isEmpty);
    });

    test('leaves out the posts it skips', () {
      final ThreadSearch search = ThreadSearch(thread, skip: <int>{101});
      expect(search.exact('volume'), <int>[100, 102]);
    });

    test('ranks related posts by their keywords, rarer ones counting more', () {
      final ThreadSearch search = ThreadSearch(thread);
      // 'publisher' is in one post, 'march' in two.
      expect(
        search.related(<String>['march', 'april', 'publisher', 'heard']),
        <int>[104, 102, 101],
      );
    });

    test("doesn't count a keyword too many posts have", () {
      final ThreadSearch search = ThreadSearch(
        _thread(<String>[
          for (int i = 0; i < 20; i++) '${i < 7 ? 're:zero' : 'post'} $i',
        ]),
      );
      // In 7 of 20 posts: the thread's own topic.
      expect(search.related(<String>['re:zero']), isEmpty);
      expect(search.related(<String>['re:zero'], tooCommon: 0.5).length, 7);
    });

    test('leaves out what was already found', () {
      final ThreadSearch search = ThreadSearch(thread);
      expect(search.related(<String>['march'], except: <int>{101}), <int>[104]);
    });

    test('asks about what was found and the posts around it', () {
      final ThreadSearch search = ThreadSearch(thread);
      expect(
        search.placesToAsk((exact: <int>[104], related: <int>[102])),
        <int>[4, 2, 1],
      );
    });
  });

  group('rankRelated', () {
    test('finds keywords at the start of words', () {
      final List<String> texts = <String>[
        'new keyboards are out',
        'my pipe broke',
        'what ip do you have',
        'skeyboard',
      ];
      expect(rankRelated(texts, <String>['keyboard']), <int>[0]);
      // A short keyword is only the whole word.
      expect(rankRelated(texts, <String>['ip']), <int>[2]);
    });

    test('counts words typed double, and not the little ones', () {
      final List<String> texts = <String>['a spicy sauce', 'hot dogs for sale'];
      expect(
        rankRelated(texts, <String>['hot'], typed: <String>['spicy', 'for']),
        <int>[0, 1],
      );
      expect(rankRelated(texts, <String>['for']), isEmpty);
    });

    test('says which keywords a text has', () {
      expect(
        keywordsIn('fresh bread from the oven', <String>[
          'bread',
          'oven bread',
          'cake',
          'bread',
        ]),
        <String>['bread', 'oven bread'],
      );
    });
  });

  test('parseKeywords reads what the model wrote, once each', () {
    expect(
      parseKeywords('Volume, "release date", 1. out\n- Volume; vol.'),
      <String>['volume', 'release date', 'out', 'vol'],
    );
  });
}
