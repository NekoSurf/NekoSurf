import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_chan/chan/post.dart';
import 'package:flutter_chan/chan/post_text.dart';
import 'package:flutter_chan/thread/thread_posts.dart';

/// Whether a thread can be summed up on this phone, by the language model
/// Apple Intelligence keeps on it (iOS 26 and later).
enum DigestAvailability {
  /// It's ready.
  available,

  /// The phone can, once Apple Intelligence is turned on in Settings.
  notEnabled,

  /// Apple Intelligence is on, but its model is still downloading.
  notReady,

  /// The phone, or its iOS, can't: the digest isn't offered.
  unsupported,
}

/// Why a digest couldn't be made.
class DigestFailure implements Exception {
  const DigestFailure(this.code, [this.message]);

  /// `tooLong`, `refused` (the model's guardrails), `language` (one it
  /// doesn't know), `unavailable`, or `failed`.
  final String code;
  final String? message;

  @override
  String toString() => 'DigestFailure($code, $message)';
}

/// A thread summed up: [overview], what it's about, and its main [points],
/// each with the post it's from, if the model said.
@immutable
class ThreadDigest {
  const ThreadDigest({
    required this.overview,
    required this.points,
    this.complete = false,
  });

  final String overview;
  final List<DigestPoint> points;

  /// Whether the model has said all it's going to.
  final bool complete;

  bool get isEmpty => overview.isEmpty && points.isEmpty;
}

@immutable
class DigestPoint {
  const DigestPoint(this.text, {this.post});

  final String text;

  /// The number of the post it's from.
  final int? post;

  @override
  bool operator ==(Object other) =>
      other is DigestPoint && other.text == text && other.post == post;

  @override
  int get hashCode => Object.hash(text, post);

  @override
  String toString() => 'DigestPoint($text, post: $post)';
}

/// What the model is told, every time. It's small: an example of the
/// answer keeps it to the form, rather than copying the posts out.
const String digestInstructions =
    'You summarize threads from an anonymous image board for someone '
    'deciding whether to read them. You are given posts, each headed like '
    '[Post 12 | 3 replies | answers 0]; post 0 is the opening post.\n'
    'Answer with one sentence saying what the thread is about, then 3 to 6 '
    "lines, each starting with '- ', each a main point, argument, answer or "
    'joke in your own words, ending with the number of the post it comes '
    'from in brackets. Never copy posts out. Write plain text, no '
    'Markdown. Be neutral and brief, add nothing that is not in the posts, '
    'and write in the language most posts are in. Write nothing else.\n'
    'Example answer:\n'
    'The thread compares text editors for programming.\n'
    '- Most posters prefer Vim for its speed (4)\n'
    '- Emacs users say it can do anything with packages (9)\n'
    '- Some say the choice matters less than learning one well (15)';

final RegExp _quoteLink = RegExp(r'>>(\d+)');
final RegExp _space = RegExp(r'\s+');

