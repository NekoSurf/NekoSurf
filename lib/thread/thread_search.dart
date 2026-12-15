import 'dart:math' as math;

import 'package:flutter_chan/chan/post.dart';
import 'package:flutter_chan/chan/post_text.dart';
import 'package:flutter_chan/thread/thread_posts.dart';

final RegExp _lineBreak = RegExp(r'<br\s*/?>', caseSensitive: false);
final RegExp _quoteLink = RegExp(r'>>\d+');
final RegExp _space = RegExp(r'\s+');
final RegExp _term = RegExp(r'"([^"]+)"|(\S+)');

/// The words to find, from what was typed in a thread's search: each word
/// on its own, or words in quotes together; lowercase.
List<String> searchTerms(String query) => <String>[
  for (final Match match in _term.allMatches(query.toLowerCase()))
    if ((match.group(1) ?? match.group(2)!).trim() case final String term
        when term.isNotEmpty)
      term.replaceAll(_space, ' '),
];

/// What of [post] a search looks in: its subject and text, lowercase,
/// without links to other posts; not its file name, which the thread
/// doesn't show.
String searchableText(Post post) {
  final String text = plainText(
    (post.com ?? '').replaceAll(_lineBreak, ' '),
  ).replaceAll(_quoteLink, ' ');
  return <String?>[
    post.subject,
    text,
  ].whereType<String>().join(' ').toLowerCase().replaceAll(_space, ' ').trim();
}

/// A search in one thread: [exact] posts have every term typed, and
/// [related] some of the keywords the model gave besides; see
/// [ThreadSearch].
typedef SearchResults = ({List<int> exact, List<int> related});

/// Searches the posts of [thread], leaving out those in [skip] (hidden).
class ThreadSearch {
  ThreadSearch(this.thread, {Set<int> skip = const <int>{}})
    : skipped = skip,
      _texts = <(int, String)>[
        for (final Post post in thread.posts)
          if (!skip.contains(post.no)) (post.no, searchableText(post)),
      ];

  final ThreadPosts thread;

  /// The posts it leaves out.
  final Set<int> skipped;
  final List<(int, String)> _texts;

  /// The posts with every term of [query] in them, in the order they were
  /// posted.
  List<int> exact(String query) {
    final List<String> terms = searchTerms(query);
    if (terms.isEmpty) {
      return const <int>[];
    }
    return <int>[
      for (final (int no, String text) in _texts)
        if (terms.every(text.contains)) no,
    ];
  }

  /// The posts with the most of [keywords] in them, at most [limit], most
  /// first; leaving out those in [except]. See [rankRelated].
  List<int> related(
    List<String> keywords, {
    List<String> typed = const <String>[],
    Set<int> except = const <int>{},
    int limit = 30,
    double tooCommon = 0.3,
  }) {
    final List<int> found = rankRelated(
      <String>[for (final (_, String text) in _texts) text],
      keywords,
      typed: typed,
      except: <int>{
        for (int index = 0; index < _texts.length; index++)
          if (except.contains(_texts[index].$1)) index,
      },
      limit: limit,
      tooCommon: tooCommon,
    );
    return <int>[for (final int index in found) _texts[index].$1];
  }

  /// The places in the thread of the posts to answer a question about
  /// [results] from, most relevant first: those found, then the posts
  /// they answer and that answer them, which hold the rest of the talk.
  List<int> placesToAsk(SearchResults results) {
    final List<int> found = <int>[...results.exact, ...results.related];
    final List<int> around = <int>[
      for (final int no in found) ...?thread.quotes[no],
      for (final int no in found)
        ...?thread.replies[no]?.map((Post post) => post.no),
    ];
    final Set<int> places = <int>{};
    for (final int no in <int>[...found, ...around]) {
      final int? place = thread.places[no];
      if (place != null) {
        places.add(place);
      }
    }
    return places.toList();
  }
}

