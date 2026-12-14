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

  /// The posts with the most of [keywords] in them, a keyword counting if
  /// all its words are there, at most [limit], most first; leaving out
  /// those in [except]. A keyword in more than [tooCommon] of the posts,
  /// and more than three, says nothing about them (it's usually the
  /// thread's own topic), and isn't counted.
  List<int> related(
    List<String> keywords, {
    Set<int> except = const <int>{},
    int limit = 30,
    double tooCommon = 0.3,
  }) {
    if (_texts.isEmpty) {
      return const <int>[];
    }
    final List<List<String>> wanted = <List<String>>[];
    for (final String keyword in keywords) {
      final List<String> words = keyword
          .toLowerCase()
          .split(_space)
          .where((String word) => word.length > 1)
          .toList();
      if (words.isEmpty) {
        continue;
      }
      final int found = _texts
          .where(((int, String) post) => words.every(post.$2.contains))
          .length;
      if (found > 0 && (found <= 3 || found <= _texts.length * tooCommon)) {
        wanted.add(words);
      }
    }
    final List<(int, int, int)> scored = <(int, int, int)>[];
    for (int index = 0; index < _texts.length; index++) {
      final (int no, String text) = _texts[index];
      if (except.contains(no)) {
        continue;
      }
      final int score = wanted
          .where((List<String> words) => words.every(text.contains))
          .length;
      if (score > 0) {
        scored.add((no, score, index));
      }
    }
    scored.sort(
      ((int, int, int) a, (int, int, int) b) =>
          b.$2 != a.$2 ? b.$2.compareTo(a.$2) : a.$3.compareTo(b.$3),
    );
    return <int>[for (final (int no, _, _) in scored.take(limit)) no];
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