/// The posts of [thread] to sum up, as the model reads them, in at most
/// [budget] characters: the opening post, then those with the most replies,
/// in the order they were posted. Each is cut to [perPost] characters, and
/// headed by its place in the thread, with the places of those it answers.
String digestPrompt(
  ThreadPosts thread, {
  int budget = 7000,
  int perPost = 400,
}) {
  final List<Post> posts = thread.posts;
  if (posts.isEmpty) {
    return '';
  }
  String block(Post post, int place, {int? cut}) {
    final int replies = thread.replies[post.no]?.length ?? 0;
    final Set<int> answers = <int>{};
    String text = plainText(post.com ?? '').replaceAllMapped(_quoteLink, (
      Match match,
    ) {
      final int? quoted = thread.places[int.parse(match.group(1)!)];
      if (quoted != null) {
        answers.add(quoted);
      }
      return '';
    });
    text = text.replaceAll(_space, ' ').trim();
    final int limit = cut ?? perPost;
    if (text.length > limit) {
      text = '${text.substring(0, limit).trimRight()}…';
    }
    final String? subject = post.subject;
    final StringBuffer out = StringBuffer('[Post $place');
    if (replies > 0) {
      out.write(' | $replies ${replies == 1 ? 'reply' : 'replies'}');
    }
    if (answers.isNotEmpty) {
      out.write(' | answers ${answers.join(', ')}');
    }
    out.write(']\n');
    if (place == 0 && subject != null && subject.isNotEmpty) {
      out.write('${plainText(subject)}: ');
    }
    out.write(text.isEmpty ? '(only a picture)' : text);
    return out.toString();
  }

  final String opening = block(posts.first, 0, cut: math.min(1200, budget));
  int left = budget - opening.length;

  // The most replied to first; then the longer, as they say more.
  final List<int> ranked = <int>[for (int i = 1; i < posts.length; i++) i];
  int score(int place) {
    final Post post = posts[place];
    final int replies = thread.replies[post.no]?.length ?? 0;
    final int length = math.min((post.com ?? '').length, 600);
    return replies * 1000 + length;
  }

  ranked.sort((int a, int b) => score(b).compareTo(score(a)));
  final Map<int, String> chosen = <int, String>{};
  for (final int place in ranked) {
    final Post post = posts[place];
    if ((post.com ?? '').trim().isEmpty) {
      continue;
    }
    final String text = block(post, place);
    if (text.length + 2 > left) {
      continue;
    }
    chosen[place] = text;
    left -= text.length + 2;
  }
  final List<int> places = chosen.keys.toList()..sort();
  return <String>[
    opening,
    for (final int place in places) chosen[place]!,
  ].join('\n\n');
}

/// The most points a digest has: past them, the model only runs on.
const int maxDigestPoints = 6;

final RegExp _bullet = RegExp(r'^\s*(?:[-•*–—]|\d+[.)])\s+');

/// The post a point ends with: `(12)`, `[12]`, `(#12)`, `(post 12)`, or
/// several, of which the first is linked.
final RegExp _endRef = RegExp(
  r'[\s:–—-]*[(\[]\s*(?:#|posts?\s*)?(\d+)(?:\s*[,;&]\s*(?:#|posts?\s*)?\d+)*\s*[)\]][\s.]*$',
  caseSensitive: false,
);

/// A post named anywhere in a point, when it doesn't end with one.
final RegExp _anyRef = RegExp(
  r'[(\[]\s*(?:#|posts?\s*)?(\d+)\s*[)\]]',
  caseSensitive: false,
);

/// A line copied from the prompt, rather than written: the model's sign
/// that it's run out of what to say.
final RegExp _echo = RegExp(r'^\s*\[Post\s+\d+', caseSensitive: false);

/// What the model wrote, as a [ThreadDigest] of [thread]: the first line is
/// the overview, and each line after starting with a dash a point, linked
/// to the post it ends with. Works on a part of the answer too, as it comes
/// in: the digest is [ThreadDigest.complete] once there's nothing more
/// worth reading, at [maxDigestPoints] points or where the model stops
/// writing points.
ThreadDigest parseDigest(String answer, ThreadPosts thread) {
  String overview = '';
  final List<DigestPoint> points = <DigestPoint>[];
  final List<String> lines = answer.split('\n');
  for (int index = 0; index < lines.length; index++) {
    final String line = lines[index].trim();
    // The last line may still be coming in.
    final bool whole = index < lines.length - 1;
    if (line.isEmpty) {
      continue;
    }
    final bool isPoint = _bullet.hasMatch(line);
    // An unfinished last line, like a lone dash, says nothing yet of what
    // it'll be.
    if (!whole && !isPoint && (overview.isNotEmpty || points.isNotEmpty)) {
      continue;
    }
    if (_echo.hasMatch(line)) {
      return ThreadDigest(overview: overview, points: points, complete: true);
    }
    if (!isPoint && (overview.isNotEmpty || points.isNotEmpty)) {
      // Anything but a point after the points is the model running on.
      if (points.isNotEmpty) {
        return ThreadDigest(overview: overview, points: points, complete: true);
      }
      continue;
    }
    String text = line.replaceFirst(_bullet, '');
    int? post;
    // The posts it ends with, of which the first is the one it's from;
    // failing those, the last it names.
    int? place;
    for (
      Match? end = _endRef.firstMatch(text);
      end != null;
      end = _endRef.firstMatch(text)
    ) {
      place = int.parse(end.group(1)!);
      text = text.substring(0, end.start);
    }
    if (place == null) {
      final Match? named = _anyRef.allMatches(text).lastOrNull;
      if (named != null) {
        place = int.parse(named.group(1)!);
        text = text.replaceRange(named.start, named.end, ' ');
      }
    }
    if (place != null && place < thread.posts.length) {
      post = thread.posts[place].no;
    }
    text = _clean(text);
    if (text.isEmpty) {
      continue;
    }
    if (!isPoint) {
      overview = text;
      continue;
    }
    if (points.length == maxDigestPoints) {
      return ThreadDigest(overview: overview, points: points, complete: true);
    }
    points.add(DigestPoint(text, post: post));
    if (whole && points.length == maxDigestPoints) {
      return ThreadDigest(overview: overview, points: points, complete: true);
    }
  }
  return ThreadDigest(overview: overview, points: points);
}

