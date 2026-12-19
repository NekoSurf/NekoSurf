import 'dart:convert';
import 'dart:math';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

/// Where the polls on the Boards tab come from: the Worker in worker/. A
/// build can ask another, e.g. one running on this Mac with `wrangler dev`:
/// --dart-define=POLLS_SERVER=http://127.0.0.1:8787
const String pollsServer = String.fromEnvironment(
  'POLLS_SERVER',
  defaultValue: 'https://nekosurf-polls.33477.workers.dev',
);

/// One of a poll's answers, with a picture: [image], a path on the poll
/// server, or else [icon], an AppIcon id, for its picture in the app.
class PollOption {
  const PollOption({
    required this.id,
    required this.title,
    this.icon,
    this.image,
  });

  factory PollOption.fromJson(Map<String, dynamic> json) => PollOption(
    id: json['id'] as String,
    title: json['title'] as String,
    icon: json['icon'] as String?,
    image: json['image'] as String?,
  );

  final String id;
  final String title;
  final String? icon;
  final String? image;

  bool get hasPicture => icon != null || image != null;
}

/// A poll from the developer, as the server shows it to this install.
class Poll {
  const Poll({
    required this.id,
    required this.question,
    required this.options,
    required this.ends,
    required this.ended,
    this.text = false,
    this.mine,
    this.results,
  });

  factory Poll.fromJson(Map<String, dynamic> json) => Poll(
    id: json['id'] as String,
    question: json['question'] as String,
    options: [
      for (final Object? o in json['options'] as List<dynamic>)
        PollOption.fromJson(o! as Map<String, dynamic>),
    ],
    ends: DateTime.parse(json['ends'] as String),
    ended: json['ended'] as bool? ?? false,
    text: json['text'] as bool? ?? false,
    mine: json['mine'] as String?,
    results: (json['results'] as Map<String, dynamic>?)?.map(
      (key, value) => MapEntry(key, (value as num).toInt()),
    ),
  );

  final String id;
  final String question;
  final List<PollOption> options;
  final DateTime ends;
  final bool ended;

  /// A question to answer in words: it has no [options], and no results but
  /// for the developer.
  final bool text;

  /// The option this install voted for, or what it wrote if the poll asks for
  /// [text].
  final String? mine;

  /// Votes for each option: only once voted, or once the poll has ended.
  final Map<String, int>? results;

  int get voters => results?.values.fold<int>(0, (a, b) => a + b) ?? 0;

  /// [option]'s share of the votes, 0 to 1.
  double share(String option) =>
      voters == 0 ? 0 : (results?[option] ?? 0) / voters;
}

/// Fetches the poll running now and votes in it. All this sends is the
/// install's random id ([installId]) and the option chosen or text written.
class Polls {
  Polls({http.Client? client, this.server = pollsServer})
    : _client = client ?? http.Client();

  final http.Client _client;
  final String server;

  static const String _installKey = 'polls.install';
  static const String _dismissedKey = 'polls.dismissed';

  /// Dismissed polls remembered, at most.
  static const int _dismissedKept = 20;

  /// The longest answer to a question, in characters; the server takes a
  /// little more.
  static const int maxText = 1000;

  static const Duration _timeout = Duration(seconds: 8);

  /// A random id for this install of the app, made the first time it's
  /// needed: the server counts one vote per id. Nothing else about the
  /// phone or the person is in it.
  static Future<String> installId() async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    final String? kept = prefs.getString(_installKey);
    if (kept != null) {
      return kept;
    }
    final Random random = Random.secure();
    final String id = [
      for (var i = 0; i < 16; i++)
        random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ].join();
    await prefs.setString(_installKey, id);
    return id;
  }

  /// The poll to show, if there's one this install hasn't dismissed; null
  /// when there's none, or the server can't be reached.
  Future<Poll?> current() async {
    try {
      final String install = await installId();
      final http.Response response = await _client
          // text=1: this version can show a question to answer in words.
          .get(Uri.parse('$server/v1/poll?install=$install&text=1'))
          .timeout(_timeout);
      if (response.statusCode != 200) {
        return null;
      }
      final Poll? poll = _poll(response.body);
      if (poll == null || (await _dismissed()).contains(poll.id)) {
        return null;
      }
      return poll;
    } on Exception {
      return null;
    }
  }

  /// Votes for [option] in [poll], or changes the vote; the poll as it is
  /// then, with its results. Throws if the vote didn't go through, but for
  /// a poll that has just ended, which comes back with its results.
  Future<Poll> vote(Poll poll, String option) =>
      _send(poll, {'option': option});

  /// Sends [text] as the answer to [poll]'s question, or in place of the one
  /// sent before. Throws, or comes back ended, as [vote] does.
  Future<Poll> answer(Poll poll, String text) => _send(poll, {'text': text});

  Future<Poll> _send(Poll poll, Map<String, String> answer) async {
    final String install = await installId();
    final http.Response response = await _client
        .post(
          Uri.parse('$server/v1/vote'),
          headers: const {'content-type': 'application/json'},
          body: jsonEncode({'install': install, 'poll': poll.id, ...answer}),
        )
        .timeout(_timeout);
    final Poll? updated =
        response.statusCode == 200 || response.statusCode == 410
        ? _poll(response.body)
        : null;
    if (updated == null) {
      throw http.ClientException('Vote not counted (${response.statusCode})');
    }
    return updated;
  }

  /// Hides [poll] on this phone for good.
  static Future<void> dismiss(Poll poll) async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    final List<String> dismissed = (await _dismissed())..remove(poll.id);
    dismissed.add(poll.id);
    await prefs.setStringList(
      _dismissedKey,
      dismissed.sublist(max(0, dismissed.length - _dismissedKept)),
    );
  }

  static Future<List<String>> _dismissed() async =>
      (await SharedPreferences.getInstance()).getStringList(_dismissedKey) ??
      <String>[];

  static Poll? _poll(String body) {
    final Object? poll = (jsonDecode(body) as Map<String, dynamic>)['poll'];
    return poll is Map<String, dynamic> ? Poll.fromJson(poll) : null;
  }
}