/// Which of [texts] have the most of [keywords] and [typed] words in
/// them, by their index, at most [limit], best first, then in their order;
/// leaving out the indexes in [except].
///
/// A keyword counts if each of its words starts a word in the text (a short
/// one, of up to three letters, is the whole word), and counts more the
/// fewer texts have it; a word typed alone counts double. One in more than
/// [tooCommon] of the texts, and more than three, says nothing about them
/// (it's usually what they're all about), and isn't counted.
List<int> rankRelated(
  List<String> texts,
  List<String> keywords, {
  List<String> typed = const <String>[],
  Set<int> except = const <int>{},
  int limit = 30,
  double tooCommon = 0.3,
}) {
  if (texts.isEmpty) {
    return const <int>[];
  }
  final Set<String> typedOnes = <String>{
    for (final String word in typed)
      if (!_stopWords.contains(word)) word.toLowerCase(),
  };
  final bool typedAlone = typedOnes.length == 1;
  final List<(List<RegExp>, double)> wanted = <(List<RegExp>, double)>[];
  for (final String keyword in <String>{...typedOnes, ...keywords}) {
    final List<RegExp> words = _wordsOf(keyword).map(_wordStart).toList();
    if (words.isEmpty) {
      continue;
    }
    final int found = texts.where((String text) => _hasAll(text, words)).length;
    if (found > 0 && (found <= 3 || found <= texts.length * tooCommon)) {
      final double rarity = math.log(texts.length / found) + 1;
      final bool typedWord = typedAlone && typedOnes.contains(keyword);
      wanted.add((words, typedWord ? rarity * 2 : rarity));
    }
  }
  final List<(int, double)> scored = <(int, double)>[];
  for (int index = 0; index < texts.length; index++) {
    if (except.contains(index)) {
      continue;
    }
    double score = 0;
    for (final (List<RegExp> words, double weight) in wanted) {
      if (_hasAll(texts[index], words)) {
        score += weight;
      }
    }
    if (score > 0) {
      scored.add((index, score));
    }
  }
  scored.sort(
    ((int, double) a, (int, double) b) =>
        b.$2 != a.$2 ? b.$2.compareTo(a.$2) : a.$1.compareTo(b.$1),
  );
  return <int>[for (final (int index, _) in scored.take(limit)) index];
}

/// Those of [keywords] that [text] (as [searchableText] gives it) has, each
/// once, to say why it was found.
List<String> keywordsIn(String text, Iterable<String> keywords) => <String>{
  for (final String keyword in keywords)
    if (_wordsOf(keyword).map(_wordStart).toList() case final List<RegExp> words
        when words.isNotEmpty && _hasAll(text, words))
      keyword,
}.toList();

List<String> _wordsOf(String keyword) => keyword
    .toLowerCase()
    .split(_space)
    .where((String word) => word.length > 1 && !_stopWords.contains(word))
    .toList();

final Map<String, RegExp> _wordStarts = <String, RegExp>{};

/// Finds [word] at the start of a word: "keyboard" in "keyboards", not
/// "ip" in "pipe".
RegExp _wordStart(String word) => _wordStarts.putIfAbsent(
  word,
  () => RegExp(
    '(?<![a-z0-9])${RegExp.escape(word)}${word.length <= 3 ? '(?![a-z0-9])' : ''}',
  ),
);

bool _hasAll(String text, List<RegExp> words) =>
    words.every((RegExp word) => word.hasMatch(text));

/// Words a search is made of that say nothing about what it's after.
const Set<String> _stopWords = <String>{
  'a',
  'an',
  'the',
  'and',
  'or',
  'of',
  'to',
  'in',
  'on',
  'for',
  'with',
  'about',
  'what',
  'how',
  'why',
  'who',
  'is',
  'are',
  'was',
  'you',
  'that',
  'this',
  'from',
  'any',
  'some',
  'like',
  'best',
  'good',
};