/// [text] without Markdown's marks, or what the model put before the text.
String _clean(String text) => text
    .replaceAll(RegExp(r'\*+|__|`'), '')
    .replaceFirst(RegExp(r'^[\s:;,.–—-]+'), '')
    .replaceAllMapped(
      RegExp(r'\s+([.,;:!?])'),
      (Match match) => match.group(1)!,
    )
    .replaceAll(_space, ' ')
    .trim();

/// Sums up threads with the language model on the phone, through the
/// app's iOS code (DigestChannel in AppDelegate.swift).
class ThreadDigester {
  ThreadDigester._();

  static final ThreadDigester instance = ThreadDigester._();

  static const MethodChannel _channel = MethodChannel('nekosurf/digest');
  static const EventChannel _stream = EventChannel('nekosurf/digest/stream');

  ({DigestAvailability availability, int contextSize})? _checked;

  /// Whether a digest can be made, and how many tokens the model reads at
  /// once; asked again until it's available, as it can change in Settings.
  Future<({DigestAvailability availability, int contextSize})> check() async {
    final checked = _checked;
    if (checked != null &&
        checked.availability != DigestAvailability.notReady &&
        checked.availability != DigestAvailability.notEnabled) {
      return checked;
    }
    if (!Platform.isIOS) {
      return _checked = (
        availability: DigestAvailability.unsupported,
        contextSize: 0,
      );
    }
    try {
      final Map<Object?, Object?>? answer = await _channel
          .invokeMapMethod<Object?, Object?>('availability');
      final DigestAvailability availability =
          DigestAvailability.values.asNameMap()[answer?['availability']] ??
          DigestAvailability.unsupported;
      return _checked = (
        availability: availability,
        contextSize: (answer?['contextSize'] as int?) ?? 4096,
      );
    } on MissingPluginException {
      return _checked = (
        availability: DigestAvailability.unsupported,
        contextSize: 0,
      );
    } on PlatformException {
      return (availability: DigestAvailability.unsupported, contextSize: 0);
    }
  }

  /// The last digest made of each thread this time the app is open, with
  /// how many posts it had then.
  final Map<String, ({ThreadDigest digest, int posts})> _made =
      <String, ({ThreadDigest digest, int posts})>{};

  static String _key(ThreadPosts thread) => '${thread.board}/${thread.number}';

  /// The digest last made of [thread], and how many posts it had then.
  ({ThreadDigest digest, int posts})? made(ThreadPosts thread) =>
      _made[_key(thread)];

  /// Sums up [thread], giving the digest so far as the model writes it,
  /// until it's [ThreadDigest.complete]. Throws a [DigestFailure] if it
  /// can't; a thread too long for the model, even cut down, is tried again
  /// with fewer posts.
  Stream<ThreadDigest> digest(ThreadPosts thread) async* {
    final int contextSize = (await check()).contextSize;
    // About 3 characters a token, leaving room for the instructions and
    // the answer.
    int budget = math.max(1500, (contextSize - 1100) * 3);
    for (int attempt = 0; ; attempt++) {
      final String prompt = digestPrompt(thread, budget: budget);
      try {
        ThreadDigest? last;
        await for (final String answer in _answers(prompt)) {
          last = checkLinks(parseDigest(answer, thread), thread);
          yield last;
          // Leaving the stream stops the model.
          if (last.complete) {
            break;
          }
        }
        if (last != null && !last.isEmpty) {
          _made[_key(thread)] = (digest: last, posts: thread.posts.length);
        }
        return;
      } on DigestFailure catch (failure) {
        if (failure.code != 'tooLong' || attempt >= 2) {
          rethrow;
        }
        budget ~/= 2;
      }
    }
  }

  Stream<String> _answers(String prompt) {
    return _stream
        .receiveBroadcastStream(<String, String>{
          'instructions': digestInstructions,
          'prompt': prompt,
        })
        .map((Object? text) => text! as String)
        .handleError((Object error) {
          if (error is PlatformException) {
            throw DigestFailure(error.code, error.message);
          }
          throw DigestFailure('failed', '$error');
        });
  }
}

/// Words too common to say what a point and a post share.
const Set<String> _commonWords = <String>{
  'the',
  'and',
  'for',
  'are',
  'but',
  'not',
  'you',
  'all',
  'any',
  'can',
  'had',
  'her',
  'was',
  'one',
  'our',
  'out',
  'has',
  'his',
  'how',
  'its',
  'who',
  'did',
  'get',
  'him',
  'she',
  'too',
  'use',
  'that',
  'this',
  'with',
  'they',
  'have',
  'from',
  'what',
  'some',
  'more',
  'than',
  'them',
  'then',
  'their',
  'there',
  'about',
  'would',
  'which',
  'others',
  'other',
  'users',
  'posters',
  'poster',
  'post',
  'posts',
  'thread',
  'think',
  'believe',
  'says',
  'said',
  'argue',
  'suggest',
  'mention',
  'like',
  'just',
  'also',
  'being',
  'because',
  'while',
  'into',
  'over',
  'very',
  'much',
  'many',
  'few',
};

final RegExp _word = RegExp(r"[\p{L}\p{N}']+", unicode: true);

/// The words of [text] that say something, cut to their first five
/// letters so "tragic" and "tragedy" meet.
Set<String> _sayingWords(String text) => <String>{
  for (final Match match in _word.allMatches(text.toLowerCase()))
    if (match.group(0)! case final String word
        when word.length >= 3 && !_commonWords.contains(word))
      word.substring(0, math.min(5, word.length)),
};

/// [digest] with each point linked only to a post that says something of
/// what it does: the model names posts by their place in the thread, and
/// doesn't always name the right one. A point whose post shares no word
/// with it goes to the post that shares most, at least two words, with
/// the most replies if several do; failing that, it isn't linked.
ThreadDigest checkLinks(ThreadDigest digest, ThreadPosts thread) {
  if (digest.points.every((DigestPoint point) => point.post == null)) {
    return digest;
  }
  final Map<int, Set<String>> words = <int, Set<String>>{};
  Set<String> wordsOf(Post post) => words.putIfAbsent(
    post.no,
    () => _sayingWords(
      plainText(
        '${post.subject ?? ''} ${(post.com ?? '').replaceAll('<br>', ' ')}',
      ),
    ),
  );
  final List<DigestPoint> points = <DigestPoint>[];
  for (final DigestPoint point in digest.points) {
    final int? linked = point.post;
    if (linked == null) {
      points.add(point);
      continue;
    }
    final Set<String> said = _sayingWords(point.text);
    final Post? post = thread.post(linked);
    if (post != null && wordsOf(post).intersection(said).isNotEmpty) {
      points.add(point);
      continue;
    }
    int? best;
    int bestShared = 1;
    int bestReplies = -1;
    for (final Post other in thread.posts) {
      final int shared = wordsOf(other).intersection(said).length;
      final int replies = thread.replies[other.no]?.length ?? 0;
      if (shared > bestShared ||
          (shared == bestShared && best != null && replies > bestReplies)) {
        best = other.no;
        bestShared = shared;
        bestReplies = replies;
      }
    }
    points.add(DigestPoint(point.text, post: best));
  }
  return ThreadDigest(
    overview: digest.overview,
    points: points,
    complete: digest.complete,
  );
}
